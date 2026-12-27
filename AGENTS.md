# Agent guide

<!-- cc:begin -->
## CommitCycle

### Nothing here is enforcing this

The zone map below is policy this repository agreed. **This repository configures no hook**,
so nothing it ships will stop a write — and whether something installed on the machine
reading this is checking anyway is a question only that machine can answer.
`cycle doctor` answers it.

Treat it as binding anyway. The policy is real, the record is real, and the diff is
checked against what the task declared when it closes — so a write outside the map
is not stopped here, it is found there. Install the binary from the board to have it
stopped at the write instead.

### Where the tasks are

This repository answers to the board `pow/cc-app` at
https://dash.commitcycle.com. Tasks, their specs and the record of what was decided are kept there —
`.zones/board.json` is the binding.

Nothing starts by editing files: a task is filed, scoped with four answers, and passes
the gate, which is what issues the branch and opens whatever it is allowed to touch.

Asked for a plan, make it on the board rather than a list of tasks — `cycle plan import
<file.md>`, or `cc_plan` with the Markdown — and file each task on its item
(`cycle start --plan P-n#item`, or `cc_intake` with `plan`). A plan an agent makes is a
draft until a person activates it.

Hand in with your final report as the note — `cycle submit --note "…"`, or `cc_submit`
with `note` — under the headings "## Done", "## Verification" and "## Criteria". The board
keeps it on the ticket; a hand-in without one leaves the reviewer only the diff.

### Protected zones


If a change needs one of these paths, do not just make it. Ask for access with a
reason and an alternative, or carry on with the rest of the task and say you stopped.

### Deploys

Never remove `cycle guard-deploy` from a deploy command, and never set
`CC_ALLOW_BRANCH_DEPLOY=1` to make a build pass — it exists so a branch cannot
reach production, and a deploy that needs it gone is the deploy it was written for.
<!-- cc:end -->

## This repository

CC for Mac: a macOS app for CC that runs in the menu bar. A Swift app holds the
interface, and a core built with bun is its only link to CC.

- `core/`: the core, in TypeScript, compiled by bun into one executable. It speaks
  JSON lines over stdin and stdout, and exits when its stdin closes.
- `app/`: the Swift package. `CCCoreLink` starts the core and talks to it; it uses
  Foundation only and is tested on macOS and on Linux. `CCForMac` is the menu bar
  app, declared on macOS only.
- `.github/workflows/ci.yml`: the core's tests, the Swift tests on Linux and on
  macOS, and the signed app as a build artifact.

No zones are agreed yet: the list above is empty on purpose (CC-1). Until a task
agrees some, the board judges each task by what it declared. Nothing this
repository ships stops a write; whether a machine checks anyway is what
`cycle doctor` answers.

## Rules for the product

These hold in every task, whatever it touches.

- **The app reads, and makes the decisions its tasks name**, each confirmed by the
  person behind Touch ID or the Mac's password before it is sent, one at a time. It
  shows what the board holds; any other change to the board is a decision for a task to
  make.
- **One kind of web address opens in the browser, and no other**: a pull request or a
  commit of the repository a board names, on github.com (the owner, 2026-12-25). The app
  opens no console page: it makes its decisions itself (CC-41). The one file the app
  writes from a board is its export, where the person chooses in a save panel; the core
  writes nothing to disk but its hooks' socket, in a 0700 folder of this Mac user's own,
  and reads no file but a checkout's `.zones/board.json` (CC-52). The herdr-core it starts
  keeps its own state in `~/Library/Application Support/CC for Mac/herdr/` and its socket
  beside the core's, and never reads or touches the person's own hc. A session's start
  (CC-60) writes only through the programs it runs: git a worktree beside the board's
  checkout and what the checkout's `.git` keeps of it, and cycle what `cycle start` writes in
  that worktree and in the person's own cycle login; the core removes no worktree. The cycle
  it runs for a close or a send-back writes what cycle writes when the person runs it, in
  the task's worktree (CC-62), and so does the cycle it runs for a hand-in (CC-83): there
  `cycle submit` commits on the task's branch the task's record, unless the board keeps the
  records, and AGENTS.md's CC block when it settles it; it removes the task's grant file and
  clears `CLAUDE.local.md`, and it pushes nothing and opens no pull request.
  The ssh it runs for the hosts the person names (CC-64) reads the person's own ssh files, as
  it does in Terminal: their config, `known_hosts` and keys; the core and the app read none
  of them.
  A Codex session's start writes nothing under Codex's home, `~/.codex`: notify, history and
  the update check go on codex's command line, for that session alone (CC-65).
