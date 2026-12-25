// The five cases of the herdr-core proof (CC-8), and what each records: whether the
// session's process survives, the time from reattach to the screen drawn, and whether the
// reattached screen matches the one before, under both renderers.
import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { type Attach, attach, close, type HarnessOptions, median, sample } from "./harness";
import {
  attachCommand,
  createScratch,
  envCommand,
  hcJson,
  hello,
  lsFromOutside,
  readScreen,
  runSession,
  type Scratch,
  socketPath,
  stateDir,
  waitForScreen,
} from "./hc";
import { alive, bootTime, type Identity, identity } from "./proc";
import { expectedMarkers, MISSED, marker, PART_ONE_DRAWN, PART_TWO_DRAWN, type Renderer, RENDERERS, replay, COLS, ROWS } from "./replays";
import { blank, compareDumps, compareWithRead, type Comparison, type Dump, parseDump, placeMarkers, type Place } from "./screen";

export const THRESHOLD_MS = 1000;
/** The time a harness takes when hc attach waits for a DA1 answer that never comes. */
const DA1_WAIT = [450, 600];

export const CASES = ["window", "quit", "kill9", "logout", "reboot"] as const;
export type CaseName = (typeof CASES)[number];
export const AUTOMATIC: CaseName[] = ["window", "quit", "kill9"];
export const BY_HAND: CaseName[] = ["logout", "reboot"];

export const CASE_TITLES: Record<CaseName, string> = {
  window: "Harness window closed",
  quit: "App quit",
  kill9: "App killed with kill -9",
  logout: "Logout",
  reboot: "Reboot",
};

export type AttachRecord = Omit<Attach, "dump"> & { blank: boolean | null };

export type Timing = {
  samples_ms: number[];
  median_ms: number | null;
  max_ms: number | null;
  baseline_median_ms: number | null;
  under_threshold: boolean | null;
  da1_suspect: boolean;
};

export type RendererResult = {
  session: string;
  before: { session: Identity; core: Identity };
  survived: { session: boolean | null; core: boolean | null; detail: string };
  first: AttachRecord | null;
  samples: AttachRecord[];
  timing: Timing | null;
  match: Comparison | null;
  match_read: Comparison | null;
  missed?: {
    expected: Record<string, Place>;
    found: Record<string, Place>;
    agrees: boolean;
    repaint_matches_read: Comparison;
    title: string;
    status: unknown;
  };
  after_state?: unknown;
  error?: string;
};

export type CaseResult = {
  case: CaseName;
  status: "done" | "pending" | "failed";
  started: string;
  finished?: string;
  boot_before?: string;
  boot_after?: string;
  renderers: Partial<Record<Renderer, RendererResult>>;
  notes: string[];
  error?: string;
};

export type Context = {
  dir: string;
  hc: string;
  session: string;
  harness: string[];
  samples: number;
  tools: string;
  baseline: Partial<Record<Renderer, number | null>>;
  /** Called once a scratch core of a case is done with, to stop it and keep its log. */
  onStop?: (s: Scratch, label: string) => void;
};

function record(a: Attach): AttachRecord {
  const { dump, ...rest } = a;
  return { ...rest, blank: dump ? blank(dump) : null };
}

function harnessOptions(ctx: Context, dir: string, label: string): HarnessOptions {
  return { harness: ctx.harness, cols: COLS, rows: ROWS, dir, label };
}

/** Writes each renderer's two parts where the sessions read them. */
export function writeReplays(dir: string): string {
  const parts = join(dir, "replay");
  mkdirSync(parts, { recursive: true });
  for (const renderer of RENDERERS) {
    const { one, two } = replay(renderer);
    writeFileSync(join(parts, `${renderer}.one`), one);
    writeFileSync(join(parts, `${renderer}.two`), two);
  }
  return parts;
}

function replayCommand(ctx: Context, renderer: Renderer, go: string): string[] {
  return ["/bin/sh", join(ctx.tools, "replay.sh"), join(ctx.dir, "replay"), renderer, go];
}

