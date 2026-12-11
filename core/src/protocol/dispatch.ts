// The core's side of the protocol: one request in, at most one answer out.
//
// Every line the core writes answers a request the app sent, with the id the app
// gave it. A line that is not a request (not JSON, not an object, or without an id)
// gets no answer at all, only a note on stderr: the app takes any line it did not
// ask for as something else speaking through the core, and ends the core. Work that
// takes time is answered when it ends, or with a typed timeout once the time the
// request states has passed; the core never sends anything unasked.

import { BOARD_PROTOCOL, type BoardClient, type BoardCredential } from "../board/client.ts";
import { invalidBoards, type Registry } from "../board/registry.ts";
import type { Runtime } from "../runtime/index.ts";
import pkg from "../../package.json" with { type: "json" };
import {
  DEFAULT_TIMEOUT_MS,
  ENVELOPE_FIELDS,
  type ErrorCode,
  MAX_TIMEOUT_MS,
  type Method,
  MIN_TIMEOUT_MS,
  params as PARAMS,
  PARAMS_OPTIONAL,
  PROTOCOL,
  REQUEST_ID,
} from "./messages.ts";
import { problems } from "./schema.ts";

export const NAME = "cc-core";
export const VERSION: string = pkg.version;

export type Id = number | string;
export type Answer = { id: Id; result: unknown } | { id: Id; error: { code: ErrorCode; message: string } };

/** A method's typed failure, answered as an error with its code. */
class Refusal extends Error {
  constructor(
    readonly code: ErrorCode,
    message: string,
  ) {
    super(message);
  }
}

type Handler = (params: Record<string, unknown>, signal: AbortSignal) => unknown | Promise<unknown>;

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** A method's name as an error message quotes it, cut short when it is long. */
function quoted(method: string): string {
  return JSON.stringify(method.length > 80 ? `${method.slice(0, 80)}…` : method);
}

export class Core {
  private readonly inFlight = new Set<AbortController>();
  private readonly handlers: Record<Method, Handler>;

  constructor(
    private readonly runtime: Runtime,
    private readonly client: BoardClient,
    private readonly registry: Registry,
  ) {
    this.handlers = {
      hello: (params) => this.hello(params),
      "boards.set": (params) => this.setBoards(params),
      "boards.status": () => ({ boards: this.registry.states() }),
      "board.check": (params, signal) => this.checkBoard(params, signal),
      "service.health": (params, signal) => this.health(params, signal),
    };
  }

  /** Ends every request still running: the app has gone, and nobody reads their answers. */
  abortAll(): void {
    for (const controller of this.inFlight) controller.abort();
  }

