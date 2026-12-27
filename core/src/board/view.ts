// A board's view: what the reader holds of one board, bounded, in the shape board.view
// answers (PROTOCOL.md, "A board's view").
//
// The board's answers are cut down to facts as they arrive, so the reader never holds
// more of a board than the view can show: each text cleaned and cut to its length with
// an ellipsis, each time in ISO 8601. The view is built from those facts, its lists
// sorted, capped and saying how many rows they left out, so that one board's view
// encodes to under 272 KiB whatever the board holds. Its revision is a hash of
// its JSON: the same view always has the same revision, and another view another one.

import { createHash } from "node:crypto";
import {
  ACCESS_MODES,
  type EVENT_KINDS,
  PAGE_ROWS,
  PAGE_TEXT,
  PLAN_COUNTS,
  PLAN_STATES,
  POLICIES,
  PRIORITIES,
  RISKS,
  SIGNALS,
  SPEC_FIELDS,
  type STATE_COUNTS,
  VIEW_LEFT_OUT_IDS,
  VIEW_ROWS as ROWS,
  VIEW_TEXT as TEXT,
  type ViewStatus,
} from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { redact } from "../runtime/index.ts";

/** The board's task states (packages/contracts/src/states.ts:14), and each one's count in a view. */
const COUNTED: Record<string, (typeof STATE_COUNTS)[number]> = {
  Triage: "triage",
  Todo: "todo",
  "In Progress": "in_progress",
  "In Review": "in_review",
  Done: "done",
  Canceled: "canceled",
};

type Priority = (typeof PRIORITIES)[number];
type Mode = (typeof ACCESS_MODES)[number];
type Risk = (typeof RISKS)[number];
type Policy = (typeof POLICIES)[number];
type PlanState = (typeof PLAN_STATES)[number];
export type SpecField = (typeof SPEC_FIELDS)[number];
export type EventKind = (typeof EVENT_KINDS)[number];

/**
 * At most so many rows, and how many were left out. The lists notifications read (the tasks
 * In Progress and In Review, and the access requests) carry the ids of the rows they left
 * out too, in the list's order, at most VIEW_LEFT_OUT_IDS, and only when they left some out.
 */
export type Rows<Row> = { rows: Row[]; left_out: number; left_out_ids?: string[] };
export type GrantZone = { id: string; mode: Mode; expires?: string };
export type GrantView =
  | { state: "unread" }
  | { state: "none" }
  | { state: "granted"; expires?: string; zones: Rows<GrantZone> };
export type InProgressRow = {
  id: string;
  title: string;
  plan_id?: string;
  plan_item?: string;
  grant: GrantView;
  // CC-72: the card flags GET task-facts gives a task In Progress.
  signals?: Signal[];
  open_prs?: number;
};
export type InReviewRow = { id: string; title: string; updated_at?: string; signals?: Signal[]; open_prs?: number };
export type TodoRow = { id: string; title: string; priority: Priority; created_at?: string };
export type RequestRow = {
  id: string;
  task_id: string;
  task_title?: string;
  task_non_goals?: string;
  zone_id: string;
  zone_name?: string;
  mode: Mode;
  reason: string;
  alternative: string;
  requested_by: string;
  created_at?: string;
};
export type ZoneRow = { id: string; name: string; risk: Risk; owner: string; default_policy: Policy; path_count: number };
export type PlanRow = {
  id: string;
  title: string;
  state: PlanState;
  counts: Record<(typeof PLAN_COUNTS)[number], number>;
  current_phase?: string;
};
export type StateCounts = Record<(typeof STATE_COUNTS)[number], number>;
/** What happened on the board, from one of its own events (CC-32). */
export type EventRow = { t: string; kind: EventKind; task_id: string; task_title?: string; zone_name?: string; mode?: Mode };

/** One board's view, as board.view answers it. A list is absent until it has been read once. */
export type BoardView = {
  board: string;
  status: ViewStatus;
  message?: string;
  until?: string;
  last_ok_at?: string;
  counts?: StateCounts;
  in_progress?: Rows<InProgressRow>;
  in_review?: Rows<InReviewRow>;
  todo?: Rows<TodoRow>;
  requests?: Rows<RequestRow>;
  zones?: Rows<ZoneRow>;
  plans?: Rows<PlanRow>;
  events?: Rows<EventRow>;
};

