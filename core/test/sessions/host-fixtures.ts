// What the tests of a host's sessions (CC-64) run the program against: scratch checkouts of
// two boards and of none, stand-ins for claude and codex that wait in them, one started by
// another, and a hash of a folder's every name, kind, mode, size, time and byte, which tells
// whether anything at all was written.
import { createHash } from "node:crypto";
import { existsSync, lstatSync, mkdirSync, readFileSync, readdirSync, readlinkSync, realpathSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { type Checkouts, git, makeCheckouts } from "./git-fixtures.ts";

export type HostCheckouts = Checkouts & {
  /** A checkout of another board, pow/website, on its task WEB-12. */
  website: string;
  /** A checkout whose .zones/board.json is a link: it names no board the core reads. */
  linked: string;
  /** The branch of `task`, CC-52's worktree, as git names it. */
  taskBranch: string;
};

export function makeHostCheckouts(root: string): HostCheckouts {
  const checkouts = makeCheckouts(root);
  const website = join(root, "website");
  mkdirSync(join(website, ".zones"), { recursive: true });
  git(website, "init", "-q", "-b", "task/WEB-12-the-pricing-page");
  writeFileSync(join(website, ".zones", "board.json"), '{"tenant": "pow", "repo": "website"}\n');
  git(website, "add", ".");
  git(website, "commit", "-q", "-m", "first");

  const linked = join(root, "linked");
  mkdirSync(join(linked, ".zones"), { recursive: true });
  git(linked, "init", "-q", "-b", "task/CC-8-a-linked-board");
  symlinkSync(join(checkouts.main, ".zones", "board.json"), join(linked, ".zones", "board.json"));
  const taskBranch = git(checkouts.task, "symbolic-ref", "--short", "HEAD").trim();
  return { ...checkouts, website, linked, taskBranch };
}

export type Agents = {
  /** On main of pow/cc-app: a Lead, which started `task`. */
  lead: number;
  /** In a folder of the CC-52 worktree, started by the Lead. */
  task: number;
  /** codex on pow/website's WEB-12. */
  codex: number;
  /** In a folder that is no checkout. */
  plain: number;
  /** In the checkout whose board.json is a link. */
  linked: number;
  stop(): void;
};

/**
 * Stand-ins for agents, which the program finds by their names: scripts named claude and
 * codex that wait in their folder until stopped. The Lead starts the task's session itself, so
 * that its process is that session's parent.
 */
export async function startAgents(root: string, checkouts: HostCheckouts): Promise<Agents> {
  const bin = join(root, "bin");
  mkdirSync(bin, { recursive: true });
  const claude = join(bin, "claude");
  writeFileSync(
    claude,
    [
      "#!/bin/sh",
      "# A stand-in for an agent: it waits in its folder, and given one, first starts another agent there.",
      'if [ -n "$1" ]; then (cd "$1" && exec "$0") & echo $! > "$2"; fi',
      "while :; do sleep 1; done",
      "",
    ].join("\n"),
    { mode: 0o755 },
  );
  const codex = join(bin, "codex");
  writeFileSync(codex, ["#!/bin/sh", "while :; do sleep 1; done", ""].join("\n"), { mode: 0o755 });
  const taskFolder = join(checkouts.task, "core");
  mkdirSync(taskFolder, { recursive: true });
  const childFile = join(root, "task.pid");
  // Each is started by a shell that leaves at once, so the system's first process takes it on:
  // none descends from this test's process, nor from any session this test runs under.
  const spawn = (argv: string[], cwd: string): number => {
    const started = Bun.spawnSync(["/bin/sh", "-c", '"$0" "$@" </dev/null >/dev/null 2>&1 & echo $!', ...argv], {
      cwd,
      env: { PATH: "/usr/bin:/bin" },
      stdout: "pipe",
      stderr: "pipe",
    });
    const pid = Number(started.stdout.toString().trim());
    if (started.exitCode !== 0 || !Number.isInteger(pid) || pid < 2) throw new Error(`a stand-in did not start: ${started.stderr.toString()}`);
    return pid;
  };
  const lead = spawn([claude, taskFolder, childFile], checkouts.main);
  const others = [spawn([codex], checkouts.website), spawn([claude], checkouts.notRepo), spawn([claude], checkouts.linked)];
  // 15 s for each wait: a machine busy with builds stretches a stand-in's start (CC-58).
  const until = async (what: string, check: () => boolean) => {
    const deadline = performance.now() + 15_000;
    while (!check()) {
      if (performance.now() > deadline) throw new Error(what);
      await Bun.sleep(10);
    }
  };
  await until("the Lead's stand-in started no session", () => existsSync(childFile) && readFileSync(childFile, "utf8").trim() !== "");
  const task = Number(readFileSync(childFile, "utf8").trim());
  // Until each has its own name and is in its own folder, as ps and /proc then show it.
  const where = (pid: number) => {
    try {
      return [readFileSync(`/proc/${pid}/comm`, "utf8").trim(), realpathSync(`/proc/${pid}/cwd`)];
    } catch {
      return [];
    }
  };
  const expected: Array<[number, string, string]> = [
    [lead, "claude", checkouts.main],
    [task, "claude", taskFolder],
    [others[0]!, "codex", checkouts.website],
    [others[1]!, "claude", checkouts.notRepo],
    [others[2]!, "claude", checkouts.linked],
  ];
  for (const [pid, name, folder] of expected) {
    await until(`the stand-in ${pid} is not ${name} in ${folder}: ${where(pid).join(" in ")}`, () => {
      const [comm, cwd] = where(pid);
      return comm === name && cwd === realpathSync(folder);
    });
  }
  return {
    lead,
    task,
    codex: others[0]!,
    plain: others[1]!,
    linked: others[2]!,
    stop() {
      for (const pid of [task, lead, ...others]) {
        try {
          process.kill(pid, "SIGKILL");
        } catch {}
      }
    },
  };
}

/** Every name under `folder`, with its kind, mode, size, modification time and bytes, as one hash. */
export function treeHash(folder: string): string {
  const hash = createHash("sha256");
  const walk = (path: string, name: string) => {
    const stat = lstatSync(path);
    hash.update(`${name}\0${stat.mode}\0${stat.size}\0${stat.mtimeMs}\0`);
    if (stat.isSymbolicLink()) hash.update(readlinkSync(path));
    else if (stat.isFile()) hash.update(readFileSync(path));
    else if (stat.isDirectory()) for (const entry of readdirSync(path).sort()) walk(join(path, entry), `${name}/${entry}`);
  };
  walk(folder, ".");
  return hash.digest("hex");
}
