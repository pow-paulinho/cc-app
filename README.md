# CC for Mac

A macOS app for CC that lives in the menu bar. It shows your board, your agents and
what they are waiting on, without opening a browser.

This is the first skeleton (CC-1): the app starts its core, asks it who it is, and
shows the answer in the menu, "cc-core 0.1.0". The menu bar item is the CC mark
(CC-10). The menu shows each board this Mac is paired with, its parts of 'N waiting ·
M working' and the requests and tasks that wait or are under way, each opening its
page in the Studio (CC-6, CC-21, [The menu](#the-menu)); Pair a board… pairs another, and
Unpair… unpairs one (CC-5, [Pair a board](#pair-a-board)). Open CC, the menu's first
item, opens the Studio: a room for each paired board, where every row opens its page
inside the app: a task, the access requests, the zone map, the plans and a plan (CC-14,
CC-21, [The Studio](#the-studio)). The app makes the decisions its tasks name itself, each
confirmed behind Touch ID or the Mac's password before it is sent: it approves or denies an
access request, as the paired Mac on a board with one member (CC-29), or as the zone's
owner, signed in on the Mac with a code CC mails them, on any board of their organizations
(CC-37, [Decisions from the Mac](#decisions-from-the-mac)). From a page it also files a new
task, files one on a plan's item, answers a task's four questions before the gate, moves a
task from Triage to Todo, and asks for access, each through the same sheet (CC-38). It moves
a task on: starts it, pauses it, cancels it, hands it in, renews its grant and sends it back,
each through the same sheet, and, as the person signed in, checks its criteria and closes
it, with an override when the closing gate asks for one (CC-40). Its scope form also sets a
task's title and the files it expects to touch, and, as the person signed in, it amends a
started task's ask and makes a cancel the board takes only from a person, each through the
same sheet (CC-74). On the plans, it makes a
new plan from Markdown, a draft, changes a plan with what the change does shown first,
proposes a change and links or takes out a task, and, as the person signed in, activates and
closes a plan, checks its exit criteria, decides proposals, confirms finished work and
settles holds, each through the same sheet (CC-39). An owner also changes a board's settings
and its copy of the zone map, its organization's members and the machines paired with it,
confirms a pairing code, and makes an invite ticket or a connector, each as the person
signed in and through the same sheet (CC-41). The app opens no console page for a decision.
On the Machines page, the owner makes the connector for the AI client they work in, named after
it: the sheet shows it once, inside the command or settings that client takes, with Copy, and the
app keeps no copy. The page then waits for its first call, reading the machines list while the
Studio is open and for 15 minutes at most, hands over the setup prompt to paste into the client,
and shows what the setup wrote. The app runs no client and writes no file (CC-82).
Signed in, Settings' Account tab lists the person's projects, their role in each and each
project's repositories, the boards this Mac is paired with marked; it makes a new project or
adds a repository to one, each as the person signed in and through the same sheet, and offers
to pair this Mac with the new board, which the person still asks a code for (CC-75).
Each board's Agent sessions page lists this Mac's Claude Code sessions in its checkouts, those
with a task first, then the Leads, and holds the board's checkout on this Mac and the claude and
cycle the app names, each chosen in an open panel (CC-57).
A scoped task in Todo offers Start a session… on its page and in ⌘K. Behind Touch ID, the core
fetches origin's main, cuts a worktree beside the board's checkout, runs `cycle start` in it and,
once the gate passes, asks the app's herdr-core to run the claude the app names there, with no
prompt. The session's page shows it, and a task In Progress whose worktree holds no session
offers Start again (CC-60).
The page's Machines lists the SSH hosts the person names, 10 at most, with each one's claude and
codex sessions. The core reads them through `/usr/bin/ssh`, with one fixed command, and binds
them to a board and a task as it binds this Mac's. They are shown, never driven (CC-64).
Agent sessions lists this Mac's Codex sessions beside its Claude Code sessions, each with its
engine, and holds the codex the app names beside claude and cycle. When the app names both,
Start a session… and Start again let the person choose Claude Code or Codex, started through
the gate behind Touch ID the same way; a Codex session the app starts tells this Mac when a
turn ends (CC-65).
⌘K finds this Mac's sessions and the hosts' beside the tasks, by name, task, folder or branch,
and opens each where the app shows it (CC-69).
From a task In Review, Close and Send back run as cycle in the task's own worktree when this
Mac can: the core finds the worktree of the board's checkout that has the task's branch checked
out, and runs `cycle verify --close` or `cycle start <task> --reason` there, once, behind Touch
ID, on the person's own cycle login, and the sheet shows what cycle printed; otherwise they go
to the board as before, and the sheet says why (CC-62).
From a task In Progress, Hand in for review runs as cycle the same way: `cycle submit --note`,
the note whole as its one argument, so that the board gets the files the branch changed with the
note, as from the person's terminal. cycle writes what `cycle submit` writes there: it commits
on the task's branch the task's record, unless the board keeps the records, and AGENTS.md's CC
block when it settles it; it removes the task's grant file and clears `CLAUDE.local.md`, and it
pushes nothing and opens no pull request.
Without a worktree on this Mac, the hand-in goes to the board as before, with the note alone,
and the sheet says why (CC-83).
While no board is paired, a launch opens the onboarding, six steps from opening the app
to a board's room in the world picked, and so does opening the app again; Set up CC for
Mac… opens it again (CC-15, CC-18, CC-68, [The onboarding](#the-onboarding)). A new
access request, a hand-in, a
grant about to end, and what happened on the board (a request decided, a task closed,
sent back, paused or canceled, a grant expired) post a macOS notification, whose click
opens its page in the Studio (CC-7, CC-32, [Notifications](#notifications)). A session you started, in a
paired board's checkout, that waits for you in its terminal is a question: the menu, the Island,
the board's room and every world count it with what waits; the Island, the room, the Office's
own office and the Terminal list it, Orbit only counts it, and it posts a notification of its
own, each opening the session's page; the app answers none (CC-67).
Everything else is on the board `pow/cc-app`, in the plan P-1 "CC for Mac".

**Apple silicon only, macOS 13 or later.**

## How it is built

- `core/` is the core: TypeScript, compiled by [bun](https://bun.sh) into one
  executable, `cc-core`. It is the app's only link to CC. It reads one JSON request
  per line on stdin, writes one answer per line on stdout, and exits when its stdin
  closes, once its last answers are out, so it cannot outlive the app. It reads each
  paired board on a budget and keeps one bounded view of each, in memory only, for the
  app to ask for: while a window shows boards, as the window needs, and while none does,
  from the board's events feed, as the menu needs (`core/PROTOCOL.md`, "The board
  reader" and "Following the events feed").
- The core also learns this Mac's Claude Code sessions (CC-52), for the app to ask for
  in `sessions.view`: each one's folder, its branch, the board its checkout's
  `.zones/board.json` names and the task the branch binds, who started it, and its
  state since when (`core/PROTOCOL.md`, "This Mac's sessions"). The app asks for them every 2
  seconds while the Studio's window is open, and while it is closed every 5 seconds, naming no
  claude, while the Island shows or a paired board's Questions notifications are on (CC-67),
  and not at all otherwise: the core then runs no `claude agents --json`, and learns a Claude
  Code session's state from the hooks alone, so without the hooks no question of Claude Code's
  is learned while the window is closed, and a Codex session's the app started from its terminal
  in herdr-core, as with the window open (CC-65); and, asked from the app's launch, it opens the
  hooks' socket and starts herdr-core at launch. `cc-hook`, compiled from
  `core/src/hook/` into an executable of its own, is the hook Claude Code runs: it tells
  the core's socket each event and prints nothing. The core listens for it in a 0700
  folder of this Mac user's own under `TMPDIR`, and removes the socket as it exits:
  that socket is all it writes to disk, and `.zones/board.json` all it reads. The
  programs it runs are the claude the app names, as `claude agents --json`,
  `/usr/bin/git`, `/bin/ps`, the cycle the app names, for a session's start (CC-60), for
  a close or a send-back (CC-62) and for a hand-in (CC-83), `/usr/bin/ssh`, for the hosts the
  person names (CC-64),
  the codex the app names, for a Codex session's start, and `/usr/sbin/lsof`, for the folder a
  codex the app did not start works in (CC-65),
  and the app's own herdr-core, hc 0.1.23. The core lists herdr-core's terminals, starts claude
  in one for a session's start (CC-60), and names the attach the app's terminal view runs for a
  session's terminal (CC-61), in which the person types: only their keys and paste reach the
  session, with a terminal's standard answers to what the attach asks of it. Neither the core
  nor the app types into a terminal on its own. Each program runs by its
  absolute path, in an environment the core builds whole. That herdr-core keeps its own state and data in
  `~/Library/Application Support/CC for Mac/herdr/` and its socket in the core's folder,
  and starts itself through launchd, so its terminals outlive the app; the person's own
  hc is never read or touched.
- Since CC-65 the core lists Codex's sessions too, with their engine: those the app starts in
  its herdr-core, with the state Codex reports in their terminals and the turn's end that
  `cc-hook` sends when Codex runs it as its notify program (`cc-hook <socket> <payload>`, with
  nothing of the conversation), and any other codex `/bin/ps` names, in the folder `lsof`
  tells, as not reported. A Codex start runs the codex the app names with its settings on the
  command line alone, and writes nothing under `~/.codex` (`core/PROTOCOL.md`, "Codex's
  sessions" and "A Codex session"). Its terminal is attached on its page as a Claude Code
  session's is (CC-61), for the person to type in.
- `app/` is a Swift package. `CCCoreLink` starts the core with an allowlisted
  environment and talks to it; it uses Foundation only, so its tests run on macOS
  and on Linux. `CCForMac` is the menu bar app, built on macOS only.
- The app bundle carries the core at `Contents/MacOS/cc-core`, and beside it `cc-hook` and `herdr-core`,
  which `tools/herdr-core/fetch.ts` fetches from releases.herdr.dev and refuses unless it matches
  CC-8's pins (`tools/herdr-proof/pins.json`). herdr-core's licence and notices are in
  `Contents/Resources/Licenses`, and its config, which turns its notes off, in
  `Contents/Resources/herdr-core`.
- `vendor/design-system/` holds byte-for-byte copies of the design system's files
  the app uses, and `PROVENANCE.json` records where each came from. `tools/brand/`
  renders the icons from them into `app/Resources/`; nothing in the app draws the
  mark by hand.
- `CCTokens` holds the design system's tokens, from a copy of pow/commitcycle's
  `design-system/` in `vendor/`: every value in both themes, the type styles, the
  icons and the logos as path data, and a WCAG contrast function. It is Foundation
  only, and its tests run on Linux too. `CCDesign`, on macOS, turns them into AppKit
  and SwiftUI: colours that follow the appearance, the bundled Plus Jakarta Sans,
  spacing, radii, shadows, gradients, the one motion helper, the design system's
  button (`.buttonStyle(.cc(.primary))`, `.outline`, `.ghost` or `.danger`, regular or
  `.small`), the design system's keyboard focus (`.ccFocusRing`), and the icons and logos
  as shapes. See [Design tokens](#design-tokens) and [Keyboard focus](#keyboard-focus).
- `CCForMacUI`, on macOS, opens the app's screens in windows, and keeps the catalog of
  screens that `RenderScreens` draws to PNGs in CI. See
  [Windows and pictures](#windows-and-pictures).
- `CCTerminal`, on macOS, is a session's terminal (CC-61), on the session's page while the
  core lists a session in it: SwiftTerm's view, and in a pseudo-terminal the attach the core
  names for the session's herdr-core terminal, run exactly as named, with the environment the
  core built whole (the app's herdr-core's, and `TERM`) and none of the app's descriptors. Only
  the person's keys and paste reach the session, with a terminal's standard answers to what
  the attach asks of it, such as device attributes, the cursor's position, its colours and
  focus reports: it sends no mouse report and no arrow key for the wheel, answers no OSC 52 or
  kitty clipboard read, and opens no link. SwiftTerm 1.99.6 is a dependency on every
  platform, so that `app/Package.resolved` is one file; only `CCTerminal` uses it, and Linux
  builds none of its library.
- `tools/term-harness/` is CC-4's terminal harness, a Swift package of its own that no
  part of the app links: it replays a Claude Code session recorded with `script -r` into
  SwiftTerm's view and measures it, and runs a program in that view for CC-8.
  `docs/proofs/terminal.md` states the thresholds, the method and how to run it.
- `tools/codex-proof/` is CC-54's Codex notify proof, which no part of the app or the core
  uses: it runs Codex sessions with a notify program given only on the command line, some
  under herdr-core, and reports what reaches a listener and whether `~/.codex` changed.
  `docs/proofs/codex.md` states the thresholds, the method and how to run it.
- `CCStudioModel` holds what the screens show: their states, and the words, notices and
  buttons of each, which a presenter makes from the state. `CCPairing` pairs this Mac
  with a board through the core and keeps the keys through a `KeyStore`: the Keychain
  in the app, a fake in the tests. Both are Foundation only, and their tests run on
  Linux too; `CCStudioModel` links no core, so `RenderScreens` still cannot start one.

## Build and test

There is no CI any more (the owner's decision, 2026-12-21): GitHub Actions runs nothing
for this repository. A change is merged on the Linux checks below, all of them green,
and the owner checks it on their Mac afterwards with `tools/mac-check.sh`.

You need bun 1.4.4 and Xcode 26 or 27 (Swift 6). From the repository root:

```bash
cd core && bun install --frozen-lockfile && bun run typecheck && bun test && bun run build && bun run build:stub && cd ..
```

That leaves the core for this machine at `core/dist/cc-core`, and next to it the
stub board the tests read through it, `core/dist/stub-board`. Test the Swift side
against them:

```bash
CC_CORE_BIN="$PWD/core/dist/cc-core" CC_STUB_BOARD_BIN="$PWD/core/dist/stub-board" swift test --package-path app
```

Without `CC_CORE_BIN`, the tests that need the real core are skipped and the rest
run against stand-in cores. The board reader's tests need `CC_STUB_BOARD_BIN` too,
and are skipped without it.

On Linux, run the same tests in the official Swift container, with the Linux core:

```bash
docker run --rm -v "$PWD":/w -w /w -e CC_CORE_BIN=/w/core/dist/cc-core -e CC_STUB_BOARD_BIN=/w/core/dist/stub-board swift:6.4-noble swift test --package-path app
```

A change to `tools/mac-check.sh`, or to the job in `.github/workflows/ci.yml` that
calls it, passes the script's own checks on Linux too:

```bash
shellcheck tools/mac-check.sh tools/mac-check/*.sh
tools/mac-check.sh --dry-run
tools/mac-check/test.sh
bun test ./tools/mac-check/drift.test.ts
```

`test.sh` runs the script with stand-ins for the Mac's commands on `PATH`, and checks
that what it changes is put back after a pass, a failure, Ctrl-C and SIGTERM.
`drift.test.ts` fails when a step is in the script and not in the `App on macOS` job
of `ci.yml`, or the other way round, or the two differ in order, name or timeout.

A change to the release (`app/scripts/release.sh`, `app/scripts/release/`,
`app/scripts/version.sh`, `app/scripts/make-app.sh`, `app/scripts/sign-and-notarize.sh`,
`app/entitlements/`, `tools/herdr-core/`, `tools/herdr-proof/pins.json` or `tools/release/`)
passes the release's own checks on Linux too (CC-53):

```bash
shellcheck app/scripts/release.sh app/scripts/version.sh app/scripts/release/*.sh tools/release/*.sh
app/scripts/release.sh --dry-run --no-mac-check
app/scripts/release/test.sh
bun test ./tools/release
```

`test.sh` makes releases on stand-ins for Apple's tools, in bash 5, and in bash 3.2 with
`RELEASE_TEST_BASH=<a bash 3.2>`, and checks that its checks catch planted copies that
break the signing rules, for herdr-core and cc-hook too, strip the core or cc-hook, upload or
log a secret, or zip an app whose executables are not as they were signed. It also publishes
on stand-ins for gh and git that reach nothing, and checks each refusal of `--publish` before
anything is published (CC-59). `tools/release` checks the version and each refusal, against
reports `tools/mac-check.sh` itself wrote on its stand-ins, and the cask
`tools/release/cask.ts` writes for a recorded release; when `tools/mac-check.sh` changes its
steps, record them again with `tools/release/record-fixtures.sh`.

What only a Mac can check, the owner checks after the merge, from a clean clone at the
merged commit, with one command:

```bash
tools/mac-check.sh --app-steps
```

Run it from a Mac user of its own, an Administrator, that has never used CC for Mac,
and leave the Mac alone until it ends. With `--app-steps`, five steps drive the
desktop: they open CC for Mac and the Finder, send keys and clicks through System
Events, change dark mode and take whole-screen pictures, into `capture/` and
`screens/menu/`. Without it, those five are skipped, so the run cannot exit 0. Set
up that Mac user once:

- Xcode 26 or 27 (Swift 6), opened once and selected with `sudo xcode-select -s`;
- bun 1.4.4 (`curl -fsSL https://bun.sh/install | bash -s bun-v1.4.4`), and `jq`,
  which macOS 15 and later include;
- for the terminal it runs in, in System Settings › Privacy & Security:
  Accessibility, Screen Recording, and Automation of System Events (macOS asks for
  the last one when the run starts).

It runs what CI's `App on macOS` job ran, a step at a time and in the same order: it
builds the core, cc-hook and the stub board for darwin-arm64, fetches herdr-core and checks
it against CC-8's pins, runs the Swift tests against them, draws and compares the pictures, builds the app and signs it ad hoc, checks the
bundle, runs the smoke tests, `tools/check-no-keys.test.sh` and the menu captures,
then the focus pictures and the UI tests with keyboard navigation on, and zips the
app. It keeps the Mac awake with `caffeinate` while it runs, and uploads, pushes and
sends nothing. `--dry-run` lists every step with what it runs and runs nothing, and
`--prebuilt-cores` takes the core, cc-hook and the stub board already in `core/dist` and
builds none; herdr-core's fetch still runs on bun. `--step <name>` runs one step alone, as CI runs it: it writes
`screens/`, `capture/` and the zip at the repository root, and does not check that
the steps before it passed. One run at a time holds `build/mac-check/.lock`.

Each run writes one folder, `build/mac-check/<short sha>-<UTC time>/`, ignored by git:

- `report.md`: the commit, the macOS, Xcode and bun versions, each step's result
  (passed, failed or skipped, and why) and its time, and the last 40 lines of each
  failed step's log. Nothing secret, and the home folder only as `~`.
- `logs/<step>.log`: each step's whole output, with the shape of a key left out, and
  `logs/preflight.log`: what macOS lets the terminal do, and the settings as the run
  found them.
- `screens/`, laid out as CI's `screens` artifact was, and `capture/`, as its
  `menu-bar-capture` artifact was.
- `CC-for-Mac.zip`: the app, zipped only when every step before it passed.

At the end it prints the folder's path and one line: the commit, macOS, Xcode, how
many steps passed, failed and were skipped, and the exit code. Send back `report.md`
and that line, and the pictures or a log when asked.

It exits 0 only when every step passed. A step that fails makes it exit 1: the steps
that need its output are skipped, and the rest still run. A skip is not a pass: when
none failed and one was skipped, it exits 2. A step is skipped, and the report says
why, when a tool it needs is missing, when it reads the unified log and the Mac user
is not an Administrator, when the terminal may not do what it needs, or when macOS
refused a capture while it ran. The reason names where to allow it, in System
Settings › Privacy & Security: Accessibility, Automation (System Events under the
terminal) or Screen Recording. Every step is skipped in a shell under Rosetta. It
exits 129, 130 or 143 when closing the terminal, Ctrl-C or SIGTERM ends it, still
writing the report, and 75 when another run holds the lock.

The steps that open the app (`restart-smoke`, `smoke`, `appearance-smoke` and
`capture-menu`) run only in a Mac user that holds none of CC for Mac's own data: no
board paired in the Keychain and none of the app's defaults, with no CC for Mac or
core running in any Mac user. Anywhere else they are skipped, so the check never
meets the owner's boards, keys or settings.

What it changes, it puts back when it ends, on a failure, on Ctrl-C, on SIGTERM and
when the terminal closes: keyboard navigation (deleted again if it was not set), the
Mac's appearance, the run's own keychains in the keychain search list (it never
empties the list, and leaves it alone if it cannot read it), and the app's defaults,
but only after a step that opens the app ran, and never while a CC for Mac it did not
start runs. It prints the settings as it found them first, with how to put each back
by hand should it be killed. What a step started from this checkout's own builds and
left running, it ends by its pid: only this Mac user's processes that were not there
before the step, never by name.

## Design tokens

The Swift under `app/Sources/*/Generated/` is written by `tools/tokens/generate.ts`
from what `vendor/` holds, and CI fails when it differs. Never edit it: change the
sources and run the generator.

- `vendor/design-system/` is a byte copy of files of `design-system/` in
  pow/commitcycle, at the commit `PROVENANCE.json` records with each file's SHA-256.
  CI never fetches pow/commitcycle; it checks the copy against its record.
- `vendor/hugeicons/icons.json` holds the icons `tools/tokens/icons.txt` lists, from
  `@iconify-json/hugeicons`, pinned in `tools/tokens/package.json` and `bun.lock`.
- `tools/tokens/skip.json` lists, with a reason, each token the app does not generate.
  A token that is neither generated nor skipped fails the check.
- `tools/tokens/pairs.json` lists the colour and ground pairs the app draws, with what
  each is for; a Linux test measures each in both themes against WCAG's minimum for
  that use. A screen adds the pairs it draws.

```bash
cd tools/tokens && bun install --frozen-lockfile && bun test && cd ../..
bun tools/tokens/generate.ts           # write the Swift, and vendor/hugeicons
bun tools/tokens/generate.ts --check   # what CI runs
```

To re-vendor, see first what changed upstream, against a checkout of pow/commitcycle
(CI never runs this):

```bash
bun tools/tokens/check-upstream.ts ../commitcycle
```

The app takes every colour, font size, spacing, radius, shadow and animation timing
from a token. `tools/guards/no-raw-values/` fails CI on a raw one in `app/Sources/`,
on an animation outside `CCDesign/Motion.swift`, and on the old kit's names; a line
that must keep a raw value says why, on that line: `// no-raw-values: <the reason>`.
The guard reads the code as text: it knows the calls and labels these values are
written in, not every way a value can travel.

```bash
bun tools/guards/no-raw-values/guard.ts app/Sources
```

Nothing on Linux compiles the targets the manifest declares on macOS only, so
`tools/guards/imports/` reads every Swift file in every target for a type it names whose
module it does not import, directly or through an `@_exported` import (CC-27). It reads
the code as text: it knows the package's own modules and their top-level types, not
Apple's.

```bash
bun tools/guards/imports/guard.ts app
```

## Run

The core on its own answers one JSON request per line, and exits when its stdin
closes. From source, `bun run core/src/main.ts` does the same:

```bash
echo '{"id":1,"method":"hello"}' | core/dist/cc-core
# {"id":1,"result":{"name":"cc-core","version":"0.1.0","protocol":1}}
```

From source, with no bundle, the app finds the core through `CC_CORE_BIN`:

```bash
CC_CORE_BIN="$PWD/core/dist/cc-core" swift run --package-path app CCForMac
```

To build the app itself, signed ad hoc, at `app/build/CC for Mac.app`, with the herdr-core it
carries fetched first (`bun run build` leaves `cc-hook` beside the core, where make-app.sh takes it):

```bash
bun tools/herdr-core/fetch.ts && app/scripts/make-app.sh core/dist/cc-core
```

A bundled app only ever runs the core inside it, and never reads `CC_CORE_BIN`. It
also carries the four weights of Plus Jakarta Sans and their licence in
`Contents/Resources/Fonts`, which it registers at launch; run with `swift run`, text
falls back to the system's font.

To check that the core starts with the app and ends with it, whether the app quits
or is killed, and that a window opens and closes while the core carries on:

```bash
app/scripts/smoke.sh "app/build/CC for Mac.app"
```

The app writes what it does with the core to the unified log. To follow it:

```bash
log stream --level info --predicate 'subsystem == "com.commitcycle.mac"'
```

## Windows and pictures

Every screen opens in a window one way, and becomes a picture to review one way (CC-12).

- `CCWindowController`, which the app delegate owns, shows a screen's SwiftUI view in
  an AppKit window, through `NSHostingView`, and brings it forward. While any window
  is open the app is a regular app: it has a Dock icon, the app icon in its bundle, an
  app menu and the standard Edit shortcuts. Once the last window closes it is an
  accessory again, and the menu bar item and the core carry on.
- No window has a title bar of its own (CC-16). `CCScreenWindow.make`, which makes every
  window, gives it a full-size content view and a transparent title bar with a hidden
  title: the canvas runs to the window's top edge, and the system's own three buttons sit
  inside it, in a band as tall as the title bar was (32 points on macOS 26,
  `CCScreenWindow.band(of:)`). The screen's hosting view is still the content view, under
  the band too, and SwiftUI lays the screen out below the band, the top of its safe area,
  so nothing is drawn under the buttons, at its whole size: the window is the band
  taller, as it was the title bar taller. A press in the band goes past the hosting view,
  which would take it for itself, to the window, which moves as it does by a title bar.
  The window keeps its title for the Window menu, Mission Control and VoiceOver.
- `CCCatalog` registers each screen with its states and the fixture data that puts it
  in each. A screen task adds its entry there. The first two are the token specimen,
  every colour, type style, spacing step, radius, shadow, gradient and icon and the
  logo, a page to a state; and the canary of standard controls: a focused text field,
  a default button, progress, a list, a table and a scroll view.
- `RenderScreens` draws every entry and state, in light and in dark, at the screen's
  minimum size and, if a person can resize its window, at 1440×960 points (the
  onboarding's window has one size), into 2x sRGB PNGs, with an `index.json` that
  names each file's screen, state, theme, size and pixel dimensions, and how it was
  taken. Each picture is its whole window, opened through `NSHostingView` on a display
  of RenderScreens' own at 2x and captured live with `screencapture -l`: the band at its
  top, with the window's buttons in it, over the screen at its size, so a picture is a
  few points taller than its size's name says, and `index.json` gives the window's size
  and the band's. It fails when a face of Plus Jakarta Sans does not resolve, when macOS
  will not make that display, and when a picture is missing, one flat colour, not 2x, not
  its ground in its margin, not its ground in the band anywhere but the window's buttons
  (the canvas, or bg-solid for a sheet; the margin is read 16 points in from the left, but
  in the Studio's window, whose sidebar's foot rises past halfway down there, in the canvas
  right of its panel; the find panel's margin holds its card's shadow,
  so the band alone shows its ground there), or without those buttons inside the band, or, for a screen that shows focus
  such as the canary, taken while it was not the active app with the window key. A
  picture taken so is set aside and taken again once every other picture is drawn, after
  RenderScreens brings itself forward, and the second one is kept, with its line of
  `index.json`: only a second picture taken while another app is in front fails the run,
  and its problem says it was the second try (CC-84). It never starts the core, and it is
  never part of the app.

To draw them on a Mac, into `screens/`:

```bash
swift build --package-path app --product RenderScreens
"$(swift build --package-path app --show-bin-path)/RenderScreens" screens
```

It registers the fonts in `vendor/design-system/fonts`; `--fonts <folder>` names
another folder. A window draws at the scale of the display it is on, so on a 1x
display, as a CI runner's is, a picture would be 1x text doubled: RenderScreens makes a
virtual display at 2x, with CoreGraphics' `CGVirtualDisplay`, which macOS has but does
not publish (`app/Sources/VirtualDisplay`). It shows as a second display while
RenderScreens runs, and goes when it ends. The pictures are live captures because
`cacheDisplay`, which drew them at first, leaves out what AppKit draws in layers of its
own and SwiftUI's blur: the focus ring of the focused field and scroll bars that are
always shown were missing from its pictures, and shadows were drawn without their
blur. macOS asks the first time whether the terminal may record the screen.

With `--live <screen> [--state <name>] [--theme light|dark]` it opens one state in its
window instead and prints the window's number. `tools/render/compare.sh` uses it to put
two more pictures beside each of the canary's minimum-size pictures: its live window,
band and buttons and all, captured with `screencapture -l`, and the same window drawn
with `cacheDisplay`, which draws only the screen below the band, so that what one draws
and the other misses shows. The script needs
`jq`, which macOS includes from 15; on 13 and 14, `brew install jq`.

With `--focus <folder>` it draws keyboard focus instead, walking it through states of the
Studio, its pages, the pairing view, the onboarding, the Notifications window and Settings (`focusWalks` in RenderScreens), each at its
minimum size, in light and in dark: the window as it opens, then after each press of Tab,
round the window's controls once, until focus is back on the first, or, for the Studio's
warning line, as far as its Retry. Each picture is `<screen>-<state>-<theme>-focus-<n>.png`,
n the Tabs pressed, and the log says where focus is in each. Every stop shows the design
system's focus outline ([Keyboard focus](#keyboard-focus)): the walk is the keyboard's from
the stop the window opens with, while the catalog's other pictures, as windows that open,
show none round the focus they open with (CC-76). It fails unless the window is
key, each Tab moves focus, focus lies inside the window, the scroll view it lies in shows
its outline whole, and each round comes back to its first stop, within the Tabs its walk
counts for it (a plan's page, 43) or 40, and it needs keyboard
navigation on (System Settings › Keyboard › Keyboard navigation), so CI runs it after it
turns that on, into `screens/focus/`.

```bash
tools/render/compare.sh "$(swift build --package-path app --show-bin-path)/RenderScreens" screens
```

In CI, the `App on macOS` job runs both on every push and uploads the folder as the
artifact `screens`, kept 14 days from `main` and 3 from a branch: download it from the
run's page, under Artifacts, or with `gh run download <run id> --name screens --dir screens`.

`smoke.sh` opens and closes a window in the built app with signals: SIGUSR1 has the
app open the catalog's first screen and SIGUSR2 close every window. Only a process of
the same user, or root, can send them, and they open nothing but what the catalog
draws, with its fixture data. With every window closed, it opens the app again with
`open`, as Finder does, and checks what the reopen opened: with no board paired, the
onboarding at step 1 and, once `onboardingFinished` is set, at step 2 (CC-18). It puts the
app's `onboardingFinished` back as it found it.

The tests in `app/Tests/CCForMacUITests` open windows through the controller and
check the activation policy and that a window, once laid out, keeps its screen's
minimum size, press Tab and Return in the canary's window, through
`NSApp.sendEvent`, with a helper that reports which element has focus, and draw a
state to check its picture, or, on a 1x display, check that the renderer refuses it.
Every catalog screen's window, made through `CCScreenWindow.make`, has no title bar of
its own (CC-16): a full-size content view, a transparent title bar and a hidden title,
its title kept, closable, miniaturizable and, where the screen is, resizable, the
screen's whole minimum size below the band and the three buttons inside the band. A
press in the band, clear of the buttons, goes to the window's own frame, as a press in a
title bar does, never to SwiftUI's hosting view. The window server moves a window, and a
drag posted on the app's own queue moved none on CI's runner, so the test checks what
decides it, and the owner drags a window by hand.
In the pairing view, with the app's own flow and a core that records what it is
asked, ⌘V pastes a board's name, Return asks for a code, Escape takes the code back,
and Tab moves through the view in order. In the Studio, in each of its catalog states,
Tab reaches every control in reading order, and Space or Return on each calls one of
its ten actions, with the presenters' URL; ⌘R reads the board again; ⌘W closes the
window through the main menu's Close, and the menu bar item and the core carry on; and
a session with its fixtures leaves only the app's own defaults, and no task title in
the app's Application Support or Caches. That session starts with no appearance kept in
the test process's defaults, which outlive a run on a person's Mac, so that its own
write shows (CC-47). On its pages, Return on a row opens the row's
page with focus on its title, ⌘[ and Escape go back, and back in the room focus is on
the row that opened the page, while a Tab pressed at once after Return or Escape stays
where it put focus; Tab reaches every control of each kind of page in reading order
from its title, VoiceOver finds the title and each part's title as headings, read,
where macOS trusts the test's process for Accessibility, from the window's accessibility
tree in that process or through the accessibility API (where it does not, the test
records one issue that says how to give it, and opens no page: CC-70), and a session of
pages writes nothing it showed to disk (CC-21).
SwiftUI keeps a proxy view of its own over
each button it draws, which AppKit cannot name, so the test tells each stop by where
it lies and names it by what Space does there: asks for a code, confirms the code
(CC-41), or takes the code back. Tab reaches buttons only with keyboard navigation on
(System Settings › Keyboard), which CI turns on, with
`defaults write -g AppleKeyboardUIMode -int 2`, and requires, with
`CC_FULL_KEYBOARD_ACCESS=1`; without it, the test says the Tab order was not checked.
In the onboarding, with the app's own flow and a core that hands over a key once told
the code was typed, the keys alone go from the welcome to Open CC: Tab through each
step, ⌘V into the board's field, Return there asking for a code and, once the key is
stored, pressing Continue, Space on each Choose… of the tools and the repositories, which
asks for its open panel, and Space picking each world, which the Studio is told to show, and
each appearance, which the window draws at once. In its window the proxy does not always
lie over the button that has focus, so its test tells each stop by what Space does there
alone, from no control focused.
The key helper holds a window key in the active app for a second before a test goes on,
and brings the app forward again before a key where it went to the back: the controller
makes the app an accessory as its last window closes, and the system sends the app to
the back a moment later, after the next test's window, opened at once, took the keys.
Every other window of a run lost its keys so, until the helper waited (CC-45). The log
says each time a key needed the app brought forward again.
The first window test waits until the test process's main run loop is held before it
makes the shared application, so that no stop AppKit makes can end that loop. A test
process whose run loop ends while a window test runs fails, naming the test, and one
whose main thread stops answering for a minute and a half fails with that thread's
stack. CI runs them in a test process of their own, after the smoke test and before it
zips the app:

```bash
swift test --package-path app --filter CCForMacUITests
```

## Keyboard focus

Every control that takes focus draws the design system's focus when it has it and the
outline shows ([When the outline shows](#when-the-outline-shows)), from macOS 14: the
2-point `primary` outline, 2 points out from the control, its corners the control's grown by
as much (ui-craft.md, The craft floor; app.css `:focus-visible`), in the place of the
system's ring, which measures 2.15:1 in light, under the 3:1 focus needs (CC-20). It is an
outline, never `shadow-glow`.

- One modifier draws it, in CCDesign: `.ccFocusRing(cornerRadius:)` on the control itself,
  which follows its focus, or `.ccFocusRing(cornerRadius:isFocused:)` where the view already
  binds it, as the pairing view's field and the Studio's boards do. It turns the system's
  ring off on that control only, with `.focusEffectDisabled()`, which macOS 13 does not
  have: **on macOS 13 the modifier draws nothing, and the system's ring stays.** A text
  field's ring is AppKit's, which `.focusEffectDisabled()` does not reach, so the modifier
  turns it off on the field that has focus (`focusRingType`). It changes neither which
  controls take focus nor their order.
- The design system's buttons draw it themselves: `.cc(...)` is a primitive style, which
  draws the button it is given as a button of its own, so it can turn that button's ring
  off. The Studio's boards and rows, the onboarding's world and appearance cards, which
  Settings' General tab draws too, Settings' tabs (CC-77) and the pairing view's field take
  the modifier where they are built.
- The outline lies outside the control, so whatever holds a control gives it room: the
  Studio's cards keep their rows `space-2` inside their edge, the sidebar's list of boards
  `space-1` from the top and bottom of its scroll view, and the worlds' switcher its
  options `space-2` apart. A focused control draws over its neighbours. A scroll view that
  takes `.ccScrollsToFocus()`, as the Studio's do, scrolls as little as brings the control
  that takes focus into sight with the outline's reach clear of its edge, so that Tab never
  takes focus below the fold unseen, nor cuts its outline there.
- The Notifications window's switches, on Settings' Notifications tab since CC-77, and Show
  the Island's on its General tab, are the app's own (CC-45): a button drawn as a switch,
  its track `primary` while on and `ink-500` while off, its knob `ink-50`, which Tab and
  Space reach as they reach the app's other buttons, and which VoiceOver reads and flips as
  the system's switch.
- SwiftUI orders Tab by where each control is in the window at that moment, a control
  scrolled out of sight included. A control above a scroll view, in the same focus section,
  comes after the controls scrolled up past it. Once the list has scrolled, Tab never
  reaches that control again: after the last row it goes to the first row, scrolled up above
  it. So a control and a scroll view below it are each a focus section, as the
  Notifications window's Open System Settings and list of boards are (CC-46); CC-45 had
  taken the system's AppKit switch for the cause. The Studio's sidebar and room are each a
  section (CC-14), and a board of the sidebar taking focus scrolls the page to its top, so
  that Tab comes into the page at Back (CC-21).
- `tools/tokens/pairs.json` measures the outline on every ground it is drawn on, at 3:1 in
  both themes. On the Studio's warning and danger lines `primary` measures 2.29:1 and 2.58:1
  in dark, so their button draws it in `primary-hover` (`.ccFocusRingColor`), the purple
  fill the design system lifts for a dark surface, 3.01:1 and 3.39:1 there; not
  `primary-text`, which is for text.

### When the outline shows

It shows only where the keyboard moves focus (CC-76), as `:focus-visible` matches in the
console and as macOS draws its own ring:

- Tab and Shift-Tab, and the arrow keys where a list, a grid or a world takes them, show it
  round whatever has focus, and it goes with focus as focus moves on.
- A click hides it: the left, the right or another mouse button going down in any of CC's
  windows. The next Tab, Shift-Tab or arrow brings it back, round the control that has focus.
- A text being edited, a field or an editor, keeps it however it got focus, as macOS keeps a
  field's ring: a field clicked into shows it, and typing in a field keeps it.
- No window of CC's shows it as it opens: the Studio, the onboarding, the pairing window, Find,
  the sheets and Settings. Their first focus stays where it
  was, for the keyboard, and shows once a key moves it; a field a window gives focus to too,
  so Find opens ready to type in, with no outline round its field.
- Every other key changes nothing: a shortcut with ⌘; Return, Space and Escape, which act on
  what has focus, or on the window, and move no focus; a letter typed, or one of the Terminal
  world's; an arrow that moves a field's caret; and the keys a session's terminal and the
  Island take for their own. The Island's chosen row is its own, not focus.
- One model decides: `FocusVisibility`, in CCStudioModel, which Linux tests. In CCForMacUI,
  `CCFocusVisibility` hears every key and click of CC's windows with a local monitor, which
  the app starts at launch, and is told by the window controller, the find panel and the
  sheets as a window opens; it hands what the model decides to CCDesign's `CCFocusOutline`,
  which every `.ccFocusRing` follows. A view can fix where the outline shows with the
  `ccFocusOutline` environment value, as the design's tests do. RenderScreens tells it that
  each of the catalog's pictures is a window that opens, and that a focus walk is the
  keyboard's, so that every stop of it shows the outline.

## Pair a board

The app reads a board with a machine key of its own, which the board makes when a
person pairs this Mac with it (CC-5). Choose **Pair a board…** in the menu and name
the board, `tenant/repo`:

1. The core asks the board for a code, with `POST /v1/pair`. The label it sends, which
   the board's machines list shows, in the Studio's Machines and in the console, names
   this Mac by its model and the day only, as in `CC for Mac · Mac15,6 · 2026-12-12`:
   never its name or its user's.
2. The view shows the code, `XXXX-XXXX`, and the minutes it has left. Signed in (CC-37),
   it offers **Confirm the code**, which opens the Studio's confirmation sheet; behind
   Touch ID or the Mac's password, the core sends `pair.approve` once, with the person's
   session (CC-41). Signed out, it says to sign in from **Sign in…** in CC's menu, or, in
   words, to type the code in the console under Settings › Connect a machine › From an
   editor: the app opens no console page for it.
3. The core asks the board every 2 seconds whether the code was confirmed. Once it was,
   the core collects the key, once, and hands it to the app in its answer to
   `pair.wait`, then forgets it. The app stores it in the Keychain, hands the core
   every board again, and only then says Paired.

The Keychain holds one generic password item per board, in the login keychain:
service `com.commitcycle.mac.machine-key`, account `tenant/repo`, and the board's
address as its comment. It is never synchronizable, never in the data protection
keychain, and keeps the default access list, on which only CC for Mac reads it without
asking; the core is never on it. The app reads every board's key as each core starts,
at launch and after each restart, and hands them to the core in `boards.set`.

Pairing a board again keeps the older key, as `tenant/repo#previous`, until the board
has revoked it. If the board does not, the view says the older key still opens the
board, keeps both, and offers to revoke it again. **Unpair…**, under each board in the
menu, has the board revoke the key with `DELETE /v1/pair`, and deletes it from the
Keychain only once the board answered 200, or 401 for a key it no longer holds; on any
other answer it keeps the key and says so.

The poll token that collects the key never leaves the core, and the core never sends a
pairing's POST or DELETE twice: one that gets no answer is reported, not retried. A board
that cannot be reached is said in plain words, as the Studio says it: the address not
found, the connection refused, reset or timed out, or the secure connection failed (CC-17).
When the board answers 410 for a code, expired or unknown, the view shows the board's words
and offers a new code. When its 410 says the pairing was already collected, the board
made a key whose answer never reached this Mac: the view says so, names the machine to
revoke, offers **Open Machines**, the board's machines in the Studio, where an owner signed
in revokes it (CC-41), and offers a new code.

**Cancel** takes the code back. If a poll is on its way, whose answer may carry the key,
Cancel stays busy until that answer comes: a key it brings is stored and shown, and a key
it may have lost is reported with the machine to remove. While a pairing or an unpairing
is under way, and while the view says an older key still opens a board or a key never
reached this Mac, **Pair a board…** and **Unpair…** bring the view forward as it stands:
only its own buttons, **Pair another board** among them, take such a notice away. The
core reads at most 20 boards, so a 21st is refused before the board is asked for a code.

**Each new build asks for each key once.** The app is signed ad hoc, so to the
Keychain each new build is another app: the first time a new build reads a board's
key, at launch, macOS asks whether CC for Mac may use it. Type your login password and
choose **Always Allow**, once per board. This lasts until the app is signed with a
Developer ID, which [the signing proof](docs/proofs/signing.md) (CC-3) prepares; whether
the prompts stop then is not yet measured.

To check that no key or poll token was left anywhere but the Keychain:

```bash
tools/check-no-keys.sh
```

It prints nothing when none was. It searches the app's and the core's own files in
`~/Library/Application Support`, `Caches` and `Preferences`, their crash, hang and spin
reports in `~/Library/Logs/DiagnosticReports` and `/Library/Logs/DiagnosticReports`,
and the last day of the unified log (`log show` over the processes `CCForMac` and
`cc-core` and the subsystem `com.commitcycle.mac`; `tools/check-no-keys.sh 3d` reads
three days), for `ccm_` or `pair_` and 32 hexadecimal digits, and for the value of
each key the Keychain holds for the app. It reads each value with
`security find-generic-password -w` into its own memory and hands it to `grep` through
a pipe, never printing it: macOS asks once per key whether `security` may read it.
Choose **Allow**, never **Always Allow**, which puts `security` on the key's access list:
any program you run could then read the key through it without asking. It names each
place and what it found there, and each folder it could not read, never the secret. On
a macOS runner, CI plants each kind in each place and checks that it names each one:
`tools/check-no-keys.test.sh`.

## The Studio

The Studio is the app's window: a room for each paired board, as the board holds it
(CC-14). **Open CC**, the menu's first item, opens it, and so do opening the
app again from Finder or the Dock and a launch, each while a board is paired: each through
`AppStudio.show()`, the one call the onboarding's Open CC makes too. Opened again while no
board is paired, the app opens the onboarding instead (CC-18, [The onboarding](#the-onboarding)).

- The sidebar holds the CC logo, the boards this Mac holds a key in use for (a board
  left with only an older key stays in the menu, to unpair), each its repo over its
  tenant, with **N waiting** when it has access requests pending, tasks In Review or
  questions of the sessions the person started (CC-67), and the This Mac card: whether
  the core runs and which, that this Mac's keys read and send a decision only once the person confirms it with Touch ID, **Pair a board…** and **Notifications…**, which opens Settings at its Notifications tab ([Settings](#settings)). The worlds' switcher under it is the
  sidebar's last control: the appearance control that lay under the switcher went to
  Settings' General tab (CC-77).
- A board's room shows its last read, its counts (Triage, Todo, In Progress, In Review
  and Done), its tasks In Progress with their plan chip and grant, what waits (its
  access requests, the questions of the sessions the person started, and its tasks In
  Review), its zones and its plans. A question (CC-67) is a session the core reports
  waiting, for a permission, an answer, a plan, a form or a sign-in (Codex's, CC-65), or for
  what it does not say, Claude Code's or Codex's, started by the person or from the app, in a
  checkout of the board: never a Lead's, an SSH host's, nor one in no paired board's checkout.
  Its row says who asks (the session's name, else its task's session, else its folder's name,
  a Codex session's naming Codex), what it waits for and since when, with
  **Answer in its terminal** under them, and the list says once that they are in the session
  only, not on the board's record. A row opens the session's page, or the board's Agent
  sessions for a session with no task; nothing answers it, and the app types into no
  session. The questions count while the core runs and the board's key works. A list the reader
  capped ends with **Show 30 more**, which lists 30 more of that list in place, the
  other list as it was, up to 150 rows, and from there says how many it leaves out. When the board cannot be read, the room keeps the last
  good rows under one line that says why and what to do, with **Retry** or **Pair
  again** where they help. The line stays while the core reads the board again, and
  **Retry** shows it is working until the read ends; a board the core holds no key for
  is not read, and its line says so, with **Pair again**. While the core is stopped, and
  after it starts again until it says how the board's read went, the rows are marked as
  not updating, or as stale.
- Every row opens its page inside the Studio, over the board's room (CC-21): a task, the
  board's access requests, its zone map, its plans and a plan. A page shows what the
  board holds; a pending access request carries **Approve** and **Deny**, and a task the
  moves its state allows (CC-40) ([Decisions from the Mac](#decisions-from-the-mac));
  nothing else on a page writes: a
  task shows its spec, details, criteria with who checked them, its grant and declared
  zones, every file it touched, 100 a page, its hand-in or last reply, its pull requests,
  each opening on github.com when it is one of the board's repository, the open tasks that
  expect or touched the same files, 5 a page, and its 25 newest events, paging back to its
  first (CC-73); the requests show those waiting on a decision, then the decided; the
  zone map each zone's owner, default, paths and risk; the plans each plan's state and
  progress; a plan its phases, items and their tasks. A list the board holds past one page
  shows a page at a time, with where the page is and **Previous** and **Next** under it,
  '31–60 of 75': a column of the Board page 30 rows a page, the requests and the zone map
  60, the plans 50, and a plan's phases and items in pages of at most 12 phases and 60
  items (CC-72). A task's card on the Board page, its rows in the room and the menu, and its
  page carry the console's card flags that apply, in the console's order: PR merged, N PR
  open, Needs attention, No PR in 14 days, Grant expired and .md diverges, each with its
  VoiceOver label; the Board page's stat chips count, after in review, those in review
  with PR merged (CC-72). Its rows open their pages in turn,
  a task's plan, a plan's tasks, a request's task, and **Back** goes to where the page was
  opened from, at the top of that page. Each page is drawn loading, read, empty, not
  found, when the board cannot be reached, when it refuses the read, and when it is not
  paired any more, keeping the last good read under a line that says why, as the room
  does; a page of a board nothing reads, or not paired any more, shows nothing of what was
  read, and no time. A task's goal and non-goals are prose on the page's ground, the rest
  of each page's parts in cards.
- The app opens no console page for a decision (CC-41), and `Place` has no case for the
  console: **Decide in the console** went with CC-40, as a task in review is closed or
  sent back in the app, and the pairing view's **Open Connect a machine** went once the app
  confirms a pairing code itself. The link test walks every presenter and pins that no
  place opens the console and no console link's words come back. No access request is
  decided in the console: where the app cannot decide one (its core is not running, or its
  board refused a decision from this Mac and nobody who may decide it is signed in), the
  page says why, and how to sign in (CC-37). The one web address the app opens in the
  browser is a pull request or a commit of the board's repository on github.com, through
  `GitHubPage` (CC-36), from the GitHub page and, since CC-73, from a task page's pull
  requests, whose button says on its line what it does before it does it:
  'Opens github.com in your browser'. The window's decisions are a pending request's
  **Approve** or **Deny**, which open the confirmation sheet ([Decisions from the
  Mac](#decisions-from-the-mac)), and, since CC-38, its forms' writes, which open it too:
  **New task…**, **Scope it…**, **Edit the spec…**, **Move to Todo**, **Ask for access…**
  and **File a task…**, and, since CC-74, **Amend the ask…**; and, since CC-40, a task's
  moves, which open it too: **Start
  work**, **Pause**, **Cancel task**, **Hand in for review**, **Renew grant** and **Send
  back**, and a reviewer's **Check**, **Uncheck** and **Close the task**, as the person
  signed in; its other controls open a page in the app, read a board again, list more rows,
  turn a list to its next or previous page (CC-72), turn a task's files, related tasks or
  overlaps, or a file's tasks, to the page before or after, or show a task's newest events
  again (CC-73),
  show a task's earlier events or its audit record (CC-33), copy a task's prompt for Claude
  Code or its branch (CC-35), open the pairing window, open Settings at its
  Notifications tab or save the board's
  export, to the file the person chooses in a save panel (CC-36).
- How near a task is to the gate (CC-85): a task's page in Triage or Todo says it in a part of
  its own after its facts, and the scope form says it as the person types. Each shows the count,
  **Spec n/5**, as the console counts it, and each answer the task lacks in the gate's own words;
  once its spec is complete, each zone the gate would refuse it for: one the zone map does not
  hold, or a high-risk zone it writes whose owner has not approved it, with the access request
  that already asks for it; and, with nothing missing, that the gate would accept it now and that
  the board decides, when the task is moved to In Progress. The form puts its count over its
  buttons and the gate's words under each answer. The core says it from its copy of the board's
  rules in `core/vendor/commitcycle/`, files of pow/commitcycle taken at the commit its
  `PROVENANCE.json` names, with each file's hash, which a test holds the copy to. For a high-risk
  zone it needs the access requests the board approved: a task's page that declares one reads
  them, as the console does, after its own reads and beyond their share of the board's budget,
  and the scope form takes what the page read, as it asks the board nothing and sends nothing;
  until they are read, and once a request of the task is decided until the page reads them again,
  each says whether the owner approved is not known. What the form sends is what it would send
  without it, whatever it says, and Save is never kept from sending: the board decides. A field
  the core could not read whole, and the zones of a task that declares them until the person
  changes them, are as the board holds them, as the core's reader last read the task. A task that
  declares no zones at all, which the gate refuses until it declares a list, even an empty one,
  is sent with the zones the person chose, or none, as the console's scope form sends it, and the
  preview counts them so (CC-87). The Board page's stuck rows come from the same copy.
- A task's page shows the mentions waiting on it (CC-42): what another task's agent told it
  through the board and nobody acknowledged, newest first, each from which task, when, by
  whom and the board's words, the checkout it names marked as claimed, not checked. Each opens
  the sending task's page; the page says when none waits. The app sends no mention and
  acknowledges none. The Settings page shows the organization's plan while a person is
  signed in: Solo mode, the Team plan or a lapsed one, what the Team plan opens, what is free
  on every plan, and the board's notice on a lapse. Signed out, it says to choose **Sign
  in…** in CC's menu, and the core asks the board nothing: the board shows the plan to a
  person, never to a Mac's key.
- Keys: Tab moves a column at a time (with keyboard navigation on): down the sidebar,
  its boards, the This Mac card's two buttons and the worlds' switcher, then through the room's
  rows from the top. The window opens with focus on the first board. Return opens the
  row that has focus, ⌘R reads the board shown again, and ⌘W closes the window, leaving
  the menu bar item and the core running. With keyboard navigation on, the page Return
  opens has focus on its title, which VoiceOver reads as a heading, as it does each
  part's title; Tab goes on from there through its controls in reading order, and ⌘[ or
  Escape goes back, a page at a time, to the room, where focus is back on the row that
  opened the page. Tab into a page from the sidebar comes to Back first, then the title,
  the page at its top. With keyboard navigation off, the title takes no focus and draws no
  outline. SwiftUI gives this app no File menu, and
  makes its main menu again as the app runs, so while a window is open the window
  controller keeps a File menu with **Close ⌘W** in it, which `smoke.sh` checks in the
  built app as the window opens and as it closes.

The Studio reads nothing itself. The board reader (`BoardViewPoller`, CC-13) asks the
core for each board's view every 2 seconds while the window is open, and every 5 while it
is not, for the menu (CC-6); `CCStudioWindow` hears the window
open, come forward and close, once each. `StudioLink` (CCPairing), which the app and the
window tests both use, hands each to the reader in order, feeds the reader's views and
the boards the core holds to the model, and asks the core to read a board for ⌘R and
**Retry**: when the core answers that it read the board too recently, it asks again
until the read starts, and **Retry** works until a round of the reader finds the board's
view no longer updating, whether the read changed it or not. A board being paired is not
said unheld until the core has been handed the boards (`boards.set`) and said which it
holds. The reader reads the Studio's pages too, while the window is open: it holds the
pages the window's stack shows open in the core (`page.open`), reads the one on top
(`page.view`) at each round, and closes each the stack lets go of (`page.close`). A page
the core will not open, an id no board can hold or a board it holds no key for, is shown
as not found or not paired, and asked for again only once the boards the core holds
change. The core reads a page with `GET` only, through the board's own client and budget,
keeps it in memory while it is open, never on disk, and reads it again when the board's
view shows it changed, when the board gets another key, and, for the task on screen, its
history, notes, checks and pull requests once a minute, which move nothing the view
shows. Pages have five of the reader's 19 requests a minute to themselves, the room its
schedule leaves, and beyond those 15 less the grants the reader has still to read in the
minute: the reads the reader plans go when they would with no page open, all under 20,
and one it could not plan for, ⌘R or a retry, can wait behind page reads for less than a
minute ([Pages](core/PROTOCOL.md#pages)). `CCStudioModel` holds the presenters, which make every row's
words, VoiceOver label and link from a view, at a clock, a locale and a time zone, and
are tested on Linux.

## Find

⌘K in the Studio, or **Find…** (⌘K) in CC's menu or in the File menu, opens the find
panel over the Studio (CC-24). It finds, across every paired board, tasks by id or title,
zones by name or id and plans by title or id, at most 50, each with its board while more
than one is paired and a task with its state; an empty field lists what waits for you,
then what is in progress. Up and Down choose, Return opens the match's page inside the
Studio through `StudioActions.open`, and Escape or a click elsewhere closes the panel. As
the person types, it searches only what the app has already read: the core answers from
what its reader holds, with no read of its own, no request, no history and nothing on
disk, and logs how many matched and how long it took, never the query. A board paired but
not read yet is named under the field: 'pow/x has not been read yet'; one whose reads fail
after one worked is searched in that last good read, and named too: 'pow/x cannot be
reached: its matches are from its last good read'. The order is in
[Find](core/PROTOCOL.md#find); `FindPresenter` and `FindModel` (CCStudioModel) make every
row and decide every key, and are tested on Linux.

Its last line, once there are words and a board is paired, sends them to the boards' own
search (CC-73). The line, '“reader” on pow/x' or '“reader” on 4 boards', sends them only
when the person chooses it, with Return or a click, never as they type. Each board then
says what it found, 'pow/x found 4 tasks, by meaning, files and words', or why it could
not, in its own words, and each task found opens its page. See
[Find](core/PROTOCOL.md#find).

It finds sessions too (CC-69): this Mac's and those of the SSH hosts named in Machines, as
the Studio holds them, on the paired boards, by name, task id, task title while the board's
view holds the task, folder or branch. The app matches them itself, for the query the core's
answer is for, and asks the core nothing for them. A session ranks as the core ranks a task,
and comes after the core's matches that rank as well or better and before the first that
ranks worse: for 'CC-61', the task, then its session, then the tasks whose titles start with
it; within a rank, this Mac's sessions come first, then each host's in Machines' order. The
panel holds 50 matches at most, sessions counted, and 'and N more' counts what it left out
too. A session's row says who it is (its name, else 'CC-61's session', else its folder), its
task or No task, its state in the sessions page's words, and what runs it where: 'Claude
Code on this Mac', 'Codex on build-box'. Return opens this Mac's session at its place, a
host's at its task's page, and a Lead, which has no task, at the board's Agent sessions;
nothing in the panel starts, stops or answers a session. An empty field lists no session,
and while the core is not running the panel shows none, as the sessions page does.

A Codex session's row names Codex on this Mac as on a host (CC-65): 'Codex on this Mac'. A codex
CC did not start says 'Not reported' where another session's state goes, as its chip on the
sessions page does; the page's line says why.

## The Island

A small black panel at the top of the screen that has the menu bar (CC-28), drawn as part of
the Mac (CC-78). Where the Mac has a notch, the Island is the notch grown: pure black, the
notch's own colour, in light and in dark alike, joined to it with no border and no seam, its
top corners curving outward into the menu bar as the notch's do, its bottom corners round.
Without a notch, the same black shape hangs from the menu bar's bottom edge at the top centre
of the screen, as wide as what it shows. It floats at the status bar's level, under every
menu, so the menus the menu bar opens draw over it, and it moves with the menu bar when
displays change. The notch is read from NSScreen's `auxiliaryTopLeftArea`,
`auxiliaryTopRightArea` and `safeAreaInsets`.

- Closed, while something waits, it shows its glance in two narrow wings beside the notch,
  inside the menu bar's height, or side by side under the menu bar without one: at the left
  the CC mark, the menu bar's own template image drawn white, and at the right how many
  things wait across the paired boards, in white, in the system font with monospaced
  digits, '999+' past 999. They are counted as the menu counts: pending access requests,
  tasks In Review and the questions of the sessions the owner started (CC-67,
  [The Studio](#the-studio)). Each wing is as wide as the notch is tall and 8 points more,
  and no wider; 40 points without a notch. With nothing waiting, nothing read yet or no
  board paired, it is the notch alone, or nothing at all without a notch: nothing is drawn
  and it takes no click, though the shortcut still opens it. VoiceOver reads 'CC, 7
  waiting', 'CC, nothing waiting', 'CC, not read yet' or 'CC, no board is paired'.
- Opened, it grows down and wider, its corners growing with it: from the notch, over the
  menu bar beside it until it closes, or from the menu bar's bottom edge. It lists each board the Studio lists: its name and
  'N waiting · M working', the menu's line when its counts may not be current, and its
  newest pending access request, its newest task In Review and each of its questions,
  newest first, each with how long ago, a question with **Answer in its terminal** under
  its words. Each row is white and the system's secondary grey, in the system font at
  macOS's sizes, after its kind's SF Symbol: a board's columns, a request's key, a hand-in's
  tray, a question's mark; the row chosen lies on a translucent white. A board's row opens
  its room, a request the board's access requests, a hand-in its task's page, a question
  the session's page, inside the app through `StudioActions.open`, and the Island closes.
  It decides nothing, and answers nothing.
- The pointer resting on it opens it, and leaving it closes it; a click opens it with the
  keyboard, and so do Control-Option-Command-I anywhere and **Open the Island** in CC's
  menu, the first row chosen. Up and Down, Tab and Shift-Tab choose, Return opens, and
  Escape or a click elsewhere closes it. VoiceOver reads each row. It grows and shrinks
  with Apple's spring, about 0.4 seconds and close to critically damped, as the wings do
  when something starts to wait and once nothing does; under Reduce Motion it cross-fades,
  and for a key it changes at once.
- **Show the Island**, in CC's menu and on Settings' General tab (CC-77), is on until
  turned off, kept in the app's defaults under `showIsland`, written only while it is off;
  turned off, the panel goes at once and the shortcut is let go.

It reads nothing of its own: `IslandPresenter` (CCStudioModel) makes it from the Studio's
state with `MenuPresenter`'s counts, `IslandModel` decides what each pointer move and key
does, `IslandPlacement` gives its shape on the screen, the notch alone, the glance or open,
with a notch and without, and `IslandMotion` how it moves from one to the next; all four are
tested on Linux. `CCIslandPanel` (CCForMacUI) draws the shape it is given and hands it the
events. The Island is the one screen in Apple's own look, the owner's choice: the system's
black, white and grey, its font and SF Symbols. Every other screen keeps the CC tokens.

## The menu

The menu bar item's menu shows the same state as the Studio, from the same reader
(CC-6): **Open CC** first, **Find…** (see [Find](#find)), **Open the Island** while it
shows (see [The Island](#the-island)), then a section for each board the Studio lists.

- The board's row, '<tenant>/<repo> · N waiting · M working', opens the board at
  `<base>/board?board=<t>/<r>`: N is its pending access requests, its tasks In Review and
  the questions of the sessions the owner started (CC-67), M its tasks In Progress, whoever
  they are for. Until the counts are known, the row is the board's name alone. VoiceOver
  reads it as '<tenant>/<repo>, N waiting, M working'.
- Under it, its parts: '2 requests · 5 in review · 1 question · 3 working', each left out at
  zero. The menu lists no question: the Island and the Studio do.
  When the board is not current, one line says why, in a few words: 'Reading for the
  first time…', 'Cannot be reached · last good read at 14:02' (the counts stay the last
  good read's), 'Not paired any more · pair it again to read it' (with no counts, until
  the core holds a new key or a read with a key works, the core started again or not; the
  Studio's sidebar and room say the same), and so on. Times are clock times: macOS does
  not draw a menu again while it is open.
- Its rows: the pending requests as one row, which opens the board's access requests in
  the Studio; then its tasks In Review and In Progress, at most five, each opening its
  page in the Studio and read by VoiceOver as '<id>, <title>, <state>'; then **N more in
  the Studio**, which opens the board's room. Five keeps two boards' sections
  under ten rows each, so the whole menu opens without scrolling on a 13-inch Mac.
- **Pair a board…**, **Unpair**, the core's state, **Sign in…** (**Signed in as
  <address>…** once somebody is, [Signing in](#signing-in)), which opens Settings at its
  Account tab, **Set up CC for Mac…**, **Notifications…**, which opens it at its
  Notifications tab (with 'Notifications are off · Open System Settings…' under it while
  System Settings has them off for CC), **Show the Island**, **Settings…**, which ⌘,
  chooses too ([Settings](#settings)), and **Quit CC** open no console page. The appearance is
  Settings', no longer the menu's (CC-77). The menu decides nothing on the board.

Every row the menu opens goes through the Studio's own action, `StudioActions.open`,
which brings the Studio forward at the row's page; no row opens the console (CC-41).
`MenuPresenter` (CCStudioModel) makes every row's words, VoiceOver label and action, and
is tested on Linux with each link checked exactly; macOS draws the menu. With no window open, the board reader polls the core every 5 seconds and the core
follows each board's events feed every 30 seconds, so the menu is current within a
refresh of a change on the board. What the board itself writes late, dated up to 15
minutes before it lands, its scheduled work's and its queue's, is read by the feed's
trail, at its pace; a read one of its events calls for that fails holds up nothing else,
and is tried again at the next refresh, then less often each time it fails, at most 15
minutes apart; every task is read again every 15 minutes.
`tools/capture-menu/capture.sh` captures the menu on CI, light and dark, while it loads,
with counts, when the board cannot be reached and when it is not paired any more, into
the `screens` artifact under `menu/`.

## Settings

One window, as Mac apps have it (CC-77): ⌘, opens it from any of the app's windows, and
**Settings…** from CC's menu, where ⌘, works too. It opens at the tab it showed last, General
the first time after a launch. **Sign in…** in CC's menu (**Signed in as <address>…** once somebody
is) opens it at Account, and **Notifications…**, in the menu and on the Studio's This Mac
card, at Notifications. It is the app's own, not a board's Settings page in the Studio,
which is the board's (CC-41).

Where each setting is, and where it is kept:

| Tab | Setting | Kept |
| --- | --- | --- |
| General | **Appearance**: System, Light or Dark, System by default, applied to every window at once | the app's defaults, `appearance` |
| General | **The Island**: Show the Island, on until turned off; CC's menu has it too ([The Island](#the-island)) | the app's defaults, `showIsland`, written only while it is off |
| Account | **Sign in…** with an emailed code, the person's projects with **New project…** and **Add a repository…** (CC-75), their sessions, **Revoke** and **Sign out** ([Signing in](#signing-in)) | the login keychain |
| Notifications | A switch for each kind on each paired board, and **Open System Settings** while System Settings has them off ([Notifications](#notifications)) | the app's defaults, `notifications`, written only once one is off |
| Tools | claude, codex and cycle, each found in its fixed places or chosen with **Choose…** in an open panel, as each board's Agent sessions page shows them | the app's defaults, `claudePath`, `codexPath` and `cyclePath` |

Elsewhere: the world, Rooms, Office, Orbit or Terminal, is the Studio's switcher's, at the
foot of its sidebar (`world`); a board's checkout on this Mac, and the SSH hosts the person
names, are its Agent sessions page's (`checkouts`, `sshHosts`). The onboarding offers the
appearance, the world and the tools once, and Settings and the Studio show what it chose.

- Each tab reads and writes what its window or control did before: no setting changes what
  it does, and none is new. A choice made in Settings shows everywhere at once, and one made
  elsewhere, Show the Island in CC's menu, the appearance in the onboarding or a program on a
  sessions page, shows in Settings at once.
- The Account and Notifications tabs host the Account window's view and the Notifications
  window's as they are; each reads again what it read as its window opened, the person's
  sessions and what System Settings allows, each time Settings shows it, and the Account tab
  asks for the person's projects while it shows, as the window did while it was open (CC-75).
  Tools looks for the programs again as it shows, as the sessions page does as it opens, and
  its **Choose…** opens the page's open panel over Settings.
- The window is the app's own, opened through the window controller as every other window,
  in Settings' look: a row of four tabs under the band, each its icon over its name, the tab
  shown raised, at one size, which holds the Account window's view under the tabs. It is not
  SwiftUI's Settings scene, which opens one way on macOS 13, a `showSettingsWindow:` action
  the system refuses from macOS 14, and another from 14, `SettingsLink` or `openSettings`,
  which only a SwiftUI view holds: neither the main menu's AppKit item nor CC's menu could
  open it on every version. Through the controller it opens the same way on all of them,
  brings the app forward as a menu bar app must, gives its fields the Edit menu to paste
  with, and RenderScreens draws it and walks its focus as every other window. The main
  menu keeps **Settings…** (⌘,) in the app menu while any window is open.
- Keys, with keyboard navigation on: Tab goes along the tabs, then into the tab shown and
  back to the tabs; Space shows the tab that has focus, or presses the control that has it.
  ⌘W closes the window. VoiceOver reads each tab by its name and its place, 'General, 1 of
  4', the tab shown selected.
- `SettingsPresenter` and `SettingsModel` (CCStudioModel) decide what each tab shows and
  does, tested on Linux with the stores the app uses; `CCSettingsView` (CCForMacUI) lays it
  out, and `AppSettings` (CCForMac) wires it to the app's stores and windows.
- `app/scripts/appearance-smoke.sh` checks the appearance in the built app, through
  Settings and System Events: it opens Settings from CC's menu and chooses on its General
  tab; a choice applies to every open window at once and survives a restart, after which
  ⌘, opens Settings with the choice kept; and System follows the Mac into dark mode and back.

## Notifications

CC posts a macOS notification for ten things on each paired board, in two groups: what
needs you (CC-7, CC-67) and what happened (CC-32):

- **Access requests**: a new pending access request, 'Access request on pow/cc-app ·
  REQ-12: write to schema'. A click opens the board's access requests in the Studio.
- **Hand-ins**: a task that moves to In Review, 'CC-123 is in review · <its title>', under
  the board's name. A click opens the task's page.
- **Grants about to end**: 15 minutes before the grant of a task In Progress ends, or one
  of its zones' grants that ends sooner, whichever end is the earliest still ahead, 'Grant
  ends in 15 minutes · CC-123 · <its title>'. It is scheduled on this Mac from the expiries
  the board shows, posted at once when that end is already nearer, and never once every
  expiry has passed. A renewal, of the grant or of a zone, or a zone added that ends sooner
  moves it; once a zone's end has passed, the grant's own end has a notification of its
  own; a task that leaves In Progress or holds no grant any more takes it back. A click
  opens the task's page.
- **Questions** (CC-67): a session you started on this Mac, or the app did, in a checkout of
  the board, that waits for you, '<who> asks a question' (or asks for a permission, has a
  plan for you to approve, asks you to fill in a form, asks you to sign in, waits for you;
  a Codex session's who names it, 'CC-66's Codex session'), under '<board> ·
  <task>', with 'Answer in its terminal'. Once per session and the time it began to wait, the
  `since` the core gives, across restarts: a wait the app sees first notifies, at a launch
  too; the same wait learned again by a core that started again, with a new time, does not;
  a session seen doing anything else and waiting again does. Never for a session a Lead
  started, nor an SSH host's. A click opens the session's page, or the board's Agent sessions
  for a session with no task. With the window closed, Claude Code's questions come from the
  hooks alone, and a Codex session's from its terminal in herdr-core: the app asks for this
  Mac's sessions every 5 seconds while the Island shows or a paired board's Questions are on
  ([How it is built](#how-it-is-built)).
- **Access decisions**: 'Access approved on pow/cc-app · CC-12: write on The core', or
  denied. A click opens the board's access requests.
- **Tasks closed, sent back, paused, canceled**: 'CC-12 was closed · <its title>', under the
  board's name. A click opens the task's page.
- **Grants expired**: 'Grant expired · CC-12 · <its title>', scheduled on this Mac at the
  grant's own end, because the board writes no event when a grant ends. A renewal moves it;
  a task that leaves In Progress takes it back.

What happened comes from the board's own events, which the reader reads only while it
follows the feed with no window open. Each is announced once, across restarts, and never if
the board wrote it before CC first read the board (its pairing) or more than 30 minutes ago.
Events count with requests and hand-ins in the five a refresh notifies; grants expired are
not counted. A kind turned off records what it sees as seen and takes back what it
scheduled, so turning it on again announces nothing from meanwhile.

Each notifies once, across restarts. What is pending or In Review at a board's first read
is seen, and notifies nothing. A hand-in is a stay In Review, keyed by the task and the
time CC first saw it there: a task sent back and handed in again while CC runs notifies
again, an edit of a task in review does not, and nor does one sent back and handed in again
while CC was closed, which CC never saw leave. What came while CC was closed notifies at
the next launch, at most five requests and hand-ins per board, then one summary, '2 more on
pow/cc-app since you last opened CC', which opens the board's room; a burst while CC runs is
capped the same way. Grants are not counted: each shows. A click
opens a page inside the app, through the Studio's own action, never the console; a
notification has no buttons, and decides nothing.

The notifications read nothing of their own: the notifier watches the Studio's model,
which the board reader feeds, with no second cursor, and the sessions' poll for the
questions (CC-67). The view's lists are capped, so the
lists of tasks In Progress, tasks In Review and pending requests each carry the ids of up
to 100 rows they left out (`left_out_ids`, [A board's view](core/PROTOCOL.md#a-boards-view)): an item
beyond those, with more than 120 requests pending or 130 tasks In Review at once,
notifies as it comes into them. While no window is open, the reader follows the board's
events feed and reads a task's grant only when an event names it, as the gate issues it
or an approval renews it: a grant issued before CC started is read once the Studio has
been opened.

- **Where it is kept**: what CC notified, by id and time only (for events: the kind, task and time the board wrote; for questions: the session's id and the `since` of its wait), never a title or a note, in
  one file, `~/Library/Application Support/com.commitcycle.mac/notifications.json`; the
  kinds turned off, per board, in the app's defaults under `notifications`, written only
  once one is off. The core writes nothing.
- **How to turn them off**: **Notifications…**, in CC's menu and on the Studio's This Mac
  card, opens Settings at its Notifications tab ([Settings](#settings)), the Notifications
  window's view: a switch for each kind on each paired board, all
  on until turned off, from the next refresh. System Settings › Notifications › CC turns
  them all off, and their sound; while it has them off, the tab and the menu say so,
  with **Open System Settings**. macOS asks once whether CC may notify, at the first
  notification or as a kind is turned on, never while the onboarding is open. Nothing
  waits for the answer, which can come much later: what is scheduled or taken back goes to
  macOS at once, and the grants still to show are handed to it again once it allows them;
  what to post waits a minute at most, and is dropped after, stale.
- **Unpairing a board** forgets what was kept of it and takes its notifications out of
  Notification Center, shown or still to show; a click on one of a board no longer paired
  opens nothing. The kinds turned off for it are kept, as the person's choice and not the
  board's: paired again, the board has them off still.

`NotificationPresenter` (CCStudioModel) decides it all from the views, what was kept, the
settings and a clock, and is tested on Linux with a notification center that records what
it is handed, and through the real core against the stub board. The app hands macOS's
center what it decided (`SystemNotificationCenter`), and its click to the Studio
(`NotificationClicks`).

## The onboarding

At every launch while no board has a key in use, the first included, the app opens the
onboarding: six steps from opening the app to a paired board's room in the Studio, in the
world picked (CC-15, CC-68). With a board paired, a launch opens the Studio instead. Paired
means a key in use, as the Studio lists boards: a board with only an older key counts as
none, there and on step 2. **Set up CC for Mac…**,
in the menu, opens the onboarding again at its first step, whether or not it ran to its
end before. Opening the app again from Finder or the Dock while no board is paired opens
the onboarding instead of an empty Studio (CC-18): at step 2 if it ran to its end before,
which then says **This Mac is no longer paired with a board.**, and at step 1 if it never
did. An onboarding already open comes forward as it stands. The choice is
`ReopenWindow`, from the boards in use and `onboardingFinished` alone, beside
`LaunchWindow`.

1. **Welcome**: the logo, what this version does (what each paired board holds, this Mac's
   agent sessions with the tasks they work on, and decisions made in CC behind Touch ID or
   the Mac's password), and the cycle in five words.
2. **Pair**: the view of **Pair a board…**, as it is, over the app's one pairing flow: a
   pairing started in the menu's window shows here, and the other way round. **Continue**
   waits until the board has handed over a key and the Keychain holds it, and says **Pair
   a board to continue** until then. Nothing clicked here enables it. With a board paired
   before, as Set up CC for Mac… finds it, the step says so under the view, **This Mac is
   paired with pow/cc-app.** (both boards' names for two, how many for more), Continue can
   be pressed, and the view still pairs another board (CC-18). Once the view says Paired
   itself, the line steps aside.
3. **Tools** (CC-68): claude and cycle, each the row each board's Agent sessions page shows
   (CC-57), where it was found in the usual install places, chosen, or looked for in vain,
   with **Choose…**, the page's open panel, here over the onboarding. Each says what it is
   for and what cannot be done without it. As the step shows, the app looks for both again,
   with a stat; it runs neither to find it.

   Since CC-65 codex is one of them, between claude and cycle, and found and chosen the same
   way: it starts a task's session in Codex, and without it CC starts no Codex session, and
   still lists those that run. It is kept under `codexPath`, as the sessions page keeps it.
4. **Repositories** (CC-68): each paired board's checkout on this Mac, the row its sessions
   page shows, under the board's name, with **Choose…**, which the core checks as on the page.
5. **How decisions work**, as text.
6. **Pick a world** (CC-68): Rooms, Office, Orbit or Terminal, named as the Studio's
   switcher names them, Rooms by default, shown in the Studio at once; beside it the
   appearance, System, Light or Dark, System by default, applied to every window at once.
   **Open CC** closes the onboarding and opens the Studio, in the world picked.

Only step 2 is needed to continue: the tools and the repositories can be left as they are,
and chosen later on any board's Agent sessions page, the tools in Settings too (CC-77).

If every board is unpaired, in CC's menu, while the onboarding is past step 2, **Continue**
and **Open CC** take the person back to step 2, which says why, **This Mac is no longer
paired with a board.**, and waits for a key again; nothing is written and no Studio opens
(CC-18).

- Keys, with keyboard navigation on: Tab moves through a step's controls, then Back and
  Continue in the footer. Return presses Continue, or Open CC, wherever the focus is,
  unless the pairing view offers a primary button of its own that can be pressed: with a
  name in the board's field, Return asks for a code, as in the pairing window. The window
  draws one primary button at a time. Space presses the control that has focus, opens a
  Choose…, and picks a world or an appearance. ⌘W closes the window.
- Settings' General tab changes the appearance later, and the Studio's switcher the world
  (CC-77): Settings and the onboarding share one choice of appearance, and the Studio's
  switcher and the onboarding share the world.
- The onboarding keeps one thing of its own, in the app's defaults: `onboardingFinished`,
  once Open CC is pressed. What it shows is kept where the rest of the app keeps it: the
  world under `world`, as the switcher keeps it, the appearance under `appearance`, and
  claude, cycle and the checkouts under `claudePath`, `cyclePath` and `checkouts`, as the
  sessions page keeps them, so a second run starts from them. It reads nothing itself, pairs
  only through the pairing view it hosts, and installs nothing: no hook, and nothing in
  `~/.claude` or the person's settings.
- Every word it shows is in one file, `app/Sources/CCStudioModel/Resources/Onboarding.strings`,
  which make-app.sh copies into the app's Resources. A test holds the file to the keys
  the views ask for, and fails on Connected, Guarded, Installed, Watch, Approve, Sign in
  or CommitCycle, as whole words in any case: "never approves" passes.

To see the onboarding from no board again, choose **Unpair…** under each board in the
menu, then quit CC and open it again.

## Icons

The menu bar item is the CC mark: the design system's small-size master,
`brand/favicon/favicon.svg`, at 18 points. It is a template image, so macOS draws it
black on a light menu bar and white on a dark one. The app icon is the brand's
rounded app icon, `brand/app-icon/commitcycle-app-icon-rounded.svg`, on macOS's icon
grid: the tile takes 824 of 1024 pixels, centred. `make-app.sh` puts both in
`Contents/Resources`, building `AppIcon.icns` with `iconutil`.

The PNGs in `app/Resources/` are rendered by resvg and committed. To render them
again, on Linux x64 as CI checks there:

```bash
cd tools/brand && bun install --frozen-lockfile && bun run render.ts
```

`bun run render.ts --check` fails when a vendored file no longer has the SHA-256
that `PROVENANCE.json` records, or when a PNG differs from what the script renders
now. To take a newer version of a file, copy it again from the design system at a
commit, and update that commit and the file's SHA-256 in `PROVENANCE.json`.

## Install

CC for Mac installs with Homebrew, from the owner's tap (CC-59):

```bash
brew install --cask <owner>/<tap>/cc-for-mac
```

`<owner>/<tap>` is the tap the owner publishes releases to with `release.sh --publish`
([docs/releasing.md](docs/releasing.md#publish-it)). The owner has not chosen it yet, and
nothing is published until they do: until then there is nothing to install. Give the cask's
full name, as above: Homebrew taps the tap, then asks once whether to trust the cask, as it
is not one of Homebrew's own; answer `y`. It needs Homebrew 6 or later (`brew update`), an
Apple silicon Mac and macOS 13 or later, and the cask refuses any other. It puts the app,
signed with the Developer ID, notarized and stapled, in `/Applications`; the first time it
opens, macOS asks once, as it does for any app from the internet.

**Updates come through Homebrew, and only through it.** `brew upgrade --cask cc-for-mac`
installs each release published after yours. The app has no update check and no Sparkle: it
stays off the network, and the core is its only link to CC (CC-2).

**Before you uninstall, unpair every board and sign out.** The app keeps each board's machine
key, and your session, in the login keychain, and Homebrew removes neither: a machine key is
a full key to its board, and does not expire. In CC's menu, choose **Unpair…** under each
board, which has the board revoke the key and deletes it from the Keychain
([Pair a board](#pair-a-board)), and **Sign out** in Settings, under Account, which ends this
Mac's session and deletes its item ([Signing in](#signing-in)). Then quit CC for Mac from
its menu, and uninstall it:

```bash
brew uninstall --cask cc-for-mac          # the app
brew uninstall --zap --cask cc-for-mac    # the app, and what it keeps in ~/Library
```

`--zap` also removes the app's preferences (`~/Library/Preferences/com.commitcycle.mac.plist`),
its notification ledger (`~/Library/Application Support/com.commitcycle.mac/`), herdr-core's
state and data (`~/Library/Application Support/CC for Mac/`) and
`~/Library/Caches/com.commitcycle.mac`. It never touches the Keychain. If you uninstalled
without unpairing, install the app again and unpair, or ask an owner of the board to revoke
this Mac's machine there.

Neither command stops herdr-core, which starts itself through launchd so that its terminals
outlive the app; a restart ends it, and them. For `--zap` to leave nothing herdr-core could
write again, quit CC for Mac, restart the Mac, then uninstall before you open CC for Mac
again.

A build signed ad hoc, as `make-app.sh` makes it, is not installed this way: macOS refuses to
open it the first time, until System Settings › Privacy & Security › Open Anyway. To check a
build the way a person will meet it, use Open Anyway: `xattr -dr com.apple.quarantine` also
takes the flag off the core inside the app. To sign a copy with a Developer ID, notarize and
staple it, run `app/scripts/sign-and-notarize.sh` on the owner's Mac:
[docs/proofs/signing.md](docs/proofs/signing.md) says what it needs first and how to check
the result on a second Mac.

## Make a release

A release is made from main, on the owner's Mac, with one command (CC-53):

```bash
app/scripts/release.sh --mac-check <report.md>
```

`<report.md>` is the report of a run of `tools/mac-check.sh --app-steps` at the same commit
in which every step passed.

It builds the core and cc-hook for darwin-arm64, fetches herdr-core with
`tools/herdr-core/fetch.ts`, which refuses it unless it matches CC-8's pins, makes the app
with `make-app.sh`, signs it with the Developer ID from the inside out (herdr-core and
cc-hook, then the core, then the app), notarizes and staples it with `sign-and-notarize.sh`,
checks the zip as a person's Mac unpacks it, each executable in it included, and writes
`build/release/<version>/`:
`CC-for-Mac-<version>.zip`, its SHA-256 and `report.md`. It uploads nothing and publishes
nothing. It refuses a tree with changes, a HEAD that is not origin/main, versions that
disagree, a `core-risk-*` entitlement set and a Mac check report that is not a passing
`tools/mac-check.sh --app-steps` run at HEAD; without `--mac-check` it asks for
`--no-mac-check` to go on. `--dry-run` prints every command in order and runs none.
Publishing it is a run of its own, which only `--publish` starts (CC-59):
`app/scripts/release.sh --publish --releases-repo <owner/name> --tap <owner/name>` puts the
zip and its SHA-256 on a GitHub release and the cask in the owner's tap, from which people
[install](#install) it.

The version has one source: `CFBundleShortVersionString` is core/package.json's
`version`, which the core answers hello with, and `CFBundleVersion` the count of commits
at HEAD, both written by `make-app.sh`. [docs/releasing.md](docs/releasing.md) says what
the owner needs first, how to run it, what it writes, how to check the zip on a second
Mac, and how to publish it.

## The core's protocol

[`core/PROTOCOL.md`](core/PROTOCOL.md) is the contract between the app and its core
(CC-2): JSON lines with request ids, typed errors, a version the app names at `hello`,
and one fixture per message type in `core/protocol/fixtures/`. The tests on both sides
decode every fixture, encode it again, and fail on a field they do not know.

- The app hands the core every paired board, with its key, in `boards.set`: the first
  request each core gets, and again after every restart. The core keeps keys in memory
  only, and never logs or echoes one.
- The core reads a board with GETs only, sends `cc-protocol: 1`, follows no redirect,
  and makes at most 60 calls a minute to each board, its writes included. A 401 marks the board not paired,
  a 429 pauses it for at least a minute, and an HTML page, a redirect or an answer
  without the `cc-protocol` header means something stands in front of the board.
  The first time `boards.set` brings a service, the core reads its `/health` once,
  so a sign-in in front of it, or a protocol newer than the core's, shows on its
  boards before any of them is read.
- `CoreSupervisor` keeps the core running. A core that dies is started again, at most
  three times a minute; after that the app stops trying and shows why.
- Pairing is four requests, `pair.start`, `pair.wait`, `pair.cancel` and
  `pair.revoke`: `POST` and `DELETE /v1/pair`, each sent once, and `GET /v1/pair/<token>`
  every 2 seconds while a code waits. `pair.wait`'s answer and `pair.revoke`'s
  request carry a key, and are secret: neither side logs them.
- `board.write` is the one other request that has the core send a board anything but a
  read: one action of a closed list, with its fields, which a person confirmed in the app
  behind Touch ID, sent once and never again ([Decisions from the Mac](#decisions-from-the-mac)).
- `board.preview` asks the board what a change to a plan would do (CC-39): the same request
  as the change, with `"preview": true`, which the board answers with the change's lines and
  the tasks it touches, each with its choices, and writes nothing for. It goes as a write
  does, once, within the budget, with the change's credential; it is not confirmed behind
  Touch ID, because it changes nothing: the change is, when the person sends it.
  `plan.body` reads a plan's body whole, every text as the board holds it, with one `GET`,
  for the person to change it: a page cuts its texts.
- Signing in is six requests, `auth.code`, `auth.verify`, `session.set`, `session.list`,
  `session.revoke` and `auth.logout`, each sent once, and only to the service's own
  `/v1/auth/*` routes. `auth.verify`'s answer and `session.set`'s request carry the
  person's session, and are secret: neither side logs them ([Signing in](#signing-in)).
- A task's page asks the board for the task's mentions with the board's key, after each read
  of the page, beyond the pages' share of the budget; and `admin.read` reads the
  organization's plan, `entitlement`, with the person's session alone, which the board
  refuses a machine's key on purpose: signed out, the core sends nothing (CC-42,
  [A task's mentions and the organization's plan](core/PROTOCOL.md#a-tasks-mentions-and-the-organizations-plan-cc-42)).

To ask CC's service, through the core, what it says of itself (the core answers once
the board has, so its input stays open a moment):

```bash
{ echo '{"id":1,"method":"service.health","params":{"base":"https://dash.commitcycle.com"}}'; sleep 5; } | core/dist/cc-core
```

## Rules this code keeps

- The core never inherits the app's environment. A bun executable becomes the bun
  CLI with `BUN_BE_BUN=1`, and runs code of the caller's choosing with
  `BUN_OPTIONS=--preload=…`, both under its own signature. `CoreEnvironment` passes
  only a fixed `PATH` and `HOME`, `TMPDIR` and the locale.
- A line on the core's stdout that carries no id the app sent (not JSON, no id, or
  an id it never used) means something else is speaking through it: the app stops
  trusting the core and ends it. An answer of the wrong shape fails only its own
  request, and a late or repeated answer is dropped. This catches a takeover that
  speaks out of turn, but it cannot tell a forged answer from a real one: the
  environment filter is what keeps other code out. The core, for its part, writes
  nothing that answers no request: a line it cannot answer (not JSON, or without a
  usable id) gets no answer, only a note on stderr.
- The app reaches CC only through its core, and opens with `NSWorkspace`, of github.com,
  only a pull request or a commit of the repository a board names (CC-36): no console page
  (CC-41). The one file it writes from a board is the export, where the person chooses in
  a save panel; the core writes nothing to disk. CI fails if any source under
  `app/Sources`, in any target, imports `Network` or uses `URLSession`,
  `NSURLConnection` or CFNetwork: `tools/guards/no-network-in-app/check.sh`.
- Nothing under `app/` or `core/` types into a session: `tools/guards/no-typing/check.sh`
  fails on herdr-core's input methods and their hc subcommands, the Herdr app's paste and
  send_key, CGEventPost, AppleScript and osascript, TIOCSTI, tmux and screen send-keys, and
  input frames outside the terminal view, `app/Sources/CCTerminal/` (CC-61). Inside it, the
  one way to the attach passes on what SwiftTerm hands it for the person; the guard fails on
  any other send, a paste, typed text or a command of the view's own, a write or a feed, a
  clipboard read or SwiftTerm's view that answers one, a key event the view builds, and a
  program started there. It reads text, so it is a tripwire, not a proof.
- A world reads the Studio's state and emits intents, a place to open or a world to show,
  and nothing else (CC-50). `bun tools/guards/worlds/guard.ts app` reads every Swift file in
  a folder named `Worlds` under `app/Sources`, and no other, and fails on an import of any
  module but Foundation, SwiftUI, CCStudioModel, CCBoardView, CCDesign and CCTokens, or with
  `@testable`, `@_spi` or `@_exported`, and on a name that reaches the network, a process or
  another app, the Keychain, the disk, the defaults, the browser, the pasteboard, the
  notification centers, the core, a decision, or code found by name. What the Studio does
  for a world, the action an intent maps to and the world kept in the defaults, lives
  outside those folders. It reads text, so it is a tripwire, not a proof.
- Never strip or patch the core: bun keeps the program inside the executable, in a
  section of its own, and any rewrite of the binary voids its signature. Sign from
  the inside out, the core and then the app, and never with `--deep`.
- Keys and the person's session live in the Keychain, never in files, logs or the
  environment: one item per board, and one per service for the session, read only by the
  app, and handed to the core in memory. Nothing else in the app reads or writes a key or
  a session.
- Every colour, font, size, spacing, radius, shadow and duration comes from a token
  of the design system, and every animation goes through `CCMotion`, which plays
  none with Reduce Motion on or for a change made from the keyboard. The CC mark and
  logo are drawn only from their official path data, never redrawn or recoloured.

## Decisions from the Mac

The app reads, and makes the decisions its tasks name, each confirmed by the person
behind Touch ID or the Mac's password (CC-29): approve or deny an access request, as the
paired Mac on a board with one member (CC-29), or as the zone's owner, signed in, on any
board of their organizations (CC-37, [Signing in](#signing-in)); and, since CC-38, a task's
writes before the gate and an access request; since CC-40, the moves of a task, a
reviewer's check and close as the person signed in; since CC-39, a plan's writes, its
person steps as the person signed in; and, since CC-41, an owner's changes to a board's
settings, members and machines, a pairing code confirmed, and an invite ticket or a
connector made, each as the person signed in; since CC-75, a new project and a repository
added to one, as the person signed in; and, since CC-74, the amendment of a started task's ask,
and a cancel the board takes only from a person, each as the person signed in. None of them
opens the console.

- On the board's access requests' page, a pending request carries **Approve** and
  **Deny**. Each opens one confirmation sheet over the Studio, `WriteConfirmation`: the
  board, the action, the request (its task, zone and mode), how long an approval lasts
  (until the task closes), the request's reason, and the name the board will record,
  which is whoever paired this Mac with the board, "via mac". The board's pairing does not
  say who that is, so until a first decision comes back the sheet says the app does not
  know their address, and after it, names them.
- The sheet's button asks for Touch ID, or the Mac's password, through LocalAuthentication
  (`.deviceOwnerAuthentication`), with a reason that names the action and the board. Only
  once that passes is the decision sent, once. **Cancel**, Escape, and a cancelled or
  failed Touch ID send nothing. While it is on its way, the sheet cannot be cancelled: it
  says it is sending, then what the board answered.
- One at a time: one sheet holds one request; there is no bulk, no "always", no queue
  and no retry. Nothing else in the app can reach the core's write: it takes a
  `ConfirmedWrite`, which only the confirmation makes, after Touch ID passed, and
  CCPairing's `CoreWriter` is its one caller. A test reads every source file of the app to
  hold it so.
- The core sends it: `board.write` names the board, the action from a closed list
  (`access.decide`) and its fields, never a method or a path, and the core maps it to its
  one request, `POST /v1/<tenant>/<repo>/access-requests/<id>/resolve` with channel `mac`,
  sent once with the board's key, counted against its budget, never to `/v1/mcp`
  (`core/PROTOCOL.md`, "Writes"). Done, the board's next read shows the decision on the
  page.
- On a board with more than one member, the board refuses it from the paired Mac: its key
  is one an agent holds too. The sheet shows the board's refusal word for word, and the
  page puts its words over the pending requests, with how to decide them, signed in as the
  zone's owner, until the app quits or the board is paired again.
- Since CC-38, a task before the gate and an access request go through the same sheet:
  **New task…** (the room, ⌘N, and CC's menu), **File a task…** on an active plan's item,
  **Scope it…** / **Edit the spec…** (the four answers, the board's draft offered as
  choices, and **Draft it**, the board's interview), **Move to Todo**, and **Ask for
  access…** on a task Todo or In Progress. The core's actions are `task.create`,
  `task.file`, `task.scope`, `task.todo`, `task.interview` and `access.request`, each sent
  once. The board's refusal is shown in its words, under the field it is about. A new task
  carries the pairer's address only once a write has told the app what it is; until then
  the board records "unknown", and the sheet says so.
- Since CC-40, a task's page offers the moves its state allows, after its details:
  **Cancel task** from Triage; **Start work** and **Cancel task** from Todo; **Hand in for
  review**, **Renew grant**, **Pause** and **Cancel task** from In Progress; and from In
  Review, the review, **Close the task** and **Send back**, with **Check** or **Uncheck**
  on each criterion. Each opens the same sheet, with the fields the board requires: the
  branch the session will use, the task's own or the one the gate derives, and the folder it
  works in if the person names one (start); why (pause, cancel, send back); the final report
  as the note (hand in); the evidence's links (close). Starting a task moves it and shows the
  branch and when its grant ends: CC starts no session and types into nothing. The core's
  actions are `task.start`, `task.pause`, `task.cancel`, `task.hand_in`, `task.renew` and
  `task.send_back`, sent once with the board's key; the board's refusal, an illegal move
  included, is shown word for word. A check (`task.check`) and a close (`task.close`) are a
  reviewer's acts, which the board refuses to a paired Mac's key: they go as the person
  signed in on this Mac (CC-37), with their session, and the sheet says the board records
  them; while nobody of the board's organization is signed in, their sheets say **Sign in
  to …** and the core sends nothing. A close the closing gate refuses because files of the
  diff avoided the hook comes back to the same sheet, with the board's words and an
  override's field: the person says why in at least four words and confirms again behind
  Touch ID, and the board records the override signed with their address, never as a pass.
  There is no queue and no start next.
- Since CC-74, the scope form reads the task's spec whole through the core (`task.spec`, with
  the board's key) before it shows a field, so each is edited in full, and it also sets the
  task's title and the files it expects to touch, each sent as the board keeps it, in
  `task.scope`. Since CC-87, `task.spec` also says whether the task declares its zones at
  all, and every form counts the limit of a text it sends in UTF-16 code units, as the core
  and the board count it, so a text of emoji is refused as it is typed rather than by the
  core after Touch ID. A task In Progress or In Review offers **Amend the ask…**, where the
  console offers Amend the ask: its goal, non-goals and criteria, read whole, sent once as
  `task.amend` with the session of the person signed in, and recorded on the task with the
  text each replaces. A **Cancel task** goes with the board's key; when the board refuses it
  as a person's to make (a cancel that would leave a plan's item standing on the rest of its
  tasks), it changed nothing, and the sheet shows its words and waits: confirmed again behind
  Touch ID, the cancel goes once as `task.cancel.person`, with the person's session. Each
  confirmation sends one write, and none is sent again. While nobody of the board's
  organization is signed in, the form and the sheets say **Sign in to …** and send nothing.
- Since CC-39, the plans go through the same sheet. The plans' page offers **New plan from
  Markdown…**: the person's Markdown, sent as they wrote it, makes a draft, which changes
  nothing until a person activates it, and its page opens. A plan's page offers the steps
  its state allows: on a draft, **Activate…**, **Change the plan…**, **Propose a change…** and
  **Link a task…**; on an active plan, **Change the plan…**, **Close…**, **Propose a change…**
  and **Link a task…**. Beside its rows: **Check…** or **Uncheck…** on each exit criterion,
  **Accept as is** and **Reject…** on each open proposal, **Already satisfies it** on
  finished work bound to an earlier text of its item, **Keep as unplanned**, **Move…** or
  **Take out of the plan** on a held task, and **Move…** or **Take out of the plan** on
  unplanned work. A closed plan offers none. **Change the plan…** reads the plan's body whole and edits it in place; before
  anything is sent, the board's preview shows each line the change makes and each task it
  touches, with the board's choices for it and its default, and the person chooses. A new
  plan, a draft's change, a proposal, and linking or taking out a task go with the board's
  machine key (`plan.create`, `plan.change`, `plan.propose`, `plan.link`, `plan.unlink`);
  an active plan's change, activating, closing, an exit criterion, a proposal's decision,
  confirming finished work and settling a hold are a person's steps, which the board
  refuses to a machine key, and go as the person signed in on this Mac, with their session
  (`plan.change.person`, `plan.activate`, `plan.close`, `plan.exit`, `plan.decide`,
  `plan.confirm`, `plan.link.person`, `plan.unlink.person`). While nobody of the board's
  organization is signed in, the page says so once, and their sheets say **Sign in to …**
  and send nothing. Every text is the person's: the app writes nothing into a plan for
  them, and a plan never starts a task. Each row that names a task still opens its page.
- The app never types into a terminal or sends to a Claude Code session, and it makes
  no decision a task has not named.

### Signing in

The person signs in on the Mac with a code CC mails them, and decides on any board of
their organizations as the zone's owner (CC-37). There is no password, and no other way in.

- **Sign in…** in CC's menu opens Settings at its Account tab (CC-77). The person types
  their address, CC mails them a six-digit code, and the code, typed within its 10 minutes,
  signs this Mac in at that service with the label `mac`: `POST /v1/auth/request-code`, then
  `POST /v1/auth/verify`, both sent by the core.
- The session is a secret like a board key. The app keeps it in the login keychain, in an
  item of its own for the service, apart from the machine keys, never synchronized: the
  item's data holds the session and who signed in, their address and organizations, as one
  value behind the item's access list, and no attribute names anything of the person but
  the service's address. The app hands it to the core in memory, as it hands the keys
  (`session.set`); nothing else holds it, no file, log, environment or error text.
- The tab lists the person's sessions at the service, this Mac's marked, and
  **Revoke** ends another (`GET` and `DELETE /v1/auth/sessions`); **Sign out** ends this
  Mac's (`POST /v1/auth/logout`) and deletes its item. A session the service no longer
  takes, revoked elsewhere or past its 30 days, signs this Mac out, and the tab says so.
- While the tab shows, it lists the person's projects as the board holds them now: their
  role in each, and each project's repositories, every one a board, those this Mac is paired
  with marked. The app asks every 10 seconds, and no more once another tab shows or Settings
  closes (CC-77); the core reads `GET /v1/me` with the person's session at most once in 30
  seconds, and the organizations and roles it brings are kept in the Keychain item (CC-75).
  **New project…** and **Add a repository…** propose `POST /v1/projects` and
  `POST /v1/projects/<project>/repos`, each confirmed in the Studio's sheet behind Touch ID or
  the Mac's password and sent once, as the person; the board's refusal is shown in its words.
  Once the board added a repository, the sheet offers to pair this Mac with its board, which
  opens Pair a board with it typed in: nothing pairs on its own.
- Signed in as a member of a board's organization, the person decides its access requests
  themselves: the sheet names them as the one the board records, "via mac", with their own
  session, not the board's machine key. Before anything is sent it shows what the board
  will check: that they own the request's zone, or, where the zone's owner is still
  `cycle init`'s placeholder (an address that starts with `todo@`), that they own the
  organization. A check that fails holds the button and says why. An approval lasts the
  time box they pick, 1, 4 or 8 hours or until the task closes, 1 hour to begin with.
- Each action names its credential: `access.decide` and CC-38's six the board's machine
  key, `access.decide.person` the person's session, which the core sends with channel `mac`
  (`core/PROTOCOL.md`, "Writes" and "Signing in"). One at a time still: one sheet, one
  request, behind Touch ID, no bulk and no "always".
- A decision this Mac sent is not announced back: the notification ledger keeps it, by
  its kind, its task and the time, and the board's event for it within five minutes posts
  nothing ([Notifications](#notifications)).

## Working on it

Work starts on the board, not in the files: see [AGENTS.md](AGENTS.md).
