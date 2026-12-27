// The program a host runs for its sessions (CC-64), run here by this machine's own shells: dash,
// bash as sh, and the bash 3.2 that a Mac's /bin/sh is, when CC_TEST_BASH32 names one; and the
// one command ssh sends, through bash and dash as login shells. Against scratch checkouts and
// stand-ins for claude and codex, it must find each session with its folder, checkout, branch,
// board and task, tell the Lead's from the person's, and write nothing at all. As root, its
// macOS half runs too, with lsof, in a private mount namespace where uname says Darwin.
import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { bindHostSessions, readAnswer, REMOTE_COMMAND, REMOTE_PROGRAM, type HostAnswer } from "../../src/sessions/hosts.ts";
import { type Agents, makeHostCheckouts, startAgents, treeHash } from "./host-fixtures.ts";

const root = realpathSync(mkdtempSync(join(tmpdir(), "cc-hosts-program-")));
const checkouts = makeHostCheckouts(join(root, "code"));
const home = join(root, "home");
mkdirSync(home);
let agents: Agents;

beforeAll(async () => {
  agents = await startAgents(root, checkouts);
});

afterAll(() => {
  agents?.stop();
  rmSync(root, { recursive: true, force: true });
});

const BASH32 = process.env.CC_TEST_BASH32;
if (!BASH32) console.log("CC_TEST_BASH32 is not set: the program's run under a bash 3.2, which a Mac's /bin/sh is, is skipped.");

type Shell = [name: string, argv: string[]];
const everyShell: Shell[] = [
  ["dash", ["/bin/dash", "-c", REMOTE_PROGRAM]],
  ["bash as sh", ["/bin/bash", "--posix", "-c", REMOTE_PROGRAM]],
  ["the command, as bash runs it for a login", ["/bin/bash", "-c", REMOTE_COMMAND]],
  ["the command, as dash runs it for a login", ["/bin/dash", "-c", REMOTE_COMMAND]],
];
if (BASH32) {
  everyShell.push(["bash 3.2 as sh", [BASH32, "--posix", "-c", REMOTE_PROGRAM]]);
  everyShell.push(["the command, as bash 3.2 runs it for a login", [BASH32, "-c", REMOTE_COMMAND]]);
}
const shells = everyShell.filter(([, argv]) => existsSync(argv[0]!));

/** Runs `argv` with an environment of its own, and answers what it printed. */
function run(argv: string[]): { status: number | null; stdout: string; stderr: string } {
  const ran = Bun.spawnSync(argv, { cwd: home, env: { PATH: "/usr/bin:/bin", HOME: home }, stdout: "pipe", stderr: "pipe", timeout: 30_000 });
  return { status: ran.exitCode, stdout: ran.stdout.toString(), stderr: ran.stderr.toString() };
}

/** The sessions the answer holds under the scratch folder, as a view lists them but for their start. */
function sessionsIn(stdout: string, system: string) {
  const read = readAnswer(stdout);
  if (!read.ok) throw new Error(`the answer was refused: ${read.message}`);
  expect(read.answer.system).toBe(system as HostAnswer["system"]);
  const { rows } = bindHostSessions(read.answer, Date.now(), new Map());
  return {
    answer: read.answer,
    rows: rows
      .filter((row) => row.cwd.startsWith(`${root}/`))
      .map(({ since: _since, ...row }) => row)
      .sort((a, b) => a.pid - b.pid),
  };
}

function expected() {
  return [
    { pid: agents.lead, engine: "claude", cwd: checkouts.main, branch: "main", board: "pow/cc-app", started_by: "you" },
    {
      pid: agents.task,
      engine: "claude",
      cwd: join(checkouts.task, "core"),
      branch: "task/CC-52-the-app-keeps-its-own-herdr-core",
      board: "pow/cc-app",
      task: "CC-52",
      started_by: "lead",
      lead: agents.lead,
    },
    { pid: agents.codex, engine: "codex", cwd: checkouts.website, branch: "task/WEB-12-the-pricing-page", board: "pow/website", task: "WEB-12", started_by: "you" },
    { pid: agents.plain, engine: "claude", cwd: checkouts.notRepo, started_by: "you" },
    // Its board.json is a link: no board, so no task, whatever the branch.
    { pid: agents.linked, engine: "claude", cwd: checkouts.linked, branch: "task/CC-8-a-linked-board", started_by: "you" },
  ].sort((a, b) => a.pid - b.pid);
}

describe.each(shells)("the program, run by %s", (_, argv) => {
  test("finds each session, its folder, checkout, branch, board and task, and who started it, and writes nothing", () => {
    const before = [treeHash(join(root, "code")), treeHash(home)];
    const ran = run(argv);
    expect(ran.stderr).toBe("");
    expect(ran.status).toBe(0);
    const { answer, rows } = sessionsIn(ran.stdout, "Linux");
    expect(rows).toEqual(expected() as never);
    // Every process is there with its parent, the stand-ins' among them.
    expect(answer.parents.get(agents.task)).toBe(agents.lead);
    expect(answer.parents.get(process.pid)).toBe(process.ppid);
    expect([treeHash(join(root, "code")), treeHash(home)]).toEqual(before);
  });
});

const asRoot = process.getuid?.() === 0 && existsSync("/usr/bin/unshare") && existsSync("/usr/bin/lsof") && existsSync("/usr/local/bin");
if (!asRoot) console.log("Not root, or no unshare, lsof or /usr/local/bin: the program's macOS half is skipped.");

describe.skipIf(!asRoot)("the program's macOS half, where uname says Darwin, in a private mount namespace", () => {
  test("finds each folder with lsof, takes the git it finds without the command line tools, and writes nothing", () => {
    // uname says Darwin; xcode-select is not there, so /usr/local/bin's git is the one it takes.
    const darwin = join(root, "darwin");
    mkdirSync(join(darwin, "local"), { recursive: true });
    writeFileSync(join(darwin, "uname"), "#!/bin/sh\necho Darwin\n", { mode: 0o755 });
    symlinkSync("/usr/bin/git", join(darwin, "local", "git"));
    const before = [treeHash(join(root, "code")), treeHash(home)];
    const ran = run([
      "/usr/bin/unshare",
      "-m",
      "--propagation",
      "private",
      "/bin/sh",
      "-c",
      'mount --bind "$1" /usr/bin/uname && mount --bind "$2" /usr/local/bin && exec /bin/sh -c "$3"',
      "sh",
      join(darwin, "uname"),
      join(darwin, "local"),
      REMOTE_PROGRAM,
    ]);
    expect(ran.stderr).toBe("");
    expect(ran.status).toBe(0);
    expect(ran.stdout.startsWith("CC-SESSIONS 1 Darwin\n")).toBe(true);
    expect(sessionsIn(ran.stdout, "Darwin").rows).toEqual(expected() as never);
    expect([treeHash(join(root, "code")), treeHash(home)]).toEqual(before);
  });
});
