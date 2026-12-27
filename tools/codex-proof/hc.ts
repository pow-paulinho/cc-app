// The proof's only way to run hc (CC-54), after CC-8's (tools/herdr-proof/lib/hc.ts), with
// fewer commands: every call goes to a scratch core, the proof's own HC_SESSION inside
// directories of the proof's own, never the person's default core or a core of theirs, and
// with an environment built here rather than inherited, so that no HC_* variable of the
// person's, and no variable of the shell that runs the proof, reaches it. The pinned hc
// itself comes from CC-8's installer and pins.json, so both proofs run the same release.
//
// It runs only the commands that start, read and stop: server start and stop, run with an
// absolute program (so never a template), get, ls, kill and rm. Nothing here sends, types,
// interrupts, attaches or executes in a session.

import { appendFileSync, chmodSync, existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { userInfo } from "node:os";
import { join } from "node:path";

export interface Scratch {
  /** The pinned hc executable, by absolute path. */
  hc: string;
  /** HC_SESSION: the proof's own session name. */
  session: string;
  root: string;
  home: string;
  state: string;
  config: string;
  data: string;
  /** XDG_RUNTIME_DIR, kept short: the socket path is limited to 103 bytes on macOS. */
  runtime: string;
  /** Where every call but the frequent reads is logged; it stays in the private folder. */
  log: string;
}

const SYSTEM_PATH = "/usr/bin:/bin:/usr/sbin:/sbin";

/** The configuration the scratch core runs with: CC-8's, which types nothing on its own. */
export const CONFIG = [
  "# Written by tools/codex-proof (CC-54) for a scratch core, as CC-8's proof writes it.",
  "# hc types nothing on its own: no notes, no <hc> tags.",
  "notes = false",
  "# Sessions nobody attaches to keep a size of their own.",
  'headless = "120x40"',
  "# A new shell is a plain one, never the person's.",
  'shell = ["/bin/sh"]',
  "",
].join("\n");

export function createScratch(options: { hc: string; session: string; root: string; log: string }): Scratch {
  if (!options.hc.startsWith("/")) throw new Error(`hc must be an absolute path: ${options.hc}`);
  if (!/^[a-z0-9][a-z0-9_-]{0,31}$/.test(options.session)) throw new Error(`not a session name: ${options.session}`);
  const s: Scratch = {
    hc: options.hc,
    session: options.session,
    root: options.root,
    home: join(options.root, "home"),
    state: join(options.root, "state"),
    config: join(options.root, "config"),
    data: join(options.root, "data"),
    runtime: mkdtempSync("/tmp/ccp-"),
    log: options.log,
  };
  for (const dir of [s.home, s.state, s.config, s.data, join(s.config, "herdr-core")]) mkdirSync(dir, { recursive: true, mode: 0o700 });
  chmodSync(s.runtime, 0o700);
  writeFileSync(join(s.config, "herdr-core", "config.toml"), CONFIG, { mode: 0o600 });
  return s;
}

/** The whole environment hc gets: nothing is inherited. */
export function scratchEnv(s: Scratch): Record<string, string> {
  let user = userInfo().username;
  if (!user || user === "unknown") user = process.env.USER ?? process.env.LOGNAME ?? "unknown";
  return {
    PATH: SYSTEM_PATH,
    HOME: s.home,
    USER: user,
    LOGNAME: user,
    SHELL: "/bin/sh",
    LANG: process.platform === "darwin" ? "en_US.UTF-8" : "C.UTF-8",
    TERM: "xterm-256color",
    XDG_STATE_HOME: s.state,
    XDG_CONFIG_HOME: s.config,
    XDG_DATA_HOME: s.data,
    XDG_RUNTIME_DIR: s.runtime,
    HC_SESSION: s.session,
  };
}

const RUN_FLAGS_WITH_VALUE = new Set(["--name", "--cwd"]);
const RUN_FLAGS = new Set(["--json", "--bg", "--no-parent"]);

/** Throws unless the arguments are a call this proof is allowed to make. */
export function checkCall(args: readonly string[]): void {
  const [command, ...rest] = args;
  const plain = rest.filter((arg) => arg !== "--json" && arg !== "--all");
  if ((command === "get" || command === "kill" || command === "rm") && plain.length === 1) return;
  if (command === "ls" && plain.length === 0) return;
  if (command === "server" && (rest[0] === "start" || rest[0] === "stop")) return;
  if (command === "run") {
    // Flags first, then "--", then an absolute program: a bare name could be a template.
    let i = 0;
    while (i < rest.length && rest[i] !== "--") {
      const flag = rest[i] ?? "";
      if (RUN_FLAGS_WITH_VALUE.has(flag)) i += 2;
      else if (RUN_FLAGS.has(flag)) i += 1;
      else throw new Error(`hc run: the proof does not pass ${flag}`);
    }
    if (rest[i] === "--" && rest[i + 1]?.startsWith("/")) return;
    throw new Error("hc run: the program must follow -- by absolute path, so that it is never a template");
  }
  throw new Error(`the proof does not run hc ${args.join(" ")}`);
}

export interface Result {
  status: number;
  stdout: string;
  stderr: string;
}

/** The arguments with --json among hc's own options, never after "--" among the program's. */
export function withJson(args: readonly string[]): string[] {
  const end = args.indexOf("--");
  return end < 0 ? [...args, "--json"] : [...args.slice(0, end), "--json", ...args.slice(end)];
}

/** Runs one allowed hc command in the scratch core; logs it unless it is a frequent read. */
export function hc(s: Scratch, args: readonly string[], options: { log?: boolean } = {}): Result {
  checkCall(args);
  const out = Bun.spawnSync([s.hc, ...args], {
    env: scratchEnv(s),
    cwd: s.home,
    stdin: "ignore",
    stdout: "pipe",
    stderr: "pipe",
    timeout: 30_000,
  });
  const result = { status: out.exitCode ?? -1, stdout: out.stdout.toString(), stderr: out.stderr.toString() };
  if (options.log !== false) {
    const shown = (text: string): string => (text.length > 2000 ? `${text.slice(0, 2000)}…` : text).trimEnd();
    appendFileSync(s.log, `$ hc ${args.join(" ")}\nexit ${result.status}\n${shown(result.stdout)}\n${shown(result.stderr)}\n`);
  }
  return result;
}

/** Runs a command that must succeed, and parses its --json output. */
export function hcJson(s: Scratch, args: readonly string[], options: { log?: boolean } = {}): Record<string, unknown> {
  const result = hc(s, withJson(args), options);
  if (result.status !== 0) throw new Error(`hc ${args[0]} failed (${result.status}): ${result.stderr || result.stdout}`);
  return JSON.parse(result.stdout) as Record<string, unknown>;
}

/** Stops every session and the core, and removes the runtime directory. */
export function stopScratch(s: Scratch): string[] {
  const notes: string[] = [];
  const listed = hc(s, ["ls", "--all", "--json"]);
  if (listed.status === 0) {
    let terminals: Record<string, unknown>[] = [];
    try {
      const parsed = JSON.parse(listed.stdout) as unknown;
      terminals = (Array.isArray(parsed) ? parsed : ((parsed as { terminals?: unknown[] }).terminals ?? [])) as Record<string, unknown>[];
    } catch {
      notes.push("hc ls gave no JSON; sessions were not listed");
    }
    for (const terminal of terminals) {
      const id = String(terminal.address ?? terminal.name ?? "");
      if (id === "") continue;
      hc(s, ["kill", id]);
      hc(s, ["rm", id]);
    }
  }
  const stopped = hc(s, ["server", "stop", "--json"]);
  if (stopped.status !== 0) notes.push(`hc server stop failed: ${stopped.stderr.trim()}`);
  if (existsSync(s.runtime) && s.runtime.startsWith("/tmp/ccp-")) rmSync(s.runtime, { recursive: true, force: true });
  return notes;
}
