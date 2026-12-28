# The core's protocol

The app and its core speak JSON over the core's stdin and stdout: one object per
line, UTF-8, each line ending in `\n` and only there (a `\r` is JSON's whitespace,
and a last line without its `\n` is read when stdin closes). The app starts the
core, and the core is the app's only link to CC. This file is the protocol's
contract. `core/protocol/fixtures/` holds one example of every message type in the
table below. The tests on both sides decode each fixture and encode it again, and
fail on a field they do not know. `core/protocol/fixtures/page.view/` holds more answers of
`page.view`, one for each page whose shape the one above does not show: a plan (CC-30),
and the zone map, its owners and the board's settings (CC-34); and
`core/protocol/fixtures/pages/` examples of the audit trail's and the files' places and
pages, and of `page.more` (CC-33). The tests on both sides read these too.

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
- **Keys reach the core in `boards.set`**, the first request every core gets: the
  first core and each one started after a crash, before any other request, `hello`
  included. `hello` comes next, and checks the protocol before the app relies on any
  other answer; the app sends nothing else until both are answered. Two other messages
  carry a key: `pair.revoke`, which hands the core a key to revoke, and the `pair.wait`
  answer that ends a pairing, which hands the app the key the board made (see
  "Pairing"). The core holds keys and poll tokens in memory only. It reads no keychain, no
  environment variable but `HOME`, `TMPDIR`, the locale and `SSH_AUTH_SOCK`, which it hands
  to git's fetch for a session's start (CC-60) and to `/usr/bin/ssh` for the hosts the
  person names (CC-64), and to no other program; and no file but a checkout's
  `.zones/board.json`, and it writes nothing to disk but the hooks' socket, in a 0700 folder
  of this Mac user's own (see "This Mac's sessions"): not even the board's export, which the
  app writes where the person chooses (see "The board's export"). Of the programs it starts,
  only those of a session's start the person confirmed write anything: git, what its fetch
  brings into the checkout and the worktree it cuts beside it, and cycle, what `cycle start`
  writes there (see "Starting a session", CC-60).
  For a Codex session's start (CC-65) the core writes nothing under Codex's home either: what
  the session needs goes on codex's command line (see "A Codex session").
- **Secret messages are never logged by either side.** The table marks them. The core
  never echoes a key it was handed: no answer, error or stderr line carries one. The one
  answer that carries a key is the `pair.wait` answer that hands over a new one. No
  answer carries a poll token; the one request that does is `pair.ticket`, with the
  invite ticket the person pasted, which is one (see "Pairing with an invite ticket").
