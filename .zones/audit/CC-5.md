---
task: CC-5
title: "Pair this Mac with a board: a code the person types into the console, one machine key per board in the Keychain"
owner: agent
mode: standard
branch: task/CC-5-pair-this-mac-with-a-board-a-code-the-pe
quality_gate: visual review
zones_declared: []
zones_touched: []
declaration_matches: true
exceptions: 2
blocks: 0
mutations_observed: 0
evidence:
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/actions/runs/48955416973: CI on e98f4e8, the final code, all seven jobs passed; App on macOS ran 194 Swift tests and 15 UI tests, and the key check's test on the runner"
    by: MCP connector · cc-app
    at: 2026-12-12 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/actions/runs/48955416973/artifacts/16608942401: the screens artifact, 92 pairing PNGs, 23 states in light and dark at two sizes, each looked at against ui-craft.md"
    by: MCP connector · cc-app
    at: 2026-12-12 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/pull/8: the pull request that merges the work into main"
    by: MCP connector · cc-app
    at: 2026-12-12 UTC
diff:
  files: 52
  base: reported
  head: reported
opened: 2026-12-11 UTC
closed: 2026-12-12 UTC
closed_by: MCP connector · cc-app
---

# CC-5 — audit record

## What was asked

Let a person pair this Mac with a board through one pairing view. The menu shows it now, and the onboarding will host it unchanged.

The view lives in app/Sources/CCForMacUI/Pairing/, is drawn with the native tokens, and 'Pair a board…' in the menu opens it in its own window. Its states and texts come from a presenter in app/Sources/CCStudioModel/, Foundation only, tested on Linux.

The flow:
1. The view asks which board (tenant/repo).
2. The core asks the board for a code with POST /v1/pair. The label is 'CC for Mac · <Mac model> · <date>', never the computer name, which often holds the person's name.
3. The view shows the code as the board wrote it (XXXX-XXXX), with the minutes left, and a button that opens <base>/settings?board=<tenant>/<repo>#connect. There the person chooses From an editor, types the code and presses Connect.
4. The core polls every 2 seconds until the board hands over the key. The view says Paired only once the key is collected.

Keys. The app stores the key in the Keychain, one item per board, and names the board the poll returned. It hands every stored key to the core in boards.set at launch and after a core restart. The key is a full machine key for its board: it also opens the board's MCP connector, and on a one-member board it can approve access and renew grants. The app keeps it read-only through its own code, under the core task's GET-only test.

Unpair revokes the key with DELETE /v1/pair, then deletes it.

## What it was not allowed to do

- No approving the code from the app: approval is the person's act in the console.
- No key from anywhere but this pairing: not ~/.claude.json, an MCP connector URL, ~/.commitcycle or an invite ticket.
- No change to the console, such as prefilling the code or linking From an editor, which is a click there.
- The Keychain item is never readable by all apps and never synchronizable, and the core's code identity is never added to its access list: only the app reads the Keychain.
- No second pairing flow and no onboarding window: the onboarding task hosts this view as it is.
- The poll token is kept as secret as the key until it is collected.
- POST and DELETE /v1/pair are never retried on their own, because they share 10 a minute per address with console sign-in.
- No Paired before the key is in the Keychain.

## How anyone would know it worked

- CI renders the pairing view from fixtures, light and dark, in every state:
- empty; a board name that is not tenant/repo; asking for a code;
- the code shown while it waits, with the minutes left; paired;
- a code that can no longer be used (410); a collect answer lost; the old key's revoke failed;
- Unpair to confirm; Unpair failed;
- the core not running.
The agent reviews each PNG against ui-craft.md's rows for states, copy, focus and both themes, and the hand-in links the 'screens' artifact.
- Against the stub board:
- a 410 (expired after 10 minutes, unknown, or already collected) shows the board's message and offers a new code;
- a collect answer lost in transit is reported, with the instruction to remove the extra machine in the console;
- pairing again with a board this Mac already holds revokes the older key. If that revoke fails, both keys are kept and the view says the old one is still live.
- Unpair deletes the Keychain item only after a 200 or 401 from DELETE /v1/pair, and keeps it, with a message, on any other answer. A test with a fake Keychain covers both cases. After a core restart, the fake core receives every stored key again in boards.set.
- The owner's check, about five minutes, on the CI build: with the console on pow/cc-app, typing the code the view shows into Settings › Connect a machine › From an editor pairs this Mac with pow/cc-app. Within one poll the view says Paired, and the menu lists the board with Pair a board… and Unpair. Pairing pow/commitcycle too keeps two keys. Unpairing one removes it from the console's Connect a machine table.
- tools/check-no-keys.sh, run by the owner right after that check, prints nothing. It searches the app's Application Support, Preferences and Caches, DiagnosticReports and the unified log for ccm_ or pair_ followed by 32 hex characters, and for each key's value. A test on the macOS runner plants each kind and shows that the script finds it.
- With the key helper, Tab moves through the view in order, Return asks for a code, and ⌘V pastes a board name. README.md says that each new ad hoc build asks once per board for access to its key (choose Always Allow) until Developer ID signing.

