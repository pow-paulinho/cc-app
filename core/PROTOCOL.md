# The core's protocol

The app and its core speak JSON over the core's stdin and stdout: one object per
line, UTF-8, each line ending in `\n` and only there (a `\r` is JSON's whitespace,
and a last line without its `\n` is read when stdin closes). The app starts the
core, and the core is the app's only link to CC. This file is the protocol's
contract. `core/protocol/fixtures/` holds one example of every message type in the
table below. The tests on both sides decode each fixture and encode it again, and
fail on a field they do not know.

Protocol version: **1**. It changes when any message changes shape.

## The rules

- **Every line the core writes answers a request the app sent.** The core never
  writes anything unasked: no events, no progress, no greeting. The app takes any
  other line on stdout (one that is not JSON, has no id, or has an id the app never
  sent) as something else speaking through the core. It fails every request and ends
  the core.
- **A line that is not a request gets no answer.** That covers a line that is not
  JSON, is not a JSON object, or has no usable `id`. The core writes a short note to
  stderr and goes on.
- **One answer per request, with the request's id.** Answers can come in any order:
  a request that reads the board can be answered after a later `hello`.
- **The app asks again for anything that changes.** Nothing is pushed: a later task
  that shows a board polls the core, which answers from what it holds.
- **Work that takes time ends within the time the request states.** `timeout_ms`
  runs from 100 to 60,000 and defaults to 10,000. When the work outlasts it, the
  answer is the error `timeout`; the request is never left open. The app waits a
  little longer than the time it stated, so the core's typed answer comes first.
- **The core exits when its stdin closes**, within a second. Requests still reading a
  board are aborted and answer nothing, and answers already made are flushed first.
- **Keys reach the core only in `boards.set`**, the first request every core gets: the
  first core and each one started after a crash, before any other request, `hello`
  included. `hello` comes next, and checks the protocol before the app relies on any
  other answer; the app sends nothing else until both are answered. The core holds
  keys in memory only. It reads no file, no environment variable and no keychain, and
  writes nothing to disk.
- **Secret messages are never logged by either side.** The table marks them. The core
  never echoes a key: no answer, error or stderr line carries one.

## Requests and answers

A request:

```json
{"id": 1, "method": "hello", "params": {"protocol": 1}, "timeout_ms": 5000}
```

- `id`: a whole number from 1 to 2^53 − 1 (9007199254740991), which both sides hold
  exactly, or a string without spaces of up to 100 characters. The answer echoes it.
- `method`: one of the methods below.
- `params`: an object, as the method defines it. `hello` and `boards.status` may
  leave it out.
- `timeout_ms`: optional, as above.

No other field is allowed: a request with one is `malformed`.

An answer is `{"id": …, "result": {…}}` or `{"id": …, "error": {"code": …, "message": …}}`.
The message is plain English, fit to show a person.

| Error code | When |
| --- | --- |
| `malformed` | The envelope is wrong: no method, a field the envelope does not have, a bad `timeout_ms`. |
| `unknown_method` | The core does not know the method. |
| `invalid_params` | The params do not fit the method. The message names the first problem. |
| `protocol_mismatch` | `hello` named a protocol this core does not speak: the app and the core come from different builds. |
| `unknown_board` | The core holds no key for the board named. |
| `over_budget` | The core's own budget for the board is spent (60 requests in any minute, retries included). Nothing was sent. |
| `timeout` | The work outlasted `timeout_ms`. |
| `internal` | A bug in the core. |

## Message types

| Type | Direction | Secret | What it is |
| --- | --- | --- | --- |
| `hello.request` | app → core | no | Who are you? `params.protocol` is the app's protocol. |
| `hello.result` | core → app | no | The core's name, version and protocol. |
| `boards.set.request` | app → core | **yes** | Every paired board: `tenant`, `repo`, `base` and machine `key`. It replaces what the core held. |
| `boards.set.result` | core → app | no | The state of each board held, without keys. |
| `boards.status.request` | app → core | no | What does the core know of each board? |
| `boards.status.result` | core → app | no | The state of each board held. |
| `board.check.request` | app → core | no | Read the board once with its key (`GET /v1/<tenant>/<repo>/mode`). |
| `board.check.result` | core → app | no | The board's state after that read. |
| `service.health.request` | app → core | no | Read `GET <base>/health`, which takes no key. |
| `service.health.result` | core → app | no | What the board says of itself, or why it could not be read. |
| `error` | core → app | no | An answer that is an error, for any method. |

### A board's state

`{board, base, status, message?, until?, checked_at?, last_ok_at?}`. `board` is
`tenant/repo`, and the times are ISO 8601 in UTC. `status` is one of:

| Status | Meaning |
| --- | --- |
| `unchecked` | Held, not read yet. |
| `ok` | The last read worked. |
| `not_paired` | The board answered 401: it no longer accepts this key. The core does not call it again until `boards.set` brings another key. The app keeps the key. |
| `wrong_board` | 404 "No such board.": the key is for another board, or the board is gone. |
| `rejected` | The board refused the request as sent (400, or another 4xx with an error). |
| `too_old` | 426: the board no longer speaks this core's protocol. |
| `paused` | 429: the board is rate limited. The core leaves it alone until `until`, at least a minute later. |
| `outside_perimeter` | A redirect, an HTML page, or an answer without the `cc-protocol` header: something stands in front of the board, such as a sign-in. |
| `unreachable` | No answer, or a 5xx, after two retries. |

## How the core calls the board

- Only `GET`: `/v1/<tenant>/<repo>/<path>` with `authorization: Bearer <key>`, and
  `/health` with no key. Never `/v1/mcp`, the board's MCP endpoint, which takes the
  same key and offers writes. A test fails on any other method or path.
- Every call sends `cc-protocol: 1` and follows no redirect.
- A board gets at most 60 calls in any minute, retries included, against the key's
  allowance of 300 a minute that it shares with the board's MCP connector.
- Only GETs are retried: twice, after 250 ms and 1 s, on no answer or a 5xx.
- **`/health` at the start.** The first time `boards.set` brings a board on a service,
  the core reads that service's `GET /health` once, without a key, and `boards.set`
  answers without waiting for it. The read answers nothing itself: a service behind a
  sign-in (a redirect, a web page, or no `cc-protocol` header), one whose
  `min_protocol` is newer than this core's, or one that does not answer marks its
  boards that have not been read yet `outside_perimeter`, `too_old` or `unreachable`,
  with the reason, and `boards.status` shows it. The first two hold for boards added
  there later as well. `service.health` reads `/health` again whenever the app asks.
- `base` is https, in `boards.set` and in `service.health` alike. Plain http is
  accepted only on this machine's loopback, where the tests run a stub board.
