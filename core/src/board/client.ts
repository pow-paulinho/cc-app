// The core's client for the board's REST API. It only reads.
//
// Every call is a GET: to /v1/<tenant>/<repo>/<path> with the board's machine key,
// or to /health without one. There is no other method in this file, and none of its
// URLs can reach /v1/mcp, the board's MCP endpoint, which takes the same key and
// offers writes. The core's other requests live in modules of their own, and this file
// sends none of them: pairing's POST and DELETE to /v1/pair (pairing/pairing.ts), and the
// writes a person confirms in the app, each one action of a closed list (writes.ts), which
// count against the same budget as the reads (`spend`).
//
// Each answer is mapped to a typed result. The client also keeps each board's calls
// far under the key's allowance (300 a minute, shared with the board's MCP
// connector), stops calling a board whose key the board no longer accepts, and
// waits at least a minute after the board says it is rate limited.

import { couldNotReach } from "../network/unreachable.ts";
import { abortError, redact, type Runtime } from "../runtime/index.ts";

/** The protocol this core speaks to the board, sent as the cc-protocol header. */
export const BOARD_PROTOCOL = 1;

/** A board as the app paired it: where it lives, and the machine key that reads it. */
export type BoardCredential = { tenant: string; repo: string; base: string; key: string };

export type GetResult =
  /**
   * A 2xx, or a 404 whose body is an answer rather than an error, such as {grant: null}.
   * `date` is the answer's Date header, since the epoch, when it has one: the board's own
   * clock, to the second, which places the reader's head and trail in the events feed (reader.ts).
   */
  | { kind: "ok"; http: number; body: unknown; date?: number }
  /** 401: the board no longer accepts this key. Not called again until the key changes. */
  | { kind: "not_paired"; message: string }
  /** 404 "No such board.": the key is for another board, or the board is gone. */
  | { kind: "wrong_board"; message: string }
  /** Another 404: the board has no such task, plan or route. */
  | { kind: "not_found"; message: string }
  /** 400, or another 4xx with a JSON error: the board refused the request as sent. */
  | { kind: "rejected"; http: number; message: string }
  /** 426: the board no longer speaks this core's protocol. */
  | { kind: "too_old"; message: string }
  /** 429, now or before: not called again until `until`, at least a minute later. */
  | { kind: "paused"; until: number; message: string }
  /** A redirect, an HTML page, or an answer without the cc-protocol header. */
  | { kind: "outside_perimeter"; message: string }
  /** No answer, or a 5xx, after the retries. */
  | { kind: "unreachable"; message: string }
  /** This core's own budget for the board is spent; nothing was sent. */
  | { kind: "over_budget"; message: string };

/**
 * Counts the bytes of every answer a read receives, for the line the reader logs, and with
 * `answers`, the answers themselves, a 5xx included: a read that met none could not reach
 * the board, where one that met a 5xx reached it, and the board failed that one thing.
 */
export type Meter = { bytes: number; answers?: number };

export type GetOptions = {
  /** Counts the bytes of every answer received, and each answer when it has `answers`. */
  meter?: Meter;
  /**
   * Requests the board may have had in the last minute once this call is done, retries
   * included: a try that would pass it is not sent. Never more than the client's budget.
   */
  limit?: number;
  /**
   * How long each try waits for its whole answer, body included. A try with no answer
   * by then is no answer: it is tried again, and the read is unreachable after the last.
   */
  timeoutMs?: number;
  /**
   * How many tries the read has at most: the client's own retries when unset. One is a
   * single try, as when a read already owed is tried again at its time.
   */
  tries?: number;
  /** Gets the time of each try as it is sent, on the monotonic clock: a caller's own count. */
  sent?: number[];
  /**
   * A read whose answer is text, the board's export (CC-36): a 2xx of text/markdown is
   * answered as the text itself, decoded as UTF-8, in `body`. One longer than `maxBytes`
   * is not read further: it is answered `rejected`, with its status and why. Every other
   * answer is read as JSON, as always.
   */
  text?: { maxBytes: number };
};

/**
 * Why the client would send nothing to a board now. A pause ends at `until`, since the
 * epoch, as the app shows it, and at `resumeAt` on the runtime's monotonic clock.
 */
export type Blocked = { kind: "not_paired" } | { kind: "paused"; until: number; resumeAt: number };

export type HealthResult =
  | { kind: "ok"; body: Record<string, unknown> }
  | { kind: "outside_perimeter"; message: string }
  | { kind: "unreachable"; message: string };

