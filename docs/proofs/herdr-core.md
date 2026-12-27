# Proof: herdr-core keeps a session alive, and the app has no path that types into it (CC-8)

**Status: prepared, not yet run on the Mac.** The scripts, the guard and what source and
schema could settle are done. Survival, reattach time and screen match wait for the owner's
run of `tools/herdr-proof` (see [Running it](#running-it-on-the-mac)). No number in this
document is a measurement on the Mac. Every number from this task's own Linux runs is marked
as one.

The question has two parts.

1. Can herdr-core (hc 0.1.23) host a session that the app attaches to through the terminal
   proof's harness? Does that session survive the window closing, the app quitting or
   crashing, a logout and a reboot?
2. Can the app be built with no path that sends input to a session, other than the person's
   own keystrokes in its terminal view?

herdr-core runs as its own background core in the app's own `HC_SESSION`, never as a child
of the app.

## Method and thresholds

These were written before any run.

- **Threshold: every reattach draws its screen in under 1 second.** This means every sample,
  not only the median. Each case and renderer is reattached 5 times (`--samples`). A case
  meets the threshold only if all 5 come in under 1000 ms.
- **Reattach time** is measured from just before the harness starts until the harness's
  first full frame:
  - The proof reads the monotonic clocks, then starts the harness on `hc attach`.
  - The harness writes `CLOCK_UPTIME_RAW` in nanoseconds to its ready file when it draws the
    first frame after the program's first output.
  - The proof also records when it saw the ready file appear, polling every 2 ms, as a bound.
  - The harness's own cost is recorded beside it: the same harness drawing the same screen
    from `cat`. Its median is the baseline, and it is not subtracted.
- **Survival** is judged by process id together with start time, as `ps` reads them. A reused
  id after a reboot therefore does not count as the same process. Both the session's program
  and the core are checked:
  - after a window close or an app quit, 1 or 2 seconds after the event;
  - after a logout or a reboot, before any hc call, because the first hc call of a new login
    repairs or starts the core.
- **Screen match** compares the harness's dump before the event with its dump at the first
  reattach after it:
  - The text of every row is compared, ignoring trailing spaces and empty rows at the bottom.
  - The cursor position is compared too.
  - Each reattached dump is also compared with `hc read`, the core's own text of the screen.
    So a harness frame taken before the whole paint was parsed shows up as a difference, and
    is not mistaken for the screen. A filler the view writes after a wide character is the
    one difference allowed, and the report says when it was.
- **Both renderers.** Each case runs once with a replay of Claude Code's fullscreen renderer
  and once with a replay of the classic one (`CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1`).
  - The replays are drawn from scratch by `tools/herdr-proof/lib/replays.ts`, because no agent
    may run inside a proof session.
  - **fullscreen** works on the alternate screen:
    - the alternate screen (1049), with synchronized output (2026);
    - absolute cursor moves that repaint a header, a transcript, a spinner, an input box and a
      status line in place;
    - truecolor, box drawing, CJK and emoji;
    - bracketed paste, focus and mouse modes switched on.
  - **classic** works on the main screen:
    - a transcript written there, scrolling into history;
    - a live area of six lines under it, redrawn with relative moves (`CSI 5A`, `CSI J`).
  - They model each renderer's patterns, not its exact bytes. A real recording would be a
    better replay, and the owner can supply one later.
- **The scratch core.** Each case runs in a core of its own, and every one of them is stopped
  and removed afterwards. Never the person's default core or a personal one.
  - `HC_SESSION=cc-for-mac`, the app's own name, set with `--session`.
  - `XDG_STATE_HOME`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME` and `HOME` under the run directory.
  - `XDG_RUNTIME_DIR` is a short `/tmp/ccp-*`, because the socket path is limited to 103 bytes
    on macOS.
  - The environment is built rather than inherited, so no `HC_*` of the person's reaches hc.
  - `config.toml` sets `notes = false`, `shell = ["/bin/sh"]`, `headless = "120x40"` and
    `restore_screen = true`.
  - Sessions are started with `--bg --keep --no-parent --cwd <scratch home> --` and an
    absolute program, so a template is impossible. The proof then checks that `template` is
    null and that `argv` is what it asked for.
  - The proof calls only `run`, `get`, `read`, `ls`, `kill`, `rm`, `server start|status|stop`
    and `schema`. `lib/hc.ts` refuses anything else, and its tests say so.
- **The harness** is the terminal proof's (CC-4), used only through its interface:
  `term-harness attach --command … --dump-screen … --ready-file … --cols 120 --rows 40`. The
  proof builds it from `tools/term-harness` with `swift build -c release`. It needs macOS 14 or
  later.
- **How the proof attaches.** The command the harness runs is
  `env -i <scratch environment> /bin/sh -c 'sleep 86399 | exec hc attach --observe <session>'`.
  - The attach is an observer: hc drops anything a viewer types (`viewers.rs`), and the core's
    first paint is the same for observers and typing viewers (`first_paint`). Only the resize
    differs, and the harness is opened at the session's own size.
  - Its input is a pipe. In a terminal, `hc attach` first writes colour, cell-size and DA1
    queries, and waits up to 500 ms for the answer (`attach.rs`, `ASK_DISPLAY`). The harness
    dumps the first frame after the program's first output, so that frame would show those
    invisible queries, timed before the screen arrives.
  - From a pipe, `hc attach` asks nothing, and its first output is the core's paint, as an app
    speaking `terminal.attach` itself would get it.

## Running it on the Mac

The owner runs these steps from a clean clone with CC-4 and CC-8 merged, in the Mac user used
for the Mac check, and leaves the Mac alone while each step runs.

What must be installed first:

- macOS 14 or later on Apple silicon;
- Xcode 26 or 27, to build the harness;
- bun 1.4.4.

The proof also needs a network to `releases.herdr.dev`, unless it is given `--archive <the
macOS tarball>`. No Herdr app and no hc of the person's are needed, and none is touched.

1. `bun tools/herdr-proof/proof.ts run`
   - It builds the harness. The first build takes a few minutes.
   - It downloads hc 0.1.23 for macOS on Apple silicon and checks:
     - the archive's and the executable's SHA-256 against `tools/herdr-proof/pins.json`;
     - `hc --version`;
     - that `hc --licenses` prints the shipped THIRD-PARTY-NOTICES byte for byte;
     - with `codesign`, that Herdr's Developer ID (team 2W9652Q7QR, `dev.herdr.core`) signed it;
     - the release manifest's checksum.
   - It then runs the baseline, the window, quit and kill -9 cases, the protocol checks and the
     reach probe: about two minutes after the build.
   - It writes `build/herdr-proof/<short sha>-<UTC time>/`, with `report.md`, `results.json`,
     `logs/`, one folder per case and renderer, `reach/` and `replay/`. The `logs/` folder
     holds every hc call, each scratch core's log and `hc schema --json`. Each case and
     renderer folder holds every dump, ready file and harness log, and `history.txt` for the
     window case.
   - hc is cached in `build/herdr-proof/cache/`.
   - It ends with one summary line. It exits 0 when every case ran, 1 when one failed to run,
     and 2 when it could not start.
2. `bun tools/herdr-proof/proof.ts prepare logout <run dir>` (about 15 seconds).
   - Then the owner does by hand: Apple menu, Log Out, and log back in to the same user.
   - Then `bun tools/herdr-proof/proof.ts resume <run dir>` (about 30 seconds).
3. `bun tools/herdr-proof/proof.ts prepare reboot <run dir>`.
   - Then the owner does by hand: Apple menu, Restart, and log in to the same user.
   - Then `bun tools/herdr-proof/proof.ts resume <run dir>`.
4. Send back `report.md` and its last line, and the screens when asked.

The harness opens a window for every attach: about 48 in step 1, and 12 in each resume. They
open and close by themselves. Nothing needs typing, and nothing should be typed into them.

If anything goes wrong between a prepare and its resume,
`bun tools/herdr-proof/proof.ts clean <run dir>` stops that case's scratch core and removes
it. `bun tools/herdr-proof/proof.ts report <run dir>` writes the report again from
`results.json`.

## Criterion 1: the five cases

Every row below waits for the owner's run.

| Case | Renderer | Session's process survives | Reattach, slowest of 5 (under 1 s?) | Screen matches the one before |
| --- | --- | --- | --- | --- |
| Harness window closed | fullscreen | waiting | waiting | waiting |
| Harness window closed | classic | waiting | waiting | waiting |
| App quit | fullscreen | waiting | waiting | waiting |
| App quit | classic | waiting | waiting | waiting |
| App killed with kill -9 | fullscreen | waiting | waiting | waiting |
| App killed with kill -9 | classic | waiting | waiting | waiting |
| Logout | fullscreen | waiting | waiting | waiting |
| Logout | classic | waiting | waiting | waiting |
| Reboot | fullscreen | waiting | waiting | waiting |
| Reboot | classic | waiting | waiting | waiting |

What each case does:

- **Harness window closed.** The proof starts the core and the session, then attaches. It
  ends the harness with SIGTERM: the harness passes it to the program it runs, and its
  window closes, with `hc attach` in it. Then it reattaches.
- **App quit.** The harness runs `app-stand-in.sh` in place of the app: it starts the core,
  starts the session, waits for it to draw, and execs the attach. That models an app that
  starts the core, because the core's parentage is then the app's. The harness is ended with
  SIGTERM, and a new harness reattaches, as the app opened again would.
- **App killed with kill -9.** As the quit case, but the harness and the app's own `hc attach`
  are killed with SIGKILL at once.
- **Logout and reboot.** `prepare` starts two sessions, records their screens through the
  harness, and records their process identities, the core's and the boot time. The owner
  logs out, or restarts. `resume` looks with `ps` first, then says hello to the old socket if
  it is there, then starts the core. It waits up to 15 seconds for each kept session to have
  a process, then reattaches.

What source says to expect. These are expectations, not results.

- **The window, the app quit, the app killed.** The core and the session should outlive all
  three:
  - On macOS the core starts through a one-shot launchd job in `gui/<uid>`. In the words of
    `platform/macos_launchd.rs`: "A one-shot launchd job gives the core its own coalition.
    setsid alone leaves it in the app's coalition, which macOS can kill when the app quits."
  - Terminals are owned by holder processes, not by the client that attached.
- **Logout.** The changelog for 0.1.20 says terminals from before a logout keep running, and
  `macos_shutdown.rs` stands down for a plain logout. After the new login, the first client
  repairs the core (`macos_session.rs`).
- **Reboot.** No process survives a reboot. A kept session comes back when the core starts
  again:
  - Its program comes back only if it told the terminal how, with OSC 7577. A replay does
    not, so it comes back as a plain shell.
  - With `restore_screen = true`, its last screen shows above that shell.
  - So the reboot rows are expected to read: process gone, screen different. The proof
    records whether that is so.

On Linux, as root, with the stand-in harness, the scripts produced the following. These are
tests of the scripts, not results:

- All five cases ran.
- Every reattach drew in 28 to 40 ms, against a baseline of 29 to 30 ms for the harness
  itself.
- The screens matched before and after for the window, quit, kill -9 and logout cases. The
  logout was resumed without logging out.
- For the reboot, played by killing the scratch core's processes and emptying its runtime
  directory, both sessions came back as `/bin/sh` with a different screen.

### What a reattach does not replay

The core's paint holds the following (`viewers.rs` `first_paint`, `ghostty-vt` `paint`):

- the screen as it is;
- the lines of history asked for, from the main screen only;
- the terminal's modes;
- the latest status and title.

It does not replay the bytes that arrived while nothing was attached. What that loses:

- **Anything drawn and then drawn over.** Spinner frames, progress, a line rewritten in
  place, and a dialog that opened and closed are gone. This is most of what the fullscreen
  renderer draws.
- **The alternate screen's past.** History is kept for the main screen only. A fullscreen
  transcript that scrolled while detached is lost beyond what is on screen. In the window
  case, the proof plays 45 marked transcript lines while detached:
  - Expected for fullscreen: 26 on the screen, 19 nowhere.
  - Expected for classic: 34 on the screen and 11 in the history `hc read --lines` gives.
  - On Linux, with the stand-in, the run found exactly that.
- **Events that leave no cell behind.** These include:
  - the bell;
  - notifications (OSC 9, OSC 777);
  - clipboard writes (OSC 52);
  - every title but the last.
- **History beyond what is asked for, and beyond `history_mb`** (5 MB a terminal by default).

Missed output is therefore a reason for the app to show a session's status and notifications
from the core's own records, not from the terminal view.

## Criterion 2: no path that types into a session

`tools/guards/no-typing` reads every source under `app/` and `core/`, except build output.
It fails on any of the following:

- **herdr-core's input methods**, from `hc schema` of the pinned version (all 36 methods are
  in `herdr-core-0.1.23.tsv`, each with what it does):
  - `terminal.send`, `terminal.keys`, `terminal.interrupt` and `machine.exec`;
  - `terminal.run` when its program could be a template: an argv whose first word is not an
    absolute path, or no readable argv;
  - `hello` with `core` or `calls_you`;
  - `terminal.attach` without `observe: true`.
- **Their hc subcommands**: `send`, `keys`, `interrupt`, `exec`, `run` without an absolute
  program, and `attach` without `--observe`. These are found in shell, and in argument
  arrays of a file that names hc.
- **The Herdr app's** `terminal.paste` and `terminal.send_key`.
- **macOS input injection**:
  - `CGEventPost` and its kin;
  - `NSAppleScript`, `OSAScript` and `NSUserAppleScriptTask`;
  - AppleScript files;
  - `osascript`, `System Events` keystrokes;
  - `TIOCSTI`;
  - tmux `send-keys` and `paste-buffer`, and screen `-X stuff`.
- **Input frames outside the terminal view**: `automatic_input`. Inside the view, synthesized
  key events are refused instead.

The terminal view is named in `guard.conf` as `app/Sources/CCTerminal/`. That module does not
exist yet. Until it does, no source may send input frames, and the task that writes it names
it there.

- **The planted fixture.** `test.sh` plants one call of each of 25 kinds, each alone in a copy
  of a clean fixture. It expects each to fail with its own rule, and only in the planted file.
  It also checks that:
  - all 25 kinds planted together each fail;
  - each input method in the table has a fixture;
  - the clean fixture of near-misses passes;
  - `schema-check.sh` fails on a schema with a method more, a method less, or another version.
- **Wiring.** It runs beside the other guards in CI's guards job, and in the checks before a
  hand-in in AGENTS.md.
- **The one allowance** is `osascript` in `app/scripts/`. The Mac check's smoke scripts click
  CC's own menu there. They are not in the app and reach no session.
- **What it cannot see.** It reads text. Code that builds a method name at run time, or loads
  it from a file, passes it. So does input sent from a process the app starts that is not in
  `app/` or `core/`. It is a tripwire for the ordinary ways, not a proof that no way exists.
  The proof that no way exists is architectural; see criterion 3.

**Since CC-61**, the terminal view exists, and the guard reads it as follows:

- **The view** runs the attach the core names for a session's terminal, in SwiftTerm, and
  passes on only what SwiftTerm hands it for the person. Inside it, the guard also refuses any
  byte the person did not type:
  - a `send` other than the one pass-through of SwiftTerm's callback,
    `func send(source: TerminalView, data: ArraySlice<UInt8>) { process.send(data: data) }`;
  - a `feed` other than the one that passes the attach's output to the screen;
  - SwiftTerm's other ways to send, a paste, `insertText` or `doCommand` of the view's own,
    and a write to a descriptor;
  - SwiftTerm's `LocalProcessTerminalView`, the pasteboard, and any answer to a session's
    clipboard read but `nil`: herdr-core 0.1.23 hands the viewer that types a session's OSC 52
    read and sends the session the viewer's answer;
  - a program of the view's own, or one it names itself.
- **The hc subcommand** `attach` without `--observe` is now its own rule, `hc-attach`. It is
  allowed in the view, and in the core's three files that name the attach the view runs:
  `core/src/sessions/attach.ts`, its example answer and its test.
- **CC's own method** `terminal.attach` (the app asks its core which attach to run) carries no
  input frame. `guard.conf` lists, in `cc-method` lines, the files that may name it; in them a
  `terminal.attach` written with herdr-core's params is still herdr-core's.
- **The planted fixture** has 39 kinds, and the clean fixture holds the view's host in the
  shape the view has.

**What the attach sets on the viewer's terminal** (hc 0.1.23 on Linux, CC-61's phase 2): as it
attaches it asks for the colours (OSC 10, 11 and 12), the cell size (CSI 16t) and the device
attributes, sets focus reports (1004), and sets the session's own modes on the viewer: the
alternate screen (1049, 1047, 47), the mouse modes (9, 1000 to 1006, 1015, 1016), bracketed
paste (2004), the cursor keys (1), the keypad (66) and the kitty keyboard flags. It leaves
alternate scroll (1007) alone, which SwiftTerm 1.99.6 has on from the start: on an alternate
screen SwiftTerm sends an arrow key for each line the wheel turns, even with mouse reports
off. So the view keeps the wheel over a fullscreen program's screen from SwiftTerm, and the
wheel scrolls only the terminal's own lines.

## Criterion 3: reach from other processes

**Yes, both can reach the core and send input to another session, and no setting stops it.**

- **Established on Linux** (hc 0.1.23, linux-x86_64, in a scratch core holding two of this
  task's own shells):
  - A program inside session `a` found `HC_TERMINAL_SOCKET` in its environment, with
    `HC_SESSION` and `HC_TERMINAL_ID`.
  - It ran `hc send b "echo reached-from-a"`, and session `b`'s shell ran the line.
  - A separate process with nothing but `HC_SOCKET` listed the sessions.
  - Hello over the raw socket listed `terminal.send` among the methods, with no password.
- **The Mac run records the same reach without sending.** A session runs `reach.sh`, which
  lists the sessions from inside. A separate process lists them with only the socket's path.
  The proof says hello and records which input methods are offered, and the socket's modes.
- **Source and documentation agree.**
  - `docs/security.md` at the tag: "There is no separate API password or per-client permission
    check. Other programs running as your account are part of the trust boundary." Sessions
    "are not security boundaries: another process under the same account can select the same
    session."
  - "A status of blocked can prevent a normal send, but it is not an access boundary against
    another client."
  - `api/run.rs` `terminal_env` puts `HC_TERMINAL_ID`, `HC_TERMINAL_SOCKET` and `HC_SCOPE`
    into every terminal's environment after the caller's own overrides, so a `terminal.run`
    `env` cannot take them out.
- **What protects.** The socket's directory is 0700, which keeps other users out, and nothing
  else does.
- **No setting stops it.** No setting in `config.toml` turns off send, keys, interrupt or exec:
  - `notes = false` only stops hc's own notes;
  - `HC_SESSION` selects a core, it does not guard one;
  - a custom `socket` path is still the user's own.

**What that means for the plan's rule that no agent drives another agent's work.**

- With herdr-core as the host, the rule cannot be enforced; it can only be kept.
  - Any agent in any session can type into every other session of the same core. It can also
    reach every other core of the same user whose socket path it can guess, and the path is
    predictable from the session name.
  - It needs no permission the person would see.
- The app can keep its own side: the guard above, observers only outside the view, `notes =
  false`, no templates. But it cannot stop a program in a session from doing what the app
  will not do.
- The rule becomes a policy the app states and the agents are told, with herdr-core inside
  the trust boundary of every program the person runs. It is not a property of the app.
- Making it a property needs a session host whose socket answers only the app. That means a
  host checked against the app's code signature, which herdr-core is not.

## Criterion 4: license and version: go or no-go

**Version.**

- herdr-core 0.1.23, tag `v0.1.23`, commit `d21484342a1431b018f41e753b328ad049983649`
  (2026-12-01).
- JSON-RPC over a Unix socket, protocol generation 1, marked "preview".
- Pinned in `tools/herdr-proof/pins.json`.

**License: Apache-2.0.**

- The LICENSE in the release equals the repository's.
- There is no NOTICE file.
- `deny.toml` allows only permissive licenses.
- `hc --licenses` prints THIRD-PARTY-NOTICES byte for byte. It has 68 sections, among them
  Ghostty's libghostty-vt (MIT), simdutf, Highway, Wuffs, Zig's compiler_rt, musl, Rust's
  standard library and the crates. None is GPL, LGPL or MPL.

| Part | Finding | Verdict |
| --- | --- | --- |
| Attribution | Ship `LICENSE` and `THIRD-PARTY-NOTICES` beside hc in the app, and show `hc --licenses` from the app's About or licenses screen. Apache-2.0 asks no more without a NOTICE file. | Go |
| No Herdr marks | Ship the bare `herdr-core` executable, never `Herdr Core.app`. **But the bare executable embeds an Info.plist** (`build.rs`, `distribution/macos-Info.plist`, in `__TEXT,__info_plist`) with `CFBundleName` "Herdr Core", identifier `dev.herdr.core`, and privacy strings like "Programs running in Herdr terminals can use the camera at your request." If hc is the process macOS asks about, the person reads "Herdr" in a system prompt the app caused. Changing them means building hc from source at the pinned commit with the app's own plist, which Apache-2.0 allows with a notice of the change. | Owner's decision: accept the strings, or build from source |
| Distribution: pinned and re-signed | The app ships the pinned hc, re-signed with the app's Developer ID and identifier, under the hardened runtime. Re-signing changes nothing hc needs to run: it checks Herdr's team only when installing or updating a bundle (`macos_bundle.rs` `verify`), and the app never asks it to. **Choose the entitlements.** Herdr signs hc with `allow-dyld-environment-variables`, `automation.apple-events`, camera, microphone, contacts, calendars and photos. The app should drop all of them. `allow-dyld-environment-variables` lets `DYLD_*` run code under the app's signature, the same hole as `BUN_OPTIONS`. `automation.apple-events` would let any program in a session drive other apps, keystrokes included, once the person allows it. Dropping the rest means programs in sessions cannot ask for those devices. | Go, with those entitlements dropped; the owner's check on the Mac that a re-signed hc starts its core and sessions |
| Distribution: never self-updated | hc never checks for updates on its own ("Only when asked: hc never checks for updates on its own", `cli.rs`). It updates only on `hc update` or `hc machine update`: commands, not API methods, that the app never runs and the proof refuses. `needs_bundle_update` prints a one-time "run hc update" notice only for an hc signed by Herdr under the home folder, so a re-signed one stays silent. | Go |
| Distribution: the person's own hc | The fallback: hc found on the machine at 0.1.23 or later, checked at hello. It runs under Herdr's signature and the person's config home. Templates and notes then follow that config, not the app's, so this is the weaker choice. | Possible, not recommended |
| The protocol | The app says hello with `generation: 1` and checks `version`, `generation` and `methods`. A core of another generation refuses: hello answers `unsupported_generation`, and the Mac run records that refusal. `tools/guards/no-typing/schema-check.sh` fails when a new schema adds or drops a method, so a new version cannot be pinned without reading its methods. | Go |
| The app's own `HC_SESSION` | The app runs its own core: `HC_SESSION=cc-for-mac` with the app's own `XDG_CONFIG_HOME`, so that `notes = false` holds and no template of the person's applies. The core takes its environment from a login shell it runs (`unix_login.rs`): with the app's environment, that is `$SHELL -l`. So `CoreEnvironment` should pass hc a fixed `SHELL`, `HOME` and the `XDG_*` paths, and nothing else, as the proof does. Sessions inherit the core's `XDG_CONFIG_HOME`; the app sets it back per session with `terminal.run`'s `env`. A session cannot use the app's session as a boundary (criterion 3). | Go |

**Verdict: no verdict yet.**

- **Provisional go** on license, attribution, protocol, version pinning and the app's own
  session.
- **Distribution** is a go once the owner's Mac shows a re-signed hc running.
- **Waiting for the owner's run:** survival and reattach.
- **The Herdr strings** are the owner's decision.
- **Criterion 3 does not block hosting**, but it settles that the rule against agents driving
  each other is policy, not enforcement.

**On a no-go, the fallback** is chosen by what failed:

- **A session host the app owns** is the only one that also makes criterion 3 enforceable:
  its socket answers the app's signature alone.
- **Claude Code's background sessions** leave hosting to Claude Code. The app would show them
  and never type into them.
- **tmux** survives the app and a logout like hc does, but has `send-keys` for every process
  of the user, and no protocol to pin.

## Results

**Waiting for the owner's run.** When `report.md` comes back, its table replaces the one under
criterion 1, and the verdict above is settled from it.

## Established here, from source and schema

| What | Read from |
| --- | --- |
| The tag `v0.1.23` is commit `d21484342a1431b018f41e753b328ad049983649` | github.com/herdrdev/herdr-core, read 2026-12-25 |
| SHA-256 of the release archives: macos-aarch64 `42627cb9328d181b80aaa82f64e4f404fd7df12f9f8c723269d7208d5ea76d09`, linux-x86_64 `c2779a183d8dae5183e08a3492b7fcb24e95d5da26386428365a884a9c02066d` | `https://releases.herdr.dev/core/0.1.23/manifest.json`, matched by the downloads |
| SHA-256 of the macOS executable `afd6f11c0ba7cc84ed69b5dd4eced3d997d72e8db2ed527b8bacc1fa5064f66d`. Developer ID, team 2W9652Q7QR, identifier `dev.herdr.core`, hardened runtime, the entitlements listed under criterion 4. The embedded Info.plist naming Herdr | the macOS archive, its code signature read here without running it |
| 36 methods in the schema; `schema/hc.openrpc.json` equals `released.openrpc.json` | the repository at the tag |
| The Linux binary's `hc schema --json` equals that schema as JSON (output SHA-256 `7bc905ce0b0f8a1d36a2064db7a54ded631090253da1b6e5149a12bd5dee22fa`); `schema-check.sh` passes it | hc 0.1.23 linux-x86_64, in a scratch core |
| `hc --licenses` prints THIRD-PARTY-NOTICES byte for byte (SHA-256 `57e9c8a2f5e5ea508d719c5bc8d02dc1b3828ce897c713644e187532af9a274c`) | hc 0.1.23 linux-x86_64 |
| A program in a session can send to another session; another process can list them with only the socket; hello needs no password; a wrong generation is refused | hc 0.1.23 linux-x86_64, in scratch cores, between this task's own shells |
| `hc attach` in a terminal waits for the DA1 answer before the paint. On Linux the paint came about 4 ms after the answer, and about 507 ms after the start when nothing answered | hc 0.1.23 linux-x86_64 in a pseudo-terminal of this task's own |
| A reattach repaints the screen, history for the main screen only, the modes, the latest status and title | `viewers.rs`, `crates/ghostty-vt/src/lib.rs` at the tag |
| Observers never type; the first paint is the same for observers | `viewers.rs` at the tag |
| The core starts in a launchd job of its own on macOS; holders own the terminals; a plain logout does not arm the shutdown path; kept terminals restart through OSC 7577 or as a shell | `platform/macos_launchd.rs`, `macos_shutdown.rs`, `kept.rs`, CHANGELOG at the tag |
| No config setting turns off send, keys, interrupt or exec | `config.rs` at the tag |
| Every terminal gets `HC_TERMINAL_SOCKET`, after the caller's overrides | `api/run.rs` at the tag |
| A stopped core captures a login environment by running the account's login shell | `platform/unix_login.rs` at the tag, and CHANGELOG 0.1.23 |

On Linux, as root, the core logs "OSC 7577 resume disabled: core must run as an unelevated
user". That is why the reboot played here came back as a shell. On the Mac, the proof runs as
the user.
