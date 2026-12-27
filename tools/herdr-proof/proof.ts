// The herdr-core proof (CC-8), run by the owner on the Mac. It answers whether a session
// hosted by herdr-core outlives the window, the app, a kill -9, a logout and a reboot,
// how long a reattach takes to draw, and whether it draws the same screen, under both of
// Claude Code's renderers. docs/proofs/herdr-core.md says how, and what it found.
//
//   bun tools/herdr-proof/proof.ts run                             window, quit and kill -9
//   bun tools/herdr-proof/proof.ts prepare logout <run dir>        then log out and back in
//   bun tools/herdr-proof/proof.ts prepare reboot <run dir>        then restart and log in
//   bun tools/herdr-proof/proof.ts resume <run dir>                after either
//   bun tools/herdr-proof/proof.ts report <run dir>                writes report.md again
//   bun tools/herdr-proof/proof.ts clean <run dir>                 stops a case left prepared
//
// run builds the terminal proof's harness from tools/term-harness (CC-4) with swift, or
// takes one already built with --harness <path>. Its other options: --stand-in (the
// stand-in harness, to test the scripts: not a result),
// --cases window,quit,kill9, --samples N, --session NAME, --archive <hc tarball>,
// --offline, --out <dir>.
//
// It only ever runs the pinned hc, in scratch cores of its own under the run directory,
// whose sessions hold a replay; it attaches only through the harness, as an observer; it
// sends nothing to any session, and stops and removes what it started.
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import {
  AUTOMATIC,
  appCase,
  BY_HAND,
  type CaseName,
  type CaseResult,
  type Context,
  createScratch,
  measureBaseline,
  type Pending,
  prepareByHand,
  reachProbe,
  resumeByHand,
  THRESHOLD_MS,
  windowCase,
  writeReplays,
} from "./lib/cases";
import { coreLog, hc, hello, type Scratch, socketPath, stopScratch } from "./lib/hc";
import { installHc } from "./lib/install";
import { systemVersion } from "./lib/proc";
import { RENDERERS } from "./lib/replays";
import { type Run, summaryLine, writeReport } from "./lib/report";

const TOOLS = import.meta.dir;
const ROOT = resolve(TOOLS, "../..");
const STAND_IN = [process.execPath, join(TOOLS, "stand-in", "term-harness.ts")];

function fail(message: string): never {
  console.error(`herdr-proof: ${message}`);
  process.exit(2);
}

function option(args: string[], name: string): string | undefined {
  const i = args.indexOf(name);
  if (i < 0) return undefined;
  const value = args[i + 1];
  if (value === undefined || value.startsWith("--")) fail(`${name} takes a value`);
  return value;
}

function git(args: string[]): string {
  const out = Bun.spawnSync(["git", "-C", ROOT, ...args], { stdout: "pipe", stderr: "ignore" });
  return out.exitCode === 0 ? out.stdout.toString().trim() : "";
}

function utcStamp(): string {
  return new Date().toISOString().replace(/[-:]/g, "").replace(/\.\d+Z$/, "Z");
}

function loadRun(dir: string): Run {
  const path = join(resolve(dir), "results.json");
  if (!existsSync(path)) fail(`no results.json in ${dir}`);
  return JSON.parse(readFileSync(path, "utf8"));
}

function context(run: Run): Context {
  return {
    dir: run.dir,
    hc: run.hc!.hc,
    session: run.session,
    harness: run.harness,
    samples: run.samples,
    tools: TOOLS,
    baseline: run.baseline as Context["baseline"],
    onStop: (s, label) => keepAndStop(run, s, label),
  };
}

/** Keeps the scratch core's log, stops it, and removes its directories. */
function keepAndStop(run: Run, s: Scratch, label: string): void {
  const logs = join(run.dir, "logs");
  mkdirSync(logs, { recursive: true });
  const notes = stopScratch(s);
  writeFileSync(join(logs, `core-${label}.log`), coreLog(s));
  for (const note of notes) run.notes.push(`${label}: ${note}`);
  if (s.root.startsWith(join(run.dir, "scratch"))) rmSync(s.root, { recursive: true, force: true });
}

function scratch(run: Run, label: string): Scratch {
  return createScratch({
    hc: run.hc!.hc,
    session: run.session,
    root: join(run.dir, "scratch", label),
    log: join(run.dir, "logs", "hc.log"),
  });
}