  /** Answers one line, or returns null when the line is not a request. Never throws. */
  async handle(line: string): Promise<Answer | null> {
    if (line.trim() === "") return null;
    let request: unknown;
    try {
      request = JSON.parse(line);
    } catch {
      this.runtime.log("a line that is not JSON went unanswered");
      return null;
    }
    if (!isObject(request)) {
      this.runtime.log("a line that is not a JSON object went unanswered");
      return null;
    }
    const id = request.id;
    if (problems(REQUEST_ID, id).length > 0) {
      this.runtime.log("a request without a usable id went unanswered");
      return null;
    }
    const answerId = id as Id;
    const error = (code: ErrorCode, message: string): Answer => ({ id: answerId, error: { code, message } });

    const method = request.method;
    if (typeof method !== "string") return error("malformed", "A request names its method in a string.");
    const unknown = Object.keys(request).filter((key) => !ENVELOPE_FIELDS.has(key));
    if (unknown.length > 0) {
      return error("malformed", `A request has no field ${quoted(unknown[0] ?? "")}.`);
    }
    if (!Object.hasOwn(this.handlers, method)) {
      return error("unknown_method", `This core does not know the method ${quoted(method)}.`);
    }
    const timeout = request.timeout_ms ?? DEFAULT_TIMEOUT_MS;
    if (typeof timeout !== "number" || !Number.isInteger(timeout) || timeout < MIN_TIMEOUT_MS || timeout > MAX_TIMEOUT_MS) {
      return error("malformed", `timeout_ms is a whole number of milliseconds from ${MIN_TIMEOUT_MS} to ${MAX_TIMEOUT_MS}.`);
    }
    const known = method as Method;
    let params = request.params;
    if (params === undefined && PARAMS_OPTIONAL.has(known)) params = {};
    const found = params === undefined ? ["$.params is missing"] : problems(PARAMS[known], params, "$.params");
    if (found.length > 0) return error("invalid_params", `${found[0]}.`);

    const controller = new AbortController();
    this.inFlight.add(controller);
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      const work = Promise.resolve().then(() => this.handlers[known](params as Record<string, unknown>, controller.signal));
      const deadline = new Promise<never>((_, reject) => {
        timer = setTimeout(() => {
          controller.abort();
          reject(new Refusal("timeout", `${method} did not finish within ${timeout} ms.`));
        }, timeout);
      });
      const result = await Promise.race([work, deadline]);
      return { id: answerId, result };
    } catch (thrown) {
      if (thrown instanceof Refusal) return error(thrown.code, thrown.message);
      if (controller.signal.aborted) return null;
      this.runtime.log(`${method} failed inside the core (${thrown instanceof Error ? thrown.name : typeof thrown})`);
      return error("internal", `${method} failed inside the core.`);
    } finally {
      clearTimeout(timer);
      this.inFlight.delete(controller);
    }
  }

  private hello(params: Record<string, unknown>) {
    const theirs = params.protocol;
    if (typeof theirs === "number" && theirs !== PROTOCOL) {
      throw new Refusal(
        "protocol_mismatch",
        `This core speaks protocol ${PROTOCOL} and the app speaks ${theirs}: the app and its core come from different builds.`,
      );
    }
    return { name: NAME, version: VERSION, protocol: PROTOCOL };
  }

  private setBoards(params: Record<string, unknown>) {
    const boards = params.boards as BoardCredential[];
    const invalid = invalidBoards(boards);
    if (invalid) throw new Refusal("invalid_params", `${invalid}.`);
    this.registry.set(boards);
    return { boards: this.registry.states() };
  }

  /** Reads a cheap route of the board with its key, and answers the board's state after it. */
  private async checkBoard(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.board as string;
    const credential = this.registry.credential(id);
    if (!credential) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    const result = await this.client.get(credential, "mode", signal);
    if (result.kind === "over_budget") throw new Refusal("over_budget", result.message);
    this.registry.record(id, result);
    return this.registry.state(id);
  }

  private async health(params: Record<string, unknown>, signal: AbortSignal) {
    const base = params.base as string;
    let origin: string;
    try {
      origin = new URL(base).origin;
    } catch {
      throw new Refusal("invalid_params", "$.params.base is not an address.");
    }
    const result = await this.client.health(base, signal);
    if (result.kind !== "ok") return { base: origin, status: result.kind, message: result.message };
    const body = result.body;
    const answer: Record<string, unknown> = { base: origin, status: "ok" };
    for (const field of ["protocol", "min_protocol"] as const) {
      if (Number.isInteger(body[field])) answer[field] = body[field];
    }
    // The board's own words, cut to the lengths the protocol allows.
    const lengths = { latest: 50, ref: 100, commit: 64, started_at: 40 } as const;
    for (const [field, length] of Object.entries(lengths)) {
      const value = body[field];
      if (typeof value === "string") answer[field] = value.slice(0, length);
    }
    const minimum = answer.min_protocol;
    if (typeof minimum === "number" && minimum > BOARD_PROTOCOL) {
      answer.status = "too_old";
      answer.message = `The board needs protocol ${minimum} or later; this core speaks ${BOARD_PROTOCOL}.`;
    }
    return answer;
  }
}
