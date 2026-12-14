---
task: CC-6
title: "Menu bar: per board, \"N waiting · M working\", and every row opens the console"
owner: agent
mode: standard
branch: task/CC-6-menu-bar-per-board-n-waiting-m-working-a
quality_gate: visual review
zones_declared: []
zones_touched: []
declaration_matches: true
exceptions: 2
blocks: 0
mutations_observed: 0
evidence:
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/actions/runs/49365436021: CI on 19fa1cd (main merged in up to CC-20), all seven jobs passed: the core's 256 tests from source and compiled with feed.test.ts's budget test, CCCoreLink on Linux with the real-core following tests against the stub board, and App on macOS's 298 tests, the 29 UI tests and the menu capture"
    by: MCP connector · cc-app
    at: 2026-12-14 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/actions/runs/49365436021/artifacts/16797523284: the screens artifact, with screens/menu/{loading,counts,unreachable,not-paired}-{light,dark}.png captured from the built app's own menu, each with its item names, and the Studio's not-paired state"
    by: MCP connector · cc-app
    at: 2026-12-14 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/actions/runs/49359098825: CI on 213099a, the round 3 fix (backoff on owed reads), all seven jobs passed"
    by: MCP connector · cc-app
    at: 2026-12-14 UTC
  - type: capture
    location: "Local verification on 19fa1cd (dev/verify-wt.sh): typecheck, 256 core tests from source and compiled, the guards, and the Swift tests in swift:6.4-noble and swift:6.3-noble with warnings as errors, 266 tests each, all passed"
    by: MCP connector · cc-app
    at: 2026-12-14 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/pull/15: the pull request that merges the work into main"
    by: MCP connector · cc-app
    at: 2026-12-14 UTC
diff:
  files: 37
  base: reported
  head: reported
opened: 2026-12-11 UTC
closed: 2026-12-14 UTC
closed_by: MCP connector · cc-app
---

# CC-6 — audit record

## What was asked

For each paired board, the menu shows 'N waiting · M working' and lists the items, from the reader's views. N is the board's pending access requests (state=pending) plus its tasks In Review; M is its tasks In Progress, whoever they are for, since no read tells the Mac who paired it.

This task keeps the reader current while no window shows boards. After a full read, the core follows the events feed:
- it echoes t and next_since exactly as the board wrote them, and drops the row the inclusive since repeats;
- it moves its cursor only on board-written events: transition, gate_passed, close, canceled, access_requested, access_approved and access_denied;
- it re-reads only the tasks those events name, the pending list, and the grant of a task named by gate_passed or access_approved, at most once per refresh;
- it reads every task at most every 15 minutes as a safety net, because intake and patches write no event.
The refresh interval, at most 60 seconds, is written in PROTOCOL.md. While a window shows boards, the reader keeps the reads the reader task set.

The menu. Open CC, which the Studio task added, stays first. A task row opens <base>/board?board=<t>/<r>#<id>, and a request row opens <base>/requests?board=<t>/<r>.

## What it was not allowed to do

- No decisions from the menu: no approve, deny, close, start, renew, cancel, pause or request-access.
- No second reader and no second cursor: the menu, the window and the notifications read one state in the core.
- No sessions or terminals.
- No 'need you' per person: that waits for a phase that can tell who paired the Mac.
- No change to the board or the console, such as a counts route, an event type filter or a read-only key: those are tasks on pow/commitcycle.
- Board content stays in memory; nothing read from the board is written to disk.

## How anyone would know it worked

