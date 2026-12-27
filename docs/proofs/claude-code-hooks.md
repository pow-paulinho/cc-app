# Proof: Claude Code hooks tell this Mac when a session starts, ends a turn, waits for the person and ends

CC-9. The question: can Claude Code's hooks tell a listener on this Mac, over a Unix
socket in a per-user 0700 folder, when a session starts, ends a turn, waits for the
person, stops waiting and ends, with `session_id`, `cwd` and `transcript_path`, and how
fast? The branch is derived from `cwd` with git, never received.

**Status: the harness is ready and tested on Linux; the measurements wait for the
owner's run on the Mac.** Every number this proof will give comes from that run. None is
written here: the results section says what will fill it, and until then nothing in this
document is a measurement.

The harness is `tools/hooks-proof/`. Wiring hooks into the core is Phase 1; nothing here
goes into the app.

## Method

### What runs

`tools/hooks-proof/run.sh` starts every session as

```text
claude --settings <a throwaway settings file of its own> --debug-file <its log> … "<fixed prompt>"
```

in a scratch folder: a git repository of its own, on the branch `cc-hooks-proof`, inside
the private folder and outside any CC-bound repository. The automated runs add `-p`; the
owner drives the others in the terminal. It never passes `--bare`, which skips hooks.

- **The settings file** holds hooks and nothing else, written for each run by
  `settings.ts`: one matcher group a label, each a `command` hook in exec form (`command`
  is the hook executable, `args` the socket, the label and the run), `timeout: 2`, and
  `async: true` on every event but `Interrupt`, where the reference says `async` is
  ignored. No settings file of anyone's is changed: `--settings` adds a level of its own
  and its hooks merge with the others.
- **The hook** (`hook.ts`, compiled by bun into one executable, as the core is) reads its
  input, sends the listener one JSON line of the input's top-level field names, JSON types
  and sizes in bytes, with its own timings, and exits 0. It prints nothing on stdout or
  stderr in any case, gives up silently 1.5 s after it starts, and when the socket is
  missing or refused it gives up at once. `session_id`, `cwd` and
  `transcript_path` go to the listener so that it can work out what it records; they are
  never written.
- **The listener** (`listener.ts`, bun) owns the socket, `l.sock` in
  `$TMPDIR/cc-hooks-proof-<uid>`, a folder it refuses unless it is this user's, a real
  folder and mode 700. For each hook it records the label, whether the input's
  `hook_event_name` and matcher field agree with it, the field names, types and sizes, the
  session as an ordinal (`s1`, `s2`, … kept in memory), whether `cwd` is the scratch
  folder, whether `git -C <cwd> symbolic-ref --short -q HEAD` derives the scratch
  branch and how long git took, whether `transcript_path` exists, and the times. It never
  records or prints a value.
- **The marker** (`run.sh mark`, in a second terminal) is where the owner presses a key
  when a state appears on the session's screen: `s` session shown, `p` permission prompt,
  `q` question, plan approval or form, `t` turn ended, `e` session gone, `u` undo the last
  mark. `c` measures the owner's reaction time first, ten tries at a random moment. `x`
  ends the owner's session with SIGTERM. The marker never types into the session.
- **The MCP server** (`mcp-elicit.ts`) is the proof's own, passed to the elicitation run
  with `--mcp-config`: one tool, `ask_colour`, which asks one elicitation in form mode and
  tells Claude only whether the person accepted, declined or cancelled.
- **The self-test** (`selftest.ts`) times the hook alone, without Claude Code, 20 tries
  in each of five cases: no socket, a refused one, a listener that reads, a listener that
  accepts and never reads, and stdin left open.
- **The analyser** (`analyze.ts`) reads the debug logs' `Hooks:` lines, lists the
  person's own hooks by name only, and writes `report.md` against the thresholds below.

### The runs

