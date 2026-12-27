// Close and send back in the task's own worktree (CC-62): the core finds the worktree that has
// the task's branch checked out, with one read-only git command, and runs there the one cycle
// command a close or a send-back is, by the cycle the app names, in an environment it builds
// whole, answering with cycle's words as it printed them. Real worktrees, made with
// /usr/bin/git, and a stand-in cycle that notes its arguments, its folder and its environment,
// and answers as cycle does: a pass, a refusal before the board is asked, and one of the board's.
import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { CYCLE_TEXT, MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import type { Runtime } from "../../src/runtime/index.ts";
import { type CycleRequest, cycleArgv, cycleEnv, findWorktree, readWorktrees, runCycle } from "../../src/sessions/cycle.ts";
import { Programs } from "../../src/sessions/programs.ts";
import { LocalSessions } from "../../src/sessions/sessions.ts";
import { git, makeCheckouts } from "./git-fixtures.ts";

const CORE_DIR = join(import.meta.dir, "..", "..");
const FIXTURES = join(CORE_DIR, "protocol", "fixtures");
const COMPILED = process.env.CC_CORE_BIN;
const root = mkdtempSync(join(tmpdir(), "cc-cycle-"));
const checkouts = makeCheckouts(join(root, "code"));
const BRANCH = "task/CC-52-the-app-keeps-its-own-herdr-core";
const home = join(root, "home");
mkdirSync(home);
const programs = new Programs();

afterAll(() => {
  programs.stop();
  rmSync(root, { recursive: true, force: true });
});

const fixture = (name: string) => JSON.parse(readFileSync(join(FIXTURES, name), "utf8"));
/** What cycle printed in a fixture's answer: the words the stand-in prints. */
const said = (name: string) => fixture(name).result as { stdout: string; stderr: string; exit?: number };

/** A worktree of the board's checkout on a new branch, `change` run in it and committed. */
function worktree(name: string, branch: string, change?: (folder: string) => void): string {
  const folder = join(root, "code", name);
  git(checkouts.main, "worktree", "add", "-q", "-b", branch, folder);
  if (change) {
    change(folder);
    git(folder, "add", "-A");
    git(folder, "commit", "-q", "-m", "change");
  }
  return folder;
}

// --- The stand-in cycle ----------------------------------------------------------------------

type StandIn = {
  cycle: string;
  record: string;
  /** What the next run prints and how it ends. */
  answers(stdout: string, stderr: string, exit: number): void;
  /** Or what else it does: sleep, print more than the core keeps, or end by a signal. */
  acts(mode: "sleep" | "loud" | "signal"): void;
  /** What the last run was handed, or null when it did not run. */
  last(): { argv: string[]; cwd: string; env: Record<string, string> } | null;
};

/**
 * A stand-in cycle in a folder of its own. Its first line is `#!/usr/bin/env cycle-node`, and
 * cycle-node is beside it, as node is beside an install of cycle: it runs only when the PATH
 * the core gives it starts with cycle's own folder. It notes its arguments, a NUL after each,
 * its folder and the environment it was started with, then answers as it was told.
 */
function standIn(): StandIn {
  const bin = mkdtempSync(join(root, "bin-"));
  const record = join(bin, "record");
  mkdirSync(record);
  symlinkSync("/bin/sh", join(bin, "cycle-node"));
  const script = [
    "#!/usr/bin/env cycle-node",
    `record='${record}'`,
    'printf \'%s\\0\' "$@" > "$record/argv"',
    'pwd -P > "$record/cwd"',
    // The environment this process was started with, as the core gave it: nothing a shell added.
    'tr \'\\0\' \'\\n\' < /proc/$$/environ > "$record/env"',
    'mode=$(cat "$record/mode")',
    'case "$mode" in',
    "  sleep) exec sleep 30 ;;",
    '  loud) i=0; while [ $i -lt 2000 ]; do echo "line $i of what cycle printed, past what the core keeps"; i=$((i+1)); done; touch "$record/finished"; exit 0 ;;',
    "  signal) kill -TERM $$ ;;",
    'esac',
    'cat "$record/stdout"',
    'cat "$record/stderr" >&2',
    'exit "$(cat "$record/exit")"',
    "",
  ].join("\n");
  writeFileSync(join(bin, "cycle"), script, { mode: 0o755 });
  const clear = () => {
    for (const file of ["argv", "cwd", "env", "finished"]) rmSync(join(record, file), { force: true });
  };
  return {
    cycle: join(bin, "cycle"),
    record,
    answers(stdout, stderr, exit) {
      clear();
      writeFileSync(join(record, "mode"), "print");
      writeFileSync(join(record, "stdout"), stdout);
      writeFileSync(join(record, "stderr"), stderr);
      writeFileSync(join(record, "exit"), String(exit));
    },
    acts(mode) {
      clear();
      writeFileSync(join(record, "mode"), mode);
    },
    last() {
      if (!existsSync(join(record, "argv"))) return null;
      const argv = readFileSync(join(record, "argv"), "utf8").split("\0").slice(0, -1);
      const env = Object.fromEntries(
        readFileSync(join(record, "env"), "utf8")
          .split("\n")
          .filter((line) => line !== "")
          .map((line) => [line.slice(0, line.indexOf("=")), line.slice(line.indexOf("=") + 1)]),
      );
      return { argv, cwd: readFileSync(join(record, "cwd"), "utf8").trim(), env };
    },
  };
}

const stand = standIn();
const close = (fields: Partial<CycleRequest["fields"]> = {}, more: Partial<CycleRequest> = {}): CycleRequest => ({
  board: "pow/cc-app",
  cycle: stand.cycle,
  checkout: checkouts.main,
  branch: BRANCH,
  worktree: checkouts.task,
  action: "task.close",
  fields: { task: "CC-52", evidence: [], ...fields },
  ...more,
});
const sendBack = (reason: string, more: Partial<CycleRequest> = {}): CycleRequest => ({
  ...close({}, more),
  action: "task.send_back",
  fields: { task: "CC-52", reason },
});

// --- The fixtures ----------------------------------------------------------------------------

describe("the worktree.find and cycle.run fixtures", () => {
  for (const method of ["worktree.find", "cycle.run"]) {
    const files = readdirSync(join(FIXTURES, method)).filter((file) => file.endsWith(".json"));
    test.each(files)(`${method}/%s decodes, and encodes again to the same JSON`, (file) => {
      const value = fixture(join(method, file));
      const schema = MESSAGE_TYPES[`${method}.${file.endsWith(".request.json") ? "request" : "result"}`]!;
      expect(problems(schema, value)).toEqual([]);
      expect(rebuild(schema, value)).toEqual(value);
    });
  }

  test("worktree.find's folder holds an answer for each reason and a failure", () => {
    expect(readdirSync(join(FIXTURES, "worktree.find")).sort()).toEqual([
      "failed.result.json",
      "gone.result.json",
      "no-board.result.json",
      "no-worktree.result.json",
      "not-a-checkout.result.json",
      "other-board.result.json",
      "several.result.json",
    ]);
  });

  test("cycle.run's folder holds each request and each way cycle ends", () => {
    expect(readdirSync(join(FIXTURES, "cycle.run")).sort()).toEqual([
      "board-refusal.result.json",
      "close.request.json",
      "local-refusal.result.json",
      "not-run.result.json",
      "send-back-done.result.json",
      "send-back.request.json",
      "stopped.result.json",
    ]);
  });
});

// --- The worktree ----------------------------------------------------------------------------

describe("the task's worktree is the one that has its branch checked out", () => {
  test("git's porcelain list reads as worktrees, each with its branch, and one it calls prunable", () => {
    const text = [
      "worktree /code/cc-app", "HEAD 1111", "branch refs/heads/main", "",
      "worktree /code/cc-52-wt", "HEAD 2222", "branch refs/heads/task/CC-52-x", "",
      "worktree /code/detached", "HEAD 3333", "detached", "",
      "worktree /code/gone", "HEAD 4444", "branch refs/heads/task/CC-9-y", "prunable gitdir file points to non-existent location", "", "",
    ].join("\0");
    expect(readWorktrees(text)).toEqual([
      { path: "/code/cc-app", branch: "refs/heads/main", prunable: false },
      { path: "/code/cc-52-wt", branch: "refs/heads/task/CC-52-x", prunable: false },
      { path: "/code/detached", prunable: false },
      { path: "/code/gone", branch: "refs/heads/task/CC-9-y", prunable: true },
    ]);
    expect(readWorktrees("HEAD 1111\0")).toBeNull();
    expect(readWorktrees("")).toEqual([]);
  });

  test("found from the board's checkout: the linked worktree on the task's branch, as git names it", async () => {
    expect(await findWorktree(programs, "pow/cc-app", checkouts.main, BRANCH)).toEqual({
      board: "pow/cc-app",
      checkout: checkouts.main,
      branch: BRANCH,
      status: "found",
      worktree: checkouts.task,
    });
    // From the worktree itself too: git lists every worktree of the repository from any.
    expect(await findWorktree(programs, "pow/cc-app", checkouts.task, BRANCH)).toMatchObject({ status: "found", worktree: checkouts.task });
  });

  test("found when the board's checkout itself has the branch checked out", async () => {
    const here = join(root, "here");
    mkdirSync(join(here, ".zones"), { recursive: true });
    git(here, "init", "-q", "-b", "task/CC-64-worked-in-place");
    writeFileSync(join(here, ".zones", "board.json"), '{"tenant": "pow", "repo": "cc-app"}\n');
    git(here, "add", ".");
    git(here, "commit", "-q", "-m", "first");
    expect(await findWorktree(programs, "pow/cc-app", here, "task/CC-64-worked-in-place")).toMatchObject({ status: "found", worktree: here });
  });

  test("no worktree has the branch: not found, so the board is used", async () => {
    expect(await findWorktree(programs, "pow/cc-app", checkouts.main, "task/CC-9-nowhere")).toEqual({
      board: "pow/cc-app",
      checkout: checkouts.main,
      branch: "task/CC-9-nowhere",
      status: "not_found",
      reason: "no_worktree",
    });
    // A prefix of a branch's name is not the branch.
    expect(await findWorktree(programs, "pow/cc-app", checkouts.main, "task/CC-52")).toMatchObject({ reason: "no_worktree" });
  });

  test("a worktree whose folder is gone, one naming another board or none, and two with the branch: not found, saying why", async () => {
    const gone = worktree("cc-63-wt", "task/CC-63-gone");
    rmSync(gone, { recursive: true, force: true });
    expect(await findWorktree(programs, "pow/cc-app", checkouts.main, "task/CC-63-gone")).toMatchObject({
      status: "not_found",
      reason: "gone",
      worktree: gone,
    });

    const other = worktree("cc-60-wt", "task/CC-60-other", (folder) =>
      writeFileSync(join(folder, ".zones", "board.json"), '{"tenant": "pow", "repo": "commitcycle"}\n'),
    );
    expect(await findWorktree(programs, "pow/cc-app", checkouts.main, "task/CC-60-other")).toEqual({
      board: "pow/cc-app",
      checkout: checkouts.main,
      branch: "task/CC-60-other",
      status: "not_found",
      reason: "other_board",
      worktree: other,
      names: "pow/commitcycle",
    });

    const none = worktree("cc-61-wt", "task/CC-61-no-board", (folder) => rmSync(join(folder, ".zones", "board.json")));
    expect(await findWorktree(programs, "pow/cc-app", checkouts.main, "task/CC-61-no-board")).toMatchObject({
      status: "not_found",
      reason: "no_board",
      worktree: none,
    });

    // git checks a branch out twice only when told to: which is the task's own is not its to say.
    const twice = join(root, "code", "cc-52-again");
    git(checkouts.main, "worktree", "add", "-q", "--force", twice, BRANCH);
    expect(await findWorktree(programs, "pow/cc-app", checkouts.main, BRANCH)).toMatchObject({ status: "not_found", reason: "several" });
    git(checkouts.main, "worktree", "remove", "--force", twice);
    expect(await findWorktree(programs, "pow/cc-app", checkouts.main, BRANCH)).toMatchObject({ status: "found", worktree: checkouts.task });
  });

  test("a checkout that is not there, or is not one: not found as no checkout; git that cannot run: failed", async () => {
    for (const path of [join(root, "nothing-here"), checkouts.notRepo]) {
      expect(await findWorktree(programs, "pow/cc-app", path, BRANCH)).toEqual({
        board: "pow/cc-app",
        checkout: path,
        branch: BRANCH,
        status: "not_found",
        reason: "not_a_checkout",
      });
    }
    const stopped = new Programs();
    stopped.stop();
    expect(await findWorktree(stopped, "pow/cc-app", checkouts.main, BRANCH)).toEqual({
      board: "pow/cc-app",
      checkout: checkouts.main,
      branch: BRANCH,
      status: "failed",
      message: "/usr/bin/git could not list the worktrees: not run",
    });
  });

  test("git writes nothing: the repository's files are as they were", async () => {
    const before = git(checkouts.main, "status", "--porcelain", "--ignored");
    const admin = readdirSync(join(checkouts.main, ".git")).sort();
    await findWorktree(programs, "pow/cc-app", checkouts.main, BRANCH);
    expect(git(checkouts.main, "status", "--porcelain", "--ignored")).toBe(before);
    expect(readdirSync(join(checkouts.main, ".git")).sort()).toEqual(admin);
  });
});

// --- cycle -----------------------------------------------------------------------------------

describe("cycle runs once in the worktree, with exactly the move's arguments", () => {
  beforeEach(() => stand.answers(said("cycle.run.result.json").stdout, "", 0));

  test("a close: verify --close, one --evidence for each link in order, and --override once", async () => {
    const answer = await runCycle(
      programs,
      close({ evidence: ["https://github.com/pow/cc-app/pull/41", " https://github.com/pow/cc-app/commit/6d5df08 "], override: "  The formatter moved the two files, not a person.  " }),
      home,
    );
    expect(answer.status).toBe("done");
    expect(stand.last()?.argv).toEqual([
      "verify",
      "--close",
      "--evidence",
      "https://github.com/pow/cc-app/pull/41",
      "--evidence",
      "https://github.com/pow/cc-app/commit/6d5df08",
      "--override",
      "The formatter moved the two files, not a person.",
    ]);
  });

  test("a close with no evidence and no override is verify --close alone", async () => {
    await runCycle(programs, close(), home);
    expect(stand.last()?.argv).toEqual(["verify", "--close"]);
    expect(cycleArgv("/x/cycle", "task.close", { task: "CC-52", evidence: [], override: "  " })).toEqual(["/x/cycle", "verify", "--close"]);
  });

  test("a send-back: start, the task, and --reason with what the person typed", async () => {
    stand.answers(said("cycle.run/send-back-done.result.json").stdout, "", 0);
    const answer = await runCycle(programs, sendBack("  The banner does not dismiss on mobile. "), home);
    expect(answer.status).toBe("done");
    expect(stand.last()?.argv).toEqual(["start", "CC-52", "--reason", "The banner does not dismiss on mobile."]);
  });

  test("a value that looks like a flag, or like a shell's text, is one argument as typed", async () => {
    const reason = '--from-history CC-1 "$(touch /tmp/cc-62-pwned)"; rm -rf ~ `id`';
    await runCycle(programs, sendBack(reason), home);
    expect(stand.last()?.argv).toEqual(["start", "CC-52", "--reason", reason]);
    expect(existsSync("/tmp/cc-62-pwned")).toBe(false);
  });

  test("it starts in the worktree, with HOME and a PATH that starts with cycle's own folder, and nothing else", async () => {
    const answer = await runCycle(programs, close(), home);
    expect(answer.status).toBe("done");
    const ran = stand.last();
    expect(ran?.cwd).toBe(checkouts.task);
    // The stand-in's first line found cycle-node beside it through that PATH.
    expect(ran?.env).toEqual({ HOME: home, PATH: `${dirname(stand.cycle)}:/usr/bin:/bin:/usr/sbin:/sbin` });
    expect(cycleEnv("/usr/bin/cycle", "/Users/someone")).toEqual({ HOME: "/Users/someone", PATH: "/usr/bin:/bin:/usr/sbin:/sbin" });
  });
});

describe("cycle's words come back as it printed them, with how it ended", () => {
  test("a pass: done, its words whole", async () => {
    const pass = said("cycle.run.result.json");
    stand.answers(pass.stdout, pass.stderr, 0);
    expect(await runCycle(programs, close({ evidence: ["https://github.com/pow/cc-app/pull/41"] }), home)).toEqual({
      board: "pow/cc-app",
      action: "task.close",
      status: "done",
      task: "CC-52",
      worktree: checkouts.task,
      stdout: pass.stdout,
      stderr: "",
    });
  });

  test("a refusal before the board was asked, and one of the board's: refused, with cycle's exit and its words whole", async () => {
    for (const name of ["cycle.run/local-refusal.result.json", "cycle.run/board-refusal.result.json"]) {
      const refusal = said(name);
      stand.answers(refusal.stdout, refusal.stderr, 1);
      expect(await runCycle(programs, close(), home)).toEqual({
        board: "pow/cc-app",
        action: "task.close",
        status: "refused",
        task: "CC-52",
        worktree: checkouts.task,
        exit: 1,
        stdout: refusal.stdout,
        stderr: refusal.stderr,
      });
    }
    // A send-back cycle refuses says so on stdout, as cycle start does.
    stand.answers("\nCC-52 cannot go back: it is not In Review.\n\n", "", 1);
    expect(await runCycle(programs, sendBack("Again."), home)).toMatchObject({
      status: "refused",
      exit: 1,
      stdout: "\nCC-52 cannot go back: it is not In Review.\n\n",
      stderr: "",
    });
  });

  test("a key in what it printed is cut out, as everywhere", async () => {
    stand.answers("token ccm_0123456789abcdef0123456789abcdef\n", "", 0);
    expect(await runCycle(programs, close(), home)).toMatchObject({ status: "done", stdout: "token ccm_[redacted]\n" });
  });

  test("more than the core keeps: cycle runs to its end, the start comes back whole, and cut says the rest was dropped", async () => {
    stand.acts("loud");
    const answer = await runCycle(programs, close(), home);
    expect(answer).toMatchObject({ status: "done", cut: true });
    expect(existsSync(join(stand.record, "finished"))).toBe(true);
    const stdout = (answer as { stdout: string }).stdout;
    expect(stdout.length).toBeLessThanOrEqual(CYCLE_TEXT.printed);
    expect(stdout.startsWith("line 0 of what cycle printed, past what the core keeps\nline 1 of")).toBe(true);
    // Lines in order, none skipped: what is kept is the start, whole.
    const lines = stdout.split("\n").slice(0, -1);
    expect(lines.every((line, index) => line === `line ${index} of what cycle printed, past what the core keeps`)).toBe(true);
  });

  test("cycle that does not end is stopped at its limit: failed, it ran, and may have done it", async () => {
    stand.acts("sleep");
    const answer = await runCycle(programs, close(), home, { timeoutMs: 300 });
    expect(answer).toEqual({
      board: "pow/cc-app",
      action: "task.close",
      status: "failed",
      task: "CC-52",
      worktree: checkouts.task,
      ran: true,
      message: "cycle did not end within 0.3 s, so the core stopped it. It may have done it first.",
      stdout: "",
      stderr: "",
    });
  });

  test("cycle ended by a signal: failed, it ran, and may have done it", async () => {
    stand.acts("signal");
    expect(await runCycle(programs, close(), home)).toMatchObject({
      status: "failed",
      ran: true,
      message: "cycle was ended by SIGTERM before it finished. It may have done it first.",
    });
  });
});

describe("cycle runs only in the worktree the person confirmed, while it is still the task's", () => {
  beforeEach(() => stand.answers("ran\n", "", 0));

  test("a worktree that no longer has the branch: failed, nothing run", async () => {
    const elsewhere = await runCycle(programs, close({}, { worktree: checkouts.main }), home);
    expect(elsewhere).toEqual({
      board: "pow/cc-app",
      action: "task.close",
      status: "failed",
      task: "CC-52",
      worktree: checkouts.main,
      ran: false,
      message: `${checkouts.main} is no longer the worktree with ${BRANCH} checked out in it, so cycle was not run.`,
    });
    expect(stand.last()).toBeNull();
    // Nor in a worktree that names another board.
    expect(await runCycle(programs, close({}, { board: "pow/commitcycle" }), home)).toMatchObject({ status: "failed", ran: false });
    expect(stand.last()).toBeNull();
  });

  test("no HOME, where cycle keeps the login: failed, nothing run", async () => {
    expect(await runCycle(programs, close(), undefined)).toMatchObject({ status: "failed", ran: false });
    expect(stand.last()).toBeNull();
  });

  test("a cycle that is not there: failed, not run, saying why", async () => {
    const missing = join(root, "missing", "cycle");
    const answer = await runCycle(programs, close({}, { cycle: missing }), home);
    expect(answer).toMatchObject({ status: "failed", ran: false });
    expect((answer as { message: string }).message).toStartWith("cycle could not be started: ");
  });

  test("a branch that binds another task, or a program not named cycle: thrown, nothing run", async () => {
    await expect(runCycle(programs, close({ task: "CC-9" }), home)).rejects.toThrow(`${BRANCH} does not bind CC-9`);
    await expect(runCycle(programs, close({}, { cycle: "/bin/sh" }), home)).rejects.toThrow("cycle must be an absolute path");
    expect(stand.last()).toBeNull();
  });
});

// --- Through the core's dispatch -------------------------------------------------------------

describe("worktree.find and cycle.run through the core's dispatch", () => {
  const fetched: string[] = [];
  const runtime: Runtime = {
    fetch: (url) => {
      fetched.push(String(url));
      return Promise.reject(new Error("no network here"));
    },
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms) => Bun.sleep(ms),
    log: () => {},
  };
  const client = new BoardClient(runtime);
  const registry = new Registry(client, runtime);
  const tmp = mkdtempSync("/tmp/ccy-");
  const sessions = new LocalSessions(runtime, { env: { HOME: home, TMPDIR: tmp } });
  const core = new Core(runtime, client, registry, undefined, undefined, undefined, undefined, undefined, undefined, undefined, sessions);
  const ask = (id: number, method: string, params: unknown) => core.handle(JSON.stringify({ id, method, params, timeout_ms: 60_000 }));
  afterAll(() => {
    core.abortAll();
    sessions.stop();
    rmSync(tmp, { recursive: true, force: true });
  });
  beforeEach(() => stand.answers("ran\n", "", 0));

  test("worktree.find answers in the protocol's form, for a board the core holds no key for", async () => {
    const found = await ask(1, "worktree.find", { board: "pow/cc-app", checkout: checkouts.main, branch: BRANCH });
    expect(found).toEqual({
      id: 1,
      result: { board: "pow/cc-app", checkout: checkouts.main, branch: BRANCH, status: "found", worktree: checkouts.task },
    });
    expect(problems(MESSAGE_TYPES["worktree.find.result"]!, found)).toEqual([]);
    const missed = await ask(2, "worktree.find", { board: "pow/cc-app", checkout: checkouts.main, branch: "task/CC-9-nowhere" });
    expect(problems(MESSAGE_TYPES["worktree.find.result"]!, missed)).toEqual([]);
    expect(missed).toMatchObject({ result: { status: "not_found", reason: "no_worktree" } });
  });

  test("cycle.run runs the move, and answers in the protocol's form", async () => {
    const pass = said("cycle.run.result.json");
    stand.answers(pass.stdout, "", 0);
    const answer = await ask(3, "cycle.run", { ...close({ evidence: ["https://github.com/pow/cc-app/pull/41"] }) });
    expect(answer).toEqual({
      id: 3,
      result: { board: "pow/cc-app", action: "task.close", status: "done", task: "CC-52", worktree: checkouts.task, stdout: pass.stdout, stderr: "" },
    });
    expect(problems(MESSAGE_TYPES["cycle.run.result"]!, answer)).toEqual([]);
    expect(stand.last()?.argv).toEqual(["verify", "--close", "--evidence", "https://github.com/pow/cc-app/pull/41"]);
  });

  test("refuses, running nothing, what is not a close or a send-back of the task its branch binds", async () => {
    const base = close();
    for (const params of [
      { ...base, fields: { ...base.fields, task: "CC-9" } },
      { ...base, action: "task.start", fields: { task: "CC-52" } },
      { ...base, action: "task.send_back", fields: { task: "CC-52", reason: "   " } },
      { ...base, action: "task.close", fields: { task: "CC-52", evidence: ["not a link"] } },
      { ...base, cycle: "/bin/sh" },
      { ...base, cycle: "cycle" },
      { ...base, worktree: "code/cc-52-wt" },
      { ...base, branch: "main" },
      { ...base, extra: 1 },
    ]) {
      stand.answers("ran\n", "", 0);
      expect(await ask(4, "cycle.run", params)).toMatchObject({ id: 4, error: { code: "invalid_params" } });
      expect(stand.last()).toBeNull();
    }
  });

  test("one decision at a time: while cycle runs, neither another run nor a board's write goes", async () => {
    registry.set([{ tenant: "pow", repo: "cc-app", base: "https://dash.commitcycle.com", key: "ccm_0123456789abcdef0123456789abcdef" }]);
    stand.acts("sleep");
    const running = ask(5, "cycle.run", close());
    await Bun.sleep(300);
    expect(await ask(6, "cycle.run", sendBack("Again."))).toEqual({
      id: 6,
      result: {
        board: "pow/cc-app",
        action: "task.send_back",
        status: "failed",
        task: "CC-52",
        worktree: checkouts.task,
        ran: false,
        message: "Another decision is on its way to a board, so cycle was not run.",
      },
    });
    expect(
      await ask(7, "board.write", { board: "pow/cc-app", action: "task.send_back", fields: { task: "CC-52", reason: "Again." } }),
    ).toMatchObject({ result: { status: "failed", sent: false, message: "Another decision is on its way to a board, so nothing was sent." } });
    // The core stops it as it stops: it ran, and may have done it.
    sessions.stop();
    expect(await running).toMatchObject({ id: 5, result: { status: "failed", ran: true } });
    registry.set([]);
  });

  test("starts none of the sessions' sources, and asks the board nothing", () => {
    expect(sessions.socket).toBeUndefined();
    expect(sessions.herdrProcess).toBeUndefined();
    expect(readdirSync(tmp)).toEqual([]);
    expect(fetched).toEqual([]);
  });
});