## Exceptions

- **2026-12-12 UTC** — at close, 52 changed file(s) are in no zone: .github/workflows/ci.yml, .zones/tasks/CC-5.md, README.md, app/Package.swift, app/Sources/CCCoreLink/CoreProcess.swift and 47 more. Should any be protected? `cycle protect <glob> --zone <id>` if yes, `cycle dismiss <glob>` to stop being asked.
- **2026-12-12 UTC** — at close, Nothing observed this work: 52 changed file(s) and no mutation events at all (.github/workflows/ci.yml, .zones/tasks/CC-5.md, README.md and 49 more). That is what a hand-edited task looks like — but it is also what a task run with the hook switched off looks like, and from here they are the same.

## What changed

> **This file list was reported by the closer, not observed.** No hook ran on the
> machine that closed this task, so nothing independent watched these writes happen —
> `mutations_observed: 0` above means no witness, not no changes. The list is exactly
> what the closer declared, checked against the declared zones and nothing else.

52 file(s), as reported.

- `.github/workflows/ci.yml` (M)
- `.zones/tasks/CC-5.md` (M)
- `README.md` (M)
- `app/Package.swift` (M)
- `app/Sources/CCCoreLink/CoreProcess.swift` (M)
- `app/Sources/CCCoreLink/CoreSupervisor.swift` (M)
- `app/Sources/CCCoreLink/Messages.swift` (M)
- `app/Sources/CCCoreLink/Pairing.swift` (M)
- `app/Sources/CCForMac/CCForMacApp.swift` (M)
- `app/Sources/CCForMac/Keychain.swift` (M)
- `app/Sources/CCForMac/Pairing.swift` (M)
- `app/Sources/CCForMacUI/Catalog/Catalog.swift` (M)
- `app/Sources/CCForMacUI/Pairing/PairingFixture.swift` (M)
- `app/Sources/CCForMacUI/Pairing/PairingView.swift` (M)
- `app/Sources/CCForMacUI/Windows/WindowController.swift` (M)
- `app/Sources/CCPairing/PairedBoards.swift` (M)
- `app/Sources/CCPairing/PairingCore.swift` (M)
- `app/Sources/CCPairing/PairingFlow.swift` (M)
- `app/Sources/CCStudioModel/BoardName.swift` (M)
- `app/Sources/CCStudioModel/KeyStore.swift` (M)
- `app/Sources/CCStudioModel/MachineLabel.swift` (M)
- `app/Sources/CCStudioModel/PairingPhase.swift` (M)
- `app/Sources/CCStudioModel/PairingPresenter.swift` (M)
- `app/Tests/CCCoreLinkTests/ProtocolTests.swift` (M)
- `app/Tests/CCForMacUITests/Keys.swift` (M)
- `app/Tests/CCForMacUITests/PairingKeysTests.swift` (M)
- `app/Tests/CCPairingTests/Fakes.swift` (M)
- `app/Tests/CCPairingTests/FlowTests.swift` (M)
- `app/Tests/CCPairingTests/RealCoreTests.swift` (M)
- `app/Tests/CCPairingTests/StubBoard.swift` (M)
- `app/Tests/CCStudioModelTests/NamesTests.swift` (M)
- `app/Tests/CCStudioModelTests/PresenterTests.swift` (M)
- `core/PROTOCOL.md` (M)
- `core/protocol/fixtures/pair.cancel.request.json` (M)
- `core/protocol/fixtures/pair.cancel.result.json` (M)
- `core/protocol/fixtures/pair.revoke.request.json` (M)
- `core/protocol/fixtures/pair.revoke.result.json` (M)
- `core/protocol/fixtures/pair.start.request.json` (M)
- `core/protocol/fixtures/pair.start.result.json` (M)
- `core/protocol/fixtures/pair.wait.request.json` (M)
- `core/protocol/fixtures/pair.wait.result.json` (M)
- `core/src/board/client.ts` (M)
- `core/src/pairing/pairing.ts` (M)
- `core/src/protocol/dispatch.ts` (M)
- `core/src/protocol/messages.ts` (M)
- `core/test/pairing/pairing.test.ts` (M)
- `core/test/stub-board-main.ts` (M)
- `core/test/stub-board.ts` (M)
- `core/test/test-clock.ts` (M)
- `tools/check-no-keys.sh` (M)
- `tools/check-no-keys.test.sh` (M)
- `tools/tokens/pairs.json` (M)

