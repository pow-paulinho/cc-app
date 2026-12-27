# Proof: Codex sessions tell this Mac when a turn ends, through a notify program given on the command line, with nothing written to ~/.codex

CC-54. The question: can a Codex session tell a listener on this Mac, over a Unix socket
in a per-user 0700 folder, that a turn has ended, through Codex's `notify` program given
only with `-c` on the command line, so that nothing is written to `~/.codex`? Which events
does it report, with which fields, and how fast? Does anything report that Codex waits for
the person? And what does herdr-core's terminal state add for a Codex session it hosts?

**Status: the harness is ready and tested on Linux; the measurements wait for the
owner's run on the Mac.** Every number this proof will give comes from that run. None is
written here: the results section says what will fill it, and until then nothing in this
document is a measurement.

The harness is `tools/codex-proof/`, shaped like CC-9's (`tools/hooks-proof/`). Wiring
Codex into the core is a later task; nothing here goes into the app or the core.

## Method

### What runs

`tools/codex-proof/run.sh` starts every automated session as

```text
codex exec --json --ephemeral --skip-git-repo-check --sandbox read-only \
  -c 'history.persistence="none"' -c check_for_update_on_startup=false \
  -c 'notify=["<the notify program>","<the socket>","<the run>"]' "<fixed prompt>"
```

and every interactive one, the TUI, as a terminal of a scratch herdr-core core:

```text
codex --no-daemon --sandbox read-only --ask-for-approval on-request \
  -c 'approvals_reviewer="user"' \
  -c 'history.persistence="none"' -c check_for_update_on_startup=false \
  -c 'notify=[…]' "<fixed prompt>"
```

in a scratch folder: a plain folder inside the private folder, not a git repository and
outside any CC-bound repository, emptied before each run. The control runs leave out
`-c notify` and nothing else.

- **Nothing is written to Codex's home by the harness.** `notify` reaches Codex only
  through `-c`, which applies to that one session: no profile, no config file, no
  `--trust` (which saves trust for good, even with `--ephemeral`). The other `-c` keep
  the prompts out of `history.jsonl`, skip the update check, and send the TUI's approvals
  to the person whatever reviewer their settings name, so that a wait run waits for the
  person rather than for Codex's automatic reviewer. exec runs with `--ephemeral`, which
  keeps no session file; the TUI has no such flag. The person's own settings apply to
  every session, as they would to a session the app starts: the harness does not pass
  `--ignore-user-config`. Codex's home (`$CODEX_HOME`, or `~/.codex`) is hashed before the
  first session, between each set of runs and after the last (below).
- **The notify program** (`notify.ts`, compiled by bun into one executable, as the core
  is) is what Codex runs after a turn, with the payload appended as one last argument. It
  sends the listener one JSON line of the payload's top-level field names, JSON types and
  sizes in bytes, the payload's `type` and `client` when they are words the source names,
  and its own timings, then exits 0. It reads nothing on stdin and prints nothing on
  stdout or stderr in any case, gives up silently 1.5 s after it starts, and when the
  socket is missing or refused it gives up at once. `thread-id`, `turn-id` and `cwd` go to
  the listener so that it can work out what it records; they are never written.
- **The listener** (`listener.ts`, bun) owns the socket, `l.sock` in
  `$TMPDIR/cc-codex-proof-<uid>`, a folder it refuses unless it is this user's, a real
  folder and mode 700. For each payload it records the run, the documented `type` and
  `client`, the field names, types and sizes, the session as an ordinal (`s1`, `s2`, …
  kept in memory, from `thread-id`), the turn as an ordinal (`t1`, … from `turn-id`),
  whether `cwd` is the scratch folder, and the times. It never records or prints a value.
- **The session runner** (`session.ts`) starts each exec session with stdin from
  `/dev/null`, its stderr into the private folder, and reads exec's JSONL output line by
  line: it records each event's type and an item's type when they are words the source
  names, and the time it read the line, and sends the listener the thread exec reported
  starting, so that each payload can be matched to its own session. It keeps no other
  word of what exec printed.
