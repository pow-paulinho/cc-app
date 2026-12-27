---
name: backend
description: >-
  Use when changing the core: how it reads the board, its protocol, its clocks,
  what it redacts, and the tests that drive it against the stub board.
topic: backend
status: seeded
seeded_by: CC-13
sources: [CC-13]
updated: 2026-12-12
---

# Backend playbook — CC for Mac

What the core taught, learned one close at a time.

## What an agent must know

- Give every GET a deadline that covers its body: an answer whose body never ended held a board's read loop until the window closed, and only a per-try timeoutMs on BoardClient.get frees it (core/src/board/client.ts) (CC-13)
- Run every interval on Runtime.monotonic(), never on the wall clock: a backward step of the Mac's clock stopped a board's reads for the size of the step (core/src/runtime/index.ts) (CC-13)
- Redact with the core's one pattern, which takes ccm_ wherever it starts and pair_ at a word start: the older pattern let a key glued to a word through, and a task id shaped like a key is redacted like any text and its grant never read (core/src/runtime/index.ts) (CC-13)
- Without CC_STUB_BOARD_BIN the board reader's Swift tests are skipped and the job still passes: a change to a Swift test step in CI, or to the hand-in commands, must keep it (.github/workflows/ci.yml) (CC-13)
- Swift 6.4 prints one 'Test run with' summary per test product and 6.3 one for the whole run: add 6.4's lines up before comparing test counts across toolchains (app/Package.swift) (CC-13)
- The board dates some of its own writes at the act's start, not at commit: pauseExpired's transition takes the run's now, and the queue consumer dates a whole batch at its start (apps/api/src/autopilot.ts, worker.ts on pow/commitcycle). A feed follower with a 60 s margin misses them; the core keeps a second position 15 minutes behind the board's clock (core/src/board/reader.ts, the trail) (CC-6)
- A refresh that keeps nothing until every read it owes works lets one failing read stall the whole feed: keep the rows and positions once the reads are owed, and owe the reads per board in memory (core/src/board/reader.ts, owed reads) (CC-6)
- Back off a read the board keeps answering with a failure: one try, no retry burst, a wait that doubles to at most the safety net's, and a log line only when the wait grows, or one broken grant costs about six requests a minute and a log line every 30 s (core/src/board/reader.ts, GetOptions.tries in client.ts) (CC-6)
- On Linux, FileHandle.readabilityHandler on a pipe whose writer exits can crash in libdispatch's epoll backend (_dispatch_event_loop_drain, a registration freed on the source's queue while the manager thread still handles the hang-up): read a child's pipes to their end on a thread of their own (app/Sources/CCCoreLink/CoreProcess.swift, readToEnd) (CC-19)
- Pages that share a board's budget with a planned reader need a small share they can take at once: holding them until the reader's minute was free kept a page waiting minutes beside 60 tasks In Progress (core/src/board/pages.ts) (CC-21)
- A capped list that anything diffs needs the ids it left out, or an item past the rows looks gone and comes back as new (core/src/board/view.ts, left_out_ids) (CC-7)
- Terminals the app's herdr-core starts inherit hc's own environment (its XDG_* and HC_* variables, and the HC_RUNTIME=1 hc adds): a task that starts a session gives each terminal its own environment through terminal.run (core/src/sessions/herdr.ts). (CC-52)
- macOS limits a Unix socket's path to 103 bytes, so the app's herdr-core sockets share the core's short 0700 folder under TMPDIR with the hooks' socket rather than living under Application Support (core/src/sessions/socket.ts). (CC-52)
- A run past a request's 60 s cap is set going by one method and waited for by another, as pair.wait: a wait that runs out takes nothing, and the app asks again (core/src/sessions/cycle.ts) (CC-62)
- A write that runs programs on the Mac checks again in the core everything it needs before the first program runs, and refuses in words with nothing made; after that, a failed step keeps what was made and says where it stopped (core/src/sessions/start.ts) (CC-60)
- Every git the core runs takes core.hooksPath=/dev/null and core.fsmonitor=false from one constant, so no repository's hook or fsmonitor runs whatever its config says (core/src/sessions/programs.ts) (CC-60)
- A program run on another machine is one constant, sent as one argument after --, never built from a value: the host is the only input, checked against a pattern before ssh runs (core/src/sessions/hosts.ts) (CC-64)
- ssh reads ~/.ssh from the home the password database names, not HOME: a test that must keep the person's ~/.ssh out of sight binds a scratch home over that folder in a private mount namespace (unshare -m), since setting HOME changes nothing ssh reads (core/test/sessions/hosts-ssh.test.ts) (CC-64)
- Codex runs its notify program with the turn's JSON as its last argument and nothing on stdin, so cc-hook tells Codex's notify from Claude Code's hook by its argument count and never reads stdin for it (core/src/hook/main.ts) (CC-65)
- A codex the core did not start tells its folder only through lsof's cwd descriptor (`-a -d cwd -F n -p <pids>`), since ps gives no working folder on macOS; it is run by its absolute path with an environment built whole, like ps (core/src/sessions/programs.ts) (CC-65)
- A hand-in from the app runs cycle submit --note in the task's worktree, the note as one argument held to the board's 20,000 UTF-16 units, and falls back to board.write without a worktree (core/src/sessions/cycle.ts) (CC-83)
