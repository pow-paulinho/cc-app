// What the proof's programs share (CC-54): the payload Codex documents for notify, the
// words Codex and herdr-core use that the records may keep, the clock they all read, and
// the limits the notify program keeps.
//
// Nothing here reads a payload. The notify program, the listener, the session runner, the
// herdr-core runner and the analyser each import what they need from this file, so that a
// word, a time or a limit means the same thing in all of them.
//
// The facts are from OpenAI Codex's own source at the release rust-v0.180.0 (commit
// cc8ab2ea5654c15673ca3095fee461c88429a0c3, 2026-12-23), read on 2026-12-27:
//   - codex-rs/core/src/config/mod.rs: notify is "an external notifier command", spawned
//     "after each completed turn", with the payload appended as one last argument;
//   - codex-rs/hooks/src/legacy_notify.rs: the payload, its one type and its fields;
//   - codex-rs/exec/src/exec_events.rs: the JSONL events `codex exec --json` prints;
//   - codex-rs/tui/src/terminal_program_status.rs: the OSC 7501 words the TUI writes.
// docs/proofs/codex.md says what each is for, and what the run measures where the source
// leaves a fact open.

// The one type notify reports at the version read: a turn completed.
export const NOTIFY_TYPES: readonly string[] = ["agent-turn-complete"];

// The payload's fields, as the source serializes them (kebab-case), with the JSON types
// each may have. `client` is left out when Codex has no client name for the session.
export interface DocumentedField {
  readonly name: string;
  readonly types: readonly string[];
  readonly optional?: boolean;
}

export const DOCUMENTED_FIELDS: readonly DocumentedField[] = [
  { name: "type", types: ["string"] },
  { name: "thread-id", types: ["string"] },
  { name: "turn-id", types: ["string"] },
  { name: "cwd", types: ["string"] },
  { name: "client", types: ["string"], optional: true },
  { name: "input-messages", types: ["array"] },
  { name: "last-assistant-message", types: ["string", "null"] },
];

// The client names the source gives: codex_exec for `codex exec`, codex-tui for the TUI.
// A record keeps the name only when it is one of these, and "(other)" otherwise.
export const CLIENTS: readonly string[] = ["codex_exec", "codex-tui"];

// What `codex exec --json` prints, a JSON object a line: the event types, and the types of
// the items the item.* events carry. A record keeps a word only when it is one of these.
export const EXEC_EVENTS: readonly string[] = [
  "thread.started",
  "turn.started",
  "turn.completed",
  "turn.failed",
  "item.started",
  "item.updated",
  "item.completed",
  "error",
];

export const EXEC_ITEMS: readonly string[] = [
  "agent_message",
  "reasoning",
  "command_execution",
  "file_change",
  "mcp_tool_call",
  "tool_call",
  "function_call_output",
  "hook_prompt",
  "sub_agent_activity",
  "collab_tool_call",
  "web_search",
  "todo_list",
  "error",
];

// The words of Codex's OSC 7501 reports, as herdr-core keeps them: the state, the kind of
// a blocked state, and the ids of the child records Codex writes for its start-up dialogs.
export const STATUS_WORDS: readonly string[] = ["idle", "working", "blocked", "done", "error"];
export const STATUS_KINDS: readonly string[] = ["permission", "question", "auth"];
export const RECORD_IDS: readonly string[] = ["startup/trust", "startup/hooks", "startup/update"];

// A word kept only when it is one of the known ones: "(other)" when it is some other
// string, and null when there is none.
export function known(value: unknown, words: readonly string[]): string | null {
  if (value === undefined || value === null) return null;
  return typeof value === "string" && words.includes(value) ? value : "(other)";
}

// A run id, as run.sh makes them: exec-01, herdr-wait-02, selftest.
export const RUN = /^[a-z0-9-]{1,64}$/;

// How long after its process starts the notify program gives up, whatever it is waiting
// for, and exits 0. It stays under the 2 seconds the task allows, start-up included.
export const GIVE_UP_MS = 1500;

// The most of a payload the notify program parses. Codex hands it over as an argument, so
// the system's own limit on arguments comes first (1 MiB for all of them on macOS, 128 KiB
// for one on Linux); past this, the program counts the bytes and keeps no field names.
export const MAX_PAYLOAD_BYTES = 4 * 1024 * 1024;

// The most one message to the listener may hold.
export const MAX_MESSAGE_BYTES = 256 * 1024;

// The time now, in Unix milliseconds with a fraction: the wall clock when this process's
// runtime started (performance.timeOrigin), plus a clock that counts from it without
// jumps. Within one short process, such as the notify program, it times each step to a
// fraction of a millisecond. A process that lives for the whole run does not use it for a
// time another process compares with: the monotonic clock does not follow the corrections
// the system makes to the wall clock. Those use wallClock().
export function now(): number {
  return performance.timeOrigin + performance.now();
}

// When this process started, on the wall clock: what "the notify process starting" means
// in the proof's timings.
export function processStart(): number {
  return performance.timeOrigin;
}

// The wall clock as it reads now, with a fraction: the time the listener receives a
// message, the session runner reads a line and the herdr-core runner reads a state, all
// compared with one another. Date.now() keeps whole milliseconds, so this waits, for one
// millisecond at most, for it to tick over: the moment it does is a whole millisecond, and
// the time asked for is that, less the time spent waiting.
export function wallClock(): number {
  const asked = performance.now();
  const first = Date.now();
  let wall = first;
  let at = asked;
  while (wall === first && at - asked < 5) {
    at = performance.now();
    wall = Date.now();
  }
  return wall === first ? first : wall - (at - asked);
}

// The p-th percentile of some numbers, by nearest rank: the smallest value with at least p
// per cent of the values at or below it. Null when there are none.
export function percentile(values: readonly number[], p: number): number | null {
  if (values.length === 0) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const rank = Math.max(1, Math.ceil((p / 100) * sorted.length));
  return sorted[rank - 1] ?? null;
}

// A field's name is kept only when it reads as a name: the payload's fields are
// kebab-case words. Anything else is kept as "(unnamed)", so a key that carries data can
// never reach a record.
export function safeName(key: string): string {
  return /^[A-Za-z_][A-Za-z0-9_-]{0,63}$/.test(key) ? key : "(unnamed)";
}

export function typeOf(value: unknown): string {
  if (value === null) return "null";
  if (Array.isArray(value)) return "array";
  return typeof value;
}

export function round(ms: number): number {
  return Math.round(ms * 100) / 100;
}