- **The snapshots** (`codex-home.ts`) hash every file under Codex's home with SHA-256,
  links not followed. Each file is recorded by the hash of its path, the hash of its
  content and a name for the report: a name at the top of the folder as it is, ids in it
  masked (`<id>`), and any deeper name as its top folder and extension only
  (`sessions/…/*.jsonl`). Each file is in one of two classes: **settings**, what the
  person sets (`config.toml` and the other top-level `*.toml`, `AGENTS.md`,
  `AGENTS.override.md`, `hooks.json`, and `rules/`, `prompts/`, `skills/`, `agents/`,
  `themes/`, but not the hidden folders in them, which Codex fills itself, such as
  `skills/.system/`), and **records**, what Codex keeps for itself (logs, sessions, its
  state database, sign-in, caches). It also reads, without changing it, whether the person's
  `config.toml` sets a `notify` of their own, and records only that, the program's file
  name and how many arguments it has.
- **The herdr-core runner** (`herdr.ts`, with its own narrow wrapper of `hc` in `hc.ts`)
  installs the pinned herdr-core with CC-8's installer and its checks
  (`tools/herdr-proof/lib/install.ts`, `pins.json`), and starts a scratch core of its own
  with nothing inherited from the owner's environment: its state in the private folder,
  its socket in a folder under `/tmp` that it removes. It runs each TUI session as a
  terminal of that core with `hc run --bg --no-parent`, and reads `hc get --json` every
  150 ms. Of each answer it records the terminal's OSC 7501 state (`idle`, `working`,
  `blocked`, `done`, `error`), a blocked state's kind (`permission`, `question`, `auth`),
  the program's `app`, the core's time of the last change (`status_ms`), its turn counter,
  whether the program ever reported, the ids of other records when the source names them
  (start-up dialogs; any other id is "(other)"), and the exit code and signal: words,
  times and counts only. It never reads the screen. It ends each session with `hc kill`,
  which is a signal, and removes it.
- **The self-test** (`selftest.ts`) times the notify program alone, without Codex, 20
  tries in each of six cases: no socket, a refused one, a listener that reads, a listener
  that accepts and never reads, stdin left open, and a payload of 100 KiB.
- **The analyser** (`analyze.ts`) writes `report.md` against the thresholds below, and
  prints its summary line.

### The runs

| Run | How many | Host | notify | Listener | What it tries |
| :- | :- | :- | :- | :- | :- |
| `control` | 2 | codex exec | none | on | what Codex writes to its home with no `-c notify`; no payload arrives |
| `exec` | 20 | codex exec | `-c` | on | one `agent-turn-complete` per turn, its fields, sizes and times |
| `stopped` | 2 | codex exec | `-c` | stopped | the turn completes and exec exits 0 with nobody listening |
| `sigint` | 2 | codex exec | `-c` | on | SIGINT 3 s into `sleep 30`, timed from exec reporting the command started: whether an interrupted turn brings a payload |
| `api-error` | 2 | codex exec | `-c` | on | a model that does not exist: whether a failed turn brings one |
| `herdr-control` | 1 | the TUI, under herdr-core | none | on | what the TUI writes to Codex's home with no `-c notify`, and its terminal state |
| `herdr-turn` | 3 | the TUI, under herdr-core | `-c` | on | `working`, then `done`, in the terminal state, and one payload |
| `herdr-wait` | 2 | the TUI, under herdr-core | `-c` | on | a write the read-only sandbox must ask for: the wait in the terminal state, and whether notify says anything while Codex waits |

The prompts are fixed and printed by `run.sh --dry-run`. exec's own output goes to the
session runner, which keeps the event types only; its stderr goes to the private folder,
and only its size is recorded. Nothing answers a prompt, presses a key or writes to a
running session: the first prompt is an argument, and the harness ends a session only
with a signal. An exec run past 240 s gets SIGINT, then SIGTERM, then SIGKILL. A TUI run
ends 3 s after its terminal state says `done`, or 20 s after it says `blocked`, or at
240 s, with `hc kill` (SIGHUP, then SIGTERM, then SIGKILL, half a second apart).

### How the times are taken

