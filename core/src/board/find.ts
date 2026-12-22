// Find: what ⌘K answers (CC-24), from what the reader already holds of every paired board
// (PROTOCOL.md, "Find"). Nothing here reads a board, writes anything or keeps the query:
// one synchronous pass over memory, which ranks each task, zone and plan against the
// query and answers the first matches, at most FIND_ROWS over every board, and how many
// it left out.
//
// The order: an exact id first, or for a query of digits only, the task whose number it
// is; then a title that starts with the query; then a title word that starts with it; then
// the query anywhere in the title, or in the id of a zone or a plan. Ties go by board, then
// the most recently updated task first, then zones by name and plans by title. Case and
// diacritics do not count: "cafe" finds "Café". An empty query lists what waits for the
// owner, the tasks In Review and the pending access requests, then the tasks In Progress.
// A thing whose id the reader holds empty, as a view holds one it could not read, is never
// answered nor counted: an id is what tells two matches apart.

import { BOARD_STATUSES, FIND_KINDS, FIND_ROWS, PAGE_TEXT } from "../protocol/messages.ts";
import { line, naturalCompare, type PlanFacts, type RequestFacts, type TaskFacts, type ZoneFacts } from "./view.ts";

type Status = (typeof BOARD_STATUSES)[number];
export type FindKind = (typeof FIND_KINDS)[number];

/** What the reader holds of one board, and its status: what find searches. */
export type FindBoard = {
  board: string;
  status: Status;
  tasks?: readonly TaskFacts[];
  requests?: readonly RequestFacts[];
  zones?: readonly ZoneFacts[];
  plans?: readonly PlanFacts[];
};

/** One match, as find answers it: a task with its state, a request with its task's id. */
export type FindMatch = { board: string; kind: FindKind; id: string; title: string; state?: string; task_id?: string };

/**
 * A board and its status: in `unread`, one find could not search, nothing read of it yet or
 * its key no longer works; in `stale`, one find searched in its last good read, as its reads
 * since have failed.
 */
export type FindUnread = { board: string; status: Status };

/**
 * The matches, how many were left out, every paired board by name, those find could not
 * search, and those it searched in a read its later reads failed to replace.
 */
export type FindResult = { matches: FindMatch[]; left_out: number; paired: string[]; unread: FindUnread[]; stale: FindUnread[] };

/** The statuses of a board whose last read failed: what the reader holds of it is from before. */
const FAILED: ReadonlySet<Status> = new Set<Status>(["unreachable", "paused", "wrong_board", "too_old", "outside_perimeter", "rejected"]);

/** How well a thing matches, best first. */
const EXACT = 0;
const STARTS = 1;
const WORD = 2;
const ANYWHERE = 3;
const RANKS = 4;
const NONE = -1;

const NON_ASCII = /[^\x00-\x7F]/;
const MARKS = /\p{M}/gu;
/** What `line` makes one space of, in the facts: the query is cleaned the same way. */
const SPACES = /[\s\u0000-\u001F\u007F-\u009F]+/g;
const DIGITS = /^[0-9]+$/;
const WORD_CHAR = /[\p{L}\p{N}]/u;

/**
 * Text of the facts as find compares it: lower case, every diacritic left out. The reader
 * has already made one space of every run of them (`line`). Text in ASCII, which most ids
 * and titles are, is only lowered.
 */
function folded(text: string): string {
  const lower = text.toLowerCase();
  return NON_ASCII.test(lower) ? lower.normalize("NFD").replace(MARKS, "").normalize("NFC") : lower;
}

/** A query as find compares it: as the facts, every run of spaces one space, and trimmed. */
export function fold(query: string): string {
  return folded(query.replace(SPACES, " ").trim());
}

/** The number an id ends with, without leading zeros: "24" for CC-24 and CC-024. */
function numberOf(id: string): string | undefined {
  const end = id.length;
  let start = end;
  while (start > 0) {
    const code = id.charCodeAt(start - 1);
    if (code < 48 || code > 57) break;
    start -= 1;
  }
  if (start === end) return undefined;
  while (start < end - 1 && id.charCodeAt(start) === 48) start += 1;
  return id.slice(start, end);
}

