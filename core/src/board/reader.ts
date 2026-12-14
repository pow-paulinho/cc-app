// The board reader. While the app says a window shows boards (reader.visible), the
// core reads each paired board on a strict budget, and holds one bounded view of each
// for board.view to answer (PROTOCOL.md, "The board reader").
//
// One loop per board, each sleeping on the runtime's clock until its next read is due
// or the app asks for one, so tests drive it with a clock of their own. Every interval
// is timed on the runtime's monotonic clock, so a change to the Mac's clock moves no
// read; the wall clock gives only the times the view shows. A full read is GET tasks
// and GET access-requests?state=pending, with GET zones and GET plans when they are
// due; between full reads, the grants of the tasks In Progress are read one at a time.
// Each try of a GET has 10 seconds to answer, so no request can hold a board's loop.
// Nothing a read brings is written anywhere but into the view: per full read the core
// logs the board, the number of tasks, the bytes and the milliseconds.
//
// When the window goes, every loop is aborted, and with it every request in flight and
// every retry the client was waiting to send. The same happens to one board when
// boards.set drops it or changes its key. While no window shows boards, nothing is read,
// unless the app asked the reader to follow (reader.follow), as the menu needs: then,
// after a full read, the reader follows each board's events feed (feed.ts), reads again
// only what the board's own events name, and reads every task again every 15 minutes.

import { abortError, type Runtime } from "../runtime/index.ts";
import type { REFRESH_OUTCOMES } from "../protocol/messages.ts";
import type { BoardClient, BoardCredential, GetResult, Meter } from "./client.ts";
import type { Registry } from "./registry.ts";
import {
  boardTime,
  canonical,
  feedFrom,
  feedPath,
  followable,
  GRANT_EVENTS,
  REQUEST_EVENTS,
} from "./feed.ts";
import {
  type BoardView,
  buildView,
  type GrantFacts,
  grantFrom,
  type PlanFacts,
  plansFrom,
  type RequestFacts,
  requestsFrom,
  revisionOf,
  shownInProgress,
  type TaskFacts,
  taskFrom,
  tasksFrom,
  type ZoneFacts,
  zonesFrom,
} from "./view.ts";

/** How often the reader reads, and how much. PROTOCOL.md, "The board reader", gives the reasons. */
export const READER = {
  /** A full read while the window stays open. */
  everyMs: 60_000,
  /** Two full reads of one board never start this close together, whatever asks for them. */
  floorMs: 20_000,
  /** Zones and plans ride with a full read once they are this old... */
  configEveryMs: 5 * 60_000,
  /** ...or, when the app asked for a refresh, older than this. */
  configRefreshMs: 60_000,
  /** A task's grant is read again after this, if nothing called for it sooner. */
  grantEveryMs: 10 * 60_000,
  /** Grant reads one board may receive in any 60 seconds. */
  grantsPerMinute: 10,
  /** How long each try of a GET waits for its answer before it counts as none. */
  requestTimeoutMs: 10_000,
  /**
   * Requests one board may have had from this Mac in any 60 seconds, retries included:
   * under 20. The reads above need at most 18 (three full reads, zones, plans and ten
   * grants), so this waits only when retries took the room.
   */
  perMinute: 19,
  /**
   * Following, while no window shows boards: the events feed is read this often. At most
   * 60 seconds, so the menu is never more than a refresh behind the board.
   */
  feedEveryMs: 30_000,
  /** Pages of the feed one refresh reads at most: 5,000 rows. */
  feedPages: 5,
  /**
   * The cursor stays this far behind the board's clock, so an event the board was still
   * writing as the feed was read, dated when its act began, is read at the next refresh.
   */
  feedMarginMs: 60_000,
  /** Following: every task is read again this often, as intake and a patch write no event. */
  safetyNetMs: 15 * 60_000,
} as const;

export type RefreshOutcome = (typeof REFRESH_OUTCOMES)[number];

type GrantMemo = {
  /** When the read that brought it was sent, on the monotonic clock. */
  readAt: number;
  /** When the grant expires, on the monotonic clock. */
  expiresAt?: number;
  /** The task's updated_at when its grant was read: a change calls for another read. */
  updatedRaw: string;
  grant: GrantFacts | null;
};

