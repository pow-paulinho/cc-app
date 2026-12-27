# A release of CC for Mac (CC-53)

`release 0.1.0 (build 1) · e93e8b1 · macOS 27.1 · Xcode 27.3 · no Mac check · core: core-allow-jit · herdr-core 0.1.23 · notarized, stapled, Notarized Developer ID, hello answered · sha256 4e2a767076162dd15c1f9a97f3f961b771f947d006bc91c49d46e68d0f3e1a61 · exit 0`

- Version: 0.1.0, build 1 (CFBundleShortVersionString and CFBundleVersion)
- Commit: e93e8b1c1e4c0a60c0fe346f81c71ca1f55bd85d, as origin/main holds it
- Started: 2026-12-27 05:41:16 UTC, and took 0:04
- Mac: macOS 27.1; Xcode 27.3; Apple Swift version 6.2.1 (swiftlang-6.2.1.4.8 clang-1700.4.4.1); bun 1.4.4
- The identity: Developer ID Application: The Owner (TEAM000000) (SHA-1 2222222222222222222222222222222222222222)
- The notarytool profile: CC-for-Mac
- The core's entitlements: core-allow-jit, from app/entitlements/core.set; cc-hook's the same, and herdr-core's none
- herdr-core: hc 0.1.23, as tools/herdr-proof/pins.json pins it, fetched and checked by tools/herdr-core/fetch.ts
- The Mac check: none, as --no-mac-check asked
- The submission: 5e1f0c2a-0000-4000-8000-00000000cc03, Accepted
- The app's CDHash: c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00 (the second Mac's must be the same)
- The zip: CC-for-Mac-0.1.0.zip, SHA-256 4e2a767076162dd15c1f9a97f3f961b771f947d006bc91c49d46e68d0f3e1a61
- Nothing was published, uploaded or announced: only the app, zipped for Apple's notary service, left the Mac.

| Step | Result |
|---|---|
| 1. The core's entitlements: the one set app/entitlements/core.set names | passed: core-allow-jit |
| 2. The checkout: a full clone at origin/main, with nothing that is not committed | passed: e93e8b1c1e4c0a60c0fe346f81c71ca1f55bd85d |
| 3. The version: core/package.json's, and the count of commits at HEAD | passed: 0.1.0, build 1 |
| 4. The Mac check: none, as --no-mac-check asks | passed: none: --no-mac-check |
| 5. What only the owner can supply, and the tools | passed: Developer ID Application: The Owner (TEAM000000) (SHA-1 2222222222222222222222222222222222222222); the profile CC-for-Mac; bun 1.4.4 |
| 6. Build the core and cc-hook for darwin-arm64 | passed: the core answers hello as cc-core 0.1.0, and cc-hook prints nothing and exits 0 |
| 7. Fetch herdr-core, and refuse it unless it matches CC-8's pins: tools/herdr-core/fetch.ts | passed: hc 0.1.23, every check of fetch.ts passed: build/herdr-core/cache/hc-0.1.23-macos-aarch64/ |
| 8. Make the app, signed ad hoc, with the version written in | passed: CFBundleShortVersionString 0.1.0, CFBundleVersion 1, and its core answers 0.1.0 |
| 9. Sign with the Developer ID from the inside out, notarize and staple: sign-and-notarize.sh | passed: herdr-core with none, cc-hook and the core with core-allow-jit, then the app; 5e1f0c2a-0000-4000-8000-00000000cc03, Accepted |
| 10. The zip's SHA-256 | passed: 4e2a767076162dd15c1f9a97f3f961b771f947d006bc91c49d46e68d0f3e1a61 |
| 11. The zip, unpacked: the app that was checked | passed: herdr-core, cc-hook and the core are signed as they should be, inside out; herdr-core says hc 0.1.23, cc-hook runs, and the core answers 0.1.0; the app verifies, it is stapled, and spctl accepts it from a Notarized Developer ID |
| 12. Into build/release/0.1.0/: the zip and its SHA-256 | passed: CC-for-Mac-0.1.0.zip, SHA-256 4e2a767076162dd15c1f9a97f3f961b771f947d006bc91c49d46e68d0f3e1a61 |

## Next

Take CC-for-Mac-0.1.0.zip to a Mac, or a macOS user, that never built the app, through a browser, and
check it as docs/releasing.md says: shasum -a 256 -c, only the standard prompt for an app
from the internet, spctl reports source=Notarized Developer ID, the CDHash above, and the
core inside answers hello. Nothing was published: putting the zip where people download it
is a decision of its own.