// --- The core as the app runs it -------------------------------------------------------------

describe(COMPILED ? `cycle.run from the compiled core (${COMPILED})` : "cycle.run from the core run from source", () => {
  test("finds the worktree and runs cycle there, with nothing of the core's own environment", async () => {
    const command = COMPILED ? [COMPILED] : [process.execPath, join(CORE_DIR, "src", "main.ts")];
    const tmp = mkdtempSync("/tmp/ccy-");
    const pass = said("cycle.run.result.json");
    stand.answers(pass.stdout, "", 0);
    const proc = Bun.spawn(command, {
      cwd: root,
      env: { PATH: "/usr/bin:/bin", HOME: home, TMPDIR: tmp, CC_TOKEN: "the core's own", CC_CYCLE_CANARY: "the core's own" },
      stdin: "pipe",
      stdout: "pipe",
      stderr: "pipe",
    });
    const lines = [
      { id: 1, method: "worktree.find", params: { board: "pow/cc-app", checkout: checkouts.main, branch: BRANCH } },
      { id: 2, method: "cycle.run", params: close({ evidence: ["https://github.com/pow/cc-app/pull/41"] }), timeout_ms: 60_000 },
    ];
    proc.stdin.write(`${lines.map((line) => JSON.stringify(line)).join("\n")}\n`);
    await proc.stdin.flush();
    let stdout = "";
    const decoder = new TextDecoder();
    const reader = proc.stdout.getReader();
    while (stdout.split("\n").filter((line) => line.trim() !== "").length < 2) {
      const { done, value } = await reader.read();
      if (done) break;
      stdout += decoder.decode(value, { stream: true });
    }
    await proc.stdin.end();
    await proc.exited;
    const answers = stdout.trim().split("\n").map((line) => JSON.parse(line));
    expect(answers.find((answer) => answer.id === 1)?.result).toMatchObject({ status: "found", worktree: checkouts.task });
    expect(answers.find((answer) => answer.id === 2)?.result).toMatchObject({ status: "done", stdout: pass.stdout });
    expect(stand.last()?.env).toEqual({ HOME: home, PATH: `${dirname(stand.cycle)}:/usr/bin:/bin:/usr/sbin:/sbin` });
    rmSync(tmp, { recursive: true, force: true });
  }, 30_000);
});
