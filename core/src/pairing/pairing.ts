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
// not come is reported, and the person presses again. Each goes out on a connection of its
// own: Bun sends a request again by itself when the pooled connection it went out on dies
// once it is written, and it does so for DELETE. Only the poll repeats, and an answer it
// misses is no loss: the next poll asks again, and the board's 410 says if it made the key.
//
// A poll's GET is never cut short but by the core's exit: its answer may carry the key, so
// a pairing stopped while one is on its way ends with that answer.
//
// The poll token never leaves this module: no answer carries it, and no log line. The
// key leaves it once, in the pair.wait answer that ends the pairing; until that answer
// takes it, the core holds it in memory, and then forgets it.
//
// An invite ticket (CC-36) is a poll token too: the console makes one with the board
// already chosen (POST /v1/pair/invite, which only a person in the console sends), and
// shows it as `cycle connect pair_…`. pair.ticket brings it from the app, and the core
// collects its key with the same GET a code's poll sends, at once rather than in 2
// seconds, and with the same outcomes, pair.wait and pair.cancel. The ticket goes no
// further than the token of a code does: no answer, no log line.

import { BOARD_PROTOCOL, isBoardName, origin, outsidePerimeter } from "../board/client.ts";
import { couldNotReach } from "../network/unreachable.ts";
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
  /**
   * When the core stops asking about a ticket on its own (CC-36). A ticket was confirmed
   * when the console made it, so the board's first answer decides; only a poll that got no
   * answer is sent again, and a minute of them is enough to say the board is not answering.
   */
  ticketLimitMs: 60_000,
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
/** What a ticket that is a code's poll token, which nobody confirmed, is: the CLI's words for it (cycle connect). */
const NOT_A_TICKET = "That link is not a connection invite. Copy it again from the board.";

export type StartResult =
  | { status: "waiting"; pairing: string; code: string; expires_at: string }
  | { status: "failed"; message: string };

/** How a pairing ended, as pair.wait answers it. */
export type Outcome =
  /** The board handed over the key, for the board the person chose in the console. */
  | { status: "paired"; tenant: string; repo: string; key: string }
  /** 410: the code expired, or the board does not know it. Nothing was made. */
  | { status: "gone"; message: string }
  /**
   * 410 "already collected": the board made a key for this pairing, and its answer never
   * arrived. `unconfirmed` when the board never said so: a poll went unanswered, and the
   * pairing then ended another way before the board said whether it made the key.
   */
  | { status: "lost"; message: string; unconfirmed?: true }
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
  /** Each pair.wait, and each pair.cancel, waiting for the outcome. */
  waiters: Set<() => void>;
  /** Stops the poll between its requests, and the request on its way only when the core exits. */
  controller: AbortController;
  /** A poll's GET is on its way: its answer may carry the key. */
  collecting: boolean;
  /** pair.cancel, or a newer pair.start, stopped it while a GET was on its way: no poll follows. */
  stopping: boolean;
  /**
   * A poll got no answer, a 5xx or an answer the core could not read, and the board has not
   * said since that the code is waiting: it may have made the key, and its answer been lost.
   */
  unanswered: boolean;
  /** An invite ticket the console made, which pair.ticket brought (CC-36), rather than a code this core asked for. */
  ticket: boolean;
};

/** What one poll learned. */
type Step = Outcome | "pending" | "unanswered" | "slow_down";

/** An answer read whole, its body parsed when it is JSON. */
type Answer = { response: Response; body: unknown };

export class Pairings {
  /** Every pairing held: the one under way, and those that ended and were not answered yet. */
  private readonly held = new Map<string, Pairing>();

  constructor(private readonly runtime: Runtime) {}

  /**
   * POST /v1/pair: asks the board at `base` for a code, and starts asking every 2 seconds
   * whether the person typed it. The core waits on one code at a time: a pairing still
   * under way is stopped, as pair.cancel stops it. Sent once, whatever happens.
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

    // A pairing still under way is stopped. One that ended, however it ended, waits for its
    // own pair.wait: a lost one names a machine the person is to remove.
    for (const pairing of this.held.values()) {
      if (pairing.outcome === null) this.halt(pairing);
    }
    const pairing = this.begin(base, token, false);
    this.runtime.log(`pairing: ${host} gave a code`);
    void this.poll(pairing);
    return { status: "waiting", pairing: pairing.id, code, expires_at: expiresAt };
  }

  /**
   * Collects the key of an invite ticket the console made (CC-36): GET /v1/pair/<ticket>
   * at once, and again only when no answer came, for a minute at most. It ends as a code's
   * pairing does, for pair.wait to take: paired, with the board the console chose; gone
   * when the board does not know the ticket, it expired, or another machine collected it;
   * failed when it is a code's poll token nobody confirmed, or the board answered otherwise.
   * A pairing still under way is stopped, as a newer pair.start stops it.
   */
  ticketPairing(base: string, ticket: string): { status: "waiting"; pairing: string } {
    for (const pairing of this.held.values()) {
      if (pairing.outcome === null) this.halt(pairing);
    }
    const pairing = this.begin(base, ticket, true);
    this.runtime.log(`pairing: a ticket for ${new URL(base).host}`);
    void this.poll(pairing);
    return { status: "waiting", pairing: pairing.id };
  }