// --- Facts: the board's answers, cut down as they arrive -------------------------------

export type TaskFacts = {
  id: string;
  /** Whether the id can name a path under the board, as tasks/<id>/grant. */
  plain: boolean;
  title: string;
  state: string;
  nonGoals?: string;
  priority: Priority;
  created?: number;
  updated?: number;
  /** The board's own updated_at, compared as it is to tell when the task changed. */
  updatedRaw: string;
  planId?: string;
  planItem?: string;
  // What the board's lists filter by and count as stuck (CC-31): each taken from the task as
  // it arrives, so the reader holds no more of a task than the lists can use.
  /** The zones it declares, at most PAGE_ROWS.task_zones of them, and whether each is declared for writing. */
  zones?: { id: string; write: boolean }[];
  /**
   * Who has it, as the console names a person on the board: the part of its owner's address
   * before the @, else of whoever asked for it; `unassigned` when the board names neither
   * (pow/commitcycle apps/dashboard/src/lib/use-board.ts, `person`).
   */
  owner?: string;
  /** Its declared topics, at most PAGE_ROWS.topics of them. */
  topics?: string[];
  /** The spec's answers the gate would ask for, in the gate's order (pow/commitcycle apps/api/src/rules.ts, validateSpec). */
  missing?: SpecField[];
  // The zone map and its owners' page read `zones` too, for what is live against each zone (CC-34).
  /** Its quality gate, for the gates the board's settings say are in use (CC-34). */
  gate?: string;
};
export type RequestFacts = {
  id: string;
  taskId: string;
  zoneId: string;
  mode: Mode;
  reason: string;
  alternative: string;
  requestedBy: string;
  created?: number;
  /** The board's own created_at, as it wrote it: a time on the board's clock. */
  createdRaw?: string;
};
export type ZoneFacts = { id: string; name: string; risk: Risk; owner: string; policy: Policy; paths: number };
export type PlanFacts = { id: string; title: string; state: PlanState; counts: PlanRow["counts"]; phase?: string };
/**
 * One of the board's own events the reader read in its feed that says what happened (CC-32):
 * its time as the board wrote it, in the board's own form, what happened, the task it names,
 * and for a decision the zone's name and the mode, as the event's reason words them. Nothing
 * else of the event is kept: not its reason, not who did it.
 */
export type EventFacts = { t: string; kind: EventKind; task: string; zone?: string; mode?: Mode };
export type GrantFacts = {
  expires?: number;
  /** The zones the view can show, soonest to expire first. */
  zones: { id: string; mode: Mode; expires?: number }[];
  zonesLeftOut: number;
  /** What a task's page shows of the grant besides (CC-35): no view shows it. */
  details?: GrantDetails;
  /**
   * Every zone the grant names, at most PAGE_ROWS.zones, whatever the view shows: the zone
   * map says which tasks hold write access on each (CC-34). Undefined in a grant made by
   * hand, whose `zones` are then all of them.
   */
  named?: string[];
};

/** An id that can be a path segment under the board: no dot segment, nothing to escape. */
const PLAIN_ID = /^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$/;
const ISO = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z$/;
/** Lone halves of a surrogate pair, which JSON would write as six bytes each. */
const LONE_SURROGATE = /[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/g;
/** Control characters but the newline and the tab. JSON writes the C0 ones as six bytes each. */
const CONTROL = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F]/g;
const SPACES = /[\s\u0000-\u001F\u007F-\u009F]+/g;

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const oneOf = <T extends string>(values: readonly T[], value: unknown): value is T =>
  typeof value === "string" && (values as readonly string[]).includes(value);

/** `text` cut to `max` code units, its last one an ellipsis when anything was cut. */
export function ellipsize(text: string, max: number): string {
  if (text.length <= max) return text;
  return `${cut(text, max - 1).trimEnd()}…`;
}

/**
 * One line of the board's text: keys and poll tokens redacted, every run of spaces and
 * control characters one space, cut to `max` with an ellipsis. Undefined when it is not text.
 */
export function line(value: unknown, max: number): string | undefined {
  if (typeof value !== "string") return undefined;
  return ellipsize(redact(value).replace(LONE_SURROGATE, "\uFFFD").replace(SPACES, " ").trim(), max);
}

