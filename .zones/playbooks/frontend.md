---
name: frontend
description: >-
  Use when changing the app's windows or screens: how a window opens and comes
  forward, how CI draws every screen into pictures, and how tests send keys.
topic: frontend
status: seeded
seeded_by: CC-12
sources: [CC-12]
updated: 2026-12-14
---

# Frontend playbook — CC for Mac

What the app's windows and pictures taught, learned one close at a time.

## What an agent must know

- A live capture of a window is never exactly one colour: its rounded corners leave pixels a level or two off the canvas, so a flatness check without a tolerance passes a blank window (app/Sources/CCForMacUI/Catalog/Picture.swift) (CC-12)
- cacheDisplay leaves out the focus ring, always-shown scroll bars and SwiftUI's blur, and on a 1x display it magnifies SwiftUI's 1x text: take pictures as live screencapture -l captures on a 2x CGVirtualDisplay (app/Sources/RenderScreens/main.swift) (CC-12)
- On the macOS runner, activate() is refused while Finder is in front: a tool or test that needs the active app's key window falls back to activate(ignoringOtherApps:), and the app's own controller keeps activate() on macOS 14 and later (app/Sources/RenderScreens/main.swift) (CC-12)
- A Return handed straight to NSApp.sendEvent does not press the default button: post each key event on the app's queue and take it off with nextEvent before sendEvent (app/Tests/CCForMacUITests/Keys.swift) (CC-12)
- A Swift Testing process that opens windows can exit with status 0 partway through a run: CI requires each run's 'Test run with … passed' line, and atexit turns an exit during a window test into a failure (app/Tests/CCForMacUITests/WindowTests.swift) (CC-12)
- A step without an if: is skipped after a failure, while !cancelled() steps still run: keep every test step before the zip and its upload, or a build that fails them is published (.github/workflows/ci.yml) (CC-12)
- SwiftUI's LinearGradient mixes stops in OKLab on macOS 26, and CSS mixes them in premultiplied gamma sRGB: expand a token gradient's stops in sRGB before drawing it (app/Sources/CCTokens/Values.swift) (CC-12)
- A revision that hashes the view's content does not move when a read ends where it began, so anything waiting for a read to end watches for the first round after the ask that finds the board not updating, changed or not, never for a new revision (app/Sources/CCCoreLink/BoardViewPoller.swift readEnded) (CC-14)
- A fake core keeps the real core's revision rule, one revision per content: a mock that raised the revision on every read hid a Retry that stayed busy for 62 s against the real core (app/Tests/CCPairingTests/StudioLinkTests.swift) (CC-14)
- Compare key modifiers only after subtracting .capsLock, .numericPad and .function: '== .command' and an isEmpty guard both fail with Caps Lock on, and AppKit beeps instead (app/Sources/CCForMacUI/Studio/StudioWindow.swift) (CC-14)
- Pictures that must show focus are drawn after CI turns keyboard navigation on: the catalog step ran before it, so no Studio PNG could show a focus ring (RenderScreens --focus in .github/workflows/ci.yml) (CC-14)
- A test that counts a poller's rounds in a fixed window fails on a loaded macOS runner: wait for the rounds under a deadline, then for the view (app/Tests/CCCoreLinkTests/BoardViewTests.swift) (CC-14)
- Whether the Studio opens at launch and what its sidebar lists come from one source, core.boardsInUse: the Keychain's every-generation list disagreed after an unpair that kept an older key (app/Sources/CCForMac/CCForMacApp.swift) (CC-14)
- Every window's key handler subtracts .capsLock before it compares modifiers: the onboarding and the Studio each broke Return and ⌘W on their own until both did (app/Sources/CCForMacUI/Onboarding/OnboardingWindow.swift) (CC-15)
- A forbidden-word check matches whole words in any case: copy says 'connected' and 'sign in' as often as their capitalised forms (app/Sources/CCStudioModel/OnboardingCopy.swift) (CC-15)
- Two views of one flow share one announcer that drops a repeat within the same change: each view posting its own VoiceOver announcement made the pairing window and step 2 say everything twice (app/Sources/CCStudioModel/PairingViews.swift) (CC-15)
- A hover on a card cannot use bg-hover: in dark it is the same wash as the card's own ground and draws nothing, so the card takes bg-elev-2 and, for light, border-strong (OnboardingCardStyle in app/Sources/CCForMacUI/Onboarding/OnboardingView.swift) (CC-15)
- A macOS UI test that makes its window key right after the previous test closed one can lose activation a moment later: wait, then make it key again before pressing keys (app/Tests/CCForMacUITests/OnboardingWindowTests.swift) (CC-15)
- Paired means a key in use: the launch, the onboarding's step 2 and the Studio all count core.boardsInUse, never the Keychain's list of every generation (app/Sources/CCForMac/CCForMacApp.swift) (CC-15)
- Bun's fetch throws a TypeError for every network failure, and only its code tells them apart: ECONNREFUSED, ENOTFOUND, ECONNRESET (also a body cut midway), EPROTO for TLS to a plain port, and the certificate codes. Word a failure from error.code, never from error.name (core/src/network/unreachable.ts) (CC-17)
- A test runtime that fakes a network failure throws what the real runtime throws, code included: a fake reset without code ECONNRESET tested a message no person would ever see (core/test/test-clock.ts) (CC-17)
- A window without a title bar keeps AppKit's own: .fullSizeContentView, titlebarAppearsTransparent, titleVisibility .hidden and titlebarSeparatorStyle .none. The band's height is the window's frame less contentLayoutRect.maxY, never a constant, and SwiftUI lays the screen out below it as its safe area (app/Sources/CCForMacUI/Windows/ScreenWindow.swift) (CC-16)
- NSHostingView takes every press over it, so under a transparent title bar it stops the window from dragging: return nil from hitTest above contentLayoutRect and the press reaches the window's frame. Wrapping the hosting view in a container instead broke SwiftUI focus and Tab (CCScreenHostingView, CC-16) (CC-16)
- A drag posted through NSApp.sendEvent never moves a window: the window server moves windows. Test that the window is movable and that its band hits AppKit's frame, and leave the drag to a person (app/Tests/CCForMacUITests/WindowBandTests.swift) (CC-16)
- An empty unified toolbar doubles the band on macOS 26 (66 pt against 32): it changes every window's size, so the inset comes from the title bar alone (CC-16)
- A reopen from Finder or the Dock can be checked in the built app: `open` without -n hands the running app, accessory or not, a reopen (applicationShouldHandleReopen) and starts no second instance; set what the reopen reads, such as onboardingFinished, with `defaults write` before the first launch (app/scripts/smoke.sh check_reopen) (CC-18)
- Which window a launch or a reopen opens is a pure function of the boards in use and the onboarding flag, next to LaunchWindow, so Linux tests every case and the app delegate only calls it (ReopenWindow in app/Sources/CCStudioModel/Onboarding.swift) (CC-18)
- .focusEffectDisabled() does not reach a SwiftUI TextField's AppKit ring on macOS 26: turn off focusRingType on the focused field only, or the system's ring draws inside the design system's outline (app/Sources/CCDesign/FocusRing.swift) (CC-20)
- A SwiftUI ScrollView does not follow keyboard focus, and scrollTo(id, anchor: nil) brings the control's own frame to the edge, cutting an outline drawn outside it: measure the control in the scroll view's coordinate space and anchor it the outline's reach inside the edge (ccScrollsToFocus in app/Sources/CCDesign/FocusRing.swift) (CC-20)
- A ButtonStyle cannot turn off the system's focus effect: it sits outside the button, so the design system's buttons are a PrimitiveButtonStyle that wraps Button(configuration) with its face and the outline (app/Sources/CCDesign/ButtonStyle.swift) (CC-20)
- The purple is 3:1 on the canvas and the panel in dark but not on the soft warning and danger notices (2.29 and 2.58): a focus outline there takes primary-hover, measured in tools/tokens/pairs.json (CC-20)
- When SwiftUI swaps one view for another, AppKit moves the first responder as the old view hides, and focus set in the same pass does not stick: ask for no root .defaultFocus while the new view shows, give its title focus one main-actor turn after it is in the window, and stop retrying at the person's first key or click (app/Sources/CCForMacUI/Studio/StudioView.swift, settleFocus) (CC-21)
- Two lazy properties whose single-expression closures name each other need explicit types: Swift infers a lazy property's type from its whole initializer, closures included, and reports a circular reference. With no Mac compiling the macOS targets before a merge, read for it (app/Sources/CCForMac/CCForMacApp.swift) (CC-7)
- Key a grant's notice by the end it announces, the earliest expiry still ahead among the grant and its zones, not by the grant's own expiry: an added, renewed or passed zone then moves it (app/Sources/CCStudioModel/Notifications/NotificationPresenter.swift) (CC-7)
- An NSObject subclass must not name an @objc menu action perform(_:): NSObject already has perform(_:), and #selector cannot choose between them, which breaks the macOS build where Linux never sees it (app/Sources/CCForMacUI/Windows/MainMenu.swift) (CC-24)
- A presenter that selects the first row by itself must not keep that pick like a person's choice: keep only what the person chose across answers, or Return opens a lower match once they type (app/Sources/CCStudioModel/Find/FindModel.swift) (CC-24)
- A search over what the reader keeps must name a board whose reads now fail, not only one never read: its matches are from an older read (core/src/board/find.ts) (CC-24)
- Each Swift file imports every module whose types it names: a module another file of the same target imports is not visible in this one, and Linux never compiles the macOS-only targets, so only a Mac finds the missing import (app/Sources/CCForMacUI/Find/FindView.swift) (CC-25)
- A view that shows a count the menu also shows takes it from the menu's own function (MenuPresenter.tally), so the two cannot disagree; a test runs both over every Studio fixture state (app/Tests/CCStudioModelTests/IslandTests.swift) (CC-28)
- The plan page is within 16 KB of the protocol's 512 KiB line when every part is full of three-byte characters (core/test/board/pages.test.ts pins 508,055 bytes): anything added to it must cut somewhere else (CC-30)
- A page that filters what the reader already holds asks the core again on each change, and the core answers from memory with a revision, so an unchanged answer costs one short line (core/src/board/list.ts) (CC-31)
- The board writes no event when a grant ends, so 'grant expired' is scheduled on the Mac from the grant's own expires, the way the console flags it (app/Sources/CCStudioModel/Notifications/NotificationPresenter.swift) (CC-32)
- A page that reads more on request (page.more) appends to what the page holds and cuts the oldest first once it nears the line limit, saying so, so the app never asks for a page it cannot carry (core/src/board/pages.ts) (CC-33)
- board.view now has about 2 KB of room under its line limits at 30 and at 150 rows (core/test/board/reader.test.ts): a new field on a view row needs a size budget first, or it belongs on a page (CC-35)
- A page part the board may refuse or not have (an older board's 404, a 403) is read as its own part and shows the board's sentence in place, so one missing route never fails the page (core/src/board/pages.ts, SOFT_READS) (CC-34)
- An address the app opens outside itself is built from checked parts (owner, repository, number or sha) and never taken from the board's text, so a board cannot send the person anywhere else (app/Sources/CCStudioModel/GitHubLink.swift) (CC-36)
- A field a page carries for a form (a scope's draft) is the first thing the page gives up when it nears the line limit, without marking the page cut, since nothing of the task's own is missing (core/src/board/page-view.ts, dropDraftToFit) (CC-38)
- A refusal that asks for something more (the closing gate's override) returns the same sheet to ready with the gate's words and the new field; nothing is resent until the person confirms again (app/Sources/CCStudioModel/Decisions/WriteConfirmation.swift) (CC-40)
- A write that changes what other tasks hold asks the board's preview first and shows its impact on the sheet before Touch ID; the preview goes with the same credential the write will (core/src/board/writes.ts, preview) (CC-39)
- A read added to a page goes in the room beyond the pages' share of the budget and leaves a request spare, or it starves the page on screen and what a person asks next (core/src/board/pages.ts) (CC-42)
- A file that uses CGRect's geometry imports CoreGraphics under #if canImport(CoreGraphics), even in a Foundation-only target: Xcode 27.3 does not see CGRect's members through Foundation alone, and Linux, whose Foundation declares CGRect in full, never shows it (app/Sources/CCStudioModel/Island/IslandPlacement.swift) (CC-43)
- An icon a view draws goes in tools/tokens/icons.txt and is generated in the same task: CCIcon has only the cases generate.ts writes, the imports guard reads `.copy01` as a member it does not check, and Linux never compiles the view (tools/tokens/icons.txt) (CC-43)
- A macOS-only file that imports AppKit names a package type by its module when Apple's SDK may share the name: the macOS 27.3 SDK's own Pasteboard made CCStudioModel's ambiguous (app/Sources/CCForMac/SystemPasteboard.swift) (CC-43)
- A catalog entry drawn on anything but the canvas says its ground (a sheet's bg-solid) and whether its margin shows it, or RenderScreens' band and margin checks fail every picture of it on the Mac, which Linux never draws (app/Sources/CCForMacUI/Catalog/Catalog.swift, ground) (CC-44)
- A catalog view taller than its window frames itself with minHeight 0 and a top alignment: a frame with no minimum takes its content's height, and the window centres it, drawing over the band at the top (app/Sources/CCForMacUI/Studio/StudioHistoryFixture.swift) (CC-44)
- A UI test sends keys only to the key window of the active app: a window can be key while the app is in the back, and keys sent then go nowhere (app/Tests/CCForMacUITests/Keys.swift, makeKey) (CC-44)
