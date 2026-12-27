---
id: CC-4
title: Proof: SwiftTerm draws a long Claude Code session within thresholds set before measuring
state: In Review
plan_task: P-1#4
owner: agent
mode: spike
topics: []
branch: spike/CC-4-proof-swiftterm-draws-a-long-claude-code
time_box: 2027-01-01T00:19:06.469Z
quality_gate: none
priority: medium
created: 2026-12-11
---

# CC-4 · Proof: SwiftTerm draws a long Claude Code session within thresholds set before measuring

Written from the board over the CommitCycle connector. There is no branch and no
grant on this machine: both come from the gate, and the gate hands them to the CLI.

## Goal

On the owner's Mac, measure SwiftTerm replaying a long Claude Code session recorded as terminal bytes (script -r), under both of Claude Code's renderers: fullscreen, on the alternate screen, and classic, with CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1. The harness is its own executable under tools/term-harness. Measure GhosttyKit the same way if SwiftTerm misses a threshold. Write the result.

## Non-goals

No terminal view in the CC for Mac target: the main window is Phase 1. No terminal features beyond what the measurement needs. No GhosttyKit work unless SwiftTerm misses a threshold. The recording is never committed, because it holds the person's input.

## Affected zones

None (unprotected paths).

## Acceptance criteria

- [ ] docs/proofs/terminal.md states the thresholds before any number. Both renderers: the p95 time spent per drawn frame is under 8 ms and missed refreshes under 1% at the display's refresh rate, which is recorded, with the window frontmost and App Nap off. Classic: memory (phys_footprint after the replay) under 300 MB at 100,000 lines, with scrollback set to keep them, at a stated column count; findNext for a literal whose only match is in the oldest line under 200 ms; a fixed sample of CJK, emoji with VS16, ZWJ sequences, flags and combining marks takes the expected cells. Fullscreen: the synchronized output query (DECRQM 2026) is answered and mouse reporting works.
- [ ] It records the Mac and its macOS version, the recording's size, line count, renderer, terminal size and SHA-256, and each measurement with pass or fail, plus SwiftTerm's own PTY benchmark numbers for comparison.
- [ ] On a miss, GhosttyKit is measured the same way and the choice is written down. If both miss, the result names the Tauri 2 + Vue 3 path, to be measured before Phase 1 is planned.

---

## History

| When | State | Note |
|---|---|---|
| 2026-12-27 | In Review | Recorded from the board |

