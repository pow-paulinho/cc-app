// The board's lists (CC-31): a paired board as the console's board lists it, every column's
// rows with its count, the console's filters and its stat chips, from what the reader
// already holds of the board (PROTOCOL.md, "The board's lists"). Nothing here reads a board,
// writes anything or keeps the filters: one pass over memory, which the reader keeps until
// what it holds or the filters asked for change.
//
// The filters are the console's (pow/commitcycle apps/dashboard/src/lib/use-board.ts), and
// compose as its do: text, zone, owner, topic, plan, stuck and a stat chip's state, every one
// given narrowing with the others. Text matches the task's id and title as find compares text,
// case and diacritics aside. The stat chips count the whole board, filters or none, as the
// console's do. The filters' choices are what the board's tasks use, as the console's are.
//
// Each column is listed a page at a time (CC-72), every row on some page: the app names the
// page of each column it shows, and the core lists that page from what it holds, with no read
// of its own. The console's card flags and its merged chip come from GET task-facts, which
// the reader reads for the whole board at once: a row carries the flags that apply to it, and
// the merged chip and filter appear once the facts have been read.
//
// Stuck is the console's: a Todo the gate would refuse, or a task In Progress with no grant
// behind it, where an unread grant is not "no grant". The gate's rules decide it, the board's
// own, through the core's copy of them (CC-85, gate-rules.ts). The core has not read every
// reason the gate refuses for: it reads the pending access requests and not the approved ones,
// so a Todo whose high-risk zone has an access request pending is stuck, and one with none,
// which may hold an approval the core has not read, is not. Zones are read only while a window
// shows boards: until they are, a zone the zone map does not hold is not known as such.

import { createHash } from "node:crypto";
import {
  BOARD_LIST_ROWS as ROWS,
  BOARD_LIST_STATES,
  type PRIORITIES,
  type STATE_COUNTS,
  type STUCK_REASONS,
  type ViewStatus,
} from "../protocol/messages.ts";
import { fold } from "./find.ts";
import { type AccessRequest, pendingRecordsOf, pendingRequest, type ZoneRecord, zoneRecordsOf, zoneRefusal } from "./gate-rules.ts";
import {
  type GrantFacts,
  mergedInReview,
  naturalCompare,
  openOf,
  type Page,
  pageOf,
  type PlanFacts,
  type RequestFacts,
  type ReviewFacts,
  type Signal,
  signalsOf,
  someSignals,
  type SpecField,
  type TaskFacts,
  type ZoneFacts,
} from "./view.ts";

type State = (typeof BOARD_LIST_STATES)[number];
type StateKey = (typeof STATE_COUNTS)[number];
type Priority = (typeof PRIORITIES)[number];
type StuckReason = (typeof STUCK_REASONS)[number];

/** What the app asks the lists to narrow to, as board.list's `filters` holds it. */
export type ListFilters = {
  query?: string;
  zone?: string;
  no_zone?: boolean;
  owner?: string;
  topic?: string;
  plan?: string;
  stuck?: boolean;
  state?: State;
  /** CC-72: the tasks in review whose pull requests all merged, as the console's chip narrows them. */
  merged?: boolean;
};

/** The page of each column to list, from 0, as board.list's `pages` holds it (CC-72): a column not named lists its first. */
export type ListPages = Partial<Record<StateKey, number>>;

export type Rows<Row> = { rows: Row[]; left_out: number };
export type Stuck = { why: StuckReason; zone?: string; missing?: SpecField[] };
export type ListRow = {
  id: string;
  title: string;
  priority: Priority;
  owner: string;
  plan_id?: string;
  plan_item?: string;
  zones: Rows<string>;
  topics: Rows<string>;
  updated_at?: string;
  stuck?: Stuck;
  grant?: { state: "unread" | "none" | "granted"; expires?: string };
  // CC-72: the console's card flags.
  signals?: Signal[];
  open_prs?: number;
};
/** The stat chips' counts: `merged` once GET task-facts has been read (CC-72). */
export type ListStats = { open: number; in_review: number; merged?: number; in_progress: number; todo: number; triage: number };
export type ListOptions = {
  zones: Rows<{ id: string; name?: string }>;
  owners: Rows<string>;
  topics: Rows<string>;
  plans: Rows<{ id: string; title?: string }>;
};

