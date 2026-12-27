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

## The release's set (CC-53)

`core.set` names the one set `app/scripts/release.sh` signs the core with, and cc-hook beside
it, a bun executable too (CC-52): a line with the name of one of these files, such as
`core-allow-jit`, or `none`; lines starting with `#` are comments. herdr-core is signed with
none. It is `core-allow-jit` until CC-3's run on the owner's Mac measures the set the
core needs, and then the set the walk chose, changed in a task. A release refuses a set
named `core-risk-…`: a risk is written down in the proof and decided in a task, never
released by default. [docs/releasing.md](../../docs/releasing.md) says how a release runs.
