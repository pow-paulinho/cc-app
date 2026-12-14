// A clock a test moves by hand, and a runtime on it that reads the stub board in this
// process: the core's runtime seam (src/runtime/index.ts) with no real timer and no
// network. `advance` fires every sleep that falls due, in order, and lets each answer
// the stub gives settle before it moves on, so ten minutes of reading run in a second
// and every request happens at the time the reader meant it to.

import { abortError, type Runtime } from "../src/runtime/index.ts";
import type { StubBoard } from "./stub-board.ts";

type Timer = { at: number; seq: number; fire: () => void };

/** A request the reader sent, and when by the test's clock. */
export type Sent = { at: number; method: string; path: string };

/**
 * The error Bun's fetch throws for a request that reached nothing: a TypeError, with the
 * code that says why, such as ECONNREFUSED, ENOTFOUND or ECONNRESET; none when no code is
 * given.
 */
export function fetchError(code?: string, message = "fetch failed"): TypeError {
  return Object.assign(new TypeError(code === undefined ? message : `${code}: ${message}`), code === undefined ? {} : { code });
}

export class TestClock {
  private timers: Timer[] = [];
  private seq = 0;
  /** Requests answered by the stub that have not settled yet. */
  inFlight = 0;
  /**
   * How far the wall clock the runtime reads (`now()`) is from the monotonic one
   * (`monotonic()`, which is `now` here and which every sleep follows). A test steps the
   * Mac's clock by changing it.
   */
  wallOffset = 0;

  constructor(public now = Date.parse("2026-12-11T18:00:00.000Z")) {}

  /** As the runtime's sleep: resolves when the clock reaches it, rejects when `signal` aborts. */
  sleep = (ms: number, signal?: AbortSignal): Promise<void> =>
    new Promise((resolve, reject) => {
      if (signal?.aborted) {
        reject(abortError());
        return;
      }
      const onAbort = () => {
        this.timers = this.timers.filter((timer) => timer !== entry);
        reject(abortError());
      };
      const entry: Timer = {
        at: this.now + Math.max(ms, 0),
        seq: this.seq++,
        fire: () => {
          signal?.removeEventListener("abort", onAbort);
          resolve();
        },
      };
      signal?.addEventListener("abort", onAbort, { once: true });
      this.timers.push(entry);
    });

  /** How many sleeps are waiting. */
  get sleeping(): number {
    return this.timers.length;
  }

  /** Lets everything that can happen without the clock moving happen: answers, and what they start. */
  async settle(): Promise<void> {
    let quiet = 0;
    let last = "";
    for (let turn = 0; turn < 100_000 && quiet < 5; turn++) {
      await new Promise((resolve) => setImmediate(resolve));
      const now = `${this.inFlight}:${this.timers.length}:${this.seq}`;
      quiet = this.inFlight === 0 && now === last ? quiet + 1 : 0;
      last = now;
    }
  }

  /** Moves the clock `ms` forward, firing each sleep at its time, in order. */
  async advance(ms: number): Promise<void> {
    const end = this.now + ms;
    await this.settle();
    for (;;) {
      const due = this.timers.filter((timer) => timer.at <= end);
      if (due.length === 0) break;
      const next = due.reduce((a, b) => (b.at < a.at || (b.at === a.at && b.seq < a.seq) ? b : a));
      this.timers = this.timers.filter((timer) => timer !== next);
      this.now = Math.max(this.now, next.at);
      next.fire();
      await this.settle();
    }
    this.now = end;
    await this.settle();
  }
}

/**
 * A runtime on the test clock whose fetch is answered by the stub in this process. A
 * request held with `hold` waits until the test releases it, before the stub sees it; one
 * whose answer is held with `holdAnswers` reaches the stub at once, which acts on it, and
 * its answer waits. An abort ends either at once, as a real fetch does. One that `reset`
 * names is sent, and fails as a connection the board's side closed; one that `fail` names
 * fails with the error it is given.
 */
export function testRuntime(clock: TestClock, stub: StubBoard) {
  const sent: Sent[] = [];
  const logged: string[] = [];
  const held = new Map<string, Array<() => void>>();
  const heldAnswers = new Map<string, Array<() => void>>();
  const failures: Array<{ prefix: string; method: string; error: unknown }> = [];
  const runtime: Runtime = {
    fetch: (url, init) =>
      new Promise<Response>((resolve, reject) => {
        const signal = init.signal ?? undefined;
        if (signal?.aborted) {
          reject(abortError());
          return;
        }
        const target = new URL(url);
        const path = target.pathname + target.search;
        const method = init.method ?? "GET";
        sent.push({ at: clock.now, method, path });
        const failure = failures.find((f) => f.method === method && path.startsWith(f.prefix));
        if (failure) {
          failures.splice(failures.indexOf(failure), 1);
          reject(failure.error);
          return;
        }
        let settled = false;
        let counted = false;
        const finish = (settle: () => void) => {
          if (settled) return;
          settled = true;
          if (counted) clock.inFlight -= 1;
          settle();
        };
        signal?.addEventListener("abort", () => finish(() => reject(abortError())), { once: true });
        const late = [...heldAnswers.keys()].find((prefix) => path.startsWith(prefix));
        const answer = () => {
          if (settled) return;
          counted = true;
          clock.inFlight += 1;
          stub.handle(new Request(url, { method: init.method, headers: init.headers, body: init.body })).then(
            (response) => {
              const deliver = () => finish(() => resolve(response));
              const waiting = late === undefined ? undefined : heldAnswers.get(late);
              if (waiting === undefined || settled) {
                deliver();
                return;
              }
              // The board has answered; the answer is on its way until the test lets it arrive.
              clock.inFlight -= 1;
              counted = false;
              waiting.push(deliver);
            },
            (error: unknown) => finish(() => reject(error)),
          );
        };
        const gate = [...held.keys()].find((prefix) => path.startsWith(prefix));
        if (gate === undefined) answer();
        else held.get(gate)?.push(answer);
      }),
    now: () => clock.now + clock.wallOffset,
    monotonic: () => clock.now,
    sleep: clock.sleep,
    log: (message) => logged.push(message),
  };
  return {
    runtime,
    sent,
    logged,
    /** Holds every request whose path starts with `prefix` until the release this returns. */
    hold(prefix: string): () => Promise<void> {
      held.set(prefix, []);
      return async () => {
        const waiting = held.get(prefix) ?? [];
        held.delete(prefix);
        for (const go of waiting) go();
        await clock.settle();
      };
    },
    /**
     * The stub acts on every request whose path starts with `prefix` as it comes, and its
     * answer arrives at the release this returns.
     */
    holdAnswers(prefix: string): () => Promise<void> {
      heldAnswers.set(prefix, []);
      return async () => {
        const waiting = heldAnswers.get(prefix) ?? [];
        heldAnswers.delete(prefix);
        for (const deliver of waiting) deliver();
        await clock.settle();
      };
    },
    /** The next `method` request whose path starts with `prefix` fails as a connection reset, as Bun's fetch does. */
    reset(prefix: string, method: string): void {
      failures.push({ prefix, method, error: fetchError("ECONNRESET", "The socket connection was closed unexpectedly.") });
    },
    /** The next `method` request whose path starts with `prefix` fails with `error`, as the runtime's fetch throws it. */
    fail(prefix: string, method: string, error: unknown): void {
      failures.push({ prefix, method, error });
    },
  };
}
