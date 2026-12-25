# Proof: SwiftTerm draws a long Claude Code session (CC-4)

CC for Mac's main window is to hold a terminal, and that terminal will spend its life
drawing Claude Code. This proof asks whether SwiftTerm, drawn by its own AppKit view,
keeps up with a long Claude Code session under both of Claude Code's renderers:
fullscreen, on the alternate screen, and classic, with
`CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1`, in the normal screen and its scrollback.

The thresholds below were set before anything was measured, and nothing in this document
is a measurement until the owner's run fills in [Results](#results). The harness that
measures is `tools/term-harness`, its own Swift package and executable; nothing here
touches the CC for Mac target.

## Thresholds

A criterion passes only when it was measured and its value is under its threshold. A
criterion the harness could not measure on a run is "not measured", with the reason, and
is not a pass.

Both renderers, measured while the recording replays, with the harness's window frontmost
(its app active, the window key and visible) and App Nap off, at the display's refresh
rate, which the results record:

| Id | Criterion | Threshold |
|---|---|---|
| `frame-time-p95` | The p95 time spent per drawn frame | under 8 ms |
| `missed-refreshes` | Refreshes missed, as a share of the display's refreshes during the replay | under 1% |

Classic only, after the replay:

| Id | Criterion | Threshold |
|---|---|---|
| `phys-footprint` | Memory, as the process's phys_footprint after the replay, with the terminal holding at least 100,000 lines and its scrollback set to keep them, at the column count the results state | under 300 MB, counted as 300,000,000 bytes |
| `find-oldest-line` | findNext for a literal whose only match is in the oldest line | under 200 ms |
| `unicode-cells` | A fixed sample of CJK, emoji with VS16, ZWJ sequences, flags and combining marks takes the expected cells | every case |

Fullscreen only, after the replay:

| Id | Criterion | Threshold |
|---|---|---|
| `decrqm-2026` | The synchronized output query (DECRQM 2026) is answered | answered, and the answer follows the mode |
| `mouse-reporting` | Mouse reporting works | a click reported as its press and its release, at the cell clicked |

The memory threshold is the decimal megabyte, the stricter reading. The column count is
the recording's own, which record.sh notes; the owner's run uses 120 columns by 40 rows.

## What a run records

Each replay writes one JSON file (`--out`), whose fields answer the second criterion:

| Asked for | Where in the results |
|---|---|
| The Mac and its macOS version | `machine`: model (`hw.model`), chip, memory, macOS version and build, Low Power Mode |
| The display's refresh rate | `display.maximumFramesPerSecond`, with the display's name and scale |
| The recording's size and SHA-256 | `recording.bytes`, `recording.sha256`, with its file name, records and length in seconds |
| Its line count | `recording.output.lineFeeds`, the line feeds Claude Code wrote, and for classic `terminal.linesKept`, the lines the terminal held after the replay |
| Its renderer | `recording.renderer`, as declared, and `recording.rendererFromBytes`, as the bytes show (the alternate screen means fullscreen) |
| The terminal size | `terminal.cols` and `terminal.rows`, with the scrollback, the font and its size |
| Each measurement, pass or fail | `measurements`: id, criterion, value, unit, threshold, status (`pass`, `fail` or `not measured`), the reason, and what was seen in `detail` |
| The conditions | `conditions`: frontmost throughout, ticks when it was not, how App Nap was kept off; `tool.build` says whether the build was release |

