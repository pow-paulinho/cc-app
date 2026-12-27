// The core's writes to a board (CC-29): the decisions a person confirms in the app, behind
// Touch ID or the Mac's password, one at a time. The only module that sends a board's routes
// anything but GET.
//
// What it can send is a closed list, WRITES: one row per action of the protocol's
// WRITE_ACTIONS, each mapping the action's typed fields to exactly one request under
// /v1/<tenant>/<repo>/. board.write names an action and its fields, never a method or a
// path, and nothing else in the core builds a write. The list holds CC-29's decision:
//
//   access.decide   POST access-requests/<request>/resolve
//                   {"state": "approved" | "denied", "ttl_hours": null, "channel": "mac"}
//
// which the board takes from a machine key on a board with one member, and records in the
// name of whoever paired the key, "via mac" (pow/commitcycle apps/api/src/routes/access.ts:53-171,
// escalation.ts:269-282). `ttl_hours: null` is "until the task closes", as `cycle approve`
// sends without --hours. On a board with more members the board refuses it (403), and its
// refusal is answered word for word.
//
// Each write goes once, with the board's key, on a connection of its own that is not kept
// (Bun sends a request again by itself when the pooled connection it went out on dies once
// it is written), follows no redirect, and waits at most WRITE.requestTimeoutMs for its
// whole answer. It is never sent again: not on no answer, not on a 5xx, not on anything. A
// transition sent twice meets an illegal edge, and a resolve sent twice meets "already
// decided" (escalation.ts:208-213). It counts against the board's budget, as the reads do
// (client.ts, `spend`), and is not sent while the board refuses the key or asks to be left
// alone. Its URL goes through the same check as every read's (boardUrl), which refuses
// anything outside the board's routes and /v1/mcp, and once more here.
//
// The log says which board, which action, how it ended and how long it took: never a key,
// and never the board's words.
//
// CC-38 adds a task's writes before the gate, and asking for access, each a row of its own
// at the end of WRITES and sent as the decision is:
//
//   task.create     POST tasks                         {"title", "requested_by"?}
//   task.file       POST plans/<plan>/items/<item>/tasks {"title"?}
//   task.scope      PUT tasks/<task>                   the spec fields a person changed
//   task.todo       POST tasks/<task>/transition       {"to": "Todo"}
//   task.interview  POST interview                     {"request"}
//   access.request  POST access-requests               {"task_id", "zone_id", "mode", "reason", "alternative"}
//
// (pow/commitcycle apps/api/src/routes/tasks.ts, plans.ts, drafting.ts and access.ts). The
// board answers most of them without `ok: true`, so each has its own reader of a done answer
// (READ_DONE). Only task.create says who asks, and only when the app knows the address of
// whoever paired the Mac: the board records "unknown" without it. The others record whoever
// paired the key, from the key. The interview writes nothing on the board, so a 5xx with its
// words is a refusal, and no answer never says the board may have done it.
//
// Each row names the credential its request carries (CC-37): the board's machine key, or the
// session of the person signed in on this Mac at the board's service, which the app hands the
// core in session.set (auth/sessions.ts). Every row names it: CC-29's decision and CC-38's
// rows carry the machine key. CC-37's action, after CC-38's rows, decides as that person:
//
//   access.decide.person   POST access-requests/<request>/resolve, with the person's session
//                          {"state": "approved" | "denied", "ttl_hours": 1 | 4 | 8 | null, "channel": "mac"}
//
// which the board takes from a person on any board, in their own name, for a zone they own,
// or, for a zone whose owner is `cycle init`'s placeholder, from an owner of the organization
// (access.ts:85-158). `ttl_hours` is the time box the person chose: 1, 4 or 8 hours, or null,
// until the task closes. A denial carries null, as the console sends it (Requests.vue:101-106).
// The board's 401 to it means the session is no longer live: the core forgets it, and the app,
// told, deletes its own copy.
//
// CC-40 adds the moves of a task, after it in WRITES (move-writes.ts): start, pause, cancel,
// hand in, renew the grant and send back with the machine key, each sent as the decision is;
// and a reviewer's check of a criterion and close, which carry the session of the person signed
// in on this Mac, as CC-37's decision does, and are not sent while the core holds none.
//
// CC-39 adds the writes of plans after CC-40's, in WRITES (plan-writes.ts): a new plan from
// Markdown, a change, a proposal, a task linked or taken out, with the machine key; and a
// person's steps, with the session of the person signed in at the board's service, which are
// not sent without one, and whose 401 forgets it as a decision's does. A change is previewed
// first, with `preview`: the same request with `"preview": true`, which the board answers and
// writes nothing for. A preview goes as a write does, once, within the budget, with the same
// credential, and is logged the same way.
//
// CC-41's follow CC-39's, in admin-writes.ts: the board's settings and its copy of the zone
// map, its members, its machines, a pairing code confirmed, and an invite ticket or a
// connector made (board.mint). Each row names the person's session, never the key, and some
// go to one of the board's identity routes under /v1, each naming this board: admin-writes.ts
// says which. A 401 to one of them forgets the session, as for CC-37's decision.
//
// CC-74 puts two rows between CC-39's and CC-41's, in ask-writes.ts, each with the session of the
// person signed in, not sent without one, and forgotten on a 401 as a decision's is: the ask
// amended after the gate (task.amend), and a cancel the board takes only from a person
// (task.cancel.person). And task.scope sends a title and the expected files too, the expected
// files as the board keeps them (overlap.ts, normalizeExpectedFiles), so that what is sent is
// what it holds.

