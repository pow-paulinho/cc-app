// The core's writes to a board (CC-29): the decisions a person confirms in the app, behind
// Touch ID or the Mac's password, one at a time. The only module that sends a board's routes
// anything but GET.
//
// What it can send is a closed list, WRITES: one row per action of the protocol's
// WRITE_ACTIONS, each mapping the action's typed fields to exactly one request under
// /v1/<tenant>/<repo>/. board.write names an action and its fields, never a method or a
// path, and nothing else in the core builds a write. Today the list holds one action:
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
// CC-40 adds the moves of a task, at the end of WRITES (move-writes.ts): start, pause,
// cancel, hand in, renew the grant and send back with the machine key, each sent as the
// decision is; and a reviewer's check of a criterion and close, which carry the session of
// the person signed in on this Mac and are not sent while this core holds none.

import { WRITE_ACTIONS } from "../protocol/messages.ts";
import { isMoveWrite, MOVE_WRITES, moveDone, moveRequest } from "./move-writes.ts";
import { cut } from "../protocol/schema.ts";
import { couldNotReach } from "../network/unreachable.ts";
import { abortError, redact, type Runtime } from "../runtime/index.ts";
import { BOARD_PROTOCOL, type BoardClient, type BoardCredential, boardUrl, outsidePerimeter } from "./client.ts";
import { plainId } from "./page-view.ts";

export type WriteAction = (typeof WRITE_ACTIONS)[number];

export const WRITE = {
  /** How long the one request may take, its body included, before it counts as no answer. */
  requestTimeoutMs: 10_000,
  /** The most UTF-16 code units of the board's own words a refusal carries, whole below that. */
  refusalMax: 2_000,
} as const;

/**
 * One write as the board takes it: the method, the path under the board, and the body. CC-40:
 * and the credential it carries, the board's machine key or the session of the person signed
 * in on this Mac (CC-37); none named is the machine key.
 */
export type WriteRequest = { method: "POST" | "PUT"; path: string; body: Record<string, unknown>; credential?: "machine" | "person" };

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
  // CC-40: moving a task.
  ...MOVE_WRITES,
} as const satisfies Record<WriteAction, (fields: never) => WriteRequest>;

/** How one write ended. */
export type WriteOutcome =
  /**
   * The board did it. `recorded_by`: the name it recorded, from its answer; `task`: the task it
   * concerns. CC-40: `branch`, the branch a move's grant binds, and `expires`, when it ends;
   * `note_kept`, whether the board kept a hand-in's note.
   */
  | { status: "done"; recorded_by?: string; task?: string; branch?: string; expires?: string; note_kept?: boolean }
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
  // CC-40.
  if (isMoveWrite(action)) return moveRequest(action, fields as Record<string, unknown>);
  switch (action) {
    case "access.decide": {
      const { request, decision } = fields as Record<string, unknown>;
      if (typeof request !== "string" || !plainId(request)) return null;
      if (decision !== "approved" && decision !== "denied") return null;
      return WRITES["access.decide"]({ request, decision });
    }
  }
}

export class Writes {
  constructor(
    private readonly runtime: Runtime,
    private readonly client: BoardClient,
  ) {}

  /**
   * Sends one write to a board, once. Throws only on an action or fields that are not one
   * the table holds, which the protocol's schema refuses first, and with an AbortError when
   * `signal` aborts.
   */
  async send(board: BoardCredential, action: WriteAction, fields: unknown, signal: AbortSignal): Promise<WriteOutcome> {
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
    // CC-40: a reviewer's write carries the session of the person signed in on this Mac, which
    // this core does not hold yet (CC-37): nothing goes, and never with the machine key.
    if (write.credential === "person") {
      return { status: "failed", sent: false, message: `This Mac is not signed in at ${host}, so nothing was sent.` };
    }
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
    const outcome = await this.once(url, host, board, write, signal, action);
    // CC-40: a move concerns the task it names, when its answer does not say it (a check's).
    if (outcome.status === "done" && isMoveWrite(action) && outcome.task === undefined) outcome.task = (fields as { task: string }).task;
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
    action: WriteAction,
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
            authorization: `Bearer ${board.key}`,
            "cc-protocol": String(BOARD_PROTOCOL),
            accept: "application/json",
            "content-type": "application/json",
          },
          body: JSON.stringify(write.body),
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
        if (answer.ok !== true) return unanswered(`${host} answered ${response.status} in a shape this app cannot read.`);
        // CC-40: a move's answer names its task, and the grant it holds.
        if (isMoveWrite(action)) return { status: "done", ...moveDone(action, answer) };
        return done(answer);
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
function boardWords(answer: Record<string, unknown>): string | null {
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