Every time compared across processes is on the Mac's wall clock. The notify program, which
lives for a second and a half at most, takes its start from bun's
`performance.timeOrigin`, the wall clock when its runtime started, and its other times by
counting on from it. The listener and the session runner live longer, so they read the
wall clock afresh for each line, to a fraction of a millisecond: a clock counted from their
own start would drift from the wall clock as the system corrects it.

- **Notify process start to listener**: from the notify program's runtime starting to the
  listener's first byte of its line. The report splits it into start to code, code to
  payload parsed, parsed to sent, and sent to listener. What Codex spends before the
  program's runtime starts is not in it; the next figure covers it.
- **The turn's end to the listener**, for exec: from the moment the session runner read
  `turn.completed` from exec's output to the listener's receipt, and to the notify
  program's start. By the source, Codex starts the notify program inside the turn, before
  it tells exec the turn has completed, so the listener can have it first: the report
  gives such a figure as negative.
- **The turn's end to the listener**, under herdr-core: from herdr-core's own time of the
  terminal state changing to `done` (`status_ms`, the core's wall clock in milliseconds,
  not the time the runner read it) to the listener's receipt. Nobody marks the screen, as
  the owner did in CC-9's proof: the core's own time of the state changing stands in for
  the mark, so the owner drives no run.

### What is never recorded

No value from a session: not a prompt, a reply, a command or its output, a path, a thread
or turn id, a file name below the top of Codex's home, or anything on a terminal's screen.
The notify program sends three values to the listener over the private socket, and the
listener keeps only what it worked out from them. The session runner sends the listener
one, the thread id. Codex's stderr stays in the private folder, which `run.sh clean`
removes, and so does herdr-core's command log, which holds the command lines. The
person's own `notify` is recorded by a program's file name and a count of its arguments,
never its folder or its arguments. Codex's home is recorded by hashes and masked names,
never a file's content. The Linux test plants canaries in every input (the payload, exec's
output and stderr, the TUI's screen, window title, status text and record ids, the files
Codex's stand-in writes to its home, the person's settings) and fails if one reaches
anything written.

## Thresholds

The analyser judges each one, as met, not met, or not measured, in `report.md`.

| | Threshold |
| :- | :- |
| T1 | notify arrives exactly once, with type `agent-turn-complete`, in every exec run with the listener on, at least 10 runs |
| T2 | Every receipt carries the documented fields with their documented types (`type`, `thread-id`, `turn-id`, `cwd`, `input-messages`, `last-assistant-message`; `client`, when present, names exec or the TUI) |
| T3 | Each exec receipt's `thread-id` is its own session's (the thread exec reported starting), and every receipt's `cwd` is the scratch folder |
| T4 | From the notify process starting to the listener: p95 at most 100 ms and max at most 500 ms, over every receipt |
| T5 | From the turn's end (exec printing `turn.completed`) to the listener: p95 at most 1000 ms over at least 10 exec runs |
| T6 | The notify program alone exits 0, prints nothing and is gone within 2 s in every self-test try |
| T7 | No settings file under Codex's home is added, changed or removed, by hash, from before the first session to after the last |
| T8 | Every other file the runs given `-c notify` change, the control runs without it change too (by name, ids masked) |
| T9 | With the listener stopped, every exec run still completes its turn and exits 0 |
| T10 | Under herdr-core, every TUI turn run reports `working` and then `done` in its terminal state, and its one notify reaches the listener within 1000 ms of `done` |
| T11 | Every approval run shows the wait in herdr-core's terminal state (`blocked`, kind `permission`), and no notify arrives while Codex waits |

notify holds up for the turn's end if T1 to T6 and T9 are met. `-c` leaves the person's
Codex settings alone if T7 and T8 are met. T10 and T11 answer for the TUI under
herdr-core. T11 holds two things the app needs: that herdr-core shows the wait, and that
notify does not tell of a turn's end while Codex is still waiting.

T8 compares by name, so a file Codex refreshes on its own clock (a sign-in token, a cache)
can change in one set of runs and not in its control, and fail it. The report names every
such file, and a "not met" there is read against the name.

## What the source and the documentation say, and what the harness does about it

