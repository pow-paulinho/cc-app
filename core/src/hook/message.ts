// What cc-hook sends the core for each hook (CC-52), and the one check both sides make of it.
// The hook builds it from Claude Code's input with hookMessage; the core's listener reads it
// back with readHookMessage, and drops any line that is not exactly one.
//
// Only these values leave the hook: the event's name, the session's id and folder, which of
// the two tools the core watches it is about to use, the notification's type, and the
// process that ran the hook, which is Claude Code's own (the settings run it in exec form).
// Never the prompt, a tool's input or answer, a message, the model or the transcript's path.
//
// CC-65: and what cc-hook sends when Codex runs it as its notify program, after each turn
// Codex completes: the payload's type, the thread's and the turn's ids, the session's folder,
// and the process that ran it, which is Codex's own. Never the person's messages
// (input-messages), Codex's answer (last-assistant-message) or anything else of the payload.
//
// This file imports nothing, so that the hook, which runs once for every hook of every
// session, loads no more than it needs.

/** The hook events the core relies on (docs/proofs/claude-code-hooks.md, CC-9). */
export const HOOK_EVENTS = [
  "SessionStart",
  "UserPromptSubmit",
  "PreToolUse",
  "PermissionRequest",
  "PostToolUse",
  "PostToolUseFailure",
  "Notification",
  "Elicitation",
  "Stop",
  "StopFailure",
  "Interrupt",
  "SessionEnd",
] as const;
export type HookEvent = (typeof HOOK_EVENTS)[number];

/** The tools whose PreToolUse means the session is about to wait for the person. */
export const WAITING_TOOLS = ["AskUserQuestion", "ExitPlanMode"] as const;
export type WaitingTool = (typeof WAITING_TOOLS)[number];

/** The notifications Claude Code sends, which are hints, not states. */
export const NOTIFICATIONS = ["permission_prompt", "idle_prompt", "elicitation_dialog"] as const;
export type NotificationType = (typeof NOTIFICATIONS)[number];

export type HookMessage = {
  v: 1;
  event: HookEvent;
  session_id: string;
  cwd: string;
  /** PreToolUse only, and only for one of WAITING_TOOLS. */
  tool?: WaitingTool;
  /** Notification only, and only for one of NOTIFICATIONS. */
  notification?: NotificationType;
  /** The process that ran the hook: the session's Claude Code. */
  pid: number;
};

/**
 * How long after its process starts the hook gives up, whatever it waits for, and exits 0:
 * under the 2 seconds Claude Code's settings give it, start-up included (CC-9's GIVE_UP_MS).
 */
export const GIVE_UP_MS = 1500;
/** The most of a hook's input the hook reads. Past it, it sends nothing. */
export const MAX_INPUT_BYTES = 16 * 1024 * 1024;
/** The most bytes of one message, its newline included: the listener reads no more. */
export const MAX_HOOK_MESSAGE_BYTES = 8 * 1024;
/** The longest session id and folder a message carries. */
export const MAX_SESSION_ID = 128;
export const MAX_CWD = 1024;
/** The highest process id a message carries: a pid_t. */
export const MAX_PID = 2_147_483_647;

const SESSION_ID = /^[A-Za-z0-9][A-Za-z0-9._-]*$/;
const FIELDS = new Set(["v", "event", "session_id", "cwd", "tool", "notification", "pid"]);

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

export function isSessionId(value: unknown): value is string {
  return typeof value === "string" && value.length <= MAX_SESSION_ID && SESSION_ID.test(value);
}

/** An absolute folder, short enough to show, with no NUL. */
export function isFolder(value: unknown): value is string {
  return typeof value === "string" && value.startsWith("/") && value.length <= MAX_CWD && !value.includes("\0");
}

function isPid(value: unknown): value is number {
  return typeof value === "number" && Number.isInteger(value) && value > 1 && value <= MAX_PID;
}

const oneOf = <T extends string>(values: readonly T[], value: unknown): value is T =>
  typeof value === "string" && (values as readonly string[]).includes(value);

/** The message for one hook's input, or null when it is not an input the core relies on. */
export function hookMessage(input: unknown, pid: number): HookMessage | null {
  if (!isObject(input) || !isPid(pid)) return null;
  const event = input.hook_event_name;
  if (!oneOf(HOOK_EVENTS, event) || !isSessionId(input.session_id) || !isFolder(input.cwd)) return null;
  const message: HookMessage = { v: 1, event, session_id: input.session_id, cwd: input.cwd, pid };
  if (event === "PreToolUse" && oneOf(WAITING_TOOLS, input.tool_name)) message.tool = input.tool_name;
  if (event === "Notification" && oneOf(NOTIFICATIONS, input.notification_type)) message.notification = input.notification_type;
  return message;
}

