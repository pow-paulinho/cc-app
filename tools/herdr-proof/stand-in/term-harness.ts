// A stand-in for the terminal proof's harness (CC-4), with only the interface CC-8 uses,
// so that tools/herdr-proof can be tested where the harness does not run:
//
//   term-harness attach --command <program> [args...] --dump-screen <path> --ready-file <path>
//                       [--cols N --rows N]
//
// It keeps CC-4's rules. The program's arguments stop at the next of these option names.
// The program runs in a terminal of its own, with this process's environment plus TERM
// and COLORTERM. Frames are drawn every 16 ms; at the first frame drawn after the
// program's first output was parsed, it writes the screen to --dump-screen (one line a
// row, then "cursor <row> <col>", counted from 0, the column equal to the width when the
// cursor waits at the end of a full row), then CLOCK_UPTIME_RAW in nanoseconds to
// --ready-file (on Linux, CLOCK_MONOTONIC). That frame is taken whatever it shows, blank
// or not. It answers DA1, as a terminal does. It exits with the program's status (1 when
// a signal ended it, 127 when it could not start), or with 143 on SIGTERM, which closes
// its terminal as closing a window does.
import { renameSync, writeFileSync } from "node:fs";
import { now } from "../lib/clocks";
import { Screen } from "./vt";

const FRAME_MS = 16;
const OPTIONS = ["--command", "--dump-screen", "--ready-file", "--cols", "--rows"];

function usage(message: string): never {
  console.error(`term-harness (stand-in): ${message}`);
  console.error(
    "usage: term-harness attach --command <program> [args...] --dump-screen <path> --ready-file <path> [--cols N --rows N]",
  );
  process.exit(2);
}

const args = Bun.argv.slice(2);
if (args[0] !== "attach") usage("the only command is attach");
const command: string[] = [];
let dump = "";
let ready = "";
let cols = 80;
let rows = 24;
for (let i = 1; i < args.length; i++) {
  const arg = args[i];
  if (arg === "--dump-screen") dump = args[++i] ?? "";
  else if (arg === "--ready-file") ready = args[++i] ?? "";
  else if (arg === "--cols") cols = Number(args[++i]);
  else if (arg === "--rows") rows = Number(args[++i]);
  else if (arg === "--command") {
    while (i + 1 < args.length && !OPTIONS.includes(args[i + 1])) command.push(args[++i]);
  } else usage(`unknown argument ${arg}`);
}
if (command.length === 0 || !dump || !ready) usage("--command, --dump-screen and --ready-file are required");
if (!Number.isInteger(cols) || !Number.isInteger(rows) || cols < 2 || rows < 2) usage("--cols and --rows take sizes");

const screen = new Screen(cols, rows);
let output = false;
let drawn = false;

let child: ReturnType<typeof Bun.spawn>;
try {
  child = Bun.spawn(command, {
    env: { ...process.env, TERM: "xterm-256color", COLORTERM: "truecolor" },
    terminal: {
      cols,
      rows,
      data(terminal: { write(data: string): void }, data: Uint8Array) {
        screen.write(data);
        for (const reply of screen.replies.splice(0)) terminal.write(reply);
        output = true;
      },
    },
  } as Parameters<typeof Bun.spawn>[1]);
} catch (error) {
  console.error(`term-harness (stand-in): cannot start ${command[0]}: ${(error as Error).message}`);
  process.exit(127);
}

// A frame every 16 ms, as a display draws; the first that begins after output was parsed
// is the one dumped, with whatever was parsed by then.
const frames = setInterval(() => {
  if (!output || drawn) return;
  drawn = true;
  const at = now();
  // Each file appears whole: the screen first, then the time that says it is there.
  const cursor = `cursor ${screen.row} ${screen.cursorColumn()}`;
  writeFileSync(`${dump}.part`, `${screen.text().join("\n")}\n${cursor}\n`);
  renameSync(`${dump}.part`, dump);
  writeFileSync(`${ready}.part`, `${at}\n`);
  renameSync(`${ready}.part`, ready);
}, FRAME_MS);

let closing = false;
process.on("SIGTERM", () => {
  if (closing) return;
  closing = true;
  // Closing the window ends what runs in it with SIGHUP, as a terminal does.
  child.kill("SIGHUP");
  setTimeout(() => child.kill("SIGKILL"), 2000).unref();
});

await child.exited;
clearInterval(frames);
// A program that ends before a frame is drawn leaves no dump: say what it showed.
if (!drawn && !closing && !screen.blankScreen()) console.error(screen.text().join("\n").trimEnd());
if (closing) process.exit(143);
process.exit(child.signalCode ? 1 : (child.exitCode ?? 1));
