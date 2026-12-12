// The one place the core touches its runtime: the network, the clock and stderr.
//
// Node-compatible APIs only (fetch, setTimeout, process.stderr), so the fallback
// runtime the signing proof (CC-3) may call for replaces this file and nothing else.
// Tests hand the core's modules a Runtime of their own, with a stub network and a
// clock they move.

export type Fetch = (url: string, init: RequestInit) => Promise<Response>;

export interface Runtime {
  fetch: Fetch;
  /** Milliseconds since the epoch: for the times the app is shown, and the board's expiries. */
  now(): number;
  /**
   * Milliseconds on a clock that only moves forward, from any origin: for every interval
   * the core keeps, so a change to the Mac's clock moves no read.
   */
  monotonic(): number;
  /** Resolves after `ms`, or rejects with an AbortError once `signal` aborts. */
  sleep(ms: number, signal?: AbortSignal): Promise<void>;
  /** One line to stderr, with anything shaped like a key or a poll token taken out. */
  log(message: string): void;
}

/**
 * A machine key or a pairing poll token, as they would appear in text. A key is found
 * wherever it starts, even glued to a word; a poll token only at a word's start, so
 * "repair_kit" stays.
 */
const SECRET = /(ccm|\bpair)_[A-Za-z0-9_-]+/g;

/** The text with every key and poll token replaced by a marker. */
export function redact(text: string): string {
  return text.replace(SECRET, "$1_[redacted]");
}

export function abortError(): Error {
  const error = new Error("The operation was aborted.");
  error.name = "AbortError";
  return error;
}

export function sleep(ms: number, signal?: AbortSignal): Promise<void> {
  return new Promise((resolve, reject) => {
    if (signal?.aborted) {
      reject(abortError());
      return;
    }
    const timer = setTimeout(() => {
      signal?.removeEventListener("abort", onAbort);
      resolve();
    }, ms);
    const onAbort = () => {
      clearTimeout(timer);
      reject(abortError());
    };
    signal?.addEventListener("abort", onAbort, { once: true });
  });
}

/** The runtime the compiled core runs on. */
export const systemRuntime: Runtime = {
  fetch: (url, init) => fetch(url, init),
  now: () => Date.now(),
  monotonic: () => performance.now(),
  sleep,
  log: (message) => {
    process.stderr.write(`cc-core: ${redact(message)}\n`);
  },
};
