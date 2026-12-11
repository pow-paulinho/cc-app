---
task: CC-2
title: "The core: the app's only link to CC, over an inherited pipe"
owner: agent
mode: standard
branch: task/CC-2-the-core-the-app-s-only-link-to-cc-over-
quality_gate: regression suite
zones_declared: []
zones_touched: []
declaration_matches: true
exceptions: 2
blocks: 0
mutations_observed: 0
evidence:
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/actions/runs/48867373870: CI on 1a3fa3f, all four jobs passed; the core passes 90 tests from source and compiled, Swift 45 on Linux and on macOS, and restart-smoke.sh saw the signed app restart its core three times, then give up and keep running"
    by: MCP connector · cc-app
    at: 2026-12-11 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/actions/runs/48872300532: CI on the rehearsed merge of CC-10, CC-2 and CC-11 in landing order, all seven jobs passed"
    by: MCP connector · cc-app
    at: 2026-12-11 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/pull/4: the pull request that merges the work into main"
    by: MCP connector · cc-app
    at: 2026-12-11 UTC
diff:
  files: 39
  base: reported
  head: reported
opened: 2026-12-11 UTC
closed: 2026-12-11 UTC
closed_by: MCP connector · cc-app
---

# CC-2 — audit record

## What was asked

Turn the skeleton into the app's only link to CC.

Protocol. A JSON-lines protocol with request ids, typed errors and a version handshake, written down in core/PROTOCOL.md with one fixture per message type. Every line the core writes answers a request the app sent, as CC-1's CoreProcess requires. Work that takes time is answered when it ends, within a time the request states, and the app asks again for anything that changes. Nothing reaches the app unasked.

Keys. The app hands the core each paired board, with its tenant, repo and key, in boards.set, a secret message, at start and again after every restart. The core keeps them in memory only.

Board client. It sends cc-protocol: 1 and the machine key as a bearer, checks GET /health at start, maps every status the board can return to a typed result, and keeps each board's calls well under that key's 300 a minute.

Lifecycle. The app restarts a core that died, and the core exits when stdin closes. Bun-only calls sit behind one module, the one a fallback from the signing proof would replace.

## What it was not allowed to do

- No pairing screen, windows, menu rows or notifications: those are their own tasks.
- No board reader: what is read, and when, is the reader task's.
- No board writes. Every board read is a GET; the only other calls, POST and DELETE /v1/pair, belong to the pairing task.
- No use of the board's MCP endpoint, which accepts the same key and offers writes.
- No line on stdout that answers no request, and no event stream.
- No credentials on disk: keys reach the core only in boards.set.
- No reading of the files the cycle CLI keeps in ~/.commitcycle.
- No change to the board or the console: those are tasks on pow/commitcycle.

## How anyone would know it worked

- Every message type has one JSON fixture in core/protocol/fixtures/ and one row in PROTOCOL.md's table. bun test and swift test decode and re-encode every fixture and fail on a field they do not know, and a test fails when the table and the fixtures name different types.
- Tests cover a malformed line, an unknown method, a request id echoed back, a protocol version the core refuses with a clear error, and a request whose work outlasts the time it states, which is answered with a typed timeout rather than left open. A test fails if the core writes a line to stdout that answers no request.
- Against a stub board, each answer maps to a typed result:
- 200, 400, 401, 404 'No such board.', 404 {grant:null} (a normal answer), 426, 429 with cc-rate: limited, and 5xx;
- an HTML or redirect answer, or a 200 without the cc-protocol header, reported as outside the board's perimeter.
A 401 marks the board not paired any more and never deletes its key. A 429 pauses that board for at least 60 seconds. Only GETs are retried, with backoff.
- A test fails if the board client sends any method other than GET to a /v1/<tenant>/<repo>/ path, or any request to /v1/mcp. A CI check fails if any Swift file under app/Sources/, in any target now or later, imports Network or uses URLSession, NSURLConnection or CFNetwork. The app reaches the board only through the core, and opens console pages with NSWorkspace.
- boards.set, and every message that carries a key or a poll token, is marked secret in PROTOCOL.md and is never logged. A test fails if the core's stderr, or its stdout outside a secret message, contains ccm_ or pair_ followed by hex.
- The core exits within one second after stdin closes. The app restarts a core that crashed at most three times a minute, then shows the error. After each restart the app sends boards.set before any other request. All three are tested with a fake core.
- The hand-in records what GET https://dash.commitcycle.com/health answered through the core's client: its JSON fields, or the HTML page or redirect that would mean a perimeter such as Cloudflare Access stands in front. In that case the owner must resolve it before the Studio can read.