/** Whether an id is the query, case and diacritics aside. */
function isId(id: string, q: string): boolean {
  // An ASCII id of another length cannot fold to the query: most ids are not lowered at all.
  if (id.length !== q.length && !NON_ASCII.test(id)) return false;
  return folded(id) === q;
}

/**
 * The folded titles of a list the reader holds, in its order, made by the first find after
 * the read that made the list. The reader replaces a list when it reads one and never
 * changes one it holds, so the folded copy is the list's as long as the list is held, and
 * goes with it.
 */
const foldedLists = new WeakMap<readonly object[], string[]>();

function foldedList<T extends object>(list: readonly T[], title: (thing: T) => string): string[] {
  let held = foldedLists.get(list);
  if (held === undefined || held.length !== list.length) {
    held = list.map((thing) => folded(title(thing)));
    foldedLists.set(list, held);
  }
  return held;
}

/** Whether the character before `at` ends a word: none, or one that is no letter or digit. */
function startsAWord(text: string, at: number): boolean {
  if (at === 0) return true;
  const code = text.charCodeAt(at - 1);
  if (code < 0x80) return !((code >= 0x61 && code <= 0x7a) || (code >= 0x30 && code <= 0x39) || (code >= 0x41 && code <= 0x5a));
  // A low surrogate: the character is the pair that ends here.
  const previous = code >= 0xdc00 && code <= 0xdfff && at >= 2 ? text.slice(at - 2, at) : text.charAt(at - 1);
  return !WORD_CHAR.test(previous);
}

/** How a folded title matches: it starts with the query, a word of it does, it holds it, or none. */
function titleRank(text: string, q: string): number {
  let at = text.indexOf(q);
  if (at < 0) return NONE;
  if (at === 0) return STARTS;
  while (at >= 0) {
    if (startsAWord(text, at)) return WORD;
    at = text.indexOf(q, at + 1);
  }
  return ANYWHERE;
}

/** How a zone or a plan matches: by its id exactly, by its folded name or title, or by its id anywhere. */
function namedRank(id: string, name: string, q: string): number {
  if (isId(id, q)) return EXACT;
  const rank = titleRank(name, q);
  return rank !== NONE ? rank : folded(id).includes(q) ? ANYWHERE : NONE;
}

/** Later times first; no time last. */
function newestFirst(a: number | undefined, b: number | undefined): number {
  if (a === b) return 0;
  if (a === undefined) return 1;
  if (b === undefined) return -1;
  return a > b ? -1 : 1;
}

/**
 * The matches of one rank on one board, or of one part of what an empty query lists: the
 * facts themselves, in the order the reader holds them. They are sorted, and made matches,
 * only when they are answered: a query that matches thousands sorts and makes about fifty,
 * and counts the rest.
 */
type Group = { board: FindBoard; tasks: TaskFacts[]; zones: ZoneFacts[]; plans: PlanFacts[]; requests: RequestFacts[] };

const group = (board: FindBoard): Group => ({ board, tasks: [], zones: [], plans: [], requests: [] });
const size = (g: Group) => g.tasks.length + g.zones.length + g.plans.length + g.requests.length;

/** Things by their folded name, then id. */
function byName<T extends { id: string }>(things: T[], name: (thing: T) => string): T[] {
  const names = new Map(things.map((thing) => [thing, folded(name(thing))]));
  return things.sort((a, b) => {
    const x = names.get(a)!;
    const y = names.get(b)!;
    return x < y ? -1 : x > y ? 1 : naturalCompare(a.id, b.id);
  });
}

/**
 * Up to `room` matches of a group, in order: tasks, most recently updated first; zones by
 * name; plans by title; requests, newest first.
 */
function answer(g: Group, room: number): FindMatch[] {
  const board = g.board.board;
  const out: FindMatch[] = [];
  const tasks = g.tasks.sort((a, b) => newestFirst(a.updated, b.updated) || naturalCompare(a.id, b.id));
  for (const task of tasks) {
    if (out.length >= room) return out;
    out.push({ board, kind: "task", id: task.id, title: task.title, state: line(task.state, PAGE_TEXT.name) ?? "" });
  }
  for (const zone of byName(g.zones, (z) => z.name)) {
    if (out.length >= room) return out;
    out.push({ board, kind: "zone", id: zone.id, title: zone.name });
  }
  for (const plan of byName(g.plans, (p) => p.title)) {
    if (out.length >= room) return out;
    out.push({ board, kind: "plan", id: plan.id, title: plan.title });
  }
  const requests = g.requests.sort((a, b) => newestFirst(a.created, b.created) || naturalCompare(a.id, b.id));
  for (const request of requests) {
    if (out.length >= room) return out;
    const title = g.board.tasks?.find((task) => task.id === request.taskId)?.title ?? "";
    out.push({ board, kind: "request", id: request.id, title, task_id: request.taskId });
  }
  return out;
}