/**
 * One board's lists, as board.list answers them. `total`, `shown`, `stats`, `columns` and
 * `options` are absent until the board's tasks have been read once.
 */
export type BoardList = {
  board: string;
  status: ViewStatus;
  last_ok_at?: string;
  filters: ListFilters;
  /** The pages asked for, as the request named them (CC-72). */
  pages?: ListPages;
  total?: number;
  shown?: number;
  stats?: ListStats;
  columns?: Record<StateKey, Page<ListRow>>;
  options?: ListOptions;
};

/** What the reader holds of one board: what the lists are made of. */
export type ListInput = {
  board: string;
  status: ViewStatus;
  /** When the last full read that worked ended. */
  lastOkAt?: number;
  tasks?: readonly TaskFacts[];
  requests?: readonly RequestFacts[];
  zones?: readonly ZoneFacts[];
  plans?: readonly PlanFacts[];
  /** A task's grant as the reader last read it: none, one, or undefined when it has not read it. */
  grant: (task: string) => GrantFacts | null | undefined;
  /** What GET task-facts said of each task it named, by its id (CC-72): undefined until it was read. */
  reviews?: ReadonlyMap<string, ReviewFacts>;
};

/** Each state's key in `columns`, as in a view's counts. */
const KEYS: Record<State, StateKey> = {
  Triage: "triage",
  Todo: "todo",
  "In Progress": "in_progress",
  "In Review": "in_review",
  Done: "done",
  Canceled: "canceled",
};
const isState = (state: string): state is State => Object.hasOwn(KEYS, state);

const PRIORITY_RANK: Record<Priority, number> = { urgent: 0, high: 1, medium: 2, low: 3, none: 4 };

const iso = (ms: number | undefined) => (ms === undefined ? undefined : new Date(ms).toISOString());

/** Later times first; no time last. */
function newestFirst(a: number | undefined, b: number | undefined): number {
  if (a === b) return 0;
  if (a === undefined) return 1;
  if (b === undefined) return -1;
  return a > b ? -1 : 1;
}

/** Earlier times first; no time last. */
function oldestFirst(a: number | undefined, b: number | undefined): number {
  if (a === b) return 0;
  if (a === undefined) return 1;
  if (b === undefined) return -1;
  return a < b ? -1 : 1;
}

/**
 * Each column's order: Triage as the board lists it, the oldest asked for first; Todo by
 * priority, then the oldest first, as a view's; In Progress and In Review the most recently
 * updated first, as a view's; Done and Canceled the most recently updated first, as the
 * console's Done. Ties go by id.
 */
const ORDER: Record<State, (a: TaskFacts, b: TaskFacts) => number> = {
  Triage: (a, b) => oldestFirst(a.created, b.created) || naturalCompare(a.id, b.id),
  Todo: (a, b) =>
    PRIORITY_RANK[a.priority] - PRIORITY_RANK[b.priority] || oldestFirst(a.created, b.created) || naturalCompare(a.id, b.id),
  "In Progress": (a, b) => newestFirst(a.updated, b.updated) || naturalCompare(a.id, b.id),
  "In Review": (a, b) => newestFirst(a.updated, b.updated) || naturalCompare(a.id, b.id),
  Done: (a, b) => newestFirst(a.updated, b.updated) || naturalCompare(a.id, b.id),
  Canceled: (a, b) => newestFirst(a.updated, b.updated) || naturalCompare(a.id, b.id),
};

function capped<T>(list: readonly T[], max: number): Rows<T> {
  return { rows: list.slice(0, max), left_out: Math.max(list.length - max, 0) };
}

/**
 * What the board's rules are asked with, for the lists: the zone map and the pending access
 * requests the reader holds, in the copy's own types (gate-rules.ts), and the time of the read
 * they are of. The requests are pending, so never decided, and no approval among them can run
 * out: the lists do not change with the time.
 */
type Rules = { board: string; zones: ZoneRecord[] | undefined; pending: AccessRequest[]; at: Date };