export function timing(samples: AttachRecord[], baseline: number | null): Timing {
  const values = samples.filter((s) => s.readyNs !== null).map((s) => s.readyNs! / 1e6);
  const max = values.length ? Math.max(...values) : null;
  return {
    samples_ms: values.map((v) => Math.round(v * 10) / 10),
    median_ms: median(values),
    max_ms: max,
    baseline_median_ms: baseline,
    // Every sample, not only the median, must come in under the threshold.
    under_threshold: values.length === samples.length && max !== null ? max < THRESHOLD_MS : null,
    da1_suspect: values.some((v) => v >= DA1_WAIT[0] && v <= DA1_WAIT[1]),
  };
}

/** The harness on a program that draws the same screen at once: what the harness itself costs. */
export async function measureBaseline(ctx: Context, renderer: Renderer): Promise<number | null> {
  const dir = join(ctx.dir, "baseline");
  mkdirSync(dir, { recursive: true });
  const parts = join(ctx.dir, "replay", `${renderer}.one`);
  const values: number[] = [];
  for (let i = 1; i <= ctx.samples; i++) {
    const a = await sample(["/bin/sh", "-c", 'cat "$0"; exec sleep 600', parts], harnessOptions(ctx, dir, `${renderer}-${i}`));
    if (a.readyNs !== null) values.push(a.readyNs / 1e6);
  }
  return median(values);
}

async function reattachSamples(ctx: Context, s: Scratch, name: string, dir: string, prefix: string): Promise<{ samples: AttachRecord[]; firstDump: Dump | null }> {
  const samples: AttachRecord[] = [];
  let firstDump: Dump | null = null;
  for (let i = 1; i <= ctx.samples; i++) {
    const a = await sample(attachCommand(s, name), harnessOptions(ctx, dir, `${prefix}-reattach-${i}`));
    if (i === 1) firstDump = a.dump;
    samples.push(record(a));
  }
  return { samples, firstDump };
}

function coreIdentity(s: Scratch): Identity {
  const status = hcJson(s, ["server", "status"]);
  return identity(status.pid);
}

/** The harness window closes; the core, started apart from it, goes on. */
async function windowCase(ctx: Context, result: CaseResult, s: Scratch): Promise<void> {
  hcJson(s, ["server", "start"]);
  for (const renderer of RENDERERS) {
    const name = `window-${renderer}`;
    const dir = join(ctx.dir, "window", renderer);
    mkdirSync(dir, { recursive: true });
    const go = join(dir, "go");
    const started = runSession(s, name, replayCommand(ctx, renderer, go));
    await waitForScreen(s, name, PART_ONE_DRAWN);
    const before = { session: identity(started.pid), core: coreIdentity(s) };
    const first = await attach(attachCommand(s, name), harnessOptions(ctx, dir, "first"));
    await close(first);
    await Bun.sleep(1000);
    const survived = {
      session: alive(before.session),
      core: alive(before.core),
      detail: "checked with ps one second after the window closed",
    };
    const { samples, firstDump } = await reattachSamples(ctx, s, name, dir, "after");
    const r: RendererResult = {
      session: name,
      before,
      survived,
      first: record(first),
      samples,
      timing: timing(samples, ctx.baseline[renderer] ?? null),
      match: first.dump && firstDump ? compareDumps(first.dump, firstDump) : null,
      match_read: firstDump ? compareWithRead(firstDump, readScreen(s, name)) : null,
    };

    // What a reattach does not replay: the second part plays while nothing is attached.
    writeFileSync(go, "");
    await waitForScreen(s, name, PART_TWO_DRAWN);
    await Bun.sleep(300);
    const missed = await sample(attachCommand(s, name), harnessOptions(ctx, dir, "after-missed"));
    const history = readScreen(s, name, 2000);
    const markers = Array.from({ length: MISSED }, (_, i) => marker(i + 1));
    const expected = expectedMarkers(renderer);
    const found = missed.dump ? placeMarkers(markers, missed.dump, history) : {};
    const got = hcJson(s, ["get", name]);
    r.missed = {
      expected,
      found,
      agrees: markers.every((m) => expected[m] === found[m]),
      repaint_matches_read: missed.dump ? compareWithRead(missed.dump, readScreen(s, name)) : { matches: false, differences: ["no screen"] },
      title: got.title ?? "",
      status: got.status ?? null,
    };
    writeFileSync(join(dir, "history.txt"), `${history}\n`);
    result.renderers[renderer] = r;
  }
}