/** Text of several lines, such as a task's non-goals: as `line`, but lines are kept. */
export function paragraph(value: unknown, max: number): string | undefined {
  if (typeof value !== "string") return undefined;
  const text = redact(value).replace(LONE_SURROGATE, "\uFFFD").replace(/\r\n?/g, "\n").replace(CONTROL, " ").trim();
  return ellipsize(text, max);
}

/** A time the board wrote, in milliseconds; undefined when it is not one ISO 8601 can hold. */
export function timeOf(value: unknown): number | undefined {
  if (typeof value !== "string") return undefined;
  const ms = Date.parse(value);
  if (Number.isNaN(ms) || !ISO.test(new Date(ms).toISOString())) return undefined;
  return ms;
}

const iso = (ms: number | undefined) => (ms === undefined ? undefined : new Date(ms).toISOString());

/** The list an answer carries in `field`, or null when the answer has none. */
function listIn(body: unknown, field: string): unknown[] | null {
  const list = isObject(body) ? body[field] : undefined;
  return Array.isArray(list) ? list : null;
}

/** GET tasks: `{tasks: Task[]}`. Null when the answer is not that. */
export function tasksFrom(body: unknown): TaskFacts[] | null {
  const list = listIn(body, "tasks");
  if (!list) return null;
  const tasks: TaskFacts[] = [];
  for (const item of list) {
    if (!isObject(item) || typeof item.id !== "string" || typeof item.state !== "string") continue;
    // An id shaped like a key is not plain: it is redacted, as everywhere else.
    const plain = PLAIN_ID.test(item.id) && redact(item.id) === item.id;
    tasks.push({
      id: plain ? item.id : (line(item.id, TEXT.id) ?? ""),
      plain,
      title: line(item.title, TEXT.title) ?? "",
      state: item.state,
      nonGoals: paragraph(item.non_goals, TEXT.long) || undefined,
      priority: oneOf(PRIORITIES, item.priority) ? item.priority : "none",
      created: timeOf(item.created_at),
      updated: timeOf(item.updated_at),
      updatedRaw: typeof item.updated_at === "string" ? item.updated_at : "",
      planId: line(item.plan_id, TEXT.id) || undefined,
      planItem: line(item.plan_item, TEXT.id) || undefined,
      ...listFacts(item),
      ...gateOf(item),
    });
  }
  return tasks;
}

/** Text the gate counts as an answer: a string with more than spaces in it. */
const answered = (value: unknown) => typeof value === "string" && value.trim() !== "";

/**
 * What the board's lists read of a task besides what a view does (CC-31): its zones, who has
 * it, its topics, and the spec's answers the gate would ask for, as validateSpec asks them.
 */
function listFacts(item: Record<string, unknown>): Pick<TaskFacts, "zones" | "owner" | "topics" | "missing"> {
  const declared = Array.isArray(item.affected_zones) ? item.affected_zones : null;
  const zones = (declared ?? [])
    .filter((zone): zone is Record<string, unknown> => isObject(zone) && typeof zone.id === "string")
    .slice(0, PAGE_ROWS.task_zones)
    .map((zone) => ({ id: line(zone.id, TEXT.id) ?? "", write: zone.mode === "write" }));
  // The console's `person(t.owner ?? t.requested_by)`: an empty name reads as unassigned too.
  const who = typeof item.owner === "string" ? item.owner : typeof item.requested_by === "string" ? item.requested_by : "";
  const owner = line(who.split("@")[0], TEXT.person) || "unassigned";
  const topics = (Array.isArray(item.topics) ? item.topics : [])
    .map((topic) => line(topic, TEXT.id) ?? "")
    .filter((topic) => topic !== "")
    .slice(0, PAGE_ROWS.topics);
  const missing: SpecField[] = [];
  if (!answered(item.goal)) missing.push("goal");
  if (!answered(item.non_goals)) missing.push("non_goals");
  if (!Array.isArray(item.acceptance_criteria) || item.acceptance_criteria.length === 0) missing.push("acceptance_criteria");
  if (!declared) missing.push("affected_zones");
  return { zones, owner, topics, missing };
}