## Exceptions

- **2026-12-11 UTC** — at close, 39 changed file(s) are in no zone: .github/workflows/ci.yml, .zones/tasks/CC-2.md, README.md, app/Sources/CCCoreLink/CoreProcess.swift, app/Sources/CCCoreLink/CoreSupervisor.swift and 34 more. Should any be protected? `cycle protect <glob> --zone <id>` if yes, `cycle dismiss <glob>` to stop being asked.
- **2026-12-11 UTC** — at close, Nothing observed this work: 38 changed file(s) and no mutation events at all (.github/workflows/ci.yml, .zones/tasks/CC-2.md, README.md and 35 more). That is what a hand-edited task looks like — but it is also what a task run with the hook switched off looks like, and from here they are the same.

## What changed

> **This file list was reported by the closer, not observed.** No hook ran on the
> machine that closed this task, so nothing independent watched these writes happen —
> `mutations_observed: 0` above means no witness, not no changes. The list is exactly
> what the closer declared, checked against the declared zones and nothing else.

39 file(s), as reported.

- `.github/workflows/ci.yml` (M)
- `.zones/tasks/CC-2.md` (M)
- `README.md` (M)
- `app/Sources/CCCoreLink/CoreProcess.swift` (M)
- `app/Sources/CCCoreLink/CoreSupervisor.swift` (M)
- `app/Sources/CCCoreLink/Messages.swift` (M)
- `app/Sources/CCForMac/CCForMacApp.swift` (M)
- `app/Tests/CCCoreLinkTests/CoreProcessTests.swift` (M)
- `app/Tests/CCCoreLinkTests/CoreSupervisorTests.swift` (M)
- `app/Tests/CCCoreLinkTests/LineFramerTests.swift` (M)
- `app/Tests/CCCoreLinkTests/ProtocolTests.swift` (M)
- `app/scripts/restart-smoke.sh` (M)
- `core/PROTOCOL.md` (M)
- `core/protocol/fixtures/board.check.request.json` (M)
- `core/protocol/fixtures/board.check.result.json` (M)
- `core/protocol/fixtures/boards.set.request.json` (M)
- `core/protocol/fixtures/boards.set.result.json` (M)
- `core/protocol/fixtures/boards.status.request.json` (M)
- `core/protocol/fixtures/boards.status.result.json` (M)
- `core/protocol/fixtures/error.json` (M)
- `core/protocol/fixtures/hello.request.json` (M)
- `core/protocol/fixtures/hello.result.json` (M)
- `core/protocol/fixtures/service.health.request.json` (M)
- `core/protocol/fixtures/service.health.result.json` (M)
- `core/src/board/client.ts` (M)
- `core/src/board/registry.ts` (M)
- `core/src/main.ts` (M)
- `core/src/protocol.ts` (D)
- `core/src/protocol/dispatch.ts` (M)
- `core/src/protocol/messages.ts` (M)
- `core/src/protocol/schema.ts` (M)
- `core/src/runtime/index.ts` (M)
- `core/test/board/client.test.ts` (M)
- `core/test/hello.test.ts` (M)
- `core/test/protocol/health-at-start.test.ts` (M)
- `core/test/protocol/protocol.test.ts` (M)
- `core/test/stub-board.ts` (M)
- `tools/guards/no-network-in-app/check.sh` (M)
- `tools/guards/no-network-in-app/test.sh` (M)