/** The app starts the core and the session, then quits or is killed with kill -9. */
async function appCase(ctx: Context, result: CaseResult, which: "quit" | "kill9", scratchFor: (renderer: Renderer) => Scratch): Promise<void> {
  for (const renderer of RENDERERS) {
    const s = scratchFor(renderer);
    try {
      const name = `${which}-${renderer}`;
      const dir = join(ctx.dir, which, renderer);
      mkdirSync(dir, { recursive: true });
      const app = envCommand(s, [
        "/bin/sh",
        join(ctx.tools, "app-stand-in.sh"),
        s.hc,
        name,
        join(ctx.tools, "replay.sh"),
        join(ctx.dir, "replay"),
        renderer,
        join(dir, "go"),
        s.home,
        dir,
      ]);
      const first = await attach(app, { ...harnessOptions(ctx, dir, "first"), timeoutMs: 30_000 });
      if (first.error) throw new Error(`the app stand-in did not show the session: ${first.error}`);
      const got = hcJson(s, ["get", name]);
      const before = { session: identity(got.pid), core: coreIdentity(s) };
      const appPid = Number(readFileSync(join(dir, "app.pid"), "utf8").trim());
      if (which === "quit") {
        await close(first, "SIGTERM");
      } else {
        // Every process of the app at once: the harness, and the app's own hc attach.
        try {
          process.kill(appPid, "SIGKILL");
        } catch {}
        await close(first, "SIGKILL");
      }
      await Bun.sleep(2000);
      const survived = {
        session: alive(before.session),
        core: alive(before.core),
        detail: `checked with ps two seconds after the app ${which === "quit" ? "quit" : "was killed"}; the app's process ${identity(appPid) ? "is still running" : "is gone"}`,
      };
      const { samples, firstDump } = await reattachSamples(ctx, s, name, dir, "after");
      result.renderers[renderer] = {
        session: name,
        before,
        survived,
        first: record(first),
        samples,
        timing: timing(samples, ctx.baseline[renderer] ?? null),
        match: first.dump && firstDump ? compareDumps(first.dump, firstDump) : null,
        match_read: firstDump ? compareWithRead(firstDump, readScreen(s, name)) : null,
      };
    } finally {
      ctx.onStop?.(s, `${which}-${renderer}`);
    }
  }
}

export type Pending = {
  case: CaseName;
  scratch: Scratch;
  sessions: Partial<Record<Renderer, { name: string; before: { session: Identity; core: Identity }; dump: string }>>;
  boot: string;
};

/** Sets up the sessions a logout or a reboot is done to, and records them. */
export async function prepareByHand(ctx: Context, result: CaseResult, s: Scratch): Promise<Pending> {
  hcJson(s, ["server", "start"]);
  const pending: Pending = { case: result.case, scratch: s, sessions: {}, boot: bootTime() };
  result.boot_before = pending.boot;
  for (const renderer of RENDERERS) {
    const name = `${result.case}-${renderer}`;
    const dir = join(ctx.dir, result.case, renderer);
    mkdirSync(dir, { recursive: true });
    const started = runSession(s, name, replayCommand(ctx, renderer, join(dir, "go")));
    await waitForScreen(s, name, PART_ONE_DRAWN);
    const first = await attach(attachCommand(s, name), harnessOptions(ctx, dir, "first"));
    await close(first);
    if (!first.dump) throw new Error(`no screen from the first attach to ${name}: ${first.error}`);
    const before = { session: identity(started.pid), core: coreIdentity(s) };
    pending.sessions[renderer] = { name, before, dump: first.dumpPath };
    result.renderers[renderer] = {
      session: name,
      before,
      survived: { session: null, core: null, detail: "waits for the resume" },
      first: record(first),
      samples: [],
      timing: null,
      match: null,
      match_read: null,
    };
  }
  return pending;
}