/** A task's quality gate, as the board's task carries it (CC-34). */
function gateOf(item: Record<string, unknown>): Pick<TaskFacts, "gate"> {
  const gate = line(item.quality_gate, PAGE_TEXT.name) || undefined;
  return gate ? { gate } : {};
}

/**
 * GET tasks/<id>: `{task: Task}`, the task named `id`. Null when the answer is not that, or
 * names another task.
 */
export function taskFrom(body: unknown, id: string): TaskFacts | null {
  if (!isObject(body) || !isObject(body.task)) return null;
  const task = tasksFrom({ tasks: [body.task] })?.[0];
  return task && task.plain && task.id === id ? task : null;
}

/** GET access-requests?state=pending: `{requests: AccessRequest[]}`, the pending ones kept. */
export function requestsFrom(body: unknown): RequestFacts[] | null {
  const list = listIn(body, "requests");
  if (!list) return null;
  const requests: RequestFacts[] = [];
  for (const item of list) {
    if (!isObject(item) || item.state !== "pending" || !oneOf(ACCESS_MODES, item.mode)) continue;
    if (typeof item.id !== "string" || typeof item.task_id !== "string" || typeof item.zone_id !== "string") continue;
    requests.push({
      id: line(item.id, TEXT.id) ?? "",
      taskId: line(item.task_id, TEXT.id) ?? "",
      zoneId: line(item.zone_id, TEXT.id) ?? "",
      mode: item.mode,
      reason: paragraph(item.reason, TEXT.long) ?? "",
      alternative: paragraph(item.alternative, TEXT.long) ?? "",
      requestedBy: line(item.requested_by, TEXT.person) ?? "",
      created: timeOf(item.created_at),
      createdRaw: typeof item.created_at === "string" ? item.created_at : "",
    });
  }
  return requests;
}

/**
 * GET zones: `{zones: ZoneRecord[]}`. A risk or a policy this core does not know reads as
 * the strictest, as the board's own store reads a policy it does not know (d1.ts:651-657).
 */
export function zonesFrom(body: unknown): ZoneFacts[] | null {
  const list = listIn(body, "zones");
  if (!list) return null;
  const zones: ZoneFacts[] = [];
  for (const item of list) {
    if (!isObject(item) || typeof item.zone_id !== "string") continue;
    zones.push({
      id: line(item.zone_id, TEXT.id) ?? "",
      name: line(item.name, TEXT.name) ?? "",
      risk: oneOf(RISKS, item.risk) ? item.risk : "high",
      owner: line(item.owner, TEXT.person) ?? "",
      policy: oneOf(POLICIES, item.default_policy) ? item.default_policy : "deny",
      paths: Array.isArray(item.paths) ? item.paths.length : 0,
    });
  }
  return zones;
}

/** GET plans: `{plans: PlanSummary[]}`. A count the board leaves out reads as 0. */
export function plansFrom(body: unknown): PlanFacts[] | null {
  const list = listIn(body, "plans");
  if (!list) return null;
  const plans: PlanFacts[] = [];
  for (const item of list) {
    if (!isObject(item) || typeof item.id !== "string" || !oneOf(PLAN_STATES, item.state)) continue;
    const given = isObject(item.counts) ? item.counts : {};
    const counts = Object.fromEntries(
      PLAN_COUNTS.map((key) => {
        const n = given[key];
        return [key, typeof n === "number" && Number.isSafeInteger(n) && n >= 0 ? n : 0];
      }),
    ) as PlanRow["counts"];
    plans.push({
      id: line(item.id, TEXT.id) ?? "",
      title: line(item.title, TEXT.title) ?? "",
      state: item.state,
      counts,
      phase: line(item.current_phase, TEXT.title) || undefined,
    });
  }
  return plans;
}

/**
 * GET tasks/<id>/grant: `{grant}`, or `{grant: null}` when the task holds none.
 * Undefined when the answer is neither.
 */
