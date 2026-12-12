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
- **The app asks again for anything that changes.** Nothing is pushed: while a window
  shows boards, the app asks for each board's view every 2 seconds, and the core
  answers from what it holds.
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
| `reader.visible.request` | app → core | no | Whether a window shows boards: `visible`, and `forward` when the window came forward. The core reads boards only while it is true. |
| `reader.visible.result` | core → app | no | `visible`, as the core now holds it. |
| `board.view.request` | app → core | no | A board's view. `revision`, when given, is the one the app holds. |
| `board.view.result` | core → app | no | The board's `revision` and its `view`, or only `unchanged: true` when the app holds that revision. |
| `board.refresh.request` | app → core | no | Read a board now: ⌘R, or Retry. |
| `board.refresh.result` | core → app | no | What the core did, as `outcome`. |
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

## The board reader

While the app says a window shows boards, the core reads each board it holds and
keeps what it read, in memory only, as the board's view. Nothing it reads is written
to disk or to its log: per full read, stderr gets one line with the board, the number
of tasks, the bytes and the milliseconds (`read pow/cc-app: 1500 tasks, 812345 bytes,
312 ms`), or what stopped the read instead of the number of tasks.

- **`reader.visible`** states a fact only the app knows. `{"visible": true}` when a
  window that shows boards opens, and again at any time: the app repeats it before
  each round of its poll, so a core started after a crash learns it.
  `{"visible": true, "forward": true}` when that window comes forward.
  `{"visible": false}` when no window shows boards: every read under way is aborted,
  with any retry the client was waiting to send, and nothing is read until it is true
  again. `forward` is true only with `visible`.
- **A full read** is `GET tasks`, then `GET access-requests?state=pending`. It happens
  when the window opens, every 60 seconds while it stays open, when the window comes
  forward, and on `board.refresh`; but a full read of one board never starts within 20
  seconds of the previous one's start, whatever asks for it. A window that opens or
  comes forward within those 20 seconds reads nothing more.
- **Zones and plans**: `GET zones` and `GET plans` ride with a full read every 5
  minutes, and with a full read that `board.refresh` asked for, before it or while it
  read the lists, once they are older than 60 seconds.
- **Grants**: `GET tasks/<id>/grant` for each task In Progress, the ones the view lists
  first: after the first read, then again when the task's `updated_at` changes, when
  its grant expires, or 10 minutes after the last read of it, whichever comes first.
  A task keeps the last read of its grant while it stays In Progress, listed or not. At
  most 10 grant reads in any minute per board, a board that `boards.set` dropped, paired
  again or moved within that minute included, and only while the board's last full
  read worked. A task whose id is not a plain path segment, or is shaped like a key, has
  its grant shown as `unread`: it is never read.
- **Under 20 requests a minute.** Those reads need at most 18 requests to one board in
  any minute: three full reads, zones, plans and ten grants. The reader sends a board
  nothing more once the board has had 19 from this Mac in the last minute, retries,
  `board.check` and an earlier key's requests included: the read waits, and a retry
  that would pass 19 is not sent.
- **Ten seconds a try.** A try of any of these reads with no whole answer within 10
  seconds counts as no answer: it is tried again, and after the third the read is
  `unreachable`, as after a 5xx. No request can hold up a board's other reads.
- **The Mac's clock moves no read.** Every interval here, and a pause's minute, runs on
  a clock that only moves forward. The times a view shows follow the Mac's clock.
- **No other reads.** Never `export`, `files`, `audit`, `related`, a task's events or its
  dossier.
- **When a read fails**, the full read stops there, the board's status is what the
  client found, as for `board.check`, and the view keeps the lists of the last good
  read. A board `not_paired` is not read again until `boards.set` brings another key:
  the core never drops a key, and the app keeps it in its Keychain. A board `paused` is
  read again at `until`. Any other is read again at the next full read. A list the
  core cannot read (an answer of another shape, or a 404 for the route) is `rejected`.