import { clear } from "../auth/sessions.ts";
import {
  ACCESS_MODES,
  EXPECTED_FILE,
  PRIORITIES,
  SPEC_ROWS,
  SPEC_TEXT,
  SPEC_WHOLE_ROWS,
  SPEC_WHOLE_TEXT,
  TASK_MODES,
  TIME_BOXES,
  WRITE_ACTIONS,
  WRITE_FAILURES_MAX,
} from "../protocol/messages.ts";
import { type AskAction, ASK_WRITES, askDone, askRequest, isAskWrite } from "./ask-writes.ts";
import { isMoveWrite, type MoveAction, MOVE_WRITES, moveDone, moveRequest } from "./move-writes.ts";
import {
  isPlanWrite,
  PLAN_WRITES,
  type PlanWriteAction,
  planDone,
  planRequest,
  type PreviewAction,
  type PreviewAnswer,
  previewOf,
  previewRequest,
} from "./plan-writes.ts";
import { cut } from "../protocol/schema.ts";
import { couldNotReach } from "../network/unreachable.ts";
import { abortError, redact, type Runtime } from "../runtime/index.ts";
import { BOARD_PROTOCOL, type BoardClient, type BoardCredential, boardUrl, outsidePerimeter } from "./client.ts";
import { draftFrom, plainId, type SpecDraft } from "./page-view.ts";
// CC-73
import { overlapRowsFrom, type OverlapRow } from "./page-view.ts";
import { WINDOW_ROWS } from "../protocol/messages.ts";
import type { Rows } from "./view.ts";
import {
  ADMIN_WRITES,
  type AdminAction,
  adminDone,
  adminFields,
  identityUrl,
  nothingToSend,
  READ_FIRST,
  readFirst,
  signInFirst,
} from "./admin-writes.ts";

export type WriteAction = (typeof WRITE_ACTIONS)[number];

export const WRITE = {
  /** How long the one request may take, its body included, before it counts as no answer. */
  requestTimeoutMs: 10_000,
  /** The most UTF-16 code units of the board's own words a refusal carries, whole below that. */
  refusalMax: 2_000,
} as const;

/**
 * The credential a write's request carries: the board's machine key, or the session of the
 * person signed in at the board's service (CC-37).
 */
export type Credential = "machine" | "person";

/**
 * One write as the board takes it: the method, the path under the board, the body, and the
 * credential it carries. CC-41's rows also say where the path is, under the board or one of
 * its identity routes, and a DELETE of theirs carries no body (admin-writes.ts).
 */
export type WriteRequest = {
  method: "POST" | "PUT" | "DELETE";
  path: string;
  body?: Record<string, unknown>;
  credential: Credential;
  scope?: "board" | "identity";
};

type DecideFields = { request: string; decision: "approved" | "denied" };
type CreateFields = { title: string; requested_by?: string };
type FileFields = { plan: string; item: string; title?: string };
/** The spec fields task.scope may send: only those a person changed, at least one. */
type ScopeFields = { task: string } & Partial<{
  // CC-74
  title: string;
  goal: string;
  non_goals: string;
  acceptance_criteria: string[];
  affected_zones: { id: string; mode: (typeof ACCESS_MODES)[number] }[];
  quality_gate: string;
  mode: (typeof TASK_MODES)[number];
  topics: string[];
  priority: (typeof PRIORITIES)[number];
  // CC-74: as the board keeps them.
  expected_files: string[];
}>;
type AccessFields = { task: string; zone: string; mode: (typeof ACCESS_MODES)[number]; reason: string; alternative: string };
/** The spec fields of task.scope, in the order the board's PUT lists them (store.ts, PATCHABLE_TASK_FIELDS). */
const SCOPE_KEYS = [
  "title",
  "goal",
  "non_goals",
  "affected_zones",
  "acceptance_criteria",
  "quality_gate",
  "mode",
  "topics",
  "priority",
  "expected_files",
] as const;
type TimeBox = (typeof TIME_BOXES)[number];
type PersonDecideFields = DecideFields & { time_box: TimeBox };

/** A time box as the board's `ttl_hours`: hours, or null for until the task closes. */
const TTL_HOURS: Record<TimeBox, number | null> = { "1h": 1, "4h": 4, "8h": 8, close: null };

/** The credential a write's request carries, as its row names it. */
export function credentialOf(write: WriteRequest): Credential {
  return write.credential;
}

/**
 * Every write the core can send, by action: the one table that maps an action's fields to
 * its request. A test pins it whole: a row added here, or a request changed, fails it.
 */