/** After the logout or reboot: looks with ps first, then reattaches. */
export async function resumeByHand(ctx: Context, result: CaseResult, pending: Pending, s: Scratch): Promise<void> {
  // Before any hc call, which would repair or start a core.
  for (const renderer of RENDERERS) {
    const p = pending.sessions[renderer];
    const r = result.renderers[renderer];
    if (!p || !r) continue;
    r.survived = {
      session: alive(p.before.session),
      core: alive(p.before.core),
      detail: "checked with ps after logging back in, before any hc call",
    };
  }
  result.boot_after = bootTime();
  if (result.boot_after !== pending.boot) result.notes.push(`The machine booted again: boot time ${pending.boot} before, ${result.boot_after} after.`);
  else if (result.case === "reboot") result.notes.push("The boot time did not change: the machine did not reboot.");

  const socket = socketPath(s);
  if (existsSync(socket)) {
    try {
      const said = await hello(socket);
      result.notes.push(`hello before any hc call: ${said.error ? `refused (${said.error.message})` : `core ${said.result?.version}, login session ${JSON.stringify(said.result?.login_session ?? null)}`}`);
    } catch (error) {
      result.notes.push(`hello before any hc call: no answer (${(error as Error).message})`);
    }
  } else {
    result.notes.push("No socket before any hc call: no core was listening.");
  }

  hcJson(s, ["server", "start"]);
  for (const renderer of RENDERERS) {
    const p = pending.sessions[renderer];
    const r = result.renderers[renderer];
    if (!p || !r) continue;
    const dir = join(ctx.dir, result.case, renderer);
    // A kept session lost to a reboot comes back as a shell: wait for it to have a process.
    let state: any = null;
    for (let i = 0; i < 100; i++) {
      state = hcJson(s, ["get", p.name]);
      if (state.state === "live" && typeof state.pid === "number") break;
      await Bun.sleep(150);
    }
    r.after_state = { state: state?.state, pid: state?.pid ?? null, argv: state?.argv, reason: state?.reason ?? null };
    if (state?.state !== "live" || typeof state?.pid !== "number") {
      r.error = `${p.name} is ${state?.state ?? "unknown"} with ${typeof state?.pid === "number" ? `process ${state.pid}` : "no process"} fifteen seconds after the core started again`;
    }
    await Bun.sleep(500);
    const { samples, firstDump } = await reattachSamples(ctx, s, p.name, dir, "after");
    r.samples = samples;
    r.timing = timing(samples, ctx.baseline[renderer] ?? null);
    const beforeDump = existsSync(p.dump) ? parseDump(readFileSync(p.dump, "utf8")) : null;
    r.match = beforeDump && firstDump ? compareDumps(beforeDump, firstDump) : null;
    r.match_read = firstDump ? compareWithRead(firstDump, readScreen(s, p.name)) : null;
  }
}

/** Whether a program in a session, or another process of the user, can reach the core. */
export async function reachProbe(ctx: Context, s: Scratch): Promise<Record<string, unknown>> {
  const out = join(ctx.dir, "reach", "inside.txt");
  mkdirSync(join(ctx.dir, "reach"), { recursive: true });
  runSession(s, "reach", ["/bin/sh", join(ctx.tools, "reach.sh"), s.hc, out]);
  for (let i = 0; i < 100 && !existsSync(out); i++) await Bun.sleep(100);
  const inside = existsSync(out) ? readFileSync(out, "utf8") : "reach.sh wrote nothing";
  const socket = socketPath(s);
  let said: any = null;
  try {
    said = await hello(socket);
  } catch (error) {
    said = { error: { message: (error as Error).message } };
  }
  let wrongGeneration: any = null;
  try {
    wrongGeneration = await hello(socket, 2);
  } catch (error) {
    wrongGeneration = { error: { message: (error as Error).message } };
  }
  const outside = lsFromOutside(s);
  const mode = (path: string) => (existsSync(path) ? (statSync(path).mode & 0o777).toString(8).padStart(4, "0") : "absent");
  const methods: string[] = said?.result?.methods ?? [];
  return {
    inside,
    inside_listed: /"terminals"\s*:/.test(inside) && /exit 0\s*$/.test(inside.trim()),
    outside_listed: outside.status === 0,
    outside_output: (outside.stdout || outside.stderr).trim().slice(0, 2000),
    hello_answered: Boolean(said?.result),
    hello_error: said?.error?.message ?? null,
    input_methods_offered: ["terminal.send", "terminal.keys", "terminal.interrupt", "machine.exec", "terminal.run"].filter((m) => methods.includes(m)),
    wrong_generation: wrongGeneration?.error ? `refused: ${wrongGeneration.error.message}` : "accepted",
    socket_mode: mode(socket),
    socket_dir_mode: mode(join(s.runtime, "herdr-core")),
    state_dir_mode: mode(stateDir(s)),
    version: said?.result?.version ?? null,
    generation: said?.result?.generation ?? null,
  };
}

export { windowCase, appCase, createScratch };