Checked against Codex's source at the tag `rust-v0.180.0` (commit
`cc8ab2ea5654c15673ca3095fee461c88429a0c3`, 2026-12-23) of github.com/openai/codex, read
on 2026-12-27, and the configuration documentation the repository's `docs/config.md` links
to ([advanced configuration](https://developers.openai.com/codex/config-advanced), which
now redirects to learn.chatgpt.com/docs/config-file/config-advanced), read the same day.
herdr-core at the tag `v0.1.23` (commit `d21484342a1431b018f41e753b328ad049983649`), as
CC-8 pinned it.

- **How notify is configured.** `notify` is a list: a program and its arguments
  (`core/src/config/mod.rs`). After each completed turn Codex runs it with one more
  argument, the payload as JSON (`hooks/src/legacy_notify.rs`). The documentation gives
  it as a key in `config.toml`; `-c key=value` overrides any key for one session, the value
  read as TOML, or as a string if it is not (`utils/cli/src/config_override.rs`). `-c` is
  repeatable and checked against a frozen list of keys, which holds `notify`, `history`
  (`persistence`) and `check_for_update_on_startup` (`legacy_fields.rs`). So
  `-c 'notify=["<program>","<socket>","<run>"]'` gives the program and its arguments, and
  Codex appends the payload.
- **What notify reports.** One event, `agent-turn-complete`: the documentation says
  "currently only `agent-turn-complete`", and it is the only one the source has. Its fields,
  in kebab case: `type`, `thread-id`, `turn-id`, `cwd`, `input-messages` (the person's
  messages that led to the turn, a list of strings), `last-assistant-message` (a string, or
  null), and `client` when the client named itself: `codex_exec` for exec
  (`exec/src/lib.rs`), `codex-tui` for the TUI (`tui/src/lib.rs`). The documentation lists
  the six without `client`.
- **When it runs, and how.** Inside the turn, after the turn's `Stop` hooks and before
  the turn's completion is sent to the client (`core/src/session/turn.rs`,
  `core/src/hook_runtime.rs`). Codex starts the program and does not wait for it, with
  stdin, stdout and stderr connected to nothing, and the environment it sets for its hooks
  (`hooks/src/registry.rs`). If the program cannot start, the turn carries on and Codex
  logs a warning. By the source, an interrupted or failed turn runs no notify: the `sigint`
  and `api-error` runs measure it.
- **The wait for the person.** Nothing in notify reports it. exec never waits: it
  "immediately rejects approval requests it receives" (`exec/src/approval_warning.rs`). The
  TUI waits, and reports it in its OSC 7501 state, written to its terminal when stdout is
  one: `blocked`, with the kind `permission`, `question` or `auth`
  (`tui/src/terminal_program_status.rs`, `tui/src/chatwidget/status_surfaces.rs`). Its
  start-up dialogs are records of their own: `startup/trust`, `startup/hooks`,
  `startup/update`. The TUI's own desktop notifications (`tui.notifications`, with
  `approval-requested` among their types) go to its terminal as OSC 9, OSC 777 or the
  bell, by default only when the terminal is unfocused, and never to a program
  (`config/src/types.rs`).
- **What herdr-core keeps of it.** Each terminal's root OSC 7501 state, its kind and
  `app`, the time of the last change, a turn counter that goes up each time the state
  leaves `working`, whether the program ever reported, other records by id, and the
  program's exit (`crates/herdr-core/src/status.rs`, `terminals.rs`).
- **Starting Codex without a person.** `codex exec` runs one turn in-process, with no
  background server, and exits; `--json` prints its events as JSON lines (`thread.started`,
  `turn.started`, `turn.completed`, `turn.failed`, `item.*`, `error`;
  `exec/src/exec_events.rs`); `--skip-git-repo-check` lets it run outside a git
  repository; it treats SIGINT and SIGTERM as an interrupt. The TUI takes the first prompt
  as its argument (`codex [OPTIONS] [PROMPT]`), and `--no-daemon` keeps it off the shared
  background server (`tui/src/cli.rs`).