export const WRITES = {
  /** Approve or deny a pending access request, from a machine key, recorded "via mac". */
  "access.decide": (fields: DecideFields): WriteRequest => ({
    method: "POST",
    path: `access-requests/${fields.request}/resolve`,
    body: { state: fields.decision, ttl_hours: null, channel: "mac" },
    credential: "machine",
  }),
  // CC-38: a task before the gate, and asking for access.
  /** A new task, in Triage: who asks only when the app knows the pairer's address. */
  "task.create": (fields: CreateFields): WriteRequest => ({
    method: "POST",
    path: "tasks",
    body: fields.requested_by === undefined ? { title: fields.title } : { title: fields.title, requested_by: fields.requested_by },
    credential: "machine",
  }),
  /** A task filed on an active plan's item; the board names it after the item without a title. */
  "task.file": (fields: FileFields): WriteRequest => ({
    method: "POST",
    path: `plans/${fields.plan}/items/${fields.item}/tasks`,
    body: fields.title === undefined ? {} : { title: fields.title },
    credential: "machine",
  }),
  /** The four answers and their properties, before the gate: only the fields sent change. */
  "task.scope": (fields: ScopeFields): WriteRequest => ({
    method: "PUT",
    path: `tasks/${fields.task}`,
    body: Object.fromEntries(SCOPE_KEYS.filter((key) => fields[key] !== undefined).map((key) => [key, fields[key]])),
    credential: "machine",
  }),
  /** Triage to Todo, where the gate can be asked. */
  "task.todo": (fields: { task: string }): WriteRequest => ({
    method: "POST",
    path: `tasks/${fields.task}/transition`,
    body: { to: "Todo" },
    credential: "machine",
  }),
  /** The board's draft of the four answers from one line; it writes nothing on the board. */
  "task.interview": (fields: { request: string }): WriteRequest => ({
    method: "POST",
    path: "interview",
    body: { request: fields.request },
    credential: "machine",
  }),
  /** An access request for a task: the board records whoever paired the key as who asks. */
  "access.request": (fields: AccessFields): WriteRequest => ({
    method: "POST",
    path: "access-requests",
    body: { task_id: fields.task, zone_id: fields.zone, mode: fields.mode, reason: fields.reason, alternative: fields.alternative },
    credential: "machine",
  }),
  // CC-37: a decision as the person signed in on this Mac.
  /**
   * Approve or deny a pending access request as the person signed in on this Mac, with their
   * session, recorded "via mac": an approval for the time box they chose, a denial for none.
   */
  "access.decide.person": (fields: PersonDecideFields): WriteRequest => ({
    method: "POST",
    path: `access-requests/${fields.request}/resolve`,
    body: {
      state: fields.decision,
      ttl_hours: fields.decision === "approved" ? TTL_HOURS[fields.time_box] : null,
      channel: "mac",
    },
    credential: "person",
  }),
  // CC-40: moving a task.
  ...MOVE_WRITES,
  // CC-39: plans.
  ...PLAN_WRITES,
  // CC-74: a task's writes as the person signed in on this Mac.
  ...ASK_WRITES,
  // CC-41: the board's settings, members, machines and the pairing code, with a person's session.
  ...ADMIN_WRITES,
} as const satisfies Record<WriteAction, (fields: never) => WriteRequest>;

/** How one write ended. */
export type WriteOutcome =
  /**
   * The board did it. `recorded_by`: the name it recorded, from its answer; `task`: the task it
   * concerns. CC-38: `item`, the plan item a task was filed on; `request`, the access request
   * it made; `draft`, the interview's draft. CC-40: `branch`, the branch a move's grant binds,
   * and `expires`, when it ends; `note_kept`, whether the board kept a hand-in's note. CC-39:
   * `plan`, the plan it made or changed, and `rev`, its revision now; `proposal`, the proposal
   * it made or decided; `failed`, the tasks whose consequence of a change could not land, in
   * the board's words. CC-41: `note`, what the board said beside it; `minted`, the ticket or
   * connector it made, which only board.mint's secret answer carries.
   */
  | {
      status: "done";
      recorded_by?: string;
      task?: string;
      item?: string;
      request?: string;
      draft?: SpecDraft;
      branch?: string;
      expires?: string;
      note_kept?: boolean;
      plan?: string;
      rev?: number;
      proposal?: number;
      failed?: { task_id: string; message: string }[];
      note?: string;
      minted?: { ticket: string; expires_at: string } | { url: string; machine: string };
      /** CC-73: the open tasks that expect or touched the files the task expects, as the intake's and the scoping's answers name them. */
      overlaps?: Rows<OverlapRow>;
    }
  /**
   * The board answered with a refusal (a 4xx; the interview's 5xx too), in its own words, whole.
   * CC-38: `failures`, its words field by field, when it gave them so.
   */
  | { status: "refused"; http: number; message: string; failures?: { field: string; message: string }[] }
  /**
   * No usable answer. `sent`: whether the request left this Mac, so the board may have done
   * it; false when the core sent nothing at all.
   */
  | { status: "failed"; sent: boolean; message: string }
  /** The core's own budget for the board is spent: nothing was sent. */
  | { status: "over_budget"; message: string };

/** An action's fields, checked again here: the request's path is built from them. */
export function request(action: WriteAction, fields: unknown): WriteRequest | null {
  if (!WRITE_ACTIONS.includes(action) || typeof fields !== "object" || fields === null) return null;
  // CC-40.
  if (isMoveWrite(action)) return moveRequest(action, fields as Record<string, unknown>);
  // CC-39.
  if (isPlanWrite(action)) return planRequest(action, fields as Record<string, unknown>);
  // CC-74.
  if (isAskWrite(action)) return askRequest(action, fields as Record<string, unknown>);
  switch (action) {
    case "access.decide": {
      const { request, decision } = fields as Record<string, unknown>;
      if (typeof request !== "string" || !plainId(request)) return null;
      if (decision !== "approved" && decision !== "denied") return null;
      return WRITES["access.decide"]({ request, decision });
    }
    // CC-38.
    case "task.create":
    case "task.file":
    case "task.scope":
    case "task.todo":
    case "task.interview":
    case "access.request":
      return taskRequest(action, fields as Record<string, unknown>);
    case "access.decide.person": {
      const { request, decision, time_box: box } = fields as Record<string, unknown>;
      if (typeof request !== "string" || !plainId(request)) return null;
      if (decision !== "approved" && decision !== "denied") return null;
      if (typeof box !== "string" || !(TIME_BOXES as readonly string[]).includes(box)) return null;
      return WRITES["access.decide.person"]({ request, decision, time_box: box as TimeBox });
    }
    default:
      // CC-41's rows take their fields once send() checked them, and read what they need first.
      return null;
  }
}

