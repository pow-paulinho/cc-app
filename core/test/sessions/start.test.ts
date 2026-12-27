// Starting a scoped task's session through the gate (CC-60), against a scratch origin made with
// git, a stand-in cycle that records how it was run and answers as cycle start does, and a
// stand-in herdr-core that records the terminal it is asked for. The last part asks a scratch
// core of Linux's hc 0.1.23, named by CC_HC_BIN, for the terminal, and is skipped without it.
//
// The stand-ins read their own environment from /proc, as the kernel handed it to them: Linux's.
import { afterAll, describe, expect, test } from "bun:test";
import {
  chmodSync,
  copyFileSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  realpathSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir, userInfo } from "node:os";
import { dirname, join } from "node:path";
import type { HookMessage } from "../../src/hook/message.ts";
import { MESSAGE_TYPES, params as PARAMS } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import type { Runtime } from "../../src/runtime/index.ts";
import { HERDR_CALLS, type HerdrClient, herdrEnv, herdrHome, RUN_METHOD, runRequest, type TerminalStart } from "../../src/sessions/herdr.ts";
import { Programs, type Ran, type RunOptions } from "../../src/sessions/programs.ts";
import { LocalSessions, type SessionsView } from "../../src/sessions/sessions.ts";
import { agentSocket, fetchEnv, hookSettings, type StartHost, type StartParams, startSession, worktreeOf } from "../../src/sessions/start.ts";
import { git } from "./git-fixtures.ts";

const REPO = join(import.meta.dir, "..", "..", "..");
// Every path the start reads back from git is free of links: so is the test's.
const root = realpathSync(mkdtempSync(join(tmpdir(), "cc-start-")));
const opened: LocalSessions[] = [];
afterAll(() => {
  for (const sessions of opened) sessions.stop();
  rmSync(root, { recursive: true, force: true });
});

const home = join(root, "home");
mkdirSync(home);
const me = userInfo().username;
const SYSTEM = "/usr/bin:/bin:/usr/sbin:/sbin";
const BOARD = "pow/cc-app";

// --- What each step must be, written out ------------------------------------------------

const GIT = "/usr/bin/git";
const SAFE = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"];
const checkArgv = (path: string) => [GIT, ...SAFE, "-C", path, "rev-parse", "--show-toplevel", "--show-prefix"];
const FETCH_ARGV = [GIT, ...SAFE, "-c", "maintenance.auto=false", "fetch", "origin", "main"];
const addArgv = (worktree: string) => [GIT, ...SAFE, "worktree", "add", "--detach", worktree, "origin/main"];
const bindingArgv = (worktree: string) => [
  [GIT, ...SAFE, "-C", worktree, "rev-parse", "--show-toplevel"],
  [GIT, ...SAFE, "-C", worktree, "symbolic-ref", "--short", "-q", "HEAD"],
];
const HELD_ARGV = [GIT, ...SAFE, "rev-parse", "--verify", "-q", "refs/remotes/origin/main^{commit}"];
/** Every git but the fetch: none of the person's settings. */
const GIT_ENV = {
  PATH: "/usr/bin:/bin",
  LC_ALL: "C",
  GIT_CONFIG_NOSYSTEM: "1",
  GIT_CONFIG_GLOBAL: "/dev/null",
  GIT_TERMINAL_PROMPT: "0",
  GIT_OPTIONAL_LOCKS: "0",
  GIT_PAGER: "cat",
  HOME: "/var/empty",
};

const coreEnv = { HOME: home, TMPDIR: join(root, "tmp"), LANG: "C.UTF-8", SSH_AUTH_SOCK: "/private/tmp/com.apple.launchd.x/Listeners" };
/** The fetch: the person's own settings, through their HOME, and the ssh agent's socket. */
const FETCH_ENV = { PATH: "/usr/bin:/bin", LC_ALL: "C", GIT_TERMINAL_PROMPT: "0", GIT_OPTIONAL_LOCKS: "0", HOME: home, SSH_AUTH_SOCK: coreEnv.SSH_AUTH_SOCK };

// --- A stand-in cycle, where npm puts one, with node beside it --------------------------

const cycleBin = join(root, "npm-bin");
mkdirSync(cycleBin);
// npm's cycle starts through `#!/usr/bin/env node`, and node is beside it: here, node is /bin/sh.
symlinkSync("/bin/sh", join(cycleBin, "node"));
const cycle = join(cycleBin, "cycle");
const cycleRecord = join(root, "cycle-record");
const cycleMode = join(root, "cycle-mode");
const refusalFile = join(root, "cycle-refusal");
writeFileSync(
  cycle,
  `#!/usr/bin/env node
# A stand-in cycle (CC-60's tests): it records how it was run, then answers as cycle start does.
mkdir -p '${cycleRecord}'
printf '%s\\n' "$@" > '${cycleRecord}/argv'
pwd -P > '${cycleRecord}/cwd'
tr '\\0' '\\n' < /proc/$$/environ > '${cycleRecord}/env'
case "$(cat '${cycleMode}')" in
pass)
  git checkout -q -b "task/$2-start-a-session" || exit 1
  printf '# %s, as cycle start writes it\\n' "$2" > CLAUDE.local.md
  printf '\\n%s is In Progress on \`%s\`\\n' "$2" "task/$2-start-a-session"
  exit 0 ;;
refuse)
  cat '${refusalFile}'
  exit 1 ;;
signed-out)
  printf 'Not signed in: run \`cycle login\`.\\n' >&2
  exit 1 ;;
esac
exit 2
`,
  { mode: 0o755 },
);
const CYCLE_ENV = { PATH: `${cycleBin}:${SYSTEM}`, HOME: home, TMPDIR: coreEnv.TMPDIR, LANG: "C.UTF-8", USER: me, LOGNAME: me };

