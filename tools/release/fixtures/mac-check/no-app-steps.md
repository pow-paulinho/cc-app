# The Mac check

`mac-check 627ae08 · macOS 26.1 · Xcode 26.1 · 17 passed, 0 failed, 7 skipped · exit 2`

- Commit: 627ae08a6653473b7e071db47d739b582850acc6 on main
- Started: 2026-12-27 01:27:37 UTC, and took 0:08
- Mac: macOS 26.1 (25B78), arm64
- Xcode: Xcode 26.1 Build version 17B55
- Swift: Apple Swift version 6.2.1 (swiftlang-6.2.1.4.8 clang-1700.4.4.1)
- bun: 1.4.4, and core/package.json pins 1.4.4
- The terminal may use Accessibility: yes; record the screen: yes; control System Events: yes
- The steps that drive the desktop: skipped, as the run was not given --app-steps
- Exit code 2: none failed, and 7 skipped; a skip is not a pass.

| # | Step | Result | Time | Why skipped, or what to know |
|---:|---|---|---:|---|
| 1 | `toolchain`: Check Xcode 26 or 27 with Swift 6, and bun 1.4.4 when the core is built here, and show the Mac | passed | 0:00 |  |
| 2 | `cores`: Build the core and the stub board for darwin-arm64, or take the ones already in core/dist | passed | 0:01 |  |
| 3 | `swift-tests`: Test CCCoreLink against the real core and its board reader against the stub board, pairing and notifications against both, the reader's budget with notifications on, CCStudioModel, CCTokens, and CCDesign with the vendored fonts | passed | 0:00 |  |
| 4 | `render-build`: Build RenderScreens, which links no core | passed | 0:00 |  |
| 5 | `render-fonts`: RenderScreens draws nothing when a face of Plus Jakarta Sans does not resolve, and names the face | passed | 0:00 |  |
| 6 | `render-catalog`: Draw every catalog entry and state, light and dark, at the minimum size and 1440x960, into screens/ | passed | 0:01 |  |
| 7 | `render-compare`: Capture the canary's live window, and draw it with cacheDisplay, beside its pictures | passed | 0:00 |  |
| 8 | `make-app`: Build and sign the app | passed | 0:00 |  |
| 9 | `bundle-executables`: The app holds its own executable and its core, and never RenderScreens | passed | 0:00 |  |
| 10 | `bundle-fonts`: The signed app holds the four weights and their licence, and nothing else, in Resources/Fonts | passed | 0:01 |  |
| 11 | `bundle-strings`: The signed app holds the onboarding's one strings file, as CCStudioModel's resources hold it | passed | 0:00 |  |
| 12 | `signatures`: Show the signatures | passed | 0:00 |  |
| 13 | `restart-smoke`: The app starts its core again when it dies, three times a minute, then says why | skipped | — | it drives the desktop: it opens CC for Mac or the Finder, sends keys and clicks through System Events, changes dark mode or takes whole-screen pictures. It runs only with --app-steps (or CC_MAC_CHECK_DEDICATED_USER=1), in a Mac user of its own, an Administrator, with the Mac left alone |
| 14 | `core-answers`: The signed core answers, and delivers every answer before it exits | passed | 0:01 |  |
| 15 | `smoke`: The core starts with the app and ends with it, the menu bar shows the mark, the onboarding opens while no board is paired, a window opens and closes, and a reopen with no board opens the onboarding at step 1, and at step 2 once it was finished | skipped | — | it drives the desktop: it opens CC for Mac or the Finder, sends keys and clicks through System Events, changes dark mode or takes whole-screen pictures. It runs only with --app-steps (or CC_MAC_CHECK_DEDICATED_USER=1), in a Mac user of its own, an Administrator, with the Mac left alone |
| 16 | `fonts-log`: The signed app registered its bundled fonts at launch | skipped | — | it needs what smoke makes, and smoke skipped |
| 17 | `appearance-smoke`: An appearance chosen in CC's menu applies to the open window at once and survives a restart, and System follows the Mac's setting | skipped | — | it drives the desktop: it opens CC for Mac or the Finder, sends keys and clicks through System Events, changes dark mode or takes whole-screen pictures. It runs only with --app-steps (or CC_MAC_CHECK_DEDICATED_USER=1), in a Mac user of its own, an Administrator, with the Mac left alone |
| 18 | `check-no-keys`: tools/check-no-keys.sh names a machine key, a poll token and a stored key's value in each place it searches, and prints nothing when none is there | passed | 0:00 |  |
| 19 | `finder-icon`: Show what the bundle holds, and the app's icon in Finder | skipped | — | it drives the desktop: it opens CC for Mac or the Finder, sends keys and clicks through System Events, changes dark mode or takes whole-screen pictures. It runs only with --app-steps (or CC_MAC_CHECK_DEDICATED_USER=1), in a Mac user of its own, an Administrator, with the Mac left alone |
| 20 | `capture-menu`: Capture CC's menu, light and dark, while it loads, with counts, when the board cannot be reached, and when it is not paired any more | skipped | — | it drives the desktop: it opens CC for Mac or the Finder, sends keys and clicks through System Events, changes dark mode or takes whole-screen pictures. It runs only with --app-steps (or CC_MAC_CHECK_DEDICATED_USER=1), in a Mac user of its own, an Administrator, with the Mac left alone |
| 21 | `keyboard-navigation`: Turn on keyboard navigation for the UI tests | passed | 0:00 |  |
| 22 | `render-focus`: Draw the Studio, its pages, the pairing view, the onboarding and the Notifications window with keyboard focus, light and dark, into screens/focus/ | passed | 0:00 |  |
| 23 | `ui-tests`: Test CCForMacUI's windows, keys and pictures | passed | 0:01 |  |
| 24 | `zip`: Zip the app | skipped | — | restart-smoke skipped, and only a build that passed every step before this one is zipped |

## Put back

- keyboard navigation (AppleKeyboardUIMode): 2 at the end, put back to not set
