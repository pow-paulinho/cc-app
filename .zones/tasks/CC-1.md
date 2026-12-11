---
id: CC-1
title: Set up the cc-app repository for CC, with a walking skeleton and CI on a macOS runner
state: In Progress
plan_task: P-1#1
owner: agent
mode: standard
topics: []
branch: task/CC-1-set-up-the-cc-app-repository-for-cc-with
time_box: null
quality_gate: regression suite
priority: high
created: 2026-12-11
---

# CC-1 · Set up the cc-app repository for CC, with a walking skeleton and CI on a macOS runner

Written from the board over the CommitCycle connector. There is no branch and no
grant on this machine: both come from the gate, and the gate hands them to the CLI.

## Goal

Make cc-app a repository CC governs and CI builds. The repository has no commits and its remote no branches, so main starts from an empty first commit and this task lands on it from its own branch. Write the files cc_setup returned for the zones the owner agreed (.zones/zones.yml, .zones/board.json and the AGENTS.md block) and a CLAUDE.md that imports AGENTS.md. Add a minimal core in TypeScript, compiled with bun into one executable, that answers hello with its name and version as JSON lines over stdin and stdout and exits when stdin closes. Add a Swift package with a Foundation-only library (line framing, the hello messages, and a launcher that starts the core with an allowlisted environment), tested on macOS and on Linux, and a menu bar app, built only on macOS, that launches the core, says hello and shows its version. Add app/scripts/make-app.sh, which assembles CC for Mac.app with the core at Contents/MacOS/cc-core and signs both ad hoc, and a GitHub Actions workflow that tests both parts, builds the app on a macOS runner and uploads it zipped.

## Non-goals

No board calls, pairing, Keychain or notifications: the skeleton proves the build and the pipe. No Developer ID signing or notarization (the signing proof). No Xcode project: Swift Package Manager and a script. No zone the owner did not agree to, and no hook configuration (.claude/settings.json, .codex/hooks.json): cc_setup leaves the hook out because hook configuration without the CC binary blocks nothing. No design tokens (Phase 1). Nothing copied from the herdr kit.

## Affected zones

None (unprotected paths).

## Acceptance criteria

- [ ] .zones/zones.yml holds exactly the zones the owner agreed, each with its owner and reason. .zones/board.json binds the repository to pow/cc-app. AGENTS.md carries the block cc_setup returned, CLAUDE.md imports it with @AGENTS.md, and .gitignore ignores CLAUDE.local.md, .zones/state/ and .claude/worktrees/. The zone map's generated list names core/bun.lock and app/Package.resolved. The hand-in says that nothing enforces the zones on a machine until the CC binary is installed there.
- [ ] bun test passes in core/. The compiled core answers {"id":1,"method":"hello"} with its name and version, and exits within one second after stdin closes. It is built with a pinned bun version and with --no-compile-autoload-dotenv and --no-compile-autoload-bunfig.
- [ ] swift test passes for the library on the macOS runner and on Linux in the swift:6.4-noble container. The tests cover a hello round trip, one message split across two reads, two messages in one read, and the launcher passing only allowlisted variables: with BUN_BE_BUN=1 and BUN_OPTIONS set, the real core still answers hello. Package.swift declares the app target only on macOS.
- [ ] The workflow runs on every push and pull request. Core tests run on ubuntu-latest and the Swift tests in the swift:6.4-noble container. On macos-26 the job builds the app, signs cc-core and then the app ad hoc, passes codesign --verify --strict, and uploads CC-for-Mac.zip, made with ditto, with archive: false.
- [ ] The owner checks this one, because the implementing agent cannot run macOS. On the owner's Apple silicon Mac, the app from that artifact, opened through Privacy & Security, Open Anyway, shows a menu bar item with the core's version. While it runs, pgrep -x cc-core prints one pid; one second after Quit it prints nothing. A capture is committed under docs/captures/CC-1/.
- [ ] README.md says how to build, test and run both parts, that the app runs on Apple silicon only, and how to open an ad hoc signed build.

---

## History

| When | State | Note |
|---|---|---|
| 2026-12-11 | In Progress | Recorded from the board |

