// The programs the sessions part of the core runs (CC-52), and how it runs each: by absolute
// path, with an environment it builds whole, never the core's own, with no stdin, a time
// limit and a cap on what it reads back. They are herdr-core, /usr/bin/git, /bin/ps and the
// claude the app names; nothing else, and never one a request could choose but claude, whose
// arguments are fixed. CC-60 adds the cycle the app names, with fixed arguments too
// (`start <task>`), and git's fetch and worktree add for a session's start (start.ts); CC-62
// adds it with the arguments of a close or a send-back a person confirmed (cycle.ts).
//
// Each run the core starts is ended by its own pid when the core stops, and none outlives
// its limit.

export type Ran = {
  status: number | null;
  stdout: string;
  stderr: string;
  timedOut: boolean;
  tooLong: boolean;
  /** CC-62: what it printed past a cap was read and dropped (readsOn, or stderr past its cap). */
  cut?: boolean;
  /** CC-62: the signal that ended it, when one did that was not the core's own. */
  signal?: string;
  /** CC-62: the core stopped, and ended it with the rest. */
  stopped?: boolean;
};

export type RunOptions = {
  env: Record<string, string>;
  cwd?: string;
  timeoutMs: number;
  /** The most bytes of stdout it keeps; past it, the program is ended and tooLong set. */
  maxBytes: number;
  /** CC-60: ends the program, as its limit does, once the request it runs for is aborted. */
  signal?: AbortSignal;
  /** CC-62: past maxBytes, the program runs on to its end, and what it prints more is dropped. */
  readsOn?: boolean;
  /** CC-62: the most bytes of stderr it keeps; 16 KiB unless said. */
  maxErrorBytes?: number;
};

/** The system's own folders, and nothing of the person's PATH. */
export const SYSTEM_PATH = "/usr/bin:/bin:/usr/sbin:/sbin";

export const GIT = "/usr/bin/git";
/**
 * What every git the core runs is given first (CC-60): no fsmonitor, and no hook, so that
 * nothing of the repository's runs, whatever its own config says. git fetch runs the
 * reference-transaction hook, and git worktree add the post-checkout one too, unless told this;
 * the read-only commands run none, and are given it all the same.
 */
export const GIT_SAFE = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"] as const;
export const PS = "/bin/ps";

export class Programs {
  private readonly running = new Set<{ kill(signal?: number): void }>();
  private stopped = false;

  /** Runs one program to its end, or to its limit. Never throws for the program's sake. */
  async run(argv: string[], options: RunOptions): Promise<Ran> {
    if (this.stopped || !argv[0]?.startsWith("/")) {
      return { status: null, stdout: "", stderr: "not run", timedOut: false, tooLong: false };
    }
    let child: ReturnType<typeof Bun.spawn>;
    try {
      child = Bun.spawn(argv, {
        env: options.env,
        cwd: options.cwd ?? "/",
        stdin: "ignore",
        stdout: "pipe",
        stderr: "pipe",
      });
    } catch (error) {
      return { status: null, stdout: "", stderr: (error as Error).message, timedOut: false, tooLong: false };
    }
    const handle = { kill: (signal?: number) => child.kill(signal) };
    this.running.add(handle);
    let timedOut = false;
    let tooLong = false;
    let cut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      child.kill(9);
    }, options.timeoutMs);
    // CC-60: a request aborted ends what it ran, as the limit does.
    const aborted = () => {
      timedOut = true;
      child.kill(9);
    };
    if (options.signal?.aborted) aborted();
    else options.signal?.addEventListener("abort", aborted, { once: true });
    try {
      const [stdout, stderr] = await Promise.all([
        readCapped(child.stdout as ReadableStream<Uint8Array>, options.maxBytes, () => {
          if (options.readsOn) {
            cut = true;
            return;
          }
          tooLong = true;
          child.kill(9);
        }),
        readCapped(child.stderr as ReadableStream<Uint8Array>, options.maxErrorBytes ?? 16 * 1024, () => {
          cut = true;
        }),
      ]);
      const status = await child.exited;
      const ran: Ran = { status: timedOut || tooLong ? null : status, stdout, stderr, timedOut, tooLong };
      if (cut) ran.cut = true;
      // CC-62: ended by a signal the core did not send, which an exit status alone would hide;
      // or by the core's own stop.
      if (!timedOut && !tooLong && child.signalCode) {
        if (this.stopped) ran.stopped = true;
        else ran.signal = String(child.signalCode);
      }
      return ran;
    } finally {
      clearTimeout(timer);
      options.signal?.removeEventListener("abort", aborted);
      this.running.delete(handle);
    }
  }

  /** Ends every program still running, each by its own pid, and runs no more. */
  stop(): void {
    this.stopped = true;
    for (const child of this.running) child.kill(9);
    this.running.clear();
  }
}

async function readCapped(stream: ReadableStream<Uint8Array>, max: number, over: () => void): Promise<string> {
  const chunks: Uint8Array[] = [];
  let bytes = 0;
  // CC-62: once past the cap, nothing more is kept, so what is kept is the output's start whole.
  let full = false;
  const reader = stream.getReader();
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    if (full || bytes + value.length > max) {
      full = true;
      over();
      // Read on to the end, which the kill brings, and keep nothing more.
      continue;
    }
    bytes += value.length;
    chunks.push(value);
  }
  return Buffer.concat(chunks).toString("utf8");
}

/** Each process's parent, from one run of ps: what tells which session started which. */
export async function processParents(programs: Programs): Promise<Map<number, number> | null> {
  const ran = await programs.run([PS, "-A", "-o", "pid=", "-o", "ppid="], {
    env: { PATH: "/usr/bin:/bin", LC_ALL: "C" },
    timeoutMs: 5000,
    maxBytes: 4 * 1024 * 1024,
  });
  if (ran.status !== 0) return null;
  const parents = new Map<number, number>();
  for (const line of ran.stdout.split("\n")) {
    const match = /^\s*(\d+)\s+(\d+)\s*$/.exec(line);
    if (match) parents.set(Number(match[1]), Number(match[2]));
  }
  return parents;
}

/** The process and its ancestors, nearest first, up to the system's first process. */
export function ancestry(pid: number, parents: Map<number, number>): number[] {
  const chain: number[] = [];
  const seen = new Set<number>();
  let at: number | undefined = pid;
  while (at !== undefined && at > 1 && !seen.has(at) && chain.length < 128) {
    chain.push(at);
    seen.add(at);
    at = parents.get(at);
  }
  return chain;
}
