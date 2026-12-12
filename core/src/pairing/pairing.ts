// Pairing: how this Mac gets a machine key for a board, and how it gives one back.
//
// The only place the core sends anything but GET, and only three requests, to exactly
// these paths, never /v1/mcp (pow/commitcycle apps/api/src/routes/identity.ts:204-248):
//
//   POST   /v1/pair              asks the board for a code, which the person types into
//                                the console; the answer holds a poll token
//   GET    /v1/pair/<poll token> every 2 seconds, until the board hands over the key
//   DELETE /v1/pair              with the key as a bearer token: revokes that key
//
// POST and DELETE are never sent again on their own: they share the board's door, ten a
// minute per address, with the console's sign-in (routes.ts:383-401). An answer that does
// not come is reported, and the person presses again. Only the poll repeats, and an
// answer it misses is no loss: the next poll asks again.
//
// The poll token never leaves this module: no answer carries it, and no log line. The
// key leaves it once, in the pair.wait answer that ends the pairing; until that answer
// takes it, the core holds it in memory, and then forgets it.

import { BOARD_PROTOCOL, errorName, isBoardName, origin, outsidePerimeter } from "../board/client.ts";
import { cut } from "../protocol/schema.ts";
import { abortError, redact, type Runtime } from "../runtime/index.ts";

export const PAIRING = {
  /** How often the core asks the board whether the person typed the code. */
  pollMs: 2_000,
  /** How long one request may take, its body included, before it counts as no answer. */
  requestTimeoutMs: 10_000,
  /**
   * When the core stops asking on its own: a code lasts 10 minutes (pairing.ts:31), and
   * the board answers 410 after that; a minute more covers a board that stops answering.
   */
  pollLimitMs: 11 * 60_000,
  /** How long the poll waits after the board says it asks too often (routes.ts:403-441). */
  slowDownMs: 15_000,
} as const;

/** What a code looks like: 8 of the board's 32 characters, written XXXX-XXXX (pairing.ts:29-51). */
const CODE = /^[A-Z2-9]{4}-[A-Z2-9]{4}$/;
/** A poll token: `pair_` and 32 hex digits (pairing.ts:78). */
const POLL_TOKEN = /^pair_[A-Za-z0-9_-]{8,200}$/;
/** A machine key: `ccm_` and 32 hex digits (pairing.ts:171), as boards.set accepts one. */
const KEY = /^ccm_[A-Za-z0-9_-]{8,196}$/;
const ISO_TIME = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z$/;
/** The board's 410 for a pairing whose key it already handed over (pairing.ts:164). */
const ALREADY_COLLECTED = /already collected/i;

export type StartResult =
  | { status: "waiting"; pairing: string; code: string; expires_at: string }
  | { status: "failed"; message: string };

/** How a pairing ended, as pair.wait answers it. */
export type Outcome =
  /** The board handed over the key, for the board the person chose in the console. */
  | { status: "paired"; tenant: string; repo: string; key: string }
  /** 410: the code expired, or the board does not know it. Nothing was made. */
  | { status: "gone"; message: string }
  /** 410 "already collected": the board made a key for this pairing, and its answer never arrived. */
  | { status: "lost"; message: string }
  /** The board answered in a way that ends the pairing, or stopped answering. */
  | { status: "failed"; message: string }
  /** pair.cancel, or a newer pair.start, ended it. */
  | { status: "canceled" };

export type RevokeResult =
  | { status: "revoked"; tenant?: string; repo?: string }
  /** 401: the board holds no such key open, never valid or already revoked. */
  | { status: "not_held"; message: string }
  | { status: "failed"; message: string };

type Pairing = {
  id: string;
  /** The board's origin. */
  base: string;
  /** The poll token. It never leaves this module. */
  token: string;
  /** On the monotonic clock: when the core stops asking on its own. */
  deadline: number;
  outcome: Outcome | null;
  /** Each pair.wait waiting for the outcome. */
  waiters: Set<() => void>;
  /** Stops the poll. */
  controller: AbortController;
};

