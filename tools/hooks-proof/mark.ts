// The owner's marker (CC-9), in a terminal of its own, never the session's:
//
//   tools/hooks-proof/run.sh mark      (which runs: bun mark.ts --private <folder>)
//
// While the owner drives a session in the harness's terminal, they press a key here the
// moment they see a state on that session's screen, and the marker sends the listener the
// time of the press. The report pairs each mark with the hook for that state, which gives
// "from the state appearing on screen to the listener". A press comes a reaction time
// after the state appeared, so the marker also measures the owner's reaction time (c), and
// the report gives the figure both as pressed and less the median reaction.
//
// The keys:
//   s  the session's screen appeared          t  a turn ended: the reply finished, or it was interrupted
//   p  a permission prompt appeared           q  a question, a plan to approve or a form appeared
//   e  the session's screen went away         u  the last mark was wrong
//   x  end the session: the harness sends it SIGTERM, as it ends every session
//   c  measure your reaction time (ten tries) h  these keys again
//   Ctrl-C or Ctrl-D  quit the marker
//
// Nothing here reads or writes the session's terminal. x signals the session's process,
// whose pid run.sh's wrapper wrote, and only once ps says it is a claude process.

import { readFileSync } from "node:fs";
import { createConnection } from "node:net";
import { join } from "node:path";
import { privateFolderProblem } from "./folder.ts";
import { now, percentile, wallClock } from "./shared.ts";

const at = process.argv.indexOf("--private");
const privateFolder = at >= 0 ? process.argv[at + 1] : undefined;
if (privateFolder === undefined) {
  console.error("mark: --private is required");
  process.exit(64);
}
const socketPath = join(privateFolder, "l.sock");

const KEYS: Record<string, string> = {
  s: "session-shown",
  t: "turn-ended",
  p: "permission-shown",
  q: "question-shown",
  e: "session-gone",
  u: "undo",
};

const HELP = `Press, the moment you see it on the session's screen:
  s  the session's screen appeared      t  a turn ended (reply finished, or interrupted)
  p  a permission prompt appeared       q  a question, a plan to approve or a form appeared
  e  the session's screen went away     u  the last mark was wrong
  x  end the session (the harness sends it SIGTERM)
  c  measure your reaction time first (ten tries)
  h  these keys again                   Ctrl-C  quit
`;

interface CurrentRun {
  run: string;
  driver: string;
}

function currentRun(): CurrentRun | null {
  try {
    const value = JSON.parse(readFileSync(join(privateFolder as string, "current-run"), "utf8")) as Partial<CurrentRun>;
    return typeof value.run === "string" && typeof value.driver === "string"
      ? { run: value.run, driver: value.driver }
      : null;
  } catch {
    return null;
  }
}

function send(message: Record<string, unknown>): Promise<boolean> {
  return new Promise((resolve) => {
    const socket = createConnection({ path: socketPath });
    socket.on("connect", () => socket.end(`${JSON.stringify({ v: 1, kind: "mark", ...message })}\n`));
    socket.on("close", (hadError) => resolve(!hadError));
    socket.on("error", () => resolve(false));
  });
}

function clock(time: number): string {
  return new Date(time).toISOString().slice(11, 23);
}

// The session's pid, from the file run.sh's wrapper wrote before it became claude, and
// only while ps still names a claude process for it.
function sessionPid(): number | null {
  let pid: number;
  try {
    pid = Number.parseInt(readFileSync(join(privateFolder as string, "session.pid"), "utf8").trim(), 10);
  } catch {
    return null;
  }
  if (!Number.isInteger(pid) || pid <= 1) return null;
  const ps = Bun.spawnSync(["ps", "-o", "args=", "-p", String(pid)], { stdout: "pipe", stderr: "ignore" });
  return ps.exitCode === 0 && /claude/.test(ps.stdout.toString()) ? pid : null;
}

async function mark(key: string, pressed: number): Promise<void> {
  const run = currentRun();
  if (key === "x") {
    const pid = run?.driver === "owner" ? sessionPid() : null;
    if (pid === null) {
      console.log("No session of yours is running: nothing to end.");
      return;
    }
    process.kill(pid, "SIGTERM");
    await send({ what: "end-signal", run: run?.run, t_mark: pressed, signal_sent: true });
    console.log(`${clock(pressed)}  sent SIGTERM to the session (${run?.run})`);
    return;
  }
  const what = KEYS[key];
  if (what === undefined) return;
  const recorded = await send({ what, run: run?.run, t_mark: pressed });
  if (!recorded) {
    console.log(`${clock(pressed)}  ${what}: NOT RECORDED, the listener is not running (run.sh starts it)`);
    return;
  }
  const where = run === null ? "between runs: it counts for nothing" : run.run;
  const note = run !== null && run.driver !== "owner" ? " (an automated run: marks count only in your runs)" : "";
  console.log(`${clock(pressed)}  ${what}  ${where}${note}`);
}

// Reaction time: after a wait you cannot predict, NOW appears, and you press any key.
const TRIES = 10;
let calibrating = false;
let shownAt: number | null = null;
let timer: ReturnType<typeof setTimeout> | null = null;
const reactions: number[] = [];

function nextTry(): void {
  shownAt = null;
  timer = setTimeout(
    () => {
      shownAt = now();
      process.stdout.write("\u0007   NOW\n");
    },
    1500 + Math.random() * 2500,
  );
}

async function onCalibrationKey(pressed: number): Promise<void> {
  if (shownAt === null) {
    if (timer !== null) clearTimeout(timer);
    console.log("   too early: wait for NOW");
    nextTry();
    return;
  }
  const reaction = pressed - shownAt;
  reactions.push(reaction);
  console.log(`   ${Math.round(reaction)} ms`);
  await send({ what: "calibration", run: null, t_mark: pressed, reaction_ms: Math.round(reaction * 100) / 100 });
  if (reactions.length < TRIES) {
    nextTry();
    return;
  }
  calibrating = false;
  console.log(`Your median reaction time: ${Math.round(percentile(reactions, 50) ?? 0)} ms. Marking is on.\n`);
}

function calibrate(): void {
  calibrating = true;
  reactions.length = 0;
  console.log(`Press any key the moment NOW appears (${TRIES} tries).`);
  nextTry();
}

if (!process.stdin.isTTY) {
  console.error("mark: run me in a terminal of my own");
  process.exit(64);
}
const problem = privateFolderProblem(privateFolder);
if (problem !== null) {
  console.error(`mark: the private folder is not fit: ${problem}`);
  process.exit(65);
}

console.log(HELP);
process.stdin.setRawMode(true);
process.stdin.on("data", (chunk: Buffer) => {
  // The reaction time is an interval within this process, on now(); a mark is compared with
  // the hooks' times, on the wall clock.
  const pressed = now();
  const pressedOnWall = wallClock();
  const key = chunk.toString("utf8");
  if (key === "\u0003" || key === "\u0004") {
    process.stdin.setRawMode(false);
    process.exit(0);
  }
  if (calibrating) {
    void onCalibrationKey(pressed);
  } else if (key === "c") {
    calibrate();
  } else if (key === "h" || key === "?") {
    console.log(HELP);
  } else {
    void mark(key, pressedOnWall);
  }
});
