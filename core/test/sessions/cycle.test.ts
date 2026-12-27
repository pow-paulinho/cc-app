// Hand in, close and send back in the task's own worktree (CC-62, CC-83): the core finds the
// worktree that has the task's branch checked out, with one read-only git command, and runs
// there the one cycle command a close, a send-back or a hand-in is, by the cycle the app names,
// in an environment it builds whole, answering with cycle's words as it printed them: cycle.run
// sets it going, and cycle.wait answers its end. Real worktrees, made with /usr/bin/git, and a
// stand-in cycle that notes its arguments, its folder and its environment, and answers as cycle
// does: a pass, a refusal before the board is asked, and one of the board's.
import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { CYCLE_TEXT, MESSAGE_TYPES, MOVE_TEXT } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import type { Runtime } from "../../src/runtime/index.ts";
import { gitEnv } from "../../src/sessions/binding.ts";
import { type CycleRequest, cycleArgv, cycleEnv, findWorktree, isHandInNote, readWorktrees, runCycle } from "../../src/sessions/cycle.ts";
import { GIT, Programs, type RunOptions } from "../../src/sessions/programs.ts";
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
const PASS = "cycle.wait.result.json";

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
  /** Or what else it does: sleep, end after a second, print more than the core keeps, or end by a signal. */
  acts(mode: "sleep" | "slow" | "loud" | "signal"): void;
  /** What the last run was handed, or null when it did not run. */
  last(): { argv: string[]; cwd: string; env: Record<string, string> } | null;
  /** How many times it ran since it was last told how to answer. */
  runs(): number;
};

/**
 * A stand-in cycle in a folder of its own. Its first line is `#!/usr/bin/env cycle-node`, and
 * cycle-node is beside it, as node is beside an install of cycle: it runs only when the PATH
 * the core gives it starts with cycle's own folder. It notes its arguments, a NUL after each,
 * its folder and the environment it was started with, and a line for each run, then answers as
 * it was told.
 */
