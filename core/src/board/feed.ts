// The board's events feed, as the reader follows it while no window shows boards and the
// app asked it to follow (PROTOCOL.md, "Following the events feed").
//
// GET events?since=<t> answers the board's events from `t` on, inclusive, in the order of
// their `t` as text, a page of at most 1000, with `next_since`, the last row's `t`, when
// there is more (pow/commitcycle apps/api/src/routes/board-reads.ts:48-93, d1.ts:780-839).
// Two kinds of row share it. The board writes seven types itself, when the act happens,
// with its own clock, and refuses them at the door machines mirror through
// (routes/tasks.ts:84, :563-575): those are what change a board's counts. Every other row
// is a machine's: a hook's log mirrored with the `t` the machine gave it, which can be
// dated ahead of the board's clock, by an hour or more.
//
// So the reader's positions in the feed trust the board's clock only: a time moves the
// head once the board's own clock puts it more than a minute in the past, and the trail
// once it puts it more than 15 minutes in the past, for the board's own writes that land
// late (reader.ts). Nothing here reads a row's content beyond its `t`, its type and the
// task it names, and nothing of it is logged; but for the board's own events that say what
// happened, which the app's notifications announce (CC-32): of those, the head of the
// reason, up to its first " — ", tells what happened, and of a decision the zone's name and
// the mode it words. Nothing else of a reason is kept.

import { ACCESS_MODES, VIEW_TEXT } from "../protocol/messages.ts";
import { redact } from "../runtime/index.ts";
import { type EventKind, line } from "./view.ts";

/** The events the board writes itself that change what a board's view counts. */
export const BOARD_EVENTS = [
  "transition",
  "gate_passed",
  "close",
  "canceled",
  "access_requested",
  "access_approved",
  "access_denied",
] as const;
export type BoardEventType = (typeof BOARD_EVENTS)[number];

/** Whose grant changes with an event: the gate issues one, and an approval widens it. */
export const GRANT_EVENTS: ReadonlySet<string> = new Set(["gate_passed", "access_approved"]);
/** What changes the pending list. */
export const REQUEST_EVENTS: ReadonlySet<string> = new Set(["access_requested", "access_approved", "access_denied"]);

/** A time as the board's own clock writes it, `Date.prototype.toISOString`'s form. */
const CANONICAL = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/;
/** An id the reader may read as tasks/<id>: the plain ids of view.ts, never one shaped like a key. */
const PLAIN_ID = /^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$/;
/** The longest `next_since` the reader sends back: a time is 24 characters. */
const MAX_SINCE = 64;

/**
 * What one of the board's own events says happened, as the app's notifications announce it
 * (CC-32): of a decision, the zone's name and the mode as its reason words them, when it
 * does.
 */
export type FeedHappened = { kind: EventKind; zone?: string; mode?: (typeof ACCESS_MODES)[number] };

/** One row of a page, as the reader needs it. */
export type FeedRow = {
  /** The row's `t`, exactly as the board wrote it. */
  t: string;
  /** One of BOARD_EVENTS when the board wrote it; undefined for any other row. */
  board?: BoardEventType;
  /** The task the row names, when it is one the reader may read. */
  task?: string;
  /** The row, whole, to tell a row read before from a new one: board-written rows only. */
  key?: string;
  /**
   * What happened, when the board wrote the row, it names a task the reader may read, its
   * `t` is in the board's own form, and it is one of the kinds the app's notifications
   * announce (CC-32).
   */
  happened?: FeedHappened;
};

/**
 * What a row the board wrote says happened, from its type and the head of its reason, the
 * words before its first " — ", as the board writes them (pow/commitcycle apps/api/src):
 *
 * - `access_approved` and `access_denied`, "<mode> on <zone's name> — approved …"
 *   (escalation.ts:269-283): a decision;
 * - `close`, "In Review → Done" (gate.ts:796); the other rows of a close, its warnings
 *   and its override, say something else first, and are none;
 * - `gate_passed`, "In Review → In Progress — sent back: …" (gate.ts:731-743): sent back;
 *   a start from Todo and a renewal are none;
 * - `transition`, "In Progress → Todo — …" (gate.ts:883-891): paused, by a person or by the
 *   board's own janitor (autopilot.ts pauseExpired); every other move is none;
 * - `canceled`, which the board writes only for a move to Canceled (gate.ts:885).
 *
 * Undefined for anything else. The board writes no event when a grant ends.
 */
