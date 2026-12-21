---
id: CC-7
title: Notifications for access requests, hand-ins and grants about to expire, each opening the console
state: In Progress
plan_task: P-1#7
owner: agent
mode: standard
topics: [frontend, design, product, backend]
branch: task/CC-7-notifications-for-access-requests-hand-i
time_box: null
quality_gate: visual review
priority: high
created: 2026-12-11
---

# CC-7 · Notifications for access requests, hand-ins and grants about to expire, each opening the console

Written from the board over the CommitCycle connector. There is no branch and no
grant on this machine: both come from the gate, and the gate hands them to the CLI.

## Goal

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

## Non-goals

- No buttons that decide: no Approve, Deny or Renew (the key could renew a grant on a one-member board, and renewing is the person's decision), and no reply action.
- No console link: a notification opens only pages inside the app.
- No reads of its own and no second cursor: the reader is the only one.
- No notifications for questions (Phase 2).
- No sound or badge settings beyond the system's.
- Only ids and times are kept on disk, to notify once, and the core still writes nothing.

## Affected zones

None (unprotected paths).

## Acceptance criteria

- [ ] The owner's check on the Mac: the ad hoc signed build the owner makes with app/scripts/make-app.sh, opened from /Applications, gets notification permission and shows a test notification. If it cannot, notifications wait for CC-3's Developer ID build, and the hand-in says so.
- [ ] On Linux, against the stub board, with a clock the test controls and a fake notification center:
- each kind fires once for a new item and never again for the same item, across a restart;
- items already pending or In Review at the first read of a board are recorded as seen and do not notify;
- expired grants do not notify;
- items that arrived while the app was closed notify once at the next launch, at most five per board, followed by one summary that opens the board's room.
- [ ] The link test (CC-21) walks what the notification presenter makes: every notification opens a `Place` inside the app, and none is a `ConsoleLink`.
- [ ] Turning a kind off for a board stops it from the next refresh (a Linux test on the presenter). The owner's check on the Mac: with notifications denied in System Settings, the Notifications window and the menu say so and open System Settings at Notifications.
- [ ] With notifications on and nothing changing, the reader still stays under 20 requests a minute per board after the first minute: the reader's budget test runs with notifications on.
- [ ] The Notifications window is a catalog entry that RenderScreens draws, light and dark, with kinds on, kinds off and permission denied. The owner's check on the Mac: on pow/cc-app a hand-in (a throwaway task moved to In Review) notifies once and clicking it opens its page in the app; the owner draws and reviews the catalog pictures and commits captures of one banner of each kind under docs/captures/CC-7/. The request kind is checked on pow/commitcycle's next real access request, or the stub test stands for it and the hand-in says so.

---

## History

| When | State | Note |
|---|---|---|
| 2026-12-21 | In Progress | Recorded from the board |

