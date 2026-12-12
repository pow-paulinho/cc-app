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