export function grantFrom(body: unknown): GrantFacts | null | undefined {
  if (!isObject(body) || !Object.hasOwn(body, "grant")) return undefined;
  if (body.grant === null) return null;
  if (!isObject(body.grant)) return undefined;
  const zones = (Array.isArray(body.grant.zones) ? body.grant.zones : [])
    .filter((zone): zone is Record<string, unknown> => isObject(zone) && typeof zone.id === "string" && oneOf(ACCESS_MODES, zone.mode))
    .map((zone) => ({ id: line(zone.id, TEXT.id) ?? "", mode: zone.mode as Mode, expires: timeOf(zone.expires) }))
    .sort((a, b) => soonestFirst(a.expires, b.expires) || naturalCompare(a.id, b.id));
  return {
    expires: timeOf(body.grant.expires),
    zones: zones.slice(0, ROWS.grant_zones),
    zonesLeftOut: Math.max(zones.length - ROWS.grant_zones, 0),
    details: grantDetailsFrom(body.grant),
    named: zones.slice(0, PAGE_ROWS.zones).map((zone) => zone.id),
  };
}

// --- Order ------------------------------------------------------------------------------

/** Ids in their natural order: CC-9 before CC-10. A total order, so a view is built one way only. */
export function naturalCompare(a: string, b: string): number {
  if (a === b) return 0;
  const left = a.match(/\d+|\D+/g) ?? [];
  const right = b.match(/\d+|\D+/g) ?? [];
  for (let i = 0; i < Math.min(left.length, right.length); i++) {
    const x = left[i] ?? "";
    const y = right[i] ?? "";
    if (x === y) continue;
    if (/^\d/.test(x) && /^\d/.test(y)) {
      const xs = x.replace(/^0+/, "");
      const ys = y.replace(/^0+/, "");
      if (xs.length !== ys.length) return xs.length < ys.length ? -1 : 1;
      if (xs !== ys) return xs < ys ? -1 : 1;
      return x.length < y.length ? -1 : 1;
    }
    return x < y ? -1 : 1;
  }
  if (left.length !== right.length) return left.length < right.length ? -1 : 1;
  return a < b ? -1 : 1;
}

/** Later times first; no time last. */
function newestFirst(a: number | undefined, b: number | undefined): number {
  if (a === b) return 0;
  if (a === undefined) return 1;
  if (b === undefined) return -1;
  return a > b ? -1 : 1;
}

/** Earlier times first; no time last. */
function soonestFirst(a: number | undefined, b: number | undefined): number {
  if (a === b) return 0;
  if (a === undefined) return 1;
  if (b === undefined) return -1;
  return a < b ? -1 : 1;
}

const PRIORITY_RANK: Record<Priority, number> = { urgent: 0, high: 1, medium: 2, low: 3, none: 4 };
const PLAN_RANK: Record<PlanState, number> = { active: 0, draft: 1, closed: 2 };

function capped<Fact, Row>(facts: readonly Fact[], max: number, row: (fact: Fact) => Row): Rows<Row> {
  return { rows: facts.slice(0, max).map(row), left_out: Math.max(facts.length - max, 0) };
}

/**
 * As `capped`, with the ids of the first VIEW_LEFT_OUT_IDS facts it left out, in order, when
 * it left any out: what the app's notifications tell new and gone by beyond the rows (CC-7).
 */
function cappedWithIds<Fact extends { id: string }, Row>(facts: readonly Fact[], max: number, row: (fact: Fact) => Row): Rows<Row> {
  const list = capped(facts, max, row);
  if (list.left_out > 0) list.left_out_ids = facts.slice(max, max + VIEW_LEFT_OUT_IDS).map((fact) => fact.id);
  return list;
}

/** The tasks In Progress, most recently updated first: every one, which a view lists the first of. */
function sortedInProgress(tasks: readonly TaskFacts[]): TaskFacts[] {
  return tasks
    .filter((task) => task.state === "In Progress")
    .sort((a, b) => newestFirst(a.updated, b.updated) || naturalCompare(a.id, b.id));
}

/** The tasks In Progress, most recently updated first: the first `limit`, which a view lists. */
export function shownInProgress(tasks: readonly TaskFacts[], limit: number = ROWS.in_progress): TaskFacts[] {
  return sortedInProgress(tasks).slice(0, limit);
}

// --- The view ---------------------------------------------------------------------------