/** cycle's own words when the gate refuses, as it prints them. */
const REFUSAL = [
  "",
  "CC-64 was not started:",
  "",
  "  acceptance_criteria — the task names no criterion the gate can check",
  "",
  "The task is in Todo, and this shell is now on `task/CC-64-start-a-session` — the branch its grant binds when it starts.",
  "Fix what the gate named (approvals go through the board), then re-run it: `cycle start CC-64`.",
  "",
  "",
].join("\n");

function cycleAnswers(mode: "pass" | "refuse" | "signed-out"): void {
  writeFileSync(cycleMode, mode);
  rmSync(cycleRecord, { recursive: true, force: true });
}

function lines(path: string): string[] {
  return readFileSync(path, "utf8")
    .split("\n")
    .filter((line) => line !== "");
}

function envOf(path: string): Record<string, string> {
  return Object.fromEntries(lines(path).map((line) => [line.slice(0, line.indexOf("=")), line.slice(line.indexOf("=") + 1)]));
}

/** How the stand-in cycle was run, from inside it; undefined when it was not. */
function cycleRan(): { argv: string[]; cwd: string; env: Record<string, string> } | undefined {
  if (!existsSync(join(cycleRecord, "env"))) return undefined;
  return { argv: lines(join(cycleRecord, "argv")), cwd: lines(join(cycleRecord, "cwd"))[0]!, env: envOf(join(cycleRecord, "env")) };
}

// --- claude, which the stand-in herdr-core never runs; the scratch one does, below --------

const claudeBin = join(root, "claude-bin");
mkdirSync(claudeBin);
const claude = join(claudeBin, "claude");
const claudeRecord = join(root, "claude-record");
writeFileSync(
  claude,
  `#!/bin/sh
# A stand-in claude (CC-60's tests): it records how herdr-core ran it, then waits as a session does.
mkdir -p '${claudeRecord}'
printf '%s\\n' "$@" > '${claudeRecord}/argv'
pwd -P > '${claudeRecord}/cwd'
tr '\\0' '\\n' < /proc/$$/environ > '${claudeRecord}/env'
echo $$ > '${claudeRecord}/pid.tmp' && mv '${claudeRecord}/pid.tmp' '${claudeRecord}/pid'
exec /bin/sleep 300
`,
  { mode: 0o755 },
);
const HOOK = "/Applications/CC for Mac.app/Contents/MacOS/cc-hook";
const SOCKET = "/var/folders/xy/abc/T/cc-for-mac/hook.sock";
const CLAUDE_ARGV_ENV = [
  `PATH=${claudeBin}:${cycleBin}:${SYSTEM}`,
  "SHELL=/bin/zsh",
  "TERM=xterm-256color",
  "COLORTERM=truecolor",
  `HOME=${home}`,
  `TMPDIR=${coreEnv.TMPDIR}`,
  "LANG=C.UTF-8",
  `USER=${me}`,
  `LOGNAME=${me}`,
];
const CLAUDE_ENV = Object.fromEntries(CLAUDE_ARGV_ENV.map((pair) => [pair.slice(0, pair.indexOf("=")), pair.slice(pair.indexOf("=") + 1)]));

// --- A scratch origin, and the board's checkout cloned from it -----------------------------

type Scratch = { origin: string; checkout: string; first: string; tip: string };

/**
 * A bare origin on main whose .zones/board.json names pow/cc-app, the board's checkout cloned
 * from it, and then a commit pushed to origin that the checkout has not fetched: `first` is the
 * checkout's origin/main, `tip` origin's own.
 */
function scratchOrigin(name: string): Scratch {
  const at = join(root, name);
  mkdirSync(at);
  const origin = join(at, "origin.git");
  git(at, "init", "-q", "--bare", "-b", "main", origin);
  const seed = join(at, "seed");
  git(at, "clone", "-q", origin, seed);
  mkdirSync(join(seed, ".zones"));
  writeFileSync(join(seed, ".zones", "board.json"), '{"api_url": "https://dash.commitcycle.com", "tenant": "pow", "repo": "cc-app"}\n');
  writeFileSync(join(seed, "README.md"), "scratch\n");
  git(seed, "add", ".");
  git(seed, "commit", "-q", "-m", "first");
  git(seed, "push", "-q", "origin", "HEAD:main");
  mkdirSync(join(at, "code"));
  const checkout = join(at, "code", "cc-app");
  git(join(at, "code"), "clone", "-q", origin, checkout);
  writeFileSync(join(seed, "FETCHED.md"), "only origin has this, until a fetch\n");
  git(seed, "add", ".");
  git(seed, "commit", "-q", "-m", "second");
  git(seed, "push", "-q", "origin", "HEAD:main");
  return { origin, checkout, first: git(checkout, "rev-parse", "refs/remotes/origin/main").trim(), tip: git(seed, "rev-parse", "HEAD").trim() };
}

// --- The start's host: what it runs, recorded, and a stand-in herdr-core -------------------

type Run = { argv: string[]; env: Record<string, string>; cwd?: string; timeoutMs: number };

/** Runs each program as the core does, and records it. */
class RecordingPrograms extends Programs {
  readonly runs: Run[] = [];
  override run(argv: string[], options: RunOptions): Promise<Ran> {
    this.runs.push({ argv, env: options.env, cwd: options.cwd, timeoutMs: options.timeoutMs });
    return super.run(argv, options);
  }
}

