// Codex's TUI under herdr-core (CC-54): a scratch core of the pinned herdr-core release
// (CC-8's installer and pins.json), started, used and stopped through hc.ts, which runs
// only the hc commands that start, read and stop, in directories and with an environment
// of the proof's own. Nothing here types into a session, answers a prompt or
// presses a key: the first prompt is Codex's own argument, and every session ends with
// hc kill (SIGHUP, then SIGTERM, then SIGKILL).
//
//   bun herdr.ts start --private <folder> --results <folder> --cache <folder> [--archive <file>]
//       Installs and checks the pinned hc (CC-8's pins.json), writes the checks to
//       <results>/herdr-install.json, and starts a scratch core under <private>/herdr.
//   bun herdr.ts run --private <folder> --results <folder> --run <id> --scenario <name>
//                    --scratch <folder> --limit <s> --hold <s> --codex-version <v> -- <program> …
//       Starts the program as a terminal of the scratch core, in the scratch folder, and
//       reads `hc get` every 150 ms until the scenario's state appears: for herdr-control and
//       herdr-turn, the turn's end (state done); for herdr-wait, a wait for the person (state
//       blocked), held for --hold seconds. Then it ends the session, and appends the run to
//       <results>/runs.jsonl.
//   bun herdr.ts stop --private <folder>
//       Stops every session and the scratch core.
//
// What it records, in <results>/herdr.jsonl, a line each time something changes: whether the
// terminal is live, the root OSC 7501 state Codex reported with its kind and app (each only
// as a word Codex documents), the core's time of the state's last change (status_ms), the
// turn counter, whether the program ever reported, the ids and words of its child records,
// and how it ended. Never the terminal's screen, title, message, argv or folder: the
// title's and message's sizes only. hc's own log of the calls stays in the private folder,
// since it holds the command line.

import { appendFileSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { installHc } from "../herdr-proof/lib/install.ts";
import { createScratch, hc, hcJson, stopScratch, withJson, type Scratch } from "./hc.ts";
import { RECORD_IDS, RUN, STATUS_KINDS, STATUS_WORDS, known, wallClock } from "./shared.ts";

const SESSION = "cc-codex-proof";
const POLL_MS = 150;
// After the turn's end, how long the runner goes on reading before it ends the session, so
// that a late or second notify would still be seen.
const SETTLE_MS = 3000;

function argument(name: string): string | undefined {
  const end = process.argv.indexOf("--");
  const at = process.argv.indexOf(`--${name}`);
  return at >= 0 && (end < 0 || at < end) ? process.argv[at + 1] : undefined;
}

function required(name: string): string {
  const value = argument(name);
  if (value === undefined || value === "") {
    console.error(`herdr: --${name} is required`);
    process.exit(64);
  }
  return value;
}

function statePath(privateFolder: string): string {
  return join(privateFolder, "herdr", "scratch.json");
}

function loadScratch(privateFolder: string): Scratch {
  const path = statePath(privateFolder);
  if (!existsSync(path)) {
    console.error("herdr: no scratch core has been started");
    process.exit(70);
  }
  return JSON.parse(readFileSync(path, "utf8")) as Scratch;
}

export interface Seen {
  live: boolean;
  status: string | null;
  status_kind: string | null;
  app: string | null;
  status_ms: number | null;
  turn: number | null;
  reported: boolean | null;
  records: { id: string; status: string | null; kind: string | null }[];
  exit_code: number | null;
  signal: number | null;
  title_bytes: number;
  msg_bytes: number;
}

function int(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

const encoder = new TextEncoder();

// The words of one `hc get --json` answer, and nothing else of it.
export function wordsOf(terminal: Record<string, unknown>): Seen {
  const status = (terminal.status ?? null) as Record<string, unknown> | null;
  const records = (terminal.records ?? {}) as Record<string, Record<string, unknown>>;
  return {
    live: terminal.state === "live",
    status: status === null ? null : known(status.state, STATUS_WORDS),
    status_kind: status === null ? null : known(status.kind, STATUS_KINDS),
    app: status === null ? null : known(status.app, ["codex"]),
    status_ms: int(terminal.status_ms),
    turn: int(terminal.turn),
    reported: typeof terminal.reported === "boolean" ? terminal.reported : null,
    records: Object.entries(records).map(([id, record]) => ({
      id: known(id, RECORD_IDS) ?? "(other)",
      status: known(record?.state, STATUS_WORDS),
      kind: known(record?.kind, STATUS_KINDS),
    })),
    exit_code: int(terminal.exit_code),
    signal: int(terminal.signal),
    title_bytes: encoder.encode(typeof status?.title === "string" ? status.title : "").length,
    msg_bytes: encoder.encode(typeof status?.msg === "string" ? status.msg : "").length,
  };
}

// hc get, not logged: it runs every 150 ms.
function look(s: Scratch, name: string): Seen | null {
  const out = hc(s, withJson(["get", name]), { log: false });
  if (out.status !== 0) return null;
  try {
    return wordsOf(JSON.parse(out.stdout) as Record<string, unknown>);
  } catch {
    return null;
  }
}

function start(): void {
  const privateFolder = required("private");
  const results = required("results");
  const cache = required("cache");
  const archive = argument("archive");
  const installed = installHc(cache, archive === undefined ? {} : { archive, offline: true });
  writeFileSync(
    join(results, "herdr-install.json"),
    `${JSON.stringify({ kind: "herdr-install", version: installed.version, target: installed.target, checks: installed.checks }, null, 2)}\n`,
  );
  const root = join(privateFolder, "herdr");
  rmSync(root, { recursive: true, force: true });
  mkdirSync(root, { recursive: true, mode: 0o700 });
  const s = createScratch({ hc: installed.hc, session: SESSION, root, log: join(root, "hc.log") });
  writeFileSync(statePath(privateFolder), JSON.stringify(s));
  hcJson(s, ["server", "start"]);
  console.log(`herdr: herdr-core ${installed.version} started, a scratch core of its own`);
}

async function runOne(): Promise<void> {
  const privateFolder = required("private");
  const results = required("results");
  const run = required("run");
  const scenario = required("scenario");
  const scratch = required("scratch");
  const limitMs = Number(required("limit")) * 1000;
  const holdMs = Number(required("hold")) * 1000;
  const codexVersion = (argument("codex-version") ?? "").replace(/[^A-Za-z0-9 ._()/:+-]/g, "");
  const end = process.argv.indexOf("--");
  const program = end >= 0 ? process.argv.slice(end + 1) : [];
  if (!RUN.test(run) || !["herdr-control", "herdr-turn", "herdr-wait"].includes(scenario) || program.length === 0) {
    console.error("herdr: run needs --run, --scenario herdr-control|herdr-turn|herdr-wait and a program after --");
    process.exit(64);
  }
  const s = loadScratch(privateFolder);
  const file = join(results, "herdr.jsonl");
  const began = Date.now();
  hcJson(s, ["run", "--bg", "--no-parent", "--name", run, "--cwd", scratch, "--", ...program]);
  const got = hcJson(s, ["get", run]);
  if (JSON.stringify(got.argv) !== JSON.stringify(program)) {
    hc(s, ["kill", run]);
    throw new Error(`${run} does not run the program it was given: hc started a template`);
  }
  appendFileSync(file, `${JSON.stringify({ kind: "herdr-start", run, scenario, t: wallClock(), created_ms: int(got.created_ms) })}\n`);

  // A signal from the harness ends the run as its time limit would: the session is killed,
  // and the run recorded.
  let stopping = false;
  process.on("SIGTERM", () => (stopping = true));
  process.on("SIGINT", () => (stopping = true));
  let last = "";
  let seen: Seen | null = null;
  let reachedAt: number | null = null;
  let endedBy = "itself";
  const note = (current: Seen): void => {
    const key = JSON.stringify(current);
    if (key === last) return;
    last = key;
    appendFileSync(file, `${JSON.stringify({ kind: "herdr", run, t: wallClock(), ...current })}\n`);
  };
  for (;;) {
    const current = look(s, run);
    if (current !== null) {
      seen = current;
      note(current);
      if (!current.live) break;
      const turnEnded = current.status === "done" || (current.turn !== null && current.turn >= 1 && current.status !== "working");
      const waiting = current.status === "blocked";
      if (scenario === "herdr-wait" && waiting) {
        reachedAt ??= Date.now();
        if (Date.now() - reachedAt >= holdMs) {
          endedBy = `hc kill after ${Math.round(holdMs / 1000)} s of waiting`;
          break;
        }
      } else if (turnEnded) {
        reachedAt ??= Date.now();
        if (Date.now() - reachedAt >= SETTLE_MS) {
          endedBy = scenario === "herdr-wait" ? "hc kill after the turn ended with no wait" : "hc kill after the turn ended";
          break;
        }
      }
    }
    if (stopping) {
      endedBy = "hc kill, the harness being stopped by a signal";
      break;
    }
    if (Date.now() - began >= limitMs) {
      endedBy = "hc kill at the time limit";
      break;
    }
    await Bun.sleep(POLL_MS);
  }
  if (seen === null || seen.live) {
    hc(s, ["kill", run]);
    const deadline = Date.now() + 5000;
    while (Date.now() < deadline) {
      const current = look(s, run);
      if (current !== null) {
        seen = current;
        note(current);
        if (!current.live) break;
      }
      await Bun.sleep(POLL_MS);
    }
  }
  hc(s, ["rm", run]);
  const exit = seen?.exit_code ?? (seen?.signal ? 128 + seen.signal : null);
  appendFileSync(
    join(results, "runs.jsonl"),
    `${JSON.stringify({
      run,
      scenario,
      host: "herdr-core",
      listener: "on",
      notify: scenario !== "herdr-control",
      exit,
      seconds: Math.round((Date.now() - began) / 1000),
      ended_by: endedBy,
      codex_version: codexVersion,
      stderr_bytes: null,
    })}\n`,
  );
  console.log(`herdr: ${run}: ${endedBy}; last state ${seen?.status ?? "none"}${seen?.status_kind ? ` (${seen.status_kind})` : ""}, turn ${seen?.turn ?? "?"}`);
}

function stop(): void {
  const privateFolder = required("private");
  if (!existsSync(statePath(privateFolder))) return;
  const s = loadScratch(privateFolder);
  for (const note of stopScratch(s)) console.log(`herdr: ${note}`);
  rmSync(statePath(privateFolder), { force: true });
  console.log("herdr: the scratch core is stopped");
}

if (import.meta.main) {
  const what = process.argv[2];
  if (what === "start") start();
  else if (what === "run") await runOne();
  else if (what === "stop") stop();
  else {
    console.error("usage: bun herdr.ts start|run|stop …");
    process.exit(64);
  }
}