export type ViewInput = {
  board: string;
  status: ViewStatus;
  message?: string;
  /** While paused: ISO 8601. */
  until?: string;
  /** When the last full read that worked ended. */
  lastOkAt?: number;
  tasks?: readonly TaskFacts[];
  requests?: readonly RequestFacts[];
  zones?: readonly ZoneFacts[];
  plans?: readonly PlanFacts[];
  /** The grant read for each task, by its id: none, or one. A task not here was not read yet. */
  grants: ReadonlyMap<string, GrantFacts | null>;
  /** What GET task-facts said of each task it named, by its id (CC-35): undefined until it was read. */
  reviews?: ReadonlyMap<string, ReviewFacts>;
  /**
   * What happened, from the board's own events the reader read in its feed, newest first and
   * at most VIEW_ROWS.events, and how many older ones it read and no longer holds (CC-32).
   * Undefined until the reader has followed the feed once.
   */
  events?: readonly EventFacts[];
  eventsLeftOut?: number;
  /**
   * How many rows the list of tasks In Progress, and the list of tasks In Review, hold at
   * most: the view's 30 each, or up to VIEW_ROWS_MOST when the room asked for more of one.
   */
  rows?: ViewRows;
};

/** How many rows each of a view's two lists the room can grow holds, when it asked for more. */
export type ViewRows = { inProgress?: number; inReview?: number };

export function grantView(grant: GrantFacts | null | undefined): GrantView {
  if (grant === undefined) return { state: "unread" };
  if (grant === null) return { state: "none" };
  return {
    state: "granted",
    expires: iso(grant.expires),
    zones: {
      rows: grant.zones.map((zone) => ({ id: zone.id, mode: zone.mode, expires: iso(zone.expires) })),
      left_out: grant.zonesLeftOut,
    },
  };
}

/** One board's view, every field in a fixed order and every list in a fixed order. */
export function buildView(input: ViewInput): BoardView {
  const view: BoardView = { board: input.board, status: input.status };
  // A message is the board's error text or the core's: one line, as every other text.
  if (input.message !== undefined) view.message = line(input.message, 500);
  if (input.until !== undefined) view.until = input.until;
  if (input.lastOkAt !== undefined) view.last_ok_at = iso(input.lastOkAt);

  if (input.tasks) {
    const counts: StateCounts = { triage: 0, todo: 0, in_progress: 0, in_review: 0, done: 0, canceled: 0 };
    for (const task of input.tasks) {
      const key = Object.hasOwn(COUNTED, task.state) ? COUNTED[task.state] : undefined;
      if (key) counts[key] += 1;
    }
    view.counts = counts;
    view.in_progress = cappedWithIds(sortedInProgress(input.tasks), input.rows?.inProgress ?? ROWS.in_progress, (task) => ({
      id: task.id,
      title: task.title,
      plan_id: task.planId,
      plan_item: task.planItem,
      grant: grantView(input.grants.get(task.id)),
      signals: someSignals(signalsOf(input.reviews?.get(task.id), task.state)),
      open_prs: openOf(input.reviews?.get(task.id)),
    }));
    const inReview = input.tasks
      .filter((task) => task.state === "In Review")
      .sort((a, b) => newestFirst(a.updated, b.updated) || naturalCompare(a.id, b.id));
    view.in_review = cappedWithIds(inReview, input.rows?.inReview ?? ROWS.in_review, (task) => ({
      id: task.id,
      title: task.title,
      updated_at: iso(task.updated),
      signals: someSignals(signalsOf(input.reviews?.get(task.id), task.state)),
      open_prs: openOf(input.reviews?.get(task.id)),
    }));
    const todo = input.tasks
      .filter((task) => task.state === "Todo")
      .sort(
        (a, b) =>
          PRIORITY_RANK[a.priority] - PRIORITY_RANK[b.priority] || soonestFirst(a.created, b.created) || naturalCompare(a.id, b.id),
      );
    view.todo = capped(todo, ROWS.todo, (task) => ({
      id: task.id,
      title: task.title,
      priority: task.priority,
      created_at: iso(task.created),
    }));
  }

  if (input.requests) {
    const tasks = new Map((input.tasks ?? []).map((task) => [task.id, task]));
    const zones = new Map((input.zones ?? []).map((zone) => [zone.id, zone]));
    const requests = [...input.requests].sort((a, b) => newestFirst(a.created, b.created) || naturalCompare(b.id, a.id));
    view.requests = cappedWithIds(requests, ROWS.requests, (request) => {
      const task = tasks.get(request.taskId);
      return {
        id: request.id,
        task_id: request.taskId,
        task_title: task?.title,
        task_non_goals: task?.nonGoals,
        zone_id: request.zoneId,
        zone_name: zones.get(request.zoneId)?.name,
        mode: request.mode,
        reason: request.reason,
        alternative: request.alternative,
        requested_by: request.requestedBy,
        created_at: iso(request.created),
      };
    });
  }

  if (input.zones) {
    const zones = [...input.zones].sort((a, b) => naturalCompare(a.id, b.id));
    view.zones = capped(zones, ROWS.zones, (zone) => ({
      id: zone.id,
      name: zone.name,
      risk: zone.risk,
      owner: zone.owner,
      default_policy: zone.policy,
      path_count: zone.paths,
    }));
  }

  if (input.plans) {
    const plans = [...input.plans].sort((a, b) => PLAN_RANK[a.state] - PLAN_RANK[b.state] || naturalCompare(a.id, b.id));
    view.plans = capped(plans, ROWS.plans, (plan) => ({
      id: plan.id,
      title: plan.title,
      state: plan.state,
      counts: plan.counts,
      current_phase: plan.phase,
    }));
  }

  if (input.events) {
    const tasks = new Map((input.tasks ?? []).map((task) => [task.id, task]));
    view.events = {
      rows: input.events.slice(0, ROWS.events).map((event) => ({
        t: event.t,
        kind: event.kind,
        task_id: event.task,
        task_title: tasks.get(event.task)?.title,
        zone_name: event.zone,
        mode: event.mode,
      })),
      left_out: (input.eventsLeftOut ?? 0) + Math.max(input.events.length - ROWS.events, 0),
    };
  }
  return withoutUndefined(view);
}