export function happenedOf(type: string, reason: unknown): FeedHappened | undefined {
  const text = typeof reason === "string" ? reason : "";
  const cut = text.indexOf(" — ");
  const head = cut >= 0 ? text.slice(0, cut) : text;
  switch (type) {
    case "access_approved":
    case "access_denied": {
      const kind = type === "access_approved" ? "approved" : "denied";
      const words = /^(read|write) on (.+)$/.exec(head);
      const zone = words ? line(words[2], VIEW_TEXT.name) : undefined;
      if (!words || !zone) return { kind };
      return { kind, zone, mode: words[1] as (typeof ACCESS_MODES)[number] };
    }
    case "close":
      return head === "In Review → Done" ? { kind: "closed" } : undefined;
    case "gate_passed":
      return head === "In Review → In Progress" ? { kind: "sent_back" } : undefined;
    case "transition":
      return head === "In Progress → Todo" ? { kind: "paused" } : undefined;
    case "canceled":
      return { kind: "canceled" };
    default:
      return undefined;
  }
}

export type FeedPage = { rows: FeedRow[]; nextSince?: string };

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** Whether a time is in the board's own form, which compares as text as it does as a time. */
export const canonical = (t: string): boolean => CANONICAL.test(t) && !Number.isNaN(Date.parse(t));

/** GET events: `{events: Event[], next_since?}`. Null when the answer is not that. */
export function feedFrom(body: unknown): FeedPage | null {
  if (!isObject(body) || !Array.isArray(body.events)) return null;
  if (body.next_since !== undefined && typeof body.next_since !== "string") return null;
  const rows: FeedRow[] = [];
  for (const item of body.events) {
    // A row without a `t` as text cannot be followed, and the board writes none.
    if (!isObject(item) || typeof item.t !== "string") continue;
    const type = typeof item.type === "string" ? item.type : "";
    const board = (BOARD_EVENTS as readonly string[]).includes(type) ? (type as BoardEventType) : undefined;
    const row: FeedRow = { t: item.t };
    if (board) {
      row.board = board;
      const task = typeof item.task_id === "string" ? item.task_id : "";
      if (PLAIN_ID.test(task) && redact(task) === task) row.task = task;
      row.key = JSON.stringify(
        ["task_id", "t", "type", "tool", "path", "zone", "result", "reason", "actor"].map((field) => item[field] ?? null),
      );
      const happened = row.task !== undefined && canonical(item.t) ? happenedOf(type, item.reason) : undefined;
      if (happened) row.happened = happened;
    }
    rows.push(row);
  }
  return body.next_since === undefined ? { rows } : { rows, nextSince: body.next_since };
}

/** `text` as a query value: every character but letters, digits, `.`, `_` and `-` percent-escaped. */
function encode(text: string): string | null {
  try {
    return encodeURIComponent(text).replace(/[!'()*~]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);
  } catch {
    // A lone surrogate, which no URL can carry.
    return null;
  }
}

/**
 * Whether a `next_since` can be sent back exactly as the board wrote it: a time the board
 * will take (it refuses one Date.parse cannot read), short enough to send, and text a URL
 * can carry.
 */
export function followable(since: string): boolean {
  return since.length <= MAX_SINCE && !Number.isNaN(Date.parse(since)) && encode(since) !== null;
}

/** The path that reads a page from `since`, inclusive: the whole log when there is none. */
export function feedPath(since: string | undefined): string {
  return since === undefined ? "events" : `events?since=${encode(since) ?? ""}`;
}

/** A time on the board's clock as the board writes one. */
export const boardTime = (ms: number): string => new Date(ms).toISOString();