/** What the reader holds of one board: its last good read, and when to read it next. */
type BoardRead = {
  credential: BoardCredential;
  tasks?: TaskFacts[];
  /** Every task In Progress, the ones the view lists first: the tasks whose grants are read. */
  inProgress: TaskFacts[];
  requests?: RequestFacts[];
  zones?: ZoneFacts[];
  plans?: PlanFacts[];
  grants: Map<string, GrantMemo>;
  /** When the last full read that worked ended. */
  lastOkAt?: number;
  /** When zones and plans were last read, as the start of the full read that read them. */
  zonesAt?: number;
  plansAt?: number;
  /** Whether the last read of tasks and requests worked: grants are read only then. */
  healthy: boolean;
  /** The next full read is due as soon as the floor allows: the app asked, or the key changed. */
  soon: boolean;
  /** The app asked for a refresh, which also reads zones and plans older than a minute. */
  refresh: boolean;
  /** The full read under way, if any: the view says updating meanwhile. */
  reading: object | null;
  grantTimes: number[];
  /** When the last full read that worked started, on the monotonic clock. */
  fullOkAt?: number;
  /** Whether the last full read that was not aborted failed: the next waits for the feed's pace. */
  fullFailed: boolean;
  /** When the last refresh from the events feed started, on the monotonic clock. */
  walkAt?: number;
  /**
   * The events feed's cursor: the `since` of the next refresh, a time the board wrote,
   * exactly as it wrote it. Undefined until a full read set it, or when the full read found
   * no time to start from: the feed is then read from its first row.
   */
  cursor?: string;
  /** The board-written rows acted on, from the cursor on, each with its `t`: a row read again is dropped. */
  seen: Map<string, string>;
  /**
   * The board's clock less the monotonic clock, at the most: a time the board wrote, or its
   * Date header, is never later than the board's clock when the answer arrived.
   */
  offset?: number;
  /** Bumped whenever anything the view shows changes. */
  version: number;
  memo?: { key: string; view: BoardView; revision: string };
  /** Wakes the board's loop from its sleep. */
  wake: (() => void) | null;
};

type Loop = { controller: AbortController; credential: BoardCredential };

type Step = { kind: "full" } | { kind: "feed" } | { kind: "grant"; task: TaskFacts } | { kind: "wait"; at?: number };

export class Reader {
  private visible = false;
  /** The app asked the reader to keep boards current while no window shows them: reader.follow. */
  private follow = false;
  private readonly boards = new Map<string, BoardRead>();
  private readonly loops = new Map<string, Loop>();
  /** When each board's last full read started, kept across boards.set so the floor holds. */
  private readonly starts = new Map<string, number>();
  /** When a board dropped by boards.set had its last grant reads, kept so the cap holds if it comes back. */
  private readonly droppedGrantTimes = new Map<string, number[]>();

  constructor(
    private readonly runtime: Runtime,
    private readonly client: BoardClient,
    private readonly registry: Registry,
  ) {}

  /**
   * The app says whether a window shows boards. When one opens, each board is read
   * unless its last full read started within the floor; `forward` says the window came
   * forward, which reads each board the same way. When none shows, every read stops.
   */
  setVisible(visible: boolean, forward = false): void {
    if (!visible) {
      this.visible = false;
      this.stopLoops();
      // Following: the loops start again, on the feed's schedule.
      this.startLoops();
      return;
    }
    const opened = !this.visible;
    this.visible = true;
    if (opened || forward) {
      for (const id of this.registry.ids()) {
        const state = this.stateOf(id);
        if (state && this.floorPassed(id)) state.soon = true;
      }
    }
    this.startLoops();
    if (opened || forward) for (const state of this.boards.values()) state.wake?.();
  }