/** The value with every field that holds undefined left out, as JSON leaves it out. */
function withoutUndefined<T>(value: T): T {
  return JSON.parse(JSON.stringify(value)) as T;
}

/** The view's JSON as board.view writes it. */
export function encodeView(view: BoardView): string {
  return JSON.stringify(view);
}

/** The view's revision: the first 16 hex digits of the SHA-256 of its JSON. */
export function revisionOf(view: BoardView): string {
  return createHash("sha256").update(encodeView(view)).digest("hex").slice(0, 16);
}

// --- Review signals and the grant's details (CC-35) -------------------------------------

export type Signal = (typeof SIGNALS)[number];

/**
 * What GET task-facts says of one task, as the reader keeps it: how many pull requests it
 * has, whether GitHub said every one merged, whether the closing gate refused a merge the
 * board saw (meta.attention), and whether it has been in review with no pull request for
 * 14 days (meta.stale_since); and (CC-72) how many of its pull requests are open or a draft,
 * and the state its .md record says (meta.record_state). Nothing else of the answer is kept.
 */
export type ReviewFacts = { prs: number; merged: boolean; attention: boolean; stale: boolean; open: number; record?: string };

/**
 * GET task-facts: `{prs, meta}`, every pull request and every record of the board
 * (pow/commitcycle apps/api/src/routes/board-reads.ts, store.ts TaskPr and TaskMeta). What
 * each task's review signals need, by its id; null when the answer is not that.
 */
export function reviewsFrom(body: unknown): Map<string, ReviewFacts> | null {
  if (!isObject(body) || !Array.isArray(body.prs) || !Array.isArray(body.meta)) return null;
  const byTask = new Map<string, { prs: unknown[]; meta: unknown[] }>();
  const of = (row: unknown) => {
    if (!isObject(row) || typeof row.task_id !== "string") return undefined;
    let rows = byTask.get(row.task_id);
    if (!rows) {
      rows = { prs: [], meta: [] };
      byTask.set(row.task_id, rows);
    }
    return rows;
  };
  for (const pr of body.prs) of(pr)?.prs.push(pr);
  for (const meta of body.meta) of(meta)?.meta.push(meta);
  return new Map([...byTask].map(([task, rows]) => [task, reviewOf(rows.prs, rows.meta)]));
}