/** Whether find can search a board: the reader holds its tasks, and its key still works. */
function searchable(board: FindBoard): boolean {
  return board.tasks !== undefined && board.status !== "not_paired";
}

/** Whether a thing has an id to answer it by. */
const hasId = (thing: { id: string }) => thing.id !== "";

/**
 * The matches of `query` among what the reader holds of `boards`, in order, at most `limit`
 * of them, with how many it left out, every board by name, and the boards it could not
 * search. `boards` in the order find answers them: by name.
 */
export function find(boards: readonly FindBoard[], query: string, limit: number = FIND_ROWS): FindResult {
  const most = Math.max(0, Math.min(limit, FIND_ROWS));
  const unread = boards.filter((board) => !searchable(board)).map(({ board, status }) => ({ board, status }));
  const searched = boards.filter(searchable);
  const stale = searched.filter((board) => FAILED.has(board.status)).map(({ board, status }) => ({ board, status }));
  const q = fold(query);
  const groups = q === "" ? waiting(searched) : ranked(searched, q);
  const matches: FindMatch[] = [];
  let total = 0;
  for (const g of groups) {
    if (g === undefined) continue;
    total += size(g);
    if (matches.length < most) matches.push(...answer(g, most - matches.length));
  }
  return { matches, left_out: total - matches.length, paired: boards.map((board) => board.board), unread, stale };
}

/** The groups of a query, by rank, then board; a group is made when something falls in it. */
function ranked(boards: readonly FindBoard[], q: string): (Group | undefined)[] {
  const groups: (Group | undefined)[] = new Array(RANKS * boards.length);
  const number = DIGITS.test(q) ? numberOf(q) : undefined;
  boards.forEach((board, index) => {
    const at = (rank: number) => {
      const slot = rank * boards.length + index;
      let g = groups[slot];
      if (g === undefined) {
        g = group(board);
        groups[slot] = g;
      }
      return g;
    };
    const tasks = board.tasks ?? [];
    const titles = foldedList(tasks, (task) => task.title);
    tasks.forEach((task, i) => {
      if (!hasId(task)) return;
      const exact = isId(task.id, q) || (number !== undefined && numberOf(task.id) === number);
      const rank = exact ? EXACT : titleRank(titles[i]!, q);
      if (rank !== NONE) at(rank).tasks.push(task);
    });
    const zones = board.zones ?? [];
    const names = foldedList(zones, (zone) => zone.name);
    zones.forEach((zone, i) => {
      if (!hasId(zone)) return;
      const rank = namedRank(zone.id, names[i]!, q);
      if (rank !== NONE) at(rank).zones.push(zone);
    });
    const plans = board.plans ?? [];
    const planTitles = foldedList(plans, (plan) => plan.title);
    plans.forEach((plan, i) => {
      if (!hasId(plan)) return;
      const rank = namedRank(plan.id, planTitles[i]!, q);
      if (rank !== NONE) at(rank).plans.push(plan);
    });
  });
  return groups;
}

/**
 * What an empty query lists: what waits for the owner, the tasks In Review then the pending
 * access requests, then the tasks In Progress; each part by board, the most recent first.
 */
function waiting(boards: readonly FindBoard[]): Group[] {
  const inReview = boards.map(group);
  const requests = boards.map(group);
  const inProgress = boards.map(group);
  boards.forEach((board, index) => {
    for (const task of board.tasks ?? []) {
      if (!hasId(task)) continue;
      if (task.state === "In Review") inReview[index]!.tasks.push(task);
      else if (task.state === "In Progress") inProgress[index]!.tasks.push(task);
    }
    requests[index]!.requests.push(...(board.requests ?? []).filter(hasId));
  });
  return [...inReview, ...requests, ...inProgress];
}