  /**
   * The app says whether the reader keeps boards current while no window shows them, as
   * the menu needs. While a window shows boards it changes nothing: the window's reads go
   * on, and following starts when the window closes. Turned off with no window, every
   * read stops.
   */
  setFollow(follow: boolean): void {
    if (follow === this.follow) return;
    this.follow = follow;
    if (this.visible) return;
    if (!follow) {
      this.stopLoops();
      return;
    }
    this.startLoops();
    for (const state of this.boards.values()) state.wake?.();
  }

  /** Whether the reader follows boards while no window shows them. */
  get following(): boolean {
    return this.follow;
  }

  /** boards.set changed the boards held: stop reading those gone or rekeyed, start the new ones. */
  boardsChanged(): void {
    for (const [id, loop] of this.loops) {
      if (this.registry.credential(id) !== loop.credential) {
        loop.controller.abort();
        this.loops.delete(id);
      }
    }
    for (const [id, state] of this.boards) {
      const credential = this.registry.credential(id);
      if (!credential) {
        // Unpaired: what was read of it goes with its key, but not its grant reads of
        // the last minute, which count if it comes back within the minute.
        const now = this.runtime.monotonic();
        const recent = state.grantTimes.filter((at) => now - at < 60_000);
        if (recent.length > 0) this.droppedGrantTimes.set(id, recent);
        this.boards.delete(id);
        continue;
      }
      if (credential === state.credential) continue;
      // Paired again, or moved. What was read at the same address is still that
      // board's; what was read at another is not. Its grant reads of the last minute
      // count either way, as its last full read does for the floor.
      const moved = credential.base !== state.credential.base;
      const fresh = moved
        ? { ...this.fresh(credential), grantTimes: state.grantTimes }
        : { ...state, credential, reading: null, wake: null };
      fresh.soon = true;
      fresh.version = state.version + 1;
      this.boards.set(id, fresh);
    }
    this.startLoops();
  }

  /** The app asks for a board to be read now: ⌘R, or Retry. */
  refresh(id: string): RefreshOutcome | undefined {
    if (!this.registry.credential(id)) return undefined;
    if (!this.visible) return "hidden";
    const blocked = this.client.blocked(id);
    if (blocked) return blocked.kind;
    const state = this.stateOf(id);
    if (!state) return undefined;
    if (state.reading) {
      // The read under way reads zones and plans too, if it has not passed them yet.
      state.refresh = true;
      return "reading";
    }
    if (!this.floorPassed(id)) return "too_soon";
    state.soon = true;
    state.refresh = true;
    state.wake?.();
    return "reading";
  }

  /** The board's view and its revision; undefined when the core holds no such board. */
  view(id: string): { view: BoardView; revision: string } | undefined {
    const held = this.registry.state(id);
    const state = this.stateOf(id);
    if (!held || !state) return undefined;
    const updating = state.reading !== null;
    const status = updating ? "updating" : held.status;
    // While a read is under way the view says so, and nothing of what the last one met.
    const message = updating ? undefined : held.message;
    const until = updating ? undefined : held.until;
    const key = JSON.stringify([state.version, status, message, until]);
    if (state.memo?.key !== key) {
      const view = buildView({
        board: id,
        status,
        message,
        until,
        lastOkAt: state.lastOkAt,
        tasks: state.tasks,
        requests: state.requests,
        zones: state.zones,
        plans: state.plans,
        grants: new Map([...state.grants].map(([task, memo]) => [task, memo.grant])),
      });
      state.memo = { key, view, revision: revisionOf(view) };
    }
    return { view: state.memo.view, revision: state.memo.revision };
  }

  /** Stops every read for good: the core is exiting. */
  stop(): void {
    this.visible = false;
    this.follow = false;
    this.stopLoops();
  }

  private stopLoops(): void {
    for (const loop of this.loops.values()) loop.controller.abort();
    this.loops.clear();
    for (const state of this.boards.values()) {
      if (state.reading) {
        state.reading = null;
        state.version += 1;
      }
      state.soon = false;
      state.refresh = false;
    }
  }

  private fresh(credential: BoardCredential): BoardRead {
    return {
      credential,
      inProgress: [],
      grants: new Map(),
      healthy: false,
      soon: false,
      refresh: false,
      reading: null,
      grantTimes: [],
      fullFailed: false,
      seen: new Map(),
      version: 0,
      wake: null,
    };
  }