export type ClientOptions = {
  /** Requests a board may receive in any 60 seconds, counting retries. */
  budgetPerMinute?: number;
  /** How long to leave a board alone after a 429. */
  pauseMs?: number;
  /** Waits before each retry of a GET that got no answer or a 5xx. */
  retryDelaysMs?: number[];
};

type BoardState = {
  /** When each request went, on the monotonic clock. */
  sent: number[];
  /**
   * Whose this entry is: the address and key the board's answers below were given to. A
   * read sent with any other key, one replaced while that read went on, says nothing here.
   */
  holder?: string;
  notPaired: boolean;
  /** When the board may be called again, since the epoch, as the app shows it. */
  pausedUntil: number;
  /** The same moment on the monotonic clock, which decides. */
  resumeAt: number;
};

/** A tenant or repository name as the board writes them. */
export const NAME = /^[a-z0-9][a-z0-9._-]{0,62}$/;
/**
 * Tenants that would make a board's path one of the board's own routes: its MCP
 * endpoint, and the identity routes it serves under /v1 before it looks for a board
 * (pow/commitcycle apps/api/src/routes.ts). /health is not under /v1.
 */
const RESERVED_TENANTS = new Set(["mcp", "auth", "me", "projects", "pair", "machines", "members", "github"]);
/**
 * A path under a board: segments of safe characters, and an optional query of safe
 * characters and percent escapes, as `events?since=<an encoded time>` needs.
 */
const BOARD_PATH = /^[A-Za-z0-9._-]+(\/[A-Za-z0-9._-]+)*(\?([A-Za-z0-9._=&-]|%[0-9A-Fa-f]{2})+)?$/;

export function isBoardName(tenant: string, repo: string): boolean {
  return NAME.test(tenant) && NAME.test(repo) && !RESERVED_TENANTS.has(tenant);
}

/**
 * A board's base address: https, or http only on this machine's loopback, where
 * tests run a stub board. A key never travels in clear over a network.
 */
export function isBase(base: string): boolean {
  let url: URL;
  try {
    url = new URL(base);
  } catch {
    return false;
  }
  if (url.username || url.password || url.search || url.hash) return false;
  if (url.pathname !== "/" && url.pathname !== "") return false;
  if (url.protocol === "https:") return true;
  return url.protocol === "http:" && (url.hostname === "127.0.0.1" || url.hostname === "localhost");
}

/** The base without a trailing slash. */
export function origin(base: string): string {
  return new URL(base).origin;
}

/** Who a board's answers are about: its address and the key it was read with. Held in memory only. */
function holderOf(board: BoardCredential): string {
  return `${origin(board.base)} ${board.key}`;
}

/** The URL of a path under a board. Throws on anything that would leave the board's routes. */
export function boardUrl(board: BoardCredential, path: string): string {
  if (!isBoardName(board.tenant, board.repo)) throw new Error("not a board name");
  // Segments are judged without the query: "..?x=1" is a step up all the same.
  const segments = (path.split("?")[0] ?? "").split("/");
  if (!BOARD_PATH.test(path) || segments.some((segment) => segment === "." || segment === "..")) {
    throw new Error("not a path under a board");
  }
  const url = `${origin(board.base)}/v1/${board.tenant}/${board.repo}/${path}`;
  // The whole segment: a tenant such as "mcphee" is an ordinary board.
  const pathname = new URL(url).pathname;
  if (pathname === "/v1/mcp" || pathname.startsWith("/v1/mcp/")) throw new Error("the MCP endpoint is not read here");
  return url;
}

export class BoardClient {
  private readonly boards = new Map<string, BoardState>();
  private readonly budget: number;
  private readonly pauseMs: number;
  private readonly retryDelays: number[];

  constructor(
    private readonly runtime: Runtime,
    options: ClientOptions = {},
  ) {
    this.budget = options.budgetPerMinute ?? 60;
    this.pauseMs = options.pauseMs ?? 60_000;
    this.retryDelays = options.retryDelaysMs ?? [250, 1_000];
  }

  /**
   * Forgets what the board said of the key it was read with: its key changed, or it was
   * unpaired. The requests sent to it in the last minute stay counted: the budget is the
   * board's, whatever the key. `next`, the credential the board is read with from now on:
   * what the board says to any other is not kept for it.
   */
  forget(board: string, next?: BoardCredential): void {
    const now = this.runtime.monotonic();
    const sent = (this.boards.get(board)?.sent ?? []).filter((at) => now - at < 60_000);
    const holder = next && holderOf(next);
    if (sent.length === 0 && holder === undefined) this.boards.delete(board);
    else this.boards.set(board, { sent, holder, notPaired: false, pausedUntil: 0, resumeAt: 0 });
  }