/**
 * Why a task is stuck, if it is, by the board's own rules (CC-85, through gate-rules.ts): a Todo
 * whose spec misses an answer, as validateSpec says (the reader's facts, view.ts); or a zone it
 * declares that checkZoneApprovals refuses, in the gate's order, each declared zone in turn: one
 * the zone map, once read, does not hold, or a high-risk one declared for writing whose access
 * request is pending. A refusal for want of an approval with no request pending is not counted:
 * the reader does not read approved requests, so the task may hold one. Or a task In Progress
 * whose grant the reader read and found none.
 */
export function stuckOf(task: TaskFacts, rules: Rules, grant: GrantFacts | null | undefined): Stuck | undefined {
  if (task.state === "In Progress") return grant === null ? { why: "grant" } : undefined;
  if (task.state !== "Todo") return undefined;
  const missing = task.missing ?? [];
  if (missing.length > 0) return { why: "spec", missing: [...missing] };
  if (!rules.zones) return undefined;
  for (const declared of task.zones ?? []) {
    const mode = declared.write ? "write" : "read";
    if (!zoneRefusal(rules.board, task.id, { id: declared.id, mode }, rules.zones, rules.pending, rules.at)) continue;
    if (!rules.zones.some((zone) => zone.zone_id === declared.id)) return { why: "zone", zone: declared.id };
    if (pendingRequest(rules.pending, task.id, declared.id)) return { why: "approval", zone: declared.id };
  }
  return undefined;
}

/** Whether a task is kept by every filter given. `text` is its id and title, folded; `merged`, whether its pull requests all merged in review. */
function kept(task: TaskFacts, text: string, filters: ListFilters, needle: string, stuck: Stuck | undefined, merged: boolean): boolean {
  if (filters.state !== undefined && task.state !== filters.state) return false;
  if (filters.merged === true && !merged) return false;
  if (needle !== "" && !text.includes(needle)) return false;
  const zones = task.zones ?? [];
  if (filters.no_zone === true && zones.length > 0) return false;
  if (filters.zone !== undefined && filters.zone !== "" && !zones.some((zone) => zone.id === filters.zone)) return false;
  if (filters.owner !== undefined && filters.owner !== "" && (task.owner ?? "unassigned") !== filters.owner) return false;
  if (filters.topic !== undefined && filters.topic !== "" && !(task.topics ?? []).includes(filters.topic)) return false;
  if (filters.plan !== undefined && filters.plan !== "" && task.planId !== filters.plan) return false;
  if (filters.stuck === true && stuck === undefined) return false;
  return true;
}

/** One task as a column lists it, with the console's card flags its facts give it (CC-72). */
function row(task: TaskFacts, stuck: Stuck | undefined, grant: GrantFacts | null | undefined, review: ReviewFacts | undefined): ListRow {
  const zones = (task.zones ?? []).map((zone) => zone.id);
  const out: ListRow = {
    id: task.id,
    title: task.title,
    priority: task.priority,
    owner: task.owner ?? "unassigned",
    plan_id: task.planId,
    plan_item: task.planItem,
    zones: capped(zones, ROWS.row_zones),
    topics: capped(task.topics ?? [], ROWS.row_topics),
    updated_at: iso(task.updated),
    stuck,
  };
  if (task.state === "In Progress") {
    out.grant =
      grant === undefined ? { state: "unread" } : grant === null ? { state: "none" } : { state: "granted", expires: iso(grant.expires) };
  }
  out.signals = someSignals(signalsOf(review, task.state));
  out.open_prs = openOf(review);
  return out;
}

/** Strings in their natural order, each once. */
const sortedSet = (values: Iterable<string>) => [...new Set(values)].sort(naturalCompare);

/**
 * The board's lists, narrowed to `filters`: the page `pages` names of each column, at most
 * BOARD_LIST_ROWS.column rows in its order, and how many of the column are not on it; how many
 * tasks the filters keep of how many; the stat chips' counts; and the filters' choices. A task
 * whose id the reader holds empty is neither listed nor counted: its id is what opens its page.
 */
