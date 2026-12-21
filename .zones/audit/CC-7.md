---
task: CC-7
title: "Notifications for access requests, hand-ins and grants about to expire, each opening the console"
owner: agent
mode: standard
branch: task/CC-7-notifications-for-access-requests-hand-i
quality_gate: visual review
zones_declared: []
zones_touched: []
declaration_matches: true
exceptions: 2
blocks: 0
mutations_observed: 0
evidence:
  - type: capture
    location: "Local verification on 7bc9cac (dev/verify-wt.sh; there is no CI any more, the owner's decision of 2026-12-21): typecheck, 308 core tests from source and 308 against the compiled core; the guards (no-raw-values 87 files and 135 tests, no-network 93 files, tokens 38 tests and --check); Swift on Linux 6.4 and 6.3 with warnings as errors, the core and the stub board, 347 tests each, all passed"
    by: MCP connector · cc-app
    at: 2026-12-21 UTC
  - type: capture
    location: "A separate review of the app and the core at f88bad8: one likely macOS build break (lazy properties without a type whose closures referred to each other) and six correctness gaps (a zone's changed or passed expiry, the queue waiting on the permission prompt, the menu's stale off line, an ask during the onboarding, clicks after an unpair, untested kinds), all fixed and tested in 7bc9cac"
    by: MCP connector · cc-app
    at: 2026-12-21 UTC
  - type: capture
    location: "The macOS-only targets (CCForMac, CCForMacUI, RenderScreens, CCForMacUITests) were read, not compiled: building them, the permission prompt, a real hand-in on pow/cc-app, the denied state and the banner captures under docs/captures/CC-7/ are the owner's check on the Mac"
    by: MCP connector · cc-app
    at: 2026-12-21 UTC
  - type: url
    location: "https://github.com/pow-paulinho/cc-app/pull/18: the pull request that merges the work into main"
    by: MCP connector · cc-app
    at: 2026-12-21 UTC
diff:
  files: 45
  base: reported
  head: reported
opened: 2026-12-11 UTC
closed: 2026-12-21 UTC
closed_by: MCP connector · cc-app
---

# CC-7 — audit record

## What was asked

Post a macOS notification in three cases, using the reader's views and no reads of its own:
- a paired board gets a new pending access request;
- a task moves to In Review;
- the grant of a task In Progress will expire within 15 minutes.

Clicking a notification opens its page inside the app, through the route CC-21 made (`Place`, `StudioActions.open`), never the console: a hand-in or a grant opens the task's page, a request the board's access requests, and the summary the board's room. The title still says "opening the console": the owner decided on 2026-12-15 that all of CC that is read stays inside the app.

Each item notifies once, keyed by:
- board plus REQ-<n>, for a request;
- task id plus the time it entered In Review, for a hand-in;
- task id plus grant.expires, for a grant.

The decision (what is new, what was seen, what is due) is a Foundation-only presenter in app/Sources/CCStudioModel/, tested on Linux, with a notification center behind a protocol so the tests use a fake. The app posts through the user notification center and keeps the keys of what it notified, ids and times only, in Application Support. Grant expiry writes no event, so it is scheduled locally from grant.expires and any earlier zones[].expires.

A Notifications window, opened from the menu and from the Studio's This Mac card, turns each kind on or off per board.

There is no CI any more (the owner, 2026-12-21): the merge gate is the Linux checks, and what runs only on a Mac is the owner's check after the merge. So the macOS layer stays thin: views and the system calls, with every decision in the presenter.

## What it was not allowed to do

