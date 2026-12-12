---
id: CC-5
title: Pair this Mac with a board: a code the person types into the console, one machine key per board in the Keychain
state: In Progress
plan_task: P-1#5
owner: agent
mode: standard
topics: []
branch: task/CC-5-pair-this-mac-with-a-board-a-code-the-pe
time_box: null
quality_gate: visual review
priority: high
created: 2026-12-11
---

# CC-5 · Pair this Mac with a board: a code the person types into the console, one machine key per board in the Keychain

Written from the board over the CommitCycle connector. There is no branch and no
grant on this machine: both come from the gate, and the gate hands them to the CLI.

## Goal

Let a person pair this Mac with a board through one pairing view. The menu shows it now, and the onboarding will host it unchanged.

The view lives in app/Sources/CCForMacUI/Pairing/, is drawn with the native tokens, and 'Pair a board…' in the menu opens it in its own window. Its states and texts come from a presenter in app/Sources/CCStudioModel/, Foundation only, tested on Linux.

The flow:
1. The view asks which board (tenant/repo).
2. The core asks the board for a code with POST /v1/pair. The label is 'CC for Mac · <Mac model> · <date>', never the computer name, which often holds the person's name.
3. The view shows the code as the board wrote it (XXXX-XXXX), with the minutes left, and a button that opens <base>/settings?board=<tenant>/<repo>#connect. There the person chooses From an editor, types the code and presses Connect.
4. The core polls every 2 seconds until the board hands over the key. The view says Paired only once the key is collected.

Keys. The app stores the key in the Keychain, one item per board, and names the board the poll returned. It hands every stored key to the core in boards.set at launch and after a core restart. The key is a full machine key for its board: it also opens the board's MCP connector, and on a one-member board it can approve access and renew grants. The app keeps it read-only through its own code, under the core task's GET-only test.

Unpair revokes the key with DELETE /v1/pair, then deletes it.

## Non-goals

- No approving the code from the app: approval is the person's act in the console.
- No key from anywhere but this pairing: not ~/.claude.json, an MCP connector URL, ~/.commitcycle or an invite ticket.
- No change to the console, such as prefilling the code or linking From an editor, which is a click there.
- The Keychain item is never readable by all apps and never synchronizable, and the core's code identity is never added to its access list: only the app reads the Keychain.
- No second pairing flow and no onboarding window: the onboarding task hosts this view as it is.
- The poll token is kept as secret as the key until it is collected.
- POST and DELETE /v1/pair are never retried on their own, because they share 10 a minute per address with console sign-in.
- No Paired before the key is in the Keychain.

## Affected zones

None (unprotected paths).

## Acceptance criteria

- [ ] CI renders the pairing view from fixtures, light and dark, in every state:
- empty; a board name that is not tenant/repo; asking for a code;
- the code shown while it waits, with the minutes left; paired;
- a code that can no longer be used (410); a collect answer lost; the old key's revoke failed;
- Unpair to confirm; Unpair failed;
- the core not running.
The agent reviews each PNG against ui-craft.md's rows for states, copy, focus and both themes, and the hand-in links the 'screens' artifact.
- [ ] Against the stub board:
- a 410 (expired after 10 minutes, unknown, or already collected) shows the board's message and offers a new code;
- a collect answer lost in transit is reported, with the instruction to remove the extra machine in the console;
- pairing again with a board this Mac already holds revokes the older key. If that revoke fails, both keys are kept and the view says the old one is still live.
- [ ] Unpair deletes the Keychain item only after a 200 or 401 from DELETE /v1/pair, and keeps it, with a message, on any other answer. A test with a fake Keychain covers both cases. After a core restart, the fake core receives every stored key again in boards.set.
- [ ] The owner's check, about five minutes, on the CI build: with the console on pow/cc-app, typing the code the view shows into Settings › Connect a machine › From an editor pairs this Mac with pow/cc-app. Within one poll the view says Paired, and the menu lists the board with Pair a board… and Unpair. Pairing pow/commitcycle too keeps two keys. Unpairing one removes it from the console's Connect a machine table.
- [ ] tools/check-no-keys.sh, run by the owner right after that check, prints nothing. It searches the app's Application Support, Preferences and Caches, DiagnosticReports and the unified log for ccm_ or pair_ followed by 32 hex characters, and for each key's value. A test on the macOS runner plants each kind and shows that the script finds it.
- [ ] With the key helper, Tab moves through the view in order, Return asks for a code, and ⌘V pastes a board name. README.md says that each new ad hoc build asks once per board for access to its key (choose Always Allow) until Developer ID signing.

---

## History

| When | State | Note |
|---|---|---|
| 2026-12-12 | In Progress | Recorded from the board |