- **What is not settled.** `-c` is labelled "Deprecated. Override a legacy configuration
  key." in its own help at the tag, and the notify hook carries a note to remove it when
  "legacy `notify` support is removed". Neither has a replacement for a program run after
  each turn. A later Codex may drop either: the report gives the version measured.
  `approvals_reviewer` is one of the keys Codex is moving to flags of their own
  (`utils/cli/src/conversation_flag.rs`); the TUI has no such flag at the tag, so it takes
  the `-c` and may show a notice that it is deprecated.

## Criteria, and where the run answers each

### Which events notify reports, their fields and sizes, and the time to the listener

`report.md` gives, from the owner's run:

- for each kind of run, how many receipts, in how many runs, with which `type` and
  `client`, and each run's count, so that a run with none or two shows;
- for exec and for the TUI, each field's name, JSON type and size in bytes (min, median
  and max), marking any field the source does not document: never a value;
- the time from the notify process starting to the listener, p50, p95 and max, with its
  parts;
- the time from the turn's end to the listener, p50, p95 and max, over the exec runs and
  under herdr-core;
- what the interrupted and failed turns brought, and what exec printed last in each;
- Codex's version, from `codex --version`, for each run.

### Codex's home, by hash

`report.md` lists each snapshot (before, after the exec controls, after the exec runs,
after the TUI control, after) with whether the folder is there and how many files and
settings files it holds; each settings file's hash before the first session and after the
last; and, for every file that changed, its masked name, its class, and in which sets of
runs it changed, with and without `-c notify`.

Codex keeps its own records in its home for every session, with `-c` or without: a log,
its state database, and for the TUI a session file. So the folder as a whole is not
expected to stay the same, and the proof does not claim it. What it claims is narrower,
and the run checks both parts: no setting changes (T7), and `-c notify` adds no write that
the same session without it does not make (T8).

### The wait for the person

notify does not report it. Under herdr-core the TUI's terminal state does, as `blocked`
with its kind, for as long as Codex waits, and `report.md` lists each approval run: whether
the terminal state showed the wait, its kind, how long it was held, and any payload that
arrived during it or in the run (T11). Its summary sentence says in how many runs notify
reported the wait and in how many herdr-core's terminal state did.

So, unless the owner's run finds otherwise:

- for a Codex session herdr-core hosts, the app shows the wait from herdr-core's terminal
  state;
- for any other Codex session, nothing reports the wait, and the app shows
  **"Codex · not reported"** for it.

### Under herdr-core

The TUI runs answer whether a Codex session runs under herdr-core: each is a terminal of
the scratch core, started with the first prompt as an argument and ended with `hc kill`.
`report.md` lists each run's states in order, the kind of a blocked state, the `app`
reported, the turn counter, whether Codex reported at all, any other record (start-up
dialogs), and how the session ended.

What herdr-core's terminal state adds, for the sessions it hosts, to what notify reports:

| | notify | herdr-core's terminal state |
| :- | :- | :- |
| A turn in progress | nothing | `working` |
| The turn ended | `agent-turn-complete`, with its fields | `done`, with the core's time, and the turn counter |
| A turn that failed | nothing, by the source | `error` |
| Waiting for the person | nothing | `blocked`, kind `permission`, `question` or `auth` |
| A start-up dialog | nothing | its own record (`startup/trust`, `startup/hooks`, `startup/update`) |
| The session's end | nothing | the terminal finished, with its exit code or signal |
| Which session | `thread-id`, `turn-id`, `cwd` | the terminal the app started |

### If notify falls short

The fallbacks, in order, and what each reports:

1. **herdr-core's terminal state**, for the sessions the app starts under herdr-core: the
   table above, with no setting of the person's changed. It is as fresh as the app reads
   it, and covers only those sessions.
2. **Codex's lifecycle hooks**, a feature that is on by default at the tag, with events
   such as `Stop` and `PermissionRequest`. They would report the wait for the sessions
   they reach. The source reads both the hooks and the trust Codex asks for them from the
   session's own overrides, the layer `-c` fills, so a later proof could measure them with
   nothing written to `~/.codex`. This proof does not try them.
3. **Polling**: whether a Codex process is alive, which tells a session started or ended
   and nothing more; and its session files under `sessions/`, which hold each turn but are
   not an interface, so reading them would be pinned to a Codex version. An exec session
   given `--ephemeral` keeps none.