/**
 * One line from the hooks' socket, read back; null unless it is exactly a hook message, or
 * since CC-65 exactly a Codex turn's end.
 */
export function readHookMessage(line: string): HookLine | null {
  let value: unknown;
  try {
    value = JSON.parse(line);
  } catch {
    return null;
  }
  if (isObject(value) && Object.hasOwn(value, "engine")) return readCodexMessage(value);
  if (!isObject(value) || Object.keys(value).some((key) => !FIELDS.has(key))) return null;
  if (value.v !== 1 || !isPid(value.pid)) return null;
  const message = hookMessage(
    {
      hook_event_name: value.event,
      session_id: value.session_id,
      cwd: value.cwd,
      tool_name: value.tool,
      notification_type: value.notification,
    },
    value.pid,
  );
  if (message === null) return null;
  // A field the hook would not have sent is not a message the hook sent.
  if (value.tool !== undefined && message.tool !== value.tool) return null;
  if (value.notification !== undefined && message.notification !== value.notification) return null;
  return message;
}

// --- CC-65: Codex's notify --------------------------------------------------------------
//
// Codex runs the notify program given on its command line after each turn it completes, with
// the payload, one JSON object, as one more argument (docs/proofs/codex.md, CC-54):
//
//   cc-hook <socket> <payload>
//
// Of the payload, the hook reads its type, which must be the one Codex sends, thread-id and
// turn-id, each kept only when it is an id, and cwd, which must be an absolute folder.

/** What Codex's notify reports: "currently only agent-turn-complete", a turn's end. */
export const CODEX_EVENTS = ["agent-turn-complete"] as const;
export type CodexEvent = (typeof CODEX_EVENTS)[number];

export type CodexMessage = {
  v: 1;
  engine: "codex";
  type: CodexEvent;
  /** Codex's id of the session's thread, when it is one. */
  thread_id?: string;
  /** Codex's id of the turn that ended, when it is one. */
  turn_id?: string;
  cwd: string;
  /** The process that ran the hook: the session's Codex, which runs it itself. */
  pid: number;
};

/** A line of the hooks' socket: one hook of Claude Code's, or one turn's end of Codex's. */
export type HookLine = HookMessage | CodexMessage;

/**
 * The most UTF-16 code units of a payload the hook reads. Codex passes it as one argument, so
 * the system's limit on a program's arguments holds it first; past this, it sends nothing.
 */
export const MAX_PAYLOAD_CHARS = 4 * 1024 * 1024;

const CODEX_FIELDS = new Set(["v", "engine", "type", "thread_id", "turn_id", "cwd", "pid"]);

function codexMessageOf(input: unknown, pid: number): CodexMessage | null {
  if (!isObject(input) || !isPid(pid) || !oneOf(CODEX_EVENTS, input.type) || !isFolder(input.cwd)) return null;
  const thread = input["thread-id"];
  const turn = input["turn-id"];
  return {
    v: 1,
    engine: "codex",
    type: input.type,
    ...(isSessionId(thread) ? { thread_id: thread } : {}),
    ...(isSessionId(turn) ? { turn_id: turn } : {}),
    cwd: input.cwd,
    pid,
  };
}

/** The message for one turn's end, from the payload Codex gave notify; null when it is not one. */
export function codexMessage(payload: string, pid: number): CodexMessage | null {
  if (payload.length > MAX_PAYLOAD_CHARS) return null;
  let input: unknown;
  try {
    input = JSON.parse(payload);
  } catch {
    return null;
  }
  return codexMessageOf(input, pid);
}

/** A Codex turn's end, read back from the socket; null unless it is exactly one the hook sent. */
function readCodexMessage(value: Record<string, unknown>): CodexMessage | null {
  if (Object.keys(value).some((key) => !CODEX_FIELDS.has(key))) return null;
  if (value.v !== 1 || value.engine !== "codex") return null;
  const message = codexMessageOf({ type: value.type, "thread-id": value.thread_id, "turn-id": value.turn_id, cwd: value.cwd }, value.pid as number);
  if (message === null) return null;
  // An id the hook would not have sent is not a message the hook sent.
  if (value.thread_id !== undefined && message.thread_id !== value.thread_id) return null;
  if (value.turn_id !== undefined && message.turn_id !== value.turn_id) return null;
  return message;
}