  private begin(base: string, token: string, ticket: boolean): Pairing {
    const pairing: Pairing = {
      id: crypto.randomUUID(),
      base: origin(base),
      token,
      deadline: this.runtime.monotonic() + (ticket ? PAIRING.ticketLimitMs : PAIRING.pollLimitMs),
      outcome: null,
      waiters: new Set(),
      controller: new AbortController(),
      collecting: false,
      stopping: false,
      unanswered: false,
      ticket,
    };
    this.held.set(pairing.id, pairing);
    return pairing;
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
    await this.ended(pairing, signal);
    // The request's time ran out as the pairing ended: its answer is a timeout, so it
    // takes nothing, and the next pair.wait gets the outcome. Nothing runs between this
    // check and the answer: the request's deadline is a timer, which waits its turn.
    if (signal.aborted) throw abortError();
    if (this.held.get(id) !== pairing || pairing.outcome === null) return null;
    this.held.delete(id);
    return { pairing: id, ...pairing.outcome };
  }

  /**
   * Stops asking about a pairing that has not ended. With no poll on its way, it ends at
   * once: canceled, or lost when a poll went unanswered since the board last said the code
   * was waiting. With a poll on its way, whose answer may carry the key, no other follows
   * it, and that answer decides: pair.cancel answers once it has, within the 10 seconds a
   * request may take. `canceled` is whether the pairing ended canceled. One that ended any
   * other way, before or now, stays for pair.wait to take, so a key the board handed over is
   * never dropped. Null when the core holds no such pairing.
   */
  async cancel(id: string, signal: AbortSignal): Promise<{ pairing: string; canceled: boolean } | null> {
    const pairing = this.held.get(id);
    if (!pairing) return null;
    this.halt(pairing);
    await this.ended(pairing, signal);
    return { pairing: id, canceled: pairing.outcome?.status === "canceled" };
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
    const unconfirmed = outcome.status === "lost" && outcome.unconfirmed ? ", unconfirmed" : "";
    this.runtime.log(`pairing: ended ${outcome.status}${board}${unconfirmed}`);
    for (const waiter of pairing.waiters) waiter();
    pairing.waiters.clear();
  }