  /** What the reader holds of a board the core holds, made when first asked for. */
  private stateOf(id: string): BoardRead | undefined {
    const credential = this.registry.credential(id);
    if (!credential) return undefined;
    let state = this.boards.get(id);
    if (!state) {
      state = this.fresh(credential);
      state.grantTimes = this.droppedGrantTimes.get(id) ?? [];
      this.droppedGrantTimes.delete(id);
      this.boards.set(id, state);
    }
    return state;
  }

  /** Whether a full read of the board may start now: none started within the floor. */
  private floorPassed(id: string): boolean {
    const last = this.starts.get(id);
    return last === undefined || this.runtime.monotonic() - last > READER.floorMs;
  }

  /** Starts a loop for each board held that has none, while a window shows boards or the reader follows. */
  private startLoops(): void {
    if (!this.visible && !this.follow) return;
    for (const id of this.registry.ids()) {
      if (this.loops.has(id)) continue;
      const credential = this.registry.credential(id);
      if (!credential) continue;
      const loop = { controller: new AbortController(), credential };
      this.loops.set(id, loop);
      void this.run(id, loop).catch((error: unknown) => {
        // A bug: the board is read again from the next reader.visible or boards.set.
        this.runtime.log(`the reader of ${id} stopped (${error instanceof Error ? error.name : typeof error})`);
        if (this.loops.get(id) === loop) this.loops.delete(id);
      });
    }
  }

  private async run(id: string, loop: Loop): Promise<void> {
    const signal = loop.controller.signal;
    while (!signal.aborted) {
      const state = this.boards.get(id) ?? this.stateOf(id);
      if (!state || state.credential !== loop.credential) return;
      const now = this.runtime.monotonic();
      const step = this.next(id, state, now);
      if (step.kind === "wait") {
        await this.nap(state, step.at === undefined ? undefined : step.at - now, signal);
      } else if (step.kind === "full") {
        await this.fullRead(id, state, loop.credential, signal);
      } else if (step.kind === "feed") {
        await this.feedRead(id, state, loop.credential, signal);
      } else {
        await this.grantRead(id, state, loop.credential, step.task, signal);
      }
    }
  }

  /** What the board's loop does next: a full read, a grant read, or wait until one is due. */
  private next(id: string, state: BoardRead, now: number): Step {
    const blocked = this.client.blocked(id);
    // Not paired any more: nothing is read until boards.set brings another key.
    if (blocked?.kind === "not_paired") return { kind: "wait" };
    if (blocked?.kind === "paused") return { kind: "wait", at: blocked.resumeAt };
    if (!this.visible) return this.nextFollowing(id, state, now);
    const last = this.starts.get(id);
    const fullAt = last === undefined ? now : last + (state.soon ? READER.floorMs + 1 : READER.everyMs);
    if (fullAt <= now) return { kind: "full" };
    const grant = state.healthy ? this.nextGrant(state, now) : null;
    if (grant && grant.at <= now) return { kind: "grant", task: grant.task };
    return { kind: "wait", at: Math.min(fullAt, grant?.at ?? Number.POSITIVE_INFINITY) };
  }

  /**
   * Following, with no window: a full read when none has worked yet, or every task's last
   * read is 15 minutes old; the events feed every 30 seconds after it. A full read never
   * starts within the floor of the last one, and one that failed is tried again at the
   * feed's pace.
   */
  private nextFollowing(id: string, state: BoardRead, now: number): Step {
    const last = this.starts.get(id);
    const fullDue = state.fullOkAt === undefined || now - state.fullOkAt >= READER.safetyNetMs;
    if (fullDue) {
      let at = state.fullOkAt === undefined ? now : state.fullOkAt + READER.safetyNetMs;
      if (last !== undefined) at = Math.max(at, last + (state.fullFailed ? READER.feedEveryMs : READER.floorMs + 1));
      if (at <= now) return { kind: "full" };
      return { kind: "wait", at };
    }
    const feedAt = state.walkAt === undefined ? now : state.walkAt + READER.feedEveryMs;
    if (feedAt <= now) return { kind: "feed" };
    return { kind: "wait", at: Math.min(feedAt, (state.fullOkAt ?? now) + READER.safetyNetMs) };
  }

