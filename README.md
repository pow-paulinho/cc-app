# CC for Mac

A macOS app for CC that lives in the menu bar. It shows your board, your agents and
what they are waiting on, without opening a browser.

This is the first skeleton (CC-1): the app starts its core, asks it who it is, and
shows the answer as the first line of the menu, "cc-core 0.1.0". The menu bar item
is the CC mark (CC-10). Everything else is on the board `pow/cc-app`, in the plan
P-1 "CC for Mac".

**Apple silicon only, macOS 13 or later.**

## How it is built

- `core/` is the core: TypeScript, compiled by [bun](https://bun.sh) into one
  executable, `cc-core`. It is the app's only link to CC. It reads one JSON request
  per line on stdin, writes one answer per line on stdout, and exits when its stdin
  closes, once its last answers are out, so it cannot outlive the app. While a window
  shows boards, it reads each paired board on a budget and keeps one bounded view of
  each, in memory only, for the app to ask for (`core/PROTOCOL.md`, "The board reader").
- `app/` is a Swift package. `CCCoreLink` starts the core with an allowlisted
  environment and talks to it; it uses Foundation only, so its tests run on macOS
  and on Linux. `CCForMac` is the menu bar app, built on macOS only.
- The app bundle carries the core at `Contents/MacOS/cc-core`.
- `vendor/design-system/` holds byte-for-byte copies of the design system's files
  the app uses, and `PROVENANCE.json` records where each came from. `tools/brand/`
  renders the icons from them into `app/Resources/`; nothing in the app draws the
  mark by hand.
- `CCTokens` holds the design system's tokens, from a copy of pow/commitcycle's
  `design-system/` in `vendor/`: every value in both themes, the type styles, the
  icons and the logos as path data, and a WCAG contrast function. It is Foundation
  only, and its tests run on Linux too. `CCDesign`, on macOS, turns them into AppKit
  and SwiftUI: colours that follow the appearance, the bundled Plus Jakarta Sans,
  spacing, radii, shadows, gradients, the one motion helper, and the icons and logos
  as shapes. See [Design tokens](#design-tokens).
- `CCForMacUI`, on macOS, opens the app's screens in windows, and keeps the catalog of
  screens that `RenderScreens` draws to PNGs in CI. See
  [Windows and pictures](#windows-and-pictures).

## Build and test

You need bun 1.4.4 and Xcode 26 (Swift 6). From the repository root:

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

To build the app itself, signed ad hoc, at `app/build/CC for Mac.app`:

```bash
app/scripts/make-app.sh core/dist/cc-core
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
- `CCCatalog` registers each screen with its states and the fixture data that puts it
  in each. A screen task adds its entry there. The first two are the token specimen,
  every colour, type style, spacing step, radius, shadow, gradient and icon and the
  logo, a page to a state; and the canary of standard controls: a focused text field,
  a default button, progress, a list, a table and a scroll view.
- `RenderScreens` draws every entry and state, in light and in dark, at the screen's
  minimum size and at 1440×960 points, into 2x sRGB PNGs, with an `index.json` that
  names each file's screen, state, theme, size and pixel dimensions, and how it was
  taken. Each picture is its window, opened through `NSHostingView` on a display of
  RenderScreens' own at 2x and captured live with `screencapture -l`, its title bar cut
  off. It fails when a face of Plus Jakarta Sans does not resolve, when macOS will not
  make that display, and when a picture is missing, one flat colour, not 2x, or not the
  canvas colour in its margin, or, for a screen that shows focus such as the canary,
  taken while it was not the active app with the window key. It never starts the core,
  and it is never part of the app.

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
title bar and all, captured with `screencapture -l`, and the same window drawn with
`cacheDisplay`, so that what one draws and the other misses shows. The script needs
`jq`, which macOS includes from 15; on 13 and 14, `brew install jq`.

```bash
tools/render/compare.sh "$(swift build --package-path app --show-bin-path)/RenderScreens" screens
```

In CI, the `App on macOS` job runs both on every push and uploads the folder as the
artifact `screens`, kept 14 days from `main` and 3 from a branch: download it from the
run's page, under Artifacts, or with `gh run download <run id> --name screens --dir screens`.

`smoke.sh` opens and closes a window in the built app with signals: SIGUSR1 has the
app open the catalog's first screen and SIGUSR2 close every window. Only a process of
the same user, or root, can send them, and they open nothing but what the catalog
draws, with its fixture data.

The tests in `app/Tests/CCForMacUITests` open windows through the controller and
check the activation policy and that a window, once laid out, keeps its screen's
minimum size, press Tab and Return in the canary's window, through
`NSApp.sendEvent`, with a helper that reports which element has focus, and draw a
state to check its picture, or, on a 1x display, check that the renderer refuses it.
The first window test waits until the test process's main run loop is held before it
makes the shared application, so that no stop AppKit makes can end that loop. A test
process whose run loop ends while a window test runs fails, naming the test, and one
whose main thread stops answering for a minute and a half fails with that thread's
stack. CI runs them in a test process of their own, after the smoke test and before it
zips the app:

```bash
swift test --package-path app --filter CCForMacUITests
```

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

## Open a build from CI

Every push builds the app on an Apple silicon runner and uploads `CC-for-Mac.zip`,
which is kept for 14 days. On a branch, a newer push cancels the run of the one
before it. Download the zip in a browser, from the run's page under Artifacts, and
unzip it. A download with `gh run download` or `curl` carries no quarantine flag, so
macOS opens the app without the check below.

The build is signed ad hoc, not with a Developer ID, so macOS refuses to open it the
first time. Either open it once, then go to System Settings › Privacy & Security and
choose Open Anyway; or remove the download's quarantine flag yourself:

```bash
xattr -dr com.apple.quarantine "CC for Mac.app"
```

Do this only for a build you downloaded from this repository's own runs. To check a
build the way a person will meet it, use Open Anyway: `xattr -dr` also takes the
flag off the core inside the app. Signing with a Developer ID and notarizing come
with CC-3.

## The core's protocol

[`core/PROTOCOL.md`](core/PROTOCOL.md) is the contract between the app and its core
(CC-2): JSON lines with request ids, typed errors, a version the app names at `hello`,
and one fixture per message type in `core/protocol/fixtures/`. The tests on both sides
decode every fixture, encode it again, and fail on a field they do not know.

- The app hands the core every paired board, with its key, in `boards.set`: the first
  request each core gets, and again after every restart. The core keeps keys in memory
  only, and never logs or echoes one.
- The core reads a board with GETs only, sends `cc-protocol: 1`, follows no redirect,
  and makes at most 60 calls a minute to each board. A 401 marks the board not paired,
  a 429 pauses it for at least a minute, and an HTML page, a redirect or an answer
  without the `cc-protocol` header means something stands in front of the board.
  The first time `boards.set` brings a service, the core reads its `/health` once,
  so a sign-in in front of it, or a protocol newer than the core's, shows on its
  boards before any of them is read.
- `CoreSupervisor` keeps the core running. A core that dies is started again, at most
  three times a minute; after that the app stops trying and shows why.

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
- The app reaches CC only through its core, and opens console pages with
  `NSWorkspace`. CI fails if any source under `app/Sources`, in any target, imports
  `Network` or uses `URLSession`, `NSURLConnection` or CFNetwork:
  `tools/guards/no-network-in-app/check.sh`.
- Never strip or patch the core: bun keeps the program inside the executable, in a
  section of its own, and any rewrite of the binary voids its signature. Sign from
  the inside out, the core and then the app, and never with `--deep`.
- Keys live in the Keychain, never in files, logs or the environment.
- Every colour, font, size, spacing, radius, shadow and duration comes from a token
  of the design system, and every animation goes through `CCMotion`, which plays
  none with Reduce Motion on or for a change made from the keyboard. The CC mark and
  logo are drawn only from their official path data, never redrawn or recoloured.

## Working on it

Work starts on the board, not in the files: see [AGENTS.md](AGENTS.md).