4. **Nothing**: the app shows "Codex · not reported" for what it cannot see.

### The person's own notify

`-c notify` replaces the person's own `notify` for that session: the person's notifier
does not run for the sessions the app gives `-c notify`. `report.md` says whether the
person's `config.toml` sets one, by the program's file name. If the app relies on notify,
it should run the person's program after its own with the same payload, as Codex's own
computer-use helper does (`--previous-notify` in `legacy_notify.rs`), or say that it
replaces it.

## The owner's run

On the Mac, from a clean clone of this branch:

- Apple silicon, macOS 13 or later, not under Rosetta.
- Codex 0.180.0 or later, signed in, `codex` on PATH. The runs use the owner's account:
  34 short sessions, 28 with exec and 6 with the TUI.
- bun 1.4.4 and git on PATH. The first run downloads herdr-core 0.1.23 from
  releases.herdr.dev into `build/herdr-proof/cache`, shared with CC-8's proof
  (`CODEX_PROOF_HC_ARCHIVE` names an archive already downloaded).
- No other Codex session open: its writes to Codex's home would show in the hashes.
  `run.sh` counts other Codex processes and the report gives the count.

```bash
tools/codex-proof/run.sh --dry-run   # every step, command and prompt; nothing runs
tools/codex-proof/run.sh             # the whole proof
```

It takes about 20 minutes and needs nothing from the owner. It never writes to Codex's
home; Codex does, as for any session: the TUI runs leave their session files under
`sessions/`, which `run.sh clean` does not touch.

It writes `build/codex-proof/<UTC time>/` (ignored by git; `build/codex-proof/latest`
names the newest) with `report.md`, `runs.jsonl`, `events.jsonl`, `exec-events.jsonl`,
`herdr.jsonl`, `herdr-install.json`, `codex-home.jsonl`, `own-notify.json`,
`selftest.jsonl`, `meta.json`, `harness.log` and `listener.log`, none holding a value from
a session, and the private folder `$TMPDIR/cc-codex-proof-<uid>`, mode 700, which
`tools/codex-proof/run.sh clean` removes. `run.sh report [<results folder>]` writes the
report again from a run's files.

The owner sends back `report.md` and the line `run.sh` prints at the end (`codex-proof:
<commit> Codex <version>, <n> runs (<n> under herdr-core), thresholds met …`).

## Results

**Waiting for the owner's run.** Nothing has been measured on a Mac yet. This section
will hold `report.md` from that run: each threshold's verdict, the tables above, and the
answer to the question at the top.

On Linux, with no Codex, `tools/codex-proof/test.sh` and the bun tests check the harness
itself (the notify program's promises, the listener's records, the session runner, the
snapshots, the analyser, and run.sh with a stand-in for `codex` under the real pinned
herdr-core); they measure nothing about Codex and are not results.

### What the run settles that the source does not

- Whether an interrupted or a failed turn brings a payload (`sigint`, `api-error`).
- Whether the payload reaches the listener before exec prints `turn.completed` (the sign of
  the turn's-end figure).
- Which of Codex's own records change for a session, and whether any changes only with
  `-c notify` (T8).
- Whether the TUI starts, signs in and reports its state as a terminal of herdr-core with
  no viewer attached, and with an environment the scratch core gives it rather than the
  owner's: a sign-in kept in an environment variable would not reach it, and the run shows
  a session that cannot sign in as `blocked` with the kind `auth`, or with no `working`
  state at all.
- Whether the TUI asks a start-up question in the scratch folder. The source suggests it
  does not ask to trust a folder that is no git repository, but does not settle it; a
  question would show as a start-up record, and that run would wait until its time limit,
  since nothing answers it.
- Whether Codex asks for approval when told to write in a read-only sandbox. A run where
  it does not shows no `blocked` state, and T11 says so.

Not measured here: a payload too long for one argument. Codex passes it as one, and a turn
with long messages could exceed what the Mac allows a program's arguments; the program
would then not start, and Codex would log it and carry on. The payload, with the person's
messages and Codex's last reply, is also an argument of the notify program for its few
milliseconds; who else on the Mac could read it with `ps` is not measured.