  /**
   * The grant to read next, and when it may be read: due, and within the grants' own
   * budget. Of the grants due, the first in the order the view lists its tasks, so the
   * listed ones come first.
   */
  private nextGrant(state: BoardRead, now: number): { task: TaskFacts; at: number } | null {
    state.grantTimes = state.grantTimes.filter((at) => now - at < 60_000);
    const room =
      state.grantTimes.length < READER.grantsPerMinute
        ? now
        : (state.grantTimes[state.grantTimes.length - READER.grantsPerMinute] ?? now) + 60_000;
    let best: { task: TaskFacts; at: number } | null = null;
    for (const task of state.inProgress) {
      if (!task.plain) continue;
      const at = Math.max(grantDueAt(state.grants.get(task.id), task), now);
      if (best === null || at < best.at) best = { task, at };
    }
    return best && { task: best.task, at: Math.max(best.at, room) };
  }

  /** Sleeps until `ms` have passed, the loop is woken, or it is aborted. Undefined: until woken. */
  private nap(state: BoardRead, ms: number | undefined, signal: AbortSignal): Promise<void> {
    return new Promise((resolve) => {
      if (signal.aborted) {
        resolve();
        return;
      }
      const nap = new AbortController();
      const done = () => {
        signal.removeEventListener("abort", done);
        if (state.wake === done) state.wake = null;
        nap.abort();
        resolve();
      };
      signal.addEventListener("abort", done, { once: true });
      state.wake = done;
      if (ms !== undefined) this.runtime.sleep(Math.max(ms, 1), nap.signal).then(done, () => {});
    });
  }

  /** Waits until the board has room for one more request within the reader's limit. */
  private async headroom(id: string, signal: AbortSignal): Promise<void> {
    for (;;) {
      const sent = this.client.sentInLastMinute(id);
      if (sent.length < READER.perMinute) return;
      const frees = (sent[sent.length - READER.perMinute] ?? 0) + 60_000;
      await this.runtime.sleep(Math.max(frees - this.runtime.monotonic(), 1), signal);
    }
  }

  /** One GET of the reader, its retries within the reader's limit; aborts throw. */
  private async get(id: string, credential: BoardCredential, path: string, signal: AbortSignal, meter?: Meter) {
    await this.headroom(id, signal);
    const result = await this.client.get(credential, path, signal, {
      meter,
      limit: READER.perMinute,
      timeoutMs: READER.requestTimeoutMs,
    });
    if (signal.aborted) throw abortError();
    return result;
  }

  /** Reads a list, or records why it could not, as the board's status. Null when it could not. */
  private async list<T>(
    id: string,
    credential: BoardCredential,
    path: string,
    parse: (body: unknown) => T | null,
    meter: Meter,
    signal: AbortSignal,
    options: { route?: string; missing?: T } = {},
  ): Promise<{ list: T; date?: number; at: number } | { failed: string }> {
    const result = await this.get(id, credential, path, signal, meter);
    const at = this.runtime.monotonic();
    const route = options.route ?? path.split("?")[0] ?? path;
    let recorded: GetResult = result;
    if (result.kind === "not_found" && options.missing !== undefined) {
      // The board has no such thing, which is an answer: a task it does not know.
      this.registry.record(id, result, credential);
      return { list: options.missing, at };
    }
    if (result.kind === "ok") {
      const list = result.http >= 200 && result.http < 300 ? parse(result.body) : null;
      if (list) {
        this.registry.record(id, result, credential);
        return { list, date: result.date, at };
      }
      recorded = { kind: "rejected", http: result.http, message: `${id} answered ${route} in a shape this app cannot read.` };
    } else if (result.kind === "not_found") {
      recorded = { kind: "rejected", http: 404, message: `${id} has no ${route} to read.` };
    }
    this.registry.record(id, recorded, credential);
    return { failed: recorded.kind };
  }