  /** Resolves once the pairing has ended; rejects with an AbortError when `signal` aborts first. */
  private ended(pairing: Pairing, signal: AbortSignal): Promise<void> {
    if (pairing.outcome !== null) return Promise.resolve();
    return new Promise<void>((resolve, reject) => {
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

  /**
   * Stops a pairing under way, for pair.cancel or a newer pair.start: at once when no GET
   * is on its way, and otherwise once its answer has come, which decides how it ends.
   */
  private halt(pairing: Pairing): void {
    if (pairing.outcome !== null) return;
    if (pairing.collecting) {
      pairing.stopping = true;
      return;
    }
    this.end(pairing, this.stopped(pairing));
  }

  /** How a pairing stopped by the person ends: canceled, unless the board may have made the key. */
  private stopped(pairing: Pairing): Outcome {
    return this.unconfirmed(pairing, "Then the pairing was canceled.") ?? { status: "canceled" };
  }

  /**
   * Lost, unconfirmed, for a pairing that ends while the board may have made the key: a
   * poll went unanswered, and the board has not said since that the code was waiting. Null
   * when no poll did.
   */
  private unconfirmed(pairing: Pairing, then: string): Outcome | null {
    if (!pairing.unanswered) return null;
    const host = new URL(pairing.base).host;
    return {
      status: "lost",
      unconfirmed: true,
      message: cut(`A poll of ${host} got no answer the core could read, so the board may have made a key that never arrived. ${then}`, 500),
    };
  }

  /** Asks the board every 2 seconds until it answers with the key, or with a reason to stop. */
  private async poll(pairing: Pairing): Promise<void> {
    const signal = pairing.controller.signal;
    const host = new URL(pairing.base).host;
    // A ticket was confirmed when the console made it: its first GET goes at once.
    let wait: number = pairing.ticket ? 0 : PAIRING.pollMs;
    try {
      for (;;) {
        if (wait > 0) await this.runtime.sleep(wait, signal);
        if (signal.aborted) throw abortError();
        if (this.runtime.monotonic() >= pairing.deadline) {
          this.end(
            pairing,
            pairing.ticket
              ? (this.unconfirmed(pairing, "Then the core stopped asking.") ?? {
                  status: "failed",
                  message: `${host} did not hand over the ticket's key within a minute: try the link again.`,
                })
              : (this.unconfirmed(pairing, "Then the code expired before the board said whether it had.") ?? {
                  status: "failed",
                  message: `${host} did not hand over a key before the code expired: ask for a new code.`,
                }),
          );
          return;
        }
        // Nothing stops this GET but the core's exit: pair.cancel and a newer pair.start
        // wait for its answer, which may carry the key.
        pairing.collecting = true;
        let step: Step;
        try {
          step = await this.collect(pairing, host, signal);
        } finally {
          pairing.collecting = false;
        }
        if (step === "pending") pairing.unanswered = false;
        if (step === "unanswered") pairing.unanswered = true;
        // A ticket the console made is confirmed already: one that is waiting for a person
        // is a code's poll token, which this Mac did not ask for (cycle connect's words).
        if (step === "pending" && pairing.ticket) step = { status: "failed", message: NOT_A_TICKET };
        if (typeof step === "object") {
          const failed = step.status === "failed" ? this.unconfirmed(pairing, `Then the pairing stopped: ${step.message}`) : null;
          this.end(pairing, failed ?? step);
          return;
        }
        if (pairing.stopping) {
          this.end(pairing, this.stopped(pairing));
          return;
        }
        wait = step === "slow_down" ? PAIRING.slowDownMs : PAIRING.pollMs;
      }
    } catch {
      // Aborted: the pairing ended, or the core is exiting.
    }
  }

  /** One GET /v1/pair/<poll token>, and what it decides. */
  private async collect(pairing: Pairing, host: string, signal: AbortSignal): Promise<Step> {
    const sent = await this.send(`${pairing.base}/v1/pair/${pairing.token}`, signal, { method: "GET", once: pairing.ticket });
    // No answer, or a 5xx: the board may have made the key and the answer been lost on
    // the way. The next poll asks again, and the board's 410 says so if it was.
    if ("message" in sent) return "unanswered";
    const { response, body } = sent;
    if (response.status >= 500) return "unanswered";
    const perimeter = outsidePerimeter(response, host);
    if (perimeter) return { status: "failed", message: perimeter.message };
    const answer = body as Record<string, unknown> | null;
    if (response.status >= 200 && response.status < 300) {
      // The code is still waiting: the board has made no key for it yet (pairing.ts:163-167).
      if (answer?.ok === true && answer.pending === true) return "pending";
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
      return "unanswered";
    }
    if (response.status === 410) {
      const message = boardMessage(body) ?? (pairing.ticket ? "That link has already been used or has expired. Mint a new one from the board." : "The board no longer knows this code.");
      // A ticket's key collected with no poll of this core unanswered was collected by
      // another machine, the console having shown the ticket: nothing was made for this Mac.
      const ours = !pairing.ticket || pairing.unanswered;
      return { status: ALREADY_COLLECTED.test(message) && ours ? "lost" : "gone", message };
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
    init: { method: "GET" | "POST" | "DELETE"; headers?: Record<string, string>; body?: string; once?: boolean },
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
    // What no answer means for the pairing: a POST or a DELETE is never sent again on its own.
    const again = init.method === "GET" ? "" : ", and nothing was sent again";
    // Why there is no answer, in plain words: never the name of the error the fetch threw.
    const unanswered = (why: string) => ({
      message: late ? `${host} did not answer within ${PAIRING.requestTimeoutMs / 1000} s${again}.` : why,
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
          // POST and DELETE on a connection of their own, which is not kept: on a pooled
          // one that dies once the request is written, Bun sends a DELETE again by itself.
          // A ticket's GET too (CC-36): its first answer hands the key over, and the poll,
          // not Bun, decides whether to ask again.
          ...(init.method === "GET" && !init.once ? {} : { keepalive: false }),
        });
      } catch (error) {
        if (signal.aborted) throw abortError();
        return unanswered(couldNotReach(host, error, again));
      }
      let body: unknown = null;
      try {
        const text = new TextDecoder().decode(await response.arrayBuffer());
        try {
          body = JSON.parse(text);
        } catch {
          body = null;
        }
      } catch {
        if (signal.aborted) throw abortError();
        return unanswered(`${host} stopped answering midway${again}.`);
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
