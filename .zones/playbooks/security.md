---
name: security
description: >-
  Use when changing how this Mac gets, keeps, hands over or revokes a machine
  key: the core's pairing requests, the Keychain store, boards.set, and the
  check that looks for a key where none belongs.
topic: security
status: seeded
seeded_by: CC-5
sources: [CC-5]
updated: 2026-12-12
---

# Security playbook — CC for Mac

What pairing taught about keeping a machine key whole, single and out of sight, learned one close at a time.

## What an agent must know

- Send a request that must go out once with keepalive: false: Bun's fetch sends a GET, PUT or DELETE again by itself when a pooled connection dies after the request was written, and never a POST (core/src/pairing/pairing.ts) (CC-5)
- Never abort a request whose answer may carry what the server already made: the board mints the machine key on the collect GET, so pair.cancel lets a poll on its way finish and reads its answer (core/src/pairing/pairing.ts) (CC-5)
- A Keychain listing that fails is never an empty one: KeyStore.entries() throws, and storing, revoking, unpairing and each core start stop and say so instead of acting on no keys (app/Sources/CCPairing/PairedBoards.swift) (CC-5)
- The core refuses the whole boards.set for one entry it cannot take, so the app hands it only entries it will take, at most 20 boards, each once, and names the rest (app/Sources/CCPairing/PairedBoards.swift) (CC-5)
- A notice the person still has to act on must survive every way the menu opens the view, not one: staysAsItStands guards Pair a board… and Unpair… together (app/Sources/CCPairing/PairingFlow.swift) (CC-5)
- In the key check, a find with its errors sent to /dev/null passes over a folder it cannot read in silence: every find carries the || printf fallback own_files uses, and the test plants an unreadable folder for each place it searches (tools/check-no-keys.sh) (CC-5)
- A script that runs on the owner's own Mac ends only what it started: note this user's matching pids before each step and end only the new ones, by pid; and never restore a list such as the keychain search list from a snapshot with -s, which can empty it, but remove only what the run added (tools/mac-check.sh, end_strays and put_back_settings) (CC-22)
- Redact with LC_ALL=C sed: BSD sed in a UTF-8 locale stops at a byte that is not UTF-8 and leaves the rest of a log as it was, key shapes included (tools/mac-check.sh, redact) (CC-22)
- A write the app may send is a value only the confirmation can make (ConfirmedWrite, fileprivate init, after authentication passed), and a test reads every source file to hold that no other code reaches the core's write (app/Tests/CCStudioModelTests/WriteConfirmationTests.swift) (CC-29)
- A person's session is a secret like a board key: one Keychain item whose data holds the session and who it is as one value, no person in any attribute, handed to the core only in memory (app/Sources/CCForMac/Account.swift) (CC-37)
- A secret the board makes for the person (an invite ticket, a connector) lives only in the sheet that shows it, with Copy as a concealed item, and goes when the sheet closes; the protocol marks its result secret and a test keeps real-looking values out of fixtures (core/src/board/admin-writes.ts) (CC-41)
