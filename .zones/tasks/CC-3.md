---
id: CC-3
title: Proof: the core signs and notarizes inside the app bundle
state: In Review
plan_task: P-1#3
owner: agent
mode: spike
topics: []
branch: spike/CC-3-proof-the-core-signs-and-notarizes-insid
time_box: 2027-01-01T00:19:08.976Z
quality_gate: none
priority: high
created: 2026-12-11
---

# CC-3 · Proof: the core signs and notarizes inside the app bundle

Written from the board over the CommitCycle connector. There is no branch and no
grant on this machine: both come from the gate, and the gate hands them to the CLI.

## Goal

Find out, on the owner's Mac, whether the bun-compiled core, signed with the hardened runtime inside CC for Mac.app, notarizes and opens on a Mac that never built it, with the fewest entitlements. Write the result with the exact commands. Before it starts, the owner supplies an Apple Developer Program membership with a Developer ID Application certificate in the signing Mac's Keychain, a notarytool credential saved with xcrun notarytool store-credentials, and a second Mac or macOS user account that never built the app. Without them the task is blocked, not failed.

## Non-goals

No release pipeline, Sparkle or DMG (Phase 6), and no change to the CI workflow: signing runs on the owner's Mac from app/scripts/sign-and-notarize.sh. No signing secret in the repository or in a log. No --deep, and the core is never stripped.

## Affected zones

None (unprotected paths).

## Acceptance criteria

- [ ] docs/proofs/signing.md starts from no entitlements, adds com.apple.security.cs.allow-jit, then only what a recorded failure requires, and records the core starting under each set. allow-dyld-environment-variables and disable-library-validation stay out unless the core cannot start without them; if it cannot, they are written down as a risk.
- [ ] It records each command and its output: cc-core signed first, with its own identifier, --timestamp and -o runtime, then the app; codesign --verify --strict; ditto; notarytool submit --wait, with its log on a failure; stapler staple; spctl.
- [ ] Downloaded through a browser on the second Mac, the stapled app opens with only the standard prompt for an app from the internet. spctl -a -vvv -t execute reports Notarized Developer ID, and the core inside answers hello.
- [ ] If it fails, the result names the fallback to measure next: bun's AOT build without a JIT, a Node single executable application, or the board client written in Swift.

---

## History

| When | State | Note |
|---|---|---|
| 2026-12-27 | In Review | Recorded from the board |

