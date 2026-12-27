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
// after a full read, the reader follows each board's events feed (feed.ts) from two
// positions, a head a minute behind the board's clock and a trail 15 minutes behind it,
// reads again only what the board's own events name, keeping each such read owed until
// it works, and trying one the board keeps failing less and less often, and reads every
// task again every 15 minutes. Of the board's own events it reads there, it keeps what
// they say happened that the app's notifications announce, the newest few, for the view
// (CC-32).

import { abortError, type Runtime } from "../runtime/index.ts";
import { type REFRESH_OUTCOMES, VIEW_ROWS } from "../protocol/messages.ts";
import type { BoardClient, BoardCredential, GetResult, Meter } from "./client.ts";
import { type BoardList, buildList, type ListFilters, type ListPages, listRevision } from "./list.ts";
import type { Registry } from "./registry.ts";
import {
  boardTime,
  canonical,
  type FeedRow,
  feedFrom,
  feedPath,
  followable,
  GRANT_EVENTS,
  REQUEST_EVENTS,
} from "./feed.ts";
import {
  type BoardView,
  buildView,
  type EventFacts,
  type GrantFacts,
  grantFrom,
  naturalCompare,
  type PlanFacts,
  plansFrom,
  type RequestFacts,
  requestsFrom,
  type ReviewFacts,
  reviewsFrom,
  revisionOf,
  shownInProgress,
  type TaskFacts,
  taskFrom,
  tasksFrom,
  type ViewRows,
  type ZoneFacts,
  zonesFrom,
} from "./view.ts";

/** How often the reader reads, and how much. PROTOCOL.md, "The board reader", gives the reasons. */
export const READER = {
  /** A full read while the window stays open. */
  everyMs: 60_000,
  /** Two full reads of one board never start this close together, whatever asks for them. */
  floorMs: 20_000,
  /**
   * Zones and plans ride with a full read once they are this old, and so do the task facts,
   * with a full read that reads neither (CC-35)...
   */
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
   * under 20. The reads above need at most 19 (three full reads, zones, plans, the task
   * facts and ten grants), so this waits only when retries took the room.
   */
  perMinute: 19,
  /**
   * Following, while no window shows boards: the events feed is read this often. At most
   * 60 seconds, so the menu is never more than a refresh behind the board.
   */
  feedEveryMs: 30_000,
  /**
   * Pages of the feed the head reads in one refresh at most: 4,000 rows, eight times what
   * 1,000 rows a minute brings in 30 seconds, so a backlog is caught up within minutes. With
   * the trail's page, a refresh reads at most 5 pages: three refreshes can share a minute
   * when one's reads are retried, and with a full read that is 17, so the reader waits for
   * its own limit only when what the board's events name, or retries, take the room.
   */
  feedPages: 4,
  /**
   * The head stays this far behind the board's clock, so an event the board dated when its
   * act began, and wrote within this of that, is read at the next refresh. The board's own
   * writes can land later than this: its scheduled work and its queue consumer date what
   * they write when the run starts (pow/commitcycle apps/api/src/autopilot.ts pauseExpired,
   * worker.ts), up to about 15 minutes before it lands. The trail reads those.
   */
  feedMarginMs: 60_000,
  /**
   * The trail: a second position in the same feed, this far behind the board's clock. An
   * event the board wrote up to this long after the time it carries is read by the trail,
   * at its pace; anything later only by the safety net, in the counts.
   */
  trailMs: 15 * 60_000,
  /** Pages of the feed the trail reads in one refresh at most: 1,000 rows, twice what a 30-second refresh of 1,000 rows a minute brings. */
  trailPages: 1,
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

/**
 * The reads the board's own events called for that have not worked yet: the tasks, the
 * pending list, and the grants. Each stays until a read of it works, or a full read reads
 * it with everything else (tasks and the pending list; a full read reads no grant).
 */
type Owed = { tasks: ReadonlySet<string>; requests: boolean; grants: ReadonlySet<string> };

/**
 * An owed read that failed. `times`: how often in a row the board answered it with a
 * failure of its own. `waitMs`: the wait that gave it, which doubles with each, from the
 * feed's 30 seconds to the safety net's 15 minutes. `dueAt`: when it is tried again, on the
 * monotonic clock. `answered`: whether its last try met an answer; one that met none holds
 * the time of the last good read, as the board could not be reached.
 */
type Failing = { times: number; waitMs: number; dueAt: number; answered: boolean };

/** The pending list's path, as the reader reads it. */
const PENDING = "access-requests?state=pending";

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
  /**
   * When the last read ended that left the view as current as a full read leaves it: a full
   * read that worked, or a refresh that reached the board's present, and that no read the
   * board did not answer at all held up.
   */
  lastOkAt?: number;
  /** When zones and plans were last read, as the start of the full read that read them. */
  zonesAt?: number;
  plansAt?: number;
  /**
   * What GET task-facts said of each task, for the review signals of the tasks In Review
   * (CC-35), and when it was last asked, as the start of the full read that asked it.
   */
  reviews?: Map<string, ReviewFacts>;
  reviewsAt?: number;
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
   * The events feed's cursor, its head: the `since` of the next refresh, in the board's own
   * form. A full read sets it to the board's clock less a minute; a refresh moves it to a
   * row's `t`, exactly as the board wrote it. Undefined while nothing has said what the
   * board's clock reads: the feed is then read from its first row.
   */
  head?: string;
  /** The trail: the `since` of the refresh's look back, 15 minutes behind the board's clock. */
  trail?: string;
  /**
   * The board-written rows acted on, each with its `t`, kept from the earlier of the head
   * and the trail on: a row read again by either is dropped. No other row is kept.
   */
  seen: Map<string, string>;
  /**
   * The board's clock less the monotonic clock, at the most: a time the board wrote, or its
   * Date header, is never later than the board's clock when the answer arrived.
   */
  offset?: number;
  /**
   * Whether an answer of the board has carried its Date header. Until one has, only the
   * board's own rows move the head and the trail: a machine's row may be dated anywhere.
   */
  dated: boolean;
  /** The reads the feed's rows called for that have not worked yet: each refresh tries them again. */
  owed: Owed;
  /** Each owed read that failed, by its path: when it is tried again, and why. */
  failing: Map<string, Failing>;
  /**
   * What happened on the board, from its own events the refreshes kept (CC-32): newest first,
   * at most VIEW_ROWS.events. Undefined until a refresh from the feed has kept what it read.
   */
  events?: EventFacts[];
  /** How many such events the refreshes kept and the list holds no more, older than its rows. */
  eventsLeftOut: number;
  /** Bumped whenever anything the view shows changes. */
  version: number;
  memo?: { key: string; view: BoardView; revision: string };
  /** The board's lists last asked for, with the filters they were asked with (CC-31). */
  listMemo?: { key: string; list: BoardList; revision: string };
  /** Wakes the board's loop from its sleep. */
  wake: (() => void) | null;
};

