# Proof: the core signs and notarizes inside the app bundle (CC-3)

**Status: waiting for the owner's run.** Nothing under [Results](#results) has been
measured on a Mac yet. This page says what to measure and how, and
`app/scripts/sign-and-notarize.sh` is the script that does it. Until the owner has
supplied what [the run needs first](#what-the-owner-supplies-first), the task is
blocked, not failed.

## The question

Does the core, a bun-compiled executable, signed with the hardened runtime inside
`CC for Mac.app`, notarize and open on a Mac that never built it? And under how few
entitlements?

Today the app is signed ad hoc (`app/scripts/make-app.sh`), so macOS refuses to open a
download until the owner chooses Open Anyway, and the Keychain asks again for each new
build (README, "Open a build from CI" and "Each new build asks for each key once").
A Developer ID signature, a notarization ticket and a staple are what take both away.

## What the owner supplies first

1. **An Apple Developer Program membership.**
2. **A Developer ID Application certificate, with its private key, in the login keychain
   of the Mac user that signs.** Xcode creates one in Settings › Accounts › (the team) ›
   Manage Certificates › + › Developer ID Application, or developer.apple.com under
   Certificates, Identifiers & Profiles; Apple may ask the team's Account Holder to make
   it. `security find-identity -v -p codesigning` then lists
   `"Developer ID Application: <name> (<team ID>)"`.
3. **A notarytool credential saved in the Keychain**, under a profile name:

   ```bash
   xcrun notarytool store-credentials CC-for-Mac --apple-id <Apple ID> --team-id <team ID>
   ```

   It asks for an app-specific password (account.apple.com › Sign-In and Security ›
   App-Specific Passwords). Never give it `--password` on the command line, where the
   shell's history keeps it. `xcrun notarytool history --keychain-profile CC-for-Mac`
   answering with exit code 0 means the profile works. The script takes the profile's
   name only, `CC-for-Mac` unless told otherwise, and never reads the credential:
   notarytool does, from the Keychain.
4. **A second Mac, or a second macOS user on this Mac, that never built the app**: no
   build of CC for Mac, no copy of it, never ran it. It needs no Xcode.

And on the signing Mac: Apple silicon, Xcode 26 or 27, bun 1.4.4, and the
network, for Apple's timestamp and notary services. Run the script from Terminal in the
logged-in session, not over SSH: the first time codesign uses the key, macOS asks
whether it may; choose Always Allow and type the login password. Over SSH it cannot
ask, and codesign fails (`errSecInternalComponent`).

When one of the first three is missing, the script stops before it signs anything and
says so, `blocked: <what is missing>`, with exit code 3. The fourth it cannot check:
without it, the run can be done and the last criterion cannot.

## The method

- **A copy is signed.** The script copies the app make-app.sh built into its run folder
  and signs the copy. The build stays as it was, signed ad hoc.
- **From the inside out: the core, then the app.** The app's signature records the
  core's (its code directory hash) among the bundle's sealed resources, so the core is
  signed first. Signing the core after the app breaks the app's seal.
- **Never `--deep`.** It signs every nested executable with the options given for the
  outer one, so the core would lose its own identifier and entitlements to the app's.
  The core keeps `com.commitcycle.mac.core`, as make-app.sh already gives it.
- **`--timestamp` and `-o runtime` on both.** Notarization requires a secure timestamp
  and the hardened runtime on every executable. The hardened runtime also ignores
  `DYLD_*` variables, unless the core is given `allow-dyld-environment-variables`.
- **Never strip the core.** bun keeps the program in a section of its own (`__BUN`);
  stripping or patching the binary voids its signature, or loses the program. The
  script records what `otool -l` shows of that section, and the core answering hello is
  what proves the program is still there.
- **The app is signed with no entitlements**; the core with the fewest it starts
  under, found by [the walk](#the-entitlement-walk).
- **The core is started as the app starts it**: `env -i PATH=/usr/bin:/bin HOME=… `,
  and nothing else of the caller's environment (`CoreEnvironment`).
- **Names only.** The script takes the identity's name (or its SHA-1) and the profile's
  name, by argument or `CC_SIGN_IDENTITY` and `CC_NOTARY_PROFILE`, and no password, key
  or token. Its log leaves out the home folder (as `~`) and the shapes of an
  app-specific password, an email address, a machine key or a poll token, and a private
  key's lines; it keeps no listing of the Mac user's identities or of the team's
  submissions.

## How to run it

From a clean clone at the commit to prove, on the signing Mac:

```bash
(cd core && bun install --frozen-lockfile && bun run build:darwin-arm64)
app/scripts/make-app.sh core/dist/cc-core-darwin-arm64
app/scripts/sign-and-notarize.sh --walk   # the walk alone: nothing goes to Apple
app/scripts/sign-and-notarize.sh          # the walk, then sign, notarize, staple, spctl, hello
```

`--walk` is optional: the full run walks first anyway. `--identity <name or SHA-1>` names
the identity when the Mac user holds more than one Developer ID Application identity,
`--profile <name>` a profile not called `CC-for-Mac`, and `--entitlements <set>` signs
with one set and walks none. `--dry-run` prints every command in order and runs
nothing, on any machine. `--prerequisites` checks what only the owner can supply, and the
tools, and signs nothing and needs no app: `app/scripts/release.sh` runs it before it
builds anything ([docs/releasing.md](../releasing.md), CC-53).

Each run writes `build/signing/<short sha>-<UTC time>/`, which git ignores:

| File | What it holds |
|---|---|
| `signing.log` | each command as it ran, its output and its exit status |
| `walk.md` | the entitlement walk, a set a row |
| `report.md` | what to send back: the result, each step, the walk, and what comes next |
| `CC for Mac.app` | the signed copy, stapled once it passed |
| `walk/<set>/` | each signed copy of the core, what it wrote, and macOS's crash report if it crashed |
| `CC-for-Mac-notary.zip`, `notary-submission.json`, `notary-log.json` | what went to Apple, and its answer and log |
| `CC-for-Mac.zip` | the stapled app, for the second Mac: written only when every step passed |

It exits 0 when every step passed (with `--walk`: when the core started under a set);
1 when a step failed, and then the report names the fallbacks to measure next, unless
nothing had been signed yet; 3 when blocked; 64 on a usage error; 130 or 143 on Ctrl-C or
SIGTERM. Send back `report.md` and the line the script prints at its end.

The walk takes a minute or two: each set is signed with a secure timestamp, which asks
Apple's timestamp service. Notarization takes what Apple's queue takes, often minutes;
the script waits up to two hours. It uploads the zipped app, which is mostly the core.

## The exact commands

As the script runs them, in order (`--dry-run` prints them all, with each set of the
walk in full). `<SHA-1>` is the chosen Developer ID Application identity's,
`<run folder>` the run's folder, and `<checkout>` the clone.

**1. What only the owner can supply.** `uname -s` and `uname -m` (Darwin, arm64);
`xcrun --find notarytool`; `xcrun --find stapler`; `security find-identity -v -p
codesigning`, whose listing is not kept; `xcrun notarytool history --keychain-profile
CC-for-Mac`, whose listing is not kept.

**2. The app as make-app.sh built it.**

```bash
codesign --verify --strict --verbose=2 '<checkout>/app/build/CC for Mac.app'
codesign --display --verbose=2 '<checkout>/app/build/CC for Mac.app/Contents/MacOS/cc-core'
file '<checkout>/app/build/CC for Mac.app/Contents/MacOS/cc-core'
otool -l '<checkout>/app/build/CC for Mac.app/Contents/MacOS/cc-core' | grep -i -A 3 __bun
ditto '<checkout>/app/build/CC for Mac.app' '<run folder>/CC for Mac.app'
```

**3. The references: the core as built, with its JIT and without.** The core as built
is signed ad hoc, without the hardened runtime, so JavaScriptCore's JIT is free to run.
`BUN_JSC_useJIT=0` turns it off.

```bash
printf '%s\n' '{"id":1,"method":"hello"}' | env -i PATH=/usr/bin:/bin HOME=~ '<checkout>/app/build/CC for Mac.app/Contents/MacOS/cc-core'
<50000 hello requests, one a line> | env -i PATH=/usr/bin:/bin HOME=~ '<checkout>/app/build/CC for Mac.app/Contents/MacOS/cc-core' | wc -l   # timed
# the same two, with BUN_JSC_useJIT=0 after HOME=~
```

**4. The walk**, for each set in turn ([below](#the-entitlement-walk)), on a fresh copy
that has never run:

```bash
cp '<checkout>/app/build/CC for Mac.app/Contents/MacOS/cc-core' '<run folder>/walk/<set>/cc-core'
plutil -lint '<checkout>/app/entitlements/core-<set>.plist'          # not for none
codesign --force --sign <SHA-1> --identifier com.commitcycle.mac.core --timestamp -o runtime \
  --entitlements '<checkout>/app/entitlements/core-<set>.plist' '<run folder>/walk/<set>/cc-core'   # no --entitlements for none
codesign --display --entitlements - --verbose=2 '<run folder>/walk/<set>/cc-core'
codesign --verify --strict --verbose=2 '<run folder>/walk/<set>/cc-core'
printf '%s\n' '{"id":1,"method":"hello"}' | env -i PATH=/usr/bin:/bin HOME=~ '<run folder>/walk/<set>/cc-core'
<50000 hello requests, one a line> | env -i PATH=/usr/bin:/bin HOME=~ '<run folder>/walk/<set>/cc-core' | wc -l   # timed
```

The display must show `flags=0x10000(runtime)`, `Identifier=com.commitcycle.mac.core`,
`Authority=Developer ID Application: …`, a `Timestamp=` and exactly the set's
entitlements, or the set's row says it was not signed as asked.

**5. Sign the core, then the app.** `<set>` is the first set the core started under.

```bash
plutil -lint '<checkout>/app/entitlements/core-<set>.plist'
codesign --force --sign <SHA-1> --identifier com.commitcycle.mac.core --timestamp -o runtime \
  --entitlements '<checkout>/app/entitlements/core-<set>.plist' '<run folder>/CC for Mac.app/Contents/MacOS/cc-core'
codesign --display --entitlements - --verbose=2 '<run folder>/CC for Mac.app/Contents/MacOS/cc-core'
codesign --force --sign <SHA-1> --timestamp -o runtime '<run folder>/CC for Mac.app'
```

**6. Verify.**

```bash
codesign --verify --strict --verbose=2 '<run folder>/CC for Mac.app'
codesign --verify --strict --verbose=2 '<run folder>/CC for Mac.app/Contents/MacOS/cc-core'
codesign --display --verbose=4 '<run folder>/CC for Mac.app'             # the CDHash the second Mac compares
codesign --display --verbose=2 '<run folder>/CC for Mac.app/Contents/MacOS/cc-core'   # still its own identifier
```

**7. The signed core answers**, before anything goes to Apple: the hello and the 50,000
requests, as in step 3, on `'<run folder>/CC for Mac.app/Contents/MacOS/cc-core'`.

**8. Notarize.**

```bash
ditto -c -k --keepParent '<run folder>/CC for Mac.app' '<run folder>/CC-for-Mac-notary.zip'
xcrun notarytool submit '<run folder>/CC-for-Mac-notary.zip' --keychain-profile CC-for-Mac --wait --timeout 2h --output-format json
xcrun notarytool log <submission id> --keychain-profile CC-for-Mac '<run folder>/notary-log.json'
```

The log is fetched whatever the answer: on a failure it says why, and on an acceptance
it can still warn. A status other than `Accepted` stops the run there.

**9. Staple.**

```bash
xcrun stapler staple '<run folder>/CC for Mac.app'
xcrun stapler validate '<run folder>/CC for Mac.app'
```

**10. Gatekeeper.** It must say `accepted` and `source=Notarized Developer ID`.

```bash
spctl -a -vvv -t execute '<run folder>/CC for Mac.app'
codesign --verify --strict --verbose=2 '<run folder>/CC for Mac.app'
```

**11. The core inside the stapled app answers hello**, as in step 3.

**12. The zip for the second Mac.**

```bash
ditto -c -k --keepParent '<run folder>/CC for Mac.app' '<run folder>/CC-for-Mac.zip'
shasum -a 256 '<run folder>/CC-for-Mac.zip'
```

## The entitlement walk

The sets are in `app/entitlements/`, each a plain property list. A copy of the core is
signed with each in turn, then started: a hello, and 50,000 requests, timed.

| # | Set | `com.apple.security.cs.` keys | Why it would be needed | Tried |
|---:|---|---|---|---|
| 1 | `none` | none | the hardened runtime, nothing granted | always |
| 2 | `allow-jit` | `allow-jit` | JavaScriptCore's JIT writes machine code into memory mapped with `MAP_JIT`, which the hardened runtime allows only with this | always |
| 3 | `allow-jit-unsigned-memory` | 2's, `allow-unsigned-executable-memory` | writable and executable memory mapped without `MAP_JIT` | if 2 did not start the core |
| 4 | `allow-jit-no-page-protection` | 3's, `disable-executable-page-protection` | executable memory protection off altogether, the widest of the three | if 3 did not |
| 5 | `risk-library-validation` | `allow-jit`, `disable-library-validation` | a library neither Apple nor the team signed | if 4 did not |
| 6 | `risk-dyld-environment` | `allow-jit`, `allow-dyld-environment-variables` | `DYLD_*` variables reach the core again | if 5 did not |
| 7 | `risk-bun-docs` | all five | the set bun's own guide recommends | if 6 did not |

**The rule.** Sets 1 and 2 are always tried, the two the criteria name. Each set after
them is tried only while no set before it has started the core, so every row past 2
exists because the row above it failed. The core is signed with the first set it
started under, and no wider one.

**The risks.** `disable-library-validation` and `allow-dyld-environment-variables` stay
out unless the core cannot start without them. If it cannot, they are written down here
as a risk: the first lets the core load a library no one we trust signed, and the
second lets `DYLD_INSERT_LIBRARIES` load code into it, which is what the hardened
runtime otherwise refuses. `allow-unsigned-executable-memory` and
`disable-executable-page-protection` weaken the same protection the JIT entitlement
opens in a controlled way; if the core needs either, write that down too.

**What bun recommends.** bun 1.4.4's guide to signing a compiled executable
(`docs/bundler/executables.mdx`, "Code signing on macOS", shipped in the `bun-types`
package) recommends all five entitlements at once, and `codesign --deep`, without
`--timestamp` or `-o runtime`. Without the hardened runtime those entitlements do
nothing, and without the two flags Apple does not notarize. That is set 7, tried last.

**Before trusting the next set, read the failure.** Each failed row keeps what the core
wrote on stderr in `walk/<set>/hello.err`, and macOS's crash report, when one was
written, in `walk/<set>/`. The ladder assumes what each failure needs; the record says
whether it was right. For example, a crash in the JIT or in executable memory
(`EXC_BAD_ACCESS` with the `CODESIGNING` namespace, or a JavaScriptCore assertion about
executable memory) is what sets 2 to 4 answer; a dyld message that a library is "not
valid for use in process" is what set 5 answers. A failure that names something else is
not answered by the next set: write it down, add `app/entitlements/core-<name>.plist`
with what it names, and run `sign-and-notarize.sh --entitlements <name>`.

**The JIT column.** Under `none`, JavaScriptCore may crash, or may run without its JIT.
The walk cannot see the JIT, so it times the 50,000 requests and compares the time with
two references taken in step 3: the core as built, with its JIT, and with
`BUN_JSC_useJIT=0`. The column says which the time is nearer, on a log scale. It is a
guess from the time. If `none` starts nearer the JIT-off reference, the fewest
entitlements cost speed: the script still signs with `none`, by its rule, and the
reviewer weighs the two times in `walk.md`; `--entitlements allow-jit` signs with the
other.

Measured on Linux in this task, not on a Mac (bun 1.4.4, `core/dist/cc-core` for
linux-x64): the compiled core answered 50,000 hello requests in 0.32 s and 0.30 s with
its JIT, and in 0.79 s and 0.74 s with `BUN_JSC_useJIT=0`. A probe compiled the same
way showed the variable reaching JavaScriptCore inside a compiled executable:
`numberOfDFGCompiles` from `bun:jsc` read 1 with the JIT and 1,000,000 with
`BUN_JSC_useJIT=0`, JavaScriptCore's answer when its optimizing JIT cannot run. That is
what makes the JIT-off reference a reference. It says nothing about what macOS's
hardened runtime does.

**A note on the environment.** `BUN_JSC_*` is a third family of variables, beside
`BUN_BE_BUN` and `BUN_OPTIONS`, that changes what the core does under its own signature,
and the hardened runtime stops none of them. `CoreEnvironment` already keeps all three
out: the core gets a fixed `PATH`, `HOME`, `TMPDIR` and the locale, and nothing else.

## The second Mac, by hand

On the second Mac, or in the second macOS user. What only a person at a Mac can see is
the owner's check, and goes in the hand-in as such.

1. **Get the zip through a browser.** Put `CC-for-Mac.zip` from the run's folder where a
   browser can download it. One way, from the signing Mac:

   ```bash
   python3 -m http.server 8000 --bind 127.0.0.1 --directory '<run folder>'
   ```

   then, in Safari in the second macOS user, open `http://localhost:8000/CC-for-Mac.zip`.
   For a second Mac on the same network use `--bind 0.0.0.0` and
   `http://<the signing Mac's name>.local:8000/CC-for-Mac.zip`, and allow python3 to
   accept incoming connections if macOS asks. Stop the server with Ctrl-C afterwards.
   AirDrop, `curl` and `gh` do not count: `curl` and `gh` set no quarantine flag, and the
   check is of the app as a person downloads it.
2. **Check the quarantine flag is there** before the first open, or the check proves
   nothing. Safari unzips it into Downloads when "Open “safe” files after downloading"
   is on, as it is unless someone turned it off; otherwise double-click the zip in
   Finder:

   ```bash
   xattr -p com.apple.quarantine ~/Downloads/'CC for Mac.app'
   ```

   It prints a line naming Safari. Never remove it.
3. **Open it as a person would**: drag it to Applications in Finder, then double-click
   it. The pass: one prompt only, macOS's standard one for an app downloaded from the
   internet ("“CC for Mac” is an app downloaded from the Internet. Are you sure you want to
   open it?", whose wording varies a little between versions), then Open; the CC mark
   appears in the menu bar and the onboarding opens, as no board is paired. A failure:
   "Apple could not verify…", "cannot be opened because Apple cannot check it for
   malicious software", "is damaged and can't be opened", any need for System Settings ›
   Privacy & Security › Open Anyway, or a second prompt about `cc-core`. Take a screenshot
   of each prompt and write its words down.
4. **Gatekeeper's answer:**

   ```bash
   spctl -a -vvv -t execute '/Applications/CC for Mac.app'
   ```

   The pass: `accepted`, `source=Notarized Developer ID` and
   `origin=Developer ID Application: … (<team ID>)`.
5. **The same app as the signing Mac's**: the CDHash equals the one in `report.md`.

   ```bash
   codesign --display --verbose=4 '/Applications/CC for Mac.app' 2>&1 | grep -E '^(CDHash|Authority|Timestamp|TeamIdentifier)='
   ```

6. **The core inside answers hello.** The app asked it at launch and logged its answer;
   reading the unified log takes an Administrator:

   ```bash
   log show --last 10m --style compact --predicate 'subsystem == "com.commitcycle.mac"' | grep 'core answered'
   ```

   The pass: `core answered: cc-core 0.1.0, protocol 1`. And directly:

   ```bash
   printf '%s\n' '{"id":1,"method":"hello"}' | '/Applications/CC for Mac.app/Contents/MacOS/cc-core'
   ```

   The pass: `{"id":1,"result":{"name":"cc-core","version":"0.1.0","protocol":1}}`. If
   macOS refuses to run the core directly from Terminal while the app ran it, write that
   down: the app's log line is the criterion, the direct run is a second look.
7. **Quit CC for Mac from its menu**, and check its core went with it: `pgrep -x cc-core`
   prints nothing.
8. **Optional: the staple at work.** In a macOS user that has not opened this build,
   download it the same way, turn the network off, and open it. A stapled ticket lets
   Gatekeeper accept it offline. Record this apart from the criteria.

## If it fails: the fallbacks

The report names all three, in this order, on any failure after signing began. Which to
measure first depends on where it failed:

1. **bun's AOT build without a JIT**, when the core starts under no set, or only under a
   set the owner will not accept, or the JIT under the hardened runtime is the trouble.
   bun's ahead-of-time step is `bun build --compile --bytecode`, which moves parsing to
   the build; JavaScriptCore's JIT is turned off with `BUN_JSC_useJIT=0`, set by
   `CoreEnvironment` as a fixed value, never inherited. Signed with no entitlements.
   Measure: the walk with `none`, the time against the references, and the core's tests
   against it (`CC_CORE_BIN=… bun test`).
2. **A Node single executable application**, when signing or notarization refuses the
   bun executable itself: `codesign --verify --strict` fails on the core, or the notary
   log names the core's binary. The same core on Node, injected into a copy of the
   `node` binary and signed the same way, through the same walk: V8 has a JIT too.
3. **The board client written in Swift**, when both fail. No second executable to sign;
   the cost is a rule this repository keeps, that the app reaches CC only through its
   core (`tools/guards/no-network-in-app` fails on `URLSession` in `app/Sources`). That
   is a decision for a task, not a fallback to take quietly.

A failure before anything was signed (the build does not verify, or the core does not
answer as built) names no fallback: the build is fixed first.

## Results

**Waiting for the owner's run.** Nothing in this section has been measured on a Mac.
Each part is filled from the run's folder, and each line says where it came from.

### What the owner supplied

| Prerequisite | State |
|---|---|
| Apple Developer Program membership | not yet confirmed |
| Developer ID Application certificate in the signing Mac's Keychain | not yet confirmed |
| notarytool profile (`CC-for-Mac`, or another name) | not yet confirmed |
| A second Mac, or a macOS user, that never built the app | not yet confirmed |

### Checked on Linux, in this task

- `shellcheck app/scripts/sign-and-notarize.sh app/scripts/signing/*.sh`: no finding.
- `app/scripts/sign-and-notarize.sh --dry-run`, with no Mac command on the machine:
  exit 0, every command in the order above.
- `app/scripts/signing/test.sh`: every check passed, against stand-ins for Apple's
  tools written for it, with the script in bash 5.2 and again in GNU bash 3.2.57
  (`SIGN_TEST_BASH`), the version macOS runs it in; macOS's own sed, grep and awk were not
  part of it. It also failed, as it should, on copies of the script that
  signed with `--deep`, signed the app before its core, dropped `--timestamp` or
  `-o runtime`, dropped the core's identifier, or wrote its environment into the log.
- The bun measurements under [the JIT column](#the-entitlement-walk).

### The walk

Not run. `walk.md` from the run goes here.

### Signing, notarization, staple, Gatekeeper

Not run. Steps 5 to 12 of `signing.log` go here, with the submission id, the status,
the notary log's `issues`, the `spctl` lines and the app's CDHash.

### The second Mac

Not run: the owner's check. The prompt's words and screenshot, the quarantine line, the
`spctl` lines, the CDHash, the log line and the hello answer go here.

### The verdict

Not reached. It will be one of: proven, with the set the core needs; proven, with a
risk written down; or failed, at a named step, with the fallback to measure next.

## What this does not prove

- The Linux test proves the script's order, flags, exits, walk and redaction against
  stand-ins written for it, not what codesign, notarytool, stapler and spctl answer. A
  stand-in that disagrees with Apple's tools is possible; the owner's run is the
  measurement.
- The JIT column is a guess from the time, not a reading of the JIT.
- One signing Mac, with the macOS and Xcode its report records, and one bun (1.4.4).
  A newer bun can change what the core needs.
- No release pipeline, DMG or Sparkle (Phase 6), and no CI: the zip is for this check.
  `tools/mac-check.sh` does not run the signing: a step there needs a step in CI's job
  (`tools/mac-check/drift.test.ts`), and CC-3 changes no CI.
- Whether the Keychain stops asking for each key with each new build once the app is
  signed with a Developer ID is not measured here.