/** An action of CC-41's: admin-writes.ts. */
const isAdmin = (action: WriteAction): action is AdminAction => Object.hasOwn(ADMIN_WRITES, action);

export class Writes {
  constructor(
    private readonly runtime: Runtime,
    private readonly client: BoardClient,
  ) {}

  /**
   * Sends one write to a board, once. Throws only on an action or fields that are not one
   * the table holds, which the protocol's schema refuses first, and with an AbortError when
   * `signal` aborts. `person`: the session of the person signed in at the board's service, for
   * an action whose row names it; with none, such a write is not sent. `signedOut` hears the
   * board's 401 to that session, which it no longer takes.
   */
  async send(
    board: BoardCredential,
    action: WriteAction,
    fields: unknown,
    signal: AbortSignal,
    person?: string,
    signedOut?: (session: string) => void,
  ): Promise<WriteOutcome> {
    // CC-41's rows: admin-writes.ts, with the same session.
    if (isAdmin(action)) return this.sendAdmin(board, action, fields, signal, person, signedOut);
    const id = `${board.tenant}/${board.repo}`;
    const write = request(action, fields);
    if (!write) throw new Error("not a write the core can send");
    const asPerson = credentialOf(write) === "person";
    const url = boardUrl(board, write.path);
    const pathname = new URL(url).pathname;
    // boardUrl refuses these already: a write is checked twice.
    if (!pathname.startsWith(`/v1/${board.tenant}/${board.repo}/`) || pathname === "/v1/mcp" || pathname.startsWith("/v1/mcp/")) {
      throw new Error("not a path under the board");
    }
    const host = new URL(url).host;
    if (asPerson && !person) {
      return { status: "failed", sent: false, message: `This Mac is not signed in at ${host}, so nothing was sent.` };
    }
    const blocked = this.client.blocked(id);
    // A key the board refused says nothing of a person's session.
    if (blocked?.kind === "not_paired" && !asPerson) {
      return { status: "failed", sent: false, message: `${id} no longer accepts this Mac's key, so nothing was sent.` };
    }
    if (blocked?.kind === "paused") {
      return {
        status: "failed",
        sent: false,
        message: `${id} asked this Mac to wait until ${new Date(blocked.until).toISOString()}, so nothing was sent.`,
      };
    }
    if (!this.client.spend(board)) {
      return { status: "over_budget", message: `This Mac already sent ${id} its most requests in the last minute, so nothing was sent.` };
    }

    const started = this.runtime.monotonic();
    const bearer = asPerson ? (person as string) : board.key;
    const outcome = await this.once(url, host, board, write, signal, bearer, action, (answer) => doneOf(action, answer));
    if (asPerson && outcome.status === "refused" && outcome.http === 401) signedOut?.(bearer);
    // CC-40: a move concerns the task it names, when its answer does not say it (a check's).
    if (outcome.status === "done" && isMoveWrite(action) && outcome.task === undefined) outcome.task = (fields as { task: string }).task;
    const ms = Math.round(this.runtime.monotonic() - started);
    const how = outcome.status === "refused" ? `refused (${outcome.http})` : outcome.status;
    this.runtime.log(`write ${id}: ${action}, ${how}, ${ms} ms`);
    return outcome;
  }