  private async fullRead(id: string, state: BoardRead, credential: BoardCredential, signal: AbortSignal): Promise<void> {
    state.soon = false;
    const token = {};
    state.reading = token;
    state.version += 1;
    const meter: Meter = { bytes: 0 };
    let started: number | undefined;
    let outcome = "ok";
    let tasks = 0;
    try {
      await this.headroom(id, signal);
      const start = this.runtime.monotonic();
      started = start;
      this.starts.set(id, start);

      const taskList = await this.list(id, credential, "tasks", tasksFrom, meter, signal);
      if ("failed" in taskList) {
        outcome = taskList.failed;
        state.healthy = false;
        return;
      }
      const requestList = await this.list(id, credential, "access-requests?state=pending", requestsFrom, meter, signal);
      if ("failed" in requestList) {
        outcome = requestList.failed;
        state.healthy = false;
        return;
      }
      tasks = taskList.list.length;
      // The board's clock: its Date header, and the times it wrote on its tasks and requests.
      if (taskList.date !== undefined) this.observe(state, taskList.date, taskList.at);
      const written = [
        ...taskList.list.map((task) => task.updatedRaw),
        ...requestList.list.map((request) => request.createdRaw ?? ""),
      ].filter(canonical);
      for (const t of written) this.observe(state, Date.parse(t), requestList.at);
      state.tasks = taskList.list;
      state.inProgress = shownInProgress(taskList.list, Number.POSITIVE_INFINITY);
      state.requests = requestList.list;
      // A grant is kept while its task is In Progress, listed or not.
      const inProgress = new Set(state.inProgress.map((task) => task.id));
      for (const task of state.grants.keys()) if (!inProgress.has(task)) state.grants.delete(task);
      state.healthy = true;
      state.version += 1;

      // Zones and plans: every 5 minutes, or older than a minute when the app asked for a
      // refresh, before this read or while it read the lists. Only for a window: following
      // with none, the menu shows neither.
      const refresh = state.refresh;
      state.refresh = false;
      const due = (at: number | undefined) =>
        this.visible &&
        (at === undefined ||
          start - at >= READER.configEveryMs ||
          (refresh && start - at > READER.configRefreshMs));
      const readZones = due(state.zonesAt);
      const readPlans = due(state.plansAt);
      if (readZones) {
        const zones = await this.list(id, credential, "zones", zonesFrom, meter, signal);
        if ("failed" in zones) {
          outcome = zones.failed;
          state.healthy = false;
          return;
        }
        state.zones = zones.list;
        state.zonesAt = start;
        state.version += 1;
      }
      if (readPlans) {
        const plans = await this.list(id, credential, "plans", plansFrom, meter, signal);
        if ("failed" in plans) {
          outcome = plans.failed;
          state.healthy = false;
          return;
        }
        state.plans = plans.list;
        state.plansAt = start;
        state.version += 1;
      }
      state.lastOkAt = this.runtime.now();
      // The feed takes over from this read: from the newest time it found that the board's
      // clock puts a minute in the past, and a refresh 30 seconds after it started.
      state.fullOkAt = start;
      state.walkAt = start;
      this.moveCursor(state, written, this.threshold(state, requestList.at));
    } catch (error) {
      outcome = signal.aborted ? "aborted" : "failed";
      if (!signal.aborted) throw error;
    } finally {
      if (outcome !== "aborted" && started !== undefined) state.fullFailed = outcome !== "ok";
      if (state.reading === token) {
        state.reading = null;
        state.version += 1;
      }
      if (started !== undefined && outcome !== "aborted") {
        const ms = Math.round(this.runtime.monotonic() - started);
        // The board, the number of tasks, the bytes and the time: never what was read.
        this.runtime.log(
          outcome === "ok"
            ? `read ${id}: ${tasks} tasks, ${meter.bytes} bytes, ${ms} ms`
            : `read ${id}: ${outcome}, ${meter.bytes} bytes, ${ms} ms`,
        );
      }
    }
  }