type Loop = { controller: AbortController; credential: BoardCredential };

/**
 * What the reader's own reads found changed on a board, for the pages open on it (pages.ts),
 * which read their thing again then, and on no timer of their own: tasks whose updated_at
 * moved, or that came or went; the pending requests; the zones; the plans; or a read that
 * worked, after which a page that met no answer tries again.
 */
export type ReaderChange =
  | { kind: "tasks"; ids: readonly string[] }
  | { kind: "requests" }
  | { kind: "zones" }
  | { kind: "plans" }
  | { kind: "read" };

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
  /** Told of each change the reads find: the pages', which read their thing again. */
  onChange?: (board: string, change: ReaderChange) => void;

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

  /**
   * A write the board did (board.write): its next full read comes as soon as the floor
   * allows, which shows it, whatever the window. Nothing is read now.
   */
  wrote(id: string): void {
    const state = this.stateOf(id);
    if (!state) return;
    state.soon = true;
    state.wake?.();
  }

  /**
   * The board's view and its revision; undefined when the core holds no such board. `rows`:
   * how many rows its list of tasks In Progress, and its list of tasks In Review, hold at
   * most, each 30 unless the room asked for more of that list.
   */
  view(id: string, rows: ViewRows = {}): { view: BoardView; revision: string } | undefined {
    const held = this.registry.state(id);
    const state = this.stateOf(id);
    if (!held || !state) return undefined;
    const updating = state.reading !== null;
    const status = updating ? "updating" : held.status;
    // While a read is under way the view says so, and nothing of what the last one met.
    const message = updating ? undefined : held.message;
    const until = updating ? undefined : held.until;
    const key = JSON.stringify([state.version, status, message, until, rows.inProgress, rows.inReview]);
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
        reviews: state.reviews,
        events: state.events,
        eventsLeftOut: state.eventsLeftOut,
        rows,
      });
      state.memo = { key, view, revision: revisionOf(view) };
    }
    return { view: state.memo.view, revision: state.memo.revision };
  }

  /**
   * The board's lists narrowed to `filters` and their revision (CC-31), made from what the
   * reader holds of the board, as its view is: nothing is read for them, nor for the page of
   * each column `pages` names, nor for the card flags, which come from the task facts the
   * reader holds for the whole board (CC-72). Undefined when the core holds no such board. The
   * lists last asked for are kept until what the reader holds, the board's status, the filters
   * or the pages change.
   */
  boardList(id: string, filters: ListFilters, pages?: ListPages): { list: BoardList; revision: string } | undefined {
    const held = this.registry.state(id);
    const state = this.stateOf(id);
    if (!held || !state) return undefined;
    const status = state.reading !== null ? "updating" : held.status;
    const key = JSON.stringify([state.version, status, state.lastOkAt, filters, pages ?? null]);
    if (state.listMemo?.key !== key) {
      const list = buildList(
        {
          board: id,
          status,
          lastOkAt: state.lastOkAt,
          tasks: state.tasks,
          requests: state.requests,
          zones: state.zones,
          plans: state.plans,
          grant: (task) => state.grants.get(task)?.grant,
          reviews: state.reviews,
        },
        filters,
        pages,
      );
      state.listMemo = { key, list, revision: listRevision(list) };
    }
    return { list: state.listMemo.list, revision: state.listMemo.revision };
  }

  /**
   * What the reader holds of a board from its last good reads: its tasks and zones, which a
   * page names its rows by, and its pending requests and plans, which find searches with
   * them (CC-24). Each is undefined until it has been read once; nothing is read for it.
   */
  held(id: string):
    | {
        tasks?: readonly TaskFacts[];
        requests?: readonly RequestFacts[];
        zones?: readonly ZoneFacts[];
        plans?: readonly PlanFacts[];
      }
    | undefined {
    const state = this.boards.get(id);
    return state && { tasks: state.tasks, requests: state.requests, zones: state.zones, plans: state.plans };
  }

  /** A task's grant as the reader last read it: none, one, or undefined when it has not read it. */
  grantOf(id: string, task: string): GrantFacts | null | undefined {
    return this.boards.get(id)?.grants.get(task)?.grant;
  }

  /**
   * How many more grant reads the reader's own schedule sends the board within the next
   * `ms`, beyond those the last minute already counts: the grants of its tasks In Progress
   * that come due by then, at most what its ten a minute leave after the grants it read in
   * the last minute. None while no window shows boards, or while the board's last full read
   * failed, as grants are read only then. Page reads leave the board room for them (pages.ts).
   */
  grantsDueWithin(id: string, ms: number): number {
    const state = this.boards.get(id);
    if (!state || !this.visible || !state.healthy) return 0;
    const now = this.runtime.monotonic();
    const horizon = now + ms;
    let due = 0;
    for (const task of state.inProgress) {
      if (task.plain && grantDueAt(state.grants.get(task.id), task) < horizon) due += 1;
    }
    const recent = state.grantTimes.filter((at) => now - at < 60_000).length;
    return Math.min(due, Math.max(0, READER.grantsPerMinute - recent));
  }

  /** Whether the reader reads boards now: a window shows them, or it follows them. */
  get reading(): boolean {
    return this.visible || this.follow;
  }

  private changed(id: string, change: ReaderChange): void {
    if (change.kind === "tasks" && change.ids.length === 0) return;
    this.onChange?.(id, change);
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
      dated: false,
      owed: { tasks: new Set(), requests: false, grants: new Set() },
      failing: new Map(),
      eventsLeftOut: 0,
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

  /** One GET of the reader, its retries within the reader's limit, or `tries` at most; aborts throw. */
  private async get(id: string, credential: BoardCredential, path: string, signal: AbortSignal, meter?: Meter, tries?: number) {
    await this.headroom(id, signal);
    const result = await this.client.get(credential, path, signal, {
      meter,
      limit: READER.perMinute,
      timeoutMs: READER.requestTimeoutMs,
      tries,
    });
    if (signal.aborted) throw abortError();
    return result;
  }

  /**
   * Reads a list, and records what it met as the board's status. With `hold`, nothing is
   * recorded: what it met comes back, as `answer` or `result`, for the caller to record,
   * with whether the board answered at all when `meter` counts answers. `tries` bounds the
   * GET's tries, the client's own retries when unset.
   */
  private async list<T>(
    id: string,
    credential: BoardCredential,
    path: string,
    parse: (body: unknown) => T | null,
    meter: Meter,
    signal: AbortSignal,
    options: { route?: string; missing?: T; hold?: boolean; tries?: number } = {},
  ): Promise<
    { list: T; date?: number; at: number; answer: GetResult } | { failed: GetResult["kind"]; result: GetResult; answered: boolean }
  > {
    const answers = meter.answers ?? 0;
    const result = await this.get(id, credential, path, signal, meter, options.tries);
    const at = this.runtime.monotonic();
    const route = options.route ?? path.split("?")[0] ?? path;
    let recorded: GetResult = result;
    if (result.kind === "not_found" && options.missing !== undefined) {
      // The board has no such thing, which is an answer: a task it does not know.
      if (!options.hold) this.registry.record(id, result, credential);
      return { list: options.missing, at, answer: result };
    }
    if (result.kind === "ok") {
      const list = result.http >= 200 && result.http < 300 ? parse(result.body) : null;
      if (list) {
        if (!options.hold) this.registry.record(id, result, credential);
        return { list, date: result.date, at, answer: result };
      }
      recorded = { kind: "rejected", http: result.http, message: `${id} answered ${route} in a shape this app cannot read.` };
    } else if (result.kind === "not_found") {
      recorded = { kind: "rejected", http: 404, message: `${id} has no ${route} to read.` };
    }
    if (!options.hold) this.registry.record(id, recorded, credential);
    return { failed: recorded.kind, result: recorded, answered: (meter.answers ?? 0) > answers };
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
      const requestList = await this.list(id, credential, PENDING, requestsFrom, meter, signal);
      if ("failed" in requestList) {
        outcome = requestList.failed;
        state.healthy = false;
        return;
      }
      tasks = taskList.list.length;
      // The board's clock: its Date header, and the times it wrote on its tasks and requests,
      // each as of the answer that brought it.
      this.dateHeader(state, taskList.date, taskList.at);
      this.dateHeader(state, requestList.date, requestList.at);
      for (const task of taskList.list) if (canonical(task.updatedRaw)) this.observe(state, Date.parse(task.updatedRaw), taskList.at);
      for (const request of requestList.list) {
        if (request.createdRaw !== undefined && canonical(request.createdRaw)) this.observe(state, Date.parse(request.createdRaw), requestList.at);
      }
      // What changed since the last read, for the pages open on the board: nothing on the first.
      const changedTasks = state.tasks === undefined ? [] : changedIds(state.tasks, taskList.list);
      const requestsChanged = state.requests !== undefined && !sameJson(state.requests, requestList.list);
      state.tasks = taskList.list;
      state.inProgress = shownInProgress(taskList.list, Number.POSITIVE_INFINITY);
      state.requests = requestList.list;
      this.changed(id, { kind: "tasks", ids: changedTasks });
      if (requestsChanged) this.changed(id, { kind: "requests" });
      // Every task and the pending list, read after the rows that called for them: nothing
      // the feed owed of them is owed any more. Its grants are, as a full read reads none.
      state.owed = { tasks: new Set(), requests: false, grants: state.owed.grants };
      forgetPaid(state);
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
        const zonesChanged = state.zones !== undefined && !sameJson(state.zones, zones.list);
        state.zones = zones.list;
        state.zonesAt = start;
        state.version += 1;
        if (zonesChanged) this.changed(id, { kind: "zones" });
      }
      if (readPlans) {
        const plans = await this.list(id, credential, "plans", plansFrom, meter, signal);
        if ("failed" in plans) {
          outcome = plans.failed;
          state.healthy = false;
          return;
        }
        const plansChanged = state.plans !== undefined && !sameJson(state.plans, plans.list);
        state.plans = plans.list;
        state.plansAt = start;
        state.version += 1;
        if (plansChanged) this.changed(id, { kind: "plans" });
      }
      // The task facts: as zones and plans, but never with them, so that no full read sends
      // more than four (CC-35).
      if (!readZones && !readPlans && dueAt(state.reviewsAt, start, refresh)) {
        await this.readReviews(id, state, credential, start, meter, signal);
      }
      state.lastOkAt = this.runtime.now();
      this.changed(id, { kind: "read" });
      // The feed takes over from this read, a refresh 30 seconds after it started. The tasks
      // answer holds everything the board wrote before it: the head starts a minute before
      // the board's clock as of that answer, the trail 15 minutes before it, and neither goes
      // back. Only the trail reads again what the board wrote before them, for an event the
      // board dated earlier and wrote after this read.
      state.fullOkAt = start;
      state.walkAt = start;
      state.head = later(state.head, this.threshold(state, taskList.at, READER.feedMarginMs));
      state.trail = later(state.trail, this.threshold(state, taskList.at, READER.trailMs));
      this.prune(state);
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

  /**
   * The task facts, for the review signals of the tasks In Review (CC-35): ridden with a
   * full read that reads no zones nor plans, following or not, as the menu shows them too.
   * What fails of it fails nothing else: the signals the last good answer gave stay, and it
   * is asked again once it is due.
   */
  private async readReviews(
    id: string,
    state: BoardRead,
    credential: BoardCredential,
    start: number,
    meter: Meter,
    signal: AbortSignal,
  ): Promise<void> {
    state.reviewsAt = start;
    const answer = await this.list(id, credential, "task-facts", reviewsFrom, meter, signal, { hold: true });
    if ("failed" in answer) return;
    if (state.reviews !== undefined && sameJson([...state.reviews], [...answer.list])) return;
    state.reviews = answer.list;
    state.version += 1;
  }

  /** The board's clock was at least `boardMs` when the monotonic clock read `at`. */
  private observe(state: BoardRead, boardMs: number, at: number): void {
    const offset = boardMs - at;
    if (state.offset === undefined || offset > state.offset) state.offset = offset;
  }

  /** An answer's Date header, when it had one: the board's clock, to the second. */
  private dateHeader(state: BoardRead, date: number | undefined, at: number): void {
    if (date === undefined) return;
    state.dated = true;
    this.observe(state, date, at);
  }

  /**
   * The latest time a position may move to, as the board writes a time: `behindMs` before
   * the least the board's clock can read at `at`. Undefined while nothing has said what the
   * board's clock reads.
   */
  private threshold(state: BoardRead, at: number, behindMs: number): string | undefined {
    return state.offset === undefined ? undefined : boardTime(at + state.offset - behindMs);
  }

  /**
   * Where a position moves to from `from` after reading `rows`: the latest of their times
   * that is in the board's own form and not after `threshold`, exactly as the board wrote
   * it, if that is later. Until an answer has carried the Date header, only the board's own
   * rows count: a machine's row may be dated anywhere.
   */
  private furthest(state: BoardRead, rows: readonly FeedRow[], threshold: string | undefined, from: string | undefined): string | undefined {
    if (threshold === undefined) return from;
    let best = from;
    for (const row of rows) {
      if (!canonical(row.t) || row.t > threshold) continue;
      if (!state.dated && row.board === undefined) continue;
      if (best === undefined || row.t > best) best = row.t;
    }
    return best;
  }

  /** Forgets the board's rows before both positions: no read from either can return them. */
  private prune(state: BoardRead): void {
    if (state.head === undefined) return;
    const floor = state.trail !== undefined && state.trail < state.head ? state.trail : state.head;
    for (const [key, t] of state.seen) if (t < floor) state.seen.delete(key);
  }

  /**
   * One refresh from the events feed: the head's pages, the trail's page, then the reads the
   * board's own events call for, each once: the tasks they name, the pending list after a
   * request was made or decided, and the grant of a task the gate passed or an approval
   * widened. The reads still owed from earlier refreshes are tried again with them.
   *
   * A read that fails stays owed, and the refresh goes on: when the board answered it with
   * a failure of that one thing (a 5xx after the retries, an answer this app cannot read),
   * the other reads go on too, and the board's status stays as the feed found it; when it
   * says the board as a whole cannot be read now (no answer at all, the key refused, a
   * pause), the rest wait for the next refresh, and the status says why. Either way the
   * rows found and where the head and the trail moved are kept, as their reads are owed. A
   * refresh whose feed reads fail, or that is aborted part-way, keeps nothing: the next
   * reads the same rows again.
   *
   * An owed read is tried again with one try, no retries. One the board keeps failing on
   * its own waits longer each time: the next refresh, then a minute, two, four, eight, and
   * at most the safety net's 15 minutes. The log says when it first failed and each time its
   * wait grows, never what the board answered.
   */
  private async feedRead(id: string, state: BoardRead, credential: BoardCredential, signal: AbortSignal): Promise<void> {
    const meter: Meter = { bytes: 0, answers: 0 };
    let started: number | undefined;
    let outcome = "ok";
    let pages = 0;
    let events = 0;
    /** The board-written rows this refresh found that no earlier one acted on. */
    const fresh = new Map<string, string>();
    /** What those rows say happened, for the app's notifications (CC-32): kept with them. */
    const happened: EventFacts[] = [];
    /** What this refresh owes: what earlier ones still owed, and what its new rows call for. */
    const tasks = new Set(state.owed.tasks);
    let requests = state.owed.requests;
    const grants = new Set(state.owed.grants);
    /** The last answer that worked, recorded as the board's status at the end. */
    let answer: GetResult | undefined;
    /** What an owed read met that says the board as a whole cannot be read now. */
    let stopped: GetResult | undefined;
    const take = (rows: readonly FeedRow[]) => {
      for (const row of rows) {
        // A row read before, the one the inclusive since repeats among them, is dropped.
        if (row.key === undefined || row.board === undefined) continue;
        if (state.seen.has(row.key) || fresh.has(row.key)) continue;
        fresh.set(row.key, row.t);
        events += 1;
        if (row.happened && row.task) happened.push({ t: row.t, task: row.task, ...row.happened });
        if (row.task) tasks.add(row.task);
        if (REQUEST_EVENTS.has(row.board)) requests = true;
        if (row.task && GRANT_EVENTS.has(row.board)) grants.add(row.task);
      }
    };
    /** One page of the feed from `since`: the board's clock observed, its new rows taken. */
    const page = async (since: string | undefined) => {
      const read = await this.list(id, credential, feedPath(since), feedFrom, meter, signal, { route: "events", hold: true });
      pages += 1;
      if ("failed" in read) {
        // The feed is how the board is followed: when it cannot be read, the board cannot.
        this.registry.record(id, read.result, credential);
        return read;
      }
      answer = read.answer;
      this.dateHeader(state, read.date, read.at);
      for (const row of read.list.rows) if (row.board && canonical(row.t)) this.observe(state, Date.parse(row.t), read.at);
      take(read.list.rows);
      return { ...read.list, date: read.date, at: read.at };
    };
    /**
     * What an owed read met, by its path: whether the owed reads go on. One that worked is
     * done. One the board failed on its own stays owed, is logged, and the others go on.
     * Anything else says the board as a whole cannot be read now: the others wait.
     */
    const met = (path: string, result: GetResult, done: boolean, answered: boolean): boolean => {
      const now = started ?? this.runtime.monotonic();
      const before = state.failing.get(path);
      if (done) {
        answer = result;
        state.failing.delete(path);
        return true;
      }
      if (result.kind === "rejected" || (result.kind === "unreachable" && answered)) {
        const times = (before?.times ?? 0) + 1;
        const waitMs = Math.min(READER.feedEveryMs * 2 ** (times - 1), READER.safetyNetMs);
        state.failing.set(path, { times, waitMs, dueAt: now + waitMs, answered: true });
        // The board, the read, how often and when next, once each time the wait changes:
        // never what the board answered.
        if (waitMs !== before?.waitMs) {
          const next = waitMs <= READER.feedEveryMs ? "at the next refresh" : `in ${Math.round(waitMs / 60_000)} min`;
          this.runtime.log(`owed ${id}: ${path} failed (${result.kind}), ${times} in a row; read again ${next}`);
        }
        return true;
      }
      // No answer at all: tried again at the next refresh, its wait as it was.
      if (result.kind === "unreachable") {
        state.failing.set(path, { times: before?.times ?? 0, waitMs: before?.waitMs ?? 0, dueAt: now, answered: false });
      }
      stopped = result;
      return false;
    };
    /** Whether an owed read is due this refresh: never failed, or its wait is over. */
    const due = (path: string) => (state.failing.get(path)?.dueAt ?? Number.NEGATIVE_INFINITY) <= (started ?? 0);
    /** An owed read that failed before is tried once: its wait between refreshes is its backoff. */
    const tries = (path: string) => (state.failing.has(path) ? 1 : undefined);
    try {
      await this.headroom(id, signal);
      started = this.runtime.monotonic();
      state.walkAt = started;

      // The head: from its since to the board's present, four pages at most.
      let head = state.head;
      let since = state.head;
      let headThreshold: string | undefined;
      let present = false;
      for (let read = 0; read < READER.feedPages; read++) {
        const got = await page(since);
        if ("failed" in got) {
          outcome = got.failed;
          return;
        }
        headThreshold ??= this.threshold(state, got.at, READER.feedMarginMs);
        head = this.furthest(state, got.rows, headThreshold, head);
        const next = got.nextSince;
        if (next === undefined) {
          present = true;
          break;
        }
        // What follows is dated after the board's clock: machines' rows, dated ahead, which
        // no event the board has written yet can sit among.
        if (got.date !== undefined && next > boardTime(got.date + 1_000)) {
          present = true;
          break;
        }
        // A page of rows that all share one time cannot be followed, nor a time the board
        // would refuse: the head stays, and the safety net reads every task in time.
        if (next === since || !followable(next)) break;
        since = next;
      }

      // The trail: one page from its since, for an event the board dated before the head
      // and wrote after the head passed it.
      let trail = state.trail;
      if (state.trail !== undefined) {
        let trailSince = state.trail;
        let trailThreshold: string | undefined;
        for (let read = 0; read < READER.trailPages; read++) {
          const got = await page(trailSince);
          if ("failed" in got) {
            outcome = got.failed;
            return;
          }
          trailThreshold ??= this.threshold(state, got.at, READER.trailMs);
          trail = this.furthest(state, got.rows, trailThreshold, trail);
          const next = got.nextSince;
          if (next === undefined || trailThreshold === undefined || next > trailThreshold) break;
          if (next === trailSince || !followable(next)) break;
          trailSince = next;
        }
      }

      // What the rows call for, and what earlier refreshes still owe: each read once.
      let going = true;
      for (const task of [...tasks]) {
        if (!due(`tasks/${task}`)) continue;
        const read = await this.list(id, credential, `tasks/${task}`, (body) => taskFrom(body, task), meter, signal, {
          route: "tasks/<id>",
          missing: null,
          hold: true,
          tries: tries(`tasks/${task}`),
        });
        if ("failed" in read) {
          going = met(`tasks/${task}`, read.result, false, read.answered);
          if (!going) break;
          continue;
        }
        met(`tasks/${task}`, read.answer, true, true);
        tasks.delete(task);
        this.replaceTask(id, state, task, read.list);
      }
      if (going && requests && due(PENDING)) {
        const read = await this.list(id, credential, PENDING, requestsFrom, meter, signal, { hold: true, tries: tries(PENDING) });
        if ("failed" in read) {
          going = met(PENDING, read.result, false, read.answered);
        } else {
          met(PENDING, read.answer, true, true);
          requests = false;
          const requestsChanged = !sameJson(state.requests, read.list);
          state.requests = read.list;
          state.version += 1;
          if (requestsChanged) this.changed(id, { kind: "requests" });
        }
      }
      for (const task of going ? [...grants] : []) {
        // A task whose own read is still owed: its grant waits for it.
        if (tasks.has(task)) continue;
        const facts = state.inProgress.find((candidate) => candidate.id === task);
        // Not In Progress any more, or not a task of the board's own: no grant to read.
        if (!facts?.plain) {
          grants.delete(task);
          continue;
        }
        const path = `tasks/${task}/grant`;
        if (!due(path)) continue;
        const read = await this.grantRead(id, state, credential, facts, signal, meter, tries(path));
        if (read === undefined) throw abortError();
        if (read.done) grants.delete(task);
        if (!met(path, read.result, read.done, read.answered)) break;
      }

      // The rows found are acted on, or what they call for is owed: both positions move.
      for (const [key, t] of fresh) state.seen.set(key, t);
      keepEvents(state, happened);
      state.head = head;
      state.trail = trail;
      this.prune(state);
      state.owed = { tasks, requests, grants };
      forgetPaid(state);
      const failure: GetResult | undefined = stopped;
      if (failure) {
        outcome = failure.kind;
        this.registry.record(id, failure, credential);
      } else if (answer) {
        this.registry.record(id, answer, credential);
      }
      // A read still owed that the board answered with a failure of its own holds up nothing
      // else: the board is current, as its status says. One that met no answer holds it.
      const unanswered = owedPaths(state.owed).some((path) => state.failing.get(path)?.answered === false);
      if (present && !failure && !unanswered) {
        // The view is as current as a full read would make it, but for what is owed.
        state.lastOkAt = this.runtime.now();
        state.version += 1;
        this.changed(id, { kind: "read" });
      }
    } catch (error) {
      outcome = signal.aborted ? "aborted" : "failed";
      if (!signal.aborted) throw error;
    } finally {
      // A pause or a spent budget keeps the grants' own reads as they were.
      if (outcome !== "ok" && outcome !== "aborted" && outcome !== "over_budget") state.healthy = false;
      if (started !== undefined && outcome !== "aborted" && (events > 0 || outcome !== "ok")) {
        const ms = Math.round(this.runtime.monotonic() - started);
        // The board and how much: never what was read.
        this.runtime.log(
          outcome === "ok"
            ? `events ${id}: ${events} board events, ${pages} pages, ${meter.bytes} bytes, ${ms} ms`
            : `events ${id}: ${outcome}, ${pages} pages, ${meter.bytes} bytes, ${ms} ms`,
        );
      }
    }
  }

  /** A task read again: replaced, added when it is new, or taken out when the board no longer has it. */
  private replaceTask(board: string, state: BoardRead, id: string, task: TaskFacts | null): void {
    const before = state.tasks?.find((candidate) => candidate.id === id);
    const tasks = (state.tasks ?? []).filter((candidate) => candidate.id !== id);
    if (task) tasks.push(task);
    if (before?.updatedRaw !== task?.updatedRaw || (before === undefined) !== (task === null)) {
      this.changed(board, { kind: "tasks", ids: [id] });
    }
    state.tasks = tasks;
    state.inProgress = shownInProgress(tasks, Number.POSITIVE_INFINITY);
    const inProgress = new Set(state.inProgress.map((candidate) => candidate.id));
    for (const held of state.grants.keys()) if (!inProgress.has(held)) state.grants.delete(held);
    state.version += 1;
  }

  /**
   * Reads a task's grant. What it met comes back, whether it is `done` (a grant, or none),
   * and whether the board answered at all; undefined when aborted. With `owed`, the meter
   * of the refresh that owes it, nothing is recorded as the board's status and the grants'
   * own reads go on: the refresh decides what the read met says of the board. `tries`
   * bounds the GET's tries.
   */
  private async grantRead(
    id: string,
    state: BoardRead,
    credential: BoardCredential,
    task: TaskFacts,
    signal: AbortSignal,
    owed?: Meter,
    tries?: number,
  ): Promise<{ result: GetResult; done: boolean; answered: boolean } | undefined> {
    try {
      await this.headroom(id, signal);
      const sentAt = this.runtime.monotonic();
      const sentWall = this.runtime.now();
      state.grantTimes.push(sentAt);
      const answers = owed?.answers ?? 0;
      const result = await this.get(id, credential, `tasks/${task.id}/grant`, signal, owed, tries);
      const answered = (owed?.answers ?? 0) > answers;
      // A task the board does not know holds no grant.
      const grant = result.kind === "not_found" ? null : result.kind === "ok" ? grantFrom(result.body) : undefined;
      if (grant !== undefined) {
        if (!owed) this.registry.record(id, result, credential);
        // The board's expiry, a time since the epoch, as a time on the monotonic clock.
        const expiresAt = grant?.expires === undefined ? undefined : sentAt + (grant.expires - sentWall);
        state.grants.set(task.id, { readAt: sentAt, expiresAt, updatedRaw: task.updatedRaw, grant });
        if (!owed && state.owed.grants.has(task.id)) {
          // Read on the window's schedule: the feed no longer owes it.
          state.owed = { ...state.owed, grants: new Set([...state.owed.grants].filter((held) => held !== task.id)) };
          forgetPaid(state);
        }
        state.version += 1;
        return { result, done: true, answered };
      }
      const recorded: GetResult =
        result.kind === "ok"
          ? { kind: "rejected", http: result.http, message: `${id} answered a grant in a shape this app cannot read.` }
          : result;
      if (!owed) {
        this.registry.record(id, recorded, credential);
        // Grants wait for the next full read that works.
        if (recorded.kind !== "over_budget") state.healthy = false;
      }
      state.version += 1;
      return { result: recorded, done: false, answered };
    } catch (error) {
      if (signal.aborted) return undefined;
      throw error;
    }
  }
}