export function buildList(input: ListInput, filters: ListFilters, pages?: ListPages): BoardList {
  const list: BoardList = { board: input.board, status: input.status, last_ok_at: iso(input.lastOkAt), filters, pages };
  if (!input.tasks) return withoutUndefined(list);
  const tasks = input.tasks.filter((task) => task.id !== "" && isState(task.state));
  const rules: Rules = {
    board: input.board,
    zones: input.zones && zoneRecordsOf(input.zones),
    pending: pendingRecordsOf(input.requests ?? []),
    at: new Date(input.lastOkAt ?? 0),
  };
  const needle = fold(filters.query ?? "");

  const byState = Object.fromEntries(BOARD_LIST_STATES.map((state) => [state, [] as TaskFacts[]])) as Record<State, TaskFacts[]>;
  const stuck = new Map<TaskFacts, Stuck>();
  // The merged chip counts once the task facts have been read: before, it is unknown, not 0 (CC-72).
  const stats: ListStats = { open: 0, in_review: 0, merged: input.reviews ? 0 : undefined, in_progress: 0, todo: 0, triage: 0 };
  for (const task of tasks) {
    const state = task.state as State;
    const merged = mergedInReview(input.reviews?.get(task.id), task.state);
    if (state === "Triage" || state === "Todo" || state === "In Progress" || state === "In Review") {
      stats.open += 1;
      stats[KEYS[state] as "triage" | "todo" | "in_progress" | "in_review"] += 1;
      if (merged && stats.merged !== undefined) stats.merged += 1;
    }
    const why = stuckOf(task, rules, task.state === "In Progress" ? input.grant(task.id) : undefined);
    if (why) stuck.set(task, why);
    const text = needle === "" ? "" : fold(`${task.id} ${task.title}`);
    if (kept(task, text, filters, needle, why, merged)) byState[state].push(task);
  }

  const columns = {} as Record<StateKey, Page<ListRow>>;
  let shown = 0;
  for (const state of BOARD_LIST_STATES) {
    const sorted = byState[state].sort(ORDER[state]);
    shown += sorted.length;
    // CC-72: the page of the column asked for; one past its last is its last.
    const listed = pageOf(sorted, ROWS.column, pages?.[KEYS[state]]);
    columns[KEYS[state]] = {
      rows: listed.rows.map((task) =>
        row(task, stuck.get(task), state === "In Progress" ? input.grant(task.id) : undefined, input.reviews?.get(task.id)),
      ),
      left_out: listed.left_out,
      from: listed.from,
    };
  }

  const zoneNames = new Map((input.zones ?? []).map((zone) => [zone.id, zone.name]));
  const planTitles = new Map((input.plans ?? []).map((plan) => [plan.id, plan.title]));
  const options: ListOptions = {
    zones: capped(
      sortedSet(tasks.flatMap((task) => (task.zones ?? []).map((zone) => zone.id)).filter((id) => id !== "")).map((id) => ({
        id,
        name: zoneNames.get(id) || undefined,
      })),
      ROWS.zones,
    ),
    owners: capped(sortedSet(tasks.map((task) => task.owner ?? "unassigned")), ROWS.owners),
    topics: capped(sortedSet(tasks.flatMap((task) => task.topics ?? [])), ROWS.topics),
    plans: capped(
      sortedSet(tasks.flatMap((task) => (task.planId ? [task.planId] : []))).map((id) => ({ id, title: planTitles.get(id) || undefined })),
      ROWS.plans,
    ),
  };
  return withoutUndefined({ ...list, total: tasks.length, shown, stats, columns, options });
}

/** The value with every field that holds undefined left out, as JSON leaves it out. */
function withoutUndefined<T>(value: T): T {
  return JSON.parse(JSON.stringify(value)) as T;
}

/** The lists' JSON as board.list writes it. */
export function encodeList(list: BoardList): string {
  return JSON.stringify(list);
}

/** The lists' revision: the first 16 hex digits of the SHA-256 of their JSON. */
export function listRevision(list: BoardList): string {
  return createHash("sha256").update(encodeList(list)).digest("hex").slice(0, 16);
}
