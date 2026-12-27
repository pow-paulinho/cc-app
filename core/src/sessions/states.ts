// A session's state, from the hooks it runs (CC-52), as docs/proofs/claude-code-hooks.md
// (CC-9) found them: started, working, waiting for the person (for a permission, an answer
// to a question, a plan or a form), its turn ended, and ended.

import type { HookMessage } from "../hook/message.ts";
import type { SESSION_STATES, SESSION_WAITS } from "../protocol/messages.ts";

export type SessionState = (typeof SESSION_STATES)[number];
export type WaitingFor = (typeof SESSION_WAITS)[number];

export type StateOf = { state: SessionState; waitingFor?: WaitingFor };

/**
 * What one hook says about its session: a state; a hint, which only a session no hook has
 * placed yet takes (a Notification follows the state it is about by seconds, or a minute);
 * or nothing.
 */
export function stateOfHook(message: HookMessage): { state: StateOf } | { hint: StateOf } | null {
  switch (message.event) {
    case "SessionStart":
      return { state: { state: "started" } };
    case "UserPromptSubmit":
    case "PostToolUse":
    case "PostToolUseFailure":
      return { state: { state: "working" } };
    case "PreToolUse":
      if (message.tool === "AskUserQuestion") return { state: { state: "waiting", waitingFor: "question" } };
      if (message.tool === "ExitPlanMode") return { state: { state: "waiting", waitingFor: "plan" } };
      return { state: { state: "working" } };
    case "PermissionRequest":
      return { state: { state: "waiting", waitingFor: "permission" } };
    case "Elicitation":
      return { state: { state: "waiting", waitingFor: "form" } };
    case "Stop":
    case "StopFailure":
    case "Interrupt":
      return { state: { state: "turn_ended" } };
    case "SessionEnd":
      return { state: { state: "ended" } };
    case "Notification":
      if (message.notification === "permission_prompt") return { hint: { state: "waiting", waitingFor: "permission" } };
      if (message.notification === "elicitation_dialog") return { hint: { state: "waiting", waitingFor: "form" } };
      if (message.notification === "idle_prompt") return { hint: { state: "turn_ended" } };
      return null;
  }
}
