# CC for Mac

A macOS app for CC that lives in the menu bar. It shows your board, your agents and
what they are waiting on, without opening a browser.

This is the first skeleton (CC-1): the app starts its core, asks it who it is, and
shows the answer: the core's version on the menu bar item, "CC 0.1.0", and its name
and version as the first line of the menu. Everything else is on the board
`pow/cc-app`, in the plan P-1 "CC for Mac".

**Apple silicon only, macOS 13 or later.**

## How it is built

- `core/` is the core: TypeScript, compiled by [bun](https://bun.sh) into one
  executable, `cc-core`. It is the app's only link to CC. It reads one JSON request
  per line on stdin, writes one answer per line on stdout, and exits when its stdin
  closes, once its last answers are out, so it cannot outlive the app.
- `app/` is a Swift package. `CCCoreLink` starts the core with an allowlisted
  environment and talks to it; it uses Foundation only, so its tests run on macOS
  and on Linux. `CCForMac` is the menu bar app, built on macOS only.
- The app bundle carries the core at `Contents/MacOS/cc-core`.
- `CCTokens` holds the design system's tokens, from a copy of pow/commitcycle's
  `design-system/` in `vendor/`: every value in both themes, the type styles, the
  icons and the logos as path data, and a WCAG contrast function. It is Foundation
  only, and its tests run on Linux too. `CCDesign`, on macOS, turns them into AppKit
  and SwiftUI: colours that follow the appearance, the bundled Plus Jakarta Sans,
  spacing, radii, shadows, gradients, the one motion helper, and the icons and logos
  as shapes. See [Design tokens](#design-tokens).

## Build and test

You need bun 1.4.4 and Xcode 26 (Swift 6). From the repository root:

```bash
cd core && bun install --frozen-lockfile && bun run typecheck && bun test && bun run build && cd ..
```

That leaves the core for this machine at `core/dist/cc-core`. Test the Swift side
against it:

```bash
CC_CORE_BIN="$PWD/core/dist/cc-core" swift test --package-path app
```

Without `CC_CORE_BIN`, the tests that need the real core are skipped and the rest
run against stand-in cores.

On Linux, run the same tests in the official Swift container, with the Linux core:

```bash
docker run --rm -v "$PWD":/w -w /w -e CC_CORE_BIN=/w/core/dist/cc-core swift:6.4-noble swift test --package-path app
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
or is killed:

```bash
app/scripts/smoke.sh "app/build/CC for Mac.app"
```

The app writes what it does with the core to the unified log. To follow it:

```bash
log stream --level info --predicate 'subsystem == "com.commitcycle.mac"'
```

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
  environment filter is what keeps other code out.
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
