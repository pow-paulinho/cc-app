// `claude agents --json` (CC-52): the sessions Claude Code itself lists, which add the ones no
// hook reported, such as those started before the app, or while its socket was down. The
// core runs the claude the app names, by its absolute path, with these two arguments and no
// other, in an environment of its own, from the root folder. It reads the list and nothing of
// Claude Code's files (docs/proofs/claude-code-hooks.md, "If the hooks fall short").

import { basename } from "node:path";
import { isFolder, isSessionId } from "../hook/message.ts";
import { SESSION_TEXT } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import type { Programs } from "./programs.ts";
import type { SessionState, WaitingFor } from "./states.ts";

/** How often the core reads the list while the app asks for the sessions. */
export const AGENTS_EVERY_MS = 30_000;
export const AGENTS_TIMEOUT_MS = 15_000;
/** The most bytes of the list the core reads, and the most sessions it takes from it. */
export const AGENTS_MAX_BYTES = 2 * 1024 * 1024;
export const AGENTS_MAX = 200;
/** The most characters of a session's name the core keeps, never splitting one in two. */
export const NAME_MAX = SESSION_TEXT.name;

/** One session as the list gives it, with the fields the core uses. */
export type Agent = {
  cwd: string;
  kind?: string;
  sessionId?: string;
  /** A background session's short id. */
  id?: string;
  pid?: number;
  name?: string;
  state: SessionState;
  waitingFor?: WaitingFor;
};

/** Whether a path may be the claude the app names: absolute, and named claude. */
export function isClaudePath(path: string): boolean {
  return path.startsWith("/") && !path.includes("\0") && !path.includes("\n") && basename(path) === "claude";
}

/** What Claude Code's waitingFor says the session waits for. */
const WAITS: Record<string, WaitingFor> = {
  "permission prompt": "permission",
  "sandbox request": "permission",
  "worker request": "permission",
  "input needed": "question",
  "dialog open": "form",
};

/**
 * A listed session's state: its process's status while it is alive (busy, waiting, idle),
 * else a background session's state; a session with neither has no live process.
 */
export function stateOfAgent(entry: { status?: unknown; state?: unknown; waitingFor?: unknown }): { state: SessionState; waitingFor?: WaitingFor } {
  switch (entry.status) {
    case "busy":
      return { state: "working" };
    case "waiting": {
      const waitingFor = typeof entry.waitingFor === "string" ? WAITS[entry.waitingFor] : undefined;
      return waitingFor === undefined ? { state: "waiting" } : { state: "waiting", waitingFor };
    }
    case "idle":
      return { state: "turn_ended" };
  }
  switch (entry.state) {
    case "working":
      return { state: "working" };
    case "blocked":
      return { state: "waiting" };
    case "done":
      return { state: "turn_ended" };
  }
  return { state: "ended" };
}

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** The list's JSON, as the core keeps it; an entry it cannot read is left out. */
export function readAgents(text: string): Agent[] {
  const value: unknown = JSON.parse(text);
  if (!Array.isArray(value)) throw new Error("claude agents --json printed no list");
  const agents: Agent[] = [];
  for (const entry of value.slice(0, AGENTS_MAX)) {
    if (!isObject(entry) || !isFolder(entry.cwd)) continue;
    const agent: Agent = { cwd: entry.cwd, ...stateOfAgent(entry) };
    if (typeof entry.kind === "string") agent.kind = entry.kind;
    if (isSessionId(entry.sessionId)) agent.sessionId = entry.sessionId;
    if (isSessionId(entry.id)) agent.id = entry.id;
    if (typeof entry.pid === "number" && Number.isInteger(entry.pid) && entry.pid > 1) agent.pid = entry.pid;
    if (typeof entry.name === "string" && entry.name.trim() !== "") agent.name = cut(entry.name.trim(), NAME_MAX);
    agents.push(agent);
  }
  return agents;
}

/** claude's environment: HOME to find its own settings, no colour, and nothing it need not send. */
export function claudeEnv(home: string | undefined): Record<string, string> {
  const env: Record<string, string> = {
    PATH: "/usr/bin:/bin",
    NO_COLOR: "1",
    CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: "1",
  };
  if (home) env.HOME = home;
  return env;
}

/** Runs `claude agents --json` once. Throws, saying why, when it does not list. */
export async function listAgents(programs: Programs, claude: string, home: string | undefined): Promise<Agent[]> {
  const ran = await programs.run([claude, "agents", "--json"], {
    env: claudeEnv(home),
    cwd: "/",
    timeoutMs: AGENTS_TIMEOUT_MS,
    maxBytes: AGENTS_MAX_BYTES,
  });
  if (ran.timedOut) throw new Error(`claude agents --json did not answer within ${AGENTS_TIMEOUT_MS / 1000} s.`);
  if (ran.tooLong) throw new Error("claude agents --json printed more than the core reads.");
  if (ran.status !== 0) throw new Error(`claude agents --json failed (exit ${ran.status ?? "by signal"}).`);
  try {
    return readAgents(ran.stdout);
  } catch {
    throw new Error("claude agents --json printed something the core cannot read.");
  }
}