`verdict` is `pass` when every criterion of the renderer passed, `fail` when one failed,
and `incomplete` when none failed and one was not measured. The exit status says the
same: 0, 1 or 2. SwiftTerm's own PTY benchmark writes its numbers to their own files
([below](#swiftterms-own-pty-benchmark)).

The results never hold a byte of the recording: its input records are counted, never
read out, and its output only reaches the terminal.

## Method

### The recording

macOS's `script -r` writes a series of records, each a 24-byte header and its bytes:
the byte count (64 bits), the time it arrived as seconds (64 bits) and microseconds (32
bits), and a direction (32 bits): `s` start, `o` output, `i` input, `e` end. The man page
says only that it records "input, output, and timestamping"; the harness reads it the way
Apple's script.c (shell_cmds-329) writes and plays it back. The header is in the recording Mac's byte
order, and a direction above 0xff means the other order, as script.c's `swapstamp()`
reads it. The harness replays output records only. Input records, every key the person
pressed, are counted and never replayed, printed or kept.

script -r records no window size and no resize, so `record.sh` writes the size, the
renderer, the time and Claude Code's and macOS's versions next to the recording, in
`<recording>.json`, and the harness replays at that size. The recording stays outside the
repository and is never committed or uploaded.

### The replay

The harness opens one window holding SwiftTerm's `TerminalView` at the recording's size,
with the system's monospaced font at 13 points and SwiftTerm's default renderer, Core
Graphics. It brings the window forward and holds a `ProcessInfo` activity (user
initiated, latency critical, display sleep disabled) for the whole run, which keeps App
Nap off. A thread of its own then feeds the output records to the view, as a PTY's reader
thread would, while the main thread draws:

- `--speed recorded`, the default, feeds each record when it was recorded, relative to the
  first, with every pause longer than `--max-gap` (one second by default) cut to it: the
  bursts where Claude Code streams and redraws keep their pace, and the minutes the person
  spent reading do not.
- `--speed max` feeds every record as soon as the last was parsed, as a flood would.
- `--min-lines N` feeds the recording again, a quarter of a second after each pass, until
  the terminal holds N lines, for the classic criteria at 100,000 lines. It stops early if
  a pass adds no line, as when the recording erases what it wrote.

The replay ends when SwiftTerm has drawn a frame after the last byte and then nothing for
half a second, or five seconds after the last byte.

### Frame time (`frame-time-p95`)

The time spent per drawn frame is measured from the main thread, which is where
SwiftTerm's Core Graphics renderer draws. Two run loop observers watch the main run loop:
one first of all when the thread wakes, one last of all before it sleeps, after Core
Animation has committed. Between them is an awake period. SwiftTerm calls
`TerminalView.onFramePresented` at the end of each frame it draws, which counts frames.
Each awake period that drew a frame is kept, and its whole length is that frame's time:
the display link's tick, SwiftTerm's snapshot and draw, Core Animation's commit, and
anything else the thread did in that stretch. A period that drew several frames gives each
an equal share. This is an upper bound on what a frame costs, never less. The p95 is the
nearest-rank percentile of the frames drawn between the first byte and the end of the
replay.

### Missed refreshes (`missed-refreshes`)

The harness runs a display link of its own on the view (`NSView.displayLink`), asked for
the display's maximum rate and never paused, on the main run loop. It ticks once per
refresh, with the time of the refresh it ticks for; when the main thread is busy across a
refresh, the tick for it never comes, and the next tick's time is two or more refresh
periods after the last. A tick n periods after the one before stands for n − 1 missed
refreshes. The share is the missed refreshes over all refreshes from the first tick of the
replay to the last, the period being one over `NSScreen.maximumFramesPerSecond`. If the
system schedules the link slower than the display's rate, as Low Power Mode or a display
set below its maximum does, the criterion is not measured, with the interval it saw.

At every tick the harness also checks the window is frontmost: its app active, the window
key and visible. If it was not at any tick, both frame criteria are not measured.

### Memory (`phys-footprint`)

Classic only. The terminal's scrollback is set with `--scrollback` (250,000 lines by
default), so it keeps every line of the replay and the screen. A run with `--min-lines
100000` stops after the pass that reaches them, so a recording of fewer than 100,000 lines
writes fewer than 200,000; a longer recording needs `--scrollback` above its own line
count, and the results say so when a line was dropped. After the replay the
harness lets go of the recording, which it reads memory-mapped so that the file never
counts as its own memory, and reads the process's phys_footprint with
`task_info(TASK_VM_INFO)`, the figure Activity Monitor shows as Memory. It is the whole
harness, AppKit and the window included, so it is no
less than the terminal's own share. The peak is recorded beside it. The criterion is
measured only when the terminal holds at least 100,000 lines and still holds the oldest
line written, below.

### Find (`find-oldest-line`)

Classic only. Before the recording's first byte, the harness writes two lines, each a
literal made fresh from random bits on every run and checked to be absent from the
recording: the target, then an anchor, then a screenful of empty lines that scrolls both
into the scrollback, out of reach of a clear-screen. The target is the oldest line.

After the memory reading, the harness calls `findNext` for the anchor, which selects the
second-oldest line, and then times `findNext` for the target, case-insensitive and
literal. SwiftTerm's findNext starts at the selection, reads every later line, and only
then wraps to the top, so the target is the last line it reads: the longest way findNext
can go to a match in the oldest line. Without the anchor it would start at the top and find
the target at once. The check also counts the target's matches (`searchMatchSummary`),
which must be one.

If the recording erases the scrollback (`CSI 3 J`) or resets the terminal (`ESC c`), the
planted line is gone, and memory and find are not measured, with the reason. record.sh
asks the person not to run /clear while recording classic, in case it erases the
scrollback.

### Unicode cells (`unicode-cells`)

Classic only. After a full reset, for each case the harness clears the screen, writes the
cluster and a bar after it, and reads the row back:

| Category | Cases | Expected cells |
|---|---|---|
| CJK | 漢, 語, あ, 한 | 2 each |
| Emoji with VS16 | ❤️, ☺️, ✔️ (each with U+FE0F) | 2 each |
| ZWJ sequences | family of four, woman technologist with medium skin tone, rainbow flag | 2 each |
| Flags | Brazil, Japan | 2 each |
| Combining marks | e with acute, n with tilde, a with diaeresis and acute | 1 each |

"Expected" is what Claude Code's layout assumes when it measures text: an East Asian Wide
or Fullwidth character takes two cells, a fully-qualified emoji takes two whatever its
sequence, and a combining mark takes none, riding on its base. A case passes when the bar
lands in the expected column, the first cell holds the whole cluster at that width, a wide
cluster's second cell is its continuation, and the cursor is just past the bar. The
results list every case with its code points.

### Synchronized output (`decrqm-2026`)

Fullscreen only. After a full reset, the harness sends the query for mode 2026
(`CSI ? 2026 $ p`) three times: as the terminal starts, after turning the mode on, and
after turning it off. It passes when each is answered (`CSI ? 2026 ; Ps $ y`) and the
answers follow the mode: reset, set, reset (or permanently reset, permanently set). The
results also count how often the recording itself asked, and how many synchronized
updates it began.

### Mouse reporting (`mouse-reporting`)

Fullscreen only. After a full reset, the harness turns on the mouse modes the recording
turned on (button, drag or any-event tracking; button tracking if it turned on none) and
SGR reports (1006). It then makes a left-button press and release at column 5, row 3 as
AppKit events and hands them to the view's own `mouseDown` and `mouseUp`. It passes when
the view sends `CSI < 0 ; 5 ; 3 M` and `CSI < 0 ; 5 ; 3 m`. The wheel is checked against
SwiftTerm's engine only, in `engine-checks` (below).

### SwiftTerm's own PTY benchmark

`tools/term-harness/pty-bench.sh` builds SwiftTerm's sample app, MacTerminal, at the
pinned SwiftTerm, and runs its baseline mode: a window with a shell of its own, flooded
with the vtebench workloads, each run five times, with the Core Graphics renderer.
MacTerminal prints one `PTYBENCH` line per workload: throughput in MB/s, frames, renders,
and the p99 of frame refreshes and of stalls. The harness takes no part; these are
SwiftTerm's numbers, measured SwiftTerm's way, to set beside the replay's.

### The engine checks, anywhere

`term-harness engine-checks` runs the cell, synchronized output and mouse checks (the
wheel included) against SwiftTerm's headless engine, with nothing drawn. It runs on Linux
too, and its tests run there; on the Mac the replay runs the same checks through the
AppKit view, and those are the ones the criteria are judged on.

### What it relies on in SwiftTerm

SwiftTerm is pinned to one version in `Package.swift` and `Package.resolved`: 1.99.6, at
revision 2ac12e98beadedc67cd56e622285a38f369075b8. The harness relies on, from that
version's source: `TerminalView.onFramePresented`, called at the end of each Core Graphics
`draw(_:)` on the main thread; `feed(byteArray:)`, which parses on the calling thread;
`terminalContentSnapshot`, whose rows count from the first line ever written, so a line
the scrollback dropped is seen as gone; `findNext`, which starts at the selection and
wraps; and its DECRQM and SGR mouse handling.

## How to run

On the owner's Mac: Apple silicon, macOS 14 or later (the harness's display link needs
14; the app itself still needs only 13), Xcode 26 or 27, git, and Claude Code installed
and signed in. Every command runs from the checkout's root.