- **`boards.set`** that drops a board aborts its reads and drops its view. One that
  changes a board's key aborts the reads with the old key, and reads with the new one
  as soon as the 20 seconds allow; the view stays until then, unless the base changed.

## A board's view

`board.view` answers `{board, revision, view}`, or `{board, revision, unchanged: true}`
when the request's `revision` is the board's current one. A board the core does not
hold is `unknown_board`. The revision is the first 16 hex digits of the SHA-256 of the
view's JSON, as the core writes it: it changes when the view changes, and only then,
across restarts of the core too.

The view is `{board, status, message?, until?, last_ok_at?, counts?, in_progress?,
in_review?, todo?, requests?, zones?, plans?}`. `board` is `tenant/repo`, and no other
name. `status` is one of a board's statuses above, or `updating` while a full read is
under way, when `message` and `until` are left out. `last_ok_at` is when the last full
read that worked ended: how old the lists are. Each list appears once it has been read,
and keeps what the last good read found whatever the status. A list is
`{rows, left_out}`: at most so many rows, and how many it left out.

| List | Rows | Each row | Order |
| --- | --- | --- | --- |
| Counts, `counts` | | The number of tasks in each state: `triage`, `todo`, `in_progress`, `in_review`, `done`, `canceled`. | |
| In Progress, `in_progress` | 30 | `id`, `title`, `plan_id?`, `plan_item?`, `grant` | Most recently updated first. |
| In Review, `in_review` | 30 | `id`, `title`, `updated_at?` | Most recently updated first. |
| Todo, `todo` | 30 | `id`, `title`, `priority`, `created_at?` | `urgent` to `none`, then oldest first. |
| Access requests, `requests` | 20 | Each pending access request: `id`, `task_id`, `task_title?`, `task_non_goals?`, `zone_id`, `zone_name?`, `mode`, `reason`, `alternative`, `requested_by`, `created_at?` | Newest first. |
| Zones, `zones` | 30 | `id`, `name`, `risk`, `owner`, `default_policy`, `path_count` | By id. |
| Plans, `plans` | 20 | `id`, `title`, `state`, `counts` (the board's eleven), `current_phase?` | Active, draft, closed; then by id. |

A grant is `{"state": "unread"}` until it has been read, `{"state": "none"}` when the
task holds none, or `{"state": "granted", "expires"?, "zones"}`, whose `zones` list
holds at most 4 rows `{id, mode, expires?}`, soonest to expire first. An expiry in the
past is shown as it is: the app compares it with its own clock.

Text is cut to a length in UTF-16 code units, ellipsis included: ids 40; titles and
the current phase 120; non-goals, reasons and alternatives 300; `requested_by` and
`owner` 100; a zone's name 60; `message` 500. Text that was cut ends with `…`. Every run
of whitespace and control characters is one space, except in non-goals, reasons and
alternatives, which keep their line breaks and tabs. A lone surrogate becomes U+FFFD,
and anything shaped like a key is redacted: `ccm_` wherever it starts, even inside a
word, and `pair_` where a word starts. A task id is redacted the same way, wherever it
appears. Times are ISO 8601 in UTC, and left out when
the board's is not a time. A priority, risk or policy the core does not know reads as
`none`, `high` and `deny`; a request or a grant's zone whose mode is neither `read` nor
`write`, and a plan of another state, is left out.

So no character takes more than 3 bytes of JSON, and the largest `board.view` answer,
every list full and every text at its length in three-byte characters, is 210,675
bytes: under 256 KiB, a quarter of the app's 1 MiB line. A test builds it.

`board.refresh` answers `{board, outcome}`:

| Outcome | Meaning |
| --- | --- |
| Reading: `reading` | A full read started, or one is under way. |
| Too soon: `too_soon` | The board's last full read started within 20 seconds: nothing more is read. |
| Paused: `paused` | The board is paused until the `until` of its view. |
| Not paired: `not_paired` | The board no longer accepts the key: it is read again once `boards.set` brings another. |
| Hidden: `hidden` | No window shows boards: nothing is read. |