  /** The board's clock was at least `boardMs` when the monotonic clock read `at`. */
  private observe(state: BoardRead, boardMs: number, at: number): void {
    const offset = boardMs - at;
    if (state.offset === undefined || offset > state.offset) state.offset = offset;
  }

  /**
   * The latest time the cursor may move to, as the board writes a time: a minute before the
   * least the board's clock can read at `at`. Undefined while nothing has said what the
   * board's clock reads.
   */
  private threshold(state: BoardRead, at: number): string | undefined {
    return state.offset === undefined ? undefined : boardTime(at + state.offset - READER.feedMarginMs);
  }

  /**
   * Moves the cursor to the latest of `times` (each exactly as the board wrote it) that is
   * in the board's own form and not after `threshold`, if that is later than the cursor.
   * Rows read before the new cursor are forgotten: no read from it can return them.
   */
  private moveCursor(state: BoardRead, times: readonly string[], threshold: string | undefined): void {
    if (threshold === undefined) {
      // Nothing says what the board's clock reads: a cursor is set once, from the newest time
      // the board wrote, and moves no further.
      if (state.cursor !== undefined) return;
      const newest = times.filter(canonical).reduce<string | undefined>((a, b) => (a === undefined || b > a ? b : a), undefined);
      if (newest !== undefined) state.cursor = newest;
      return;
    }
    let best = state.cursor;
    for (const t of times) if (canonical(t) && t <= threshold && (best === undefined || t > best)) best = t;
    if (best === state.cursor || best === undefined) return;
    state.cursor = best;
    for (const [key, t] of state.seen) if (t < best) state.seen.delete(key);
  }

  /**
   * One refresh from the events feed: the pages from the cursor, then what the new
   * board-written events name, each read once: the tasks, the pending list after a request
   * was made or decided, and the grant of a task the gate passed or an approval widened.
   */
  private async feedRead(id: string, state: BoardRead, credential: BoardCredential, signal: AbortSignal): Promise<void> {
    const meter: Meter = { bytes: 0 };
    let started: number | undefined;
    let outcome = "ok";
    let pages = 0;
    const found = { events: 0, tasks: new Set<string>(), requests: false, grants: new Set<string>() };
    try {
      await this.headroom(id, signal);
      started = this.runtime.monotonic();
      state.walkAt = started;
      let since = state.cursor;
      let threshold: string | undefined;
      const times: string[] = [];
      let present = false;
      while (pages < READER.feedPages) {
        const page = await this.list(id, credential, feedPath(since), feedFrom, meter, signal, { route: "events" });
        pages += 1;
        if ("failed" in page) {
          outcome = page.failed;
          state.healthy = false;
          return;
        }
        if (page.date !== undefined) this.observe(state, page.date, page.at);
        for (const row of page.list.rows) if (row.board && canonical(row.t)) this.observe(state, Date.parse(row.t), page.at);
        threshold ??= this.threshold(state, page.at);
        for (const row of page.list.rows) {
          times.push(row.t);
          // A row read before, the one the inclusive since repeats among them, is dropped.
          if (row.key === undefined || row.board === undefined || state.seen.has(row.key)) continue;
          state.seen.set(row.key, row.t);
          found.events += 1;
          if (row.task) found.tasks.add(row.task);
          if (REQUEST_EVENTS.has(row.board)) found.requests = true;
          if (row.task && GRANT_EVENTS.has(row.board)) found.grants.add(row.task);
        }
        const next = page.list.nextSince;
        if (next === undefined) {
          present = true;
          break;
        }
        // What follows is dated after the board's clock: machines' rows, dated ahead, which
        // no event the board has written yet can sit among.
        if (page.date !== undefined && next > boardTime(page.date + 1_000)) {
          present = true;
          break;
        }
        // A page of rows that all share one time cannot be followed, nor a time the board
        // would refuse: the cursor stays, and the safety net reads every task in time.
        if (next === since || !followable(next)) break;
        since = next;
      }
      this.moveCursor(state, times, threshold);

      for (const task of found.tasks) {
        const read = await this.list(id, credential, `tasks/${task}`, (body) => taskFrom(body, task), meter, signal, {
          route: "tasks/<id>",
          missing: null,
        });
        if ("failed" in read) {
          outcome = read.failed;
          state.healthy = false;
          return;
        }
        this.replaceTask(state, task, read.list);
      }
      if (found.requests) {
        const requests = await this.list(id, credential, "access-requests?state=pending", requestsFrom, meter, signal);
        if ("failed" in requests) {
          outcome = requests.failed;
          state.healthy = false;
          return;
        }
        state.requests = requests.list;
        state.version += 1;
      }
      for (const task of found.grants) {
        const facts = state.inProgress.find((candidate) => candidate.id === task);
        if (facts?.plain) await this.grantRead(id, state, credential, facts, signal);
      }
      if (present) {
        // The view is as current as a full read would make it.
        state.lastOkAt = this.runtime.now();
        state.version += 1;
      }
    } catch (error) {
      outcome = signal.aborted ? "aborted" : "failed";
      if (!signal.aborted) throw error;
    } finally {
      if (started !== undefined && outcome !== "aborted" && (found.events > 0 || outcome !== "ok")) {
        const ms = Math.round(this.runtime.monotonic() - started);
        // The board and how much: never what was read.
        this.runtime.log(
          outcome === "ok"
            ? `events ${id}: ${found.events} board events, ${pages} pages, ${meter.bytes} bytes, ${ms} ms`
            : `events ${id}: ${outcome}, ${pages} pages, ${meter.bytes} bytes, ${ms} ms`,
        );
      }
    }
  }

