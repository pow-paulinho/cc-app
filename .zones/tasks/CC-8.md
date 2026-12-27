---
id: CC-8
title: Proof: herdr-core keeps a session alive when the app quits, and the app has no path that types into it
state: In Review
plan_task: P-1#8
owner: agent
mode: spike
topics: []
branch: spike/CC-8-proof-herdr-core-keeps-a-session-alive-w
time_box: 2027-01-01T00:19:03.875Z
quality_gate: none
priority: medium
created: 2026-12-11
---

# CC-8 · Proof: herdr-core keeps a session alive when the app quits, and the app has no path that types into it

Written from the board over the CommitCycle connector. There is no branch and no
grant on this machine: both come from the gate, and the gate hands them to the CLI.

## Goal

On the owner's Mac, find out two things about herdr-core (hc 0.1.23, github.com/herdrdev/herdr-core, Apache-2.0). First, whether it can host an agent session that the app attaches to through the terminal proof's harness, and that survives the app quitting and crashing. Second, whether the app can be built with no path that sends input to a session except the person's own keystrokes in its terminal view. herdr-core runs as its own background core in the app's own HC_SESSION, never as a child of the app. Every run uses a scratch core (HC_SESSION=<test>, scratch XDG directories, notes = false, the HC_* variables unset, sessions started with --no-parent), stopped and removed afterwards; never the person's default or personal cores. Write the result.

## Non-goals

No terminal interface beyond the harness. The harness starts terminals only with a shell or a replay: never terminal.run with a template, never a prompt to an agent, never herdr's agent skill. No code path in the app that sends text or keys on its own. herdr-core is not shipped until the result says go.

## Affected zones

None (unprotected paths).

## Acceptance criteria

- [ ] docs/proofs/herdr-core.md records five cases: the harness window closed, the app quit, the app killed with kill -9, logout, and reboot. For each it records whether the session's process survives, the time from reattach to the screen drawn against a threshold written first (under 1 second), and whether the reattached screen matches the one before, under both Claude Code renderers. Reattach repaints the screen and the requested history but does not replay what was missed while detached, and the result says what that loses.
- [ ] tools/guards/no-typing runs in CI over app/ and core/. It fails on herdr-core's input methods (terminal.send, terminal.keys, terminal.interrupt, terminal.run with a template, machine.exec, hello with core) and their hc subcommands, listed from hc schema of the pinned version; on the Herdr app's paste and send_key methods; on CGEventPost, NSAppleScript, osascript, and tmux or screen send-keys; and on input frames outside the one terminal view module. A fixture with one planted call of each kind proves that it fails.
- [ ] It records whether a program inside a hosted session, or another process of the same user, can reach the app's core and send input to another session, and whether any setting stops it. If nothing does, it says what that means for the plan's rule that no agent drives another agent's work.
- [ ] It records the license and version, with a go or no-go that covers attribution (LICENSE and hc --licenses shipped, no Herdr marks), distribution (a pinned hc re-signed with the app's Developer ID and never self-updated, or the person's own hc at a minimum version), the protocol (pinned, and checked at hello) and the app's own HC_SESSION. On a no-go it names the fallback: a session host the app owns, Claude Code's background sessions, or tmux.

---

## History

| When | State | Note |
|---|---|---|
| 2026-12-27 | In Review | Recorded from the board |

