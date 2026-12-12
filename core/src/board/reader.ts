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
// every retry the client was waiting to send: nothing is read while no window shows
// boards. The same happens to one board when boards.set drops it or changes its key.

import { abortError, type Runtime } from "../runtime/index.ts";
import type { REFRESH_OUTCOMES } from "../protocol/messages.ts";
import type { BoardClient, BoardCredential, GetResult, Meter } from "./client.ts";
import type { Registry } from "./registry.ts";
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
  /** Bumped whenever anything the view shows changes. */
  version: number;
  memo?: { key: string; view: BoardView; revision: string };
  /** Wakes the board's loop from its sleep. */
  wake: (() => void) | null;
};

type Loop = { controller: AbortController; credential: BoardCredential };

type Step = { kind: "full" } | { kind: "grant"; task: TaskFacts } | { kind: "wait"; at?: number };

export class Reader {
  private visible = false;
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
    if (this.visible) this.startLoops();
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

  private startLoops(): void {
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
    const last = this.starts.get(id);
    const fullAt = last === undefined ? now : last + (state.soon ? READER.floorMs + 1 : READER.everyMs);
    if (fullAt <= now) return { kind: "full" };
    const grant = state.healthy ? this.nextGrant(state, now) : null;
    if (grant && grant.at <= now) return { kind: "grant", task: grant.task };
    return { kind: "wait", at: Math.min(fullAt, grant?.at ?? Number.POSITIVE_INFINITY) };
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
    parse: (body: unknown) => T[] | null,
    meter: Meter,
    signal: AbortSignal,
  ): Promise<{ list: T[] } | { failed: string }> {
    const result = await this.get(id, credential, path, signal, meter);
    const route = path.split("?")[0] ?? path;
    let recorded: GetResult = result;
    if (result.kind === "ok") {
      const list = result.http >= 200 && result.http < 300 ? parse(result.body) : null;
      if (list) {
        this.registry.record(id, result, credential);
        return { list };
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
      state.tasks = taskList.list;
      state.inProgress = shownInProgress(taskList.list, Number.POSITIVE_INFINITY);
      state.requests = requestList.list;
      // A grant is kept while its task is In Progress, listed or not.
      const inProgress = new Set(state.inProgress.map((task) => task.id));
      for (const task of state.grants.keys()) if (!inProgress.has(task)) state.grants.delete(task);
      state.healthy = true;
      state.version += 1;

      // Zones and plans: every 5 minutes, or older than a minute when the app asked for a
      // refresh, before this read or while it read the lists.
      const refresh = state.refresh;
      state.refresh = false;
      const due = (at: number | undefined) =>
        at === undefined ||
        start - at >= READER.configEveryMs ||
        (refresh && start - at > READER.configRefreshMs);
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
    } catch (error) {
      outcome = signal.aborted ? "aborted" : "failed";
      if (!signal.aborted) throw error;
    } finally {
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
