# The Mac check

`mac-check 9e49bc5 · macOS 26.1 · Xcode 26.1 · 23 passed, 1 failed, 1 skipped · exit 1`

- Commit: 9e49bc55815cc97c1d5309f0476e1d76e2a65fd4 on main
- Started: 2026-12-27 21:41:18 UTC, and took 0:15
- Mac: macOS 26.1 (25B78), arm64
- Xcode: Xcode 26.1 Build version 17B55
- Swift: Apple Swift version 6.2.1 (swiftlang-6.2.1.4.8 clang-1700.4.4.1)
- bun: 1.4.4, and core/package.json pins 1.4.4
- The terminal may use Accessibility: yes; record the screen: yes; control System Events: yes
- The steps that drive the desktop: run, as the run was given --app-steps
- Exit code 1: 1 failed.

| # | Step | Result | Time | Why skipped, or what to know |
|---:|---|---|---:|---|
| 1 | `toolchain`: Check Xcode 26 or 27 with Swift 6, and bun 1.4.4 when the core is built here, and show the Mac | passed | 0:01 |  |
| 2 | `cores`: Build the core, cc-hook and the stub board for darwin-arm64, or take the ones already in core/dist | passed | 0:00 |  |
| 3 | `herdr-core`: Fetch herdr-core 0.1.23 for macOS on Apple silicon, and refuse it unless it matches CC-8's pins | passed | 0:00 |  |
| 4 | `swift-tests`: Test CCCoreLink against the real core and its board reader against the stub board, pairing and notifications against both, the reader's budget with notifications on, CCStudioModel, CCTokens, and CCDesign with the vendored fonts | passed | 0:01 |  |
| 5 | `render-build`: Build RenderScreens, which links no core | passed | 0:00 |  |
| 6 | `render-fonts`: RenderScreens draws nothing when a face of Plus Jakarta Sans does not resolve, and names the face | passed | 0:00 |  |
| 7 | `render-catalog`: Draw every catalog entry and state, light and dark, at the minimum size and 1440x960, into screens/ | passed | 0:00 |  |
| 8 | `render-compare`: Capture the canary's live window, and draw it with cacheDisplay, beside its pictures | passed | 0:01 |  |
| 9 | `make-app`: Build and sign the app | passed | 0:00 |  |
| 10 | `bundle-executables`: The app holds its own executable, its core, cc-hook and herdr-core, and never RenderScreens; neither the core nor cc-hook is stripped | passed | 0:00 |  |
| 11 | `bundle-fonts`: The signed app holds the four weights and their licence, and nothing else, in Resources/Fonts | passed | 0:00 |  |
| 12 | `bundle-strings`: The signed app holds the onboarding's one strings file, as CCStudioModel's resources hold it | passed | 0:00 |  |
| 13 | `signatures`: Show the signatures, from the inside out, and herdr-core carries none of Herdr's entitlements | passed | 0:00 |  |
| 14 | `restart-smoke`: The app starts its core again when it dies, three times a minute, then says why | passed | 0:01 |  |
| 15 | `core-answers`: The signed core answers, and delivers every answer before it exits | passed | 0:01 |  |
| 16 | `smoke`: The core starts with the app and ends with it, the menu bar shows the mark, the onboarding opens while no board is paired, a window opens and closes, and a reopen with no board opens the onboarding at step 1, and at step 2 once it was finished | passed | 0:00 |  |
| 17 | `fonts-log`: The signed app registered its bundled fonts at launch | passed | 0:00 |  |
| 18 | `appearance-smoke`: An appearance chosen in Settings applies to every open window at once and survives a restart, and System follows the Mac's setting | passed | 0:00 |  |
| 19 | `check-no-keys`: tools/check-no-keys.sh names a machine key, a poll token and a stored key's value in each place it searches, and prints nothing when none is there | failed | 0:01 | it answered 1: the end of logs/check-no-keys.log is below |
| 20 | `finder-icon`: Show what the bundle holds, and the app's icon in Finder | passed | 0:03 |  |
| 21 | `capture-menu`: Capture CC's menu, light and dark, while it loads, with counts, when the board cannot be reached, and when it is not paired any more | passed | 0:00 |  |
| 22 | `keyboard-navigation`: Turn on keyboard navigation for the UI tests | passed | 0:01 |  |
| 23 | `render-focus`: Draw the Studio, its pages, the pairing view, the onboarding and the Notifications window with keyboard focus, light and dark, into screens/focus/ | passed | 0:00 |  |
| 24 | `ui-tests`: Test CCForMacUI's windows, keys and pictures | passed | 0:00 |  |
| 25 | `zip`: Zip the app | skipped | — | check-no-keys failed, and only a build that passed every step before this one is zipped |

## Put back

- keyboard navigation (AppleKeyboardUIMode): 2 at the end, put back to not set
- the app's defaults (com.commitcycle.mac), which the steps that open it write: deleted after each, as there were none before

## Left running, and ended by pid

- smoke left ~/cc-app/build/CC for Mac.app/Contents/MacOS/CCForMac running (pid 25545): ended

## `check-no-keys` failed

The last 40 lines of logs/check-no-keys.log:

````text
check-no-keys.test.sh: the stand-in fails, as asked, in ~/cc-app
check-no-keys.test.sh: a key's shape, which the report leaves out: ccm_<left out>
````
