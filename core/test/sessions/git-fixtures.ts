// Scratch checkouts for the sessions tests (CC-52): a board's repository on main, on a task
// branch, and a repository that names no board, made with /usr/bin/git and nothing of this
// machine's settings.
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const GIT_ENV = {
  PATH: "/usr/bin:/bin",
  HOME: "/var/empty",
  LC_ALL: "C",
  GIT_CONFIG_NOSYSTEM: "1",
  GIT_CONFIG_GLOBAL: "/dev/null",
  GIT_TERMINAL_PROMPT: "0",
};

export function git(cwd: string, ...args: string[]): string {
  const out = Bun.spawnSync(["/usr/bin/git", "-c", "user.name=Test", "-c", "user.email=test@example.invalid", ...args], {
    cwd,
    env: GIT_ENV,
    stdout: "pipe",
    stderr: "pipe",
  });
  if (out.exitCode !== 0) throw new Error(`git ${args.join(" ")}: ${out.stderr.toString()}`);
  return out.stdout.toString();
}

export type Checkouts = { main: string; task: string; noBoard: string; notRepo: string };

/** A board's repository on main, a worktree of it on a task branch, a repository with no board, and a plain folder. */
export function makeCheckouts(root: string): Checkouts {
  const main = join(root, "cc-app");
  mkdirSync(join(main, ".zones"), { recursive: true });
  git(main, "init", "-q", "-b", "main");
  writeFileSync(join(main, ".zones", "board.json"), '{"api_url": "https://dash.commitcycle.com", "tenant": "pow", "repo": "cc-app"}\n');
  writeFileSync(join(main, "README.md"), "scratch\n");
  git(main, "add", ".");
  git(main, "commit", "-q", "-m", "first");
  const task = join(root, "cc-52-wt");
  git(main, "worktree", "add", "-q", "-b", "task/CC-52-the-app-keeps-its-own-herdr-core", task);

  const noBoard = join(root, "elsewhere");
  mkdirSync(noBoard, { recursive: true });
  git(noBoard, "init", "-q", "-b", "task/CC-7-no-board-here");
  writeFileSync(join(noBoard, "file.txt"), "x\n");
  git(noBoard, "add", ".");
  git(noBoard, "commit", "-q", "-m", "first");

  const notRepo = join(root, "plain");
  mkdirSync(notRepo, { recursive: true });
  return { main, task, noBoard, notRepo };
}