- With pow/commitcycle and pow/cc-app paired and no window open, each board's section shows its parts ('2 requests · 5 in review', '3 working'). The owner checks, after reloading the console, that they equal the console's Access requests badge and the in review and in progress counts on /board: on the first refresh, and within one refresh of a change.
- Against a stub board that holds 1,500 tasks, and whose feed also takes 1,000 mirrored hook rows a minute, some dated up to an hour ahead, the reader stays under 20 requests a minute per board while nothing count-relevant changes, with a window open and with none, and misses no board-written event. The test runs under a test clock.
- Every board, request and task row opens its console page in the default browser, and Open CC opens the Studio. Pair a board…, Unpair, the notification settings row and Quit open no console page. Presenter tests on Linux check each link exactly.
- When a board cannot be reached, its section says so with the time of the last good read, keeps the last counts rather than showing zero, and recovers on its own. A board whose key stopped working says 'not paired any more'. Stub tests drive both.
- The presenter gives VoiceOver a board row as '<tenant>/<repo>, N waiting, M working' and a task row as '<id>, <title>, <state>', tested on Linux. Because macOS draws the menu, the owner checks on their Mac that Control-F8, the arrow keys and Return reach and open every row, and that VoiceOver reads those labels.
- tools/capture-menu/ runs only on the CI runner, against the app's own menu. It opens the menu and captures it, light and dark, while loading, with counts, cannot be reached and not paired any more, into 'screens'. If the runner refuses (accessibility or screen recording), the hand-in shows the refusal and the owner commits the same captures under docs/captures/CC-6/.

## Exceptions

- **2026-12-14 UTC** — at close, 37 changed file(s) are in no zone: .github/workflows/ci.yml, .zones/tasks/CC-6.md, README.md, app/Sources/CCCoreLink/BoardView.swift, app/Sources/CCCoreLink/BoardViewPoller.swift and 32 more. Should any be protected? `cycle protect <glob> --zone <id>` if yes, `cycle dismiss <glob>` to stop being asked.
- **2026-12-14 UTC** — at close, Nothing observed this work: 37 changed file(s) and no mutation events at all (.github/workflows/ci.yml, .zones/tasks/CC-6.md, README.md and 34 more). That is what a hand-edited task looks like — but it is also what a task run with the hook switched off looks like, and from here they are the same.

## What changed

> **This file list was reported by the closer, not observed.** No hook ran on the
> machine that closed this task, so nothing independent watched these writes happen —
> `mutations_observed: 0` above means no witness, not no changes. The list is exactly
> what the closer declared, checked against the declared zones and nothing else.

37 file(s), as reported.

- `.github/workflows/ci.yml` (M)
- `.zones/tasks/CC-6.md` (M)
- `README.md` (M)
- `app/Sources/CCCoreLink/BoardView.swift` (M)
- `app/Sources/CCCoreLink/BoardViewPoller.swift` (M)
- `app/Sources/CCCoreLink/Messages.swift` (M)
- `app/Sources/CCForMac/CCForMacApp.swift` (M)
- `app/Sources/CCForMac/ConsolePage.swift` (M)
- `app/Sources/CCForMac/Menu/CoreMenu.swift` (M)
- `app/Sources/CCForMac/Pairing.swift` (M)
- `app/Sources/CCForMac/Studio.swift` (M)
- `app/Sources/CCForMacUI/Studio/StudioView.swift` (M)
- `app/Sources/CCPairing/PairingFlow.swift` (M)
- `app/Sources/CCStudioModel/MenuPresenter.swift` (M)
- `app/Sources/CCStudioModel/StudioModel.swift` (M)
- `app/Sources/CCStudioModel/StudioPresenter.swift` (M)
- `app/Sources/CCStudioModel/StudioScreen.swift` (M)
- `app/Sources/CCStudioModel/StudioState.swift` (M)
- `app/Tests/CCCoreLinkTests/BoardViewTests.swift` (M)
- `app/Tests/CCPairingTests/FlowTests.swift` (M)
- `app/Tests/CCStudioModelTests/MenuPresenterTests.swift` (M)
- `app/Tests/CCStudioModelTests/StudioPresenterTests.swift` (M)
- `app/Tests/CCStudioModelTests/StudioReadsTests.swift` (M)
- `core/PROTOCOL.md` (M)
- `core/protocol/fixtures/reader.follow.request.json` (M)
- `core/protocol/fixtures/reader.follow.result.json` (M)
- `core/src/board/client.ts` (M)
- `core/src/board/feed.ts` (M)
- `core/src/board/reader.ts` (M)
- `core/src/board/view.ts` (M)
- `core/src/protocol/dispatch.ts` (M)
- `core/src/protocol/messages.ts` (M)
- `core/test/board/client.test.ts` (M)
- `core/test/board/feed.test.ts` (M)
- `core/test/stub-board-main.ts` (M)
- `core/test/stub-board.ts` (M)
- `tools/capture-menu/capture.sh` (M)

