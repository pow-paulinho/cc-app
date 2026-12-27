// The app's own herdr-core (CC-52), which the app carries beside its core and the core starts:
// never the person's own hc, which it neither reads nor touches. It is pinned to 0.1.23 and
// spoken to at protocol generation 1 (docs/proofs/herdr-core.md, CC-8).
//
// The core starts it with an environment it builds whole: HC_SESSION=cc-for-mac, so that it
// is a core of its own beside any of the person's; a fixed SHELL; the person's HOME; state and
// data under ~/Library/Application Support/CC for Mac/herdr/; its config from the app's
// bundle, which turns notes off so that it never types a note into a terminal; and its socket
// in the core's own 0700 folder under TMPDIR, which keeps the path under the 103 bytes macOS
// allows a socket. hc makes what it needs in those folders; the core writes nothing there.
//
// Then it says hello at generation 1, and lists the terminals with their labels and parent.
// Those two methods are all it calls (HERDR_CALLS): it attaches to no terminal, and sends
// nothing into one. CC-61: the attach the app's terminal view runs is named in attach.ts, and
// run by the view alone.

import { createConnection, type Socket } from "node:net";
import { userInfo } from "node:os";
import { join } from "node:path";
import { SESSION_TEXT } from "../protocol/messages.ts";
import { type Programs, SYSTEM_PATH } from "./programs.ts";

export const HERDR_VERSION = "0.1.23";
export const HERDR_GENERATION = 1;
export const HERDR_SESSION = "cc-for-mac";
/** Every method the core calls on its herdr-core, and no other. */
export const HERDR_CALLS = ["hello", "terminal.list"] as const;
export type HerdrCall = (typeof HERDR_CALLS)[number];
/**
 * The label on a terminal the core started, which says a session in it was started through
 * CC. A later task starts them; until then no terminal carries it.
 */
export const CC_LABEL = { key: "cc-for-mac", value: "session" } as const;

/** How long a start, and one call, may take. hc waits up to 15 s for a core to come up. */
export const START_MS = 20_000;
export const CALL_MS = 5_000;
/** The most bytes of one answer the core reads. */
/** The longest terminal address the core keeps. */
export const ADDRESS_MAX = SESSION_TEXT.terminal;
export const MAX_ANSWER_BYTES = 4 * 1024 * 1024;

export type HerdrPlaces = {
  /** The executable: Contents/MacOS/herdr-core, beside the core. */
  hc: string;
  /** XDG_CONFIG_HOME: the bundle's Resources, which hold herdr-core/config.toml. */
  configHome: string;
  /** Where hc keeps its state and data: ~/Library/Application Support/CC for Mac/herdr. */
  home: string;
  /** The core's 0700 folder under TMPDIR, which holds hc's socket. */
  runtime: string;
};

export type CoreEnvironment = { HOME?: string; TMPDIR?: string; LANG?: string; LC_ALL?: string; LC_CTYPE?: string };

/** The folder under HOME where the app's herdr-core keeps its state and data. */
export function herdrHome(home: string): string {
  return join(home, "Library", "Application Support", "CC for Mac", "herdr");
}

export function herdrSocket(runtime: string): string {
  return join(runtime, "hc.sock");
}

/** The whole environment the app's herdr-core starts with: nothing of the core's own but HOME, TMPDIR and the locale. */
export function herdrEnv(places: HerdrPlaces, core: CoreEnvironment, platform: string = process.platform): Record<string, string> {
  const env: Record<string, string> = {
    PATH: SYSTEM_PATH,
    SHELL: platform === "darwin" ? "/bin/zsh" : "/bin/sh",
    HC_SESSION: HERDR_SESSION,
    HC_SOCKET: herdrSocket(places.runtime),
    XDG_CONFIG_HOME: places.configHome,
    XDG_STATE_HOME: join(places.home, "state"),
    XDG_DATA_HOME: join(places.home, "data"),
  };
  if (core.HOME) env.HOME = core.HOME;
  if (core.TMPDIR) env.TMPDIR = core.TMPDIR;
  for (const key of ["LANG", "LC_ALL", "LC_CTYPE"] as const) {
    const value = core[key];
    if (value) env[key] = value;
  }
  // The account's name, which a login shell expects: from the system, not the environment.
  try {
    const name = userInfo().username;
    if (name) {
      env.USER = name;
      env.LOGNAME = name;
    }
  } catch {
    // An account with no name: hc finds it itself.
  }
  return env;
}

/** One terminal of the app's herdr-core, as the core keeps it. */
export type Terminal = {
  address: string;
  labels: Record<string, string>;
  parent?: string;
  pid?: number;
  live: boolean;
  /** CC-61: its size in cells, which a terminal view opens at. */
  cols?: number;
  rows?: number;
};

/** CC-61: the largest size in cells the core passes on: hc's own terminals are far smaller. */
export const TERMINAL_CELLS_MAX = 10_000;

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** terminal.list's answer, as the core keeps it: what each terminal is, carries and came from. */
export function readTerminals(result: unknown): Terminal[] {
  if (!isObject(result) || !Array.isArray(result.terminals)) throw new Error("terminal.list answered without terminals");
  const terminals: Terminal[] = [];
  for (const item of result.terminals.slice(0, 500)) {
    // An address is short, as `t7`: one longer than a view holds is not one of this core's.
    if (!isObject(item) || typeof item.address !== "string" || item.address === "" || item.address.length > ADDRESS_MAX) continue;
    const labels: Record<string, string> = {};
    if (isObject(item.labels)) {
      for (const [key, value] of Object.entries(item.labels)) if (typeof value === "string") labels[key] = value;
    }
    const terminal: Terminal = { address: item.address, labels, live: item.state === "live" };
    if (typeof item.parent === "string") terminal.parent = item.parent;
    if (typeof item.pid === "number" && Number.isInteger(item.pid) && item.pid > 1) terminal.pid = item.pid;
    // CC-61: its size, only when both are whole numbers of cells it could have.
    const cells = (value: unknown) => typeof value === "number" && Number.isInteger(value) && value >= 1 && value <= TERMINAL_CELLS_MAX;
    if (cells(item.cols) && cells(item.rows)) {
      terminal.cols = item.cols as number;
      terminal.rows = item.rows as number;
    }
    terminals.push(terminal);
  }
  return terminals;
}