1. Build the harness, in release:

   ```bash
   swift build --package-path tools/term-harness -c release
   harness="$(swift build --package-path tools/term-harness -c release --show-bin-path)/term-harness"
   ```

2. Record a long session under each renderer, in Terminal, with the window at 120 columns
   by 40 rows (Terminal shows the size while the window is dragged). Each recording goes
   outside the repository; record.sh refuses a path inside it and never overwrites one.
   Use Claude Code as for real work, for as long as a long session runs, with plenty of
   output, then quit it to stop recording. Do not resize the window, and in classic do not
   run /clear. Every key pressed is in the recording: type nothing that should not be in a
   file.

   ```bash
   mkdir -p ~/term-harness
   tools/term-harness/record.sh fullscreen ~/term-harness/fullscreen.rec
   tools/term-harness/record.sh classic ~/term-harness/classic.rec
   ```

   Each writes the recording, readable by its owner only, and `<recording>.json` beside it.

3. Check each recording is the one meant (renderer from its bytes, size, line feeds,
   length), without replaying it:

   ```bash
   "$harness" inspect ~/term-harness/fullscreen.rec
   "$harness" inspect ~/term-harness/classic.rec
   ```

4. Replay each, with the Mac on power, Low Power Mode off, the display at its highest
   refresh rate, other apps closed, and the Mac left alone while the window draws:

   ```bash
   mkdir -p build/term-harness
   "$harness" replay ~/term-harness/fullscreen.rec --out build/term-harness/fullscreen.json
   "$harness" replay ~/term-harness/classic.rec --min-lines 100000 --out build/term-harness/classic.json
   ```

   A replay takes as long as the session's output did, with each pause cut to a second;
   the classic one repeats it until the terminal holds 100,000 lines, so a session with
   more output needs fewer passes. Each prints its measurements and its verdict at the end.