/** An answer read whole, its body parsed when it is JSON. */
type Answer = { response: Response; body: unknown };

export class Pairings {
  /** Every pairing held: the one under way, and those that ended and were not answered yet. */
  private readonly held = new Map<string, Pairing>();

  constructor(private readonly runtime: Runtime) {}

  /**
   * POST /v1/pair: asks the board at `base` for a code, and starts asking every 2 seconds
   * whether the person typed it. The core waits on one code at a time: a pairing still
   * under way is canceled. Sent once, whatever happens.
   */
  async start(base: string, label: string, signal: AbortSignal): Promise<StartResult> {
    const host = new URL(base).host;
    const sent = await this.send(`${origin(base)}/v1/pair`, signal, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ label }),
    });
    if ("message" in sent) return { status: "failed", message: sent.message };
    const { response, body } = sent;
    if (response.status !== 201 || outsidePerimeter(response, host)) {
      return { status: "failed", message: refusal(response, body, host) };
    }
    const answer = body as Record<string, unknown> | null;
    const code = answer?.code;
    const token = answer?.poll_token;
    const expiresAt = answer?.expires_at;
    if (
      typeof code !== "string" ||
      !CODE.test(code) ||
      typeof token !== "string" ||
      !POLL_TOKEN.test(token) ||
      typeof expiresAt !== "string" ||
      !ISO_TIME.test(expiresAt)
    ) {
      return { status: "failed", message: `${host} answered without a code this Mac can show.` };
    }
    // The request ran out of time as the board answered: nobody reads this answer, so
    // nothing is held. The code expires unused, and no key is made for it.
    if (signal.aborted) throw abortError();

    for (const pairing of this.held.values()) {
      if (pairing.outcome === null) this.end(pairing, { status: "canceled" });
      else if (pairing.outcome.status !== "paired") this.held.delete(pairing.id);
    }
    const pairing: Pairing = {
      id: crypto.randomUUID(),
      base: origin(base),
      token,
      deadline: this.runtime.monotonic() + PAIRING.pollLimitMs,
      outcome: null,
      waiters: new Set(),
      controller: new AbortController(),
    };
    this.held.set(pairing.id, pairing);
    this.runtime.log(`pairing: ${host} gave a code`);
    void this.poll(pairing);
    return { status: "waiting", pairing: pairing.id, code, expires_at: expiresAt };
  }

  /**
   * How the pairing ended, once it has: the answer that takes it is the one that ends
   * the pairing here, and the core forgets the pairing, its key included. Rejects with
   * an AbortError when `signal` aborts first, and takes nothing. Null when the core holds
   * no such pairing.
   */
  async wait(id: string, signal: AbortSignal): Promise<({ pairing: string } & Outcome) | null> {
    const pairing = this.held.get(id);
    if (!pairing) return null;
    if (pairing.outcome === null) {
      await new Promise<void>((resolve, reject) => {
        if (signal.aborted) {
          reject(abortError());
          return;
        }
        const onAbort = () => {
          pairing.waiters.delete(ended);
          reject(abortError());
        };
        const ended = () => {
          signal.removeEventListener("abort", onAbort);
          resolve();
        };
        pairing.waiters.add(ended);
        signal.addEventListener("abort", onAbort, { once: true });
      });
    }
    // The request's time ran out as the pairing ended: its answer is a timeout, so it
    // takes nothing, and the next pair.wait gets the outcome. Nothing runs between this
    // check and the answer: the request's deadline is a timer, which waits its turn.
    if (signal.aborted) throw abortError();
    if (this.held.get(id) !== pairing || pairing.outcome === null) return null;
    this.held.delete(id);
    return { pairing: id, ...pairing.outcome };
  }

  /**
   * Stops asking about a pairing that has not ended: its outcome is canceled. One that
   * ended stays for pair.wait to take, so a key the board already handed over is never
   * dropped. Null when the core holds no such pairing.
   */
  cancel(id: string): { pairing: string; canceled: boolean } | null {
    const pairing = this.held.get(id);
    if (!pairing) return null;
    if (pairing.outcome !== null) return { pairing: id, canceled: false };
    this.end(pairing, { status: "canceled" });
    return { pairing: id, canceled: true };
  }

  /** DELETE /v1/pair with the key: the board revokes it. Sent once, whatever happens. */
  async revoke(base: string, key: string, signal: AbortSignal): Promise<RevokeResult> {
    const host = new URL(base).host;
    const sent = await this.send(`${origin(base)}/v1/pair`, signal, {
      method: "DELETE",
      headers: { authorization: `Bearer ${key}` },
    });
    if ("message" in sent) return { status: "failed", message: sent.message };
    const { response, body } = sent;
    // Only the board's own answer decides: a sign-in page's 200 revokes nothing.
    if (response.status >= 500 || outsidePerimeter(response, host)) {
      return { status: "failed", message: refusal(response, body, host) };
    }
    if (response.status === 200) {
      const answer = body as Record<string, unknown> | null;
      const tenant = answer?.tenant;
      const repo = answer?.repo;
      if (typeof tenant === "string" && typeof repo === "string" && isBoardName(tenant, repo)) {
        return { status: "revoked", tenant, repo };
      }
      return { status: "revoked" };
    }
    if (response.status === 401) {
      return { status: "not_held", message: boardMessage(body) ?? `${host} holds no such key open.` };
    }
    return { status: "failed", message: refusal(response, body, host) };
  }

  /** Stops every poll: the app has gone. */
  stop(): void {
    for (const pairing of this.held.values()) pairing.controller.abort();
  }

  private end(pairing: Pairing, outcome: Outcome): void {
    if (pairing.outcome !== null) return;
    pairing.outcome = outcome;
    pairing.controller.abort();
    const board = outcome.status === "paired" ? ` with ${outcome.tenant}/${outcome.repo}` : "";
    this.runtime.log(`pairing: ended ${outcome.status}${board}`);
    for (const waiter of pairing.waiters) waiter();
    pairing.waiters.clear();
  }

  /** Asks the board every 2 seconds until it answers with the key, or with a reason to stop. */
  private async poll(pairing: Pairing): Promise<void> {
    const signal = pairing.controller.signal;
    const host = new URL(pairing.base).host;
    let wait: number = PAIRING.pollMs;
    try {
      for (;;) {
        await this.runtime.sleep(wait, signal);
        if (this.runtime.monotonic() >= pairing.deadline) {
          this.end(pairing, {
            status: "failed",
            message: `${host} did not hand over a key before the code expired: ask for a new code.`,
          });
          return;
        }
        const step = await this.collect(pairing, host, signal);
        if (step === "again") {
          wait = PAIRING.pollMs;
        } else if (step === "slow_down") {
          wait = PAIRING.slowDownMs;
        } else {
          this.end(pairing, step);
          return;
        }
      }
    } catch {
      // Aborted: the pairing ended, or the core is exiting.
    }
  }

  /** One GET /v1/pair/<poll token>, and what it decides. */
  private async collect(pairing: Pairing, host: string, signal: AbortSignal): Promise<Outcome | "again" | "slow_down"> {
    const sent = await this.send(`${pairing.base}/v1/pair/${pairing.token}`, signal, { method: "GET" });
    // No answer, or a 5xx: the board may have made the key and the answer been lost on
    // the way. The next poll asks again, and the board's 410 says so if it was.
    if ("message" in sent) return "again";
    const { response, body } = sent;
    if (response.status >= 500) return "again";
    const perimeter = outsidePerimeter(response, host);
    if (perimeter) return { status: "failed", message: perimeter.message };
    const answer = body as Record<string, unknown> | null;
    if (response.status >= 200 && response.status < 300) {
      if (answer?.ok === true && answer.pending === true) return "again";
      const { token, tenant, repo } = answer ?? {};
      if (
        answer?.ok === true &&
        answer.pending === false &&
        typeof token === "string" &&
        KEY.test(token) &&
        typeof tenant === "string" &&
        typeof repo === "string" &&
        isBoardName(tenant, repo)
      ) {
        return { status: "paired", tenant, repo, key: token };
      }
      // An answer this core cannot read may have held the key: the board has then
      // marked the pairing collected, and the next poll's 410 says so.
      return "again";
    }
    if (response.status === 410) {
      const message = boardMessage(body) ?? "The board no longer knows this code.";
      return { status: ALREADY_COLLECTED.test(message) ? "lost" : "gone", message };
    }
    if (response.status === 429) return "slow_down";
    return { status: "failed", message: refusal(response, body, host) };
  }

  /**
   * Sends one request to the board, with the protocol header, following no redirect, and
   * reads its whole answer within the time one request may take. The answer, or why there
   * is none. Rejects only with an AbortError, when `signal` aborts.
   */
  private async send(
    url: string,
    signal: AbortSignal,
    init: { method: "GET" | "POST" | "DELETE"; headers?: Record<string, string>; body?: string },
  ): Promise<Answer | { message: string }> {
    const host = new URL(url).host;
    const controller = new AbortController();
    const timer = new AbortController();
    let late = false;
    const abort = () => controller.abort();
    if (signal.aborted) throw abortError();
    signal.addEventListener("abort", abort, { once: true });
    this.runtime.sleep(PAIRING.requestTimeoutMs, timer.signal).then(
      () => {
        late = true;
        controller.abort();
      },
      () => {},
    );
    const unanswered = (reason: string) => ({
      message: late
        ? `${host} did not answer within ${PAIRING.requestTimeoutMs / 1000} s${init.method === "GET" ? "" : ", and nothing was sent again"}.`
        : `${reason}${init.method === "GET" ? "" : ", and nothing was sent again"}.`,
    });
    try {
      let response: Response;
      try {
        response = await this.runtime.fetch(url, {
          method: init.method,
          headers: { ...init.headers, "cc-protocol": String(BOARD_PROTOCOL), accept: "application/json" },
          body: init.body,
          redirect: "manual",
          signal: controller.signal,
        });
      } catch (error) {
        if (signal.aborted) throw abortError();
        return unanswered(`Could not reach ${host} (${errorName(error)})`);
      }
      let body: unknown = null;
      try {
        const text = new TextDecoder().decode(await response.arrayBuffer());
        try {
          body = JSON.parse(text);
        } catch {
          body = null;
        }
      } catch (error) {
        if (signal.aborted) throw abortError();
        return unanswered(`${host} stopped answering midway (${errorName(error)})`);
      }
      return { response, body };
    } finally {
      signal.removeEventListener("abort", abort);
      timer.abort();
    }
  }
}

/**
 * The board's own words in an answer: `{"error": "…"}`, or the first of
 * `{"failures": [{"field", "message"}]}` (pairing.ts:34). Redacted, and cut to the 500
 * characters a message may have.
 */
function boardMessage(body: unknown): string | null {
  if (typeof body !== "object" || body === null) return null;
  const { error, failures } = body as { error?: unknown; failures?: unknown };
  if (typeof error === "string") return cut(redact(error), 500);
  if (Array.isArray(failures)) {
    const first = failures[0] as { message?: unknown } | undefined;
    if (typeof first?.message === "string") return cut(redact(first.message), 500);
  }
  return null;
}

/** Why the board did not do what was asked, in its words where it gave them. */
function refusal(response: Response, body: unknown, host: string): string {
  if (response.status >= 500) return `${host} answered ${response.status}, and nothing was sent again.`;
  const perimeter = outsidePerimeter(response, host);
  if (perimeter) return perimeter.message;
  return boardMessage(body) ?? `${host} refused the request (${response.status}).`;
}
