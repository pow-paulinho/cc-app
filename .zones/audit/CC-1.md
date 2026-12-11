---
task: CC-1
title: "Set up the cc-app repository for CC, with a walking skeleton and CI on a macOS runner"
owner: agent
mode: standard
branch: task/CC-1-set-up-the-cc-app-repository-for-cc-with
quality_gate: regression suite
zones_declared: []
zones_touched: []
declaration_matches: true
exceptions: 2
blocks: 0
mutations_observed: 0
evidence:
  - type: capture
    location: "docs/captures/CC-1/menu-bar.png: the owner's capture of the CI build on their Mac, the menu bar item reading \"CC 0.1.0\" and its menu \"cc-core 0.1.0\", \"Quit CC\" (commit f61a7b2)"
    by: MCP connector · cc-app
    at: 2026-12-11 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/actions/runs/48832512452: CI on 7ac689b, all three jobs passed; on the macOS runner the smoke test found exactly one cc-core and saw the app and its core gone within a second after SIGTERM and after SIGKILL"
    by: MCP connector · cc-app
    at: 2026-12-11 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/actions/runs/48838266289: CI on main after the merge of pull request 1, all jobs passed"
    by: MCP connector · cc-app
    at: 2026-12-11 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/pull/1: the pull request that merged the work into main"
    by: MCP connector · cc-app
    at: 2026-12-11 UTC
diff:
  files: 26
  base: reported
  head: reported
opened: 2026-12-11 UTC
closed: 2026-12-11 UTC
closed_by: MCP connector · cc-app
---

# CC-1 — audit record

## What was asked

Make cc-app a repository CC governs and CI builds. The repository has no commits and its remote no branches, so main starts from an empty first commit and this task lands on it from its own branch. Write the files cc_setup returned for the zones the owner agreed (.zones/zones.yml, .zones/board.json and the AGENTS.md block) and a CLAUDE.md that imports AGENTS.md. Add a minimal core in TypeScript, compiled with bun into one executable, that answers hello with its name and version as JSON lines over stdin and stdout and exits when stdin closes. Add a Swift package with a Foundation-only library (line framing, the hello messages, and a launcher that starts the core with an allowlisted environment), tested on macOS and on Linux, and a menu bar app, built only on macOS, that launches the core, says hello and shows its version. Add app/scripts/make-app.sh, which assembles CC for Mac.app with the core at Contents/MacOS/cc-core and signs both ad hoc, and a GitHub Actions workflow that tests both parts, builds the app on a macOS runner and uploads it zipped.

## What it was not allowed to do

No board calls, pairing, Keychain or notifications: the skeleton proves the build and the pipe. No Developer ID signing or notarization (the signing proof). No Xcode project: Swift Package Manager and a script. No zone the owner did not agree to, and no hook configuration (.claude/settings.json, .codex/hooks.json): cc_setup leaves the hook out because hook configuration without the CC binary blocks nothing. No design tokens (Phase 1). Nothing copied from the herdr kit.

## How anyone would know it worked

- .zones/zones.yml holds exactly the zones the owner agreed, each with its owner and reason. .zones/board.json binds the repository to pow/cc-app. AGENTS.md carries the block cc_setup returned, CLAUDE.md imports it with @AGENTS.md, and .gitignore ignores CLAUDE.local.md, .zones/state/ and .claude/worktrees/. The zone map's generated list names core/bun.lock and app/Package.resolved. The hand-in says that nothing enforces the zones on a machine until the CC binary is installed there.
- bun test passes in core/. The compiled core answers {"id":1,"method":"hello"} with its name and version, and exits within one second after stdin closes. It is built with a pinned bun version and with --no-compile-autoload-dotenv and --no-compile-autoload-bunfig.
- swift test passes for the library on the macOS runner and on Linux in the swift:6.4-noble container. The tests cover a hello round trip, one message split across two reads, two messages in one read, and the launcher passing only allowlisted variables: with BUN_BE_BUN=1 and BUN_OPTIONS set, the real core still answers hello. Package.swift declares the app target only on macOS.
- The workflow runs on every push and pull request. Core tests run on ubuntu-latest and the Swift tests in the swift:6.4-noble container. On macos-26 the job builds the app, signs cc-core and then the app ad hoc, passes codesign --verify --strict, and uploads CC-for-Mac.zip, made with ditto, with archive: false.
- The owner checks this one, because the implementing agent cannot run macOS. On the owner's Apple silicon Mac, the app from that artifact, opened through Privacy & Security, Open Anyway, shows a menu bar item with the core's version. While it runs, pgrep -x cc-core prints one pid; one second after Quit it prints nothing. A capture is committed under docs/captures/CC-1/.
- README.md says how to build, test and run both parts, that the app runs on Apple silicon only, and how to open an ad hoc signed build.

## Exceptions

- **2026-12-11 UTC** — at close, 26 changed file(s) are in no zone: .github/workflows/ci.yml, .gitignore, .zones/board.json, .zones/tasks/CC-1.md, .zones/zones.yml and 21 more. Should any be protected? `cycle protect <glob> --zone <id>` if yes, `cycle dismiss <glob>` to stop being asked.
- **2026-12-11 UTC** — at close, Nothing observed this work: 26 changed file(s) and no mutation events at all (.github/workflows/ci.yml, .gitignore, .zones/board.json and 23 more). That is what a hand-edited task looks like — but it is also what a task run with the hook switched off looks like, and from here they are the same.

## What changed

> **This file list was reported by the closer, not observed.** No hook ran on the
> machine that closed this task, so nothing independent watched these writes happen —
> `mutations_observed: 0` above means no witness, not no changes. The list is exactly
> what the closer declared, checked against the declared zones and nothing else.

26 file(s), as reported.

- `.github/workflows/ci.yml` (M)
- `.gitignore` (M)
- `.zones/board.json` (M)
- `.zones/tasks/CC-1.md` (M)
- `.zones/zones.yml` (M)
- `AGENTS.md` (M)
- `CLAUDE.md` (M)
- `README.md` (M)
- `app/Info.plist` (M)
- `app/Package.swift` (M)
- `app/Sources/CCCoreLink/CoreEnvironment.swift` (M)
- `app/Sources/CCCoreLink/CoreProcess.swift` (M)
- `app/Sources/CCCoreLink/LineFramer.swift` (M)
- `app/Sources/CCCoreLink/Messages.swift` (M)
- `app/Sources/CCForMac/CCForMacApp.swift` (M)
- `app/Tests/CCCoreLinkTests/CoreProcessTests.swift` (M)
- `app/Tests/CCCoreLinkTests/LineFramerTests.swift` (M)
- `app/scripts/make-app.sh` (M)
- `app/scripts/smoke.sh` (M)
- `core/bun.lock` (M)
- `core/package.json` (M)
- `core/src/main.ts` (M)
- `core/src/protocol.ts` (M)
- `core/test/hello.test.ts` (M)
- `core/tsconfig.json` (M)
- `docs/captures/CC-1/menu-bar.png` (M)