  /** A task read again: replaced, added when it is new, or taken out when the board no longer has it. */
  private replaceTask(state: BoardRead, id: string, task: TaskFacts | null): void {
    const tasks = (state.tasks ?? []).filter((candidate) => candidate.id !== id);
    if (task) tasks.push(task);
    state.tasks = tasks;
    state.inProgress = shownInProgress(tasks, Number.POSITIVE_INFINITY);
    const inProgress = new Set(state.inProgress.map((candidate) => candidate.id));
    for (const held of state.grants.keys()) if (!inProgress.has(held)) state.grants.delete(held);
    state.version += 1;
  }

  private async grantRead(
    id: string,
    state: BoardRead,
    credential: BoardCredential,
    task: TaskFacts,
    signal: AbortSignal,
  ): Promise<void> {
    try {
      await this.headroom(id, signal);
      const sentAt = this.runtime.monotonic();
      const sentWall = this.runtime.now();
      state.grantTimes.push(sentAt);
      const result = await this.get(id, credential, `tasks/${task.id}/grant`, signal);
      // A task the board does not know holds no grant.
      const grant = result.kind === "not_found" ? null : result.kind === "ok" ? grantFrom(result.body) : undefined;
      if (grant !== undefined) {
        this.registry.record(id, result, credential);
        // The board's expiry, a time since the epoch, as a time on the monotonic clock.
        const expiresAt = grant?.expires === undefined ? undefined : sentAt + (grant.expires - sentWall);
        state.grants.set(task.id, { readAt: sentAt, expiresAt, updatedRaw: task.updatedRaw, grant });
        state.version += 1;
        return;
      }
      const recorded: GetResult =
        result.kind === "ok"
          ? { kind: "rejected", http: result.http, message: `${id} answered a grant in a shape this app cannot read.` }
          : result;
      this.registry.record(id, recorded, credential);
      // Grants wait for the next full read that works.
      if (recorded.kind !== "over_budget") state.healthy = false;
      state.version += 1;
    } catch (error) {
      if (signal.aborted) return;
      throw error;
    }
  }
}

/** When a task's grant is due to be read: never read, the task changed, the grant expired, or ten minutes on. */
function grantDueAt(memo: GrantMemo | undefined, task: TaskFacts): number {
  if (!memo || memo.updatedRaw !== task.updatedRaw) return Number.NEGATIVE_INFINITY;
  let at = memo.readAt + READER.grantEveryMs;
  const expires = memo.expiresAt;
  if (expires !== undefined && memo.readAt < expires) at = Math.min(at, expires);
  return at;
}
