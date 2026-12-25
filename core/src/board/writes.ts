// The core's writes to a board (CC-29): the decisions a person confirms in the app, behind
// Touch ID or the Mac's password, one at a time. The only module that sends a board's routes
// anything but GET.
//
// What it can send is a closed list, WRITES: one row per action of the protocol's
// WRITE_ACTIONS, each mapping the action's typed fields to exactly one request under
// /v1/<tenant>/<repo>/. board.write names an action and its fields, never a method or a
// path, and nothing else in the core builds a write. CC-29's action is the first:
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
// CC-41's follow it, in admin-writes.ts: the board's settings and its copy of the zone map,
// its members, its machines, a pairing code confirmed, and an invite ticket or a connector
// made (board.mint). Each goes with a person's session, never the key, and some to one of
// the board's identity routes under /v1, each naming this board: admin-writes.ts says which.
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

import { WRITE_ACTIONS } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { couldNotReach } from "../network/unreachable.ts";
import { abortError, redact, type Runtime } from "../runtime/index.ts";
import { BOARD_PROTOCOL, type BoardClient, type BoardCredential, boardUrl, outsidePerimeter } from "./client.ts";
import { plainId } from "./page-view.ts";
import {
  ADMIN_WRITES,
  type AdminAction,
  adminDone,
  adminFields,
  identityUrl,
  NO_SESSION,
  nothingToSend,
  type PersonSession,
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
 * One write as the board takes it: the method, the path under the board, and the body. A row
 * of CC-41 says where its path is, under the board or one of its identity routes, and that it
 * goes with a person's session (admin-writes.ts).
 */
export type WriteRequest = {
  method: "POST" | "PUT" | "DELETE";
  path: string;
  body?: Record<string, unknown>;
  scope?: "board" | "identity";
  credential?: "person";
};

type DecideFields = { request: string; decision: "approved" | "denied" };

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
  }),
  // CC-41: the board's settings, members, machines and the pairing code, with a person's session.
  ...ADMIN_WRITES,
} as const satisfies Record<WriteAction, (fields: never) => WriteRequest>;

/** How one write ended. */
export type WriteOutcome =
  /**
   * The board did it. `recorded_by`: the name it recorded, from its answer; `task`: the task it
   * concerns; `note`: what the board said beside it (CC-41); `minted`: the ticket or connector it
   * made, which only board.mint's secret answer carries (CC-41).
   */
  | {
      status: "done";
      recorded_by?: string;
      task?: string;
      note?: string;
      minted?: { ticket: string; expires_at: string } | { url: string };
    }
  /** The board answered with a refusal (a 4xx), in its own words, whole. */
  | { status: "refused"; http: number; message: string }
  /**
   * No usable answer. `sent`: whether the request left this Mac, so the board may have done
   * it; false when the core sent nothing at all.
   */
  | { status: "failed"; sent: boolean; message: string }
  /** The core's own budget for the board is spent: nothing was sent. */
  | { status: "over_budget"; message: string };

/** An action's fields, checked again here: the request's path is built from them. */
function request(action: WriteAction, fields: unknown): WriteRequest | null {
  if (!WRITE_ACTIONS.includes(action) || typeof fields !== "object" || fields === null) return null;
  switch (action) {
    case "access.decide": {
      const { request, decision } = fields as Record<string, unknown>;
      if (typeof request !== "string" || !plainId(request)) return null;
      if (decision !== "approved" && decision !== "denied") return null;
      return WRITES["access.decide"]({ request, decision });
    }
    default:
      // CC-41's rows take their fields once send() checked them, and read what they need first.
      return null;
  }
}

/** An action of CC-41's: admin-writes.ts. */
const isAdmin = (action: WriteAction): action is AdminAction => action !== "access.decide" && Object.hasOwn(ADMIN_WRITES, action);

export class Writes {
  constructor(
    private readonly runtime: Runtime,
    private readonly client: BoardClient,
    /** The person's session the core holds, which CC-41's rows go with: none until a person signs in. */
    private readonly session: PersonSession = NO_SESSION,
  ) {}