  /**
   * Sends one of CC-41's writes, once, with the person's session (admin-writes.ts): nothing
   * with none. A row that reads first reads the board's copy with the key, then sends the
   * whole with the one change. Throws as send() does.
   */
  private async sendAdmin(
    board: BoardCredential,
    action: AdminAction,
    given: unknown,
    signal: AbortSignal,
    session: string | undefined,
    signedOut: ((session: string) => void) | undefined,
  ): Promise<WriteOutcome> {
    const id = `${board.tenant}/${board.repo}`;
    let fields = adminFields(action, given, board);
    if (!fields) throw new Error("not a write the core can send");
    // The URL is checked before anything is read or sent: a write is checked twice.
    // A row that reads first is probed with an empty copy: its path names no field of the copy.
    const empty = { current: { urls: [], notes: "", ci_required: [] }, map: [] };
    const probe = ADMIN_WRITES[action]({ ...empty, ...fields } as never) as WriteRequest;
    const url = (write: WriteRequest) => (write.scope === "identity" ? identityUrl(board, write.path) : boardUrl(board, write.path));
    const first = new URL(url(probe));
    if (first.pathname === "/v1/mcp" || first.pathname.startsWith("/v1/mcp/")) throw new Error("not a write the core sends");
    const host = first.host;
    if (!session) return { status: "failed", sent: false, message: signInFirst(action, board) };
    const blocked = this.client.blocked(id);
    if (blocked?.kind === "paused") {
      return {
        status: "failed",
        sent: false,
        message: `${id} asked this Mac to wait until ${new Date(blocked.until).toISOString()}, so nothing was sent.`,
      };
    }
    const started = this.runtime.monotonic();
    const path = READ_FIRST[action];
    if (path !== undefined) {
      const read = await this.client.get(board, path, signal, { timeoutMs: WRITE.requestTimeoutMs });
      if (read.kind === "over_budget") return { status: "over_budget", message: `${read.message} Nothing was sent.` };
      if (read.kind !== "ok" || read.http < 200 || read.http >= 300) {
        const why = read.kind === "ok" ? `${host} answered ${read.http}.` : read.message;
        return { status: "failed", sent: false, message: `CC could not read ${id}'s copy first: ${why} Nothing was sent.` };
      }
      fields = readFirst(action, read.body, fields);
      if (!fields) return { status: "failed", sent: false, message: `${host} answered ${path} in a shape this app cannot read, so nothing was sent.` };
      const nothing = nothingToSend(action, fields, id);
      if (nothing) return { status: "failed", sent: false, message: nothing };
    }
    const write = ADMIN_WRITES[action](fields as never) as WriteRequest;
    if (!this.client.spend(board)) {
      return { status: "over_budget", message: `This Mac already sent ${id} its most requests in the last minute, so nothing was sent.` };
    }
    const sent = fields;
    const outcome = await this.once(url(write), host, board, write, signal, session, action, (answer) => {
      const said = adminDone(action, answer, sent);
      if (said.kind === "unreadable") return null;
      const outcome: Extract<WriteOutcome, { status: "done" }> = { status: "done" };
      if (said.note !== undefined) outcome.note = said.note;
      if (said.minted !== undefined) outcome.minted = said.minted;
      return outcome;
    });
    // The board no longer takes the session: the core forgets it, as for CC-37's decision.
    if (outcome.status === "refused" && outcome.http === 401) signedOut?.(session);
    const ms = Math.round(this.runtime.monotonic() - started);
    const how = outcome.status === "refused" ? `refused (${outcome.http})` : outcome.status;
    this.runtime.log(`write ${id}: ${action}, ${how}, ${ms} ms`);
    return outcome;
  }

  /**
   * CC-39: sends a change to a plan with `"preview": true`, once, as a write goes, and answers
   * what the board says it would do: the board writes nothing for it. Throws as send() does;
   * `person` and `signedOut` are send()'s: a person's change is previewed with their session.
   */
  async preview(
    board: BoardCredential,
    action: PreviewAction,
    fields: unknown,
    signal: AbortSignal,
    person?: string,
    signedOut?: (session: string) => void,
  ): Promise<PreviewOutcome> {
    const id = `${board.tenant}/${board.repo}`;
    const write = previewRequest(action, fields);
    if (!write) throw new Error("not a preview the core can send");
    const url = boardUrl(board, write.path);
    const pathname = new URL(url).pathname;
    if (!pathname.startsWith(`/v1/${board.tenant}/${board.repo}/`) || pathname === "/v1/mcp" || pathname.startsWith("/v1/mcp/")) {
      throw new Error("not a path under the board");
    }
    const host = new URL(url).host;
    const asPerson = credentialOf(write) === "person";
    if (asPerson && !person) {
      return { status: "failed", sent: false, message: `This Mac is not signed in at ${host}, so nothing was sent.` };
    }
    const blocked = this.client.blocked(id);
    if (blocked?.kind === "not_paired" && !asPerson) {
      return { status: "failed", sent: false, message: `${id} no longer accepts this Mac's key, so nothing was sent.` };
    }
    if (blocked?.kind === "paused") {
      return {
        status: "failed",
        sent: false,
        message: `${id} asked this Mac to wait until ${new Date(blocked.until).toISOString()}, so nothing was sent.`,
      };
    }
    if (!this.client.spend(board)) {
      return { status: "over_budget", message: `This Mac already sent ${id} its most requests in the last minute, so nothing was sent.` };
    }
    const started = this.runtime.monotonic();
    const bearer = asPerson ? (person as string) : board.key;
    const outcome = await this.once(url, host, board, write, signal, bearer, action, previewOf, "A preview writes nothing on the board.");
    if (asPerson && outcome.status === "refused" && outcome.http === 401) signedOut?.(bearer);
    const ms = Math.round(this.runtime.monotonic() - started);
    const how = outcome.status === "refused" ? `refused (${outcome.http})` : outcome.status;
    this.runtime.log(`preview ${id}: ${action}, ${how}, ${ms} ms`);
    return outcome;
  }