| Run | How many | Driven by | Listener | What it tries |
| :- | :- | :- | :- | :- |
| `auto` | 20 | the harness, `-p` | on | `SessionStart`, `UserPromptSubmit`, `PermissionRequest` (a write `-p` cannot ask for), `PostToolUse`, `PostToolUseFailure` (`ls` of a missing folder), `Stop`, `SessionEnd` |
| `stopped` | 5 | the harness, `-p` | stopped | the same prompt with no listener, for the debug log's times |
| `api-error` | 2 | the harness, `-p` | on | `StopFailure`, with a model that does not exist (it may fail before the session, which the report shows) |
| `sigint` | 3 | the harness, `-p` | on | `Interrupt`: SIGINT 20 s into a `sleep 30` |
| `permission` | 1 | the owner | on | `PermissionRequest`, then `Notification` `permission_prompt` about 6 s later, `PostToolUse`, `Stop`, `Notification` `idle_prompt` about 60 s later |
| `question` | 1 | the owner | on | `PreToolUse` on `AskUserQuestion` |
| `plan` | 1 | the owner | on | `PreToolUse` on `ExitPlanMode` (`--permission-mode plan`) |
| `elicitation` | 1 | the owner | on | `Elicitation`, then `Notification` `elicitation_dialog` about 6 s later |
| `interrupt` | 1 | the owner | on | `Interrupt`, the owner pressing `Esc` during `sleep 60` |

Every session passes `--permission-mode default`, so that a default mode in the person's
own settings does not take the prompts away. The prompts are fixed and printed by
`run.sh --dry-run`. The automated runs get stdin from `/dev/null` and their stdout is
discarded. The harness ends a session only with a signal: an automated run past
240 s gets SIGINT, then SIGTERM, then SIGKILL; the owner's run ends when the owner
presses `x` in the marker.

### How the times are taken

Every time compared across processes is on the Mac's wall clock. The hook, which lives
for a second and a half at most, takes its start from bun's `performance.timeOrigin`,
the wall clock when its runtime started, and its other times by counting on from it. The
listener and the marker live for the whole run, so they read the wall clock afresh for
each receipt and each mark, to a fraction of a millisecond: a clock counted from their
own start would drift from the wall clock as the system corrects it.

- **Hook process start to listener**: from the hook's runtime starting
  (`performance.timeOrigin`) to the listener's first byte of its line. The report splits
  it into start to code, code to input read, read to sent, and sent to listener. What
  Claude Code spends before the hook's runtime starts is not in it; the debug log
  covers that.
- **Screen to listener**: the owner's mark is taken when they see the state, about a
  reaction time after it appeared. The report pairs each mark with the nearest receipt of
  its hooks within 30 s in the same run, and gives the raw difference and the difference
  plus the owner's median reaction time from `c`, which is the time from the screen
  to the listener. A negative value means the hook arrived before the state showed.
- **The debug log**: each run's `--debug-file` is read for its `Hooks:` lines (Claude Code
  2.1.296 or later), which give the event, the matched value, the command, how the run
  ended and its duration, then deleted, since it can hold the conversation. A line of the
  proof's without a duration is bounded by the nearest earlier line naming its event,
  within 5 s.

### What is never recorded

No value from a session: not a prompt, a reply, a tool input or output, a path, a session
id or a branch name. The hook sends three values to the listener over the private
socket, and the listener keeps only what it worked out from them. The person's own
hooks are listed by event, matcher and a program's file name, or a plugin's name, never
a full command or its arguments. The debug logs are deleted once read unless
`--keep-debug` is given. The Linux test plants canaries in every input and every debug
line and fails if one reaches anything written.

## Thresholds

The analyser judges each one, as met, not met, or not measured, in `report.md`.

