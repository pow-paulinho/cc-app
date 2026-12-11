---
id: CC-2
title: The core: the app's only link to CC, over an inherited pipe
state: In Progress
plan_task: P-1#2
owner: agent
mode: standard
topics: []
branch: task/CC-2-the-core-the-app-s-only-link-to-cc-over-
time_box: null
quality_gate: regression suite
priority: high
created: 2026-12-11
---

# CC-2 · The core: the app's only link to CC, over an inherited pipe

Written from the board over the CommitCycle connector. There is no branch and no
grant on this machine: both come from the gate, and the gate hands them to the CLI.

## Goal

Turn the skeleton into the app's only link to CC.

Protocol. A JSON-lines protocol with request ids, typed errors and a version handshake, written down in core/PROTOCOL.md with one fixture per message type. Every line the core writes answers a request the app sent, as CC-1's CoreProcess requires. Work that takes time is answered when it ends, within a time the request states, and the app asks again for anything that changes. Nothing reaches the app unasked.

Keys. The app hands the core each paired board, with its tenant, repo and key, in boards.set, a secret message, at start and again after every restart. The core keeps them in memory only.

Board client. It sends cc-protocol: 1 and the machine key as a bearer, checks GET /health at start, maps every status the board can return to a typed result, and keeps each board's calls well under that key's 300 a minute.

Lifecycle. The app restarts a core that died, and the core exits when stdin closes. Bun-only calls sit behind one module, the one a fallback from the signing proof would replace.

## Non-goals

- No pairing screen, windows, menu rows or notifications: those are their own tasks.
- No board reader: what is read, and when, is the reader task's.
- No board writes. Every board read is a GET; the only other calls, POST and DELETE /v1/pair, belong to the pairing task.
- No use of the board's MCP endpoint, which accepts the same key and offers writes.
- No line on stdout that answers no request, and no event stream.
- No credentials on disk: keys reach the core only in boards.set.
- No reading of the files the cycle CLI keeps in ~/.commitcycle.
- No change to the board or the console: those are tasks on pow/commitcycle.

## Affected zones

None (unprotected paths).

## Acceptance criteria

- [ ] Every message type has one JSON fixture in core/protocol/fixtures/ and one row in PROTOCOL.md's table. bun test and swift test decode and re-encode every fixture and fail on a field they do not know, and a test fails when the table and the fixtures name different types.
- [ ] Tests cover a malformed line, an unknown method, a request id echoed back, a protocol version the core refuses with a clear error, and a request whose work outlasts the time it states, which is answered with a typed timeout rather than left open. A test fails if the core writes a line to stdout that answers no request.
- [ ] Against a stub board, each answer maps to a typed result:
- 200, 400, 401, 404 'No such board.', 404 {grant:null} (a normal answer), 426, 429 with cc-rate: limited, and 5xx;
- an HTML or redirect answer, or a 200 without the cc-protocol header, reported as outside the board's perimeter.
A 401 marks the board not paired any more and never deletes its key. A 429 pauses that board for at least 60 seconds. Only GETs are retried, with backoff.
- [ ] A test fails if the board client sends any method other than GET to a /v1/<tenant>/<repo>/ path, or any request to /v1/mcp. A CI check fails if any Swift file under app/Sources/, in any target now or later, imports Network or uses URLSession, NSURLConnection or CFNetwork. The app reaches the board only through the core, and opens console pages with NSWorkspace.
- [ ] boards.set, and every message that carries a key or a poll token, is marked secret in PROTOCOL.md and is never logged. A test fails if the core's stderr, or its stdout outside a secret message, contains ccm_ or pair_ followed by hex.
- [ ] The core exits within one second after stdin closes. The app restarts a core that crashed at most three times a minute, then shows the error. After each restart the app sends boards.set before any other request. All three are tested with a fake core.
- [ ] The hand-in records what GET https://dash.commitcycle.com/health answered through the core's client: its JSON fields, or the HTML page or redirect that would mean a perimeter such as Cloudflare Access stands in front. In that case the owner must resolve it before the Studio can read.

---

## History

| When | State | Note |
|---|---|---|
| 2026-12-11 | In Progress | Recorded from the board |