/** A herdr-core that records the terminal it is asked for, and answers with one, or refuses. */
function standInHerdr(refusal?: string) {
  const asked: TerminalStart[] = [];
  const client = {
    startTerminal: async (start: TerminalStart) => {
      asked.push(start);
      if (refusal !== undefined) throw new Error(refusal);
      return { address: "t9" };
    },
  } as unknown as HerdrClient;
  return { client, asked };
}

function hostOf(programs: Programs, herdr: HerdrClient, more: Partial<StartHost> = {}): StartHost {
  return {
    programs,
    env: coreEnv,
    platform: "darwin",
    hook: () => HOOK,
    socket: async () => SOCKET,
    herdr: async () => herdr,
    sessionIn: async () => undefined,
    monotonic: () => performance.now(),
    ...more,
  };
}

const paramsOf = (scratch: Scratch, task: string, more: Partial<StartParams> = {}): StartParams => ({
  board: BOARD,
  task,
  checkout: scratch.checkout,
  claude,
  cycle,
  ...more,
});

const labelsOf = (task: string) => ({ "cc-for-mac": "session", "cc-for-mac.board": BOARD, "cc-for-mac.task": task });

// --- A start ---------------------------------------------------------------------------

describe("a start", () => {
  test("fetches origin's main, cuts the worktree from it, passes the gate and asks herdr-core for claude: each step's argv and environment exactly", async () => {
    const scratch = scratchOrigin("start");
    cycleAnswers("pass");
    const programs = new RecordingPrograms();
    const herdr = standInHerdr();
    const worktree = join(dirname(scratch.checkout), "cc-app-CC-60");
    expect(worktreeOf(scratch.checkout, "CC-60")).toBe(worktree);

    const answer = await startSession(hostOf(programs, herdr.client), paramsOf(scratch, "CC-60"));

    expect(answer).toEqual({
      board: BOARD,
      task: "CC-60",
      status: "started",
      worktree,
      terminal: "t9",
      branch: "task/CC-60-start-a-session",
      printed: "\nCC-60 is In Progress on `task/CC-60-start-a-session`\n",
    });
    // Exactly these programs, in this order: the checkout's check, the three steps, and the branch read after the gate.
    expect(programs.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout), FETCH_ARGV, addArgv(worktree), [cycle, "start", "CC-60"], ...bindingArgv(worktree)]);
    const [, fetch, add, gate, ...after] = programs.runs;
    expect(fetch!.env).toEqual(FETCH_ENV);
    expect(fetch!.cwd).toBe(scratch.checkout);
    expect(fetch!.timeoutMs).toBeLessThanOrEqual(30_000);
    expect(add!.env).toEqual(GIT_ENV);
    expect(add!.cwd).toBe(scratch.checkout);
    expect(add!.timeoutMs).toBeLessThanOrEqual(20_000);
    expect(gate!.env).toEqual(CYCLE_ENV);
    expect(gate!.cwd).toBe(worktree);
    expect(gate!.timeoutMs).toBeLessThanOrEqual(40_000);
    for (const run of after) expect(run.env).toEqual(GIT_ENV);

    // The stand-in saw the same from inside: its env shebang found node in cycle's own folder,
    // and nothing else of the core's environment reached it, the ssh agent's socket least.
    expect(cycleRan()).toEqual({ argv: ["start", "CC-60"], cwd: worktree, env: CYCLE_ENV });

    // Cut from origin's main as fetched: the commit the checkout did not have before.
    expect(scratch.tip).not.toBe(scratch.first);
    expect(git(worktree, "rev-parse", "HEAD").trim()).toBe(scratch.tip);
    expect(readFileSync(join(worktree, "CLAUDE.local.md"), "utf8")).toBe("# CC-60, as cycle start writes it\n");
    // The checkout itself is as it was: the fetch moved its origin/main, and nothing else.
    expect(git(scratch.checkout, "status", "--porcelain")).toBe("");
    expect(git(scratch.checkout, "rev-parse", "HEAD").trim()).toBe(scratch.first);
    expect(git(scratch.checkout, "rev-parse", "refs/remotes/origin/main").trim()).toBe(scratch.tip);

    // herdr-core is asked for claude in the worktree, by its path, with the hooks in --settings,
    // the environment built whole, and the labels that say CC started it.
    const settings = hookSettings(HOOK, SOCKET);
    expect(herdr.asked).toEqual([{ program: claude, args: ["--settings", settings], env: CLAUDE_ENV, cwd: worktree, labels: labelsOf("CC-60") }]);
    // The request herdr-core gets: /usr/bin/env -i, exactly these variables, then claude and its two arguments.
    expect(runRequest(herdr.asked[0]!)).toEqual({
      method: RUN_METHOD,
      params: {
        argv: ["/usr/bin/env", "-i", ...CLAUDE_ARGV_ENV, claude, "--settings", settings],
        cwd: worktree,
        labels: labelsOf("CC-60"),
        no_parent: true,
        no_notify: true,
      },
    });
  }, 30_000);

  test("the hooks in --settings are CC-9's, in exec form, with the core's socket as cc-hook's one argument, and nothing else", () => {
    const handler = { type: "command", command: HOOK, args: [SOCKET], timeout: 2, async: true };
    const group = { hooks: [handler] };
    expect(JSON.parse(hookSettings(HOOK, SOCKET))).toEqual({
      hooks: {
        SessionStart: [group],
        UserPromptSubmit: [group],
        PreToolUse: [
          { matcher: "AskUserQuestion", hooks: [handler] },
          { matcher: "ExitPlanMode", hooks: [handler] },
        ],
        PermissionRequest: [group],
        PostToolUse: [group],
        PostToolUseFailure: [group],
        Notification: [
          { matcher: "permission_prompt", hooks: [handler] },
          { matcher: "idle_prompt", hooks: [handler] },
          { matcher: "elicitation_dialog", hooks: [handler] },
        ],
        Elicitation: [group],
        Stop: [group],
        StopFailure: [group],
        // Interrupt ignores async, so it goes without.
        Interrupt: [{ hooks: [{ type: "command", command: HOOK, args: [SOCKET], timeout: 2 }] }],
        SessionEnd: [group],
      },
    });
    // One argument on one line: a JSON string with no line in it.
    expect(hookSettings(HOOK, SOCKET)).not.toContain("\n");
  });

  test("a worktree folder that is there already, or anything else at its path, is refused before anything runs, and is kept", async () => {
    const scratch = scratchOrigin("there");
    cycleAnswers("pass");
    const kinds: [string, (path: string) => void][] = [
      ["CC-61", (path) => mkdirSync(path)],
      ["CC-62", (path) => writeFileSync(path, "a file\n")],
      ["CC-63", (path) => symlinkSync("/nowhere/at/all", path)],
    ];
    for (const [task, make] of kinds) {
      const worktree = worktreeOf(scratch.checkout, task);
      make(worktree);
      const programs = new RecordingPrograms();
      const herdr = standInHerdr();
      const answer = await startSession(hostOf(programs, herdr.client), paramsOf(scratch, task));
      expect(answer).toEqual({
        board: BOARD,
        task,
        status: "refused",
        step: "check",
        reason: "worktree_exists",
        message: `Something is already at ${task}'s worktree. CC cuts a session's worktree only where nothing is, and never removes one.`,
        worktree,
      });
      // Only the checkout's check ran: no fetch, no worktree, no cycle, no claude.
      expect(programs.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout)]);
      expect(cycleRan()).toBeUndefined();
      expect(herdr.asked).toEqual([]);
      expect(lstatSync(worktree)).toBeTruthy();
    }
    expect(git(scratch.checkout, "rev-parse", "refs/remotes/origin/main").trim()).toBe(scratch.first);
  }, 30_000);

  test("a checkout that already holds a session is refused before anything runs, a start or a start again", async () => {
    const scratch = scratchOrigin("holds");
    cycleAnswers("pass");
    for (const again of [false, true]) {
      const programs = new RecordingPrograms();
      const herdr = standInHerdr();
      const asked: string[] = [];
      const host = hostOf(programs, herdr.client, {
        sessionIn: async (folder) => {
          asked.push(folder);
          return "a-session-working-there";
        },
      });
      const answer = await startSession(host, paramsOf(scratch, "CC-64", again ? { again: true } : {}));
      const worktree = worktreeOf(scratch.checkout, "CC-64");
      expect(answer).toEqual({
        board: BOARD,
        task: "CC-64",
        status: "refused",
        step: "check",
        reason: "holds_session",
        message: "A session already works in CC-64's worktree: one session per checkout. CC starts no other there.",
        worktree,
      });
      expect(asked).toEqual([worktree]);
      expect(programs.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout)]);
      expect(cycleRan()).toBeUndefined();
      expect(herdr.asked).toEqual([]);
    }
  }, 30_000);

  test("the gate's refusal comes back in cycle's words, as it printed them, and the worktree is kept", async () => {
    const scratch = scratchOrigin("refused");
    writeFileSync(refusalFile, REFUSAL);
    cycleAnswers("refuse");
    const programs = new RecordingPrograms();
    const herdr = standInHerdr();
    const answer = await startSession(hostOf(programs, herdr.client), paramsOf(scratch, "CC-64"));
    const worktree = worktreeOf(scratch.checkout, "CC-64");
    expect(answer).toEqual({
      board: BOARD,
      task: "CC-64",
      status: "refused",
      step: "gate",
      message: "cycle start CC-64 ended with exit 1: the gate did not start it. The worktree is kept.",
      worktree,
      printed: REFUSAL,
    });
    expect(programs.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout), FETCH_ARGV, addArgv(worktree), [cycle, "start", "CC-64"]]);
    expect(lstatSync(worktree).isDirectory()).toBe(true);
    expect(herdr.asked).toEqual([]);

    // cycle signed out says so on stderr: those words come back as printed too.
    cycleAnswers("signed-out");
    const other = await startSession(hostOf(new RecordingPrograms(), herdr.client), paramsOf(scratch, "CC-65"));
    expect(other).toMatchObject({ status: "refused", step: "gate", printed: "Not signed in: run `cycle login`.\n", worktree: worktreeOf(scratch.checkout, "CC-65") });
    expect(existsSync(worktreeOf(scratch.checkout, "CC-65"))).toBe(true);
    expect(herdr.asked).toEqual([]);
  }, 30_000);

  test("a fetch that fails makes nothing, says so in git's first lines, and names the origin/main the checkout already has", async () => {
    const scratch = scratchOrigin("unreachable");
    git(scratch.checkout, "remote", "set-url", "origin", join(root, "unreachable", "gone.git"));
    cycleAnswers("pass");
    const programs = new RecordingPrograms();
    const herdr = standInHerdr();
    const answer = await startSession(hostOf(programs, herdr.client), paramsOf(scratch, "CC-66"));
    const worktree = worktreeOf(scratch.checkout, "CC-66");
    expect(answer).toEqual({
      board: BOARD,
      task: "CC-66",
      status: "failed",
      step: "fetch",
      message: "git fetch origin main ended with exit 128: nothing was made.",
      worktree,
      printed: [
        `fatal: '${join(root, "unreachable", "gone.git")}' does not appear to be a git repository`,
        "fatal: Could not read from remote repository.",
        "",
        "Please make sure you have the correct access rights",
        "and the repository exists.",
        "",
      ].join("\n"),
      origin_main: scratch.first,
    });
    expect(programs.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout), FETCH_ARGV, HELD_ARGV]);
    expect(programs.runs[2]!.env).toEqual(GIT_ENV);
    expect(existsSync(worktree)).toBe(false);
    expect(cycleRan()).toBeUndefined();
    expect(herdr.asked).toEqual([]);
  }, 30_000);

  test("confirmed again after a fetch failed, a start begins from the origin/main the checkout already has, and fetches nothing", async () => {
    const scratch = scratchOrigin("held");
    git(scratch.checkout, "remote", "set-url", "origin", join(root, "held", "gone.git"));
    cycleAnswers("pass");
    const programs = new RecordingPrograms();
    const herdr = standInHerdr();
    const answer = await startSession(hostOf(programs, herdr.client), paramsOf(scratch, "CC-67", { skip_fetch: true }));
    const worktree = worktreeOf(scratch.checkout, "CC-67");
    expect(answer).toMatchObject({ status: "started", worktree, terminal: "t9", branch: "task/CC-67-start-a-session" });
    expect(programs.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout), addArgv(worktree), [cycle, "start", "CC-67"], ...bindingArgv(worktree)]);
    expect(git(worktree, "rev-parse", "HEAD").trim()).toBe(scratch.first);
    expect(herdr.asked).toHaveLength(1);
  }, 30_000);

  test("herdr-core's refusal to start claude comes back in its words, and the worktree is kept", async () => {
    const scratch = scratchOrigin("spawn");
    cycleAnswers("pass");
    const herdr = standInHerdr("herdr-core refused: spawn_failed: No such file or directory");
    const answer = await startSession(hostOf(new RecordingPrograms(), herdr.client), paramsOf(scratch, "CC-68"));
    expect(answer).toEqual({
      board: BOARD,
      task: "CC-68",
      status: "failed",
      step: "claude",
      message: "herdr-core did not start claude, after the gate started CC-68. The worktree is kept.",
      worktree: worktreeOf(scratch.checkout, "CC-68"),
      printed: "herdr-core refused: spawn_failed: No such file or directory",
    });
    expect(existsSync(worktreeOf(scratch.checkout, "CC-68"))).toBe(true);
  }, 30_000);

  test("the core's other checks refuse before anything runs: a claude whose path has =, a checkout that is not the board's, no cc-hook, no hooks' socket, no herdr-core, no time", async () => {
    const scratch = scratchOrigin("checks");
    cycleAnswers("pass");
    const herdr = standInHerdr();
    const plain = join(root, "checks", "plain");
    mkdirSync(plain);
    const cases: { more: Partial<StartHost>; params: StartParams; answer: Record<string, unknown>; ran: string[][] }[] = [
      {
        more: {},
        params: { ...paramsOf(scratch, "CC-69"), claude: "/opt/a=b/claude" },
        answer: { status: "refused", step: "check", reason: "claude_path" },
        ran: [],
      },
      {
        more: {},
        params: { ...paramsOf(scratch, "CC-69"), checkout: plain },
        answer: {
          status: "refused",
          step: "check",
          reason: "checkout",
          message: "The checkout chosen for pow/cc-app is not a git checkout any more: choose it again on the sessions page.",
        },
        ran: [checkArgv(plain)],
      },
      {
        more: { hook: () => undefined },
        params: paramsOf(scratch, "CC-69"),
        answer: { status: "refused", step: "check", reason: "no_hook" },
        ran: [checkArgv(scratch.checkout)],
      },
      {
        more: { socket: async () => ({ why: "The core has no TMPDIR, so it has no folder of its own for its sockets." }) },
        params: paramsOf(scratch, "CC-69"),
        answer: {
          status: "refused",
          step: "check",
          reason: "hooks",
          message: "The core does not listen for hooks: The core has no TMPDIR, so it has no folder of its own for its sockets.",
        },
        ran: [checkArgv(scratch.checkout)],
      },
      {
        more: { herdr: async () => ({ why: "The app carries no herdr-core beside its core." }) },
        params: paramsOf(scratch, "CC-69"),
        answer: { status: "refused", step: "check", reason: "herdr", message: "The app's herdr-core is not running: The app carries no herdr-core beside its core." },
        ran: [checkArgv(scratch.checkout)],
      },
    ];
    for (const { more, params, answer, ran } of cases) {
      const programs = new RecordingPrograms();
      expect(await startSession(hostOf(programs, herdr.client, more), params)).toMatchObject(answer);
      expect(programs.runs.map((run) => run.argv)).toEqual(ran);
    }
    // No time left once the checks are done: the start ends before the fetch, saying so.
    let calls = 0;
    const programs = new RecordingPrograms();
    const late = await startSession(hostOf(programs, herdr.client, { monotonic: () => (calls++ === 0 ? 0 : 51_000) }), paramsOf(scratch, "CC-69"));
    expect(late).toMatchObject({ status: "failed", step: "fetch", message: "There was no time left to fetch origin's main: nothing was made." });
    expect(programs.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout)]);
    // Nor once the request was aborted: its time ran out, and it was answered already.
    const aborted = new RecordingPrograms();
    expect(await startSession(hostOf(aborted, herdr.client), paramsOf(scratch, "CC-69"), AbortSignal.abort())).toMatchObject({ status: "failed", step: "fetch" });
    expect(aborted.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout)]);
    expect(cycleRan()).toBeUndefined();
    expect(herdr.asked).toEqual([]);
    expect(existsSync(worktreeOf(scratch.checkout, "CC-69"))).toBe(false);
  }, 30_000);
});