- **Never type into the owner's terminals, and never send to their Claude Code
  sessions.** The app watches and shows; it does not drive. A session the person starts
  from the app (CC-60) gets no prompt: it finds its task in `CLAUDE.local.md`, which
  `cycle start` writes.
  In a session's terminal (CC-61) the person types: only their keys and paste reach the
  session, with a terminal's standard answers to what the attach asks of it, such as device
  attributes, the cursor's position, its colours and focus reports. It sends no mouse report
  and no arrow key for the wheel, answers no OSC 52 or kitty clipboard read, and opens no link.
  Their Codex sessions are held to the same (CC-65): a Codex session the app starts gets no
  prompt, no `--trust`, and no sandbox or approval flag, and its terminal is the person's to
  type in, as a Claude Code session's is.
- **Keys and the person's session live in the Keychain**: never in a file, a log, the
  environment or a message other than the one that hands them to the core. A machine key
  is a full key to the board and does not expire; a person's session opens their boards
  for 30 days.
- **Nothing the app or the core starts inherits the app's environment.**
  `CoreEnvironment` allowlists what the core gets: `BUN_BE_BUN` turns the core into the
  bun CLI, and `BUN_OPTIONS` runs code before it, both under the core's own signature.
  The core builds whole the environment of each program it starts, by its absolute path:
  herdr-core, `/usr/bin/git`, `/bin/ps`, the claude the app names (CC-52) and the cycle it
  names, for a session's start (CC-60), for a close or a send-back the person confirmed
  (CC-62) and for a hand-in the person confirmed (CC-83).
  `/usr/bin/ssh` is one of them too, for the hosts the person names (CC-64): it gets a fixed
  `PATH`, `HOME` and the agent's `SSH_AUTH_SOCK`, and runs one fixed command on each host.
  So too the codex the app names (CC-65), for a session's start, and `/usr/sbin/lsof`, which
  tells the folder a codex the app did not start works in (CC-65).
  The one program the app starts besides the core is the attach the core names for a session's
  terminal (CC-61): herdr-core by its absolute path, in a pseudo-terminal, with the environment
  the core built whole, the app's herdr-core's and `TERM`, and none of the app's descriptors.
- **`SSH_AUTH_SOCK` is in `CoreEnvironment`'s allowlist as an absolute path, and the core
  gives it to these programs and no other: `/usr/bin/git`'s fetch of origin's main (CC-60),
  and `/usr/bin/ssh`'s read of the hosts the person names, for `hosts.view` (CC-64).**
  That fetch alone reads the person's own git settings, for their credentials; it never asks
  (`GIT_TERMINAL_PROMPT=0`, and the core has no terminal for ssh to ask in), and it stops at a
  time limit. No git the core runs runs a hook: each gets `core.hooksPath=/dev/null` and
  `core.fsmonitor=false`.
- **The app finds claude, codex and cycle in fixed places**: `~/.local/bin`, `~/.claude/local`,
  `/opt/homebrew/bin`, `/usr/local/bin` and `~/.bun/bin`, or a file the person chooses in an
  open panel, told with a stat and never run to find out. It runs no shell and reads no profile
  or `PATH` to find one (CC-57; codex, CC-65).
- **Never strip the core or cc-hook**, and sign from the inside out: herdr-core and
  cc-hook, then the core, then the app. Never `codesign --deep`.
- Apple silicon only, macOS 13 or later.

## Before a hand-in

