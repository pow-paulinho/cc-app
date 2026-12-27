# The core's entitlements (CC-3)

The sets `app/scripts/sign-and-notarize.sh` walks when it signs the core with the
hardened runtime, in this order. Each is a plain property list, with nothing in it
but its keys, because codesign embeds the file as it is.

| # | Set | `com.apple.security.cs.` keys | Tried |
|---:|---|---|---|
| 1 | `none` | none: signed with no `--entitlements` | always |
| 2 | `allow-jit` | `allow-jit` | always |
| 3 | `allow-jit-unsigned-memory` | `allow-jit`, `allow-unsigned-executable-memory` | only if 2 did not start the core |
| 4 | `allow-jit-no-page-protection` | 3's, and `disable-executable-page-protection` | only if 3 did not |
| 5 | `risk-library-validation` | `allow-jit`, `disable-library-validation` | only if 4 did not |
| 6 | `risk-dyld-environment` | `allow-jit`, `allow-dyld-environment-variables` | only if 5 did not |
| 7 | `risk-bun-docs` | all five: the set bun's guide to signing recommends | only if 6 did not |

The core is signed with the first set it starts under, and no wider one. A set named
`risk-…` holds an entitlement that stays out unless the core cannot start without it;
if it cannot, the proof writes it down as a risk. The app itself is signed with no
entitlements.

The walk, why each set exists, and what to read in a failure before trusting the next
set: [docs/proofs/signing.md](../../docs/proofs/signing.md). A set a recorded failure
needs that is not here goes in as `core-<name>.plist`, and
`sign-and-notarize.sh --entitlements <name>` signs with it.