5. Run SwiftTerm's own benchmark, leaving the Mac alone with its window in front:

   ```bash
   tools/term-harness/pty-bench.sh
   ```

   It writes `build/term-harness/pty-bench-<UTC time>/`, with `pty-bench.txt` (the
   PTYBENCH lines), `about.txt` (the Mac, the set, the exit status), `pty-bench.log` and
   `build.log`. It takes a few minutes, and a few more to build the first time.

6. Send back `build/term-harness/fullscreen.json`, `build/term-harness/classic.json`, and
   `pty-bench.txt` and `about.txt`. Never the recordings or their notes: they stay on the
   Mac.

`build/` is ignored by git, and the recordings are outside the checkout.

### attach, for CC-8

`term-harness attach --command <program> [<argument>...] --dump-screen <path>
--ready-file <path> [--cols N --rows N]` runs a program in the same terminal view, in a
pseudo-terminal of that size (120 by 40 by default), for CC-8's proof. The program's
arguments run up to the next of attach's own options. It finds the program on PATH and
passes the harness's environment with `TERM=xterm-256color` and `COLORTERM=truecolor`.
The harness sends the program nothing of its own: only what the person types or clicks in
the window, and the terminal's own answers to the program's queries, reach it.

When the first full frame is drawn (the first frame SwiftTerm finishes whose drawing
began after the program's first output was parsed; SwiftTerm draws none while the
program holds synchronized output), it reads the monotonic clock, then writes the visible
screen to `--dump-screen` and then the time to `--ready-file`, each through a temporary
file and a rename, so the ready file appearing means the dump is complete:

- the dump is UTF-8, one line per screen row, top to bottom, as SwiftTerm copies a row (a
  wide character once, an unwritten cell before text as a space, unwritten cells at the
  end left out), then `cursor <row> <col>`, counted from 0 at the top left of the screen;
  the column can equal the column count while the cursor waits at the end of a full row;
- the ready file is the time in nanoseconds, in decimal, and a line feed, on
  `CLOCK_UPTIME_RAW`, the clock of `mach_absolute_time`, which Rust's `Instant`, Python's
  `time.monotonic_ns()` and libuv's `uv_hrtime()` read on macOS too.

The dump is the screen as it is when that frame finishes: bytes parsed while it was being
drawn can be in it. It exits when the program exits, with the program's exit status (1
when a signal ended it, 127 when it could not start), or on SIGTERM, which it passes on
to the program before exiting with 143. Closing the window ends the program.

## On a miss

No GhosttyKit work is done unless SwiftTerm misses a threshold. If it does, GhosttyKit is
measured the same way before anything is chosen: the same two recordings, the same
thresholds and the same results file, from a second executable in `tools/term-harness`
that hosts a Ghostty surface, built from a pinned Ghostty commit, in the same window.
A Ghostty surface runs its own command in its own pseudo-terminal, so the bytes reach it
from a small player that writes the recording's output on the harness's schedule as the
surface's command. Ghostty draws with Metal on a thread of its own, so its frame time
would be taken from its renderer's frame callback, and its missed refreshes from the same
display link; memory, find, cells, the DECRQM query and the mouse by the same checks. The
choice between the two is written here.

If both miss, the next path is Tauri 2 with Vue 3, the terminal drawn by a web view, and
it is measured the same way before Phase 1 is planned.

## Results

This section waits for the owner's run. No number in this document is a measurement yet,
and none will be written here but the ones the owner's run returns.

| Renderer | Id | Value | Threshold | Status |
|---|---|---|---|---|
| fullscreen | `frame-time-p95` | — | under 8 ms | waits for the owner's run |
| fullscreen | `missed-refreshes` | — | under 1% | waits for the owner's run |
| fullscreen | `decrqm-2026` | — | answered | waits for the owner's run |
| fullscreen | `mouse-reporting` | — | press and release reported | waits for the owner's run |
| classic | `frame-time-p95` | — | under 8 ms | waits for the owner's run |
| classic | `missed-refreshes` | — | under 1% | waits for the owner's run |
| classic | `phys-footprint` | — | under 300 MB at 100,000 lines | waits for the owner's run |
| classic | `find-oldest-line` | — | under 200 ms | waits for the owner's run |
| classic | `unicode-cells` | — | every case | waits for the owner's run |

The Mac, its macOS version, the display's refresh rate, each recording's size, line
count, terminal size and SHA-256, and SwiftTerm's PTY benchmark numbers go here with
them. Until then, what has been checked is the harness itself: its library, the
recording reader, the arithmetic, the command line and the engine checks are built and
tested on Linux; the window, the clocks and the replay are macOS code that a Mac compiles
and runs for the first time in the owner's run.
