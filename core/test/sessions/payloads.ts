// CC-9's recorded hook inputs (tools/hooks-proof/test/payloads.json), and the state the
// proof's table gives each (docs/proofs/claude-code-hooks.md): shared by the sessions' tests.
import { readFileSync } from "node:fs";
import { join } from "node:path";

const PAYLOADS = join(import.meta.dir, "..", "..", "..", "tools", "hooks-proof", "test", "payloads.json");

/** CC-9's recorded inputs, one a label, with their placeholders filled in. */
export function recordedPayloads(session: string, cwd: string): Array<[label: string, input: unknown]> {
  const raw = JSON.parse(readFileSync(PAYLOADS, "utf8")) as Record<string, unknown>;
  return Object.entries(raw)
    .filter(([label]) => label !== "_about")
    .map(([label, value]) => [
      label,
      JSON.parse(
        JSON.stringify(value)
          .replaceAll("{{SESSION}}", session)
          .replaceAll("{{CWD}}", cwd)
          .replaceAll("{{TRANSCRIPT}}", "/CANARY-transcripts/session.jsonl"),
      ),
    ]);
}

/** What each recorded payload says: a state, a hint, as the proof's table has it. */
export const EXPECTED: Record<string, unknown> = {
  SessionStart: { state: { state: "started" } },
  UserPromptSubmit: { state: { state: "working" } },
  "PreToolUse:AskUserQuestion": { state: { state: "waiting", waitingFor: "question" } },
  "PreToolUse:ExitPlanMode": { state: { state: "waiting", waitingFor: "plan" } },
  PermissionRequest: { state: { state: "waiting", waitingFor: "permission" } },
  PostToolUse: { state: { state: "working" } },
  PostToolUseFailure: { state: { state: "working" } },
  "Notification:permission_prompt": { hint: { state: "waiting", waitingFor: "permission" } },
  "Notification:idle_prompt": { hint: { state: "turn_ended" } },
  "Notification:elicitation_dialog": { hint: { state: "waiting", waitingFor: "form" } },
  Elicitation: { state: { state: "waiting", waitingFor: "form" } },
  Stop: { state: { state: "turn_ended" } },
  StopFailure: { state: { state: "turn_ended" } },
  Interrupt: { state: { state: "turn_ended" } },
  SessionEnd: { state: { state: "ended" } },
};