function standIn(): StandIn {
  const bin = mkdtempSync(join(root, "bin-"));
  const record = join(bin, "record");
  mkdirSync(record);
  symlinkSync("/bin/sh", join(bin, "cycle-node"));
  const script = [
    "#!/usr/bin/env cycle-node",
    `record='${record}'`,
    'echo ran >> "$record/runs"',
    'printf \'%s\\0\' "$@" > "$record/argv"',
    'pwd -P > "$record/cwd"',
    // The environment this process was started with, as the core gave it: nothing a shell added.
    'tr \'\\0\' \'\\n\' < /proc/$$/environ > "$record/env"',
    'mode=$(cat "$record/mode")',
    'case "$mode" in',
    "  sleep) exec sleep 30 ;;",
    '  slow) sleep 1; echo "slow, and done"; exit 0 ;;',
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
    for (const file of ["argv", "cwd", "env", "finished", "runs"]) rmSync(join(record, file), { force: true });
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
    runs() {
      return existsSync(join(record, "runs")) ? readFileSync(join(record, "runs"), "utf8").split("\n").length - 1 : 0;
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
/** CC-83: a hand-in of CC-52 with `note`. */
const handIn = (note: string, more: Partial<CycleRequest> = {}): CycleRequest => ({
  ...close({}, more),
  action: "task.hand_in",
  fields: { task: "CC-52", note },
});
/** A hand-in's note as the app's field takes it: the final report, under its three headings. */
const NOTE = [
  "## Done",
  "The core runs cycle submit in the task's worktree.",
  "",
  "## Verification",
  "bun test: 1,204 pass.",
  "",
  "## Criteria",
  "1. Met: the note goes as one argument.",
].join("\n");

// --- The fixtures ----------------------------------------------------------------------------

describe("the worktree.find, cycle.run and cycle.wait fixtures", () => {
  for (const method of ["worktree.find", "cycle.run", "cycle.wait"]) {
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

  test("cycle.run's folder holds each request and cycle not set going; cycle.wait's each way cycle ends", () => {
    expect(readdirSync(join(FIXTURES, "cycle.run")).sort()).toEqual([
      "busy.result.json",
      "close.request.json",
      "hand-in.request.json",
      "not-run.result.json",
      "send-back.request.json",
    ]);
    expect(readdirSync(join(FIXTURES, "cycle.wait")).sort()).toEqual([
      "board-refusal.result.json",
      "hand-in-done.result.json",
      "hand-in-refused.result.json",
      "local-refusal.result.json",
      "not-started.result.json",
      "send-back-done.result.json",
      "stopped.result.json",
      "unknown.result.json",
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
  }, 40_000);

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

  test("a worktree on a detached HEAD never has the branch, even at its very commit", async () => {
    const at = git(checkouts.task, "rev-parse", "HEAD").trim();
    git(checkouts.main, "branch", "-q", "task/CC-65-detached", at);
    const detached = join(root, "code", "cc-65-wt");
    git(checkouts.main, "worktree", "add", "-q", "--detach", detached, "task/CC-65-detached");
    expect(await findWorktree(programs, "pow/cc-app", checkouts.main, "task/CC-65-detached")).toMatchObject({
      status: "not_found",
      reason: "no_worktree",
    });
    git(checkouts.main, "worktree", "remove", "--force", detached);
  }, 40_000);

  test("git is /usr/bin/git, from the root, in git's environment, with no fsmonitor and no hook, listing in NUL-separated form", async () => {
    const asked: Array<{ argv: string[]; options: RunOptions }> = [];
    const recording = {
      run: (argv: string[], options: RunOptions) => {
        asked.push({ argv, options });
        return programs.run(argv, options);
      },
    } as unknown as Programs;
    expect(await findWorktree(recording, "pow/cc-app", checkouts.main, BRANCH)).toMatchObject({ status: "found" });
    expect(asked.map(({ argv }) => argv)).toEqual([
      [GIT, "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-C", checkouts.main, "worktree", "list", "--porcelain", "-z"],
    ]);
    expect(asked[0]?.options).toMatchObject({ env: gitEnv(), cwd: "/", timeoutMs: 5000 });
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
  }, 40_000);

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
  beforeEach(() => stand.answers(said(PASS).stdout, "", 0));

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
    stand.answers(said("cycle.wait/send-back-done.result.json").stdout, "", 0);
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

  test("a hand-in: submit, and the note after --note, trimmed, whole, its lines and all, once, in the worktree, in the environment built whole (CC-83)", async () => {
    stand.answers(said("cycle.wait/hand-in-done.result.json").stdout, "", 0);
    const answer = await runCycle(programs, handIn(`\n  ${NOTE}\n\n`), home);
    expect(answer.status).toBe("done");
    const ran = stand.last();
    expect(ran?.argv).toEqual(["submit", "--note", NOTE]);
    expect(stand.runs()).toBe(1);
    expect(ran?.cwd).toBe(checkouts.task);
    expect(ran?.env).toEqual({ HOME: home, PATH: `${dirname(stand.cycle)}:/usr/bin:/bin:/usr/sbin:/sbin`, LC_ALL: "C" });
    expect(cycleArgv("/x/cycle", "task.hand_in", { task: "CC-52", note: ` ${NOTE}\n` })).toEqual(["/x/cycle", "submit", "--note", NOTE]);
  });

  test("a note that starts like a flag, or holds a shell's text, quotes, tabs and lines, is the one argument after --note, as typed (CC-83)", async () => {
    const note = '--close --help\n## Done\n"$(touch /tmp/cc-83-pwned)"; rm -rf ~ `id` \'quoted\' $HOME | cat\n## Verification\n\tdone';
    await runCycle(programs, handIn(note), home);
    expect(stand.last()?.argv).toEqual(["submit", "--note", note]);
    expect(stand.runs()).toBe(1);
    expect(existsSync("/tmp/cc-83-pwned")).toBe(false);
  });

  test("a note as long as the board keeps goes whole, in characters of three bytes each; a longer one, or a blank one, is thrown, nothing run (CC-83)", async () => {
    // The board keeps 20,000 UTF-16 code units of a note (NOTE_MAX); each of these is one, and three bytes.
    expect(MOVE_TEXT.note).toBe(20_000);
    const longest = "✓".repeat(MOVE_TEXT.note);
    await runCycle(programs, handIn(` ${longest}\n`), home);
    expect(stand.last()?.argv).toEqual(["submit", "--note", longest]);
    expect(Buffer.byteLength(stand.last()?.argv[2] ?? "")).toBe(60_000);
    for (const note of [`${longest}✓`, " \n\t ", ""]) {
      stand.answers("ran\n", "", 0);
      await expect(runCycle(programs, handIn(note), home)).rejects.toThrow("a hand-in's note must say something, in at most 20000 characters");
      expect(stand.last()).toBeNull();
    }
    expect(isHandInNote(`  ${longest}\n`)).toBe(true);
    expect(isHandInNote(undefined)).toBe(false);
  });

  test("a value with a NUL, which no argument can carry, is thrown, naming no value, nothing run", async () => {
    for (const request of [handIn("## Done\nthe part after\0a NUL"), sendBack("a reason\0with a NUL")]) {
      stand.answers("ran\n", "", 0);
      const error = await runCycle(programs, request, home).then(
        () => null,
        (thrown: Error) => thrown,
      );
      expect(error?.message).toBe("a value holds a NUL character, which no argument can carry");
      expect(stand.last()).toBeNull();
    }
  });

  test("it starts in the worktree, with HOME, a PATH that starts with cycle's own folder, and the C locale, and nothing else", async () => {
    const answer = await runCycle(programs, close(), home);
    expect(answer.status).toBe("done");
    const ran = stand.last();
    expect(ran?.cwd).toBe(checkouts.task);
    // The stand-in's first line found cycle-node beside it through that PATH.
    expect(ran?.env).toEqual({ HOME: home, PATH: `${dirname(stand.cycle)}:/usr/bin:/bin:/usr/sbin:/sbin`, LC_ALL: "C" });
    expect(cycleEnv("/usr/bin/cycle", "/Users/someone")).toEqual({ HOME: "/Users/someone", PATH: "/usr/bin:/bin:/usr/sbin:/sbin", LC_ALL: "C" });
  });
});

describe("cycle's words come back as it printed them, with how it ended", () => {
  test("a pass: done, its words whole", async () => {
    const pass = said(PASS);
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
    for (const name of ["cycle.wait/local-refusal.result.json", "cycle.wait/board-refusal.result.json"]) {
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

  test("a hand-in the board took, and one it refused: done, or refused with cycle's exit, its words whole (CC-83)", async () => {
    const done = said("cycle.wait/hand-in-done.result.json");
    stand.answers(done.stdout, done.stderr, 0);
    expect(await runCycle(programs, handIn(NOTE), home)).toEqual({
      board: "pow/cc-app",
      action: "task.hand_in",
      status: "done",
      task: "CC-52",
      worktree: checkouts.task,
      stdout: done.stdout,
      stderr: "",
    });
    const refused = said("cycle.wait/hand-in-refused.result.json");
    stand.answers(refused.stdout, refused.stderr, 1);
    expect(await runCycle(programs, handIn(NOTE), home)).toEqual({
      board: "pow/cc-app",
      action: "task.hand_in",
      status: "refused",
      task: "CC-52",
      worktree: checkouts.task,
      exit: 1,
      stdout: refused.stdout,
      stderr: refused.stderr,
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
    // A hand-in no more than a close (CC-83).
    expect(await runCycle(programs, handIn(NOTE, { worktree: checkouts.main }), home)).toMatchObject({
      action: "task.hand_in",
      status: "failed",
      ran: false,
    });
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
    await expect(runCycle(programs, { ...handIn(NOTE), fields: { task: "CC-9", note: NOTE } }, home)).rejects.toThrow(`${BRANCH} does not bind CC-9`);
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

  /**
   * cycle.wait's answer: the end, once cycle ended. 15 s for it, as a machine busy with builds
   * stretches the stand-in's start, and the tests that wait get 40 s (CC-58).
   */
  async function waitFor(run: string, id: number) {
    const line = JSON.stringify({ id, method: "cycle.wait", params: { run }, timeout_ms: 15_000 });
    return (await core.handle(line)) as Record<string, unknown> | null;
  }

  test("cycle.run sets the move going, and cycle.wait answers how it ended, in the protocol's form", async () => {
    const pass = said(PASS);
    stand.answers(pass.stdout, "", 0);
    const started = await ask(3, "cycle.run", { ...close({ evidence: ["https://github.com/pow/cc-app/pull/41"] }) });
    expect(started).toEqual({
      id: 3,
      result: { board: "pow/cc-app", action: "task.close", status: "running", task: "CC-52", worktree: checkouts.task, run: expect.any(String) },
    });
    expect(problems(MESSAGE_TYPES["cycle.run.result"]!, started)).toEqual([]);
    const run = (started as { result: { run: string } }).result.run;
    const ended = await waitFor(run, 4);
    expect(ended).toEqual({
      id: 4,
      result: { run, board: "pow/cc-app", action: "task.close", status: "done", task: "CC-52", worktree: checkouts.task, stdout: pass.stdout, stderr: "" },
    });
    expect(problems(MESSAGE_TYPES["cycle.wait.result"]!, ended)).toEqual([]);
    expect(stand.last()?.argv).toEqual(["verify", "--close", "--evidence", "https://github.com/pow/cc-app/pull/41"]);
    // The answer that carried the end took it.
    expect(await waitFor(run, 5)).toEqual({ id: 5, result: { run, status: "unknown" } });
  }, 40_000);

  test("a hand-in through cycle.run: submit --note once in the worktree, and its end, in the protocol's form (CC-83)", async () => {
    const done = said("cycle.wait/hand-in-done.result.json");
    stand.answers(done.stdout, "", 0);
    const line = { id: 11, method: "cycle.run", params: handIn(NOTE), timeout_ms: 60_000 };
    expect(problems(MESSAGE_TYPES["cycle.run.request"]!, line)).toEqual([]);
    const started = await ask(11, "cycle.run", handIn(NOTE));
    expect(started).toEqual({
      id: 11,
      result: { board: "pow/cc-app", action: "task.hand_in", status: "running", task: "CC-52", worktree: checkouts.task, run: expect.any(String) },
    });
    expect(problems(MESSAGE_TYPES["cycle.run.result"]!, started)).toEqual([]);
    const run = (started as { result: { run: string } }).result.run;
    const ended = await waitFor(run, 12);
    expect(ended).toEqual({
      id: 12,
      result: { run, board: "pow/cc-app", action: "task.hand_in", status: "done", task: "CC-52", worktree: checkouts.task, stdout: done.stdout, stderr: "" },
    });
    expect(problems(MESSAGE_TYPES["cycle.wait.result"]!, ended)).toEqual([]);
    expect(stand.last()?.argv).toEqual(["submit", "--note", NOTE]);
    expect(stand.last()?.cwd).toBe(checkouts.task);
    expect(stand.runs()).toBe(1);
  }, 40_000);

  test("a wait whose time runs out takes nothing: cycle runs on, and the next wait gets its end", async () => {
    stand.acts("slow");
    const started = (await ask(6, "cycle.run", close())) as { result: { run: string } };
    const run = started.result.run;
    expect(await core.handle(JSON.stringify({ id: 7, method: "cycle.wait", params: { run }, timeout_ms: 200 }))).toEqual({
      id: 7,
      error: { code: "timeout", message: "cycle.wait did not finish within 200 ms." },
    });
    expect(await waitFor(run, 8)).toMatchObject({ id: 8, result: { run, status: "done", stdout: "slow, and done\n" } });
  }, 40_000);

  test("a run the core does not hold is unknown", async () => {
    const run = "0f6c7a52-2b2b-4c52-9a52-0000000000aa";
    const answer = await ask(9, "cycle.wait", { run });
    expect(answer).toEqual({ id: 9, result: { run, status: "unknown" } });
    expect(problems(MESSAGE_TYPES["cycle.wait.result"]!, answer)).toEqual([]);
  });

  test("refuses, running nothing, what is not a close, a send-back or a hand-in of the task its branch binds", async () => {
    const base = close();
    for (const params of [
      { ...base, fields: { ...base.fields, task: "CC-9" } },
      { ...base, action: "task.start", fields: { task: "CC-52" } },
      { ...base, action: "task.send_back", fields: { task: "CC-52", reason: "   " } },
      { ...base, action: "task.close", fields: { task: "CC-52", evidence: ["not a link"] } },
      // CC-83: a hand-in with no note, a blank one, one longer than the board keeps, or another move's field.
      { ...base, action: "task.hand_in", fields: { task: "CC-52" } },
      { ...base, action: "task.hand_in", fields: { task: "CC-52", note: " \n " } },
      { ...base, action: "task.hand_in", fields: { task: "CC-52", note: "x".repeat(MOVE_TEXT.note + 1) } },
      { ...base, action: "task.hand_in", fields: { task: "CC-52", note: NOTE, reason: "Again." } },
      { ...base, action: "task.hand_in", fields: { task: "CC-9", note: NOTE } },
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
    // A NUL fits the schema, and no argument can carry it: refused, saying so and not the value.
    for (const params of [handIn("## Done\nthe part after\0a NUL"), sendBack("a reason\0with a NUL")]) {
      stand.answers("ran\n", "", 0);
      expect(await ask(4, "cycle.run", params)).toEqual({
        id: 4,
        error: { code: "invalid_params", message: "a value holds a NUL character, which no argument can carry." },
      });
      expect(stand.last()).toBeNull();
    }
  });

  test("one decision at a time: while cycle runs, neither another run nor a board's write goes", async () => {
    registry.set([{ tenant: "pow", repo: "cc-app", base: "https://dash.commitcycle.com", key: "ccm_0123456789abcdef0123456789abcdef" }]);
    stand.acts("sleep");
    const started = (await ask(5, "cycle.run", close())) as { result: { status: string; run: string } };
    expect(started.result.status).toBe("running");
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
    // A hand-in as cycle waits its turn as well (CC-83).
    expect(await ask(8, "cycle.run", handIn(NOTE))).toMatchObject({
      id: 8,
      result: { action: "task.hand_in", status: "failed", ran: false, message: "Another decision is on its way to a board, so cycle was not run." },
    });
    // The core stops it as it stops: it ran, and may have done it.
    sessions.stop();
    expect(await waitFor(started.result.run, 10)).toMatchObject({
      id: 10,
      result: { status: "failed", ran: true, message: "The core stopped as cycle ran, and ended it. It may have done it first." },
    });
    registry.set([]);
  }, 40_000);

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
    const pass = said(PASS);
    stand.answers(pass.stdout, "", 0);
    const proc = Bun.spawn(command, {
      cwd: root,
      env: { PATH: "/usr/bin:/bin", HOME: home, TMPDIR: tmp, CC_TOKEN: "the core's own", CC_CYCLE_CANARY: "the core's own" },
      stdin: "pipe",
      stdout: "pipe",
      stderr: "pipe",
    });
    let stdout = "";
    const decoder = new TextDecoder();
    const reader = proc.stdout.getReader();
    /** Sends `line`, and reads the core's answers until one has its id. */
    const asked = async (line: Record<string, unknown>) => {
      proc.stdin.write(`${JSON.stringify(line)}\n`);
      await proc.stdin.flush();
      for (;;) {
        const answer = stdout
          .split("\n")
          .filter((text) => text.trim() !== "")
          .map((text) => JSON.parse(text))
          .find((answer) => answer.id === line.id);
        if (answer) return answer;
        const { done, value } = await reader.read();
        if (done) throw new Error("the core ended without answering");
        stdout += decoder.decode(value, { stream: true });
      }
    };
    // 15 s for each answer, as a machine busy with builds stretches the core's start and the
    // stand-in's, and 40 s for the test (CC-58).
    const found = await asked({
      id: 1,
      method: "worktree.find",
      params: { board: "pow/cc-app", checkout: checkouts.main, branch: BRANCH },
      timeout_ms: 15_000,
    });
    expect(found.result).toMatchObject({ status: "found", worktree: checkouts.task });
    const started = await asked({ id: 2, method: "cycle.run", params: close({ evidence: ["https://github.com/pow/cc-app/pull/41"] }), timeout_ms: 15_000 });
    expect(started.result).toMatchObject({ status: "running" });
    const ended = await asked({ id: 3, method: "cycle.wait", params: { run: started.result.run }, timeout_ms: 15_000 });
    expect(ended.result).toMatchObject({ status: "done", stdout: pass.stdout });
    expect(stand.last()?.env).toEqual({ HOME: home, PATH: `${dirname(stand.cycle)}:/usr/bin:/bin:/usr/sbin:/sbin`, LC_ALL: "C" });
    // CC-83: and a hand-in, its note the one argument after --note.
    const done = said("cycle.wait/hand-in-done.result.json");
    stand.answers(done.stdout, "", 0);
    const handedIn = await asked({ id: 4, method: "cycle.run", params: handIn(NOTE), timeout_ms: 15_000 });
    expect(handedIn.result).toMatchObject({ action: "task.hand_in", status: "running" });
    const endedToo = await asked({ id: 5, method: "cycle.wait", params: { run: handedIn.result.run }, timeout_ms: 15_000 });
    expect(endedToo.result).toMatchObject({ action: "task.hand_in", status: "done", stdout: done.stdout });
    await proc.stdin.end();
    await proc.exited;
    const ran = stand.last();
    expect(ran?.argv).toEqual(["submit", "--note", NOTE]);
    expect(ran?.cwd).toBe(checkouts.task);
    expect(stand.runs()).toBe(1);
    expect(ran?.env).toEqual({ HOME: home, PATH: `${dirname(stand.cycle)}:/usr/bin:/bin:/usr/sbin:/sbin`, LC_ALL: "C" });
    rmSync(tmp, { recursive: true, force: true });
  }, 40_000);
});