  private state(board: string): BoardState {
    let state = this.boards.get(board);
    if (!state) {
      state = { sent: [], notPaired: false, pausedUntil: 0, resumeAt: 0 };
      this.boards.set(board, state);
    }
    return state;
  }

  /** Why nothing would be sent to the board now: it refused this key, or asked to be left alone. */
  blocked(board: string): Blocked | null {
    const state = this.boards.get(board);
    if (!state) return null;
    if (state.notPaired) return { kind: "not_paired" };
    if (this.runtime.monotonic() < state.resumeAt) {
      return { kind: "paused", until: state.pausedUntil, resumeAt: state.resumeAt };
    }
    return null;
  }

  /**
   * When each request sent to the board in the last minute went, on the runtime's
   * monotonic clock, retries included, oldest first.
   */
  sentInLastMinute(board: string): number[] {
    const now = this.runtime.monotonic();
    return (this.boards.get(board)?.sent ?? []).filter((at) => now - at < 60_000);
  }

  /**
   * Counts one request that the write module sends the board (writes.ts), against the same
   * budget as every read of it: false, with nothing counted, when the board had the client's
   * budget of requests in the last minute already. It sends nothing itself.
   */
  spend(board: BoardCredential): boolean {
    const counted = this.state(`${board.tenant}/${board.repo}`);
    const now = this.runtime.monotonic();
    counted.sent = counted.sent.filter((at) => now - at < 60_000);
    if (counted.sent.length >= this.budget) return false;
    counted.sent.push(now);
    return true;
  }

  /** Reads one path under a board. Rejects only with an AbortError, when `signal` aborts. */
  async get(board: BoardCredential, path: string, signal: AbortSignal, options: GetOptions = {}): Promise<GetResult> {
    const url = boardUrl(board, path);
    const id = `${board.tenant}/${board.repo}`;
    // What the board said of this key. A new key starts with none of it: forget()
    // replaces the board's entry, and this read keeps the one it started with. A read sent
    // with a key the entry is not for (one replaced before this read began) is answered
    // for that key alone: its 401 or 429 is not the new key's.
    const said = this.state(id);
    said.holder ??= holderOf(board);
    const ours = said.holder === holderOf(board);
    const host = new URL(url).host;
    const limit = Math.min(this.budget, options.limit ?? this.budget);
    const late = `${host} did not answer within ${Math.round((options.timeoutMs ?? 0) / 1000)} s.`;

    const retries = Math.max(0, Math.min(this.retryDelays.length, (options.tries ?? Number.POSITIVE_INFINITY) - 1));

    let last: GetResult | null = null;
    for (let attempt = 0; attempt <= retries; attempt++) {
      if (attempt > 0) await this.runtime.sleep(this.retryDelays[attempt - 1] ?? 0, signal);
      // Before every try, retries included: another read of this board may have been
      // refused, or told to wait, while this one waited to try again.
      if (said.notPaired) {
        return { kind: "not_paired", message: `${id} no longer accepts this Mac's key.` };
      }
      if (this.runtime.monotonic() < said.resumeAt) {
        return { kind: "paused", until: said.pausedUntil, message: `${id} is rate limited; reading it again later.` };
      }
      // Every try counts on the board's entry as it is now, so a retry still counts once
      // a new key replaced the entry this read started with: the budget is the board's.
      const counted = this.state(id);
      const now = this.runtime.monotonic();
      counted.sent = counted.sent.filter((at) => now - at < 60_000);
      if (counted.sent.length >= limit) {
        // A retry the budget stops ends with what the last try found: that try was sent.
        return last ?? { kind: "over_budget", message: `This Mac already sent ${id} ${limit} requests in the last minute.` };
      }
      counted.sent.push(now);
      options.sent?.push(now);

      const deadline = this.deadline(signal, options.timeoutMs);
      try {
        let response: Response;
        try {
          response = await this.runtime.fetch(url, {
            method: "GET",
            headers: {
              authorization: `Bearer ${board.key}`,
              "cc-protocol": String(BOARD_PROTOCOL),
              accept: options.text ? "text/markdown, application/json" : "application/json",
            },
            redirect: "manual",
            signal: deadline.signal,
          });
        } catch (error) {
          if (signal.aborted) throw abortError();
          last = { kind: "unreachable", message: deadline.passed() ? late : couldNotReach(host, error) };
          continue;
        }

        if (options.meter?.answers !== undefined) options.meter.answers += 1;
        const result = await this.mapBoardAnswer(response, id, host, signal, options.meter, options.text);
        if ("retry" in result) {
          last = { kind: "unreachable", message: deadline.passed() ? late : result.retry };
          continue;
        }
        if (!ours) return result;
        if (result.kind === "not_paired") said.notPaired = true;
        if (result.kind === "paused") {
          said.pausedUntil = result.until;
          said.resumeAt = this.runtime.monotonic() + Math.max(result.until - this.runtime.now(), 0);
        }
        return result;
      } finally {
        deadline.done();
      }
    }
    return last ?? { kind: "unreachable", message: `Could not reach ${host}.` };
  }