| | Threshold |
| :- | :- |
| T1 | `SessionStart`, `UserPromptSubmit`, `Stop` and `SessionEnd` arrive in every automated run with the listener on, at least 20 runs |
| T2 | Every receipt of a hook the app relies on (below) carries `session_id`, `cwd` and `transcript_path` as strings |
| T3 | git derives the scratch folder's branch from `cwd` for every receipt whose `cwd` is the scratch folder |
| T4 | From the hook process starting to the listener: p95 at most 100 ms and max at most 500 ms, over every receipt |
| T5 | From the state appearing on screen to the listener, less the owner's median reaction time: p95 at most 1000 ms for each kind of state marked at least 3 times |
| T6 | No debug-log time over 100 ms for the proof's hooks on `SessionStart`, `Stop` or `SessionEnd`, with the listener on and with it stopped |
| T7 | The hook alone exits 0, prints nothing and is gone within 2 s in every self-test try |
| T8 | Each of the owner's runs brings the hook of the state it shows: `PermissionRequest`, `PreToolUse` on `AskUserQuestion` and on `ExitPlanMode`, `Elicitation`, `Interrupt` |

Hooks hold up if T1 to T4, T6, T7 and T8 are met, and T5 for every kind marked three
times or more. One owner's run of each scenario gives T5 one or two marks a kind; the
owner can repeat the owner's runs with `run.sh --only-interactive --results <folder>` to
reach three.

## What the reference says, and what the harness does about it