/** The ids of the tasks that came, went, or whose updated_at moved between two reads. */
function changedIds(before: readonly TaskFacts[], after: readonly TaskFacts[]): string[] {
  const was = new Map(before.map((task) => [task.id, task.updatedRaw]));
  const ids: string[] = [];
  for (const task of after) {
    if (was.get(task.id) !== task.updatedRaw) ids.push(task.id);
    was.delete(task.id);
  }
  ids.push(...was.keys());
  return ids;
}

/** Whether two lists of facts hold the same, field for field. */
function sameJson(a: unknown, b: unknown): boolean {
  return JSON.stringify(a) === JSON.stringify(b);
}

/** The paths of the reads owed. */
function owedPaths(owed: Owed): string[] {
  const paths: string[] = [];
  for (const task of owed.tasks) paths.push(`tasks/${task}`);
  if (owed.requests) paths.push(PENDING);
  for (const task of owed.grants) paths.push(`tasks/${task}/grant`);
  return paths;
}

/**
 * Forgets how a read failed once it is no longer owed: it worked, or a full read read it.
 * Read again later, it starts afresh, with the client's retries and the shortest wait.
 */
function forgetPaid(state: BoardRead): void {
  if (state.failing.size === 0) return;
  const owed = new Set(owedPaths(state.owed));
  for (const path of state.failing.keys()) if (!owed.has(path)) state.failing.delete(path);
}