  /**
   * The signal one try runs on: aborted with the caller's, or once `ms` pass on the
   * runtime's clock. `done` ends the wait when the try is over.
   */
  private deadline(signal: AbortSignal, ms: number | undefined) {
    const controller = new AbortController();
    const timer = new AbortController();
    let passed = false;
    const abort = () => controller.abort();
    if (signal.aborted) controller.abort();
    else signal.addEventListener("abort", abort, { once: true });
    if (ms !== undefined) {
      this.runtime.sleep(ms, timer.signal).then(
        () => {
          passed = true;
          controller.abort();
        },
        () => {},
      );
    }
    return {
      signal: controller.signal,
      passed: () => passed,
      done: () => {
        signal.removeEventListener("abort", abort);
        timer.abort();
      },
    };
  }

  private async mapBoardAnswer(
    response: Response,
    id: string,
    host: string,
    signal: AbortSignal,
    meter?: Meter,
    text?: { maxBytes: number },
  ): Promise<GetResult | { retry: string }> {
    // A 5xx is retried first, even as an HTML page: a proxy's error page for a board
    // that is down says the board is unreachable, not that something stands before it.
    if (response.status >= 500) return { retry: `${host} answered ${response.status}.` };
    const perimeter = outsidePerimeter(response, host);
    if (perimeter) return perimeter;
    const type = response.headers.get("content-type") ?? "";
    if (text && response.status >= 200 && response.status < 300 && type.toLowerCase().startsWith("text/markdown")) {
      return this.textAnswer(response, id, host, signal, text.maxBytes, meter);
    }
    let body: unknown;
    try {
      // Read whole, then parsed: the bytes are counted, and JSON.parse throws the same
      // SyntaxError as response.json() for a body that is not JSON.
      const bytes = await response.arrayBuffer();
      if (meter) meter.bytes += bytes.byteLength;
      body = JSON.parse(new TextDecoder().decode(bytes));
    } catch (error) {
      if (signal.aborted) throw abortError();
      // Only a body that is not JSON is the answer of something else. A connection that
      // drops while the body arrives is no answer, and is tried again.
      if (!(error instanceof SyntaxError)) return { retry: `${host} stopped answering midway.` };
      return { kind: "outside_perimeter", message: `${host} answered ${response.status} with a body that is not JSON.` };
    }
    const error = errorText(body);
    const status = response.status;
    const date = dateOf(response);
    if (status >= 200 && status < 300) return date === undefined ? { kind: "ok", http: status, body } : { kind: "ok", http: status, body, date };
    if (status === 401) return { kind: "not_paired", message: error ?? `${id} no longer accepts this Mac's key.` };
    if (status === 404) {
      if (error === "No such board.") return { kind: "wrong_board", message: `${id}: No such board.` };
      if (error !== null) return { kind: "not_found", message: error };
      return date === undefined ? { kind: "ok", http: status, body } : { kind: "ok", http: status, body, date };
    }
    if (status === 426) return { kind: "too_old", message: error ?? `${id} no longer speaks this app's protocol.` };
    if (status === 429) {
      return {
        kind: "paused",
        until: this.runtime.now() + this.pauseMs,
        message: `${id} is rate limited; reading it again in ${Math.round(this.pauseMs / 1000)} s.`,
      };
    }
    return { kind: "rejected", http: status, message: error ?? `${id} refused the request (${status}).` };
  }