async function protocolChecks(run: Run, s: Scratch): Promise<void> {
  const schema = hc(s, ["schema", "--json"]);
  const schemaPath = join(run.dir, "logs", "schema.json");
  writeFileSync(schemaPath, schema.stdout);
  const check = Bun.spawnSync([join(ROOT, "tools/guards/no-typing/schema-check.sh"), schemaPath], { stdout: "pipe", stderr: "pipe" });
  const said = await hello(socketPath(s));
  let wrong: any;
  try {
    wrong = await hello(socketPath(s), 2);
  } catch (error) {
    wrong = { error: { message: (error as Error).message } };
  }
  run.protocol = {
    version: said?.result?.version ?? null,
    generation: said?.result?.generation ?? null,
    login_session: said?.result?.login_session ?? null,
    keeps_running_after_logout: said?.result?.keeps_running_after_logout ?? null,
    wrong_generation: wrong?.error ? `refused: ${wrong.error.message}` : "accepted",
    schema_check: check.exitCode === 0 ? "the same 36 methods, version 0.1.23" : `**failed**: ${(check.stdout.toString() + check.stderr.toString()).trim()}`,
    schema_sha256: new Bun.CryptoHasher("sha256").update(schema.stdout).digest("hex"),
  };
}

/** Builds the terminal proof's harness, as CC-4 says to, and gives its path. */
function buildHarness(): string {
  const pkg = join(ROOT, "tools", "term-harness");
  if (!existsSync(join(pkg, "Package.swift"))) fail("no tools/term-harness here: pass --harness <path> to a built one");
  console.log("herdr-proof: building the harness: swift build --package-path tools/term-harness -c release");
  const built = Bun.spawnSync(["swift", "build", "--package-path", pkg, "-c", "release"], { stdout: "inherit", stderr: "inherit" });
  if (built.exitCode !== 0) fail("the harness did not build");
  const bin = Bun.spawnSync(["swift", "build", "--package-path", pkg, "-c", "release", "--show-bin-path"], { stdout: "pipe" });
  return join(bin.stdout.toString().trim(), "term-harness");
}

async function commandRun(args: string[]): Promise<void> {
  const standIn = args.includes("--stand-in");
  const given = standIn ? undefined : (option(args, "--harness") ?? buildHarness());
  if (given && !existsSync(given)) fail(`no harness at ${given}`);
  const cases = (option(args, "--cases") ?? AUTOMATIC.join(",")).split(",") as CaseName[];
  for (const c of cases) if (!AUTOMATIC.includes(c)) fail(`run does ${AUTOMATIC.join(", ")}; ${c} is done by hand with prepare and resume`);
  const samples = Number(option(args, "--samples") ?? 5);
  const session = option(args, "--session") ?? "cc-for-mac";
  const commit = git(["rev-parse", "--short", "HEAD"]) || "nogit";
  // A change to a tracked file; the untracked files of a task in progress do not count.
  const dirty = git(["status", "--porcelain", "--untracked-files=no"]) ? "-dirty" : "";
  const out = resolve(option(args, "--out") ?? join(ROOT, "build", "herdr-proof"));
  const dir = join(out, `${commit}${dirty}-${utcStamp()}`);
  mkdirSync(join(dir, "logs"), { recursive: true });

  const run: Run = {
    dir,
    started: new Date().toISOString(),
    commit: `${commit}${dirty}`,
    system: systemVersion(),
    arch: process.arch,
    harness: standIn ? STAND_IN : [resolve(given!)],
    stand_in: standIn,
    session,
    samples,
    threshold_ms: THRESHOLD_MS,
    hc: null,
    baseline: {},
    cases: {},
    notes: [],
  };
  console.log(`herdr-proof: writing ${dir}`);
  try {
    run.hc = installHc(join(out, "cache"), { archive: option(args, "--archive"), offline: args.includes("--offline") });
  } catch (error) {
    fail(`the pinned hc did not pass its checks, so nothing ran: ${(error as Error).message}`);
  }
  console.log(`herdr-proof: hc ${run.hc.version} checked: ${run.hc.checks.map((c) => c.check).join(", ")}`);
  writeReplays(dir);
  const ctx = context(run);
  for (const renderer of RENDERERS) {
    run.baseline[renderer] = await measureBaseline(ctx, renderer);
    ctx.baseline[renderer] = run.baseline[renderer];
  }
  writeReport(run);

  let failed = false;
  for (const name of cases) {
    const result: CaseResult = { case: name, status: "done", started: new Date().toISOString(), renderers: {}, notes: [] };
    run.cases[name] = result;
    console.log(`herdr-proof: ${name}`);
    try {
      if (name === "window") {
        const s = scratch(run, "window");
        try {
          await protocolChecks(run, s);
          await windowCase(ctx, result, s);
          run.reach = await reachProbe(ctx, s);
        } finally {
          keepAndStop(run, s, "window");
        }
      } else {
        await appCase(ctx, result, name as "quit" | "kill9", (renderer) => scratch(run, `${name}-${renderer}`));
      }
    } catch (error) {
      result.status = "failed";
      result.error = (error as Error).message;
      failed = true;
    }
    result.finished = new Date().toISOString();
    writeReport(run);
  }
  console.log(`herdr-proof: report at ${join(dir, "report.md")}`);
  console.log("herdr-proof: next, the logout: bun tools/herdr-proof/proof.ts prepare logout " + dir);
  console.log(summaryLine(run));
  process.exit(failed ? 1 : 0);
}

