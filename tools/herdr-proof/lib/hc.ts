// The proof's only way to run hc (CC-8). Every call goes to a scratch core: the app's own
// HC_SESSION inside directories of the proof's own, never the person's default core or a
// core of theirs, and with an environment built here rather than inherited, so that no
// HC_* variable of the person's, and no variable of the shell that runs the proof, reaches
// it. HOME is a scratch home too, so the login shell hc runs to find a login environment
// reads no profile of the person's.
//
// It runs only the commands that start, list, read and stop: run with an absolute
// program (so never a template), get, read, ls, kill, rm, server start/status/stop and
// schema. attach runs only inside the harness, as an observer, through attachCommand.
// Nothing here sends, types, interrupts or executes in a session.
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { userInfo } from "node:os";
import { join } from "node:path";

export type Scratch = {
  /** The pinned hc executable, by absolute path. */
  hc: string;
  /** HC_SESSION: the app's own session name. */
  session: string;
  /** This scratch core's directory; it holds home, state, config and data. */
  root: string;
  home: string;
  state: string;
  config: string;
  data: string;
  /** XDG_RUNTIME_DIR, kept short: the socket path is limited to 103 bytes on macOS. */
  runtime: string;
  /** Where every call is logged. */
  log: string;
};

const SYSTEM_PATH = "/usr/bin:/bin:/usr/sbin:/sbin";

/** The configuration every scratch core runs with. */
export const CONFIG = [
  "# Written by tools/herdr-proof (CC-8) for a scratch core.",
  "# hc types nothing on its own: no notes, no <hc> tags.",
  "notes = false",
  "# Sessions nobody types in keep the size the proof attaches at.",
  'headless = "120x40"',
  "# A new shell is a plain one, never the person's.",
  'shell = ["/bin/sh"]',
  "# After a reboot, a kept session shows its last screen above the new shell.",
  "restore_screen = true",
  "",
].join("\n");

/** Makes the directories and configuration of a new scratch core. */
export function createScratch(options: { hc: string; session: string; root: string; log: string; runtime?: string }): Scratch {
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
    runtime: options.runtime ?? mkdtempSync("/tmp/ccp-"),
    log: options.log,
  };
  for (const dir of [s.home, s.state, s.config, s.data, join(s.config, "herdr-core")]) mkdirSync(dir, { recursive: true, mode: 0o700 });
  ensureRuntime(s);
  writeFileSync(join(s.config, "herdr-core", "config.toml"), CONFIG, { mode: 0o600 });
  return s;
}

/** The runtime directory goes at a reboot, with /tmp: it comes back at the same path. */
export function ensureRuntime(s: Scratch): void {
  if (!s.runtime.startsWith("/tmp/ccp-")) throw new Error(`not a scratch runtime directory: ${s.runtime}`);
  mkdirSync(s.runtime, { recursive: true, mode: 0o700 });
  chmodSync(s.runtime, 0o700);
}

export function socketPath(s: Scratch): string {
  return join(s.runtime, "herdr-core", `${s.session}.sock`);
}

export function stateDir(s: Scratch): string {
  return join(s.state, "herdr-core", s.session);
}