There is no CI (the owner's decision, 2026-12-21): nothing runs on a push. These Linux
checks, all green, gate a merge, and the owner runs `tools/mac-check.sh` on the Mac
afterwards.

```bash
cd core && bun install --frozen-lockfile && bun run typecheck && bun test
```

```bash
cd core && bun run build && bun run build:stub && CC_CORE_BIN="$PWD/dist/cc-core" bun test
```

```bash
CC_CORE_BIN="$PWD/core/dist/cc-core" CC_STUB_BOARD_BIN="$PWD/core/dist/stub-board" swift test --package-path app
```

Without `CC_STUB_BOARD_BIN`, the board reader's Swift tests are skipped.

Nothing on Linux compiles the targets declared on macOS only, so a guard reads every
Swift file for a type it names whose module it does not import (CC-27):

```bash
bun test ./tools/guards/imports && bun tools/guards/imports/guard.ts app
```

Six more checks read the code and the generated files as text. Every hand-in runs them
from the repository root, after the imports guard:

- Every colour, font, size, radius, shadow and duration under `app/Sources` comes from a
  token (CC-11):

```bash
bun test ./tools/guards/no-raw-values && bun tools/guards/no-raw-values/guard.ts app/Sources
```

- Nothing under `app/Sources` reaches the network: the core is the app's only link to CC
  (CC-2):

```bash
tools/guards/no-network-in-app/test.sh && tools/guards/no-network-in-app/check.sh
```

- Nothing under `app/` or `core/` types into a session (CC-8): the guard proves it fails on one
  planted call of each kind, then reads the repository:

```bash
tools/guards/no-typing/test.sh && tools/guards/no-typing/check.sh
```

- A world reads the Studio's state and emits intents, and nothing else (CC-50): every Swift
  file in a folder named `Worlds` under `app/Sources` imports only Foundation, SwiftUI,
  CCStudioModel, CCBoardView, CCDesign and CCTokens, and names nothing that reaches the
  network, a process, the Keychain, the disk, the defaults, the browser or a decision:

```bash
bun test ./tools/guards/worlds && bun tools/guards/worlds/guard.ts app
```

- The Swift that `tools/tokens` generates, and `vendor/hugeicons`, are what the checked copy
  of the design system says:

```bash
cd tools/tokens && bun install --frozen-lockfile && bun test && bun generate.ts --check
```

- The brand files are what `tools/brand` renders:

```bash
cd tools/brand && bun install --frozen-lockfile && bun test && bun run render.ts --check
```

A task that changes what a screen shows draws the catalog on a Mac, or takes `screens/`
from the owner's run of `tools/mac-check.sh`, and looks at every picture it changed:

```bash
swift build --package-path app --product RenderScreens && "$(swift build --package-path app --show-bin-path)/RenderScreens" screens
```

On Linux, the Swift tests run in the `swift:6.4-noble` container. A change to
`tools/mac-check.sh`, or to the CI job that calls it, also passes the script's own
Linux checks. A step added to the one goes in the other: the drift test fails
otherwise.

```bash
shellcheck tools/mac-check.sh tools/mac-check/*.sh && tools/mac-check.sh --dry-run && tools/mac-check/test.sh && bun test ./tools/mac-check/drift.test.ts
```

A change to `app/scripts/sign-and-notarize.sh`, `app/scripts/signing/` or
`app/entitlements/` also passes the signing script's Linux checks:

```bash
shellcheck app/scripts/sign-and-notarize.sh app/scripts/signing/*.sh && app/scripts/signing/test.sh
```

A change to `tools/herdr-core` or `tools/herdr-proof/pins.json` also passes the fetch's own tests,
on Linux with the Linux target's pin; one of them downloads hc from releases.herdr.dev:

```bash
bun test ./tools/herdr-core
```

The core's tests against a scratch herdr-core run only with `CC_HC_BIN`; without it they are
skipped, and say so (CC-52):

```bash
bun tools/herdr-core/fetch.ts && cd core && CC_CORE_BIN="$PWD/dist/cc-core" CC_HC_BIN="$PWD/../build/herdr-core/cache/hc-0.1.23-linux-x86_64/herdr-core" bun test
```

A change to `app/scripts/release.sh`, `app/scripts/release/`, `app/scripts/version.sh`,
`app/scripts/make-app.sh`, `app/scripts/sign-and-notarize.sh`, `app/entitlements/`,
`tools/herdr-core/`, `tools/herdr-proof/pins.json`, `tools/release/` or `tools/mac-check.sh`
also passes the release's Linux checks (CC-53), and runs the release's test again in a bash
3.2 when one is at hand (`RELEASE_TEST_BASH=<a bash 3.2> app/scripts/release/test.sh`). When
`tools/mac-check.sh` changes its steps or its report, `tools/release/record-fixtures.sh`
records the Mac check reports the release's tests read again:

```bash
shellcheck app/scripts/release.sh app/scripts/version.sh app/scripts/release/*.sh tools/release/*.sh && app/scripts/release.sh --dry-run --no-mac-check && app/scripts/release/test.sh && bun test ./tools/release
```

A change to `tools/term-harness`, CC-4's terminal harness and a Swift package of its own,
also passes its own Linux checks, the Swift ones in the same container:

```bash
swift test --package-path tools/term-harness && shellcheck tools/term-harness/*.sh && tools/term-harness/test.sh
```

A change to `tools/codex-proof`, CC-54's Codex notify proof, also passes its own Linux checks,
after the core's `bun install`, which brings the TypeScript compiler. Its test runs the pinned
herdr-core, which it downloads and checks into `build/herdr-proof/cache` the first time, as
CC-8's proof does (`CODEX_PROOF_HC_ARCHIVE` names an archive already downloaded):

```bash
core/node_modules/.bin/tsc -p tools/codex-proof/tsconfig.json && shellcheck tools/codex-proof/*.sh tools/codex-proof/test/*.sh && bun test ./tools/codex-proof/test && tools/codex-proof/test.sh
```

The app itself builds only on macOS, and no CI builds it any more. After the merge
the owner runs `tools/mac-check.sh --app-steps` from a clean clone on their Mac, in a
Mac user of its own that is an Administrator, with bun 1.4.4 and Xcode 26 or 27, and leaves
the Mac alone while it runs: it runs what CI's `App on macOS` job ran, in the same
order, and writes `build/mac-check/<short sha>-<UTC time>/` with `report.md`,
`logs/`, `screens/`, `capture/` and `CC-for-Mac.zip`. The owner sends back
`report.md` and the line it prints at the end, and the pictures when asked. It exits
0 only when every step passed; a skip is not a pass, so a run with none failed and
one skipped exits 2. What only a person at a Mac can see goes in the hand-in as the
owner's check, never as met.
