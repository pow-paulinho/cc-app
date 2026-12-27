---
id: CC-9
title: Proof: Claude Code hooks tell this Mac when a session starts, ends a turn, waits for the person and ends
state: In Review
plan_task: P-1#9
owner: agent
mode: spike
topics: []
branch: spike/CC-9-proof-claude-code-hooks-tell-this-mac-wh
time_box: 2027-01-01T00:19:01.298Z
quality_gate: none
priority: medium
created: 2026-12-11
---

# CC-9 · Proof: Claude Code hooks tell this Mac when a session starts, ends a turn, waits for the person and ends

Written from the board over the CommitCycle connector. There is no branch and no
grant on this machine: both come from the gate, and the gate hands them to the CLI.

## Goal

On the owner's Mac, find out whether Claude Code's hooks can tell a listener, through a local socket in a per-user 0700 directory, when a session starts (SessionStart), ends a turn (Stop, StopFailure, Interrupt), waits for the person (PermissionRequest, PreToolUse on AskUserQuestion or ExitPlanMode, Elicitation, Notification permission_prompt and idle_prompt), stops waiting (PostToolUse, PostToolUseFailure, UserPromptSubmit) and ends (SessionEnd), with session_id, cwd and transcript_path, and how fast. The branch is derived from cwd with git, not received. tools/hooks-proof/run.sh starts each run as claude --settings <throwaway file> "<fixed prompt>" in a scratch directory outside any CC-bound repository: automated runs with -p, and interactive runs that the owner drives. Write the result.

## Non-goals

No change to the person's own settings: the hooks come from the throwaway file. Every hook tried is a command hook with async: true where allowed; it prints nothing, always exits 0, times out within 2 seconds and gives up silently when the socket is missing. Nothing answers a prompt, presses a key or writes to a running session: the script only passes the first prompt and ends sessions with a signal. Never --bare. The listener is a throwaway program under tools/hooks-proof; wiring hooks into the core is Phase 1.

## Affected zones

None (unprotected paths).

## Acceptance criteria

- [ ] docs/proofs/claude-code-hooks.md lists, for each hook over at least 20 runs: the field names and sizes it received, never the values, which hold the conversation; the time from the hook process starting to the listener receiving it, and from the state appearing on screen to the listener (p50, p95, max); Claude Code's version; and who drove each run.
- [ ] It says that Notification fires by design about 6 seconds after a permission prompt and about 60 seconds after a turn ends with no typing. It lists the person's own hooks that ran alongside, because --settings merges with them, and shows from the debug log that the proof's hooks added no delay over 100 ms at start or stop, with the listener stopped too.
- [ ] It says which hooks the app will rely on and how they would reach the person's real sessions (the CC plugin's hooks, user settings with consent, or --settings on sessions the app starts), that interactive sessions run them only in trusted folders, and how the core catches up on what it missed while down (claude agents --json at launch).
- [ ] If the hooks fall short, it names the fallback and what each reports: claude agents --json polled (state, status and waitingFor, but no branch), herdr-core events for hosted sessions, and the transcript only as a last resort, pinned to a Claude Code version. .zones/state is not a session source.

---

## History

| When | State | Note |
|---|---|---|
| 2026-12-27 | In Review | Recorded from the board |