async function commandPrepare(args: string[]): Promise<void> {
  const name = args[0] as CaseName;
  if (!BY_HAND.includes(name)) fail(`prepare takes ${BY_HAND.join(" or ")}`);
  const run = loadRun(args[1] ?? fail("prepare takes a run directory"));
  const pendingPath = join(run.dir, "pending.json");
  if (existsSync(pendingPath)) fail(`a case is already prepared in ${run.dir}: resume it, or clean it`);
  const ctx = context(run);
  const result: CaseResult = { case: name, status: "pending", started: new Date().toISOString(), renderers: {}, notes: [] };
  run.cases[name] = result;
  const s = scratch(run, name);
  try {
    const pending = await prepareByHand(ctx, result, s);
    writeFileSync(pendingPath, `${JSON.stringify(pending, null, 2)}\n`);
  } catch (error) {
    result.status = "failed";
    result.error = (error as Error).message;
    keepAndStop(run, s, name);
    writeReport(run);
    fail(`prepare ${name} failed: ${result.error}`);
  }
  writeReport(run);
  const what = name === "logout" ? "Log out of this Mac user (Apple menu, Log Out), log back in" : "Restart the Mac (Apple menu, Restart), log back in to this user";
  console.log(`herdr-proof: two sessions are running in a scratch core, and their screens are recorded.`);
  console.log(`herdr-proof: ${what}, then, from this repository:`);
  console.log(`    bun tools/herdr-proof/proof.ts resume ${run.dir}`);
}

async function commandResume(args: string[]): Promise<void> {
  const run = loadRun(args[0] ?? fail("resume takes a run directory"));
  const pendingPath = join(run.dir, "pending.json");
  if (!existsSync(pendingPath)) fail(`nothing is prepared in ${run.dir}`);
  const pending: Pending = JSON.parse(readFileSync(pendingPath, "utf8"));
  const result = run.cases[pending.case]!;
  const ctx = context(run);
  // The runtime directory went with /tmp if the Mac restarted: it comes back at the same path.
  const s = pending.scratch;
  mkdirSync(s.runtime, { recursive: true, mode: 0o700 });
  try {
    await resumeByHand(ctx, result, pending, s);
    result.status = "done";
  } catch (error) {
    result.status = "failed";
    result.error = (error as Error).message;
  } finally {
    keepAndStop(run, s, pending.case);
    rmSync(pendingPath);
  }
  result.finished = new Date().toISOString();
  writeReport(run);
  console.log(`herdr-proof: report at ${join(run.dir, "report.md")}`);
  if (pending.case === "logout" && run.cases.reboot?.status !== "done") {
    console.log(`herdr-proof: next, the reboot: bun tools/herdr-proof/proof.ts prepare reboot ${run.dir}`);
  }
  console.log(summaryLine(run));
  process.exit(result.status === "done" ? 0 : 1);
}

function commandClean(args: string[]): void {
  const run = loadRun(args[0] ?? fail("clean takes a run directory"));
  const pendingPath = join(run.dir, "pending.json");
  if (!existsSync(pendingPath)) {
    console.log("herdr-proof: nothing is prepared; nothing to stop");
    return;
  }
  const pending: Pending = JSON.parse(readFileSync(pendingPath, "utf8"));
  mkdirSync(pending.scratch.runtime, { recursive: true, mode: 0o700 });
  keepAndStop(run, pending.scratch, pending.case);
  rmSync(pendingPath);
  const result = run.cases[pending.case];
  if (result) {
    result.status = "failed";
    result.error = "cleaned before it was resumed";
  }
  writeReport(run);
  console.log(`herdr-proof: stopped the ${pending.case} case's scratch core and removed it`);
}

const [command, ...rest] = Bun.argv.slice(2);
switch (command) {
  case "run":
    await commandRun(rest);
    break;
  case "prepare":
    await commandPrepare(rest);
    break;
  case "resume":
    await commandResume(rest);
    break;
  case "report": {
    const run = loadRun(rest[0] ?? fail("report takes a run directory"));
    writeReport(run);
    console.log(summaryLine(run));
    break;
  }
  case "clean":
    commandClean(rest);
    break;
  default:
    fail("usage: proof.ts run [--harness <path> | --stand-in] | prepare logout|reboot <dir> | resume <dir> | report <dir> | clean <dir>");
}
