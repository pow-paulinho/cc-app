// The programs the sessions part of the core runs (CC-52), and how it runs each: by absolute
// path, with an environment it builds whole, never the core's own, with no stdin, a time
// limit and a cap on what it reads back. They are herdr-core, /usr/bin/git, /bin/ps and the
// claude the app names; nothing else, and never one a request could choose but claude, whose
// arguments are fixed. CC-60 adds the cycle the app names, with fixed arguments too
// (`start <task>`), and git's fetch and worktree add for a session's start (start.ts); CC-62
// adds it with the arguments of a close or a send-back a person confirmed (cycle.ts), and CC-83
// with a hand-in's note (`submit --note`). CC-65 adds the codex the app names, for a Codex
// session's start, with fixed arguments too (start.ts); asks ps for each process's program as
// well, which tells a codex; and runs lsof, the system's, for the folder each codex works in, and
// nothing else of it.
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
/** CC-65: the system's lsof, which macOS keeps in /usr/sbin and Linux in /usr/bin. */
export function lsofPath(platform: string): string {
  return platform === "darwin" ? "/usr/sbin/lsof" : "/usr/bin/lsof";
}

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

/** CC-65: the name of the program a Codex session runs: Codex's own, and not the node that npm's starts it with. */
export const CODEX_NAME = "codex";

/**
 * CC-65: whether ps's comm names Codex's own program: `codex`, or `codex-` and more, as npm's
 * install has named it for each system (`codex-aarch64-apple-darwin`) and as a host's sessions
 * are told (CC-64). comm is the program's path on macOS, and its name on Linux, cut to 15
 * characters there.
 */
export function isCodexProgram(comm: string): boolean {
  const name = comm.slice(comm.lastIndexOf("/") + 1);
  return name === CODEX_NAME || name.startsWith(`${CODEX_NAME}-`);
}

/**
 * Each process's parent, from one run of ps: what tells which session started which. Since
 * CC-65, also the processes whose program is Codex's (isCodexProgram): ps's comm, read for that
 * and kept for nothing else.
 */
export async function processParents(programs: Programs): Promise<{ parents: Map<number, number>; codex: Set<number> } | null> {
  const ran = await programs.run([PS, "-A", "-o", "pid=", "-o", "ppid=", "-o", "comm="], {
    env: { PATH: "/usr/bin:/bin", LC_ALL: "C" },
    timeoutMs: 5000,
    maxBytes: 4 * 1024 * 1024,
  });
  if (ran.status !== 0) return null;
  const parents = new Map<number, number>();
  const codex = new Set<number>();
  for (const line of ran.stdout.split("\n")) {
    const match = /^\s*(\d+)\s+(\d+)(?:\s+(.*))?$/.exec(line);
    if (!match) continue;
    const pid = Number(match[1]);
    parents.set(pid, Number(match[2]));
    const program = (match[3] ?? "").trimEnd();
    if (isCodexProgram(program)) codex.add(pid);
  }
  return { parents, codex };
}

/** CC-65: the most processes one lsof asks of. */
export const LSOF_PIDS_MAX = 50;

/**
 * CC-65: the folder each of `pids` works in, from one run of lsof asked for their cwd alone:
 * nothing else of them, not their files, their command line or their environment. A process
 * lsof does not answer for, gone or not this user's, has none.
 */
export async function workingFolders(programs: Programs, pids: number[], platform: string): Promise<Map<number, string>> {
  const asked = [...new Set(pids)].filter((pid) => Number.isInteger(pid) && pid > 1).slice(0, LSOF_PIDS_MAX);
  const folders = new Map<number, string>();
  if (asked.length === 0) return folders;
  const ran = await programs.run([lsofPath(platform), "-w", "-n", "-P", "-a", "-d", "cwd", "-F", "n", "-p", asked.join(",")], {
    env: { PATH: "/usr/bin:/bin", LC_ALL: "C" },
    timeoutMs: 5000,
    maxBytes: 256 * 1024,
  });
  // lsof exits 1 when one of the processes asked of has gone, and answers for the others all the same.
  if (ran.timedOut || ran.tooLong) return folders;
  let pid: number | undefined;
  for (const line of ran.stdout.split("\n")) {
    if (line.startsWith("p")) {
      const read = Number(line.slice(1));
      pid = asked.includes(read) ? read : undefined;
    } else if (line.startsWith("n") && pid !== undefined && !folders.has(pid)) {
      const folder = lsofName(line.slice(1));
      if (folder?.startsWith("/") && folder.length <= 1024 && !/[\0\r\n]/.test(folder)) folders.set(pid, folder);
    }
  }
  return folders;
}

/**
 * A name as lsof prints it, which writes each byte it deems unprintable, as any past ASCII is,
 * as \xNN: the name's own bytes, read as UTF-8; or none, when they are not UTF-8.
 */
export function lsofName(printed: string): string | undefined {
  if (!printed.includes("\\x")) return printed;
  const bytes: number[] = [];
  for (let i = 0; i < printed.length; i++) {
    const hex = printed[i] === "\\" && printed[i + 1] === "x" ? printed.slice(i + 2, i + 4) : "";
    if (/^[0-9a-fA-F]{2}$/.test(hex)) {
      bytes.push(Number.parseInt(hex, 16));
      i += 3;
      continue;
    }
    const code = printed.charCodeAt(i);
    if (code > 0x7f) return undefined;
    bytes.push(code);
  }
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(new Uint8Array(bytes));
  } catch {
    return undefined;
  }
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
