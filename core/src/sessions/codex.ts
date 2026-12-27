// Codex's sessions (CC-65), beside Claude Code's: what the core makes of what tells it of
// one. docs/proofs/codex.md (CC-54) found what each source reports:
//
//   - herdr-core's terminal state, for the sessions the app started in its herdr-core: a turn
//     in progress (working), the turn's end (done), a turn that failed (error), a wait for the
//     person (blocked, with what it waits for: a permission, an answer or a sign-in), and the
//     session's end (the terminal finished);
//   - Codex's notify, which Codex runs after each turn it completes, given on the command line
//     of the sessions the app starts: the turn's end (cc-hook, src/hook/message.ts);
//   - ps, for any other Codex session: that a codex runs, and nothing more. lsof tells the
//     folder it works in, which binds it to its board and task as a Claude Code session's is.
//
// What none of them reports, the core does not guess: a Codex session the app did not start is
// not_reported while it runs, and ended once its process has gone.

import type { HerdrStatus } from "./herdr.ts";
import type { StateOf } from "./states.ts";

/** CC-65: the key a Codex session is held by, its process's: Codex's ids come only with a turn's end. */
export function codexKey(pid: number): string {
  return `codex:${pid}`;
}

/** What one reading of herdr-core's terminal state says of its Codex session, while the terminal is live. */
export function stateOfTerminal(status: HerdrStatus | undefined): StateOf {
  switch (status?.state) {
    case undefined:
      // Nothing reported yet: Codex is starting, or asks a start-up question herdr-core keeps apart.
      return { state: "started" };
    case "idle":
      // Waiting for the person's first prompt, or for the next once a turn has ended.
      return (status.turn ?? 0) > 0 ? { state: "turn_ended" } : { state: "started" };
    case "working":
      return { state: "working" };
    case "blocked":
      return status.kind === undefined ? { state: "waiting" } : { state: "waiting", waitingFor: status.kind };
    case "done":
    case "error":
      return { state: "turn_ended" };
  }
}

/**
 * The reading's own signature: a state herdr-core still holds is not placed again, so that it
 * does not take back a turn's end notify told of since, while herdr-core's list still says working.
 */
export function signatureOf(status: HerdrStatus | undefined): string {
  if (status === undefined) return "none";
  return [status.state, status.kind ?? "", status.turn ?? "", status.at ?? ""].join("|");
}
