---
name: qa
description: >-
  Use when writing or judging tests, CI checks or verification evidence for CC
  for Mac: what the Linux and macOS jobs can prove, and what only a person at a
  Mac can see.
topic: qa
status: seeded
seeded_by: CC-10
sources: [CC-10, CC-2]
updated: 2026-12-11
---

# QA playbook — CC for Mac

What this repository's tests and CI runners can prove, learned one close at a time.

## What an agent must know

- The macos-26 runner allows screencapture, System Events and a switch to dark mode, so a capture of the menu bar can come from CI rather than from the owner's Mac (app/scripts/smoke.sh) (CC-10)
- On Linux, Foundation's Process reports a child's exit only once every process the child left has exited, so a test that needs the exit on record before a late answer runs on macOS only (app/Tests/CCCoreLinkTests/CoreSupervisorTests.swift) (CC-2)
- A stand-in script a test writes and runs at once can fail with Text file busy when another test's child inherits its open descriptor: write it through a descriptor opened with O_CLOEXEC (app/Tests/CCCoreLinkTests/CoreProcessTests.swift) (CC-2)
- System Events answers -1719 for a menu item that is not there, not only for a refused assistive access: a capture script that counts -1719 as macOS's refusal hides the app's own faults (tools/capture-menu/capture.sh, osa_refused) (CC-6)
- A test that waits a fixed time for something to happen fails on a loaded runner: wait for the condition under a deadline, and keep fixed waits only for checking that nothing happens, with a comment saying so (app/Tests/CCCoreLinkTests/BoardViewTests.swift) (CC-19)
- A view published before a wait ends is not yet in a log that reads the stream on a task of its own: wait for the log to hold it before asserting on it (BoardViewTests.aReadIsSaidOverOnceARound…) (CC-19)
- On macOS, swift test runs every test target in one process with one main actor: a long synchronous @MainActor test starves other tests' deadline waits, which Linux (a process per target) never shows. Yield between its steps (app/Tests/CCStudioModelTests/LinkTests.swift) (CC-21)
- A UI test that opens a window already showing a state does not cover reaching that state by a key: the Tab test passed while Return left focus behind. Drive the key the person presses (app/Tests/CCForMacUITests/PageKeysTests.swift) (CC-21)
- Never queue deliveries behind the permission prompt: requestAuthorization returns only when the person answers, so cancels and schedules waiting behind it arrive stale, and a test center that answers at once hides it. Ask on its own and test with a center that never answers (app/Sources/CCStudioModel/Notifications/Notifier.swift) (CC-7)
- With no CI, keep the CI job and the local script one list: the job calls the script's --step <name> under each step's name, and a Linux test parses the workflow and fails on any drift in names, order, timeouts or conditions (tools/mac-check/drift.test.ts) (CC-22)
- A stand-in test of a signal trap needs a time limit and a stray that double-forks as open does: without them a trap that never ends the running step hangs the test rather than failing it (tools/mac-check/test.sh) (CC-22)
- A test that learns a refusing port by stopping a server must bind every other server it needs first: a port 0 bind after the stop can be handed the port just freed, and the refused case then reaches a live server (core/test/pairing/pairing.test.ts) (CC-23)
- The Mac check accepts only the Xcode majors someone has run its steps with (26 and 27): a new major is added to xcode_reason, to the toolchain step's title in both tools/mac-check.sh and ci.yml (the drift test compares them), to a test.sh case with STANDIN_XCODE, and to README and AGENTS (tools/mac-check.sh) (CC-26)
- A module's @_exported import reaches every file of that module, not only the one it is written in (CCCoreLink/BoardViewPoller.swift names CCBoardView's types with no import): a check of imports counts a target's re-exports in all its files (tools/guards/imports/guard.ts) (CC-27)
- Each Swift test target sets one limit for waiting on a condition, waitLimit (30 s) in its Waiting.swift, and CCStudioModelTests and CCPairingTests one until helper: a new wait uses them rather than a number of its own. A wait that must end before something else happens (a refresh's read, before the reader's own next read) keeps a shorter time and says why (app/Tests/CCPairingTests/Waiting.swift) (CC-58)
- reader-process and move-writes hold under load: a task page opened before the other pages sent its related-tasks and mentions reads in a gap between opens and took the pages' room for a minute, and a test core that cut each request's own 10 s to 5 ms retried answers a busy machine gave late, spending the budget the page's next read needed. Open the task page last, and keep a test client's request time whole (core/test/board/reader-process.test.ts) (CC-58)
- A stand-in for a program with an `#!/usr/bin/env node` line proves the PATH it got: its first line names a link beside it, which runs only when that folder comes first (core/test/sessions/cycle.test.ts) (CC-62)
- A test that sends a run Ctrl-C starts that run with SIGINT at its default, through a program that can reset it: a shell started with SIGINT ignored can neither trap nor reset it, and hands it on (tools/mac-check/test.sh) (CC-66)
- A picture check that reads one fixed pixel must read where no state draws: in the Studio, 16 points in from the left is the sidebar's foot, which grows with what the This Mac card says, so the Studio's ground is read in the canvas right of its inset panel (app/Sources/CCForMacUI/Catalog/Catalog.swift) (CC-70)
- Every control added to the Studio's sidebar lengthens every page's Tab round: a walk past 40 Tabs names its round, counted from the page's fixture as PageKeysTests orders the stops (app/Sources/RenderScreens/main.swift) (CC-70)
- A UI test that reads through the accessibility API checks AXIsProcessTrusted first and records one issue, or it waits out every element's deadline: twelve pages took 754 s without trust (app/Tests/CCForMacUITests/PageKeysTests.swift) (CC-70)
- A program a test runs is written by another process (/usr/bin/install), never through a descriptor of the test process: a process started in parallel holds even a close-on-exec descriptor from its fork to its exec, and the stand-in's exec then fails with Text file busy (app/Tests/CCCoreLinkTests/StandIns.swift) (CC-71)
- A fixed wait may only be followed by checks that nothing happened; a check that something happened waits under a deadline (app/Tests/CCPairingTests/FlowTests.swift) (CC-71)
- A fixture's time must be one the run's own clock cannot produce, or a leak check that looks for it matches the run itself for an hour a day (tools/codex-proof/test.sh) (CC-71)
- A focus walk tells a stop by its place in the content of the scroll view it lies in: a round that scrolls the content brings its first stop back elsewhere in the window (app/Sources/RenderScreens/main.swift) (CC-79)
- A UI test that tells stops by pressing them presses them in a recorded model; with the app's model it presses only the control it means, found by where a recorded walk saw it, as a press there can change what the window shows (app/Tests/CCForMacUITests/StudioTests.swift) (CC-79)
- Xcode's type checker can give up on a sum of literals that Linux's checks in time, most of all beside a CGFloat inside #expect: add the literals up as an integer of its own first, as no Linux check can find these (app/Tests/CCStudioModelTests/IslandTests.swift) (CC-80)
- In a window y grows upward: of two rows, the higher one has the larger y, and the sidebar's top row is its first board in reading order, which is not always the board whose room shows (app/Tests/CCForMacUITests/StudioTests.swift) (CC-81)
- A key walk whose stop did nothing and whose next stop has the same frame lost two keys, not a control: lay the state out on Linux to see each control's frame before looking for one there twice, and read which keys the walk says went to no window (app/Tests/CCForMacUITests/Keys.swift) (CC-81)
- A picture of a screen that shows focus, taken while another app was in front, is taken again once at the end of the catalog run; only a second such picture fails it (app/Sources/RenderScreens/main.swift) (CC-84)
- A limit the core checks is counted in UTF-16 code units, String.utf16.count, never Swift's characters, which count an emoji once where the core counts it twice (app/Sources/CCStudioModel/Moves/TaskMove.swift) (CC-86)
- A test helper never reads a child's words through a pipe: a program another test starts in that moment holds the pipe's end, and the read waits for it; posix_spawn with the words in a file the child opens, waited for by its pid, waits for that child alone (app/Tests/CCPairingTests/StandIns.swift) (CC-86)
