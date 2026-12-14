---
id: CC-6
title: Menu bar: per board, "N waiting · M working", and every row opens the console
state: In Progress
plan_task: P-1#6
owner: agent
mode: standard
topics: []
branch: task/CC-6-menu-bar-per-board-n-waiting-m-working-a
time_box: null
quality_gate: visual review
priority: medium
created: 2026-12-11
---

# CC-6 · Menu bar: per board, "N waiting · M working", and every row opens the console

Written from the board over the CommitCycle connector. There is no branch and no
grant on this machine: both come from the gate, and the gate hands them to the CLI.

## Goal

For each paired board, the menu shows 'N waiting · M working' and lists the items, from the reader's views. N is the board's pending access requests (state=pending) plus its tasks In Review; M is its tasks In Progress, whoever they are for, since no read tells the Mac who paired it.

This task keeps the reader current while no window shows boards. After a full read, the core follows the events feed:
- it echoes t and next_since exactly as the board wrote them, and drops the row the inclusive since repeats;
- it moves its cursor only on board-written events: transition, gate_passed, close, canceled, access_requested, access_approved and access_denied;
- it re-reads only the tasks those events name, the pending list, and the grant of a task named by gate_passed or access_approved, at most once per refresh;
- it reads every task at most every 15 minutes as a safety net, because intake and patches write no event.
The refresh interval, at most 60 seconds, is written in PROTOCOL.md. While a window shows boards, the reader keeps the reads the reader task set.

The menu. Open CC, which the Studio task added, stays first. A task row opens <base>/board?board=<t>/<r>#<id>, and a request row opens <base>/requests?board=<t>/<r>.

## Non-goals

- No decisions from the menu: no approve, deny, close, start, renew, cancel, pause or request-access.
- No second reader and no second cursor: the menu, the window and the notifications read one state in the core.
- No sessions or terminals.
- No 'need you' per person: that waits for a phase that can tell who paired the Mac.
- No change to the board or the console, such as a counts route, an event type filter or a read-only key: those are tasks on pow/commitcycle.
- Board content stays in memory; nothing read from the board is written to disk.

## Affected zones

None (unprotected paths).

## Acceptance criteria

- [ ] With pow/commitcycle and pow/cc-app paired and no window open, each board's section shows its parts ('2 requests · 5 in review', '3 working'). The owner checks, after reloading the console, that they equal the console's Access requests badge and the in review and in progress counts on /board: on the first refresh, and within one refresh of a change.
- [ ] Against a stub board that holds 1,500 tasks, and whose feed also takes 1,000 mirrored hook rows a minute, some dated up to an hour ahead, the reader stays under 20 requests a minute per board while nothing count-relevant changes, with a window open and with none, and misses no board-written event. The test runs under a test clock.
- [ ] Every board, request and task row opens its console page in the default browser, and Open CC opens the Studio. Pair a board…, Unpair, the notification settings row and Quit open no console page. Presenter tests on Linux check each link exactly.
- [ ] When a board cannot be reached, its section says so with the time of the last good read, keeps the last counts rather than showing zero, and recovers on its own. A board whose key stopped working says 'not paired any more'. Stub tests drive both.
- [ ] The presenter gives VoiceOver a board row as '<tenant>/<repo>, N waiting, M working' and a task row as '<id>, <title>, <state>', tested on Linux. Because macOS draws the menu, the owner checks on their Mac that Control-F8, the arrow keys and Return reach and open every row, and that VoiceOver reads those labels.
- [ ] tools/capture-menu/ runs only on the CI runner, against the app's own menu. It opens the menu and captures it, light and dark, while loading, with counts, cannot be reached and not paired any more, into 'screens'. If the runner refuses (accessibility or screen recording), the hand-in shows the refusal and the owner commits the same captures under docs/captures/CC-6/.

---

## History

| When | State | Note |
|---|---|---|
| 2026-12-14 | In Progress | Recorded from the board |