// --- A start again ----------------------------------------------------------------------

describe("a start again", () => {
  test("runs claude alone in the task's worktree: no fetch, no worktree, no cycle", async () => {
    const scratch = scratchOrigin("again");
    cycleAnswers("pass");
    await startSession(hostOf(new RecordingPrograms(), standInHerdr().client), paramsOf(scratch, "CC-70"));
    const worktree = worktreeOf(scratch.checkout, "CC-70");
    const head = git(worktree, "rev-parse", "HEAD").trim();
    git(scratch.checkout, "remote", "set-url", "origin", join(root, "again", "gone.git"));

    cycleAnswers("pass");
    const programs = new RecordingPrograms();
    const herdr = standInHerdr();
    const answer = await startSession(hostOf(programs, herdr.client), paramsOf(scratch, "CC-70", { again: true }));
    expect(answer).toEqual({ board: BOARD, task: "CC-70", status: "started", worktree, terminal: "t9", branch: "task/CC-70-start-a-session" });
    // The checkout's check and the worktree's branch, read; then claude, and nothing else.
    expect(programs.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout), ...bindingArgv(worktree)]);
    expect(cycleRan()).toBeUndefined();
    expect(git(worktree, "rev-parse", "HEAD").trim()).toBe(head);
    expect(herdr.asked).toEqual([{ program: claude, args: ["--settings", hookSettings(HOOK, SOCKET)], env: CLAUDE_ENV, cwd: worktree, labels: labelsOf("CC-70") }]);
  }, 30_000);

  test("is refused when the task has no worktree, or its worktree is not on the task's branch", async () => {
    const scratch = scratchOrigin("again-refused");
    const herdr = standInHerdr();
    const none = new RecordingPrograms();
    expect(await startSession(hostOf(none, herdr.client), paramsOf(scratch, "CC-71", { again: true }))).toEqual({
      board: BOARD,
      task: "CC-71",
      status: "refused",
      step: "check",
      reason: "no_worktree",
      message: "CC-71 has no worktree beside the checkout: CC starts again only in the worktree it cut.",
      worktree: worktreeOf(scratch.checkout, "CC-71"),
    });
    expect(none.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout)]);

    const elsewhere = worktreeOf(scratch.checkout, "CC-72");
    git(scratch.checkout, "worktree", "add", "-q", "-b", "task/CC-99-another-task", elsewhere);
    const other = new RecordingPrograms();
    expect(await startSession(hostOf(other, herdr.client), paramsOf(scratch, "CC-72", { again: true }))).toEqual({
      board: BOARD,
      task: "CC-72",
      status: "refused",
      step: "check",
      reason: "not_the_task",
      message: "CC-72's worktree is on task/CC-99-another-task, not CC-72's branch on pow/cc-app: CC starts claude again only on the task's own branch.",
      worktree: elsewhere,
    });
    expect(other.runs.map((run) => run.argv)).toEqual([checkArgv(scratch.checkout), ...bindingArgv(elsewhere)]);
    expect(herdr.asked).toEqual([]);
  }, 30_000);
});

