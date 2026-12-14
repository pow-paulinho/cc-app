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
// task it names, and nothing of it is logged.

import { redact } from "../runtime/index.ts";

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
};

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