/** What one task's pull requests and records say of its review: a task's page reads them in its dossier. */
export function reviewOf(prs: readonly unknown[], meta: readonly unknown[]): ReviewFacts {
  const rows = prs.filter(isObject);
  const records = meta.filter(isObject);
  // The board keeps one record a task; were there more, the last would say, as the console reads them (use-board.ts, metaOf).
  const record = records.findLast((row) => hasText(row.record_state))?.record_state;
  return {
    prs: rows.length,
    // Only GitHub's word counts as a merge (pow/commitcycle lib/task-panel.ts, prSummaryOf).
    merged: rows.every((pr) => pr.state === "MERGED" && pr.verified === true),
    attention: records.some((record) => hasText(record.attention)),
    stale: records.some((record) => hasText(record.stale_since)),
    open: rows.filter((pr) => pr.state === "OPEN" || pr.state === "DRAFT").length,
    record: line(record, RECORD_STATE_MAX),
  };
}

/** The longest record state kept: a state's name is far shorter, so one cut never matches a state. */
const RECORD_STATE_MAX = 40;

/**
 * A task's signals, in the console's order and on its terms (pow/commitcycle
 * apps/dashboard/src/lib/use-board.ts, flagsFor): in review, every pull request merged, a
 * merge the closing gate refused, and no pull request 14 days into review; in any state, its
 * .md record saying another state than `state`, the board's (CC-72). How many pull requests
 * are open is a number of its own: openOf.
 */
export function signalsOf(facts: ReviewFacts | undefined, state: string): Signal[] {
  if (!facts) return [];
  const signals: Signal[] = [];
  const review = state === "In Review";
  if (review && facts.prs > 0 && facts.merged) signals.push("merged");
  if (review && facts.attention) signals.push("attention");
  if (review && facts.stale && facts.prs === 0) signals.push("no_pr");
  if (facts.record !== undefined && facts.record !== state) signals.push("diverges");
  return signals;
}

/** How many of a task's pull requests are open or a draft, or undefined for none: a row without any leaves the field out (CC-72). */
export function openOf(facts: ReviewFacts | undefined): number | undefined {
  return facts && facts.open > 0 ? facts.open : undefined;
}

/** Whether every pull request of a task in review merged, as GitHub said it: the console's merged chip counts these (CC-72). */
export function mergedInReview(facts: ReviewFacts | undefined, state: string): boolean {
  return state === "In Review" && facts !== undefined && facts.prs > 0 && facts.merged;
}

/** The signals, or undefined when there are none: a row without any leaves the field out. */
export function someSignals(signals: Signal[]): Signal[] | undefined {
  return signals.length > 0 ? signals : undefined;
}

/**
 * What a task's page shows of a grant besides its time and its zones: the branch it binds,
 * the worktree that holds it, who issued it and when (pow/commitcycle store.ts, GrantRecord).
 */
export type GrantDetails = {
  branch?: string;
  holder?: { path: string; branch?: string };
  issuedBy?: string;
  issued?: number;
};

function grantDetailsFrom(grant: Record<string, unknown>): GrantDetails {
  const holder = isObject(grant.holder) ? grant.holder : undefined;
  const path = holder ? line(holder.path, PAGE_TEXT.path) : undefined;
  return {
    branch: line(grant.branch, PAGE_TEXT.path),
    holder: path ? { path, branch: line(holder?.branch, PAGE_TEXT.path) } : undefined,
    issuedBy: line(grant.issued_by, PAGE_TEXT.person),
    issued: timeOf(grant.issued_at),
  };
}

const hasText = (value: unknown): boolean => typeof value === "string" && value.trim() !== "";

// --- A list a page at a time (CC-72) ------------------------------------------------------

/** A page of a list: its rows, how many of the list are not on it, and the place of its first row in the list, from 0, left out at 0. */
export type Page<Row> = Rows<Row> & { from?: number };

/**
 * The page `page` of a list, from 0, `size` rows a page, in the list's order. A page past the
 * list's last is its last, so a list that shrank under the page shown shows its end.
 */
export function pageOf<T>(list: readonly T[], size: number, page = 0): Page<T> {
  const last = Math.max(Math.ceil(list.length / size) - 1, 0);
  const from = Math.min(Math.max(page, 0), last) * size;
  const rows = list.slice(from, from + size);
  return { rows, left_out: list.length - rows.length, from: from > 0 ? from : undefined };
}