Checked against the Claude Code [hooks reference](https://code.claude.com/docs/en/hooks),
the [hooks guide](https://code.claude.com/docs/en/hooks-guide), the
[CLI reference](https://code.claude.com/docs/en/cli-reference),
[settings](https://code.claude.com/docs/en/settings),
[permissions](https://code.claude.com/docs/en/permissions),
[headless mode](https://code.claude.com/docs/en/headless),
[MCP](https://code.claude.com/docs/en/mcp) and
[agent view](https://code.claude.com/docs/en/agent-view), read on 2026-12-25.

- Every event this proof names is documented, with the matchers used here:
  `SessionStart`, `UserPromptSubmit`, `PreToolUse` (tool name), `PermissionRequest`,
  `PostToolUse`, `PostToolUseFailure`, `Notification` (`permission_prompt`,
  `idle_prompt`, `elicitation_dialog`), `Elicitation`, `Stop`, `StopFailure`,
  `Interrupt` and `SessionEnd`. `Interrupt` needs Claude Code 2.1.335 or later, which
  `run.sh` checks and warns about.
- `async` is ignored on `Interrupt`, so its hook runs in the foreground; it is the same
  hook, gone within 2 s. In `-p`, async hooks still running at teardown are killed and
  logged `cancelled`: a `SessionEnd` that does not arrive in an automated run is that,
  and the debug log says so.
- `SessionStart` and `UserPromptSubmit` add a hook's plain stdout to Claude's context.
  The hook prints nothing.
- `SessionEnd` hooks share a budget of 1.5 s by default.
- `AskUserQuestion` and `ExitPlanMode` are offered in `-p` only with a permission host,
  so they are tried only in the owner's runs. A hook that names `ExitPlanMode` in its
  matcher makes `/plan` enter plan mode rather than open a sidebar: the plan run starts in
  plan mode, and a hook the app ships on `ExitPlanMode` would change `/plan` for everyone
  it reaches.
- `PermissionRequest` fires when Claude Code is about to ask, and in `-p` when it would
  deny without asking; `Notification` `permission_prompt` comes about 6 s later. A denial
  ends the turn with `Interrupt` whose `reason` is `permission_denied`, and
  `PostToolUseFailure` does not fire for a denial.
- Interactive sessions hold back hooks from every settings file until the folder is
  trusted; `-p` treats it as trusted. The owner accepts the scratch folder's trust dialog
  once, with their own key, and Claude Code remembers it.
- In managed settings, `allowManagedHooksOnly` blocks user, project, local and plugin
  hooks; the reference does not say whether it blocks a `--settings` file. The analyser
  reports it if the person's managed settings set it.

## Criteria, and where the run answers each

### For each hook: fields, timings, version and who drove

`report.md` gives, from the owner's run:

- for each label, how many receipts, in how many runs, and each top-level field's name,
  JSON type and size in bytes (p50 and max): never a value;
- the time from the hook process starting to the listener, p50, p95 and max, for each
  hook and over all, with its parts;
- the time from the state appearing on screen to the listener, p50, p95 and max, for
  each kind of state marked, raw and less the median reaction time;
- Claude Code's version, from `claude --version`, for each run;
- who drove each run: "the harness (-p)" or "the owner".

### Notification is late by design

The reference says, and the owner's runs measure:

- `permission_prompt` fires once the person has not typed for about 6 s after the
  permission prompt appears, and each keystroke defers it;
- `idle_prompt` fires about 60 s after Claude finishes responding, if the person has not
  typed since and no background agent is running;
- `elicitation_dialog` fires once the person has not typed for about 6 s after the form
  appears;
- in terminal sessions all three fire only when the person appears to be away.

The report gives the gaps it saw: `PermissionRequest` to `permission_prompt`, `Stop` to
`idle_prompt`, and `Elicitation` to `elicitation_dialog`. So `Notification` says that the
person seems to be away, not that the session waits: the app does not rely on it for
waiting, and reads it at most as a hint.

### The person's own hooks, and the delay the proof's hooks add

`--settings` merges with the person's own settings, so their hooks run alongside the
proof's. The report lists:

- the hooks that ran alongside, from the debug logs' `Hooks:` lines: event, a program's
  file name or a plugin's name, how many times and in how many runs, and their durations;
- what the person's own settings files configure (`~/.claude/settings.json`, or
  `$CLAUDE_CONFIG_DIR/settings.json`, and
  `/Library/Application Support/ClaudeCode/managed-settings.json`), read without changing
  them: events, matchers, names, the plugins enabled, and `disableAllHooks` or
  `allowManagedHooksOnly` if set.

It shows from the debug log that the proof's hooks added no delay over 100 ms at start
(`SessionStart`) or stop (`Stop`, `SessionEnd`), with the listener on and with it stopped
(T6): the duration of each of the proof's lines, by event, listener on and stopped.

### Which hooks the app will rely on, and how they reach real sessions

If the thresholds hold, the core relies on these, and on nothing else:

| State | Hooks |
| :- | :- |
| Started | `SessionStart` |
| Working | `UserPromptSubmit` |
| Waiting for the person | `PermissionRequest`; `PreToolUse` on `AskUserQuestion` and on `ExitPlanMode`; `Elicitation` |
| Stopped waiting | `PostToolUse`, `PostToolUseFailure`, `UserPromptSubmit` |
| Turn ended | `Stop`, `StopFailure`, `Interrupt` |
| Ended | `SessionEnd` |

`Notification` is a hint, not a state (above). The branch is derived with git from the
`cwd` the hooks carry, again whenever it changes, never received.

How the hooks reach real sessions, each a decision for Phase 1:

1. **The CC plugin's hooks** (`hooks/hooks.json`): they run in every session where the
   plugin is enabled and merge with the person's own. This reaches sessions the app did
   not start, with nothing written into the person's settings.
2. **User settings, with consent**: the app adds its hooks to `~/.claude/settings.json`
   only after the person agrees, shows what it added, and removes it on request. It
   reaches every session, but writes into the person's own file.
3. **`--settings` on sessions the app starts**: what this proof does. It writes nothing of
   the person's, and reaches only those sessions.

Whichever route, interactive sessions run the hooks only in folders the person has
trusted (or under a trusted parent): until then Claude Code holds back hooks from every
settings file, and the app sees nothing of that session. `-p` sessions treat the folder
as trusted.

The core catches up on what it missed (sessions started before the app, or while its
socket was down) by reading `claude agents --json` at launch: each session's `cwd`,
`kind` and start time, `sessionId` when set, `pid` and `status` (`busy`, `waiting`,
`idle`) while its process is alive, `waitingFor` when it waits, and `state` for
background sessions. From then on the hooks keep it current.

### If the hooks fall short

The fallbacks, in order, and what each reports:

1. **`claude agents --json`, polled** (`--all` keeps sessions whose process has exited):
   `state` (`working`, `blocked`, `done`, `failed`, `stopped`, background sessions only),
   `status` (`busy`, `waiting`, `idle`, while the process is alive) and `waitingFor`
   (`permission prompt`, `input needed`, `sandbox request`, `worker request`, `dialog
   open`), with `cwd`, `kind`, `startedAt` and `sessionId` when set; no branch, which
   the core derives from `cwd` with git, and no transcript path. It is as fresh as the
   poll. The files under `~/.claude/jobs/` are not a stable interface and are not read.
2. **herdr-core events**, for sessions herdr hosts.
3. **The transcript**, only as a last resort, pinned to a Claude Code version, since its
   format is not an interface.

`.zones/state` is not a session source.

## The owner's run

On the Mac, from a clean clone of this branch:

- Apple silicon, macOS 13 or later, not under Rosetta.
- Claude Code 2.1.335 or later, signed in, `claude` on PATH. The runs use the owner's
  account: 30 short `-p` sessions and five driven ones.
- bun 1.4.4 and git on PATH.
- Two terminals at the repository root. Nothing else typed into either while it runs,
  except the owner's own keys in the owner's sessions and the marker.

```bash
tools/hooks-proof/run.sh --dry-run   # every step, command and prompt; nothing runs
tools/hooks-proof/run.sh mark        # in the second terminal, first: press c to time your reaction
tools/hooks-proof/run.sh             # in the first terminal: the whole proof
```

It takes about 45 minutes: a minute for the self-test, 15 to 30 for the 30 automated
runs, which need nothing from the owner, and about 15 for the owner's five runs. Before
each owner's run it prints what to do and waits for Enter (`s` skips the run, `q` skips
the rest). The first interactive session asks to trust the scratch folder: the owner
accepts it. The owner's own hooks run in every one of these sessions too, since
`--settings` merges with their settings: a hook of theirs that notifies or logs does so
for each run.

It writes `build/hooks-proof/<UTC time>/` (ignored by git; `build/hooks-proof/latest`
names the newest) with `report.md`, `runs.jsonl`, `events.jsonl`, `marks.jsonl`,
`hooks-debug.jsonl`, `own-hooks.json`, `selftest.jsonl`, `meta.json`, `harness.log` and
`listener.log`, none holding a value from a session, and the private folder
`$TMPDIR/cc-hooks-proof-<uid>`, mode 700, which `tools/hooks-proof/run.sh clean` removes.
Claude Code keeps its own record of the scratch folder's sessions; `claude purge <the
scratch folder>` removes it, and `run.sh clean` prints the path.

The owner sends back `report.md` and the line `run.sh` prints at the end (`hooks-proof:
<commit> Claude Code <version>, <n> runs (<n> by the owner), thresholds met …`).

## Results

**Waiting for the owner's run.** Nothing has been measured on a Mac yet. This section
will hold `report.md` from that run: each threshold's verdict, the tables above, and the
answer to the question at the top.

On Linux, with no Claude Code, `tools/hooks-proof/test.sh` and the bun tests check the
harness itself (the hook's promises, the listener's records, the analyser and run.sh with
a stand-in for `claude`); they measure nothing about Claude Code and are not results.

## Known unknowns

- Whether the debug log gives async hooks a duration: the reference shows
  `moved to the background` as an outcome without saying. Where it gives none, the
  report bounds the line by the nearest earlier line naming its event, and says so.
- Whether `SessionEnd` reaches the listener in `-p` before teardown cancels it.
- Whether a model that does not exist brings `StopFailure`, or fails before the session.
- Whether SIGINT to a `-p` session brings `Interrupt`.
- Whether the owner's own permission rules approve the test writes without a prompt, so
  that a `PermissionRequest` never comes: T8 shows it.
- Whether the `Notification` timers count the owner as away while the marker's terminal
  has the focus.
- Whether `allowManagedHooksOnly`, if the owner's managed settings set it, blocks a
  `--settings` file.