/** The whole environment hc gets: nothing is inherited. */
export function scratchEnv(s: Scratch): Record<string, string> {
  // The account's name, which a login shell expects; nothing else of the caller's.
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

const READS = new Set(["get", "read", "ls", "schema"]);
const STOPS = new Set(["kill", "rm"]);
const SERVER = new Set(["start", "status", "stop"]);
const RUN_FLAGS_WITH_VALUE = new Set(["--name", "--cwd", "--label"]);
const RUN_FLAGS = new Set(["--json", "--keep", "--bg", "--no-parent", "--no-notify"]);

/** Throws unless the arguments are a call this proof is allowed to make. */
export function checkCall(args: string[]): void {
  const [command, ...rest] = args;
  if (command === "--version" || command === "--licenses") {
    if (rest.length === 0) return;
  } else if (READS.has(command) || STOPS.has(command)) {
    return;
  } else if (command === "server" && SERVER.has(rest[0])) {
    return;
  } else if (command === "run") {
    // Flags first, then "--", then an absolute program: a bare name could be a template.
    let i = 0;
    while (i < rest.length && rest[i] !== "--") {
      if (RUN_FLAGS_WITH_VALUE.has(rest[i])) i += 2;
      else if (RUN_FLAGS.has(rest[i])) i += 1;
      else throw new Error(`hc run: the proof does not pass ${rest[i]}`);
    }
    const program = rest[i + 1];
    if (rest[i] === "--" && program?.startsWith("/")) return;
    throw new Error("hc run: the program must follow -- by absolute path, so that it is never a template");
  }
  throw new Error(`the proof does not run hc ${args.join(" ")}`);
}

export type Result = { status: number; stdout: string; stderr: string };

/** Runs one allowed hc command in the scratch core and logs it. */
export function hc(s: Scratch, args: string[], options: { timeoutMs?: number } = {}): Result {
  checkCall(args);
  const out = Bun.spawnSync([s.hc, ...args], {
    env: scratchEnv(s),
    cwd: s.home,
    stdin: "ignore",
    stdout: "pipe",
    stderr: "pipe",
    timeout: options.timeoutMs ?? 30_000,
  });
  const result = { status: out.exitCode ?? -1, stdout: out.stdout.toString(), stderr: out.stderr.toString() };
  const shown = (text: string) => (text.length > 2000 ? `${text.slice(0, 2000)}…` : text).trimEnd();
  appendLog(s.log, `$ hc ${args.join(" ")}\nexit ${result.status}\n${shown(result.stdout)}\n${shown(result.stderr)}\n`);
  return result;
}

/** The arguments with --json among hc's own options, never after "--" among the program's. */
export function withJson(args: string[]): string[] {
  const end = args.indexOf("--");
  return end < 0 ? [...args, "--json"] : [...args.slice(0, end), "--json", ...args.slice(end)];
}

/** Runs a command that must succeed, and parses its --json output. */
export function hcJson<T = any>(s: Scratch, args: string[]): T {
  const result = hc(s, withJson(args));
  if (result.status !== 0) throw new Error(`hc ${args.join(" ")} failed (${result.status}): ${result.stderr || result.stdout}`);
  return JSON.parse(result.stdout) as T;
}

/**
 * The command the harness runs to show a session: hc attach as an observer, which never
 * types or resizes, in the scratch environment whatever the harness passes on.
 *
 * Its input is a pipe that stays open, not the harness's terminal. In a terminal, hc
 * attach first writes queries (colours, cell size, then DA1) and waits up to 500 ms for
 * the DA1 answer before it asks the core for the screen; the harness dumps the first frame
 * drawn after the program's first output, which would then be a frame of those invisible
 * queries, timed before the screen arrives. From a pipe it asks nothing, and its first
 * output is the core's paint of the screen, as an app speaking terminal.attach would get
 * it. Its output still goes to the harness's terminal, whose size it reads.
 */
export function attachCommand(s: Scratch, terminal: string, history = 0): string[] {
  const env = Object.entries(scratchEnv(s)).map(([k, v]) => `${k}=${v}`);
  const options = history > 0 ? ` --history ${history}` : "";
  return ["/usr/bin/env", "-i", ...env, "/bin/sh", "-c", `${STDIN_HOLDER} | exec "$0" attach --observe${options} "$1"`, s.hc, terminal];
}

/** What holds a piped hc attach's input open; the terminal's hangup ends it with the window. */
export const STDIN_HOLDER = "sleep 86399";

/** The same environment, as words for /usr/bin/env, for a script the harness runs. */
export function envCommand(s: Scratch, program: string[]): string[] {
  return ["/usr/bin/env", "-i", ...Object.entries(scratchEnv(s)).map(([k, v]) => `${k}=${v}`), ...program];
}

/** Starts a session that holds a replay, kept, with no parent, in the scratch home. */
export function runSession(s: Scratch, name: string, program: string[]): { id: string; pid: number | null } {
  const started = hcJson(s, ["run", "--bg", "--keep", "--no-parent", "--name", name, "--cwd", s.home, "--", ...program]);
  const got = hcJson(s, ["get", name]);
  if (got.template != null) throw new Error(`${name} started from a template: ${JSON.stringify(got.template)}`);
  if (JSON.stringify(got.argv) !== JSON.stringify(program)) throw new Error(`${name} runs ${JSON.stringify(got.argv)}, not ${JSON.stringify(program)}`);
  return { id: started.address ?? got.address ?? name, pid: typeof got.pid === "number" ? got.pid : null };
}

/** Waits until the session's screen shows the text. */
export async function waitForScreen(s: Scratch, name: string, text: string, timeoutMs = 15_000): Promise<string> {
  const until = Date.now() + timeoutMs;
  let last = "";
  while (Date.now() < until) {
    const read = hc(s, ["read", name]);
    last = read.stdout;
    if (read.status === 0 && last.includes(text)) return last;
    await Bun.sleep(100);
  }
  throw new Error(`${name} never showed ${JSON.stringify(text)}; its screen:\n${last}`);
}

/** Reads the session's screen, with lines of history above it. */
export function readScreen(s: Scratch, name: string, lines = 0): string {
  const result = hc(s, lines > 0 ? ["read", name, "--lines", String(lines)] : ["read", name]);
  if (result.status !== 0) throw new Error(`hc read ${name} failed: ${result.stderr}`);
  return result.stdout.replace(/\n$/, "");
}

/**
 * hello over the socket, as an app would say it, from a process that knows nothing but
 * the socket's path. It asks for nothing else.
 */
export function hello(socket: string, generation = 1, timeoutMs = 5000): Promise<any> {
  return new Promise((resolve, reject) => {
    const connection = createConnection({ path: socket });
    let buffer = "";
    const timer = setTimeout(() => {
      connection.destroy();
      reject(new Error("hello: no answer"));
    }, timeoutMs);
    connection.on("connect", () => {
      connection.write(`${JSON.stringify({ jsonrpc: "2.0", id: 1, method: "hello", params: { generation } })}\n`);
    });
    connection.on("data", (chunk) => {
      buffer += chunk.toString();
      const end = buffer.indexOf("\n");
      if (end < 0) return;
      clearTimeout(timer);
      connection.end();
      try {
        resolve(JSON.parse(buffer.slice(0, end)));
      } catch (error) {
        reject(error);
      }
    });
    connection.on("error", (error) => {
      clearTimeout(timer);
      reject(error);
    });
  });
}

/**
 * hc ls from another process of the same user that knows only the socket's path: no
 * HC_SESSION and no XDG directories, just HC_SOCKET. It lists; it sends nothing.
 */
export function lsFromOutside(s: Scratch): Result {
  const env = { PATH: SYSTEM_PATH, HOME: s.home, HC_SOCKET: socketPath(s) };
  const out = Bun.spawnSync([s.hc, "ls", "--json"], { env, cwd: s.home, stdin: "ignore", stdout: "pipe", stderr: "pipe", timeout: 30_000 });
  const result = { status: out.exitCode ?? -1, stdout: out.stdout.toString(), stderr: out.stderr.toString() };
  appendLog(s.log, `$ HC_SOCKET=${env.HC_SOCKET} hc ls --json (from outside)\nexit ${result.status}\n${result.stdout.trimEnd()}\n${result.stderr.trimEnd()}\n`);
  return result;
}

/** Stops every session and the core, and removes the runtime directory. */
export function stopScratch(s: Scratch): string[] {
  const notes: string[] = [];
  const listed = hc(s, ["ls", "--all", "--json"]);
  if (listed.status === 0) {
    let terminals: any[] = [];
    try {
      const parsed = JSON.parse(listed.stdout);
      terminals = Array.isArray(parsed) ? parsed : (parsed.terminals ?? []);
    } catch {
      notes.push("hc ls gave no JSON; sessions were not listed");
    }
    for (const t of terminals) {
      const id = String(t.id ?? t.address ?? t.name);
      hc(s, ["kill", id]);
      hc(s, ["rm", id]);
    }
  }
  const stopped = hc(s, ["server", "stop", "--json"]);
  if (stopped.status !== 0) notes.push(`hc server stop failed: ${stopped.stderr.trim()}`);
  if (existsSync(s.runtime) && s.runtime.startsWith("/tmp/ccp-")) rmSync(s.runtime, { recursive: true, force: true });
  return notes;
}

function appendLog(path: string, text: string): void {
  writeFileSync(path, text, { flag: "a" });
}

/** The core's own log, for the run's logs. */
export function coreLog(s: Scratch): string {
  const path = join(stateDir(s), "core.log");
  return existsSync(path) ? readFileSync(path, "utf8") : "";
}