- **A person's session is a secret like a key** (CC-37). It reaches the core in
  `session.set`, as keys reach it in `boards.set`, and the one answer that carries one is
  `auth.verify`'s, which hands the app the session the board made. The core holds it in
  memory only, and no other message, no error and no stderr line carries it (see
  "Signing in").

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
| `unknown_pairing` | The core holds no pairing of that id: its outcome was answered already, or the core started again since. |
| `unknown_page` | The core holds no page of that id: it was closed, a window closing closed it, or the core started again since. The app opens it again. |
| `over_budget` | The core's own budget for the board is spent (60 requests in any minute, retries included). Nothing was sent. |
| `unknown_export` | The core holds no export of that id, or no such part of it: it was closed, a newer one replaced it, ten minutes passed, or the core started again since. The app starts the export again. |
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
| `reader.follow.request` | app → core | no | Whether the core keeps boards current while no window shows them, as the menu needs: `follow`. |
| `reader.follow.result` | core → app | no | `follow`, as the core now holds it. |
| `board.view.request` | app → core | no | A board's view. `revision`, when given, is the one the app holds; `in_progress_rows` and `in_review_rows`, each when given, how many tasks the list In Progress and the list In Review hold, 30 to 150. |
| `board.view.result` | core → app | no | The board's `revision` and its `view`, or only `unchanged: true` when the app holds that revision. |
| `board.refresh.request` | app → core | no | Read a board now: ⌘R, or Retry. |
| `board.refresh.result` | core → app | no | What the core did, as `outcome`. |
| `sessions.view.request` | app → core | no | This Mac's Claude Code sessions. `claude`, when given, is the absolute path of the claude the app names, which the core runs as `claude agents --json`; `revision`, when given, is the one the app holds. |
| `sessions.view.result` | core → app | no | The sessions' `revision` and `view`, or only `unchanged: true` when the app holds that revision. |
| `checkout.check.request` | app → core | no | Whether a folder the person chose, its absolute `path`, is the top folder of a checkout of `board` on this Mac (CC-57). |
| `checkout.check.result` | core → app | no | `ok`, with the `checkout`, its top folder as git names it; `refused`, with the `reason`, the checkout's `top` folder when the folder is inside one, and the board its `.zones/board.json` `names` when it names another; or `failed`, with the `message`. |
| `session.start.request` | app → core | no | Start a scoped task's session through the gate (CC-60), a write the person confirmed behind Touch ID or the Mac's password: the `board`, the `task`, the board's `checkout` on this Mac, and the absolute paths of the `claude` and the `cycle` the app names; `skip_fetch: true` starts from the origin/main the checkout already has, confirmed again after a fetch failed; `again: true` starts claude again in the worktree the core cut, and runs nothing else. |
| `session.start.result` | core → app | no | `started`, with the `worktree`, herdr-core's `terminal`, and the `branch` and cycle's `printed` words when there are some; `refused`, with the `step` it stopped at, the `reason` when the core refused it before anything ran, the core's `message`, the `worktree` and the program's `printed` words; or `failed`, the same without `reason`, and after a failed fetch the checkout's `origin_main`. |
| `worktree.find.request` | app → core | no | The worktree of a board's `checkout` on this Mac that has a task's `branch` checked out (CC-62). |
| `worktree.find.result` | core → app | no | `found`, with the `worktree`, its top folder as git names it; `not_found`, with the `reason`, the `worktree` git lists when it has one, and the board it `names` when it names another; or `failed`, with the `message`. |
| `cycle.run.request` | app → core | no | Set a close, a send-back or a hand-in a person confirmed going as cycle, by the `cycle` the app names, in the task's `worktree`, found again in the board's `checkout` for its `branch`: the `action` and its `fields`, as a move of `board.write` carries them (CC-62, CC-83). |
| `cycle.run.result` | core → app | no | `running`, with the `run` it is; or `failed`, `ran: false`, with the `message`: cycle was not set going. |
| `cycle.wait.request` | app → core | no | How a `run` of cycle ended, within `timeout_ms` (CC-62). |
| `cycle.wait.result` | core → app | no | How cycle ended: `done` or `refused`, with its `exit`, each with the `stdout` and `stderr` it printed, whole, and `cut` when it printed more than an answer carries; `failed`, with the `message`, whether it `ran`, and what it printed when it did; or `unknown`, for a run this core does not hold. |
| `terminal.attach.request` | app → core | no | The attach the app's terminal view runs to show a session's herdr-core `terminal` in the session place (CC-61). |
| `terminal.attach.result` | core → app | no | `ok`, with the `program`, its whole `argv`, the `cwd` and the `env` the core builds whole, and the terminal's `cols` and `rows`; or `refused`, with the `reason`. The core runs none of it. |
| `page.open.request` | app → core | no | Open a page of a `board`: its `place`, a task or a plan by `id`, or the board's `requests`, `zones`, `plans`, `owners` or `settings`; its `audit` trail, its recently changed `files`, or one `file`'s history; or its `github` page. |
| `page.open.result` | core → app | no | The core's name for the `page`. |
| `page.view.request` | app → core | no | What a page holds. `revision`, when given, is the one the app holds; `list_page`, the page of its list (CC-72). |
| `page.view.result` | core → app | no | The page's `revision` and its `view`, or only `unchanged: true` when the app holds that revision. |
| `page.close.request` | app → core | no | Let go of a page. |
| `page.close.result` | core → app | no | `closed`: whether the core held the page. |
| `page.more.request` | app → core | no | Read more of a task's page: the next older page of its history, or with `part: "audits"` the records a Done task's close wrote. CC-73: or show its newest events again (`newest`), or the page of a list that holds row `from` (`files`, `related`, `overlaps`, or a file's `tasks`). |
| `page.more.result` | core → app | no | What the core did, as `outcome`: `reading`, `none`, `full` or `shown`. |
| `pair.start.request` | app → core | no | Ask the board at `base` for a code (`POST /v1/pair`), with this Mac's `label`. |
| `pair.start.result` | core → app | no | `waiting`, with the core's name for the `pairing`, the `code` as the board wrote it and when it `expires_at`; or `failed`, with the `message`. |
| `pair.wait.request` | app → core | no | Wait for a pairing to end, within `timeout_ms`. |
| `pair.wait.result` | core → app | **yes** | How it ended: `paired`, with the board's `tenant` and `repo` and the machine `key`; `gone`, `lost` (`unconfirmed` when the board never said so) or `failed`, with the `message`; or `canceled`. |
| `pair.cancel.request` | app → core | no | Stop waiting on a pairing. |
| `pair.cancel.result` | core → app | no | `canceled`: whether it ended canceled, rather than another way that `pair.wait` answers. |
| `pair.revoke.request` | app → core | **yes** | Revoke a machine `key` at `base` (`DELETE /v1/pair`). |
| `pair.revoke.result` | core → app | no | `revoked`, with the board's `tenant` and `repo`; or `not_held` (a 401) or `failed`, with the `message`. |
| `find.request` | app → core | no | Find tasks, zones and plans on every board the core holds a key for, in what the reader holds: `query`, and `limit`, 1 to 50, when given. |
| `find.result` | core → app | no | The `matches`, best first, at most 50, how many it `left_out`, every board the core holds a key for, `paired`, those it could not search, `unread`, and those it searched in a read its later reads failed to replace, `stale`, each with its `status`. |
| `board.list.request` | app → core | no | A board's lists, from what the reader holds of it: `filters`, when given, narrow them, and `pages` name each column's page (CC-72). `revision`, when given, is the one the app holds. |
| `board.list.result` | core → app | no | The lists' `revision` and the `list`, a page of every column's rows and the counts with the filters applied, or only `unchanged: true` when the app holds that revision. |
| `gate.readiness.request` | app → core | no | How near a task is to the gate with the answers a person is typing in its scope form: the `board`, the `task` and its `answers` (CC-85). See "How near a task is to the gate". |
| `gate.readiness.result` | core → app | no | The `readiness` the board's own rules give those answers: the spec's `score` of 5, what the `spec` lacks and, once it is complete, the `zones` the gate would refuse it for, each in the gate's words, what the core has `unread` to tell, and whether it is `ready`. |
| `board.write.request` | app → core | no | Send a board one write a person confirmed in the app: the `board`, an `action` from the closed list and its typed `fields`, never a method or a path (see "Writes"). |
| `board.write.result` | core → app | no | How it ended: `done`, with the name the board `recorded_by` when it said one, what a task's write made (CC-38) or a plan's write (CC-39), and a `note`, what the board said beside it (CC-41); `refused`, with the board's `http` status and its own `message`, whole, and its `failures` field by field when it gave them; or `failed`, with the `message` and whether it was `sent`. A move of a task's `done` says more (see "Moving a task"). |
| `pair.ticket.request` | app → core | **yes** | Collect the key of an invite `ticket` the console made, at `base` (`GET /v1/pair/<ticket>`). |
| `pair.ticket.result` | core → app | no | `waiting`, with the core's name for the `pairing`, which `pair.wait` and `pair.cancel` take as a code's; or `failed`, with the `message`. |
| `export.start.request` | app → core | no | Read a `board`'s export (`GET /v1/<tenant>/<repo>/export`). |
| `export.start.result` | core → app | no | `ready`, with the core's name for the `export`, the `filename` the board gives it, its `bytes` in UTF-8 and how many `parts` it comes in; or `failed`, with the `message`. |
| `export.part.request` | app → core | no | One `part` of an `export`, from 0. |
| `export.part.result` | core → app | no | The part's `text`, at most 131,072 UTF-16 code units. |
| `export.close.request` | app → core | no | Let go of an export. |
| `export.close.result` | core → app | no | `closed`: whether the core held the export. |
| `auth.code.request` | app → core | no | Ask the service at `base` to mail a sign-in code to `email` (`POST /v1/auth/request-code`). See "Signing in". |
| `auth.code.result` | core → app | no | `sent`, with the address the mail comes `from` when the board names it; `refused`, with the board's `http` status and its `message`; or `failed`, with the `message`. |
| `auth.verify.request` | app → core | no | Trade the six-digit `code` mailed to `email` for a session at `base`, labelled `mac` (`POST /v1/auth/verify`). |
| `auth.verify.result` | core → app | **yes** | `signed_in`, with the session's `token`, the `email` the board signed in and the `organizations` the person belongs to, each with their `role`; `refused` or `failed`, as above. |
| `session.set.request` | app → core | **yes** | The person's sessions the app holds, one for a service at most: `base` and `token`. It replaces what the core held. |
| `session.set.result` | core → app | no | The services the core now holds a session for, by `base`, without tokens. |
| `session.list.request` | app → core | no | The signed-in person's sessions at `base` (`GET /v1/auth/sessions`). |
| `session.list.result` | core → app | no | `listed`, with the `sessions`, this Mac's marked `current`; `signed_out`, when the core holds no session for the service or the board no longer takes it; `refused` or `failed`, as above. |
| `session.revoke.request` | app → core | no | End another of the person's sessions at `base`, by its `session` id (`DELETE /v1/auth/sessions/<id>`). |
| `session.revoke.result` | core → app | no | `revoked`; `signed_out`, `refused` or `failed`, as above. |
| `auth.logout.request` | app → core | no | Sign this Mac out at `base`: the core forgets the session and asks the board to end it (`POST /v1/auth/logout`). |
| `auth.logout.result` | core → app | no | `signed_out`; or `failed`, with the `message`, when the board may not have ended the session. The core forgot it either way. |
| `board.preview.request` | app → core | no | What a change to a plan would do: the `board`, `plan.change` or `plan.change.person`, and the change's `fields`. The board writes nothing for it (see "Plans"). |
| `board.preview.result` | core → app | no | `preview`, with the plan's `rev`, the `changes` it makes and the tasks it touches, `impact`, each with the board's choices; `unchanged`; `refused`, with the board's `http` and `message`; or `failed`, with the `message` and whether it was `sent`. |
| `plan.body.request` | app → core | no | A plan's body whole, for a person to change: the `board` and the `plan`. |
| `plan.body.result` | core → app | no | `content`, with the plan's `rev`, `state`, `title` and `body`, every text as the board holds it; or `not_found`, `unreachable`, `not_paired` or `refused`, with the `message`. |
| `board.mint.request` | app → core | no | Make a credential for a board, with a person's session, once a person confirmed it: an invite ticket, `pair.invite`, or a connector, `pair.connector`, with its `label` (see "An owner's administration"). |
| `board.mint.result` | core → app | **yes** | How it ended: `done`, with the `ticket` and when it `expires_at`, or the connector's `url`, which carries a machine key, and its `machine`, the id the machines list gives it, which is not secret (CC-82); `refused` or `failed`, as `board.write` answers. |
| `admin.read.request` | app → core | no | Read one of a board's `list`s with a person's session: its organization's `members`, the `machines` paired with it, or its plan, `entitlement` (CC-42). |
| `admin.read.result` | core → app | no | `read`, with the `members` and the `seats`, the `machines`, or the `entitlement`; `signed_out`, with the `message`, when no person is signed in; `refused`, with the board's `http` status and its words; or `failed`, with the `message`. |
| `setup.read.request` | app → core | no | What a setup wrote into a board's repository, as the board renders it: the `board`, read with this Mac's key (CC-82). See "The guided setup". |
| `setup.read.result` | core → app | no | `read`, with the `zones` the board's map holds and the `files` a setup wrote, each its `path` and `content`, and `cut` when it was longer, none while the map holds no zone; or `not_found`, `unreachable`, `not_paired` or `refused`, with the `message`. |
| `hosts.view.request` | app → core | no | The sessions on the SSH `hosts` the person named, each an alias or a host's name, ten at most (CC-64); `revision`, when given, is the one the app holds. See "Sessions on an SSH machine". |
| `hosts.view.result` | core → app | no | The hosts' `revision` and `view`, or only `unchanged: true` when the app holds that revision. |
| `find.board.request` | app → core | no | CC-73: search the `boards` the person chose for their words, `query`, with each board's own search, because the person chose to. |
| `find.board.result` | core → app | no | Each board's `results`: what its search `found`, best first, at most 10, and whether it searched by `meaning`; or why it `failed`, in the board's words. |
| `account.read.request` | app → core | no | Who the person signed in at `base` is, with their session: `GET /v1/me`, at most once in 30 seconds (CC-75). See "Who you are, and a new project or repository". |
| `account.read.result` | core → app | no | `read`, with the person's `email`, their `projects`, each with its `id`, `name`, their `role` and its `repos`, and when it was `read_at`; `signed_out`, with the `message`; `refused`, with the board's `http` status and its words; or `failed`, with the `message`. |
| `account.write.request` | app → core | no | One write a person confirmed, as the person signed in at `base`, with their session: `project.create`, with the project's `name`, or `project.repo`, with the `project` and the repository's name, `repo` (CC-75). |
| `account.write.result` | core → app | no | `done`, with the `project` made or the `repo` added; `refused`, with the board's `http` status, its words and its `failures`, field by field; or `failed`, with `sent` and the `message`. |
| `task.spec.request` | app → core | no | A task's spec whole, for a person to change (CC-74): the `board` and the `task`. See "The ask after the gate, a person's cancel, and a task's spec whole". |
| `task.spec.result` | core → app | no | `content`, with the task's `state`, `mode` and `priority`, each field of its spec the core could answer whole, as the board holds it, and the `cut`, the fields it left out; or `not_found`, `unreachable`, `not_paired` or `refused`, with the `message`. |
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

- `GET`: `/v1/<tenant>/<repo>/<path>` with `authorization: Bearer <key>`, and
  `/health` with no key. Never `/v1/mcp`, the board's MCP endpoint, which takes the
  same key and offers writes. A test fails on any other method or path. The only other
  requests are pairing's three, `POST /v1/pair`, `GET /v1/pair/<poll token>` and
  `DELETE /v1/pair`, which a module of their own sends (see "Pairing"), and their own
  test holds the pairing tests to them. An invite ticket is collected with the same
  `GET /v1/pair/<poll token>`; the core never sends `POST /v1/pair/invite`, which makes
  one: only a person in the console does. The writes of the closed list in "Writes" are
  sent by a module of their own too, each once for one `board.write`, and the tests hold
  them to that list. The readers send only `GET`, and their tests hold them to it.
  And signing in's five, under `/v1/auth/` and nowhere else, which a module of their own
  sends with a person's session instead of a key (see "Signing in"). And, with the same
  session, `GET /v1/me`, `POST /v1/projects` and `POST /v1/projects/<project>/repos`, which
  a module of their own sends too (see "Who you are, and a new project or repository").
- Every call sends `cc-protocol: 1` and follows no redirect.
- A board gets at most 60 calls in any minute, retries included, against the key's
  allowance of 300 a minute that it shares with the board's MCP connector.
- Only reads of a board and of `/health` are retried: twice, after 250 ms and 1 s, on
  no answer or a 5xx. Pairing's `POST` and `DELETE` never are, and neither is a write.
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
keeps what it read, in memory only, as the board's view; while the app asks it to
follow, it keeps that view current with no window too, from the board's events feed
(below). There is one reader and one view per board: the window, the menu and anything
else the app shows read the same one. Nothing it reads is written to disk or to its
log: per full read, stderr gets one line with the board, the number of tasks, the bytes
and the milliseconds (`read pow/cc-app: 1500 tasks, 812345 bytes, 312 ms`), or what
stopped the read instead of the number of tasks; per refresh from the feed that found
board events or failed, one line with the board, the number of events or what stopped
it, the pages, the bytes and the milliseconds (`events pow/cc-app: 2 board events, 1
pages, 41234 bytes, 12 ms`).

- **`reader.visible`** states a fact only the app knows. `{"visible": true}` when a
  window that shows boards opens, and again at any time: the app repeats it before
  each round of its poll, so a core started after a crash learns it.
  `{"visible": true, "forward": true}` when that window comes forward.
  `{"visible": false}` when no window shows boards: every read under way is aborted,
  with any retry the client was waiting to send, and nothing is read until it is true
  again, unless the core follows. `forward` is true only with `visible`.
- **`reader.follow`** says whether the core keeps boards current while no window shows
  them, as the menu needs. `{"follow": true}` while the app shows boards in its menu:
  the app repeats it before each round of its poll, as `reader.visible`. It changes
  nothing while a window shows boards; once none does, the core follows each board's
  events feed as below. `{"follow": false}` with no window stops every read.
- **A full read** is `GET tasks`, then `GET access-requests?state=pending`. It happens
  when the window opens, every 60 seconds while it stays open, when the window comes
  forward, and on `board.refresh`; but a full read of one board never starts within 20
  seconds of the previous one's start, whatever asks for it. A window that opens or
  comes forward within those 20 seconds reads nothing more.
- **Zones and plans**: `GET zones` and `GET plans` ride with a full read every 5
  minutes, and with a full read that `board.refresh` asked for, before it or while it
  read the lists, once they are older than 60 seconds.
- **Task facts** (CC-35): `GET task-facts`, every pull request and every record of the
  board, for the console's card flags (below, "A board's view"), rides
  the same slower schedule, with a full read that reads neither zones nor plans: every 5
  minutes, or once older than 60 seconds on `board.refresh`. So no full read sends more
  than four requests, and the first, which reads zones and plans, leaves the task facts to
  the next. It is read while following too, as the menu shows the signals. Its answer is
  kept as six facts a task, and nothing else of it: how many pull requests, whether
  GitHub said each merged, whether the closing gate refused a merge, whether the task
  has been in review with no pull request, how many of its pull requests are open or
  drafts, and the state its `.md` record last said, cut to 40 code units (CC-72). One
  answer covers every task of the board, so the flags of every task the Board page lists,
  a page at a time, cost no request of their own: CC-72 reads nothing more than CC-35 did.
  A read of it that fails fails nothing else: the
  board's status stays what the full read found, the signals of the last good answer stay,
  and it is asked again when next due.
- **Grants**: `GET tasks/<id>/grant` for each task In Progress, the ones the view lists
  first: after the first read, then again when the task's `updated_at` changes, when
  its grant expires, or 10 minutes after the last read of it, whichever comes first.
  A task keeps the last read of its grant while it stays In Progress, listed or not. At
  most 10 grant reads in any minute per board, a board that `boards.set` dropped, paired
  again or moved within that minute included, and only while the board's last full
  read worked. A task whose id is not a plain path segment, or is shaped like a key, has
  its grant shown as `unread`: it is never read.
- **Under 20 requests a minute.** Those reads need at most 19 requests to one board in
  any minute: three full reads, zones, plans, the task facts and ten grants. The reader sends a board
  nothing more once the board has had 19 from this Mac in the last minute, retries,
  `board.check`, the app's pages and an earlier key's requests included: the read waits,
  and a retry that would pass 19 is not sent. A page's reads stop at 19 too, and leave
  the reads the reader's schedule plans their room (see "Pages").
- **Ten seconds a try.** A try of any of these reads with no whole answer within 10
  seconds counts as no answer: it is tried again, and after the third the read is
  `unreachable`, as after a 5xx. No request can hold up a board's other reads.
- **The Mac's clock moves no read.** Every interval here, and a pause's minute, runs on
  a clock that only moves forward. The times a view shows follow the Mac's clock.
- **No other reads.** The reader never reads `export`, `files`, `audit`, `related`, a
  task's events or its dossier. The board's events feed is read only while following,
  below. A page the app opens reads a task's dossier, files and newest events, its
  related tasks once, its mentions (CC-42), a plan, every access request, the zones' owners, the board's
  settings, and the GitHub page and the proof queue (see "Pages"), and the audit trail,
  the recently changed files, a file's history, a task's older events and its audit
  records (see "The audit trail and the files' history"); the export is read only when
  the person asks for it (see "The board's export"), and what a setup wrote, `GET setup`, only
  when the app asks for it with `setup.read` (see "The guided setup"); nothing else does.
- **When a read fails**, the full read stops there, the board's status is what the
  client found, as for `board.check`, and the view keeps the lists of the last good
  read. A board `not_paired` is not read again until `boards.set` brings another key:
  the core never drops a key, and the app keeps it in its Keychain. A board `paused` is
  read again at `until`. Any other is read again at the next full read. A list the
  core cannot read (an answer of another shape, or a 404 for the route) is `rejected`.
- **`boards.set`** that drops a board aborts its reads and drops its view. One that
  changes a board's key aborts the reads with the old key, and reads with the new one
  as soon as the 20 seconds allow; the view stays until then, unless the base changed.

### Following the events feed

While the core follows and no window shows boards, each board is read like this. Its
counts, its pending requests and its lists In Progress, In Review and Todo stay as
current as a window's reads keep them, for a few requests a minute however busy the
board's feed is.

- **A full read** (`GET tasks`, then `GET access-requests?state=pending`, without zones
  or plans, which the menu does not show) when no full read of the board has worked
  yet, and as a safety net every 15 minutes after the last that worked: an intake or a
  patch changes a task and writes no event. One that fails is tried again 30 seconds
  after it started. A window's full reads count: one that closes within 15 minutes of
  its last full read goes on from it.
- **The feed every 30 seconds** after the last full read or refresh started, from two
  places in it, in one reader with one set of rows seen. **The head**: `GET
  events?since=<head>` (the board's `apps/api/src/routes/board-reads.ts`), then each
  `next_since` it answers, up to 4 pages a refresh. **The trail**: one page, `GET
  events?since=<trail>`. `since` is inclusive, and each `since` the core sends is a
  position below, or a `next_since` exactly as the board wrote it, percent-encoded and
  nothing else; a row read before, by either, the one the inclusive `since` repeats
  among them, is dropped.
- **Only the board's own events count**: `transition`, `gate_passed`, `close`,
  `canceled`, `access_requested`, `access_approved` and `access_denied`, the types the
  board refuses to take from a machine. A refresh that finds new ones reads, each at
  most once: `GET tasks/<id>` for each task they name, replaced in the view or taken out
  on a 404; `GET access-requests?state=pending` after any `access_*`; and `GET
  tasks/<id>/grant` for a task a `gate_passed` or an `access_approved` names, while it
  is In Progress. Every other row is a machine's hook log, mirrored with the time the
  machine gave it, perhaps hours ahead: it is never read for what it says. Of the rows,
  the core keeps the board's own events it acted on, from the earlier of the two
  positions on, and nothing else.
- **A read the events call for is owed until it works.** The core keeps, in memory, the
  reads its refreshes owe each board: tasks, the pending list, grants. A refresh adds
  what its new rows call for and tries every read owed that is due, once each. One that
  works is done; one that fails stays owed. A read is first sent with the client's
  retries; owed, it is tried again with one try and no retries. One the board keeps
  failing on waits twice as long after each failure: the next refresh, then 1, 2, 4 and
  8 minutes, and at most the safety net's 15. A full read that works pays every task and
  the pending list owed, as it read them all, so one named again later is read afresh;
  the grants owed stay, with their waits, as it reads none. A grant is owed only while its
  task is In Progress.
- **What a failed owed read says.** When the board answered it, with a 5xx after the
  retries or an answer the core cannot read, that one thing failed: the other reads go
  on, and the status stays what the feed found. The core logs it when it first fails and
  each time its wait grows, not at every refresh: the read, how many times in a row it
  failed and when it is tried next, never what the board answered (`owed pow/cc-app:
  tasks/CC-1 failed (unreachable), 3 in a row; read again in 2 min`). A read counts as
  answered when any of its tries met an answer: a 503 and then two tries that met none is
  still that one thing's failure. When it says the board as a whole cannot be read now
  (no answer at all, `not_paired`, a pause, `too_old`, `wrong_board`,
  `outside_perimeter`), the status says so, and the other reads owed wait for the next
  refresh, as does this one.
- **A refresh keeps what it read once its reads are owed.** The rows it found, and where
  the head and the trail move, are kept at its end, whether or not the reads they called
  for worked: those that did not are owed. A refresh whose feed reads fail, or that is
  stopped part-way (following turned off, a new key), keeps nothing: both positions, the
  rows seen and the reads owed stay as they were, and the next refresh reads the same
  rows again. The board is `unreachable` when the feed, a full read, or an owed read that
  met no answer at all could not reach it; not because one thing on it fails while the
  rest answers.
- **The board's clock** is the latest of its `Date` header and the times it wrote on its
  own events, tasks and requests, each against the core's own clock when the answer
  that brought it arrived.
- **The head** starts, at each full read, at the board's clock as of the `GET tasks`
  answer less 60 seconds: that answer holds everything the board wrote before it, so
  nothing behind it is paged through, however long the board was quiet. That `since` is
  a time the core writes, not one the board wrote, in the board's own form, which the
  board compares as text; so is the trail's. A refresh moves it to the newest `t` it
  read, exactly as the board wrote it, that is in the board's own form
  (`2026-12-11T18:00:00.000Z`) and that the board's clock puts more than 60 seconds in
  the past. So a machine's row dated ahead never moves it past an event the
  board writes later, and an event the board writes within 60 seconds of the time it
  carries is read at the next refresh.
- **The trail** starts, at each full read, 15 minutes before the board's clock as of
  the same answer, and moves as the head does, but only to a time 15 minutes in the past.
  Neither position goes back. The board's own writes can land long after the time they
  carry: its scheduled work and its queue consumer date what they write when their run
  begins, after calls to GitHub, up to about 15 minutes before it lands
  (`apps/api/src/autopilot.ts` `pauseExpired`, `worker.ts`). The trail reads those, at
  its pace of a page a refresh, which is twice what a thousand rows a minute bring;
  anything the board writes more than 15 minutes after the time it carries shows only
  in the counts, at the next safety net. After a full read with no refresh before it
  (the first, or a window's last), the trail reads the tasks the board's events of the
  15 minutes before it name again, once each: the core cannot tell an event the full
  read already held from one written after it.
- **Without a `Date` header**, only the board's own events move either position, as a
  machine's row may be dated anywhere. Until a full read finds a time the board wrote,
  there is no trail, and the head is the feed's first row until the board's own events
  move it.
- **A refresh stops** at the board's present: the last page, or a `next_since` more
  than a second after the board's `Date`, past which only rows dated ahead can follow.
  A page whose `next_since` is the `since` it was asked for (a thousand rows that share
  one `t`), or that the core could not send back as it is, stops the refresh where it
  is: the safety net reads every task in time.
- **The budget.** A refresh reads at most 5 pages, 4 of the head and 1 of the trail.
  Three refreshes can share a minute when the first one's reads are retried, and with a
  full read and its task facts that is 18: the reader waits for the limit of 19 above, which every read here
  counts against, only when what the board's events name, or retries, take the room.
  While nothing that counts changes, a board costs 4 requests a minute and a full read
  every 15 minutes; a feed that takes a thousand mirrored rows a minute costs 2 pages of
  the head and 1 of the trail a refresh, so 6 (`test/board/feed.test.ts`).
- **`last_ok_at`** moves on a full read that worked, and on a refresh that read the head
  to the board's present, when no read it still owes last met no answer at all. A read
  the board answered with a failure of its own does not hold it, as it does not change
  the status: the board is current but for that one thing. A refresh that fails leaves the
  status as the client found it, as a full read does, and keeps the view; the next
  refresh is due 30 seconds after the last started. `not_paired` stops every read, as
  above.
- **With a window open**, the reads above under "The board reader" go on unchanged,
  and the feed is not read. When the window closes, following goes on from the window's
  last full read.
- **What happened (CC-32).** Of the board's own events a refresh keeps, the core also
  keeps what they say happened that the app's notifications announce, for the view's
  `events` list, and nothing more of them: the time the board wrote, the task, the kind,
  and for a decision the zone's name and the mode. It reads the event's type and the head
  of its reason, before the first ` — `, as the board writes it
  (`apps/api/src/escalation.ts`, `apps/api/src/gate.ts`): `access_approved` and
  `access_denied` are `approved` and `denied`, with the zone and mode when the head is
  `<mode> on <zone name>`; a `close` whose head is `In Review → Done` is `closed` (a
  close's warning and override rows are not); a `gate_passed` whose head is `In Review →
  In Progress` is `sent_back`; a `transition` whose head is `In Progress → Todo` is
  `paused`, by a person or by the board's janitor; every `canceled` is `canceled`. A row
  whose `t` is not in the board's own form, or whose task id is shaped like a key, says
  nothing. The board names no request in its decisions, and writes no event when a grant
  ends: the app tells a grant that expired from the grant's own `expires`. Only a refresh
  from the feed keeps events, with its rows: a full read, and a window's reads, keep
  none, and a refresh that keeps nothing keeps none of these either. A core that starts
  afresh reads again what its first trail reaches, the 15 minutes before its first full
  read: it holds no record of what it read before, and the app's own record tells what it
  announced.

## A board's view

`board.view` answers `{board, revision, view}`, or `{board, revision, unchanged: true}`
when the request's `revision` is the board's current one. With `in_progress_rows`, from
30 to 150, the list of tasks In Progress holds that many rows at most rather than 30, and
`in_review_rows` does the same for the list In Review: the room's "Show 30 more" asks for
more of the list it closes and leaves the other as it was. A board the core does not
hold is `unknown_board`. The revision is the first 16 hex digits of the SHA-256 of the
view's JSON, as the core writes it: it changes when the view changes, and only then,
across restarts of the core too.

The view is `{board, status, message?, until?, last_ok_at?, counts?, in_progress?,
in_review?, todo?, requests?, zones?, plans?, events?}`. `board` is `tenant/repo`, and no other
name. `status` is one of a board's statuses above, or `updating` while a full read is
under way, when `message` and `until` are left out. `last_ok_at` is when the last full
read that worked ended, or the last refresh from the events feed that read the board to
its present, but for what it owes: how old the lists are. Each list appears once it has been read,
and keeps what the last good read found whatever the status. A list is
`{rows, left_out}`: at most so many rows, and how many it left out. The three lists the
app's notifications read (CC-7), In Progress, In Review and the access requests, also carry
`left_out_ids` when they left rows out: the ids of the rows left out, in the list's order,
at most 100. So the app tells a request or a hand-in new, and a task gone from In Progress
or In Review, beyond the rows it lists, for 100 more of each list, with no read of its own;
past those, a list says only how many it left out.

| List | Rows | Each row | Order |
| --- | --- | --- | --- |
| Counts, `counts` | | The number of tasks in each state: `triage`, `todo`, `in_progress`, `in_review`, `done`, `canceled`. | |
| In Progress, `in_progress` | 30 | `id`, `title`, `plan_id?`, `plan_item?`, `grant`, `signals?`, `open_prs?` | Most recently updated first. |
| In Review, `in_review` | 30 | `id`, `title`, `updated_at?`, `signals?`, `open_prs?` | Most recently updated first. |
| Todo, `todo` | 30 | `id`, `title`, `priority`, `created_at?` | `urgent` to `none`, then oldest first. |
| Access requests, `requests` | 20 | Each pending access request: `id`, `task_id`, `task_title?`, `task_non_goals?`, `zone_id`, `zone_name?`, `mode`, `reason`, `alternative`, `requested_by`, `created_at?` | Newest first. |
| Zones, `zones` | 30 | `id`, `name`, `risk`, `owner`, `default_policy`, `path_count` | By id. |
| Plans, `plans` | 20 | `id`, `title`, `state`, `counts` (the board's eleven), `current_phase?` | Active, draft, closed; then by id. |
| What happened, `events` | 15 | `t`, `kind` (`approved`, `denied`, `closed`, `sent_back`, `paused`, `canceled`), `task_id`, `task_title?`, `zone_name?`, `mode?` | Newest first, by the time the board wrote; then by task. |

What happened (CC-32) appears once a refresh from the events feed has kept what it read
(above), so only while the core follows; a window's reads leave it as it was. It holds
what the refreshes of this run of the core kept, newest first: `left_out` counts the older
events it holds no more, so the app tells how many it missed. `task_title` is the task's
title as the core last read it, whatever its state, and is left out when it holds none. A row says what
happened and nothing of why or of who: no reason, no actor.

A task's `signals` (CC-35, CC-72) are what the console's board flags on its card from
`GET task-facts` (pow/commitcycle apps/dashboard/src/lib/use-board.ts, `flagsFor`), in its
order: `merged`, every pull request of the task merged, as GitHub said it, not a client;
`attention`, the closing gate refused a merge the board saw; `no_pr`, in review with no
pull request for 14 days; and `diverges`, the task's `.md` record says another state than
the board's. The first three are a task's In Review alone, as the console's are; `diverges`
is any task's. `open_prs` (CC-72) is how many of the task's pull requests are open or
drafts, in any state, as the console's "N PR open": left out when none is. A row with none of
them leaves the fields out, and so does every row until the task facts have been read once.
The console's sixth flag, grant expired, is not the core's to say: a task In Progress
carries its grant's `expires`, and the app compares it with its own clock.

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
every list full, its 300 left-out ids among them, every text at its length in
three-byte characters, and every row with the flags that take the most bytes, is 262,663
bytes: under 272 KiB, a quarter of the app's 1 MiB line and the 16 KiB the console's card
flags took on its rows (CC-72). Asked for 150 rows, it is 534,343 bytes: under 544 KiB, half
the line and 32 KiB more. Tests build both.

`board.refresh` answers `{board, outcome}`:

| Outcome | Meaning |
| --- | --- |
| Reading: `reading` | A full read started, or one is under way. |
| Too soon: `too_soon` | The board's last full read started within 20 seconds: nothing more is read. |
| Paused: `paused` | The board is paused until the `until` of its view. |
| Not paired: `not_paired` | The board no longer accepts the key: it is read again once `boards.set` brings another. |
| Hidden: `hidden` | No window shows boards: nothing more is read than following does, if the core follows. |

## Pages

The app shows a task, a board's access requests, its zones, its plans and a plan as pages
of its own, the zones' owners and the board's settings (CC-34), and the board's GitHub page
with its proof queue (CC-36), read-only: what the console shows of them, read through the
core. Reading a page writes nothing: a pending request's Approve and Deny go to the board
as `board.write`, once a person confirmed them
([Writes](#writes)). A page reads
the board with the board's key, through the same client and the same budget as the
reader, with `GET` only, and keeps what it read in memory while it is open, and only
there: nothing goes to disk, and per page read stderr gets one line with the board, the
kind of page, how it went, the requests and the milliseconds (`page pow/cc-app task: ok, 4
of 4 reads, 41 ms`), and per related query, or read of a task's mentions or its overlaps, or
of the board's repository (CC-73), one line with the board and how it went (`page pow/cc-app
task (related): ok, 12 ms`, `page pow/cc-app task (mentions): ok, 9 ms`, `page pow/cc-app task
(overlaps): ok, 8 ms`, `page pow/cc-app pr-policy (links): ok, 7 ms`), never what it asked or
brought.

- **`page.open`** `{board, place}` answers `{page}`, the core's name for it, `page-` and a
  number. `place` is `{"kind": "task", "id"}`, `{"kind": "plan", "id"}`, or
  `{"kind": "requests"}`, `{"kind": "zones"}`, `{"kind": "plans"}`, `{"kind": "owners"}`,
  `{"kind": "settings"}` or `{"kind": "github"}`. A board the core holds no key for is
  `unknown_board`; an id that is not a plain path segment, or is shaped like a key, is
  `invalid_params`. Opening a place already open holds the same page again. The core holds
  16 pages at most: opening one more closes the one opened longest ago.
- **`page.view`** `{page, revision?, list_page?}` answers `{page, revision, view}`, or `{page,
  revision, unchanged: true}`, as `board.view` does. A page the core does not hold is
  `unknown_page`: the app opens it again. `list_page` (CC-72), from 0, is the page of the
  list the page shows: the access requests, the zone map, the plans, or a plan's phases and
  items; the first when it is left out, the last when it is past the last, and nothing to a
  page of any other kind. The core builds it from what the page holds, with no read: every
  row is on some page.
- **`page.close`** `{page}` lets go of it, and answers whether the core held it. Once
  nothing holds a page, its read under way is aborted and what it read is forgotten.
  `reader.visible` false closes every page, and so does the end of stdin.

What a page reads:

| Page | Reads |
| --- | --- |
| A task | `GET tasks/<id>`, `GET tasks/<id>/dossier`, `GET tasks/<id>/files`, `GET tasks/<id>/events?limit=25&order=newest`: four, one after another. Its grant is the one the reader read. Then, once, its related tasks: `GET related?q=<title>&task=<id>&limit=10&paths=<expected files>` (CC-35; ten since CC-73). After each of its full reads that worked, its overlaps: `GET tasks/<id>/overlaps`, unless it expects no files (CC-73). The board's repository, which its pull requests link to: `GET pr-policy`, once in ten minutes for every page of the board, while one holds a pull request on github.com (CC-73). After each of its reads that worked, its mentions: `GET tasks/<id>/mentions` (CC-42). After each of its reads that worked, after its mentions, while the task is in Triage or Todo and declares a zone that needs its owner's approval, the access requests the board approved: `GET access-requests?state=approved` (CC-85, "How near a task is to the gate"). |
| Access requests | `GET access-requests`: every request the board keeps, decided ones too. |
| Zones | `GET zones`, then `GET zone-owners`: two. What is live on each zone is what the reader holds. |
| Plans | `GET plans` |
| A plan | `GET plans/<id>` |
| Owners | `GET zones`, then `GET zone-owners`, as the zone map. |
| Settings | `GET mode`, `GET failure-policy`, `GET pr-policy`, `GET proof-config`: four, one after another. The gates in use are counted in the tasks the reader holds. |
| GitHub | `GET github`, `GET github/items?status=needs_you&limit=50`, `GET proofs?limit=20`: three, one after another. |

Some reads a page shows the rest without (CC-34). `GET zone-owners` only says whether each
zone's owner is a member of the organization, as the console reads it beside the map
(pow/commitcycle apps/dashboard/src/lib/board.ts, `loadZoneOwners`): when the board refuses
it (a 4xx), has no such route (a 404, as a board older than the route answers), or answers
in another shape, the map shows with every owner unchecked and the console's sentence for
why. Each of the settings is a part of its own, as each is a card of its own in the
console: a part the board refuses, has no route for, or answers in another shape is
`unread`, with the board's sentence, and the others show. Any answer that says the board as
a whole cannot be read now (no answer, a 5xx after the retries, a 401, a 404 "No such
board.", a 426, a 429, something in front of the board) decides the page's state as for
any read. Every one of these routes takes the Mac's machine key: the settings are an
owner's to change, and anyone the board admits reads them (routes/board-config.ts). An
owner changes them in the app with a person's session (CC-41, "An owner's administration").

**When.** A page is read once when it opens, and then when the reader's own reads show its
thing changed: a task whose `updated_at` moved, the pending requests, the zones, the plans
(a plan's page too, the zone map's owners and the settings with the zones: a mode nobody
chose follows whether the board has zones), or a task of the plan. What is live on the
zone map and its owners' page, and the gates the settings count, are what the reader holds
of the board's tasks, pending requests and grants when the app asks with `page.view`: they
show with no read of the page's own. A page whose last read met no answer, or a
refusal, is read again after the next read of the board that works. A page of a board that
`boards.set` gives another key is read again with it, whatever it showed, and a read of it
under way with the old key stops: nothing more goes with that key.

A task's parts that move no `updated_at` are read on a minute of their own, for the page
the app reads and no other. The board writes a task's events, its notes (the agent's
replies, and the hand-in note), its checked criteria and its pull requests without touching
the task's `updated_at`, and leaves no event for the notes, the checks or the pull requests
(pow/commitcycle apps/api/src/store.ts and d1.ts, `mirrorEvents`, `addTaskNote`,
`setTaskCheck`, `upsertTaskPr`, called from routes/tasks.ts, github-webhook.ts and
autopilot.ts). Its files are recorded only with a move, which sets `updated_at` (store.ts
and d1.ts, `commitMove`): the reader's reads show those. So no signal the reader holds
covers the rest, and no single GET does: the dossier holds the notes, the checks and the pull
requests, and the review packet of a board that keeps one (CC-51), and the history is its own
route. The cheapest cover is those two: once a minute
has passed since the page's last read, the next `page.view` of a task's page owes it
`GET tasks/<id>/dossier` and `GET tasks/<id>/events?limit=25&order=newest`, which it shows
with the task and the files its last full read brought. The app reads with `page.view` only
the page on screen, so a page under it, or one no window shows, is never read this way: two
requests a minute at most, under the budget below like any page read. No page has a timer
of its own: with no window, nothing reads it.

A task's related tasks (CC-35) are asked once a page opens, after its first read that
worked, and never again while it stays open: not with its parts, not when the task
changes, not with a new key. `GET related` sends the board the task's own title, as the
page shows it, and the files the task expected to touch, the first 10, with the task itself
left out (pow/commitcycle apps/api/src/routes/board-reads.ts and search.ts): the board's
own words about its own task, back to the same board. What it meets is the related tasks'
alone: the page keeps its state, a related query that failed says so, with the board's
words, and is asked again only when the page opens again. One the board's pause, a refused
key or the budget stopped is asked once the board takes requests again. It never takes the
pages' five: it goes only in the room beyond them, below, so a page opened after it shows
first, and with no `updating`: the page shows meanwhile with its related tasks `unread`.

The GitHub page is read on demand, as a task's parts are. What it shows, a pull request
merged, a merge GitHub confirmed, a proof left, moves no task's `updated_at` either, and
none of the reader's reads shows it. So once a minute has passed since its last read, the next
`page.view` of the GitHub page owes it a read in full, its three requests; the page on
screen only, as for a task's parts. Nothing else reads it again, but a read that met no
answer or a refusal, after the next read of the board that works.

**The budget.** A page's request goes only while the board has had fewer than 19
requests from this Mac in the last minute, everything included, and is sent with that as
its limit, so the board never has 20. The reader's schedule, a full read a minute with
zones and plans, or with the task facts, and ten grants, needs 14 of the 19 at most, and the pages have the other
five a minute to themselves: a page opened as the window opens, while the reader reads
its first ten grants, shows at once. Beyond those five, a page's request goes only while
the board has had fewer than 15, less the grants the reader has still to read within the
minute (those coming due, at most what its ten a minute leave after the grants it read in
the last minute, and none while its last full read failed), and is sent with that as its
limit: the four above 15 are a full read's (the two lists, and zones and plans or the task facts). A page
waiting for room looks again every second. So the reads the reader's schedule plans go
when they would with no page open. A read it could not plan for can wait behind page
reads until the minute's oldest requests age, which is less than a minute: a full read
that `board.refresh` or a window coming forward asks for, a retry, or a grant that a
task's moved `updated_at` calls for. Page reads wait their turn, one at a time per board,
the page opened last first; a page closed before its turn is never read. A task's page
costs four requests, and one for its related tasks once, two for its parts, and one for its
mentions after each of those reads, beyond the pages' five as its related tasks are, with
one request of that room left (CC-42); one for its overlaps after each full read, beyond the
pages' five as its related tasks are, before its mentions, and one in ten minutes for the
board's repository, after them, with the pages' five of that room left, so that it never takes
a request a page opened next would need (CC-73); the zone map
and its owners' page two each, and the settings four (CC-34); the GitHub page three
(CC-36); any other page one.

The view is `{page, board, place, state, updating, message?, last_ok_at?}` and what the
page shows: one of `task`, `requests`, `zones`, `plans`, `plan`, `owners`, `settings` or
`github`; the zone map and its owners' page also `zone_owners` and `tasks_read` (CC-34).
`updating` is true while a read of it is under way; `last_ok_at` is when the last read the
board answered ended, with what the page shows or with its finding there is nothing to show
(`not_found`).

| State | Meaning |
| --- | --- |
| `loading` | Not read yet. |
| `content` | The last read worked. |
| `not_found` | The board has no such task or plan: a 404 for it; or, for any page, the board itself is not at its address (`wrong_board`), with `message` saying so. The page holds nothing. |
| `unreachable` | The last read met no answer, a 5xx after the retries, or something in front of the board; `message` says which. The page keeps what the last good read found. |
| `not_paired` | The board no longer accepts this Mac's key, or the core holds none for the board any more. The page holds nothing. |
| `refused` | The board refused the read (a 4xx, a 426), or answered in a shape this app cannot read; `message` says which. The page keeps what the last good read found. |

What each holds, each list `{rows, left_out}` as in a view. The access requests, the zone
map, the plans and a plan's items are listed a page at a time (CC-72), at most the rows the
table says a page, `list_page` naming which: `left_out` counts the rows on the other pages,
and `from`, how many come before the page's first, is left out on the first page.

| Page | Holds |
| --- | --- |
| `task` | `id`, `title`, `state`, `priority`, `topics` (12), `goal?`, `non_goals?`, `quality_gate?`, `branch?`, `owner?`, `requested_by?`, `plan_id?`, `plan_item?`, `created_at?`, `updated_at?`; `criteria` (40), each `{text, checked_by?, checked_at?, evidence?, n?}`: who checked it, and what the hand-in note said of it; `n`, its place on the board from 1, which a check names, only when it is not its place in the list (a blank criterion before it was left out, CC-40); `zones` (30) `{id, mode}`; `grant`, as in a view, read only In Progress; `files` (100) `{path, status}`, by path, a page of every file the board answers (CC-73, below); `note?`, the hand-in note, else the last reply while the task is In Progress, In Review or Done: `{kind, at?, author?, parts, text?}`, its `parts` by its headings (`done`, `beyond`, `different`, `verification`, `review`, `danger`, 12 items each), none when it has none of them, and its whole `text` either way (CC-51), which the console's "See the full note" opens; `prs` (10) `{number, title, state, linked?}`, newest first, `linked` when its address is that number's pull request of the board's repository on github.com (CC-73, below); `history` `{rows, more}`, the 25 newest events `{at?, head, note?, by?}`, newest first, worded as the console words them, and whether there are more. And the rest of what the board returns for it (CC-35), below. |
| `requests` (60 a page) | `id`, `task_id`, `task_title?`, `zone_id`, `zone_name?`, `mode`, `reason`, `alternative`, `requested_by`, `state` (`pending`, `approved`, `denied`), `decided_by?`, `decided_at?`, `created_at?`. Pending first, then the decided; each newest first. And `pending`, how many of every request wait on a decision (CC-72). |
| `zones` (60 a page) | `id`, `name`, `risk`, `owner`, `default_policy`, `paths` (12). Every zone of the map up to 1,000, the riskiest first, then by name, as the app's zones page orders them, so that each page goes on from the one before (CC-72). And what is live on it, from what the reader holds (CC-34): `resolution`, whether its owner is a member as GET zone-owners says it (`member`, `stranger`, `unowned`, or `unknown` when the board could not say); `open`, the tasks In Progress whose grant names it; `waiting`, its pending requests; `owner_zones` and `owner_waiting`, the zones its owner answers for and the requests pending across them; `declared` (3) `{task_id, title, state, mode, granted, waiting}`, the tasks that declared it, those holding write access first, then those waiting, then in the board's order. |
| `zone_owners` | `{determined, reason?, seats?}`: whether the board could say who is a member, why not when it could not, as the board or the console words it, and the organization's seats when it could (CC-34). |
| `tasks_read` | Whether the reader holds the board's tasks and pending requests: until it does, nothing shows live (CC-34). |
| `owners` (60) | One row a person who owns zones, and one with `owner` `""` for the zones that name none: `owner`, `resolution`, `high_risk`, the zones it owns rated high; `zones` `{id, name, risk, default_policy, declared, waiting}`; `waiting` `{id, task_id, task_title?, zone_id, zone_name?, mode, created_at?}`, its zones' pending requests, newest first. 60 zones and 60 requests in the whole page, in the rows' order. The most waiting first, then the most zones, then by address, the zones nobody owns last among equals (CC-34). |
| `settings` | Five parts, each `{"state": "read", …}` or `{"state": "unread", message}` (CC-34): `mode` `{mode, chosen}`, the repository's mode (`memory`, `governance`) and whether a person chose it; `failure_policy` `{policy}` (`open`, `closed`, `reads`, `journal`); `pr_policy` `{pr_open, github_repo?, credential?, never}`, `never` (10) what never turns on; `proof` `{url_labels, notes?, ci_required}`, where a verifier looks by its labels only, 5, never its addresses, the note, and the checks a CI close requires, 10; `gates` `{tasks, counts}`, the tasks the reader holds and how many carry each quality gate, `counts` (20) `{gate, tasks}`, the most carried first. |
| `plans` (50 a page) | `id`, `title`, `state`, `outcome?`, `counts`, `current_phase?`, `updated_at?`. Active, draft, closed; then by id. |
| `plan` | `id`, `title`, `state`, `outcome?`, `rev?`, `stage_gate` (`advise` or `enforce`), `goal?`, `owner?`, `current_phase?`, `summary?`, what the person wrote as the plan closed, on a closed plan only; `counts`; `not_yet` (10), what the whole plan leaves for later; `phases` (12 a page) `{key, heading, goal?, complete, exit, not_yet, items}`: 60 items a page `{key, ref?, text, state, why?, tasks}`, each with 3 `tasks` `{task_id, title, state, current, unbound}`, its canceled ones left out as the console leaves them out (`unbound`: put on the item without a person's confirmation); 20 exit criteria a page `{text, checked_by?, checked_at?, hash?}`, who checked each and when, and the board's hash of its text (CC-39); and 12 lines of what the phases leave for later, both in the page's phases' order, as the items are. A page of a plan (CC-72) is a run of its phases in order, every item of each on some page: a phase whose items do not fit goes on from the next page, its `items` saying with `from` how many of its own came before and with `left_out` how many are on other pages, and a phase of no item takes no room; `item_pages` `{at, of, from, items}` says which page it is from 0, of how many, where its first item is among the plan's, and how many items the plan lists, and is left out while one page holds them all; `unplanned` (30) `{task_id, title, state}`; `holds` (12) `{task_id, title, state, hold}`, the tasks start and renew refuse until a person settles them, and why; `proposals` (10), the open ones, newest first, `{n, kind, task_id?, item_ref?, text, author?}`: `kind` is `different`, `beyond` or `note`, `item_ref` the reference of the item its task is on, and `text` keeps its line breaks; `decided` (10), the decided ones, newest first, `{n, state, decided_by?, reason?, rev?}`: `state` is `accepted` or `rejected`, and `rev` the revision it became; `revisions` (8), newest first, `{rev, author?, at?, note?, impact}`, each with 3 `impact` `{task_id, consequence, why, move_to?, follow_up?}`, by task: what the change did to each task it touched (`consequence`, what the person chose or else the default: `cancel`, `unplanned`, `move`, `rebind`, `stale`, `confirm`, `follow_up` or `defer`), and why (its item `removed` or `changed`). |
| `github` | See "The GitHub page" below. |

A task's page also holds, from the same reads (CC-35):

- `mode`, `standard` or `spike`; `time_box?`, a time, or the board's text cut to 40 when it
  is not one; `expected_files` (12), the files named at intake, each cut to 120.
- `triage_draft`, whether auto-triage drafted answers for it, and while the task is in
  Triage, `suggestion?` `{goal?, non_goals?, criteria}` (6): what it drafted, each cut to
  200. A draft the core cannot read is left out.
- `plan?`, the plan the task serves, from `GET tasks/<id>`'s `plan_context`, else what the
  task says of it: `{id, title?, state?, rev?, phase?, item?, changed, hold?}`, `item`
  `{ref, text}`; `changed`, the plan changed the item after the task was bound to it;
  `hold`, why it is on hold, which a person settles. Titles and the phase 120, the item and
  the hold 300.
- Per criterion, `proof?` `{verdict, note?, captures}`: the verifier's verdict on it
  (`pass`, `fail`, `unclear`), its note cut to 80, and how many captures it gave, by the
  proof's `n`, which counts the task's criteria from 1. And the proof's whole: `proof?`
  `{verdict, verifier?, by?, at?, summary?, captures}`, the summary cut to 300.
- `attention?`, why the closing gate refused a merge the board saw (the dossier's meta),
  cut to 300; `signals`, as in a view's rows, from the dossier, each in the states the
  console gives it, and `open_prs?`, as in a view's rows (CC-72); each pull request's
  `verified`, whether GitHub confirmed it.
- `grant_details?`, read only In Progress with the grant: `{branch?, holder?, issued_by?,
  issued_at?}`, `holder` `{path, branch?}`, the worktree that holds the grant.
- `related`: `{"state": "unread"}` until asked, `{"state": "read", "rows"}`, at most 5
  `{task_id, title, state, why?, shared, via}`, best first, each text cut to 120 and the
  state to 40, 2 `shared` paths and how the board found it (`meaning`, `files`, `words`),
  or `{"state": "failed", "message"}`. CC-73: a page of 5 of the 10 the core asks for.
- `mentions?`, the mentions addressed to it that no acknowledgement discharged (CC-42):
  see "A task's mentions and the organization's plan".
- From the dossier's meta (CC-51): `base_sha?`, the commit the task left main at, cut to 64;
  and `record_state?`, the state the task's `.md` record says, cut to 100, which the console
  sets beside the board's when the two disagree. And `packet?`, what the board saw: see "What
  the board saw" below.

Text is cut and cleaned as in a view: ids 40; titles, headings and items' text 300 (a
plan's tasks' titles 120); goals and non-goals 3,000; criteria and their evidence, a
note's items, reasons and alternatives, lines of history, a phase's goal and why an
item is in its state 500; a note shown whole 8,000; a file's path 300; a zone's path 120;
people 100; names, topics and states 100. A plan's exit criteria, its lines of not yet,
why a task is on hold, a proposal, why a proposal was decided and a revision's note 300; a
closed plan's summary 2,000. Goals, non-goals, reasons, alternatives, a note shown whole, a
proposal and a plan's summary keep their line breaks. The largest task page, every list
full and every text at its length in three-byte characters, its `scope` too but for its
draft, and a page of its overlaps with its pull requests linked (CC-73), is 523,287 bytes with
its newest 25 lines of history and none of its records, its note by its parts without its
whole text, no `readiness`, and of what the board saw only the first of the files it flags (the
rest is cut to fit: history and records as "The audit trail and the files' history" says, then
the scope's draft, CC-38, then the note's whole text, CC-51, then `readiness` whole, CC-85, then
the packet's rows, CC-51, and last its oldest mentions, CC-42: with its ten at their length, it
gives up the packet's other file and every mention, and says it was cut), and the largest plan page, every part full, its 12
phases sharing its 60 items, 508,922: both under 512 KiB, half the app's 1 MiB line. Tests
build them, and the largest page of requests;
and the largest zone map, 481,544 bytes, its owners' page, 130,064, and the settings,
27,788 (CC-34).

A task's page in Triage or Todo also carries `scope` (CC-38), what the app's scoping form
needs: `mode` (`standard` or `spike`); `cut`, the fields of the spec the page could not show
whole (`goal`, `non_goals`, `acceptance_criteria`, `affected_zones`, `topics`,
`quality_gate`: cut to its length, redacted, or past its rows), which the form leaves as
they are rather than send back what it could not show; and `draft?`, the board's
auto-triage draft of the four answers when the task holds one (`triage_draft`, routes/tasks.ts),
in the shape of the interview's draft ("Writes", below). The page offers it as choices;
nothing of it is applied unless a person chooses it and the scope is sent. A page gives up
the draft to fit its line after its history and its records, and before only its oldest
mentions (CC-42); `cut` does not say so, for nothing of the task's own is missing, and
`triage_draft` still says the board holds one.

A task's page in Triage or Todo also carries `readiness` (CC-85): how near the task is to the
gate, as "How near a task is to the gate" says, from the task's answers as its last full read
found them, the board's own before the core cleans or cuts a text. Every page.view builds it
anew, with the zone map and the pending requests the reader holds then, the approved requests
the page last read, and the clock. A readiness is a few hundred bytes on any page a board
holds; past its line after its draft and its note's whole text, a page gives it up whole, and
says it was cut.

A plan's page shows all of `GET plans/<id>` that the console's Plans page shows, from that
one request (CC-30): the view the board computed (pow/commitcycle apps/api/src/plans.ts,
`planView`) and its revisions (routes/plans.ts). Beside the one fixture of `page.view`,
`core/protocol/fixtures/page.view/plan.result.json` is a plan's page with every part: the
page the core builds of an active plan, from an answer the board's own `planView` gave,
recorded in `core/test/board/recorded/`. Beside it (CC-72), `plan-pages.result.json` is the
second page of a plan whose one phase lists 61 items, and `requests.result.json` the second
page of 61 access requests, 40 of them pending: each the page the core builds of the stub
board's answer, at `list_page` 1.

### What the board saw (CC-51)

The board's review packet (pow/commitcycle D-69, `apps/api/src/packet.ts`) rides in the
dossier the page already reads, beside the hand-in: `ask`, `files`, `labels` and `counts`,
with `plan` and `decisions`. The console's review shows it only when those four are there
(`apps/dashboard/src/lib/task-panel.ts`, `packetOf`), and so the page carries `packet` only
then: a board older than the packet sends none, and the page reads as it did. No request is
added and none moves: the packet comes with the dossier, at the minute of the page's own
reads (above).

`packet` is `{watched, zones_judged, files, asserted, unwitnessed, unwatched, orphan_claims,
amended, decisions}`:

- `watched`, whether the hook watched the task at all; `zones_judged`, false in memory
  mode, where zones are placed, not judged.
- `files` (100) `{path, status, zone?, declared?, label, events}`, the diff the board
  recorded: the files the console flags first (`asserted`, or in a zone the task did not
  declare while zones are judged), then the rest, each in the board's order. `status` is the
  board's (`A`, `M`, …), `zone` the zone the path landed in, `declared` the mode the task
  declared that zone in (`read`, `write`), `label` `observed` or `asserted`, and `events` how
  many of the task's tool calls touched it. A file the board gave no label of its own reads
  `asserted`, as the console reads it.
- `asserted`, how many of the diff's files read `asserted`, shown or not; `unwitnessed` and
  `unwatched`, the board's counts: files nothing witnessed, and tool calls the hook let
  through unwatched.
- `orphan_claims` (12) `{n, claim}`: what the hand-in claims for criteria the task does not
  have, by the number it gave them.
- `amended` (12) `{at?, by?, reason}`: the newest amendments of the ask, in the order the
  board wrote them, `reason` in its words (`Ask amended — the goal was "…"`).
- `decisions` (30), the decisions the task cites (`D-3`, …).

Neither the criteria's labels nor the packet's plan is carried twice: each criterion's
`checked_by` and `evidence` and the task's state say what the labels say, and the page's
`plan` is read from the `plan_context` the board builds the packet's with
(`plan-read.ts`, `planContextFor`). Text is cut as above: a path 300, a status and a zone
40, a claim 500, a reason 3,000, a decision 20, each on one line as the console shows them.

The note's whole text and the packet are what a page gives up to fit its line after its
history, its records and its scope's draft, and before only its oldest mentions: first the
note's whole text, where its parts show the note (one with no parts keeps it, for it is all
the note shows); then the packet's rows, least telling first: its clean files from the last,
its oldest amendments, its decisions and its claims from the last, and last the files it
flags, from the last. Each row goes into its list's `left_out`, what the packet counts stays,
and the page says it was `cut`. Beside the fixtures of `page.view`,
`core/protocol/fixtures/page.view/task-review.result.json` is a task In Review with its
packet, as the core builds it from the stub board.

### The audit trail and the files' history

The board keeps three kinds of history beyond a task's newest events, and the app reads
them as pages too, as the console shows them (CC-33): the audit trail, the tasks with
history and what kind; the whole of a task's history, and the records its close wrote; and
which tasks changed a file, and why. Each read is one `GET`, when a page asks for it,
through the same line of page reads and under the same budget as every page read above,
and logs its line the same way, never what it asked for: `page pow/cc-app audit: ok, 1 of 1
reads, 38 ms`. Nothing here reads on a timer, and nothing writes.

Three more places for `page.open`:

| Place | Reads |
| --- | --- |
| `{"kind": "audit", "q"?, "event_kind"?, "notable"?, "sort"?, "cursor"?}` | `GET audit?sort=<sort>&limit=25[&q=][&kind=][&notable=1][&cursor=]`: the console's Audit trail, 25 tasks to a page. `q` is its search, 100 at most, by task id or title; `event_kind` one of `block`, `reverted`, `access_requested`, `access_approved`, `access_denied`, `close`; `notable` true for notable only; `sort` `notable` (the default) or `recent`; `cursor` the `next` of the page before, as the board issued it. |
| `{"kind": "files", "cursor"?}` | `GET files/recent?limit=50[&cursor=]`: File history's recently changed files, 50 to a page. |
| `{"kind": "file", "path"}` | `GET files?path=<path>`: the tasks that changed a file, or anything under a folder (a path ending in `/`). |

Every value goes in the query escaped but for letters, digits and `.`, `_` and `-`. A
search or a path with a control character, half a character or anything shaped like a key,
an empty path, or a cursor of characters the board's cursors are not made of (letters,
digits, `+`, `/`, `=`, `_`, `-`, 1,000 at most) is `invalid_params`, and so is a field the
place does not have. The same place opened again is the same page; a page of another
search or cursor is another page. These pages are read when they open, and again only after
a read that met no answer, or a refusal, once a read of the board works: the reader's reads
move none of them, and the page the app keeps on screen stays the page it asked for. A
cursor the board no longer takes is a refusal, with the board's words.

- **`page.more`** `{page, part?, from?}` reads more of a task's page, in the board's line under
  the budget, and answers `{page, outcome}` at once. With no `part`, or `"history"`, the
  page is owed `GET tasks/<id>/events?limit=25&order=newest&cursor=<next>`, the next older
  page of its history by the board's cursor, whose rows go after those it holds: `reading`;
  `none`, the board holds no older events, the page has none read yet, or is not a task's.
  CC-73: no page is full any more; past 200 lines, below, it pages on to the task's first
  event. With `"newest"`, `"files"`, `"related"`, `"overlaps"` or `"tasks"`, it shows
  what the page holds with no read: "The task page complete" below. With `"audits"`, a Done task's page
  is owed `GET tasks/<id>/audit`, the records its close wrote: `reading`; `none`, the task
  is not Done, or the page not a task's; `full`, they were read, and are not read again, as
  nothing changes them after a close. Asked again while its read is owed or under way, it
  answers `reading` and asks for nothing more. A page the core does not hold is
  `unknown_page`. A task's page reads its own four, then its parts, then its records, then
  its older history, in that order, the page opened last first, as every page read.
- **A task's history, as its page holds it.** Until `page.more` read an older page, the
  newest page is the history. After, a later read of the newest page (its parts, or a full
  read) goes before what the page holds where the two meet; where they do not, more events
  came than one page holds since its last read, and the history starts again from the
  newest page. A read that meets no answer says so as any read of the page does, and the
  page keeps what it holds. CC-73: a page holds 200 lines. An older page read past them drops
  the newest it holds, and says `newer: true`: events newer than its lines are not listed. A
  later read of the newest page then leaves its lines as they are, and so does one whose
  merge would pass 200; `page.more` `"newest"` shows the newest page again, which the last
  read brought, and pages back from there.

What they add to a page's view:

| Page | Holds |
| --- | --- |
| `audit` | `totals`, the board's count of each of the six kinds; `count`, how many tasks match, which the board stops counting at 10,000; `rows` (25) `{id, title, total, notable, last_at?}` in the board's order; `next?`, the cursor of the next page. |
| `recent_files` | `rows` (50) `{path, task_id, title, state, recorded_at?, tasks}`, newest first: the task that changed the file last, and how many tasks changed it; `next?`. |
| `file` | `path`, `folder`, and `tasks` (40) `{task_id, title?, state?, goal?, status, source, recorded_at?, files}`, newest first: `goal` is why the task changed it, as File history says; `source` `git` or `reported` (by the agent, not a git diff); `files` (8) the paths under a folder the task changed, empty for a file. |
| `task` | Its `history` holds up to 200 lines, `{rows, more, newer?, reading?}`: `more`, the board holds older ones the page can read; `newer`, events newer than these are not listed (CC-73: it was `full`, which no page is now); `reading`, an older page is owed or being read. `audits?` (3) `{closed_at?, closed_by, text}`, newest first, once read, each record whole as the board's export prints it; `audits_reading?` while they are owed or being read; `cut?`, below. |

Goals are cut at 1,000 and a record at 12,000, its line breaks kept; every other text as
above. The largest `audit`, `recent_files` and `file` pages stay under 512 KiB, and a test
builds each. A task's page can pass it, with 200 lines of history and three records at
their lengths: before its view is given, a page that would encode to more than 512 KiB
less a KiB for the answer round it drops the newest lines of its history beyond 25 of them,
25 at a time, and says `newer: true` (CC-73: the oldest it holds stay, which `page.more` reads
on from, to the first event), then its oldest records, counting them in `left_out`, and says
`cut: true`. The core still holds what the view drops: `page.more` `"newest"` shows the
newest again.

### The GitHub page

The console's GitHub page (CC-36; pow/commitcycle `apps/dashboard/src/views/Github.vue`
and `lib/github-page.ts`) says how the board is wired to GitHub, counts each status of
its table, and lists the tasks that need a person first, which is what it opens on. The
proof queue, which the board keeps for tasks merged and refused only for want of evidence
(`apps/api/src/proofs.ts`), has no page in the console; the app shows it under the table.
The view's `github` holds:

- `repo?`: the repository the board names, `owner/name`, when it is one GitHub could
  have; without it, the board has none connected.
- `app`: `{configured, installed?, account?}`, the board's GitHub App: whether the board
  has one configured, whether it is installed on the repository (left out when GitHub
  could not say), and the account it is installed on. The App's install and manage
  addresses are not passed on.
- `last_delivery_at?`: when the board last heard from GitHub's webhook.
- `counts`: `needs_you`, `closed_on_merge`, `paused`, `waiting_pr`, `unverified`, each as
  the board counts it, 1,000 at most.
- `needs_you` `{rows, more}`: the first 50 rows of the table that need a person, newest
  first, as the board answers them, and whether it has more. Each is `{task_id, title,
  state, at?, reason, refusal?, pr?}`: `reason` is the closing gate's refusal as the
  console's table words it ("evidence missing: tests", "undeclared zone: core", "edits
  the hook did not see", else its first sentence), `refusal` the gate's words whole, and
  `pr` `{number, verified?, linked}` the pull request that merged it.
- `proofs` `{rows, more}`: the first 20 tasks of the proof queue, and whether it has
  more. Each is `{task_id, title, quality_gate, who, criteria, prs, last_proof?}`: `who`
  is `verifier` when a verifier can prove its gate and `person` when it is a person's
  call; `criteria` how many it has; `prs` (5) `{number, linked, sha?, merged_at?}` its
  merged pull requests; `last_proof` `{verdict, at?, by?, verifier?}` the last proof
  left, `pass`, `fail` or `unclear`.

**No address reaches the app.** A pull request is `linked` only when the board's URL for
it is exactly `https://github.com/<repo>/pull/<number>`, for the repository the board
names, its owner and name in any case, with no query, fragment, port or user. A commit's
`sha`, 7 to 40 hex digits, is kept only for a linked pull request. The app makes the
github.com address itself from the repository, the number and the sha, and opens nothing
else there. Text is cut as on the other pages: ids 40, titles 300, states and gates 100,
reasons and refusals 500, people 100. The largest GitHub page, every list full and every
text at its length in three-byte characters, is 218,769 bytes: under 512 KiB. A test
builds it.

### The task page complete (CC-73)

What a task's page leaves out no longer points at the console (pow/commitcycle
apps/dashboard/src/views/TaskDrawer.vue shows these): its pull requests open on github.com,
its whole history pages back to its first event (above), every file, related task and a
file's tasks show a page at a time, and the board's overlaps for the task show beside its
related tasks.

- **Every row, a page at a time.** The core holds every file `GET tasks/<id>/files` answers,
  the 10 related tasks it asks for, every overlap, and every task `GET files?path=` answers,
  and the view shows a page of each: 100 files, 5 related tasks, 5 overlaps, 40 of a file's
  tasks. Each such list is `{rows, left_out, from?}`: `left_out`, how many it holds beyond the
  page, before and after; `from`, where the page starts, from 0, left out at the first.
  `page.more` `{page, part, from}` with `part` `"files"`, `"related"` or `"overlaps"` on a
  task's page, or `"tasks"` on a file's, shows the page that holds row `from`, the last page
  when `from` is past the end, and answers `shown`, with no read; `none`, the page holds no
  such list, as a task's page before its related tasks or overlaps are read. A page the board
  reads again keeps its place in each list, the last page when the list grew shorter. Those
  answers are whole on the board (routes/tasks.ts, `tasks/:id/files`; board-reads.ts,
  `files`), so a page of them costs no request, and the core keeps their rows, never the
  answers.
- **A pull request's link.** `prs` rows are `linked` only when the dossier's address for one
  is exactly `https://github.com/<repo>/pull/<number>`, as "The GitHub page" says, for the
  repository the board names in `GET pr-policy`'s `github_repo` (routes/board-config.ts), and
  the page then carries that `repo`, `owner/name`. The core reads it once in ten minutes for
  every page of the board, and again at once after the board's PR policy is written from this
  Mac, only while a page holds a pull request on github.com, beyond the pages' five, last of a
  page's reads and with five requests of that room left: in a busy minute it waits for the
  minute's oldest requests to age, and the pull requests are text until then. One the board
  refuses, or names no repository GitHub could have, links none until the next. No address
  reaches the app: it makes the github.com address from `repo` and the number, as for the
  GitHub page.
- **The overlaps.** `overlaps`: `{"state": "unread"}` until read, `{"state": "read", "rows"}`,
  a page of them `{task_id, title, state, paths, how}` in the board's order, or `{"state":
  "failed", "message"}`. The board's overlap advice (pow/commitcycle apps/api/src/overlap.ts,
  `overlapsFor`): the open tasks, Triage to In Review, that expect the same files as the task,
  or touched them (`how`: `expected` or `touched`), with the task's `paths` each meets, 2 of
  them, as a related task's shared paths, and how many more. `GET tasks/<id>/overlaps` goes after each full read of the page that worked, not with
  its parts, beyond the pages' five, after its related tasks and before its mentions. A task
  that expects no files meets none: the board answers none without looking, so the core does
  not ask. What it meets is the overlaps' alone, as for its mentions: a refusal, a board
  without the route (`<board> has no overlaps route to read.`) or an answer in another shape
  says so in their place, with the board's words; no answer keeps the last overlaps read.
  Titles 120, states 40, paths 120.
- **The overlaps an intake's and a scoping's answers name.** `board.write`'s `done` for
  `task.create` and `task.scope` carries `overlaps?` `{rows, left_out}`, the first 5 of the
  open tasks the board's answer names (routes/tasks.ts: `{task, overlaps, …}`), in the same
  rows; none when it names none.

## Find

⌘K in the app (CC-24) finds tasks, zones and plans on every board the core holds a key
for, in what the board reader already holds of each: the last good read of its tasks, its
pending access requests, its zones and its plans. `find` sends no request to any board,
writes nothing, and keeps neither the query nor what it found: it is one pass over memory.
A related query does go to the board: a task's page asks the board for the tasks related
to it, with the task's own title and expected files, once when it opens (CC-35, "Pages").
What the person types into ⌘K goes to a board only when they choose the line that says it
will (CC-73): `find.board`, below. Nothing goes as they type.
The first find after a read lowers that read's titles, and keeps them lowered for as long
as the reader holds that read; over 2,000 tasks on each of 20 boards it answers in about
20 ms then, and in a few milliseconds after that (`test/board/find.test.ts`). Its log line
says how many it found, of how many boards, how many of those it searched were stale, and
the milliseconds, never the query (`find: 12 of 30 matches, 3 of 3 boards searched, 1 stale,
0.4 ms`).

- **`find`** `{query, limit?}` answers `{matches, left_out, paired, unread, stale}`. `query` is
  up to 200 characters; `limit`, from 1 to 50, how many matches to answer, 50 when left out.
  `matches` holds at most that many, over every board, and `left_out` how many more there
  were. `paired` names every board the core holds a key for, by name, at most 20.
- **A match** is `{board, kind, id, title, state?, task_id?}`: `kind` is `task`, `zone`,
  `plan` or `request`; a task has its `state`, and a request the `task_id` of the task that
  asks, with that task's `title` when the reader holds it, else an empty one. Text is cut
  as in a view: ids 40, titles and a zone's name 120 and 60, a state 100. A task, zone,
  plan or request whose id the reader holds empty, as a view holds an id it could not read,
  is never answered nor counted: the id is what tells two matches apart.
- **What it matches**, case and diacritics aside ("cafe" finds "Café"), the query trimmed
  and its spaces one space: a task by its id, or by its number for a query of digits only
  (`24` finds CC-24 on each board, and not CC-124), or by its title; a zone by its id or
  its name; a plan by its id or its title. Access requests are listed only for an empty
  query.
- **The order.** An exact id first, or the task a number names; then a title, or a zone's
  name, that starts with the query; then one with a word that starts with it; then one that
  holds it anywhere, or a zone or plan whose id holds it. Within each, by board; then tasks,
  most recently updated first, zones by name and plans by title; then by id.
- **An empty query** lists what waits for the owner, the tasks In Review then the pending
  access requests, then the tasks In Progress: each part by board, the most recent first,
  capped and counted as any answer.
- **`unread`** names, by board, each board find could not search, with its status as
  `boards.status` gives it: one the reader has read no tasks of yet (`unchecked` before its
  first read, or the status that stopped every read so far), and one whose key no longer
  works (`not_paired`), whose earlier reads find does not search, as the app shows none of
  them. Zones and plans are read only while a window shows boards: until one has, find
  holds none of them, and finds tasks alone.
- **`stale`** names, by board, each board whose reads fail after one worked, with the
  status of its last read: `unreachable`, `paused`, `wrong_board`, `too_old`,
  `outside_perimeter` or `rejected`. Find searches it in that last good read, and the app
  says its matches are from that read.

**The board's search (CC-73).** ⌘K offers a line that sends the person's words to their
boards' own search; nothing is sent until they choose it, by Return on it or a click, and
then once.

- **`find.board`** `{query, boards}` sends `GET related?q=<query>&limit=10` to each board
  named, each once (pow/commitcycle apps/api/src/routes/board-reads.ts and search.ts: by
  meaning where the board has it, else by words and files), and answers `{results}`, one a
  board, in the order named: `{board, status: "found", rows, meaning}`, `rows` at most 10
  `{task_id, title, state, why?, shared, via}` as a task's related tasks, best first, and
  `meaning` `on` or `off`, whether the board searched by meaning; or `{board, status:
  "failed", message}`, why it could not, in the board's words: its refusal as it said it,
  `This core holds no key it can use for <board> now.`, or the core's sentence for no answer,
  a pause or an answer in another shape. `query` is trimmed, up to 200 characters; words with
  a control character or anything shaped like a key, or none, are `invalid_params`, and go to
  no board. `boards` names up to 20.
- **The budget.** Each board's request is a page read: one `GET`, in the board's line of page
  reads and under the pages' budget ("Pages"), waiting for room as a page does, within the
  request's own time. A search costs each board one request, and only when the person asks.
- **Nothing kept.** The core keeps neither the words nor what the boards found, and its log
  line says how many boards answered and the milliseconds, never the words (`find board: 2
  of 2 boards answered, 120 ms`).

## The board's lists

The app's Board page (CC-31) lists a paired board as the console's board does: every
column's rows with its count, the console's filters and its stat chips. `board.list`
answers it from what the board reader already holds of the board, as `find` does: the last
good read of its tasks, its pending access requests, its zones, its plans and the grants of
its tasks In Progress. It sends no request to the board, writes nothing, logs nothing (the
app asks every 2 seconds while the page shows) and keeps the filters only as the key of the
lists it last made: the reader keeps those until what it holds, the board's status or the
filters change.

- **`board.list`** `{board, revision?, filters?, pages?}` answers `{board, revision, list}`, or
  `{board, revision, unchanged: true}` when `revision` is the lists' current one, as
  `board.view` does. The revision is the first 16 hex digits of the SHA-256 of the list's
  JSON. A board the core does not hold is `unknown_board`.
- **`pages`** (CC-72) names the page of each column to list, from 0: `{triage?, todo?,
  in_progress?, in_review?, done?, canceled?}`. A column it does not name lists its first
  page, and a page past a column's last lists its last. Every task the filters keep is on
  some page of its column, so the Board page shows them all, a page at a time, with no read
  of its own.
- **`filters`** is `{query?, zone?, no_zone?, owner?, topic?, plan?, stuck?, state?,
  merged?}`, the console's (pow/commitcycle apps/dashboard/src/lib/use-board.ts), and every one given
  narrows with the others. `query`, up to 200 characters, matches a task whose id and title,
  together, hold it, as find compares text: case and diacritics aside, the query trimmed and
  its spaces one space. `zone` keeps the tasks that declare that zone, and `no_zone: true`
  those that declare none: both at once is `invalid_params`. `owner` keeps the tasks of one
  person as the list names them; `topic` those that declare the topic; `plan` those in the
  plan; `stuck: true` those that are stuck; `state` those in one state, as a stat chip does;
  `merged: true` (CC-72) the tasks In Review whose pull requests all merged, as GitHub said
  it, as the console's chip "in review with PR merged" does: none until the task facts have
  been read. An empty string, and `false`, narrow nothing.
- **The list** is `{board, status, last_ok_at?, filters, pages?, total?, shown?, stats?,
  columns?, options?}`. `status` and `last_ok_at` are the board's view's. `filters` and
  `pages` are the request's, as it sent them. The rest appears once the board's tasks have
  been read: `total`, the tasks the board holds in its six states; `shown`, those the filters
  keep; `stats`, the stat chips, which count the whole board whatever the filters: `open`
  (every task not Done nor Canceled), `in_review`, `merged?`, `in_progress`, `todo` and
  `triage`; `columns`; and `options`, each filter's choices. `merged` (CC-72) counts the
  tasks In Review whose pull requests all merged, as GitHub said it, as the console counts
  its chip "in review with PR merged" (use-board.ts, `stats`); it is left out until the task
  facts have been read, as the console shows that chip unknown.
- **`columns`** holds one list `{rows, left_out, from?}` per state, `triage`, `todo`,
  `in_progress`, `in_review`, `done` and `canceled`, each of the tasks the filters keep: the
  page `pages` names, at most 30 rows, how many of the column are on other pages, and `from`,
  how many come before the page's first, left out on the first page; so a column's count is
  its rows and those left out. Canceled is a column of its own, which the console counts and does not draw. Triage
  lists the oldest asked for first, as the board lists its tasks; Todo by priority, `urgent`
  to `none`, then the oldest first; In Progress, In Review, Done and Canceled the most
  recently updated first, as the console lists Done. Ties go by id. A task whose id the
  reader holds empty, as a view holds one it could not read, is neither listed nor counted:
  its id is what opens its page.
- **A row** is `{id, title, priority, owner, plan_id?, plan_item?, zones, topics,
  updated_at?, stuck?, grant?, signals?, open_prs?}`. `owner` is the person as the console names one on the
  board: the part of the task's owner before the `@`, else of whoever asked for it, and
  `unassigned` when the board names neither. `zones` lists the zones it declares, at most 3,
  and `topics` its topics, at most 2, as the console's card shows two, each `{rows,
  left_out}`. A task In Progress has its `grant`: `{"state": "unread"}` until the reader
  has read it, `{"state": "none"}`, or `{"state": "granted", "expires"?}`. `signals` and
  `open_prs` are the console's card flags, as in a view's rows (CC-72): every row of every
  column carries those that apply to it, once the task facts have been read.
- **Stuck** is the console's: a Todo the gate would refuse, by the board's own rules through
  the core's copy of them (CC-85, below, "How near a task is to the gate"), or a task In
  Progress with no grant behind it. A stuck row has `stuck` `{why, zone?, missing?}`: `spec`, with the
  answers the gate asks for that the spec lacks, `missing` (`goal`, `non_goals`,
  `acceptance_criteria`, `affected_zones`, in the gate's order); `zone`, a zone it declares
  that the zone map does not hold; `approval`, a high-risk zone it declares for writing
  whose access request waits on its owner; or `grant`, a task In Progress whose grant the
  reader read and found none. What the core has not read is not counted against a task: a
  grant not read yet is not "no grant", as the console has it; the core reads the pending
  access requests and not the approved ones, so a high-risk zone with no request pending,
  which may hold an approval, does not make a task stuck; and until zones are read, which
  they are only while a window shows boards, no zone is known to be off the map.
- **`options`** are what the board's tasks use, as the console's choices are, whatever the
  filters: `zones` `{id, name?}` by id, its name from the zone map once read, at most 60;
  `owners`, at most 60, and `topics`, at most 30, in order; `plans` `{id, title?}` by id, its
  title once plans are read, at most 50. Each is `{rows, left_out}`.
- **The task facts** (CC-72) are the board's one answer for every task, which the reader
  reads on its own schedule (above, "The board reader"): the merged chip, its filter and
  the flags of every row, on every page, cost no request of `board.list`'s own.

Text is cut and cleaned as in a view: ids, zones, topics and plans 40, titles 120, people
100, a zone's name 60. So the largest `board.list` answer, every column, row and choice full,
every row with the flags that take the most bytes, the filters and the pages at their
longest and every text at its length in three-byte characters, is 401,910 bytes: under 512
KiB, half the app's 1 MiB line. A test builds it.

## How near a task is to the gate

The console says of a task how near it is to the gate: "Spec for the gate: n/5", each
question its spec leaves unanswered in the gate's own words and, once the spec is complete,
the zones whose owner must still say yes (CC-85). The core says the same by the board's own
rules. `core/vendor/commitcycle/` holds the board's `apps/api/src/rules.ts` whole, and the
console's count of a spec, `specScoreOf` of `apps/dashboard/src/lib/task-panel.ts`, copied at
the commit its `PROVENANCE.json` names, with the SHA-256 of every file; what the copies need
of the board's types is an excerpt of its `store.ts`, line for line, and the record says which
lines, and which line of each excerpt is the core's, and why. A core test fails when a file
there changes without its record. The core hands the copy what the board would hand it and
takes back its words as they are: no rule of the core's own, or of the app's, decides, and
nothing asks the board to preview the gate.

- **Readiness** is `{score, spec, zones?, unread?, ready}`. `score` is the spec counted as the
  console counts it, 0 to 5: the goal, the non-goals, the risky areas, which always count, as
  declaring none is an answer, the criteria, and a quality gate. `spec` is what `validateSpec`
  refuses, each `{field, message}`, in its order (`goal`, `non_goals`,
  `acceptance_criteria`, `affected_zones`) and in its words. Only once `spec` is empty, as the
  console asks only then, `zones` lists each zone the task declares that `checkApprovals`
  refuses it for, in the order it declares them, at most 30, each `{zone, why, request?,
  message}`: `why` is `zone`, the zone map does not hold it, or `approval`, a high-risk zone
  declared for writing that its owner has not approved; `request` is the access request that
  already asks for it and waits on its owner; and `message` is the gate's own words, which
  name the zone and its owner as the reader holds them, 60 and 100 characters. `unread` says
  what the core has not read to tell: `zones`, the zone map, which the reader reads while a
  window shows boards; `requests`, the access requests the board approved for the task, without
  which a high-risk zone declared for writing is neither listed nor counted for the task, as an
  approval the core has not read may exist; or `task`, the task's own answers, for an answer
  `gate.readiness` was asked to leave as the board holds it. `ready` is true when `spec` and `zones` are empty
  and nothing is unread: nothing the copy's rules ask is missing. The gate refuses for more
  than the copy holds, a plan's hold or its stage gate, and zone ids stored before the board
  checked them: so `ready` says the gate would take the task now by its spec and approval
  rules, and the board decides; a refusal comes back in the board's words, as every refusal
  does. Each message is cut at 1,000 characters, and cleaned as every text the core passes on.
- **The access requests** the copy reads are those of the task: the ones the board approved, as
  the task's page reads them, and the pending ones the reader holds (`GET
  access-requests?state=pending`), which name the request a zone waits on. A task's page reads
  `GET access-requests?state=approved`, as the console does for its readiness, while the task is
  in Triage or Todo and declares a zone the copy refuses without its owner's approval, whether
  or not its spec is complete. It reads them after each read of the page that worked, as it reads
  its mentions: its first, after `page.open`, each one the reader's reads call for, and its
  parts, which a `page.view` calls for once they are a minute old. Nothing else reads them: no
  timer of their own, no change the reader finds, and never `gate.readiness`. It is one GET in
  the room beyond the pages' share, after the related tasks and the mentions: it waits for room
  under the pages' ceiling, less the grants the reader has still to read, and leaves one request
  of that room spare, as the mentions do; closing the page, or a page opened past the most the
  core keeps open, drops it with the page's other reads. The board answers every approved request
  of the repository; the page keeps the task's own, and of each only its id, zone, mode, state,
  and when and for how many hours it was approved, which tell whether it has run out. Until a
  read of them works, a refusal or an answer in another shape among them, `unread` is
  `requests`; no answer keeps what the last read found. A request of the task the reader held as
  pending when they came that it holds no more, and that is not among them, was decided since:
  `unread` is `requests` again until the page next reads them. The log says the board and how the
  read went, never which task or zone.
- **`gate.readiness`** `{board, task, answers}` answers `{board, task, readiness}` for the
  answers a person is typing in the scope form of a task: `answers` is `{goal?, non_goals?,
  acceptance_criteria?, affected_zones?, quality_gate?}`, the spec as the task would stand
  with the form sent, as long as `task.scope` sends it: the goal and the non-goals up to
  20,000 UTF-16 code units each, at most 100 criteria of up to 2,000, none blank, at most 30
  zones `{id, mode}`, and the quality gate up to 100. An answer left out is as the board holds
  it, as the reader last read the task: whether each text and the criteria are answered, as
  the copy found them then, the zones it declares, as the reader holds them, or no list of
  them at all, and its quality gate. The app leaves out what its form leaves as the board
  holds it: the zones and the quality gate while they are as read, as the form sends each only
  once changed, and a field the form could not read whole. While the reader holds nothing of
  the task, an answer left out is not listed as missing, it counts as one the board does not
  hold, the zones are not asked, and `unread` is `task`. The core answers from what it holds:
  the zone map and the tasks the reader read, and the access requests as the newest open page of
  the task holds them, as "The access requests" says. With no page of the task open, or none
  that read them, a high-risk zone declared for writing makes `unread` `requests`; a zone the
  person declares as they type is checked against the same approvals, as `gate.readiness` reads
  nothing. It sends no request to any board, writes nothing, and logs nothing: the app asks
  again at every change to a field, and what the person typed is theirs. A board the core holds
  no key for is `unknown_board`.

## Pairing

The person names a board in the app, or pastes an invite ticket (see "Pairing with an
invite ticket" below); the core asks the board for a code; the person confirms it, in the
app with `pair.approve` once signed in (CC-41, "An owner's administration"), or in the
console (Settings › Connect a machine › From an editor), choosing the board there; the
core collects the machine key and hands it to the app, which keeps it in its Keychain and
hands it back in `boards.set`. Four methods, and `pair.ticket` for a ticket, and three
requests to the board, the only ones that are not reads (pow/commitcycle
`apps/api/src/routes/identity.ts:204-248`, `apps/api/src/pairing.ts`):

- **`pair.start`** `{base, label}` sends `POST <base>/v1/pair` with `{"label": …}`, once.
  The board answers 201 with a code (8 of `ABCDEFGHJKLMNPQRSTUVWXYZ23456789`, written
  `XXXX-XXXX`), a poll token, and an expiry 10 minutes on. The core keeps the poll token
  and answers `{status: "waiting", pairing, code, expires_at}`: `pairing` is the core's
  own name for it. Any other answer, or none, is `{status: "failed", message}`, in the
  board's words where it gave them (a 429 says to wait a minute). A board it could not
  reach is said as a board's read says it, by the error's code and never by a JavaScript
  error's name, and then that nothing was sent again: `Could not reach
  dash.commitcycle.com: this Mac could not look up its address, and nothing was sent
  again.` `pair.revoke` says it the same way. The core waits on one
  code at a time: a `pair.start` that gets a code stops a pairing still under way, as
  `pair.cancel` does, and that pairing's outcome waits for its own `pair.wait`.
- **The poll.** From then on, the core sends `GET <base>/v1/pair/<poll token>`, without
  a key, every 2 seconds on its own, until the board hands over the key or says the code
  can no longer be used, and for 11 minutes at most. One poll is out at a time, and the
  next goes 2 seconds after its answer, or after the 10 seconds it may take. An answer
  that does not come, a 5xx or an answer it cannot read is asked again at the next poll;
  after a 429 it waits 15 seconds. Nothing cuts a poll short but the core's exit: its
  answer may carry the key.
- **`pair.wait`** `{pairing}` answers when the pairing ends:
  - `paired`, with the `tenant` and `repo` of the board the person chose in the console,
    and the machine `key`;
  - `gone`, with the board's message, when it answered 410 for a code that expired or
    that it does not know;
  - `lost`, with the board's message, when it answered 410 "That pairing was already
    collected.": it made the key and the answer that carried it never arrived, so the
    board lists a machine that nobody holds the key of, which the person removes in the
    console;
  - `lost` with `unconfirmed: true`, and the core's reason, when a poll went unanswered
    (no answer, a 5xx, or one it could not read), the board has not said since that the
    code is still waiting, and the pairing then ends any way but `paired`, `gone` or the
    board's own `lost`: canceled, 11 minutes, a sign-in, another 4xx. The board may have
    made the key, and the person removes the machine if Connect a machine lists it;
  - `failed`, with the reason, for anything else that ends it: a 426, a sign-in in front
    of the board, another 4xx, or 11 minutes without an answer;
  - or `canceled`.

  Until then it waits, and when its `timeout_ms` runs out it is answered `timeout`: the
  app asks again. The answer that carries the outcome takes it: the core forgets the
  pairing, its key included, and a later `pair.wait` for it is `unknown_pairing`. A key
  the board handed over is held in memory until that answer; if the core exits first,
  the key is lost with it.
- **`pair.cancel`** `{pairing}` stops the poll of a pairing still under way. With no poll
  on its way, the pairing ends at once, `canceled` (or `lost`, unconfirmed, after a poll
  that went unanswered), and a `pair.wait` waiting on it answers so. With a poll on its
  way, whose answer may carry the key, no other poll follows, and that answer decides how
  the pairing ends: `pair.cancel` answers once it has, within the 10 seconds a request may
  take, so its `timeout_ms` is more than that. It answers `canceled: true` when the
  pairing ended `canceled`, and `canceled: false` when it ended any other way, now or
  before, which is left for `pair.wait`: a key the board handed over is never dropped.
- **`pair.revoke`** `{base, key}` sends `DELETE <base>/v1/pair` with
  `authorization: Bearer <key>`, once, and the board revokes the key: `revoked` on a 200,
  with the board's `tenant` and `repo`; `not_held` on a 401, for a key the board does not
  hold open (never valid, or revoked already), with its message. Anything else, or no
  answer, is `failed`, with the reason: the key may still be live.
- **Never sent again on their own.** `POST` and `DELETE /v1/pair` share the board's door,
  10 a minute per address, with the console's sign-in: an answer that does not come is
  reported, and the person presses again. Each goes out on a connection of its own, which
  is not kept (`keepalive: false`): on a pooled connection that dies once a request is
  written, Bun sends a `DELETE` again by itself. Every request sends `cc-protocol: 1`,
  follows no redirect, and waits at most 10 seconds for its whole answer.
- **The poll token never leaves the core**: no answer carries it, and no log line. The
  core's log says only that a pairing started and how it ended.

### Pairing with an invite ticket

The console's other way in (Connect a machine › From the board; pow/commitcycle
`apps/dashboard/src/views/Pair.vue`, `lib/session.ts`, `invite`) starts at the board: a
person in the console mints a ticket for a board they choose, `POST /v1/pair/invite`,
and the console shows it as one line to paste, `cycle connect pair_…`. A ticket is a
pairing the board already approved, and its key is collected by the same route a code's
poll ends on (`apps/api/src/routes/identity.ts`, `apps/api/src/pairing.ts`). It works
once, and lasts ten minutes.

- **`pair.ticket`** `{base, ticket}` takes the ticket, `pair_` and its token, which the
  app takes out of the pasted line. It is a secret message, as a poll token is: the app
  never logs it, keeps it no longer than the request, and clears the field it was pasted
  in. The core answers `{status: "waiting", pairing}` at once, and from then on the
  pairing is a code's: `pair.wait` answers how it ends, with the board and the key when
  it is `paired`, and `pair.cancel` stops it. Like `pair.start`, it stops a pairing still
  under way.
- **One GET, at once.** The core sends `GET <base>/v1/pair/<ticket>` at once rather than
  in 2 seconds, on a connection of its own (`keepalive: false`): its first answer hands
  the key over. It is sent again, 2 seconds on, only when no answer came, a 5xx or one
  the core could not read, and 15 seconds on after a 429, for a minute at most.
- **How it ends**, as a code's does: `paired`; `gone`, with the board's message, for a
  410: a ticket it does not know, one that expired, or one another machine collected
  first, the console having shown it (with no earlier poll of this core unanswered,
  "That pairing was already collected." is someone else's key); `lost`, for that same
  410 after a poll of this core went unanswered, or `unconfirmed` as for a code; and
  `failed` for anything else: an answer saying the pairing still waits for a person,
  which a ticket never does ("That link is not a connection invite. Copy it again from
  the board.", the CLI's words), a sign-in, another 4xx, or a minute of no answer.
- The core never logs the ticket: its log says that a ticket was taken for the board's
  host, and how the pairing ended.

## The board's export

The console's Export (CC-36; pow/commitcycle `apps/dashboard/src/views/Board.vue`,
`apps/api/src/routes/board-reads.ts`) downloads every task, its history and the files it
touched as one Markdown file. The app's Export does the same through the core, which
reads it and hands it over in parts, each within the app's 1 MiB line; the app writes it
to the file the person chooses. The core writes nothing to disk.

- **`export.start`** `{board}` reads `GET /v1/<tenant>/<repo>/export` with the board's
  key, through the same client and budget as every read, and only while the board has
  had fewer than 19 requests from this Mac in the last minute. A try may take 25 seconds,
  its body included, and there are two, so the app gives the request 60 seconds. The
  board answers `text/markdown`, which the core reads as UTF-8, up to 64 MiB: one longer
  is not read further. It answers `{export, status: "ready", filename, bytes, parts}`:
  `export` is the core's name for it, `export-` and a number; `filename` the board's,
  `<repo>-board.md`; `bytes` its length in UTF-8, which the app checks once it has every
  part; `parts` how many there are, one at least. Anything else is `{status: "failed",
  message}`: a board that has no export route is told as the console tells it ("… predates
  the export. Update it."). A board the core holds no key for is `unknown_board`.
- **`export.part`** `{export, part}` answers `{export, part, text}`, parts counted from 0.
  A part holds at most 131,072 UTF-16 code units, and never splits a character's
  surrogate pair: JSON writes no code unit in more than six bytes, so its answer is under
  786,432 bytes and its line within 1 MiB. The parts, in order, are the export.
- **`export.close`** `{export}` lets go of it, and answers whether the core held it.
- **One at a time, in memory only.** The core holds one export: a newer `export.start`
  lets go of the one before, and one nobody closes is let go of ten minutes after its
  read, or when the core exits. A part of an export the core no longer holds is
  `unknown_export`. The text is redacted as everything the core passes on: anything
  shaped like a machine key or a poll token. The log says how the read went, its bytes,
  its parts and its milliseconds (`export pow/cc-app: ok, 81234 bytes in 1 parts, 212
  ms`), never what it holds.
## Writes

The app reads, and makes the decisions its tasks name, each confirmed by the person
behind Touch ID or the Mac's password before the app sends it (CC-29). The core sends
what a person confirmed, and nothing else: it never writes to a board on its own, and
never twice for one request.

**`board.write`** `{board, action, fields}` names a board the core holds a key for, one
action of a closed list, and that action's typed fields. It never carries a method, a path
or a body: the core maps each action to its one request from one table
(`core/src/board/writes.ts`, `WRITES`), and a test pins the table whole. The list:

| Action | Fields | The request | What the board does |
| --- | --- | --- | --- |
| Decide an access request, `access.decide` | `request`, an access request's id; `decision`, `approved` or `denied` | `POST /v1/<tenant>/<repo>/access-requests/<request>/resolve` with `{"state": <decision>, "ttl_hours": null, "channel": "mac"}` | Decides a pending access request, until the task closes, in the name of whoever paired the key, and writes the event "via mac". On a board with more than one member, it refuses: a paired machine's key is one the agent holds too (pow/commitcycle `apps/api/src/routes/access.ts:53-171`). |
| Decide an access request as the signed-in person, `access.decide.person` | `request`; `decision`; `time_box`, `1h`, `4h`, `8h` or `close` | The same request, with `{"state": <decision>, "ttl_hours": 1 \| 4 \| 8 \| null, "channel": "mac"}`: the time box for an approval, null for a denial | Decides it on any board in the person's own name, for a zone they own, or for a zone whose owner is `cycle init`'s placeholder when they are an owner of the organization, and writes the event "via mac", with the time box (`access.ts:85-158`). |

**The credential.** Each action names the credential its request carries, and a test pins
it with the table:

| Action | Credential |
| --- | --- |
| Decide an access request, `access.decide` | The board's machine key, from `boards.set`. |
| A new task, `task.create` | The board's machine key (CC-38). |
| File a task on a plan's item, `task.file` | The board's machine key (CC-38). |
| Scope a task, `task.scope` | The board's machine key (CC-38). |
| Triage to Todo, `task.todo` | The board's machine key (CC-38). |
| Draft the four answers, `task.interview` | The board's machine key (CC-38). |
| Ask for access, `access.request` | The board's machine key (CC-38). |
| Decide as the signed-in person, `access.decide.person` | The session of the person signed in at the board's service, from `session.set` (CC-37). |
| A plan's writes with the machine key, `plan.create`, `plan.change`, `plan.propose`, `plan.link`, `plan.unlink` | The board's machine key (CC-39, "Plans" below). |
| A person's plan steps, `plan.change.person`, `plan.activate`, `plan.close`, `plan.exit`, `plan.decide`, `plan.confirm`, `plan.link.person`, `plan.unlink.person` | The session of the person signed in at the board's service (CC-39). |
| Amend the ask after the gate, `task.amend` | The session of the person signed in at the board's service (CC-74): the board refuses a machine key a change to what a started task was started to do. |
| Cancel as the person, `task.cancel.person` | The session of the person signed in at the board's service (CC-74): sent only after the board refused `task.cancel`, with the machine key, as a person's to make. |
| An owner's administration: `settings.mode`, `settings.failure_policy`, `settings.pr_policy`, `settings.proof`, `zones.edit`, `member.add`, `member.role`, `member.remove`, `machine.revoke`, `pair.approve`, and `board.mint`'s `pair.invite` and `pair.connector` | The person's session, as above (CC-41): see "An owner's administration". |

A write that names the person's session is not sent when the core holds none for the
board's service (`failed`, `sent: false`), nor when it would come to the board while the
board is paused; a key the board no longer takes does not stop it. The board's 401 to it
means the session is no longer live: the core forgets it, and the answer is `refused`
with `http: 401`, which the app takes as signed out. Every word of the board's that the
answer carries has the session taken out of it.

- **Sent once.** The write goes on a connection of its own that is not kept
  (`keepalive: false`), with `authorization: Bearer <key>` and `cc-protocol: 1`, follows
  no redirect, and waits at most 10 seconds for its whole answer. It is never sent again,
  on no answer, a 5xx or anything else: a decision sent twice meets "already decided".
  The core sends one write at a time, to any board: a `board.write` that comes while one
  is on its way is answered `failed`, not sent.
- **Within the board's routes and budget.** Its URL is checked as every read's is, under
  `/v1/<tenant>/<repo>/` and never `/v1/mcp`. It counts against the board's 60 requests a
  minute; with that spent, the answer is the error `over_budget`, and nothing was sent.
  Nothing is sent while the board refuses the key or asks to be left alone, either: that
  is `failed`, with `sent: false`.
- **The answer.**
  - `done`, when the board answers 2xx with `ok: true`, with `recorded_by`, the name it
    recorded, when its answer carries one: for `access.decide`, the email of whoever paired
    the key, which the app has no other way to learn. The board's next full read comes as
    soon as the reader's floor allows, and the board's access requests' page and the page
    of the request's task read again, so the next read shows the decision.
  - `refused`, when the board answers a 4xx: `http`, its status, and `message`, the
    board's own words, whole up to 2,000 characters: every message of its `failures`
    joined by a space, as the console joins them, or its `error`. On a board with more
    than one member, `access.decide` is refused with 403 and the board's own sentence,
    which runs past the 500 characters other messages have.
  - `failed`, with `sent` and the core's `message`: `sent: false` when nothing left this
    Mac; `sent: true` when the request went and no answer the core can take came back (no
    answer within 10 seconds, a 5xx, a redirect, a web page, an answer without the
    `cc-protocol` header, or one it cannot read). Then the board may have done it, and the
    next read shows whether it did.
- **The request's `timeout_ms`** is more than the write's 10 seconds, so the core's own
  answer comes first. A `timeout` error, or a core that exited, leaves the write's fate
  to the next read, as `failed` with `sent: true` does.
- **The log** says which board, which action, how it ended and how long it took: never
  the key, the fields or the board's words.

### A task before the gate, and asking for access (CC-38)

The table's rows after `access.decide`, each sent as it is: once, on its own connection,
within the board's routes and budget, one write at a time, and never again. The app's
confirmation sheet, behind Touch ID or the Mac's password, sends each.

| Action | Fields | The request | What the board does |
| --- | --- | --- | --- |
| A new task, `task.create` | `title` (300); `requested_by?`, an address (100) | `POST tasks` with `{"title", "requested_by"?}` | Files a task in Triage, unscoped, and drafts its four answers later by itself when the deployment has a model (auto-triage). It records `requested_by` as sent, or "unknown": the app sends the address of whoever paired the Mac only when it knows it (routes/tasks.ts:255-299). |
| File a task on a plan's item, `task.file` | `plan`, `item`, ids; `title?` (300) | `POST plans/<plan>/items/<item>/tasks` with `{"title"?}` | Files a task in Triage on an active plan's item, named after the item without a title, asked by whoever paired the key; refuses a draft plan (409) and an item it has not (404) (routes/plans.ts:458-463, plans.ts:190-222). |
| Scope a task, `task.scope` | `task`; and only the fields a person changed, at least one: `title` (300, CC-74), `goal` (20,000), `non_goals` (20,000, empty to clear), `acceptance_criteria` (100 × 2,000), `affected_zones` (30 `{id, mode}`), `quality_gate` (100), `mode` (`standard` or `spike`), `topics` (12 × 100), `priority`, `expected_files` (200 × 300, CC-74), the files the task expects to touch, from the repository's root, a folder ending in `/`, each as the board keeps it: trimmed, without a leading `./` or `/`, not starting with `..`, without a control character, each once | `PUT tasks/<task>` with those fields | Writes the four answers and their properties, and the task's title and the files it expects to touch, which the board keeps as sent (overlap.ts, `normalizeExpectedFiles`). It refuses a zone it does not hold, criteria that are not sentences, and, after the gate, a change to what the gate checked or to what the task was started to do: the ask is a person's to amend, with `task.amend` (routes/tasks.ts:318-373). |
| Triage to Todo, `task.todo` | `task` | `POST tasks/<task>/transition` with `{"to": "Todo"}` | Moves the task, or refuses with the moves it allows (gate.ts:526-542). |
| Draft the four answers, `task.interview` | `request`, one line (2,000) | `POST interview` with `{"request"}` | Drafts the four answers from the line, and writes nothing on the board. Without a model it answers 501 with its sentence; with one that does not answer, 503 (routes/drafting.ts:23-48). |
| Ask for access, `access.request` | `task`, `zone`, ids; `mode`, `read` or `write`; `reason`, `alternative` (500 each) | `POST access-requests` with `{"task_id", "zone_id", "mode", "reason", "alternative"}` | Makes a pending access request in the name of whoever paired the key, or answers the one already pending for that task, zone and mode; refuses a task or zone it has not, and a reason or an alternative under four words (routes/access.ts:21-51, escalation.ts:53-149). |

What the core checks of the fields is what the request is built from: ids that a path can
hold, texts that are not empty and not past their length, the closed lists. It never
checks what the board's rules are about (a zone's risk, whether a task may move, how many
words a reason has): the board says, in its own words.

- **`done`** carries what the board made, each from its own answer, which for most of
  these has no `ok: true`: `task`, the task's id (all but the interview and an access
  request's; there, the request's task); `item`, the plan item a task was filed on, as
  `P-1#2`; `request`, the access request's id; `recorded_by`, who the board recorded as
  asking (a new task's `requested_by`, a filed task's, an access request's); `draft`, the
  interview's draft. After a write the board's next full read comes soon, and the page of
  the task, the access requests' page and, for a filed task, the plan's page and the plans'
  read again. The interview writes nothing, so nothing is read again for it.
- **`draft`** is `{refusal?, goal?, non_goals?, acceptance_criteria, affected_zones,
  quality_gate?, topics, priority?, unknowns, notice?}`: the drafter's sentence when it would
  not draft, the four answers and their properties, what it could not answer, and the
  board's own line to show with it (the rules' draft says no model wrote it). Goals and
  non-goals 1,000, criteria, reasons why a zone is suggested and unknowns 300, the notice
  500; 10 criteria, 10 zones, 12 topics, 5 unknowns. Only zones whose ids a path can hold.
- **`refused`** carries `failures?` beside `message`: the board's words field by field
  (10), as its `failures`, or the interview's `problems`, have them, for the app to put
  under its fields. `message` joins them as the console does; without them it is the
  board's `error`, else its `message`. The interview's 5xx with the board's words (501,
  no model) is its refusal too, `http` up to 599: it wrote nothing, so no answer from it
  never means the board may have done something, and its `failed` says so.

Beside `board.write`'s one fixture, `core/protocol/fixtures/board.write/` holds a request and
its result for each of these actions, which both sides decode: sent in order to a core
reading the stub board, each is answered as its result says (a new task, a task filed on
P-1#2, a scope the board refuses for a zone it does not hold, Triage to Todo, the rules'
draft, and an access request).
### Moving a task (CC-40)

The moves of a task are rows of their own in `WRITES`, after CC-37's and before CC-39's
plans and an owner's administration (`core/src/board/move-writes.ts`, `MOVE_WRITES`), sent
as the decision is: once, within the
budget, one at a time, never again. Six go with the board's machine key; a reviewer's two,
which the board refuses to a machine key, go with the session of the person signed in on
this Mac. Each is a person's decision, confirmed in the app's sheet behind Touch ID or the
Mac's password; the core sends no move on its own, and none of them starts a session.

| Action | Fields | The request | What the board does |
| --- | --- | --- | --- |
| Start, `task.start` | `task`; `branch`, when given, the branch the session will use, without a space or a control character; `checkout`, when given, the folder it works in, a path from the root | `POST /v1/<tenant>/<repo>/tasks/<task>/transition` with `{"to": "In Progress"}`, and `"branch"` and `"holder_path"` when given | Runs the gate: the spec, the owner's approvals, the plan. It binds the branch named, or the task's own, or the one it derives (`task/<id>-<slug of the title>`, `spike/` for a spike), and issues the grant, which names the checkout as its holder when one was given (`apps/api/src/gate.ts:585-748`). |
| Pause, `task.pause` | `task`; `reason`, what it waits for | `… /transition` with `{"to": "Todo", "reason"}` | Moves work In Progress back to Todo and takes its grant back. |
| Cancel, `task.cancel` | `task`; `reason`, why it is dropped | `… /transition` with `{"to": "Canceled", "reason"}` | Drops a task in Triage, Todo or In Progress; a running one's grant goes back. A task on a plan's item that the rest of the item would stand for without it is a person's to cancel: the board refuses a machine key with 403, about the field `plan`, and the person cancels it with `task.cancel.person` (CC-74). |
| Hand in, `task.hand_in` | `task`; `note`, the final report, up to 20,000 characters | `… /transition` with `{"to": "In Review", "note"}` | Moves work In Progress to In Review, takes the grant back, and keeps the note on the ticket. |
| Renew the grant, `task.renew` | `task` | `POST /v1/<tenant>/<repo>/tasks/<task>/grant/renew` with `{}` | Gives the grant of work In Progress the gate's time again, re-asking the owner's approvals. Only on a board with one member: on any other it refuses (`apps/api/src/routes/tasks.ts:506-546`). |
| Send back, `task.send_back` | `task`; `reason`, what has to change | `… /transition` with `{"to": "In Progress", "reason"}` | Moves work In Review back to In Progress through the gate again, on the task's branch, with a new grant. |
| Check a criterion, `task.check`: a person's | `task`; `criterion`, its place, from 1; `checked`, true or false | `PUT /v1/<tenant>/<repo>/tasks/<task>/criteria/<criterion>` with `{"checked"}`, and the person's session | Checks the criterion, or checks it no more, in the person's name, bound to its words: a re-scope in between refuses it with 409 (`apps/api/src/routes/tasks.ts:663-690`). |
| Close, `task.close`: a person's | `task`; `evidence`, at most 20 `http(s)` links; `override`, when given, why the closing gate's refusal does not stand, at least four words | `POST /v1/<tenant>/<repo>/tasks/<task>/close` with `{"evidence"}`, and `"override": {"reason"}` when given, and the person's session | Closes work In Review through the closing gate, against the hand-in's recorded diff and a merge GitHub confirmed, with the reviewer's evidence. An override is recorded as one, signed with the person's address by the board (`routes/tasks.ts:124-260`). |

- **The fields.** A reason and a note say something: the core sends them trimmed, and
  refuses one that is empty, with `invalid_params`, before anything is sent. A move never
  carries an `actor`, a state or a grant's hours: the board names who moved it from the
  key (whoever paired it), and the gate decides the rest.
- **The gate's rules are the board's.** Which moves a state allows, which need a reason,
  and what a branch may be are not checked here: the board refuses, `refused` with 422
  and its own words, every failure joined in `message` and each in `failures`, with the
  field it is about, as CC-38's writes are refused. An illegal move is answered so too, as
  `A task in "Todo" can only move to In Progress or Canceled — not Todo.` or
  `"Canceled" is final. Nothing moves out of it.`, about the field `state`.
- **The answer.** `done` adds what the board's answer says: `task`, the task it moved;
  for a start, a send-back and a renewal, `branch`, the branch the grant binds, and
  `expires`, when the grant ends; for a start and a send-back, `recorded_by`, whom the
  board recorded as issuing the grant; for a hand-in, `note_kept`, whether the board kept
  the note (the move stands when it did not). The board's next full read comes soon, and
  the task's page reads again.
- **A reviewer's two.** The board refuses a check and a close to a machine key ("Checking
  a criterion is a reviewer’s act — sign in to do it."), so they carry the session of the
  person signed in on this Mac, which the app hands the core in `session.set` (see
  "Signing in"), as CC-37's `access.decide.person` does. While the core holds none for the
  board's service, they are not sent: `failed`, `sent: false`, `This Mac is not signed in at
  <host>, so nothing was sent.` The machine key never goes in a session's place. The board's
  401 to the session is `refused` in its words, and the core forgets the session.
- **A close the closing gate refuses** comes back `refused` with 422 and its `failures`, each
  about its field: `prs` (a pull request still open, or no merge GitHub confirmed),
  `manifest`, `evidence`, a zone's, or `events`, when files of the diff have no mutation
  event while others do. That last one is what an override is for: the same close again,
  with `override` saying why, which the board records as an override signed with the
  person's address, never as a pass.

`core/protocol/fixtures/moves/` holds a request and its answer for each move, in an
order the stub board answers them in, and an illegal move with the board's refusal. A
reviewer's two answer as they do without a person's session; core/test/board/move-writes.test.ts
sends them with one.

### Plans

CC-39 adds the writes of plans to the same table, after CC-40's moves
(`core/src/board/plan-writes.ts`, `PLAN_WRITES`, which `WRITES` spreads at its end), each
sent once as every write is, and each naming the credential it carries. The board's routes
are pow/commitcycle `apps/api/src/routes/plans.ts`. With the machine key:

| Action | Fields | The request | What the board does |
| --- | --- | --- | --- |
| A new plan from Markdown, `plan.create` | `markdown`, what the person wrote, at most 200,000 characters; `title?` | `POST plans` with `{"markdown", "title"?, "state": "draft"}` | Reads the plan from its "## Phase" headings and "- item" bullets and makes it a draft, until a person activates it, recorded as made by whoever paired the key. It refuses Markdown with no items (422) and a plan with no title (400). |
| Change a draft, `plan.change` | `plan`; `base_rev`, the revision the person read; `title`; `body`; `note?`, why | `PUT plans/<plan>` with `{"base_rev", "title", "body", "note"?}` | Makes the next revision. It refuses a change made against an older revision (409, saying what moved), a closed plan (409) and an active plan's change from a machine (403: a person's act). |
| Propose a change, `plan.propose` | `plan`; `text`, the person's words, at most 2,000 characters | `POST plans/<plan>/proposals` with `{"text"}` | Opens a proposal on a draft or an active plan, by whoever paired the key, for a person to decide. |
| Link a task, `plan.link` | `task`; `plan`; `item?`, the item's key; none: the plan's unplanned work | `PUT tasks/<task>/plan` with `{"plan": "P-n#item"}` or `{"plan": "P-n"}` | Puts the task on the item, or on the plan as unplanned work. Finished work on an item, and a held task, are a person's call (403, in the board's words). |
| Take a task out, `plan.unlink` | `task` | `PUT tasks/<task>/plan` with `{"plan": null}` | Takes the task out of its plan, unless it is held (403). |

And a person's, with the session of the person signed in at the board's service, which
`session.set` hands the core (CC-37, "Signing in"), never the machine key. Without one, each
is answered `failed` with `sent: false`, "This Mac is not signed in at <host>, so nothing was
sent.", and nothing leaves the Mac; the board's 401 to one means the session is no longer
live, and the core forgets it, as it does for `access.decide.person`:

| Action | Fields | The request |
| --- | --- | --- |
| Change a draft or an active plan, `plan.change.person` | as `plan.change`, and `decisions?`, what the person chose for each task the change touches: `{task, do, to?}`, `do` one of the board's consequences and `to` the item a `move` goes to | `PUT plans/<plan>` with `{"base_rev", "title", "body", "note"?, "decisions"?}`, the decisions as the board's map |
| Activate a draft, `plan.activate` | `plan`, `base_rev` | `POST plans/<plan>/activate` with `{"base_rev"}` |
| Close a plan, `plan.close` | `plan`; `outcome`, `achieved` or `abandoned`; `summary?` | `POST plans/<plan>/close` with `{"outcome", "summary"?}` |
| Check an exit criterion, `plan.exit` | `plan`; `phase`, its key; `hash`, the criterion's, from the plan's page; `checked` | `PUT plans/<plan>/exit/<phase>/<hash>` with `{"checked"}` |
| Decide a proposal, `plan.decide` | `plan`; `proposal`, its number; `decision`, `accept` or `reject`; `reason?`, which a rejection needs | `PUT plans/<plan>/proposals/<proposal>` with `{"decision", "reason"?}` |
| Confirm finished work, `plan.confirm` | `task` | `PUT tasks/<task>/plan` with `{"confirm": true}` |
| Settle a hold, or place finished work, `plan.link.person` | as `plan.link` | `PUT tasks/<task>/plan` with `{"plan": "P-n#item"}` or `{"plan": "P-n"}` |
| Settle a hold by taking the task out, `plan.unlink.person` | `task` | `PUT tasks/<task>/plan` with `{"plan": null}` |

The app writes no plan text for the person: every text is what they wrote, sent as it is.
The core checks each field again against the board's own limits (a title 200 characters, a
goal 4,000, an item, an exit criterion or a line of not yet 600, 30 phases, 100 items in a
phase and 300 in all, 30 exit criteria and 30 lines of not yet a phase, a note 2,000) and
refuses fields past them with `invalid_params`, never cutting one.

- **`done`** carries, besides `recorded_by`: `plan` and `rev`, the plan a write made or
  changed and its revision now; `proposal`, the number of the proposal it made or decided;
  `task`, the task it linked, took out or confirmed; and `failed` (10), `{task_id,
  message}`, each task whose consequence of a change could not land, in the board's words.
  After a plan write the board's plans' page and each plan's page read again. A plan
  write's `refused` is CC-29's: the board's words whole, without `failures`.
- **A change is previewed first.** **`board.preview`** `{board, action, fields}`, with
  `plan.change` or `plan.change.person` and the change's fields (no `note`, no
  `decisions`), sends the same request with `"preview": true`, which the board answers and
  writes nothing for. It goes as a write does: once, one at a time with the writes, within
  the budget, logged the same way, and a person's is not sent without the person's session.
  It is not confirmed behind Touch ID: the change it shows is, when the person sends it.
  The answer: `preview`, with the plan's `rev`; `changes` (60), a line for each thing the
  change does to the plan, `{what, key?, phase?, text?, before?, after?}`, `what` one of
  `title`, `goal`, `stage_gate`, `item_added`, `item_removed`, `item_changed`,
  `item_moved`, `phase_added`, `phase_removed`, `phase_renamed`, `exit_added`,
  `exit_removed`, `not_yet_added`, `not_yet_removed`, `plan_not_yet_added` or
  `plan_not_yet_removed`, each text 300 characters; and `impact` (60), each task it
  touches, `{task_id, title, state, item, why, before, after?, options, default}`: its item
  `removed` or `changed`, the item's text before and after, the consequences the board
  offers and the one it takes when the person chooses none. A draft's impact is always
  empty: a draft has no work to protect. Or `unchanged`, for a body the plan already has;
  or `refused` and `failed`, as a write's.
- **A plan's body whole.** A page cuts its texts and its rows, so a change is made from
  **`plan.body`** `{board, plan}`, one `GET plans/<plan>` within the pages' budget, never
  held once answered: `content`, with the plan's `rev`, `state`, `title` and `body`
  `{goal?, stage_gate, not_yet, phases}`, each phase `{key, title, goal?, exit, not_yet,
  items}` and each item `{key, text, consumer?}`, every text as the board holds it. A plan
  with a text past the board's limits, or one this core would redact as a key, answers
  `refused`, and the person changes it in the console; so does an answer over 512 KiB.
- **An exit criterion's `hash`.** The plan's page gives each exit criterion the board's
  `hash` of its whole text, `hash?` in its row, which `plan.exit` names it by.
- **Fixtures.** `board.write/plan.requests.json` holds a request for each plan action,
  `board.write/plan.results.json` the answers a plan write has, and
  `board.preview/impact.result.json` a person's preview that touches two tasks.

### The ask after the gate, a person's cancel, and a task's spec whole (CC-74)

CC-74 adds two rows to the table, after CC-39's plans and before an owner's administration
(`core/src/board/ask-writes.ts`, `ASK_WRITES`), each with the session of the person signed in
at the board's service, never the machine key, and sent as every write is: once, within the
board's routes and budget, one at a time, never again. While the core holds no session for the
board's service, neither is sent: `failed`, `sent: false`, `This Mac is not signed in at <host>,
so nothing was sent.` The board's 401 to the session is `refused`, and the core forgets it.

| Action | Fields | The request | What the board does |
| --- | --- | --- | --- |
| Amend the ask, `task.amend`: a person's | `task`; and only the fields of the ask a person changed, at least one: `goal` (20,000), `non_goals` (20,000, empty to clear), `acceptance_criteria` (100 × 2,000) | `PUT /v1/<tenant>/<repo>/tasks/<task>` with those fields, and the person's session | Changes what the task was started to do, from its first start on, and writes the event `ask_amended` in the person's name, with the text each changed field replaced (routes/tasks.ts:318-373, store.ts:157-222). From a machine key it refuses the same change with 422, in its words about the first field: `The goal is what CC-2 was started to do, … Only a person amends the ask, through their own signed-in session, not a machine's token.` The console offers it on a task In Progress or In Review ("Amend the ask"). |
| Cancel as the person, `task.cancel.person`: a person's | `task`; `reason`, why it is dropped (500) | `POST /v1/<tenant>/<repo>/tasks/<task>/transition` with `{"to": "Canceled", "reason"}`, and the person's session | Cancels a task on a plan's item that the rest of the item would stand for without it, which the board takes only from a person: from the machine key, `task.cancel` is refused with 403 about the field `plan`, `P-1#2 ("The menu") is not proved, and without CC-5 it would stand on CC-8 alone. …`, before anything changes (gate.ts:543-548, plans.ts:803-812). |

- **Which credential a cancel needs is the board's to say, from its refusal.** A cancel goes
  with the machine key, as `task.cancel`. Whether the board needs a person for it depends on
  the plan as the board holds it at that moment: the item's state, every task on it, their
  states, and whether each still answers the item's text. A task's page does not carry those
  (its plan context names the item, not the tasks on it), and a read of the plan before the
  cancel would be one more request whose answer could be stale by the time the cancel lands,
  and a copy of the board's rule that could drift from it. So the core sends `task.cancel`, and
  the board's 403 about `plan` comes back `refused`, with its `failures`; the board changed
  nothing. The app then shows the board's words and waits for the person signed in for the
  board to confirm the cancel again, behind Touch ID or the Mac's password, as
  `task.cancel.person`; with nobody signed in, it says to sign in from CC's menu, and sends
  nothing. The board never sees two cancels for one confirmation: the core sends nothing on its
  own after a refusal, and never sends a write again.
- **`done`** carries the `task` the write concerns, from the board's answer: an amendment's
  `{task, overlaps, …}`, as `task.scope`'s; a cancel's `{ok: true, task, …}`, as a move's. The
  board's next full read comes soon, and the task's page reads again. **`refused`** carries
  `failures`, as CC-38's writes do.

**`task.spec`** `{board, task}` answers a task's spec whole, as the board holds it, for a person
to change in the app's scope form before the gate, and in its amendment of the ask after it: one
`GET tasks/<task>` within the pages' budget, never stored once answered. A task's page cuts what
it shows (3,000 characters of a goal, 40 criteria, 12 expected files), and a form that sent back
what a page showed would cut what the board holds. `content` carries the task's `state`, its
`mode` and `priority` (`standard` and `none` for one the core does not know), and each of
`title` (300), `goal` and `non_goals` (20,000 each), `acceptance_criteria` (100 × 2,000),
`affected_zones` (30), `quality_gate` (100), `topics` (12 × 100) and `expected_files` (200 ×
300), whole, a text the board holds as null empty; or leaves the field out and names it in
`cut`, when it is past those, holds a text shaped like a key, which the core never shows, or is
one the app's fields could not give back as it is: a title, a criterion, a topic or an expected
file over a line, a blank criterion, a zone whose id a path cannot hold. The app leaves a field
in `cut` as the board holds it. `zones_declared` (CC-87) says whether the task holds a list of
zones at all: false when the board holds none, which `affected_zones` answers empty, as a text
held as null; the gate refuses such a task until it declares a list, even an empty one ("Declare
which risky areas this touches, or declare none."), so the app's scope form then sends the zones
the person chose, or none, as the console's does. A list in `cut` is still one the task
declares. The whole answer stays within 512 KiB: past it, its largest fields go into `cut`, one
at a time. Otherwise `not_found`, `unreachable`, `not_paired` or `refused`, with the core's
`message`, as `plan.body` answers.

`core/protocol/fixtures/ask/` holds a request and its answer for each step of CC-74's writes,
in the order the stub board answers them in, with a person's session held: a title and expected
files scoped before the gate, a machine key's change to a started task's goal refused, the same
change amended as the person, a machine key's cancel the plan refuses, and the cancel as the
person. `task.spec`'s fixtures are the method's own.

## Signing in

The app can sign a person in at the board's service with a code the board mails them,
and keep the session the board makes in its Keychain (CC-37), so that a decision on a
board with more than one member can be made as that person: the zone's owner, with their
own session, never with a key the agent holds too. Nothing else: no password, no other
way in, and nothing of the board's sign-in changes.

**The requests.** A module of its own (`core/src/auth/sessions.ts`) sends these, to the
service's `/v1/auth/` routes and nowhere else, never to a board's routes or `/v1/mcp`:

| Method | The request | What the board does |
| --- | --- | --- |
| Ask for a code, `auth.code` | `POST /v1/auth/request-code` with `{"email"}` | Mails a six-digit code to the address, good for 10 minutes and five attempts, and answers 202 whatever the address (pow/commitcycle `apps/api/src/auth.ts:97-205`). |
| Sign in, `auth.verify` | `POST /v1/auth/verify` with `{"email", "code", "label": "mac"}` | Takes the code once and makes a session for 30 days, labelled `mac`, which it hands over once (`auth.ts:272-335`). Every code it does not take, wrong, expired or spent, gets the same 401 and the same words. |
| Sign out, `auth.logout` | `POST /v1/auth/logout` with the session | Ends the session. |
| List the sessions, `session.list` | `GET /v1/auth/sessions` with the session | The person's sessions, by the twelve characters of each one's hash, with their label and times, and which is the one asking (`routes/identity.ts:296-317`). |
| Revoke a session, `session.revoke` | `DELETE /v1/auth/sessions/<id>` with the session | Ends another of the person's sessions. It refuses to end the one asking: that is signing out (422). |

- **Sent once.** Each goes on a connection of its own that is not kept, with
  `cc-protocol: 1` and, after verify, `authorization: Bearer <session>`, follows no
  redirect, and waits at most 10 seconds for its whole answer. None is sent again on its
  own: a code is single use, and the first two share the board's door with pairing, ten
  a minute from one address, whose 429 comes back `refused` in the board's words.
- **The session.** The board hands it over once, in verify's answer, and the core hands
  it on, once, in `auth.verify`'s answer, keeping nothing of it. The app keeps it in its
  Keychain, an item of its own, and hands it back in `session.set`: after `boards.set` and
  `hello` when a core starts, and whenever it changes. `session.set` replaces what the core
  held, one session for a service at most. The core holds sessions in memory only and
  sends one only to its service, on the requests above that take it, on the writes
  whose credential is the person's session (see "Writes"), and on the account's read and
  writes (see "Who you are, and a new project or repository", CC-75).
- **Never anywhere else.** A session has no prefix the core's redaction recognises, so
  every word of the board's that an answer carries has the session the request carried
  taken out of it; the log says which service, which request and how it ended, never a
  session, an address or a code; and an answer whose shape the app cannot read is never
  quoted in the app's error.
- **The answers.** `refused`, when the board answers a 4xx, with its `http` status and its
  own words, cut to 500 characters: for `auth.verify`, "That code is not valid. Ask for a
  new one." whatever was wrong with the code. `failed`, with the core's `message`, when no
  answer the core can take came back: none within 10 seconds, a 5xx (in the board's words
  when it gave some, as it does when it cannot send mail), a redirect, a web page, no
  `cc-protocol` header, or a shape it cannot read. `signed_out`, from `session.list` and
  `session.revoke`, when the core holds no session for the service, or when the board
  answers 401: the session was revoked or expired, and the core forgets it.
- **`auth.verify`'s answer** carries `email`, the address the board signed in, and
  `organizations`, each `{id, role}` with `role` `owner` or `member`: which boards the
  person decides on, and whether they answer for a zone whose owner is a placeholder. It
  never passes on the code the board answers with on a deployment that sends no mail. The
  app keeps them as of the sign-in; `account.read` reads them again while Settings' Account tab
  shows (CC-75, CC-77).
- **`auth.logout`** forgets the session at once, whatever the board answers: this Mac is
  signed out. `failed` says the board may not have ended it, so it stays live until it is
  revoked from another of the person's sessions, or for its 30 days.

## An owner's administration

What an owner changes in the console's Settings, Members and Connect a machine, the app
changes too (CC-41), each change confirmed by the person behind Touch ID or the Mac's
password, one at a time, as every write is. Each goes with a **person's session**, never the
Mac's key: the board takes the key for none of them. The settings routes answer a machine
with "… is a person’s decision — sign in to change it." (pow/commitcycle
`apps/api/src/routes/board-config.ts:353-470`), and the identity routes under `/v1` with
"Sign in first." (`routes/identity.ts:250`). Their rows' credential is the person's session,
the one the app hands the core in `session.set` once the person signed in (see "Signing in",
CC-37); while the core holds none for the board's service, every one of these answers that
it was not sent, and why: `failed`, `sent: false`, "Sign in to change pow/cc-app's settings: this
Mac's key cannot, so nothing was sent." Whether the person may is the board's to decide: the
settings, the members and another person's machine are an owner's (`ownersOnly`,
`routes/identity.ts:31-32`), and its refusal is answered word for word: "The repository mode
is an owner’s decision — ask an owner of this organization."

They are rows of the same table, `WRITES`, after CC-38's, CC-37's, CC-40's and CC-39's, the
last, in their own module (`core/src/board/admin-writes.ts`), and a test pins them whole. `board.write` sends the
first ten; **`board.mint`** `{board, action, fields}` the last two, whose answer is secret: it
carries what they made.

| Action | Fields | The request | What the board does |
| --- | --- | --- | --- |
| Choose the repository's mode, `settings.mode` | `mode`, `memory` or `governance` | `PUT /v1/<tenant>/<repo>/mode` with `{"mode": …}` | Stores what the hook enforces (board-config.ts:353-359). |
| Choose the failure policy, `settings.failure_policy` | `policy`: `open`, `closed`, `reads` or `journal` | `PUT …/failure-policy` with `{"policy": …}` | Stores what the hook does when it cannot reach its core (board-config.ts:416-426). |
| Change the PR policy, `settings.pr_policy` | Any of `pr_open`, true or false; `github_repo`, `owner/name`; `credential`, the name of a `CC_*` binding, never a secret | `PUT …/pr-policy` with only the fields given | Stores each, and refuses a GitHub repository another board holds, or one that does not name this board, in its own words (board-config.ts:467-588). |
| Change where a verifier looks, `settings.proof` | Any of `notes` (1,000); `ci_required` (10, 100 each); `add_url` `{label, url}`, https; `remove_url`, a label | `GET …/proof-config` with the key, then `PUT …/proof-config` with the whole, the change made | Replaces the proof settings whole (board-config.ts:389-401): the core reads them first and keeps every address the change does not name, which the app never holds. |
| Change a zone of the board's copy of the zone map, `zones.edit` | `zone`, its id; any of `risk`, `default_policy`, `owner`, an email; `add_paths` and `remove_paths`, 12 globs each | `GET …/zones` with the key, then `PUT …/zones` with the whole map, the one zone changed | Replaces the map whole (board-config.ts:293-330), and answers `{count}`. A member's change that loosens it is refused. With the zone gone from the map, or nothing to change, nothing is sent. The repository's `.zones/zones.yml` is the map's source: the next `cycle sync` puts it back over the board's copy (pow/commitcycle `packages/cli/src/sync.ts:281-296`). |
| Add a member, `member.add` | `email`; `role`, `owner` or `member` | `POST /v1/members/<tenant>` with `{"email", "role"}` | Adds them (identity.ts:474-511). Somebody already in is `done`, with the `note` that nothing changed. |
| Change a member's role, `member.role` | `member`, their user id; `role` | `PUT /v1/members/<tenant>/<member>` with `{"role"}` | Changes it, but never the last owner's (identity.ts:513-536). |
| Remove a member, `member.remove` | `member` | `DELETE /v1/members/<tenant>/<member>` | Removes them, and revokes every machine they paired: the `note` says how many (identity.ts:538-561). |
| Revoke a machine, `machine.revoke` | `machine`, its id in the list: 12 hex digits | `DELETE /v1/machines/<tenant>/<repo>/<machine>` | Revokes its key: one a person paired is theirs or an owner's to revoke (identity.ts:440-457). |
| Confirm a pairing code, `pair.approve` | `code`, `XXXX-XXXX`; `base`, the board's service, while this Mac pairs with a board the core holds no key for | `POST /v1/pair/<code>/approve` with `{"tenant", "repo"}` | Confirms the code into the board, as Connect does in the console (identity.ts:420-427, pairing.ts:109-135): the machine waiting on it collects its key. |
| Make an invite ticket, `pair.invite` | `label` (80) | `POST /v1/pair/invite` with `{"tenant", "repo", "label"}` | A pairing approved as it is made: `cycle connect <ticket>` collects its key, once, within 10 minutes (identity.ts:382-397). |
| Make a connector, `pair.connector` | `label` (80) | `POST /v1/pair/connector` with `{"tenant", "repo", "label"}` | A machine of the board's, as one URL that carries its key: it is listed with the machines, by the `machine` the answer names (CC-82), and revoked there (identity.ts:399-417). |

- **Sent as every write is**: once, on a connection that is not kept, with no redirect
  followed, within 10 seconds, against the board's budget, and one write at a time. The two
  rows that read first read with the key, as the zone map's page does, and that read counts
  against the budget as every read does. The URL is checked twice: under the board, or one
  of these identity routes naming the board's own tenant and repository, and never `/v1/mcp`.
- **The answer** is `done` on a 2xx with `ok: true` (`{count}` for the zone map), `refused`
  with the board's words on a 4xx, `failed` otherwise, as for `board.write`. The session the
  request carried is taken out of the board's words, and a 401 means the board no longer
  takes it: the core forgets it, as for CC-37's decision. A done change
  to the settings reads the board's Settings page again, and one to the zone map its page.
- **What `board.mint` made goes back in its answer, and nowhere else**: not in a log line,
  not in the core's memory once answered. The ticket is a poll token, and the connector's
  URL carries a machine key: each opens the board. The app shows it once, with Copy, and
  forgets it when the sheet closes. Beside the URL, the answer names the connector's
  `machine`, which is not secret (CC-82, "The guided setup" below).

**`admin.read`** `{board, list}` reads one list with the person's session, once each time the
app asks, never retried, within 10 seconds and against the board's budget: the key is never
sent there, since the board answers it "Sign in first." and that 401 would say nothing of the
key. A 401 to the session comes back `refused`, and the core forgets the session.

- `members`: `GET /v1/members/<tenant>` (identity.ts:459-472). `{rows, left_out}` of
  `{user_id, email, role, joined?}`, 200 at most, and `seats`, the board's count.
- `entitlement`: `GET /v1/<tenant>/<repo>/entitlement`, the organization's plan (CC-42), in
  "A task's mentions and the organization's plan" below.
- `machines`: `GET /v1/machines/<tenant>/<repo>` (identity.ts:429-438). `{rows, left_out}` of
  `{id, label, paired_by?, paired_at?, last_seen_at?}`, 200 at most: `id` is the first 12
  hex digits of the key's hash, as the board gives it, never the key; `paired_by` the user id
  of the member who paired it, which the app names from the members list. A revoked machine
  reads nothing, and is left out, as the console leaves it out.

### The guided setup

The console's Welcome walks a person from their AI client to a repository set up for CC: the
client, a connector named after it, the way to add it to the client, the connector's first
call, the setup prompt the client runs, and what the setup wrote (pow/commitcycle
`apps/dashboard/src/views/Welcome.vue`). The Machines page does the same (CC-82), with the
rows above and one read more. The app runs no client and writes no file: the person adds the
connector and runs the prompt in their client, and the client writes the files.

- **The connector** is `board.mint`'s `pair.connector`, labelled as the console labels it,
  `<client> · <repo>` (`apps/dashboard/src/lib/clients.ts`, `connectorLabel`), cut to 80. Its
  answer carries the `url`, as before, and its **`machine`**: the first 12 hex digits of the
  SHA-256 of the URL's token, its last segment, which is the id the board's machines list gives
  every machine (`routes/identity.ts:429-438`) and the one the console derives from the URL it
  holds (`clients.ts`, `connectorMachineId`). The machine id is not secret: the machines list
  shows it to every member, revoking names it, and nothing of the key can be had from it. The
  URL stays where it was: in `board.mint`'s secret answer, then in the sheet that made it, once,
  inside the client's command or file with Copy; never in a log line, the app's defaults, a file
  or another message, and in neither side's memory once the sheet closes.
- **The first call**: once the connector is made, the app reads `admin.read`
  `{list: "machines"}` every 10 seconds while the Studio's window is open, until the
  connector's row has a `last_seen_at`: the board saw it call, and the page says when. Each is
  one request with the person's session, counted against the board's 60 a minute as every
  `admin.read` is: 6 a minute, which with the reader's 19 at most is 25. The reader counts them
  among its 19, as it counts a page's, so a read it would send past 19 waits for room. The app
  stops waiting when the window closes, after 15 minutes without the call, when nobody is signed
  in or the board refuses the read, and when the connector is no longer listed, revoked; the
  page says which, and Wait again or ⌘R waits again, for 15 minutes more. A read that fails
  leaves the list as it was, and the next is tried. A read of the page's own that shows the call
  moves a wait that stopped on to the setup's, which then reads for 15 minutes.
- **What the setup wrote**: **`setup.read`** `{board}` reads `GET /v1/<tenant>/<repo>/setup`
  (`routes/board-reads.ts:215-231`): the three files `cc_setup` hands an agent, rendered by the
  board from the zone map it holds now (`apps/api/src/setup-files.ts`), `.zones/zones.yml`,
  `.zones/board.json` and the block in `AGENTS.md`, and the number of `zones`; none while the map
  holds no zone. It goes with **this Mac's key**, the door `GET zones` has, once each time the
  app asks, under the pages' budget and in line with them (see "Pages"), and nothing of it is
  held once answered: its log line says how it ended and how long it took, never a path or a word
  of the files (`setup read pow/cc-app: read, 41 ms`). Each file is cut to 24,000 code units,
  and `cut` says so; five are kept, and the rest counted in `left_out`. A board that predates
  the route answers it 404: `not_found`, "pow/cc-app does not show what a setup wrote: its
  service predates it." The app reads it as the Machines page shows, with its lists, while
  someone is signed in, as the page shows them only then; and, once the connector called, every
  15 seconds while the window is open, until the map holds a zone or 15 minutes pass: 4 a
  minute, within the pages' share of 5.

`core/protocol/fixtures/setup.read.request.json` and `setup.read.result.json` show a read, and
`protocol/fixtures/setup/` an empty map, a file cut, a board without the route and one that did
not answer; `admin/board.mint.result.connector.json` carries a `machine`.

## Who you are, and a new project or repository

CC-75. Settings' Account tab (CC-77) shows who the person signed in on this Mac is, as the board holds
them now, not as it said when they signed in: their projects, their role in each, and each
project's repositories, every one a board, `<project>/<repo>`. And it makes a project, or adds a
repository to one, as the person, once they confirmed it behind Touch ID or the Mac's password.
A project is what the board calls an organization: the tenant of its boards' addresses. Every
request here carries the person's session, as `authorization: Bearer <session>`, and never a
machine's key, which the board does not take on these routes ("Sign in first.",
pow/commitcycle apps/api/src/routes/identity.ts:250); with no session held for the service,
nothing is sent.

| Method | Request | Credential | What it is |
| --- | --- | --- | --- |
| Who you are, `account.read` | `GET /v1/me` | the person's session | Who the session is: `{user, projects}`, each project with the person's `role` and its `repos` (identity.ts:268-272). |
| A new project, `account.write` `project.create` | `POST /v1/projects` `{"name"}` | the person's session | A new project, whose owner the person becomes; its id is the name's address, with `-2`, `-3`… when that one is taken (auth.ts:441-471). |
| A repository added, `account.write` `project.repo` | `POST /v1/projects/<project>/repos` `{"repo", "name"}` | the person's session | A repository added to a project the person belongs to, which makes the board `<project>/<repo>`: its id is the name's address, and the board shows the name, both what the person typed, as the console sends them (auth.ts:473-486). |

- **`account.read`** `{base}` answers `{status: "read", email, projects, read_at}`: the
  person's address; their projects, 50 at most, in the order the board made them, each
  `{id, name, role, repos}`, `role` `owner` or `member`, and `repos` its repositories, 50 at
  most, each `{id, name}`, every list with the rows it `left_out`; and when the board answered,
  ISO 8601. A name the board does not give is its id. Or `signed_out`, with the `message`, when
  the core holds no session for the service, or the board answered 401: the core forgets the
  session, as for a list of sessions, and the app signs the person out. Or `refused`, with the
  board's `http` and its words, cleared of the session; or `failed`, with the `message`: no
  answer within 10 seconds, a 5xx, or a sign-in in front of the board.
- **The budget.** The app asks while Settings' Account tab shows, every 10 seconds. The core sends
  `GET /v1/me` at most once in 30 seconds for a service, and in between answers what the last
  read brought, which it keeps in memory only, with its `read_at`. A read under way is waited
  for, not sent again. Once a write was sent, the next `account.read` reads at once, so that the
  tab shows what the board holds now. So the Account tab costs the board two requests a
  minute at most, on the person's own ceiling (routes.ts, `BOARD_LIMIT`, 300 a minute), and
  none of a board's 60 here.
- **`account.write`** `{base, action, fields}` sends one write a person confirmed, once, as
  the person signed in at `base`: `project.create` with `{name}`, the project's name as they
  typed it; `project.repo` with `{project, repo}`, the project's id and the repository's name as
  they typed it. A name has something in it, 200 characters at most; the board makes the address
  from it, and refuses one with no letter or digit in its words. It goes one at a time with every
  write to a board, `board.write` and `board.mint`: while one is on its way, it answers `failed`
  and sends nothing. It is never sent again on its own, goes on a connection that is not kept,
  follows no redirect and waits 10 seconds for the board's answer.
- **Its answer**: `{action, status: "done", project: {id, name}}` for a project made, its id the
  address the board gave it; `{action, status: "done", repo: {project, id, name}}` for a
  repository added, `<project>/<id>` the board's address. Or `refused`, with the board's `http`,
  its words, whole, and its `failures`, field by field: a project with no name (400), the
  board's five projects a minute (429), a project the person does not belong to (403), a
  repository the project has already (409). A 401 forgets the session, as any write a person
  makes does, and the app signs the person out. Or `failed`, with `sent`: false when the core
  holds no session for the service, or another write was on its way; true when the board did not
  answer, answered with a 5xx or in a shape this app cannot read, and the `message` says the
  board may have done it. Either way, the next read shows what the board holds.
- **Nothing pairs on its own.** A repository added makes a board this Mac holds no key for. The
  app offers to pair with it, through the pairing that exists ("Pairing"): only once the person
  asks for a code and confirms it does this Mac hold a key for the new board.
- **The log** says which service, which request and how it ended, with the milliseconds:
  `account: dash.commitcycle.com read, 2 projects, 120 ms`, `account: dash.commitcycle.com
  project.create, done, 140 ms`. Never a project's name, the person's address or the session.

## A task's mentions and the organization's plan (CC-42)

Two more reads, each of what the console's board keeps and the app did not show: what other
tasks told a task, and what the organization pays for. The app reads them and decides nothing
with them. It sends no mention and acknowledges none: a mention is one agent's word to
another, and sending or discharging one is orchestration, which stays out.

### A task's mentions

A mention is a fact one task's agent tells another task, through the board: an event on the
task it is addressed to, `result` `unacknowledged`, its `reason` the board's own sentence,
`<from> → <to>: <fact>`, then ` · zone <zone>` and ` · claims checkout <path>` when the
sender named them (pow/commitcycle `apps/api/src/mention.ts`, `renderMention`, `mention`).
An acknowledgement by the task it was addressed to is a second event, `mention_ack`, never an
erasure. `GET tasks/<id>/mentions` (`routes/tasks.ts:830-834`) answers `{mentions}`, those no
acknowledgement discharged, `{t, to_task, zone, actor, reason}` in the order written
(`unacknowledged`), and takes the Mac's machine key: it is advisory, and the board answers it
for a task it does not have with none.

A task's page asks it after each of its reads that worked, the first, a full read and a read
of its parts once a minute (above), as one GET with the board's key, in the room beyond the
pages' five as its related tasks go (CC-35): never in their share, so a page opened after it
shows first. Owed both, a page asks its related tasks first, and its mentions go only while
that room has two requests left, so one is always left for what a person asks next, a Done
task's audit record or an older page of its history. Until the first ends, the page shows
with `mentions` `{"state": "unread"}`. What it meets is the mentions' alone: the page keeps
its state. A refusal, a 404 (a board older than the route: "pow/cc-app has no mentions route
to read."), or an answer in another shape is `{"state": "failed", "message"}`, in the board's
words where it gave some; no answer, a 5xx after the retries or something in front of the
board keeps what the last read of them found. One the board's pause, a refused key or the
budget stopped is asked again once the board takes requests again.

`mentions` `{"state": "read", "rows"}` holds 10 at most, newest first, `{at?, from_task?,
words, by?}`: `at`, when the board wrote it; `from_task`, the task that sent it, from the head
of the board's sentence when it names this task as the one addressed and is an id the app can
open; `words`, the rest of the sentence, word for word, the fact, its zone and the checkout
the sender claims (the board's own "claims": a checkout it never checked), cut to 1,000 and
redacted; `by`, who the board stamped it as, a person's address or `machine:<label>`, 100. A
sentence in another shape is kept whole in `words`, with no `from_task`. A row with no
sentence, and those past the ten, are counted in `left_out`. The board keeps a fact to 500
characters and a checkout to 300 (`mention.ts:164-165`). A page gives up its oldest mentions
last to fit its line, one at a time into `left_out`, and says it was `cut` (above).

### The organization's plan

`GET /v1/<tenant>/<repo>/entitlement` (`routes/board-reads.ts:382-397`,
`apps/api/src/entitlement.ts`) answers a person the organization's plan, and a machine's key
403, on purpose: "The plan is a person’s to read — sign in. A machine token is refused here on
purpose: nothing may carry billing state down to where the hook reads (D-10)." So the core
never sends it the key. `admin.read` `{board, list: "entitlement"}` reads it with the person's
session, as the other lists, under the same rules (above): once each time the app asks, never
retried, within 10 seconds and against the board's budget. With no session it answers
`signed_out`, "Sign in to see pow's plan: the board shows it to a person, never to this Mac's
key.", and sends nothing; a 401 comes back `refused`, and the core forgets the session.

Read, `entitlement` is `{plan, team, free, notice?}`, as the board gives it, cut:

- `plan`: `solo` (Solo mode, the free tier, which an organization that never paid is in),
  `team` (the Team plan), or `lapsed` (a Team plan not paid again). Any other is `failed`.
- `team` (10): each capability of the Team plan, `{capability, open}`, in the board's order:
  `members-past-the-first`, `cross-person-approvals`, `audit-across-people`, `required-check`.
  `solo` and `lapsed` open none.
- `free` (12): what no plan stands in front of, by the board's names: `board`, `cycle-start`,
  `grant-issue`, `layer-2-enforcement`, `layer-3-advisory`, `agent-to-human-approvals`,
  `audit-record`.
- `notice?`, on a lapse only, the board's banner, word for word: `{headline, changed,
  unchanged, action}`, each 600. One the board gives in part is left out.

Names are 60 at most, redacted. The app shows the plan on the Settings page while a person
is signed in; signed out, the page says how to sign in, and the core is not asked.

`core/protocol/fixtures/admin/` holds `admin.read.request.entitlement`, and its answers on
the Team plan, on a lapse and signed out; `page.view.result.json`'s task carries a mention.

## This Mac's sessions

`sessions.view` (CC-52) answers `{revision, view}`, or `{revision, unchanged: true}` when the
request's `revision` is the view's current one: the first 16 hex digits of the SHA-256 of the
view's JSON, as for a board's view. The sessions are this Mac's Claude Code sessions, not a
board's: the core learns them on the Mac and sends the board nothing of them, so they cost no
board's budget.
Since CC-65 they are its Codex sessions too ("Codex's sessions", below).

Nothing of it starts before the first `sessions.view`. Then the core opens the hooks' socket,
starts the app's herdr-core, and, once a request names `claude`, reads `claude agents --json`.
Each answer comes at once with what the core holds, after waiting 1.5 seconds at most for
the reads it was due; a read still under way lands in a later answer. The app asks every 2
seconds while its window is open, naming the claude it found or the person chose. While the
window is closed (CC-67), it asks every 5 seconds, naming no claude, while the Island shows or
a paired board's Questions notifications are on, and not at all otherwise: the core then runs
no `claude agents --json`, so a Claude Code session's state comes from the hooks alone, and
without them no question of Claude Code's is learned while the window is closed; a Codex
session a start of CC's runs tells its state in its herdr-core terminal, as with the window
open ("Codex's sessions"). As the app then asks from its launch,
the core opens the hooks' socket and starts the app's herdr-core at launch, not when the window
first opens. A `claude` that is not an absolute path to a program named `claude` is
`invalid_params`.

Three sources, none of which writes anything of the person's:

- **The hooks.** Claude Code runs `cc-hook <socket>`, which the app carries beside the core,
  for each hook the core relies on (docs/proofs/claude-code-hooks.md). cc-hook sends the
  socket one line, `{v: 1, event, session_id, cwd, tool?, notification?, pid}`: the event, the
  session's id and folder, `AskUserQuestion` or `ExitPlanMode` when it is about to use one,
  the notification's type, and the process that ran it, Claude Code's own. No other value of
  the hook's input leaves cc-hook, and a line that is not exactly one is dropped. It prints
  nothing and exits 0 within 2 seconds, whatever happens. The socket is `hook.sock` in
  `cc-for-mac`, a folder of this Mac user's own at mode 0700 under the core's `TMPDIR`: the
  core makes it at 0700 when it is not there, and refuses it, changing nothing, when it is a
  link, is not a folder, belongs to another user or lets anyone else in. The core removes the
  socket when it exits. `hooks` is `{status: "listening", socket}`, or `{status: "failed",
  message}` saying why.
- **`claude agents --json`**, run from the claude the request names, by that path, with
  those two arguments and no other, from `/`, with `HOME`, `PATH=/usr/bin:/bin`,
  `NO_COLOR=1` and `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1` and nothing else: at the
  first request that names it, and every 30 seconds after while the app asks. It adds the
  sessions no hook reported, matched to the ones the core holds by their session id, else by
  their process, so that none is listed twice. A request that names no claude stops it: the
  core runs no claude, and the sessions only the list knew leave the view. `agents` is
  `{status: "polling"}`, `{status: "off", message}` while the last request named no claude,
  or `{status: "failed", message}`.
- **The app's herdr-core**, `herdr-core` beside the core in `Contents/MacOS`, hc 0.1.23
  (docs/proofs/herdr-core.md). The core starts it, or finds it running, with an environment
  it builds whole: `HC_SESSION=cc-for-mac`, a core of its own beside any of the person's;
  `SHELL=/bin/zsh`; `HOME`, `TMPDIR` and the locale from the core's; the system's `PATH`;
  the account's `USER` and `LOGNAME`; `XDG_STATE_HOME` and `XDG_DATA_HOME` in
  `~/Library/Application Support/CC for Mac/herdr/`; `XDG_CONFIG_HOME`, the bundle's
  `Contents/Resources`, whose `herdr-core/config.toml` turns notes off; and `HC_SOCKET`,
  `hc.sock` in the core's folder under `TMPDIR`, which keeps the socket's path under the 103
  bytes macOS allows. hc makes what it needs in those folders. The core says `hello` at
  generation 1, refuses a herdr-core that is not 0.1.23, and lists the terminals with their
  labels and parent, and since CC-60 starts a terminal for a session the person confirmed
  starting ("Starting a session"): it calls nothing else, attaches to no terminal and sends
  nothing into one. It never stops it either, so the terminals outlive the app. `herdr` is `{status}`:
  `starting`, `running`, `missing` when the bundle has no herdr-core beside the core, or
  `failed`, with `message` saying why, tried again a minute later. With `running`, once
  herdr-core has listed its terminals, `terminals` counts the live ones (CC-57): those that
  run on when the app's window closes, and when the app quits.

The view is `{sessions, herdr, hooks, agents}`. `sessions` is a list, `{rows, left_out}`: at
most 50 sessions, the newest state first, and how many it left out. An ended session stays
10 minutes.

| Field | What it is |
| --- | --- |
| `id` | Claude Code's session id; for a session the list gave without one, `pid:<its process>` or `agent:<its short id>`; for Codex's, `codex:<its process>` (CC-65). |
| `engine` | `claude`, or `codex` for Codex's (CC-65). |
| `cwd` | The session's folder, 1,024 at most. |
| `branch?` | The branch its folder's checkout is on, read with `/usr/bin/git -C <cwd>` `rev-parse --show-toplevel` and `symbolic-ref --short -q HEAD`, with none of the person's git settings. |
| `board?` | `tenant/repo`, as the checkout's `.zones/board.json` names it: the one file of a checkout the core reads, and none when it or `.zones` is a link, or it holds more than 16 KiB. |
| `task?` | The task the branch binds on that board, by the board's own parser (pow/commitcycle `packages/contracts/src/branch.ts`): `task/`, `spike/`, `fix/` or `feat/`, then the task's id. A session on main, or on a branch that binds none, has no task: it is a Lead. |
| `started_by` | `cc` when the herdr-core terminal it runs in carries the label the core puts on its own (`cc-for-mac=session`); `lead` when the session it was started from has no task, found through herdr-core's parent terminal, else through its processes' parents (`/bin/ps`); else `you`. |
| `lead?` | With `lead`: that session's `id`. |
| `terminal?` | The herdr-core terminal it runs in, as `t7`. |
| `state` | `started`, `working`, `waiting`, `turn_ended` or `ended`, below; or, for a Codex session nothing reports, `not_reported` (CC-65). |
| `waiting_for?` | With `waiting`, when known: `permission`, `question`, `plan` or `form`; or, for Codex's, `auth`, a sign-in (CC-65). |
| `since` | When it took that state. |
| `pid?` | Its process. |
| `name?` | Its name, when Claude Code's list gives one; 120 at most. |
| `heard_from` | `hooks` once a hook told of it, else `agents`. For Codex's (CC-65): `hooks` once its notify told of it, else `herdr` in the app's own terminal, else `processes`. |

| State | From the hooks | From the list |
| --- | --- | --- |
| Started, `started` | `SessionStart` | |
| Working, `working` | `UserPromptSubmit`, `PostToolUse`, `PostToolUseFailure`, `PreToolUse` of another tool | `status` `busy`; `state` `working` |
| Waits for you, `waiting` | `PermissionRequest` (permission), `PreToolUse` on `AskUserQuestion` (question) and on `ExitPlanMode` (plan), `Elicitation` (form) | `status` `waiting`, with `waitingFor` `permission prompt`, `sandbox request` or `worker request` (permission), `input needed` (question) or `dialog open` (form); `state` `blocked` |
| Turn ended, `turn_ended` | `Stop`, `StopFailure`, `Interrupt` | `status` `idle`; `state` `done` |
| Ended, `ended` | `SessionEnd` | neither, or `state` `failed` or `stopped` |

A `Notification` is a hint, not a state: `permission_prompt` reads as waiting for a
permission, `elicitation_dialog` as a form and `idle_prompt` as a turn ended, but only for a
session no hook has placed yet. The list places only the sessions the hooks have not: the
hooks are fresher. A session the list alone knew ends when the list no longer holds it, and
any session ends once its process has gone, read with `ps` after it was last heard from.

### Codex's sessions

CC-65 lists Codex's sessions beside Claude Code's, `engine: "codex"`, each bound to its
branch, board and task by its folder as Claude Code's are, and told apart by who started it
the same way. Three sources tell of one; none writes anything of the person's, and none reads
Codex's own files:

- **The app's herdr-core's terminals the core started for Codex** ("Starting a session"),
  which carry the label `cc-for-mac.engine=codex` beside the others. Of those, and of no
  other, the core keeps the folder herdr-core started the program in and the state Codex
  reports in its terminal (docs/proofs/codex.md): the state, a wait's kind, the turn counter
  and when the state last changed; never the terminal's screen, title or argv, or the state's
  own words. The session's `id` is `codex:<the terminal's process>`, `started_by` is `cc`, and
  `heard_from` is `herdr`; it has ended once the terminal has finished.
- **Codex's notify.** A session the app starts gives Codex `cc-hook` and the hooks' socket as
  its notify program, which Codex runs after each turn it completes with the turn's payload as
  one more argument: `cc-hook <socket> <payload>`. Given that second argument, cc-hook reads no
  stdin and sends the socket one line, `{v: 1, engine: "codex", type, thread_id?, turn_id?, cwd,
  pid}`: the payload's `type`, which must be `agent-turn-complete`; its `thread-id` and
  `turn-id`, each when it is an id; its `cwd`, an absolute folder; and the process that ran it,
  Codex's own. Nothing of the conversation (`input-messages`, `last-assistant-message`), and
  nothing else of the payload, leaves cc-hook, and a line that is not exactly one is dropped.
  It prints nothing and exits 0, giving up 1.5 seconds after it started, whatever happens.
  Given one argument, cc-hook is Claude Code's hook, as above. The session whose process ran
  it, or the nearest above it (npm's codex is node, which runs Codex's own program), has ended
  its turn, and `heard_from` is `hooks`; a reading of herdr-core's that reports no state, or
  one from before that turn's end, does not take it back.
- **`ps` and `lsof`**, for a Codex session the app did not start: `/bin/ps -A -o pid= -o
  ppid= -o comm=` names each process whose program is named `codex`, or `codex-` and more as
  npm's install has named it for each system, the names a host's are told by (CC-64), and lsof
  (`/usr/sbin/lsof` on the Mac, `/usr/bin/lsof` elsewhere) tells the folder it works in, run
  as `lsof -w -n -P -a -d cwd -F n -p <processes>` with `PATH=/usr/bin:/bin` and `LC_ALL=C`,
  within 5 seconds and 256 KiB, for 50 processes at most, and again 10 seconds later for one
  it did not answer for. One under another codex is that one's; one in the app's own Codex
  terminal is that session; one the system's first process holds, as Codex's own daemon is, is
  no session. Its `id` is `codex:<its process>`, its state is `not_reported` while it runs,
  since nothing reports more of it, and it has ended once its process has gone; `heard_from` is
  `processes`. It is listed only while its folder is in a board's checkout or one of its
  worktrees.

| State | From herdr-core's terminal | From notify, `ps` and `lsof` |
| --- | --- | --- |
| Started, `started` | listed with no state reported yet, or `idle` before a turn ended | |
| Working, `working` | `working` | |
| Waits for you, `waiting` | `blocked`, with `permission`, `question` or `auth` (a sign-in) when Codex says | |
| Turn ended, `turn_ended` | `done`, `error`, or `idle` once a turn ended | notify's `agent-turn-complete` |
| Not reported, `not_reported` | | a codex `ps` names, in the folder `lsof` tells |
| Ended, `ended` | the terminal has finished | its process has gone |

`core/protocol/fixtures/sessions.view/` holds the first answer, one that is unchanged, one
with every source failing, and a request that names no claude.
CC-65 adds one with Codex's sessions, `codex.result.json`: started through CC and waiting for
a sign-in, its turn ended as notify told, and one the app did not start, not reported.

## A board's checkout on this Mac

`checkout.check` (CC-57) answers whether a folder the person chose in the app, `path`, is
the top folder of a git checkout whose `.zones/board.json` names `board`. The app keeps the
answer's `checkout` as that board's checkout on this Mac; the core keeps nothing, and the
board is asked nothing, so it needs no key.

The core reads the folder as it reads a session's folder: a stat says it is a folder, then
`/usr/bin/git -C <path>` `rev-parse --show-toplevel --show-prefix`, with the environment
and limits of "This Mac's sessions", says where the checkout's top folder is and the
folder's place under it; then the top folder's `.zones/board.json`, the one file of a
checkout the core reads, names the board, under the same rules as a session's `board`.
So a checkout it accepts is one whose sessions it binds to that board. It writes nothing.

| Answer | When |
| --- | --- |
| `ok`, with `checkout` | The folder is a checkout's top folder, and its `.zones/board.json` names `board`. `checkout` is the top folder as git names it, every link on the way resolved. |
| `refused`, `reason: "not_a_folder"` | Nothing is there, or it is not a folder. |
| `refused`, `reason: "not_a_checkout"` | git finds no checkout there (it ends with 128): no repository, or the inside of a `.git`. |
| `refused`, `reason: "not_top_level"`, with `top` | The folder is inside a checkout, not its top folder: `top` is. |
| `refused`, `reason: "no_board"` | The checkout has no `.zones/board.json` the core reads: none, a link, larger than 16 KiB, or naming no board. |
| `refused`, `reason: "other_board"`, with `names` | Its `.zones/board.json` names another board: `names`. |
| `failed`, with `message` | git could not say: it did not answer within 5 seconds, or it ended another way, as `/usr/bin/git` does on a Mac without the command line tools. |

A `path` that is not absolute, or holds a line break, is `invalid_params`.
`core/protocol/fixtures/checkout.check/` holds a refusal of each kind and a failure.

## Starting a session

`session.start` (CC-60) starts a scoped task's session through the gate, in a sibling
worktree of the board's checkout on this Mac, cut from origin's main. It is a write the person
confirmed, as `board.write` is: the app sends it only from its confirmation sheet, behind
Touch ID or the Mac's password, one at a time, and the core runs one start at a time. A start
that comes while one is under way is refused, `reason: "busy"`, and nothing of it runs. It
asks the board nothing itself: `cycle start` does, on the person's own cycle login.

The request names the `board`, the `task` (`CC-60`), the board's `checkout` on this Mac as
`checkout.check` accepted it, and the `claude` and the `cycle` the app names: absolute paths to
programs of those names. Since CC-65 it names `codex` in `claude`'s place to start a Codex
session ("A Codex session", below): one or the other, never both. The worktree is `<the checkout's parent>/<the checkout's name>-<task>`,
so `/Users/someone/code/cc-app-CC-60` for the checkout `/Users/someone/code/cc-app`. Two
requests that are not a plain start, never both:

- `skip_fetch: true` starts from the origin/main the checkout already has, without fetching. The
  app offers it only after a fetch failed, and sends it only once the person confirmed it again,
  behind Touch ID or the Mac's password: never on its own.
- `again: true` starts claude again in the worktree the core cut, for a task In Progress whose
  worktree holds no session, and runs nothing else.

The app asks with `timeout_ms: 60000`; the core's own steps end within 55 seconds, each within
what is left, so that its answer comes first.

**Before anything runs**, the core checks, in order, and refuses in words (`status:
"refused"`, `step: "check"`, with the `reason`):

| What it checks | The refusal |
| --- | --- |
| The claude's path has no `=`, which `/usr/bin/env` would read as a variable | `claude_path` |
| The checkout is still the board's top folder: `checkout.check`, read as CC-57 reads it | `checkout`, with the check's words; `failed` when git could not say |
| No session that is not over works in the worktree or under it, as `sessions.view` sees it after the reads it was due: one session per checkout | `holds_session` |
| A start: nothing at all is at the worktree's path, which the core looks at with a stat | `worktree_exists` |
| A start again: the worktree is a folder | `no_worktree` |
| A start again: it is a checkout's top folder, its `.zones/board.json` names the board, and its branch binds the task, read as a session's folder is | `not_the_task` |
| The app carries `cc-hook` beside the core | `no_hook` |
| The core listens on the hooks' socket ("This Mac's sessions") | `hooks` |
| The app's herdr-core runs, started or started again if it must be | `herdr` |

**Then each step**, each by its absolute path, in an environment the core builds whole, with
stdin empty and a time limit; a step that fails or refuses ends the start there:

| Step | What runs | Its environment |
| --- | --- | --- |
| Fetch, `fetch` | `/usr/bin/git -c core.fsmonitor=false -c core.hooksPath=/dev/null -c maintenance.auto=false fetch origin main`, in the checkout, 30 seconds at most | The one git the core runs with the person's own git settings, for their credentials: their `HOME`, so that `~/.gitconfig` and the system's settings are read (Apple's git keeps its `osxkeychain` credential helper in the system's), `PATH=/usr/bin:/bin`, `LC_ALL=C`, `GIT_TERMINAL_PROMPT=0`, `GIT_OPTIONAL_LOCKS=0`, and `SSH_AUTH_SOCK` when the app handed the core one. |
| Worktree, `worktree` | `/usr/bin/git -c core.fsmonitor=false -c core.hooksPath=/dev/null worktree add --detach <worktree> origin/main`, in the checkout, 20 seconds at most | None of the person's settings, as every git of "This Mac's sessions": `PATH=/usr/bin:/bin`, `LC_ALL=C`, `GIT_CONFIG_NOSYSTEM=1`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_TERMINAL_PROMPT=0`, `GIT_OPTIONAL_LOCKS=0`, `GIT_PAGER=cat`, `HOME=/var/empty`. |
| The gate, `gate` | `<cycle> start <task>`, in the worktree, 40 seconds at most | `HOME`, whose `~/.commitcycle` holds the person's own cycle login; `PATH`, cycle's own folder then the system's, since npm's cycle starts through `#!/usr/bin/env node` with node beside it (the core does not read cycle's file to tell); `TMPDIR`, the locale, and the account's `USER` and `LOGNAME`. |
| claude, `claude` | herdr-core's terminal, in the worktree: `/usr/bin/env -i <the variables> <claude> --settings <the hooks>` | Exactly these, and nothing of herdr-core's own: `HOME`, `PATH` (claude's folder, cycle's, then the system's), `SHELL` (`/bin/zsh` on the Mac, `/bin/sh` elsewhere, as herdr-core's own), `TERM=xterm-256color` and `COLORTERM=truecolor`, as herdr-core gives every terminal, `TMPDIR`, the locale, `USER` and `LOGNAME`. `/usr/bin/env -i` clears the environment herdr-core hands every terminal (its `XDG_*` and `HC_*` variables), which `terminal.run`'s own `env` can only add to. |

A start with `skip_fetch` runs the last three; a start again runs the last alone: no fetch, no
worktree, no cycle.

No git the core runs runs a hook or an fsmonitor of the repository's: each is given `-c
core.fsmonitor=false -c core.hooksPath=/dev/null` first, the read-only ones of "This Mac's
sessions" and `checkout.check` among them. `core.hooksPath=/dev/null` keeps the fetch's
reference-transaction hook and the worktree's post-checkout one from running, and
`maintenance.auto=false` keeps the fetch from leaving maintenance running in the background,
past its limit. Only the fetch reads the person's git settings; when it reads where the
checkout's origin/main is after a failed fetch, the core runs `/usr/bin/git -c
core.fsmonitor=false -c core.hooksPath=/dev/null rev-parse --verify -q
refs/remotes/origin/main^{commit}` with none of them. The core has no controlling terminal, so
neither git nor ssh can ask the person anything: a fetch that needs a password, a passphrase or a
new host's key fails, in git's words. A repository whose files are in Git LFS gets LFS's pointer
files in the new worktree, since the worktree's git reads none of the person's settings, LFS's
filter among them.

`SSH_AUTH_SOCK` reaches the core from the app as an absolute path on one line, or not at all,
and the core hands it to git's fetch and to `/usr/bin/ssh`'s read of the hosts the person names
(CC-64, see "Sessions on an SSH machine"), and to no other program: not to cycle, herdr-core or
claude.

The terminal carries the labels `cc-for-mac=session`, `cc-for-mac.board=<board>` and
`cc-for-mac.task=<task>`, has no parent and sends no notes. `--settings` is one JSON string of
hooks and nothing else: for each event the core relies on (`src/hook/message.ts`), and for
`PreToolUse` on `AskUserQuestion` and on `ExitPlanMode` and `Notification` on its three types,
a `command` hook in exec form, `cc-hook` with the hooks' socket as its one argument, a timeout
of 2 seconds and `async: true` on every event but `Interrupt`. They merge with the person's own
settings, and replace none. No prompt goes in the argv and no file is written: the session finds
its task in `CLAUDE.local.md`, which `cycle start` writes. Claude Code holds back every hook in a
folder the person has not trusted, so a new worktree's session tells the core nothing until the
person answers Claude Code's question about it in the terminal; until then only `claude agents
--json` lists it. A hook on `ExitPlanMode` changes what `/plan` does in the sessions it reaches
(docs/proofs/claude-code-hooks.md), which are only those the app starts.

**The answer:**

| Answer | When |
| --- | --- |
| `started`, with `worktree` and `terminal` | herdr-core runs claude in its terminal `terminal`, as `t3`. `branch` is the worktree's branch, read with git after the gate, and `printed` is what `cycle start` printed. The session shows in `sessions.view` once its hooks or `claude agents --json` tell of it, `started_by: "cc"`. |
| `refused`, `step: "check"`, with `reason` | The core's own check refused it, above: nothing ran. |
| `refused`, `step: "gate"` | `cycle start` ended other than 0: the gate refused, or cycle could not ask it. `printed` is what it wrote on stdout, then on stderr, as it printed them, 4,000 characters at most. The worktree is kept. |
| `failed`, `step: "fetch"` | git's fetch ended other than 0, or did not finish in time: nothing was made. `printed` is git's first 20 lines, as it printed them; `origin_main` is the commit the checkout's origin/main is at, when it has one, which a start with `skip_fetch` would begin from. |
| `failed`, with another `step` | A step could not do its part: git's worktree add ended other than 0 or did not finish in time (`printed`, git's first lines), cycle did not finish in time, there was no time left to start the next step, or herdr-core refused to start the terminal (`printed`, its words). `step: "check"` when git could not read the checkout. |

`message` is the core's own sentence, 500 characters at most. Every answer after the checkout's
check names the `worktree`. Whatever happened, the core removes nothing: a worktree a start cut,
or that git left after a failure, stays where it is, and the person decides what becomes of it.
The core never stops a session either, and never types into one.

A `cycle` that is not an absolute path to a program named `cycle`, a `claude` not one to a
program named `claude`, or a request with both `again` and `skip_fetch`, is `invalid_params`.
`core/protocol/fixtures/session.start/` holds a start again and a start with `skip_fetch`, and an
answer of each kind: started again, refused by each of four checks and by the gate, and failed at
the fetch and at claude.

### A Codex session

CC-65 starts a Codex session through the same gate, with the same checks and steps, when the
request names `codex`, an absolute path to a program named `codex`, in `claude`'s place. A
request that names both, or neither, or a `codex` that is not one, is `invalid_params`. The
app sends it only from the same confirmation sheet, behind Touch ID or the Mac's password.

- The first check refuses a codex whose path has `=`, `reason: "codex_path"`.
- The last step is `codex`: herdr-core's terminal, in the worktree, `/usr/bin/env -i <the
  variables> <codex> --no-daemon -c 'notify=["<cc-hook>","<the hooks' socket>"]' -c
  'history.persistence="none"' -c check_for_update_on_startup=false`, each `-c` value one
  argument, with the environment claude's step gets, `PATH` with codex's folder first. No
  prompt, no `--trust`, and no sandbox or approval flag: the person answers Codex in the
  terminal. notify is cc-hook ("Codex's sessions"), and replaces the person's own notify for
  that session alone; history is not kept; the update check does not run.
- The terminal carries `cc-for-mac.engine=codex` beside the three labels, which Claude Code's
  terminals do not.
- The core writes nothing under Codex's home, `~/.codex`: no setting, no trust and no hook. What
  Codex itself writes there, its session's log among it, is Codex's.
- The answer `started` carries `engine: "codex"`, which Claude Code's does not; `failed` at the
  last step is `step: "codex"`. The session shows in `sessions.view` once herdr-core lists its
  terminal, `started_by: "cc"`.

`codex.request.json` and `codex-again.request.json` are a start and a start again, and
`started-codex.result.json`, `failed-codex.result.json` and `refused-codex-path.result.json`
their answers.

## Hand in, close and send back in the task's own worktree

CC-62 runs a close or a send-back of a task In Review as cycle, in the task's own worktree on
this Mac, the way the person would in their terminal: once, after Touch ID or the Mac's
password, one at a time with the board's writes. CC-83 runs a hand-in of a task In Progress the
same way, so that the board gets the files the branch changed with the note, as it does when
the person hands in from their terminal; without a worktree, a hand-in goes through
`board.write` as before, with the note alone. The core finds the worktree with git, runs the
one cycle command the move is there, and answers with what cycle printed. None of the three
methods asks the board anything, so none needs a key: cycle answers on the person's own login.

`worktree.find` answers which worktree of `checkout`, the board's checkout as `checkout.check`
accepted it, has `branch`, the task's, checked out. `branch` is a task's branch as the board
binds it (see "This Mac's sessions"), and a worktree has it when git's `branch` line for it
names exactly `refs/heads/<branch>`: a worktree on a detached HEAD has it never, whatever
commit it is at. The core reads it with one command, `/usr/bin/git -c core.fsmonitor=false -c
core.hooksPath=/dev/null -C <checkout> worktree list --porcelain -z`, in the environment of
"This Mac's sessions", the person's settings ignored, within 5 seconds and 256 KiB. It writes
nothing, and runs no hook:

| Answer | When |
| --- | --- |
| Found, `found`, with `worktree` | One worktree has the branch checked out, its folder is there, and its `.zones/board.json` names `board`. `worktree` is its top folder, as git names it. |
| Not found, `reason: "no_worktree"` | No worktree of the checkout has the branch checked out. |
| Not found, `reason: "several"` | More than one has: git allows it only when told to, and which is the task's own is not git's to say. |
| Not found, `reason: "gone"`, with `worktree` | git lists the worktree, but its folder is not there. |
| Not found, `reason: "no_board"` or `"other_board"`, with `worktree` | Its `.zones/board.json` names no board the core reads, or another, `names`: cycle there would not answer to `board`. |
| Not found, `reason: "not_a_checkout"` | The checkout is not there, or git finds no repository in it (it ends with 128). |
| Failed, `failed`, with `message` | git did not answer within 5 seconds, ended another way, or listed more than 256 KiB. |

`cycle.run` sets one cycle command going in `worktree`, and `cycle.wait` answers how it
ended. Its `action` is `task.close`, `task.send_back` or `task.hand_in`, and its `fields` are
those of the same move in `board.write`:

| Action | The command |
| --- | --- |
| Close, `task.close`, with `evidence` and, when given, `override` | `<cycle> verify --close`, then `--evidence <link>` for each link, in order, then `--override <reason>` once when given. |
| Send back, `task.send_back`, with `reason` | `<cycle> start <task> --reason <reason>`. |
| Hand in, `task.hand_in`, with `note` (CC-83) | `<cycle> submit --note <note>`: the note whole, its lines and all, as the one argument after `--note`. |

- **Which cycle, and where.** `cycle` is the absolute path of the cycle the app names, a
  program named `cycle`. The core finds the worktree again first, in `checkout`, for
  `branch`, and runs cycle only when it is still `worktree`; `branch` binds `fields.task`, or
  the request is `invalid_params`. cycle starts in `worktree`, and its stdin is `/dev/null`:
  it reads nothing.
- **Its environment, built whole.** `HOME`, the core's, where cycle keeps the person's login;
  `PATH`, cycle's own folder and then `/usr/bin:/bin:/usr/sbin:/sbin`, as an install of cycle
  starts with `#!/usr/bin/env node` and keeps that node beside it; and `LC_ALL=C`. Nothing
  else: no `CC_*` variable, no key and no session of the app's, nothing of the app's or the
  core's own environment. cycle runs git itself, as it does in the person's terminal.
- **Each value is an argument of its own**, never a shell's text, trimmed. cycle takes the
  argument after a flag as that flag's value, whatever it looks like: a note that starts with
  `--` is the note. A hand-in's `note` is held to what the board keeps of one, at most 20,000
  characters, as `board.write`'s is, and must say something. A value that holds a NUL, which no
  program's argument can carry, is `invalid_params`, and the refusal does not repeat it:
  nothing is run.
- **Set going, then waited for.** A close can take minutes: it checks the diff, can run the
  task's checks, mirrors the task's events and asks the board; a hand-in reads the files the
  branch changed with git, mirrors the task's events and asks the board. `cycle.run` answers
  once cycle is set going, `running`, with the `run` it is, an id of the core's; or `failed`,
  `ran: false`, when it was not: the worktree changed, the core knows no `HOME`, or another
  decision is on its way to a board. `cycle.wait` `{run}` answers how it ended once it has;
  until then it waits, and when its `timeout_ms` runs out it is answered `timeout`, and cycle
  runs on: the app asks again. The answer that carries the end takes it, and the core forgets
  the run. A run the core does not hold, as after it started again, is `unknown`: cycle may
  have done it. The core holds one run at a time, and no decision goes to a board while it
  runs.
- **How it ends.** `done` when cycle ended with 0; `refused`, with its `exit`, when it ended
  with another, whether it refused before asking the board or the board refused it: the core
  does not tell them apart, and the app shows cycle's words, which do. Each carries `stdout`
  and `stderr` as cycle printed them, but for anything shaped like a machine key or a poll
  token, which is cut out as everywhere; at most 32,000 characters of each, with `cut: true`
  when cycle printed more, past which it runs on and the core drops the rest. `failed`, `ran:
  false`, when the program could not be started; `ran: true` when it did not end on its own,
  as it may then have done the move: the core ends it after **10 minutes**, and as the core
  stops.
- **What the core writes: nothing.** cycle writes what it writes when the person runs it: a
  close's audit record and the task's record in the worktree, which the person commits. A
  hand-in writes, on the board, the task In Review with the note, the files the branch changed
  since its fork point with main, and the task's events; and in the worktree, the task's record
  moved to In Review, unless the board keeps the records, committed on the task's branch with
  AGENTS.md's CC block when cycle settles it, as `cycle submit` commits them; the task's grant
  file removed; the task's block of `CLAUDE.local.md` cleared; and cycle's own state under
  `.zones/state`. It pushes nothing and opens no pull request.
- Done, or ended without saying, the board's next read comes soon and the task's page reads
  again, when the core holds a key for the board.

`core/protocol/fixtures/worktree.find/` holds an answer for each reason and a failure;
`core/protocol/fixtures/cycle.run/` a close without evidence, a send-back, a hand-in with its
note, cycle not set going as the worktree changed, and as another decision was on its way;
and `core/protocol/fixtures/cycle.wait/` a refusal before the board was asked, one of the
board's, a send-back done, a hand-in done and one the board refused, cycle not started, cycle
stopped at its limit, and a run the core does not hold.

## Sessions on an SSH machine

`hosts.view` (CC-64) answers `{revision, view}`, or `{revision, unchanged: true}` when the
request's `revision` is the view's current one, as `sessions.view` does. The view is
`{hosts}`: each host the request named, in its order, with its claude and codex sessions as
the core last read them. They are the host's, not a board's: the core reads them through
`/usr/bin/ssh`, binds them to a board and a task as it binds this Mac's, and sends the board
nothing of them.

A request names 10 `hosts` at most, each an alias of the person's ssh config or a host's
name, with a `user@` before it or not: letters, digits, `.`, `_` and `-`, neither part
starting with a dash or a dot, 255 characters at most. Any other is `invalid_params`, and
the core runs nothing. The core forgets every host the last request did not name, and reads
none of them.

**When.** Nothing is read before a request names a host. Then each request starts the read
of the named host whose last read ended longest ago, once it ended 10 seconds ago or more,
unless a read is under way: one host at a time, never two reads at once. The answer waits
1.5 seconds at most for that read; a read still under way lands in a later answer. The app
asks every 2 seconds while its window is open, and not at all while it is closed, so a host
is read about every 10 seconds while the window is open, and never more often. It is read
less often when more than five hosts are named, as a request starts one read at most, and
while another host's read runs to its 15 seconds.

**How.** The core runs `/usr/bin/ssh` by that path, from `/`, with stdin closed and an
environment it builds whole: `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, and `HOME` and
`SSH_AUTH_SOCK` from the core's own when the app hands them, each an absolute path on one
line. Its arguments are fixed but for the host, which is one argument of its own after
`--`, never part of a shell string on the Mac:

```
/usr/bin/ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o UpdateHostKeys=no
  -o ControlMaster=no -o ControlPath=none -o ConnectTimeout=5 -o ClearAllForwardings=yes
  -o PermitLocalCommand=no -o ForwardAgent=no -o ForwardX11=no -o RemoteCommand=none
  -T -- <host> <command>
```

So nothing asks: no password, no passphrase, no host key to take. ssh offers the keys the
agent holds and those the person's config names, and goes on only with a host key the
person keeps already, adding and changing none. No connection is shared or kept, the
forwardings the config names are cleared, the agent's and X11's too, which
`ClearAllForwardings` leaves, and no command runs on the Mac. A `RemoteCommand` the config
names is set aside: ssh would otherwise refuse to run the one command. ssh reads the
person's own `~/.ssh/config` and `known_hosts`, from the home the password database names:
OpenSSH looks for them there, not in `HOME`. The core and the app read neither, and nothing
is written to `~/.ssh`. A command the person's config names, a `ProxyCommand` say, runs with
that `PATH`, so a program elsewhere is named by its absolute path. A read that has not ended
within 15 seconds is ended, and so is one whose answer passes 1 MiB.

**What runs on the host.** `<command>` is one line, the same for every host:
`exec /bin/sh -c '<program>'`, which any login shell reads the same, sh, bash, zsh, fish or
csh. The program is a constant of the core (`core/src/sessions/hosts.ts`), POSIX sh that
dash, bash as sh and a Mac's bash 3.2 run, with `PATH=/usr/bin:/bin:/usr/sbin:/sbin` and
`LC_ALL=C`. It:

- lists every process with its parent, once: `ps -A -ww -o pid= -o ppid= -o uid= -o etime= -o comm=`;
- for each of the login user's processes named `claude`, `codex` or `codex-…`, finds its
  folder: on Linux from `/proc/<pid>/cwd`, on macOS with `lsof -a -d cwd -p <pid> -Fn`;
- for each folder, asks git for its checkout's top folder and branch, with
  `git -c core.fsmonitor=false -c core.hooksPath=/dev/null -C <folder>` `rev-parse
  --show-toplevel` and `symbolic-ref --short -q HEAD`, with none of the person's git
  settings, locks or prompts; on a Mac, `/usr/bin/git` when the command line tools are
  there, else Homebrew's, else none;
- reads the top folder's `.zones/board.json` when neither it nor `.zones` is a link, and
  no more of it than 16 KiB and a byte.

It writes nothing, runs nothing it is sent and reads nothing else. It prints
`CC-SESSIONS 1 Linux` or `CC-SESSIONS 1 Darwin`; then `T <pid> <ppid>` for each process;
for each session, `S <pid> <elapsed> <engine> <folder> <top> <branch> <board.json>`, every
text in hex, or `-` for none; and last `END`. A host that is neither Linux nor macOS answers
`CC-SESSIONS 1 other`, then `END`. The core reads it strictly: an answer that does not start
and end so, or has a line between that is neither a process nor a session, is refused, in
words that quote its first line, or that line, cut short.

Each session is then bound as this Mac's are (see "This Mac's sessions"): the branch of its
folder's checkout, the board the checkout's `.zones/board.json` names under the same rules,
and the task the branch binds there, by the board's own parser. A session whose nearest
ancestor among the host's sessions has no task was started by a Lead.

| Field | What it is |
| --- | --- |
| `host` | As the request named it. |
| `status` | `reading` until the host's first read ends; then `read`, or why not, below. |
| `message?` | With a failure: what went wrong, in words, cut short; ssh's own line when ssh said why. |
| `checked_at?` | When its last read ended. |
| `read_at?` | When its last read that answered ended: the sessions are as of then. |
| `sessions?` | With `read`: `{rows, left_out}`, 50 at most, the newest first, and how many it left out. |

| Session's field | What it is |
| --- | --- |
| `pid` | Its process on the host. |
| `engine` | `claude`, or `codex`. |
| `cwd` | Its folder on the host, 1,024 at most. |
| `branch?` | The branch its folder's checkout is on. |
| `board?` | `tenant/repo`, as the checkout's `.zones/board.json` names it. |
| `task?` | The task the branch binds on that board. Without one, it is a Lead. |
| `started_by` | `lead` when the nearest of its ancestors that is one of the host's sessions has no task; else `you`. |
| `lead?` | With `lead`: that session's `pid`. |
| `since` | When it started, from how long ps says it has run, to the second. |

| Status | When |
| --- | --- |
| `unreachable` | ssh did not reach it: a name it cannot resolve, a refused connection, no route, or no answer within ssh's 5 seconds. |
| `key_refused` | The host refused every key ssh offered: `Permission denied`. |
| `host_key_unknown` | The person keeps no host key for it. Connecting once from Terminal checks it and keeps it. |
| `host_key_changed` | Its host key is not the one the person keeps. |
| `too_slow` | The read had not ended within 15 seconds. |
| `unreadable` | It answered, but not as the program does: nothing, a line the program never prints, an answer cut short or past 1 MiB. A login shell that prints as it starts is refused here. |
| `failed` | Anything else: ssh did not run, the command ended with another status, the host is neither Linux nor macOS, or its ps listed nothing. |

A failure keeps `read_at`, when the host was last read, and drops the sessions.
`core/protocol/fixtures/hosts.view/` holds the first answer, with every host still being read;
one that is unchanged; one with a host refused in each way but the fixture's; and a request
that names no host.

## A session's terminal in the app

`terminal.attach` (CC-61) answers what the app's terminal view runs to show, in the session
place, the herdr-core terminal a session runs in: the app's own herdr-core, attached to that
terminal as a viewer that types. The core names it and runs none of it, and the board is
asked nothing. The view, `app/Sources/CCTerminal/`, runs exactly what the answer says, in a
pseudo-terminal with SwiftTerm's local process: never through a shell, with the answer's
environment and nothing of the app's. Only the person's own keys and paste reach it, with a
terminal's standard answers to what the attach asks of it, such as device attributes, the
cursor's position, its colours and focus reports; it sends no mouse report and no arrow key
for the wheel, answers no OSC 52 or kitty clipboard read, and opens no link
(`tools/guards/no-typing`). The app shows it on the session's page while its sessions view
lists a session in the terminal, until the session ends.

The core answers `ok` only for a terminal a session of its sessions view runs in now: it
reads herdr-core's list again, and makes the view again from it, before it answers. Before
the app's first `sessions.view` it starts nothing, and refuses.

A Codex session a start of CC's runs (CC-65) is a session of the view in its terminal, as a
Claude Code session is, so its terminal is attached the same way: it was given no prompt, and
the person types its first words there. A terminal labelled as a Codex session's in which the
view places no session is refused, `not_listed`, as any terminal is that no session of the view
runs in.

| Answer | When |
| --- | --- |
| `ok` | A session of the view runs in the terminal, and herdr-core lists it live. |
| `refused`, `reason: "herdr_not_running"` | The app's herdr-core is not running, or has not listed its terminals since it started. |
| `refused`, `reason: "terminal_ended"` | herdr-core lists no live terminal of that address: it ended, or never was. |
| `refused`, `reason: "not_listed"` | No session of the view runs in it: the session ended and its terminal runs on, or no sessions view has listed it. |

With `ok` the answer carries:

| Field | What it is |
| --- | --- |
| `program` | The app's herdr-core, by its absolute path: `herdr-core` beside the core in `Contents/MacOS`. |
| `argv` | The whole argv, `[program, "attach", "--", terminal]`: hc 0.1.23's attach, which types, and gives the session the viewer's size while it is attached; `--` ends the options. |
| `cwd` | `/`: the attach reads and writes nothing where it starts. |
| `env` | The whole environment, as `NAME=value`, by name: the one the core starts herdr-core with ("This Mac's sessions"), and `TERM=xterm-256color`, which SwiftTerm emulates. An attach that finds no core on `HC_SOCKET` starts one with its own environment, and with any less that core would keep its state with the person's own hc. |
| `cols?`, `rows?` | The terminal's size in cells, as herdr-core lists it: the view opens at that size where its place holds it, so the attach does not resize the session, and follows its place once the place changes size. Where the place does not hold it, as for a terminal at herdr-core's own size of 200 by 120, the view fills the place, and the session takes its size while it is attached. |

Closing the view ends the attach with `SIGTERM`, and quitting the app closes its
pseudo-terminal, which ends it too: the session runs on in herdr-core, and the next
`terminal.attach` attaches again. A `terminal` that is not one line of 40 at most is
`invalid_params`. `core/protocol/fixtures/terminal.attach/` holds a refusal of each kind.