  /**
   * The one request, and what its answer means: `read` reads a 2xx, null for a shape this
   * app cannot read. Never sent again. `mayHave`: what no usable answer leaves the board.
   */
  private async once<Done extends { status: string }>(
    url: string,
    host: string,
    board: BoardCredential,
    write: WriteRequest,
    signal: AbortSignal,
    bearer: string,
    action: WriteAction,
    read: (answer: Record<string, unknown>) => Done | null,
    said?: string,
  ): Promise<Done | Refused | Failed> {
    const controller = new AbortController();
    const timer = new AbortController();
    let late = false;
    const abort = () => controller.abort();
    if (signal.aborted) throw abortError();
    signal.addEventListener("abort", abort, { once: true });
    this.runtime.sleep(WRITE.requestTimeoutMs, timer.signal).then(
      () => {
        late = true;
        controller.abort();
      },
      () => {},
    );
    // CC-38: the interview writes nothing, so no answer never means the board did something.
    // CC-39: nor does a preview's, which says so in `said`.
    const mayHave =
      said ??
      (action === "task.interview"
        ? "The interview writes nothing on the board, so nothing changed there."
        : "The board may have done it: the page shows it after the next read.");
    const unanswered = (why: string): Failed => ({
      status: "failed",
      sent: true,
      message: `${late ? `${host} did not answer within ${WRITE.requestTimeoutMs / 1000} s, and nothing was sent again.` : why} ${mayHave}`,
    });
    try {
      let response: Response;
      try {
        response = await this.runtime.fetch(url, {
          method: write.method,
          headers: {
            authorization: `Bearer ${bearer}`,
            "cc-protocol": String(BOARD_PROTOCOL),
            accept: "application/json",
            ...(write.body === undefined ? {} : { "content-type": "application/json" }),
          },
          // CC-41: a DELETE goes without a body.
          ...(write.body === undefined ? {} : { body: JSON.stringify(write.body) }),
          redirect: "manual",
          signal: controller.signal,
          keepalive: false,
        });
      } catch (error) {
        if (signal.aborted) throw abortError();
        return unanswered(couldNotReach(host, error, ", and nothing was sent again"));
      }
      let text: string;
      try {
        text = new TextDecoder().decode(await response.arrayBuffer());
      } catch {
        if (signal.aborted) throw abortError();
        return unanswered(`${host} stopped answering midway, and nothing was sent again.`);
      }
      if (response.status >= 500 && action !== "task.interview") {
        return unanswered(`${host} answered ${response.status}, and nothing was sent again.`);
      }
      const perimeter = outsidePerimeter(response, host);
      if (perimeter) return unanswered(perimeter.message);
      let body: unknown;
      try {
        body = JSON.parse(text);
      } catch {
        return unanswered(`${host} answered ${response.status} with a body that is not JSON.`);
      }
      const answer = typeof body === "object" && body !== null && !Array.isArray(body) ? (body as Record<string, unknown>) : {};
      if (response.status >= 200 && response.status < 300) {
        return read(answer) ?? unanswered(`${host} answered ${response.status} in a shape this app cannot read.`);
      }
      // CC-38: the interview's 5xx with the board's words (no model, or none answering) is its refusal.
      if (response.status >= 500 && action === "task.interview") {
        const words = boardWords(answer, bearer);
        if (!words) return unanswered(`${host} answered ${response.status}, and nothing was sent again.`);
        return refusal(response.status, words, answer);
      }
      if (response.status >= 400 && response.status < 500) {
        const words = boardWords(answer, bearer) ?? `${board.tenant}/${board.repo} refused it (${response.status}).`;
        // CC-39: a plan's write, and its preview, is refused as a decision is: in words, whole;
        // and so is CC-41's change of an owner's administration.
        return action === "access.decide" || action === "access.decide.person" || isPlanWrite(action) || isAdmin(action)
          ? { status: "refused", http: response.status, message: words }
          : refusal(response.status, words, answer, bearer);
      }
      return unanswered(`${host} answered ${response.status}, which this app does not take as an answer.`);
    } finally {
      signal.removeEventListener("abort", abort);
      timer.abort();
    }
  }
}

type Refused = Extract<WriteOutcome, { status: "refused" }>;
type Failed = Extract<WriteOutcome, { status: "failed" }>;

/** What a preview came to (CC-39): what the board would do, or the outcomes a write has besides done. */
export type PreviewOutcome = PreviewAnswer | Exclude<WriteOutcome, { status: "done" }>;

/**
 * A write's done answer, by its action: a decision's `{"ok": true, "request": …}`, a task's
 * write's own (READ_DONE), a plan's write's own (plan-writes.ts).
 */
function doneOf(action: WriteAction, answer: Record<string, unknown>): WriteOutcome | null {
  if (isPlanWrite(action)) return planDone(action, answer);
  // CC-74: an amendment's answer is task.scope's, a person's cancel a move's.
  if (isAskWrite(action)) return askDone(action, answer);
  const read = READ_DONE[action];
  if (read) return read(answer);
  if (answer.ok !== true) return null;
  // CC-40: a move's answer names its task, and the grant it holds.
  if (isMoveWrite(action)) return { status: "done", ...moveDone(action, answer) };
  return done(answer);
}

/** A write the board did: the name it recorded, and the task it concerns, when its answer says them. */
function done(answer: Record<string, unknown>): WriteOutcome {
  const outcome: WriteOutcome = { status: "done" };
  const record = answer.request;
  if (typeof record === "object" && record !== null) {
    const { decided_by: by, task_id: task } = record as Record<string, unknown>;
    if (typeof by === "string" && by.trim() !== "") outcome.recorded_by = cut(redact(by), 100);
    if (typeof task === "string" && plainId(task)) outcome.task = task;
  }
  return outcome;
}

/**
 * The board's own words in a refusal, whole: every message of `{"failures": [{field,
 * message}]}` joined by a space, as the console and the CLI join them (Requests.vue:95-99,
 * cli protocol.ts boardSaid), else `{"error": "…"}`. Redacted, the credential the write
 * carried cleared, and cut only past WRITE.refusalMax characters.
 */