// --- Through the core's sessions: one at a time, and as sessions.view sees them -----------

function testRuntime() {
  const clock = { wall: Date.parse("2026-12-27T10:00:00.000Z"), mono: 1_000_000 };
  const runtime: Runtime = {
    fetch: () => Promise.reject(new Error("the sessions reach no network")),
    now: () => clock.wall,
    monotonic: () => clock.mono,
    sleep: (ms) => Bun.sleep(ms),
    log: () => {},
  };
  return { runtime, clock };
}

function shortTmp(): string {
  // Short, as a socket's path must be: the system allows 107 bytes on Linux and 103 on macOS.
  const folder = mkdtempSync("/tmp/ccs-");
  chmodSync(folder, 0o700);
  return folder;
}

function openSessions(env: Record<string, string>, extra: { hc?: string; configHome?: string; hook?: string } = {}) {
  const { runtime, clock } = testRuntime();
  const sessions = new LocalSessions(runtime, { env, ...extra });
  opened.push(sessions);
  return { sessions, clock };
}

const message = (event: HookMessage["event"], session: string, cwd: string, pid: number): HookMessage => ({ v: 1, event, session_id: session, cwd, pid });

async function view(sessions: LocalSessions): Promise<SessionsView> {
  const answer = await sessions.view({});
  if (!("view" in answer)) throw new Error("the view was unchanged");
  return answer.view;
}

