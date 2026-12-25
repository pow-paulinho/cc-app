// What the proof's programs share (CC-9): the hooks the throwaway settings file names,
// the clock they all read, and the check on the private folder the socket lives in.
//
// Nothing here reads a hook's input. The hook command, the listener, the marker and the
// analyser each import what they need from this file, so that a label, a time or a
// folder check means the same thing in all of them.

// Each hook the settings file names, as a label: the event, and after a colon the
// matcher value its group is limited to, when it has one. The label travels with the
// hook from the settings file to the listener, so the listener knows which group
// fired without reading a value from the hook's input.
//
// The events are those CC-9 names, checked against Claude Code's hooks reference
// (https://code.claude.com/docs/en/hooks), which documents every one of them:
//   - a session starts: SessionStart;
//   - a turn ends: Stop, StopFailure (an API error ends it), Interrupt (Esc, or a stop
//     request, ends it; v2.1.335 or later);
//   - the session waits for the person: PermissionRequest, PreToolUse on AskUserQuestion
//     and on ExitPlanMode, Elicitation, Notification with permission_prompt (about six
//     seconds after a permission prompt), idle_prompt (about 60 seconds after a turn
//     ends with no typing) and elicitation_dialog (about six seconds after a form opens);
//   - it stops waiting: PostToolUse, PostToolUseFailure, UserPromptSubmit;
//   - it ends: SessionEnd.
export interface HookSpec {
  readonly event: string;
  readonly matcher?: string;
  // The reference ignores async on Interrupt, so the settings file leaves it off there.
  readonly async: boolean;
}

export const HOOKS: readonly HookSpec[] = [
  { event: "SessionStart", async: true },
  { event: "UserPromptSubmit", async: true },
  { event: "PreToolUse", matcher: "AskUserQuestion", async: true },
  { event: "PreToolUse", matcher: "ExitPlanMode", async: true },
  { event: "PermissionRequest", async: true },
  { event: "PostToolUse", async: true },
  { event: "PostToolUseFailure", async: true },
  { event: "Notification", matcher: "permission_prompt", async: true },
  { event: "Notification", matcher: "idle_prompt", async: true },
  { event: "Notification", matcher: "elicitation_dialog", async: true },
  { event: "Elicitation", async: true },
  { event: "Stop", async: true },
  { event: "StopFailure", async: true },
  { event: "Interrupt", async: false },
  { event: "SessionEnd", async: true },
];

export function labelOf(spec: HookSpec): string {
  return spec.matcher === undefined ? spec.event : `${spec.event}:${spec.matcher}`;
}

export const LABELS: readonly string[] = HOOKS.map(labelOf);

// The input field each matcher value is compared with, for the events whose groups the
// settings file limits by matcher (the reference's matcher table).
export const MATCHER_FIELD: Readonly<Record<string, string>> = {
  PreToolUse: "tool_name",
  Notification: "notification_type",
};

// Seconds Claude Code may give each hook before it cancels it. The reference does not
// enforce a timeout on a hook once it runs in the background, so the hook keeps its
// own limit too (GIVE_UP_MS).
export const HOOK_TIMEOUT_SECONDS = 2;

// How long after its process starts the hook gives up, whatever it is waiting for, and
// exits 0. It stays under the 2 seconds the task allows, start-up included.
export const GIVE_UP_MS = 1500;

// The most of a hook's input the hook reads into memory. Past it, the hook counts the
// bytes and keeps no field names, and says so.
export const MAX_INPUT_BYTES = 16 * 1024 * 1024;

// The most one message to the listener may hold.
export const MAX_MESSAGE_BYTES = 256 * 1024;

// The time now, in Unix milliseconds with a fraction: the wall clock when this process's
// runtime started (performance.timeOrigin), plus a clock that counts from it without
// jumps. Within one short process, such as the hook, it times each step to a fraction of
// a millisecond. A process that lives for the whole run does not use it for a time
// another process compares with: the monotonic clock does not follow the corrections the
// system makes to the wall clock, so over a run of three quarters of an hour the two
// drift apart. Those use wallClock().
export function now(): number {
  return performance.timeOrigin + performance.now();
}

// When this process started, on the wall clock: what "the hook process starting" means
// in the proof's timings. The hook reads its other times with now(), within a second and
// a half of this.
export function processStart(): number {
  return performance.timeOrigin;
}

// The wall clock as it reads now, with a fraction: the time the listener receives a hook
// and the marker takes a mark, compared with the hooks' own times. Date.now() keeps whole
// milliseconds, so this waits, for one millisecond at most, for it to tick over: the
// moment it does is a whole millisecond, and the time asked for is that, less the time
// spent waiting.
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

// The p-th percentile of some numbers, by nearest rank: the smallest value with at
// least p per cent of the values at or below it. Null when there are none.
export function percentile(values: readonly number[], p: number): number | null {
  if (values.length === 0) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const rank = Math.max(1, Math.ceil((p / 100) * sorted.length));
  return sorted[rank - 1] ?? null;
}

// A field's name is kept only when it reads as a name: Claude Code's top-level fields
// are snake_case words. Anything else is kept as "(unnamed)", so a key that carries
// data can never reach a record.
export function safeName(key: string): string {
  return /^[A-Za-z_][A-Za-z0-9_]{0,63}$/.test(key) ? key : "(unnamed)";
}