export function boardWords(answer: Record<string, unknown>, bearer: string): string | null {
  const { failures, error } = answer;
  if (Array.isArray(failures)) {
    const said = failures
      .map((failure) => (typeof failure === "object" && failure !== null ? (failure as { message?: unknown }).message : undefined))
      .filter((message): message is string => typeof message === "string" && message !== "");
    if (said.length > 0) return cut(clear(redact(said.join(" ")), bearer), WRITE.refusalMax);
  }
  if (typeof error === "string" && error !== "") return cut(clear(redact(error), bearer), WRITE.refusalMax);
  // CC-38: the interview's `problems` and `message` (routes/drafting.ts), joined as failures are.
  const problems = fieldWords(answer.problems).map((problem) => problem.message);
  if (problems.length > 0) return cut(clear(redact(problems.join(" ")), bearer), WRITE.refusalMax);
  if (typeof answer.message === "string" && answer.message.trim() !== "") return cut(clear(redact(answer.message), bearer), WRITE.refusalMax);
  return null;
}

// --- New task, scoping and asking for access (CC-38) -------------------------------------

const said = (value: unknown, max: number): value is string => typeof value === "string" && value.trim() !== "" && value.length <= max;
const texts = (value: unknown, max: number, rows: number): value is string[] =>
  Array.isArray(value) && value.length <= rows && value.every((text) => said(text, max));

/** A task's write's fields, checked again here: the path is built from them, and the body is them. */
function taskRequest(
  action: Exclude<WriteAction, "access.decide" | "access.decide.person" | MoveAction | PlanWriteAction | AskAction | AdminAction>,
  fields: Record<string, unknown>,
): WriteRequest | null {
  const id = (value: unknown): value is string => typeof value === "string" && plainId(value);
  switch (action) {
    case "task.create": {
      const { title, requested_by: by } = fields;
      if (!said(title, SPEC_TEXT.title) || (by !== undefined && !said(by, SPEC_TEXT.person))) return null;
      return WRITES["task.create"](by === undefined ? { title } : { title, requested_by: by });
    }
    case "task.file": {
      const { plan, item, title } = fields;
      if (!id(plan) || !id(item) || (title !== undefined && !said(title, SPEC_TEXT.title))) return null;
      return WRITES["task.file"](title === undefined ? { plan, item } : { plan, item, title });
    }
    case "task.scope": {
      const { task } = fields;
      if (!id(task)) return null;
      const scope: ScopeFields = { task };
      const { goal, non_goals: nonGoals, acceptance_criteria: criteria, affected_zones: zones, quality_gate: gate, mode, topics, priority } = fields;
      // CC-74: a title, and texts as long as task.spec answers whole.
      const { title, expected_files: expected } = fields;
      if (title !== undefined) {
        if (!said(title, SPEC_WHOLE_TEXT.title)) return null;
        scope.title = title;
      }
      if (goal !== undefined) {
        if (!said(goal, SPEC_WHOLE_TEXT.long)) return null;
        scope.goal = goal;
      }
      if (nonGoals !== undefined) {
        if (typeof nonGoals !== "string" || nonGoals.length > SPEC_WHOLE_TEXT.long) return null;
        scope.non_goals = nonGoals;
      }
      if (criteria !== undefined) {
        if (!texts(criteria, SPEC_WHOLE_TEXT.line, SPEC_WHOLE_ROWS.criteria)) return null;
        scope.acceptance_criteria = criteria;
      }
      if (zones !== undefined) {
        if (!Array.isArray(zones) || zones.length > SPEC_ROWS.zones) return null;
        const declared: NonNullable<ScopeFields["affected_zones"]> = [];
        for (const zone of zones) {
          if (typeof zone !== "object" || zone === null) return null;
          const { id: zoneId, mode: zoneMode } = zone as Record<string, unknown>;
          if (!id(zoneId) || (zoneMode !== "read" && zoneMode !== "write")) return null;
          declared.push({ id: zoneId, mode: zoneMode });
        }
        scope.affected_zones = declared;
      }
      if (gate !== undefined) {
        if (!said(gate, SPEC_TEXT.name)) return null;
        scope.quality_gate = gate;
      }
      if (mode !== undefined) {
        if (mode !== "standard" && mode !== "spike") return null;
        scope.mode = mode;
      }
      if (topics !== undefined) {
        if (!texts(topics, SPEC_TEXT.name, SPEC_ROWS.topics)) return null;
        scope.topics = topics;
      }
      if (priority !== undefined) {
        if (typeof priority !== "string" || !(PRIORITIES as readonly string[]).includes(priority)) return null;
        scope.priority = priority as ScopeFields["priority"];
      }
      // CC-74: each as the board keeps it, once, so that the board keeps what is sent.
      if (expected !== undefined) {
        if (!Array.isArray(expected) || expected.length > SPEC_WHOLE_ROWS.expected_files) return null;
        if (!expected.every((path) => typeof path === "string" && path.length <= SPEC_WHOLE_TEXT.path && EXPECTED_FILE.test(path))) return null;
        if (new Set(expected).size !== expected.length) return null;
        scope.expected_files = expected as string[];
      }
      // Nothing changed is nothing to send.
      if (!SCOPE_KEYS.some((key) => scope[key] !== undefined)) return null;
      return WRITES["task.scope"](scope);
    }
    case "task.todo": {
      const { task } = fields;
      return id(task) ? WRITES["task.todo"]({ task }) : null;
    }
    case "task.interview": {
      const { request } = fields;
      return said(request, SPEC_TEXT.request) ? WRITES["task.interview"]({ request }) : null;
    }
    case "access.request": {
      const { task, zone, mode, reason, alternative } = fields;
      if (!id(task) || !id(zone) || (mode !== "read" && mode !== "write")) return null;
      if (!said(reason, SPEC_TEXT.line) || !said(alternative, SPEC_TEXT.line)) return null;
      return WRITES["access.request"]({ task, zone, mode, reason, alternative });
    }
  }
}

