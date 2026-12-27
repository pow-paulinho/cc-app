// Runs the terminal proof's harness (CC-4) and times it (CC-8). The proof only ever
// starts it with the interface CC-4 publishes:
//
//   term-harness attach --command <program> [args...] --dump-screen <path> --ready-file <path>
//                       [--cols N --rows N]
//
// The time from reattach to the screen drawn runs from just before the harness starts to
// the monotonic time it writes when it draws its first full frame. Which monotonic clock
// it writes is not part of the interface, so each is read before it starts and the one
// under which its time falls a plausible interval later is used; the time the proof sees
// the ready file appear, by polling every 2 ms, is kept beside it as a bound.
import { existsSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { matchClock, readClocks } from "./clocks";
import { type Dump, parseDump } from "./screen";

export type Attach = {
  /** Nanoseconds from just before the harness started to its first full frame, by the harness's clock. */
  readyNs: number | null;
  /** The clock that matched, or null when none did. */
  clock: string | null;
  /** Nanoseconds until the proof saw the ready file, polling every 2 ms. */
  observedNs: number | null;
  dump: Dump | null;
  dumpPath: string;
  pid: number;
  error: string | null;
};

export type Running = Attach & { process: ReturnType<typeof Bun.spawn> };

export type HarnessOptions = {
  harness: string[];
  cols: number;
  rows: number;
  /** Where the dump, ready file and the harness's own output go. */
  dir: string;
  /** A name for this attach, unique in dir. */
  label: string;
  timeoutMs?: number;
};

/** Starts the harness on a command and waits for its first full frame; it stays running. */
export async function attach(command: string[], options: HarnessOptions): Promise<Running> {
  const dumpPath = join(options.dir, `${options.label}.screen.txt`);
  const readyPath = join(options.dir, `${options.label}.ready`);
  const outPath = join(options.dir, `${options.label}.harness.log`);
  for (const path of [dumpPath, readyPath]) rmSync(path, { force: true });
  const args = [
    ...options.harness,
    "attach",
    "--command",
    ...command,
    "--dump-screen",
    dumpPath,
    "--ready-file",
    readyPath,
    "--cols",
    String(options.cols),
    "--rows",
    String(options.rows),
  ];
  writeFileSync(outPath, `$ ${args.map((a) => (/[\s"']/.test(a) ? JSON.stringify(a) : a)).join(" ")}\n`);
  const start = readClocks();
  const startHr = process.hrtime.bigint();
  const child = Bun.spawn(args, {
    stdin: "ignore",
    stdout: Bun.file(`${outPath}.out`),
    stderr: Bun.file(`${outPath}.err`),
  });
  const until = Date.now() + (options.timeoutMs ?? 10_000);
  let observedNs: number | null = null;
  let error: string | null = null;
  while (true) {
    if (existsSync(readyPath) && readFileSync(readyPath, "utf8").trim() !== "") {
      observedNs = Number(process.hrtime.bigint() - startHr);
      break;
    }
    if (child.exitCode !== null) {
      error = `the harness exited (${child.exitCode}) before it drew a frame`;
      break;
    }
    if (Date.now() > until) {
      error = `no frame within ${options.timeoutMs ?? 10_000} ms`;
      break;
    }
    await Bun.sleep(2);
  }
  let readyNs: number | null = null;
  let clock: string | null = null;
  let dump: Dump | null = null;
  if (observedNs !== null) {
    const ready = BigInt(readFileSync(readyPath, "utf8").trim());
    const matched = matchClock(start, ready);
    if (matched) {
      readyNs = Number(matched.ns);
      clock = matched.clock;
    } else {
      error = `the ready time ${ready} falls under none of this machine's monotonic clocks`;
    }
    // The dump may land a moment after the ready file.
    for (let i = 0; i < 250 && !existsSync(dumpPath); i++) await Bun.sleep(2);
    if (existsSync(dumpPath)) dump = parseDump(readFileSync(dumpPath, "utf8"));
    else error = "the harness wrote no screen";
  }
  return { readyNs, clock, observedNs, dump, dumpPath, pid: child.pid, error, process: child };
}

/** Ends the harness as closing its window does, and waits for it. */
export async function close(running: Running, signal: "SIGTERM" | "SIGKILL" = "SIGTERM"): Promise<number | null> {
  if (running.process.exitCode === null) running.process.kill(signal);
  const timeout = new Promise<null>((resolve) => setTimeout(() => resolve(null), 5000));
  const status = await Promise.race([running.process.exited, timeout]);
  if (status === null) {
    running.process.kill("SIGKILL");
    await running.process.exited;
  }
  return status;
}

/** Attaches, then closes the window: one timed sample. */
export async function sample(command: string[], options: HarnessOptions): Promise<Attach> {
  const running = await attach(command, options);
  await close(running);
  const { process: _, ...result } = running;
  return result;
}

export function median(values: number[]): number | null {
  if (values.length === 0) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}

export function ms(ns: number | null): string {
  return ns === null ? "none" : `${(ns / 1e6).toFixed(1)} ms`;
}