describe("through the core's sessions", () => {
  test("a session working in the worktree, as the view holds it, refuses the start before anything runs", async () => {
    const scratch = scratchOrigin("view-holds");
    cycleAnswers("pass");
    const tmp = shortTmp();
    try {
      const { sessions } = openSessions({ HOME: home, TMPDIR: tmp }, { hook: claude });
      const worktree = worktreeOf(scratch.checkout, "CC-73");
      // A session in a folder under the worktree's path, heard from its hooks, its process alive.
      sessions.hear(message("SessionStart", "already-there", join(worktree, "app"), process.pid));
      const answer = await sessions.startSession(paramsOf(scratch, "CC-73"));
      expect(answer).toMatchObject({ status: "refused", step: "check", reason: "holds_session", worktree });
      expect(cycleRan()).toBeUndefined();
      expect(existsSync(worktree)).toBe(false);
      expect(git(scratch.checkout, "rev-parse", "refs/remotes/origin/main").trim()).toBe(scratch.first);

      // Once it ends, the core goes on to its next check: here, that it has no herdr-core.
      sessions.hear(message("SessionEnd", "already-there", join(worktree, "app"), process.pid));
      expect(await sessions.startSession(paramsOf(scratch, "CC-73"))).toMatchObject({
        status: "refused",
        reason: "herdr",
        message: "The app's herdr-core is not running: The app carries no herdr-core beside its core.",
      });
      expect(cycleRan()).toBeUndefined();
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 30_000);

  test("one start at a time: a second while the first runs is refused, and nothing of it runs", async () => {
    const scratch = scratchOrigin("busy");
    const tmp = shortTmp();
    try {
      const { sessions } = openSessions({ HOME: home, TMPDIR: tmp });
      const first = sessions.startSession(paramsOf(scratch, "CC-74"));
      const second = await sessions.startSession(paramsOf(scratch, "CC-75"));
      expect(second).toEqual({
        board: BOARD,
        task: "CC-75",
        status: "refused",
        step: "check",
        reason: "busy",
        message: "Another session is starting: CC starts one at a time. Nothing of this one ran.",
      });
      // The first goes on to its own end: the app carries no cc-hook here.
      expect(await first).toMatchObject({ task: "CC-74", status: "refused", reason: "no_hook" });
      // And once it has ended, a start is taken again.
      expect(await sessions.startSession(paramsOf(scratch, "CC-75"))).toMatchObject({ task: "CC-75", reason: "no_hook" });
    } finally {
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 30_000);
});

// --- The protocol, and what of the core's environment reaches which program ---------------

describe("the session.start fixtures", () => {
  const folder = join(REPO, "core", "protocol", "fixtures", "session.start");
  const files = readdirSync(folder).filter((file) => file.endsWith(".json"));

  test("the folder holds a start again, a start with skip_fetch, and an answer of each kind", () => {
    expect(files.sort()).toEqual([
      "again.request.json",
      "failed-claude.result.json",
      "failed-fetch.result.json",
      "refused-busy.result.json",
      "refused-checkout.result.json",
      "refused-gate.result.json",
      "refused-holds-session.result.json",
      "refused-worktree-exists.result.json",
      "skip-fetch.request.json",
      "started-again.result.json",
    ]);
  });

  test.each(files)("%s decodes, and encodes again to the same JSON", (file) => {
    const schema = MESSAGE_TYPES[file.endsWith(".request.json") ? "session.start.request" : "session.start.result"]!;
    const value = JSON.parse(readFileSync(join(folder, file), "utf8"));
    expect(problems(schema, value)).toEqual([]);
    expect(rebuild(schema, value)).toEqual(value);
  });
});

describe("what the core takes, and hands on", () => {
  test("a start or a start again, never both; a cycle and a claude only by absolute paths to programs of those names", () => {
    const start = { board: BOARD, task: "CC-60", checkout: "/Users/someone/code/cc-app", claude: "/Users/someone/.local/bin/claude", cycle: "/opt/homebrew/bin/cycle" };
    const schema = PARAMS["session.start"];
    expect(problems(schema, start)).toEqual([]);
    expect(problems(schema, { ...start, again: true })).toEqual([]);
    expect(problems(schema, { ...start, skip_fetch: true })).toEqual([]);
    for (const wrong of [
      { ...start, again: true, skip_fetch: true },
      { ...start, again: false },
      { ...start, cycle: "/opt/homebrew/bin/cycle-x" },
      { ...start, cycle: "cycle" },
      { ...start, claude: "/opt/claude-code" },
      { ...start, task: "cc-60" },
      { ...start, checkout: "code/cc-app" },
      { ...start, prompt: "do the task" },
    ]) {
      expect(problems(schema, wrong)).not.toEqual([]);
    }
  });

  test("the ssh agent's socket reaches git's fetch as an absolute path on one line, or not at all", () => {
    expect(agentSocket({ SSH_AUTH_SOCK: "/private/tmp/agent.sock" })).toBe("/private/tmp/agent.sock");
    for (const wrong of ["agent.sock", "/tmp/a\nb", "", `/${"x".repeat(1024)}`]) {
      expect(agentSocket({ SSH_AUTH_SOCK: wrong })).toBeUndefined();
      expect(fetchEnv({ HOME: home, SSH_AUTH_SOCK: wrong })).toEqual({ PATH: "/usr/bin:/bin", LC_ALL: "C", GIT_TERMINAL_PROMPT: "0", GIT_OPTIONAL_LOCKS: "0", HOME: home });
    }
  });

  test("a request aborted ends the program it runs, as its limit does", async () => {
    const controller = new AbortController();
    const started = performance.now();
    setTimeout(() => controller.abort(), 50);
    const ran = await new Programs().run(["/bin/sleep", "60"], { env: {}, timeoutMs: 30_000, maxBytes: 100, signal: controller.signal });
    expect(ran.timedOut).toBe(true);
    // Well before its own limit, whatever else the machine is doing (CC-58).
    expect(performance.now() - started).toBeLessThan(15_000);
  }, 40_000);
});

// --- Against a scratch core of Linux's hc 0.1.23 -----------------------------------------

const HC = process.env.CC_HC_BIN;
if (!HC) console.log("CC_HC_BIN is not set: the start against a scratch herdr-core is skipped (bun tools/herdr-core/fetch.ts fetches one).");

describe.skipIf(!HC)("a start against a scratch herdr-core (CC_HC_BIN)", () => {
  test("herdr-core runs the claude the app names in the worktree with exactly the environment built, labelled with the board and the task; the session shows as started through CC; a start again is refused while it works there", async () => {
    const tmp = shortTmp();
    const scratchHome = join(root, "hc-home");
    mkdirSync(scratchHome);
    const configHome = join(root, "hc-config");
    mkdirSync(join(configHome, "herdr-core"), { recursive: true });
    copyFileSync(join(REPO, "app", "Resources", "herdr-core", "config.toml"), join(configHome, "herdr-core", "config.toml"));
    const hook = join(root, "cc-hook");
    writeFileSync(hook, "#!/bin/sh\nexit 0\n", { mode: 0o755 });
    const scratch = scratchOrigin("hc");
    const env = { HOME: scratchHome, TMPDIR: tmp, LANG: "C.UTF-8", SSH_AUTH_SOCK: "/tmp/no-agent-here.sock" };
    const { sessions, clock } = openSessions(env, { hc: HC!, configHome, hook });
    const places = { hc: HC!, configHome, home: herdrHome(scratchHome), runtime: join(tmp, "cc-for-mac") };
    const cli = (args: string[]) => {
      const out = Bun.spawnSync([HC!, ...args], { env: herdrEnv(places, env), cwd: scratchHome, stdout: "pipe", stderr: "pipe", timeout: 30_000 });
      if (out.exitCode !== 0) throw new Error(`${args.join(" ")}: ${out.stderr.toString()}`);
      return out.stdout.toString();
    };
    const terminals: string[] = [];
    rmSync(claudeRecord, { recursive: true, force: true });
    cycleAnswers("pass");
    try {
      const params = paramsOf(scratch, "CC-76");
      const worktree = worktreeOf(scratch.checkout, "CC-76");
      const answer = await sessions.startSession(params);
      expect(answer).toMatchObject({ board: BOARD, task: "CC-76", status: "started", worktree, branch: "task/CC-76-start-a-session" });
      const terminal = (answer as { terminal: string }).terminal;
      terminals.push(terminal);
      expect(terminal).toMatch(/^t\d+$/);

      // 15 s for each wait below: alone, herdr-core starts the stand-in and lists it in a round or
      // two, and a machine busy with builds stretches both (CC-58).
      let deadline = performance.now() + 15_000;
      while (!existsSync(join(claudeRecord, "pid")) && performance.now() < deadline) await Bun.sleep(100);
      const pid = Number(readFileSync(join(claudeRecord, "pid"), "utf8").trim());
      // How the stand-in claude was run, from inside it: by its path, in the worktree, with the
      // hooks and nothing else in its argv, and exactly the environment the core built. Nothing
      // of herdr-core's own (XDG_*, HC_*, TERM_PROGRAM) and not the ssh agent's socket.
      expect(lines(join(claudeRecord, "argv"))).toEqual(["--settings", hookSettings(hook, join(tmp, "cc-for-mac", "hook.sock"))]);
      expect(lines(join(claudeRecord, "cwd"))).toEqual([worktree]);
      expect(envOf(join(claudeRecord, "env"))).toEqual({
        PATH: `${claudeBin}:${cycleBin}:${SYSTEM}`,
        SHELL: "/bin/sh",
        TERM: "xterm-256color",
        COLORTERM: "truecolor",
        HOME: scratchHome,
        TMPDIR: tmp,
        LANG: "C.UTF-8",
        USER: me,
        LOGNAME: me,
      });

      // herdr-core lists it with the labels, and no parent.
      let v = await view(sessions);
      deadline = performance.now() + 15_000;
      while (!sessions.terminals.some((t) => t.address === terminal && t.pid === pid) && performance.now() < deadline) {
        await Bun.sleep(100);
        clock.mono += 3000;
        v = await view(sessions);
      }
      const listed = sessions.terminals.find((t) => t.address === terminal);
      // CC-61: with its size in cells, as herdr-core gives it.
      const { cols, rows } = JSON.parse(cli(["get", terminal, "--json"])) as { cols: number; rows: number };
      expect(listed).toEqual({ address: terminal, labels: labelsOf("CC-76"), pid, live: true, cols, rows });

      // Its hooks tell the core of it, from its process: the view shows it started through CC, on the task.
      sessions.hear(message("SessionStart", "started-through-cc", worktree, pid));
      clock.mono += 11_000;
      v = await view(sessions);
      deadline = performance.now() + 15_000;
      while (v.sessions.rows.find((r) => r.id === "started-through-cc")?.task === undefined && performance.now() < deadline) {
        await Bun.sleep(100);
        clock.mono += 3000;
        v = await view(sessions);
      }
      expect(v.sessions.rows.find((r) => r.id === "started-through-cc")).toMatchObject({
        started_by: "cc",
        terminal,
        board: BOARD,
        task: "CC-76",
        branch: "task/CC-76-start-a-session",
        cwd: worktree,
      });

      // While it works there, a start again is refused.
      expect(await sessions.startSession({ ...params, again: true })).toMatchObject({ status: "refused", reason: "holds_session" });
      // Once it has ended, a start again runs claude alone, in a terminal of its own.
      sessions.hear(message("SessionEnd", "started-through-cc", worktree, pid));
      rmSync(claudeRecord, { recursive: true, force: true });
      cycleAnswers("pass");
      const again = await sessions.startSession({ ...params, again: true });
      expect(again).toMatchObject({ status: "started", worktree });
      terminals.push((again as { terminal: string }).terminal);
      deadline = performance.now() + 15_000;
      while (!existsSync(join(claudeRecord, "pid")) && performance.now() < deadline) await Bun.sleep(100);
      expect(lines(join(claudeRecord, "cwd"))).toEqual([worktree]);
      expect(cycleRan()).toBeUndefined();

      // Every method the core called on herdr-core is one of the three it may call.
      expect(sessions.herdrCalls[0]).toBe("hello");
      expect(new Set(sessions.herdrCalls)).toEqual(new Set(HERDR_CALLS));
    } finally {
      sessions.stop();
      for (const terminal of terminals) {
        try {
          cli(["kill", terminal]);
        } catch {}
      }
      try {
        cli(["server", "stop", "--json"]);
      } catch {}
      rmSync(tmp, { recursive: true, force: true });
    }
    // Four waits of 15 s at most, and the starts between them.
  }, 120_000);
});