/** The task a board's answer carries, `{"task": {"id": …}}`, when its id is one a path can hold. */
function taskOf(answer: Record<string, unknown>): Record<string, unknown> | null {
  const task = answer.task;
  if (typeof task !== "object" || task === null || Array.isArray(task)) return null;
  const id = (task as Record<string, unknown>).id;
  return typeof id === "string" && plainId(id) ? (task as Record<string, unknown>) : null;
}

const person = (value: unknown) => (typeof value === "string" && value.trim() !== "" ? cut(redact(value.trim()), 100) : undefined);

/**
 * How each of CC-38's writes reads a 2xx: what the board made, from the answer its route gives
 * (routes/tasks.ts, plans.ts, drafting.ts, access.ts). Null: a shape this app cannot read. An
 * action without a row reads as CC-29's decision does (`done`).
 */
const READ_DONE: Partial<Record<WriteAction, (answer: Record<string, unknown>) => WriteOutcome | null>> = {
  // 201 {task, overlaps?, …related}: the task, and who the board recorded as asking.
  "task.create": (answer) => {
    const task = taskOf(answer);
    return task && withOverlaps(withRecorder({ status: "done", task: task.id as string }, person(task.requested_by)), answer);
  },
  // 201 {task, item, bound?}: the task, the item it was filed on as "P-1#2", and who asks.
  "task.file": (answer) => {
    const task = taskOf(answer);
    if (!task) return null;
    const outcome: WriteOutcome = { status: "done", task: task.id as string };
    if (typeof answer.item === "string" && /^[A-Za-z0-9][A-Za-z0-9._#-]{0,39}$/.test(answer.item)) outcome.item = answer.item;
    return withRecorder(outcome, person(task.requested_by));
  },
  // 200 {task, overlaps, …related}.
  "task.scope": (answer) => {
    const task = taskOf(answer);
    return task && withOverlaps({ status: "done", task: task.id as string }, answer);
  },
  // 200 {ok: true, task, …}.
  "task.todo": (answer) => {
    const task = taskOf(answer);
    return answer.ok === true && task ? { status: "done", task: task.id as string } : null;
  },
  // 200 {ok: true, draft, quickConfirm, attempts, promptVersion, source, notice?}.
  "task.interview": (answer) => {
    if (answer.ok !== true) return null;
    const draft = draftFrom({ ...(typeof answer.draft === "object" && answer.draft !== null ? answer.draft : {}), notice: answer.notice });
    return draft ? { status: "done", draft } : null;
  },
  // 201 {ok: true, request}: a pending request, new or the one already asked for this.
  "access.request": (answer) => {
    const record = answer.request;
    if (answer.ok !== true || typeof record !== "object" || record === null) return null;
    const { id, task_id: task, requested_by: by } = record as Record<string, unknown>;
    if (typeof id !== "string" || !plainId(id)) return null;
    const outcome: WriteOutcome = { status: "done", request: id };
    if (typeof task === "string" && plainId(task)) outcome.task = task;
    return withRecorder(outcome, person(by));
  },
};

function withRecorder(outcome: WriteOutcome & { status: "done" }, by: string | undefined): WriteOutcome {
  if (by !== undefined) outcome.recorded_by = by;
  return outcome;
}

/**
 * CC-73: the open tasks that expect or touched the files a task expects, as the intake's and
 * the scoping's answers name them (pow/commitcycle apps/api/src/overlap.ts, overlapsFor), the
 * first WINDOW_ROWS.overlaps and how many more; nothing when they name none.
 */
function withOverlaps(outcome: WriteOutcome, answer: Record<string, unknown>): WriteOutcome {
  if (outcome.status !== "done" || outcome.task === undefined) return outcome;
  const rows = overlapRowsFrom(answer.overlaps, outcome.task) ?? [];
  if (rows.length > 0) outcome.overlaps = { rows: rows.slice(0, WINDOW_ROWS.overlaps), left_out: Math.max(rows.length - WINDOW_ROWS.overlaps, 0) };
  return outcome;
}

/** `[{field, message}]`, the board's failures or the interview's problems, as far as they are both. */
function fieldWords(value: unknown): { field: string; message: string }[] {
  if (!Array.isArray(value)) return [];
  return value
    .filter((entry): entry is Record<string, unknown> => typeof entry === "object" && entry !== null)
    .filter((entry) => typeof entry.message === "string" && entry.message !== "")
    .map((entry) => ({ field: typeof entry.field === "string" ? cut(entry.field, 40) : "", message: cut(redact(entry.message as string), WRITE.refusalMax) }));
}

/**
 * A refusal of a task's write: the board's words whole, and field by field when it gave them so.
 * CC-40: each field's words without the credential the write carried, as the whole's are.
 */
function refusal(http: number, message: string, answer: Record<string, unknown>, bearer?: string): Refused {
  const failures = fieldWords(Array.isArray(answer.failures) ? answer.failures : answer.problems)
    .filter((failure) => failure.field !== "")
    .map((failure) => (bearer === undefined ? failure : { ...failure, message: clear(failure.message, bearer) }))
    .slice(0, WRITE_FAILURES_MAX);
  return failures.length > 0 ? { status: "refused", http, message, failures } : { status: "refused", http, message };
}