  /**
   * Sends one write to a board, once. Throws only on an action or fields that are not one
   * the table holds, which the protocol's schema refuses first, and with an AbortError when
   * `signal` aborts.
   */
  async send(board: BoardCredential, action: WriteAction, fields: unknown, signal: AbortSignal): Promise<WriteOutcome> {
    if (isAdmin(action)) return this.sendAdmin(board, action, fields, signal);
    const id = `${board.tenant}/${board.repo}`;
    const write = request(action, fields);
    if (!write) throw new Error("not a write the core can send");
    const url = boardUrl(board, write.path);
    const pathname = new URL(url).pathname;
    // boardUrl refuses these already: a write is checked twice.
    if (!pathname.startsWith(`/v1/${board.tenant}/${board.repo}/`) || pathname === "/v1/mcp" || pathname.startsWith("/v1/mcp/")) {
      throw new Error("not a path under the board");
    }
    const host = new URL(url).host;
    const blocked = this.client.blocked(id);
    if (blocked?.kind === "not_paired") {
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
    const outcome = await this.once(url, host, board, write, signal, board.key, (answer) => done(answer));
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
  private async sendAdmin(board: BoardCredential, action: AdminAction, given: unknown, signal: AbortSignal): Promise<WriteOutcome> {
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
    const session = this.session(board);
    if (session === null) return { status: "failed", sent: false, message: signInFirst(action, board) };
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
    const outcome = await this.once(url(write), host, board, write, signal, session, (answer) => {
      const said = adminDone(action, answer, sent);
      if (said.kind === "unreadable") return null;
      const outcome: WriteOutcome = { status: "done" };
      if (said.note !== undefined) outcome.note = said.note;
      if (said.minted !== undefined) outcome.minted = said.minted;
      return outcome;
    });
    const ms = Math.round(this.runtime.monotonic() - started);
    const how = outcome.status === "refused" ? `refused (${outcome.http})` : outcome.status;
    this.runtime.log(`write ${id}: ${action}, ${how}, ${ms} ms`);
    return outcome;
  }

  /** The one request, and what its answer means. Never sent again. */
  private async once(
    url: string,
    host: string,
    board: BoardCredential,
    write: WriteRequest,
    signal: AbortSignal,
    /** The bearer it goes with: the board's key, or a person's session (CC-41). */
    bearer: string,
    /** What a 2xx answer means: done, or null for one in a shape this app cannot read. */
    accept: (answer: Record<string, unknown>) => WriteOutcome | null,
  ): Promise<WriteOutcome> {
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
    const mayHave = "The board may have done it: the page shows it after the next read.";
    const unanswered = (why: string): WriteOutcome => ({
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
      if (response.status >= 500) return unanswered(`${host} answered ${response.status}, and nothing was sent again.`);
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
        const accepted = answer.ok === true || write.scope !== undefined ? accept(answer) : null;
        if (!accepted) return unanswered(`${host} answered ${response.status} in a shape this app cannot read.`);
        return accepted;
      }
      if (response.status >= 400 && response.status < 500) {
        return {
          status: "refused",
          http: response.status,
          message: boardWords(answer) ?? `${board.tenant}/${board.repo} refused it (${response.status}).`,
        };
      }
      return unanswered(`${host} answered ${response.status}, which this app does not take as an answer.`);
    } finally {
      signal.removeEventListener("abort", abort);
      timer.abort();
    }
  }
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
 * cli protocol.ts boardSaid), else `{"error": "…"}`. Redacted, and cut only past
 * WRITE.refusalMax characters.
 */
export function boardWords(answer: Record<string, unknown>): string | null {
  const { failures, error } = answer;
  if (Array.isArray(failures)) {
    const said = failures
      .map((failure) => (typeof failure === "object" && failure !== null ? (failure as { message?: unknown }).message : undefined))
      .filter((message): message is string => typeof message === "string" && message !== "");
    if (said.length > 0) return cut(redact(said.join(" ")), WRITE.refusalMax);
  }
  if (typeof error === "string" && error !== "") return cut(redact(error), WRITE.refusalMax);
  return null;
}
