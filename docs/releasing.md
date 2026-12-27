# Releasing CC for Mac (CC-53)

**Status: waiting for the owner's first run.** `app/scripts/release.sh` is tested on Linux,
on stand-ins for Apple's tools; no release has been made on a Mac yet. Until CC-3's run on
the owner's Mac measures the entitlements the core needs, a release signs the core with
`core-allow-jit` (`app/entitlements/core.set`), which [the walk](proofs/signing.md#the-entitlement-walk)
has not measured. Nothing has been published either: `release.sh --publish` (CC-59) is tested
on Linux on stand-ins for gh and git, and waits for the owner to choose the releases
repository and the tap ([Publish it](#publish-it)).

One command on the owner's Mac turns main into a zip that opens on any Mac with only the
standard prompt: the core and cc-hook built for darwin-arm64, herdr-core fetched by
`tools/herdr-core/fetch.ts` and refused unless it matches CC-8's pins, the app made by
`make-app.sh`, signed with the Developer ID from the inside out (herdr-core and cc-hook, then
the core, then the app), notarized and stapled by `sign-and-notarize.sh`, then checked, zipped
and checksummed into `build/release/<version>/`. It publishes nothing: no upload, no tag, no
GitHub release, no announcement. The only thing that leaves the Mac is the app, zipped, which
`sign-and-notarize.sh` sends to Apple's notary service. Publishing is a run of its own, which
only `--publish` starts: it puts the release on a GitHub release and its cask in a Homebrew
tap, both of the owner's choosing ([Publish it](#publish-it)).

## What the owner needs first

1. **An Apple Developer Program membership.**
2. **A Developer ID Application certificate, with its private key, in the login keychain of
   the Mac user that signs.** [The signing proof](proofs/signing.md#what-the-owner-supplies-first)
   says how to make one. `security find-identity -v -p codesigning` then lists
   `"Developer ID Application: <name> (<team ID>)"`.
3. **A notarytool credential saved in that Mac user's Keychain**, under the profile name
   `CC-for-Mac`:

   ```bash
   xcrun notarytool store-credentials CC-for-Mac --apple-id <Apple ID> --team-id <team ID>
   ```

   It asks for an app-specific password (account.apple.com › Sign-In and Security ›
   App-Specific Passwords). Never give it `--password` on the command line, where the
   shell's history keeps it. `xcrun notarytool history --keychain-profile CC-for-Mac`
   answering with exit code 0 means the profile works.
4. **On the signing Mac**: Apple silicon, macOS 13 or later, Xcode 26 or 27, bun 1.4.4, and
   the network: origin for `git fetch`, bun's registry for `bun install`, releases.herdr.dev
   for herdr-core (unless `build/herdr-core/cache/` already holds the pinned one), and Apple's
   timestamp and notary services.
5. **A full clone of the repository at main**, with nothing in it that is not committed. Not
   a shallow one (`git clone --depth …`): the build number is the count of commits, and a
   shallow clone counts only the ones it fetched.
6. **A passing Mac check at the same commit**: `tools/mac-check.sh --app-steps`, run as
   AGENTS.md says, every step passed. Its `report.md` is what the release reads. Without
   one, the release asks for `--no-mac-check` to go on, and its report says it had none.
7. **A second Mac, or a second macOS user on this Mac, that never built the app**, for
   [the check after](#check-the-zip-on-a-second-mac). The release cannot check this one.

Run it from Terminal in the logged-in session, not over SSH: the first time codesign uses
the key, macOS asks whether it may; choose Always Allow and type the login password. Over
SSH it cannot ask, and codesign fails (`errSecInternalComponent`).

## How to run it

On the signing Mac, in its clone:

```bash
git switch main && git pull --ff-only
app/scripts/release.sh --dry-run --mac-check <report.md>   # every command, in order: none runs
app/scripts/release.sh --mac-check <report.md>
```

`<report.md>` is `build/mac-check/<short sha>-<UTC time>/report.md` from the Mac check at
HEAD. The Mac check runs in a Mac user of its own; if that is not the user that signs, copy
its `report.md` somewhere this one can read, such as `/Users/Shared`. The release reads the
report and runs nothing of the Mac check.

- `--identity <name or SHA-1>` names the Developer ID Application identity, when the Mac
  user holds more than one; `CC_SIGN_IDENTITY` does the same.
- `--profile <name>` names a notarytool profile not called `CC-for-Mac`; `CC_NOTARY_PROFILE`
  does the same.
- `--no-mac-check` goes on without a Mac check.
- `--dry-run` prints every command a release runs, in order, `sign-and-notarize.sh`'s own
  included. It runs none of them and writes nothing: it reads the checkout's files, and asks
  `sign-and-notarize.sh --dry-run` for its own list.

It takes names, never a secret: no password, key or token can be given to it, and it
refuses an identity or a profile name with the shape of one. notarytool reads the credential
from the Keychain by the profile's name. The log shows the home folder as `~` and leaves out
the shapes of an app-specific password, an email address, a machine key or a poll token, a
GitHub token, a URL's user and password, and a private key's lines.

A release takes what the build takes, and then what Apple's notary queue takes, often
minutes; `sign-and-notarize.sh` waits up to two hours. Ctrl-C stops it, and so does closing
the terminal, which is why it is run in a terminal left open. A release run again starts
from the beginning: the folder an unfinished run of the same version left is removed first.

## What it refuses, what blocks it, what fails it

| Exit | What it means | Examples |
|---:|---|---|
| 0 | released | the zip, its SHA-256 and `report.md` are in `build/release/<version>/` |
| 64 | a refusal, or a usage error: nothing was built, unless it says the versions disagree once built | changes not committed, untracked files included; a shallow clone; HEAD is not origin/main once main is fetched; a version already released, or a build number no greater than an earlier release's; `app/Info.plist` carrying a version of its own; `core.set` naming a `core-risk-*` set; a Mac check report that failed or skipped a step, names another commit, ran without `--app-steps` or on a tree with changes; no `--mac-check` and no `--no-mac-check`; after the build, a core, an app or a zip whose version is not core/package.json's |
| 3 | a prerequisite is missing, and the line names it: blocked, not failed | not an Apple silicon Mac, or a terminal under Rosetta; Xcode's command-line tools; bun 1.4.4; a Developer ID Application identity; the notarytool profile; notarytool or stapler |
| 1 | a step failed | `git fetch`; the core's and cc-hook's build; `fetch.ts` refusing herdr-core; `make-app.sh`; the signing, Apple's answer, the staple or Gatekeeper in `sign-and-notarize.sh`; the zip, unpacked, holding anything but what was signed and checked |
| 129, 130, 143 | the terminal closing, Ctrl-C or SIGTERM ended it | the line it prints, and the report once there is one, say at which step |

Before it builds anything it checks the prerequisites with `sign-and-notarize.sh
--prerequisites`, which asks for the identity and the profile and signs nothing, so a
missing one stops it in seconds rather than after the build.

## What it writes

`build/release/<version>/`, which git ignores:

| File | What it holds |
|---|---|
| `CC-for-Mac-<version>.zip` | the stapled app, zipped by ditto: there only once every step passed |
| `CC-for-Mac-<version>.zip.sha256` | its SHA-256, as `shasum -a 256 -c` reads it |
| `report.md` | what to send back: the result, the version, the identity, the entitlement set, the Mac check, the submission and the CDHash, each step, every command with its exit status, and the log |
| `release.log` | the log as it was written: each command, its output and its exit status |
| `mac-check.md` | the Mac check's report it read, when it was given one |
| `app/` | the app as `make-app.sh` made it, signed ad hoc |
| `signing/` | `sign-and-notarize.sh`'s run: the signed and stapled copy, `signing.log`, its `report.md`, and what went to Apple and came back ([the signing proof](proofs/signing.md#how-to-run-it) lists them) |

Send back `report.md` and the line the release prints at its end, which looks like:

```text
release 0.1.0 (build 535) · 1a2b3c4 · macOS 26.1 · Xcode 26.1 · Mac check 25 passed · core: core-allow-jit · herdr-core 0.1.23 · notarized, stapled, Notarized Developer ID, hello answered · sha256 <64 hex> · exit 0
```

Before it names the zip `CC-for-Mac-<version>.zip`, it unpacks it with `ditto -x -k`, as a
person's Mac does, and checks what came out, from the inside out:

- herdr-core, cc-hook and the core each verify (`codesign --verify --strict`), still as they
  were signed, under their own identifiers (`com.commitcycle.mac.herdr-core`,
  `com.commitcycle.mac.hook` and `com.commitcycle.mac.core`), with the Developer ID, a secure
  timestamp and the hardened runtime: herdr-core with no entitlements, cc-hook and the core
  with core.set's;
- cc-hook and the core keep bun's `__BUN` segment (`otool -l`), which a strip takes out;
- herdr-core says it is the version the pins name, cc-hook, given no socket, prints nothing
  and exits 0, and the core answers hello with the release's version;
- then the app: `codesign --verify --strict`, whose seal holds the three, `xcrun stapler
  validate`, `spctl` accepting it from a Notarized Developer ID, and its two version keys.

## The version

There is one source. `CFBundleShortVersionString` is core/package.json's `version`, which
the core also answers hello with, so the core's version and the app's are one. It must be
three numbers, such as `0.1.0`. `CFBundleVersion` is the count of commits at HEAD
(`git rev-list --count HEAD`), which only grows as main does.

`make-app.sh` writes both into the app it makes, with `app/scripts/version.sh`, and
`app/Info.plist`, the template it copies, carries neither. In a shallow clone, or out of
git, `version.sh` says so and writes 0, which no release has, so the Mac check and any other
build still make their app; a release refuses both.

To release a new version, raise core/package.json's `version` in a task, and release once
it is on main. A version is released once: the release refuses one whose zip is already in
`build/release/`, and a build number no greater than an earlier release's there.

## Check the zip on a second Mac

On the second Mac, or in the second macOS user. What only a person at a Mac can see is the
owner's check, and goes in the hand-in as such. [The signing proof's
steps](proofs/signing.md#the-second-mac-by-hand) are the same, with this release's zip.

1. **Get the zip and its SHA-256 through a browser.** One way, from the signing Mac:

   ```bash
   python3 -m http.server 8000 --bind 127.0.0.1 --directory build/release/<version>
   ```

   then, in Safari in the second macOS user, open
   `http://localhost:8000/CC-for-Mac-<version>.zip` and
   `http://localhost:8000/CC-for-Mac-<version>.zip.sha256`. For a second Mac use
   `--bind 0.0.0.0` and `http://<the signing Mac's name>.local:8000/…`. Stop the server with
   Ctrl-C afterwards. AirDrop, `curl` and `gh` do not count: the check is of the app as a
   person downloads it.
2. **The zip is the one released.** With “Open ‘safe’ files after downloading” on, Safari
   unzips it into Downloads and may move the zip itself to the Trash: put it back in
   Downloads, then check it before anything else:

   ```bash
   cd ~/Downloads && shasum -a 256 -c CC-for-Mac-<version>.zip.sha256
   ```

   The pass: `CC-for-Mac-<version>.zip: OK`.
3. **The quarantine flag is there**, or the check proves nothing:
   `xattr -p com.apple.quarantine ~/Downloads/'CC for Mac.app'` prints a line naming Safari.
4. **Open it as a person would**: drag it to Applications in Finder, then double-click it.
   The pass: one prompt only, macOS's standard one for an app downloaded from the internet,
   then Open; the CC mark appears in the menu bar. Any other prompt, or a need for System
   Settings › Privacy & Security › Open Anyway, is a failure: take a screenshot and write
   its words down.
5. **Gatekeeper, the CDHash and the version:**

   ```bash
   spctl -a -vvv -t execute '/Applications/CC for Mac.app'
   codesign --display --verbose=4 '/Applications/CC for Mac.app' 2>&1 | grep -E '^(CDHash|Authority|Timestamp|TeamIdentifier)='
   for name in herdr-core cc-hook cc-core; do codesign --display --verbose=2 "/Applications/CC for Mac.app/Contents/MacOS/$name" 2>&1 | grep -E '^(Identifier|Authority=Developer ID Application|Timestamp)='; done
   plutil -extract CFBundleShortVersionString raw '/Applications/CC for Mac.app/Contents/Info.plist'
   plutil -extract CFBundleVersion raw '/Applications/CC for Mac.app/Contents/Info.plist'
   ```

   The pass: `accepted` and `source=Notarized Developer ID`; the CDHash `report.md` names;
   each of the three executables with its own identifier, the Developer ID and a timestamp;
   the version and the build `report.md` names.
6. **The core inside answers hello** with the same version:

   ```bash
   printf '%s\n' '{"id":1,"method":"hello"}' | '/Applications/CC for Mac.app/Contents/MacOS/cc-core'
   ```

7. **Quit CC for Mac from its menu**; `pgrep -x cc-core` then prints nothing.

## Publish it

`app/scripts/release.sh --publish` puts a release made as above where people install it from
(CC-59): the zip and its SHA-256 on a GitHub release, and a Homebrew cask that downloads it in
a tap. It builds nothing, and runs only when asked: a release alone publishes nothing.

### What the owner decides first

1. **The releases repository**: a public GitHub repository, such as
   `<owner>/cc-for-mac-releases`, whose releases hold the zips. It needs a first commit (a
   README will do). It can be this repository, once it is public: the release's tag then
   marks the commit the release was made from. In a repository of its own, the tag marks its
   default branch.
2. **The tap**: a public GitHub repository named `homebrew-<name>`, such as
   `<owner>/homebrew-tap`, with a first commit. `--tap <owner>/<name>` names it, and people
   install with `brew install --cask <owner>/<name>/cc-for-mac`, which the README's
   [Install](../README.md#install) section then names in place of `<owner>/<tap>`. Its default
   branch must take a push from the account below: a rule that asks for a pull request is
   one `git push --dry-run` cannot see, and it would stop a publish half way, after the
   GitHub release.
3. **gh, signed in on the signing Mac** as an account that may write to both: `brew install
   gh`, then `gh auth login`, then `gh auth setup-git`, so that git pushes to the tap as that
   account too.
4. **A name and an email for git** to commit the cask with: `git config --global user.name`
   and `git config --global user.email`.

Neither repository has a default: `--publish` refuses without both, and assumes no name.

### How to run it

After a release, on the same Mac and in the same clone:

```bash
app/scripts/release.sh --dry-run --publish --releases-repo <owner>/<name> --tap <owner>/<name>   # every command, in order: none runs
app/scripts/release.sh --publish --releases-repo <owner>/<name> --tap <owner>/<name>
```

It publishes the release of the version core/package.json names at HEAD, from
`build/release/<version>/`, in this order:

1. **Every check, and nothing published yet.** The clone has nothing that is not committed;
   gh, git and bun are there; the release's folder holds the zip, its SHA-256 and `report.md`,
   and `tools/release/cask.ts --check` finds them in agreement, of a release that passed every
   step; gh is signed in to github.com; both repositories are public, not archived, have a
   first commit, and gh's account may write to them; the releases repository has no release
   `v<version>`, a draft included; the tap's checkout, `build/tap/<owner>/homebrew-<name>/`,
   which it clones the first time, is of the tap, has nothing that is not committed, is on the
   tap's default branch with no commit its origin lacks, and is brought to its origin; git has
   a name and an email; and `git push --dry-run` finds that git may push to the tap.
2. **The cask**, `Casks/cc-for-mac.rb` in the release's folder, written by
   `tools/release/cask.ts` from that folder alone.
3. **The GitHub release** `v<version>`, with the zip and its SHA-256 (`gh release create`).
4. **The tap**: the cask committed to its checkout as `Casks/cc-for-mac.rb`, and pushed to its
   default branch.

| Exit | What it means | Examples |
|---:|---|---|
| 0 | published | the GitHub release with the zip and its SHA-256, and the cask on the tap's default branch |
| 64 | a refusal: nothing was published | `--publish` without `--releases-repo` or `--tap`, or with a release's own flag; either without `--publish`; a name that is not `<owner>/<name>`, or has the shape of a secret; changes not committed; no release of the version, or one whose zip, SHA-256 and `report.md` disagree; gh not signed in; a repository gh's account cannot see, or that is private, archived, empty or not open to it to write; a release `v<version>` that exists, a draft included; a tap checkout of another repository, with changes, on another branch, or with commits its origin lacks; no name and email for git; a tap git may not push to |
| 3 | blocked, not failed | gh, git or bun missing |
| 1 | a step failed | `gh repo clone` or `git fetch` of the tap; the cask's writing; `gh release create`; the commit or the push to the tap |

It takes names, never a secret, as a release does, and its log leaves out the same shapes:
gh's token and git's email address among them.

### What it writes

Beside the release's own files in `build/release/<version>/`: `Casks/cc-for-mac.rb`;
`publish.md`, what to send back: the result, the GitHub release, the tap's commit, how to
install it, the cask, each step, every command with its exit status, and the log; and
`publish.log`. It keeps the tap's checkout, `build/tap/<owner>/homebrew-<name>/`, for the next
publish. Send back `publish.md`, and the line the publish prints at its end, which looks like:

```text
publish 0.1.0 (build 535) · 1a2b3c4 · github.com/<owner>/<name> · tap <owner>/<name> · published: the GitHub release v0.1.0, and the cask in the tap · sha256 <64 hex> · exit 0
```

A publish of a release made with `--no-mac-check` goes ahead, and says so.

### When it stops half way

Every refusal comes before the GitHub release. Once the release exists, a failure says what
was published, and publishing again refuses, as the release exists:

- **The push to the tap failed.** The cask is committed in the tap's checkout. Once git may
  push to the tap (`gh auth setup-git`), push it as `publish.md` says:
  `git -C build/tap/<owner>/homebrew-<name> push origin HEAD:<branch>`.
- **`gh release create` failed.** Nothing is in the tap. If gh left a draft release, look at
  it (`gh release view v<version> --repo <owner>/<name> --web`), and delete it
  (`gh release delete v<version> --repo <owner>/<name> --cleanup-tag`); then publish again.

### The cask

`tools/release/cask.ts` writes the cask from the release's folder, and refuses a folder whose
zip, SHA-256 and `report.md` disagree. It holds the version, the zip's SHA-256 and its address
on the releases repository; livecheck reading that repository's latest GitHub release;
`auto_updates false`, so that `brew upgrade` brings each release; `depends_on arch: :arm64`
and `macos: :ventura`, macOS 13, `app/Info.plist`'s `LSMinimumSystemVersion`; the app; and a
zap of the app's preferences, its notification ledger, herdr-core's state and data, and its
caches. The zap never touches the Keychain: the README asks a person to unpair every board
and sign out before they uninstall.

It is written for Homebrew 7.0.22, whose `brew style` finds nothing in it, and differs from
the cask CC-59's record describes in two words, which today's Homebrew no longer reads as they
were meant:

- **`depends_on macos: :ventura`, not `">= :ventura"`.** Since Homebrew 6.0 a release's symbol
  means that release or later, and `brew style` flags the string form, which is deprecated.
  Before 6.0 the symbol meant that release alone, so the README asks for Homebrew 6 or later.
- **No `verified:` on the url.** Homebrew 7.0.16 deprecated it and ignores it: a tap's cask
  that carries it warns on every install and upgrade, and fails to load with
  `HOMEBREW_DEVELOPER` set.

### Check it as a person would

In a Mac user that never built the app, with Homebrew 6 or later. What only a person at a Mac
can see is the owner's check.

1. `brew install --cask <owner>/<name>/cc-for-mac`. The pass: Homebrew taps the tap, asks
   once whether to trust the cask, downloads the zip, checks its SHA-256 and puts
   `CC for Mac.app` in `/Applications`; it opens with macOS's one prompt for an app from the
   internet, then the CC mark is in the menu bar.
2. `brew style --cask <owner>/<name>/cc-for-mac` and
   `brew audit --cask --online --strict <owner>/<name>/cc-for-mac` find nothing, and
   `brew livecheck --cask <owner>/<name>/cc-for-mac` names the version published.
3. After unpairing every board and signing out, quit CC for Mac, restart the Mac, and run
   `brew uninstall --zap --cask cc-for-mac`. The pass:
   `find ~/Library \( -name 'com.commitcycle.mac*' -o -name 'CC for Mac*' \) -print` prints
   nothing, and Keychain Access finds no `com.commitcycle.mac.machine-key` or
   `com.commitcycle.mac.session` item.

## What it does not do

- No DMG, and no Sparkle: the app has no update check, and stays off the network (CC-2).
  Updates come through `brew upgrade --cask cc-for-mac`. The plan's item names Sparkle 2: the
  owner decides whether it ever comes.
- No publish without `--publish`: a release writes `build/release/<version>/` and nothing
  else, and a publish goes only where the owner names.
- No new step in `tools/mac-check.sh` or in CI's job: the release reads a Mac check's
  report, and runs none of it.
- It does not choose the core's entitlements. `app/entitlements/core.set` names the one set
  a release signs the core with: `core-allow-jit` until CC-3's run measures the set the core
  needs, and then, in a task, the set the walk chose. A set named `core-risk-*` is refused: a
  risk is written down in the proof and decided in a task, never released by default.

## Tested on Linux

- `app/scripts/release/test.sh` runs releases in checkouts of their own
  (`app/scripts/release/fixture.sh`, with a stand-in herdr-core release and pins that name
  it), on CC-3's stand-ins for codesign, notarytool, stapler, spctl and the rest, and
  `app/scripts/release/standin.sh` for bun (the core, cc-hook and herdr-core's fetch), swift,
  plutil, ditto, shasum, git and every command that could upload, with the scripts in bash 5
  and in bash 3.2 (`RELEASE_TEST_BASH`). It checks the dry run, each prerequisite, each
  refusal, each failure, Ctrl-C, SIGTERM and the terminal closing while the core builds, and
  a full release. Its checks catch planted copies that sign with `--deep`, sign the app before
  the core, drop `--timestamp` or `-o runtime`, strip the core, upload the zip or log a
  secret; that sign herdr-core with entitlements, without `-o runtime` or after the app, or
  strip it; and that sign cc-hook without the core's set, without `--timestamp` or under the
  core's identifier, or strip it (`RELEASE_TEST_PLANT=<kind>` runs the full release on one,
  and the test then fails). And the release's own checks of the zip catch eight copies of
  `sign-and-notarize.sh` whose zip breaks a rule after its own checks passed.
- The same test publishes (CC-59), on stand-ins for gh and git that reach nothing: the GitHub
  release is a file the stand-in gh writes, and the tap a bare repository of the fixture's
  own, which git reaches as `https://github.com/example-owner/homebrew-tap.git`. It checks the
  dry run of a publish, each of its refusals before anything is published, gh missing, a
  publish of the release the full release made and of the recorded one, publishing again, a
  push and a release that fail half way, and that its checks catch planted copies that make
  the release before checking the tap, show gh's token, or go on when git may not push.
- `bun test ./tools/release` checks the version and each refusal, with Mac check reports
  that `tools/mac-check.sh` itself wrote, on its own test's stand-ins, recorded by
  `tools/release/record-fixtures.sh`. Record them again when `tools/mac-check.sh` changes
  its steps or its report: the test fails until they are its steps. It checks the cask
  `tools/release/cask.ts` writes for a release folder recorded from a release on the
  stand-ins, against `tools/release/fixtures/cask/cc-for-mac.rb`, byte for byte, and against
  the rules of `brew style` a text check can apply, each shown to catch a planted mistake; and
  that it refuses a folder whose zip, SHA-256 or `report.md` disagree.

The stand-ins say what Apple's tools answer as they were written to; macOS's own sed, grep
and awk were not part of it. The owner's run is the measurement.