- No buttons that decide: no Approve, Deny or Renew (the key could renew a grant on a one-member board, and renewing is the person's decision), and no reply action.
- No console link: a notification opens only pages inside the app.
- No reads of its own and no second cursor: the reader is the only one.
- No notifications for questions (Phase 2).
- No sound or badge settings beyond the system's.
- Only ids and times are kept on disk, to notify once, and the core still writes nothing.

## How anyone would know it worked

- The owner's check on the Mac: the ad hoc signed build the owner makes with app/scripts/make-app.sh, opened from /Applications, gets notification permission and shows a test notification. If it cannot, notifications wait for CC-3's Developer ID build, and the hand-in says so.
- On Linux, against the stub board, with a clock the test controls and a fake notification center:
- each kind fires once for a new item and never again for the same item, across a restart;
- items already pending or In Review at the first read of a board are recorded as seen and do not notify;
- expired grants do not notify;
- items that arrived while the app was closed notify once at the next launch, at most five per board, followed by one summary that opens the board's room.
- The link test (CC-21) walks what the notification presenter makes: every notification opens a `Place` inside the app, and none is a `ConsoleLink`.
- Turning a kind off for a board stops it from the next refresh (a Linux test on the presenter). The owner's check on the Mac: with notifications denied in System Settings, the Notifications window and the menu say so and open System Settings at Notifications.
- With notifications on and nothing changing, the reader still stays under 20 requests a minute per board after the first minute: the reader's budget test runs with notifications on.
- The Notifications window is a catalog entry that RenderScreens draws, light and dark, with kinds on, kinds off and permission denied. The owner's check on the Mac: on pow/cc-app a hand-in (a throwaway task moved to In Review) notifies once and clicking it opens its page in the app; the owner draws and reviews the catalog pictures and commits captures of one banner of each kind under docs/captures/CC-7/. The request kind is checked on pow/commitcycle's next real access request, or the stub test stands for it and the hand-in says so.

## Exceptions

- **2026-12-21 UTC** — at close, 45 changed file(s) are in no zone: .github/workflows/ci.yml, .zones/tasks/CC-7.md, README.md, app/Package.swift, app/Sources/CCBoardView/BoardView.swift and 40 more. Should any be protected? `cycle protect <glob> --zone <id>` if yes, `cycle dismiss <glob>` to stop being asked.
- **2026-12-21 UTC** — at close, Nothing observed this work: 45 changed file(s) and no mutation events at all (.github/workflows/ci.yml, .zones/tasks/CC-7.md, README.md and 42 more). That is what a hand-edited task looks like — but it is also what a task run with the hook switched off looks like, and from here they are the same.

## What changed

> **This file list was reported by the closer, not observed.** No hook ran on the
> machine that closed this task, so nothing independent watched these writes happen —
> `mutations_observed: 0` above means no witness, not no changes. The list is exactly
> what the closer declared, checked against the declared zones and nothing else.

45 file(s), as reported.

- `.github/workflows/ci.yml` (M)
- `.zones/tasks/CC-7.md` (M)
- `README.md` (M)
- `app/Package.swift` (M)
- `app/Sources/CCBoardView/BoardView.swift` (M)
- `app/Sources/CCFixtures/NotificationFixtures.swift` (M)
- `app/Sources/CCForMac/CCForMacApp.swift` (M)
- `app/Sources/CCForMac/ConsolePage.swift` (M)
- `app/Sources/CCForMac/Menu/CoreMenu.swift` (M)
- `app/Sources/CCForMac/Notifications/AppNotifications.swift` (M)
- `app/Sources/CCForMac/Notifications/SystemNotifications.swift` (M)
- `app/Sources/CCForMac/Studio.swift` (M)
- `app/Sources/CCForMacUI/Catalog/Catalog.swift` (M)
- `app/Sources/CCForMacUI/Notifications/NotificationsView.swift` (M)
- `app/Sources/CCForMacUI/Studio/StudioView.swift` (M)
- `app/Sources/CCPairing/StudioLink.swift` (M)
- `app/Sources/CCStudioModel/MenuPresenter.swift` (M)
- `app/Sources/CCStudioModel/Notifications/Notification.swift` (M)
- `app/Sources/CCStudioModel/Notifications/NotificationLedger.swift` (M)
- `app/Sources/CCStudioModel/Notifications/NotificationPresenter.swift` (M)
- `app/Sources/CCStudioModel/Notifications/NotificationSettings.swift` (M)
- `app/Sources/CCStudioModel/Notifications/NotificationsScreen.swift` (M)
- `app/Sources/CCStudioModel/Notifications/Notifier.swift` (M)
- `app/Sources/CCStudioModel/StudioActions.swift` (M)
- `app/Sources/CCStudioModel/StudioModel.swift` (M)
- `app/Sources/CCStudioModel/StudioPresenter.swift` (M)
- `app/Sources/CCStudioModel/StudioScreen.swift` (M)
- `app/Sources/RenderScreens/main.swift` (M)
- `app/Tests/CCCoreLinkTests/BoardViewTests.swift` (M)
- `app/Tests/CCForMacUITests/CatalogTests.swift` (M)
- `app/Tests/CCForMacUITests/PageKeysTests.swift` (M)
- `app/Tests/CCForMacUITests/StudioTests.swift` (M)
- `app/Tests/CCPairingTests/NotificationRealCoreTests.swift` (M)
- `app/Tests/CCPairingTests/StubBoard.swift` (M)
- `app/Tests/CCStudioModelTests/LinkTests.swift` (M)
- `app/Tests/CCStudioModelTests/NotificationTests.swift` (M)
- `app/Tests/CCStudioModelTests/StudioPresenterTests.swift` (M)
- `core/PROTOCOL.md` (M)
- `core/protocol/fixtures/board.view.result.json` (M)
- `core/src/board/view.ts` (M)
- `core/src/protocol/messages.ts` (M)
- `core/test/board/pages.test.ts` (M)
- `core/test/board/reader.test.ts` (M)
- `core/test/stub-board-main.ts` (M)
- `tools/tokens/pairs.json` (M)