/** Starts the app's herdr-core, or finds it running. Throws, saying why, when it does not come up. */
export async function startHerdr(programs: Programs, places: HerdrPlaces, env: Record<string, string>): Promise<{ pid?: number }> {
  const ran = await programs.run([places.hc, "server", "start", "--json"], {
    env,
    cwd: env.HOME ?? "/",
    timeoutMs: START_MS,
    maxBytes: 256 * 1024,
  });
  if (ran.timedOut) throw new Error(`herdr-core did not start within ${START_MS / 1000} s.`);
  if (ran.status !== 0) {
    const why = ran.stderr.trim().split("\n")[0] ?? "";
    throw new Error(`herdr-core did not start (exit ${ran.status ?? "by signal"})${why ? `: ${why.slice(0, 300)}` : "."}`);
  }
  try {
    const status: unknown = JSON.parse(ran.stdout);
    if (isObject(status) && typeof status.pid === "number") return { pid: status.pid };
  } catch {
    // A start that printed no status still started: hello says whether it answers.
  }
  return {};
}

/**
 * One connection to the app's herdr-core, in its plain mode: one JSON-RPC message a line,
 * many requests on one connection. It calls only HERDR_CALLS.
 */
export class HerdrClient {
  private socket?: Socket;
  private nextId = 1;
  private readonly pending = new Map<number, { resolve: (value: unknown) => void; reject: (error: Error) => void; timer: Timer }>();
  private buffered = "";
  /** The methods called, in order, the last 100: what the tests check against HERDR_CALLS. */
  readonly called: string[] = [];
  closed = false;

  constructor(private readonly path: string) {}

  /** Connects and says hello at generation 1; throws unless the core is the pinned one. */
  async open(): Promise<{ version: string; generation: number }> {
    await new Promise<void>((resolve, reject) => {
      const socket = createConnection({ path: this.path });
      const failed = (error: Error) => reject(new Error(`herdr-core does not answer at ${this.path}: ${error.message}`));
      socket.once("error", failed);
      socket.once("connect", () => {
        socket.off("error", failed);
        this.socket = socket;
        socket.setEncoding("utf8");
        socket.on("data", (chunk: string) => this.read(chunk));
        socket.on("error", () => this.close());
        socket.on("close", () => this.close());
        resolve();
      });
    });
    const hello = await this.call("hello", { generation: HERDR_GENERATION });
    if (!isObject(hello)) throw new Error("herdr-core answered hello with nothing");
    const { version, generation, methods } = hello;
    if (generation !== HERDR_GENERATION) throw new Error(`herdr-core speaks generation ${String(generation)}, not ${HERDR_GENERATION}.`);
    if (version !== HERDR_VERSION) throw new Error(`herdr-core is ${String(version)}; the app carries ${HERDR_VERSION}.`);
    if (!Array.isArray(methods) || !methods.includes("terminal.list")) throw new Error("herdr-core does not list terminals.");
    return { version, generation };
  }

  async terminals(): Promise<Terminal[]> {
    return readTerminals(await this.call("terminal.list", {}));
  }

  private call(method: HerdrCall, params: Record<string, unknown>): Promise<unknown> {
    if (!(HERDR_CALLS as readonly string[]).includes(method)) return Promise.reject(new Error(`the core does not call ${method}`));
    const socket = this.socket;
    if (!socket || this.closed) return Promise.reject(new Error("herdr-core's connection is closed"));
    const id = this.nextId++;
    this.called.push(method);
    if (this.called.length > 100) this.called.shift();
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`herdr-core did not answer ${method} within ${CALL_MS / 1000} s`));
      }, CALL_MS);
      this.pending.set(id, { resolve, reject, timer });
      socket.write(`${JSON.stringify({ jsonrpc: "2.0", id, method, params })}\n`);
    });
  }

  private read(chunk: string): void {
    this.buffered += chunk;
    if (this.buffered.length > MAX_ANSWER_BYTES) {
      this.close();
      return;
    }
    let end = this.buffered.indexOf("\n");
    while (end >= 0) {
      const line = this.buffered.slice(0, end);
      this.buffered = this.buffered.slice(end + 1);
      this.answer(line);
      end = this.buffered.indexOf("\n");
    }
  }

  private answer(line: string): void {
    let message: unknown;
    try {
      message = JSON.parse(line);
    } catch {
      return;
    }
    if (!isObject(message) || typeof message.id !== "number") return;
    const waiting = this.pending.get(message.id);
    if (!waiting) return;
    this.pending.delete(message.id);
    clearTimeout(waiting.timer);
    if (isObject(message.error)) {
      const code = typeof message.error.code === "string" ? message.error.code : "error";
      const text = typeof message.error.message === "string" ? message.error.message : "";
      waiting.reject(new Error(`herdr-core refused: ${code}${text ? `: ${text.slice(0, 200)}` : ""}`));
    } else waiting.resolve(message.result);
  }

  close(): void {
    if (this.closed) return;
    this.closed = true;
    this.socket?.destroy();
    for (const waiting of this.pending.values()) {
      clearTimeout(waiting.timer);
      waiting.reject(new Error("herdr-core's connection closed"));
    }
    this.pending.clear();
  }
}