/**
 * Keeps what a refresh's new rows say happened (CC-32), with what earlier refreshes kept:
 * newest first, by the time the board wrote, at most VIEW_ROWS.events, the rest counted as
 * left out. The first refresh that keeps its rows makes the list, empty or not. A row is new
 * only once (the rows seen), so no event is kept twice in one run of the core.
 */
function keepEvents(state: BoardRead, found: readonly EventFacts[]): void {
  if (state.events !== undefined && found.length === 0) return;
  const all = [...(state.events ?? []), ...found].sort(
    (a, b) => (a.t === b.t ? 0 : a.t > b.t ? -1 : 1) || naturalCompare(a.task, b.task) || (a.kind < b.kind ? -1 : a.kind > b.kind ? 1 : 0),
  );
  state.eventsLeftOut += Math.max(all.length - VIEW_ROWS.events, 0);
  state.events = all.slice(0, VIEW_ROWS.events);
  state.version += 1;
}

/** The later of two times in the board's own form; either when the other is undefined. */
function later(a: string | undefined, b: string | undefined): string | undefined {
  if (a === undefined) return b;
  if (b === undefined) return a;
  return b > a ? b : a;
}

/** When a task's grant is due to be read: never read, the task changed, the grant expired, or ten minutes on. */
function grantDueAt(memo: GrantMemo | undefined, task: TaskFacts): number {
  if (!memo || memo.updatedRaw !== task.updatedRaw) return Number.NEGATIVE_INFINITY;
  let at = memo.readAt + READER.grantEveryMs;
  const expires = memo.expiresAt;
  if (expires !== undefined && memo.readAt < expires) at = Math.min(at, expires);
  return at;
}

/**
 * Whether a read that rides with a full read is due (CC-35, the task facts): never read, read
 * five minutes ago, or a minute ago when the app asked for a refresh.
 */
function dueAt(at: number | undefined, start: number, refresh: boolean): boolean {
  return at === undefined || start - at >= READER.configEveryMs || (refresh && start - at > READER.configRefreshMs);
}