  /**
   * A 2xx of text, read up to `maxBytes`: the text, decoded as UTF-8, a byte that is not
   * replaced as U+FFFD. One longer is not read further, and nothing of it is kept.
   */
  private async textAnswer(
    response: Response,
    id: string,
    host: string,
    signal: AbortSignal,
    maxBytes: number,
    meter?: Meter,
  ): Promise<GetResult | { retry: string }> {
    const chunks: Uint8Array[] = [];
    let bytes = 0;
    try {
      const reader = response.body?.getReader();
      if (reader) {
        for (;;) {
          const { done, value } = await reader.read();
          if (done) break;
          bytes += value.byteLength;
          if (meter) meter.bytes += value.byteLength;
          if (bytes > maxBytes) {
            await reader.cancel().catch(() => {});
            chunks.length = 0;
            return { kind: "rejected", http: response.status, message: `${id} answered with more than ${Math.round(maxBytes / 1024 / 1024)} MiB, which this app does not read.` };
          }
          chunks.push(value);
        }
      }
    } catch {
      if (signal.aborted) throw abortError();
      return { retry: `${host} stopped answering midway.` };
    }
    const whole = new Uint8Array(bytes);
    let at = 0;
    for (const chunk of chunks) {
      whole.set(chunk, at);
      at += chunk.byteLength;
    }
    const body = new TextDecoder().decode(whole);
    const date = dateOf(response);
    return date === undefined ? { kind: "ok", http: response.status, body } : { kind: "ok", http: response.status, body, date };
  }

  /** Reads the board's /health, which takes no key. */
  async health(base: string, signal: AbortSignal): Promise<HealthResult> {
    const url = `${origin(base)}/health`;
    const host = new URL(url).host;
    let last: HealthResult = { kind: "unreachable", message: `Could not reach ${host}.` };
    for (let attempt = 0; attempt <= this.retryDelays.length; attempt++) {
      if (attempt > 0) await this.runtime.sleep(this.retryDelays[attempt - 1] ?? 0, signal);
      let response: Response;
      try {
        response = await this.runtime.fetch(url, {
          method: "GET",
          headers: { "cc-protocol": String(BOARD_PROTOCOL), accept: "application/json" },
          redirect: "manual",
          signal,
        });
      } catch (error) {
        if (signal.aborted) throw abortError();
        last = { kind: "unreachable", message: couldNotReach(host, error) };
        continue;
      }
      if (response.status >= 500) {
        last = { kind: "unreachable", message: `${host} answered ${response.status}.` };
        continue;
      }
      const perimeter = outsidePerimeter(response, host);
      if (perimeter) return perimeter;
      let body: unknown;
      try {
        body = await response.json();
      } catch (error) {
        if (signal.aborted) throw abortError();
        // As for a board's read: a connection that drops midway is no answer, and is tried again.
        if (!(error instanceof SyntaxError)) {
          last = { kind: "unreachable", message: `${host} stopped answering midway.` };
          continue;
        }
      }
      if (response.ok && typeof body === "object" && body !== null && !Array.isArray(body)) {
        return { kind: "ok", body: body as Record<string, unknown> };
      }
      return { kind: "outside_perimeter", message: `${host}/health answered ${response.status} without the board's JSON.` };
    }
    return last;
  }
}

/** A redirect, an HTML page or an answer without the board's header: not the board itself. */
export function outsidePerimeter(response: Response, host: string): { kind: "outside_perimeter"; message: string } | null {
  if (response.status >= 300 && response.status < 400) {
    const location = response.headers.get("location");
    let to = "another address";
    if (location) {
      try {
        to = new URL(location, `https://${host}`).host;
      } catch {}
    }
    return {
      kind: "outside_perimeter",
      message: `${host} redirected to ${to}: something stands in front of the board, such as a sign-in.`,
    };
  }
  const type = response.headers.get("content-type") ?? "";
  if (type.includes("text/html")) {
    return { kind: "outside_perimeter", message: `${host} answered with a web page, not the board's API.` };
  }
  if (response.headers.get("cc-protocol") === null) {
    return { kind: "outside_perimeter", message: `${host} answered ${response.status} without the cc-protocol header.` };
  }
  return null;
}

/** The answer's Date header, since the epoch: undefined when it has none, or one that is not a time. */
function dateOf(response: Response): number | undefined {
  const header = response.headers.get("date");
  if (header === null) return undefined;
  const ms = Date.parse(header);
  return Number.isNaN(ms) ? undefined : ms;
}

/** The board's error text, from {"error": "..."}, with anything shaped like a key redacted. */
function errorText(body: unknown): string | null {
  if (typeof body === "object" && body !== null && "error" in body) {
    const error = (body as { error: unknown }).error;
    if (typeof error === "string") return redact(error);
  }
  return null;
}

export function errorName(error: unknown): string {
  return error instanceof Error ? error.name : typeof error;
}
