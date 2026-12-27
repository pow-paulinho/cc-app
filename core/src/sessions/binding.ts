// Where a session works (CC-52): the branch its folder's checkout is on, read with
// /usr/bin/git; the board that checkout names in .zones/board.json; and the task the branch
// binds there. This is the one file of a checkout the core reads, and it reads nothing else
// of it: git answers the rest, with read-only commands and an environment of its own.

import { closeSync, constants, fstatSync, lstatSync, openSync, readSync } from "node:fs";
import { join } from "node:path";
import { VIEW_TEXT } from "../protocol/messages.ts";
import { GIT, type Programs } from "./programs.ts";

export type Binding = {
  /** The checkout's top folder, when the folder is in one. */
  checkout?: string;
  /** The branch, when the checkout is on one (not detached). */
  branch?: string;
  /** tenant/repo, as the checkout's .zones/board.json names it. */
  board?: string;
  /** The task the branch binds on that board. */
  task?: string;
};

/** The most bytes of .zones/board.json the core reads; a binding is a few dozen. */
export const BOARD_FILE_MAX = 16 * 1024;
/** The longest branch name a view carries. */
export const BRANCH_MAX = 255;
/** The longest task id a binding names: as long as a task's id in the board's views. */
export const TASK_ID_MAX = VIEW_TEXT.id;

// As messages.ts checks a board's id.
const BOARD_PART = /^[a-z0-9][a-z0-9._-]{0,62}$/;

/**
 * The task a branch binds: the board's own parser, D-11, which pow/commitcycle keeps as its
 * one copy (packages/contracts/src/branch.ts, CC-135). The trailing boundary keeps
 * task/CC-9x from reading as CC-9.
 */
export function taskIdFromBranch(branch: string | null | undefined): string | null {
  if (!branch) return null;
  return /^(?:task|spike|fix|feat)\/([A-Z]+-\d+)(?:[-/]|$)/.exec(branch)?.[1] ?? null;
}

/** git's environment: none of the person's settings, prompts or locks, and no pager. */
export function gitEnv(): Record<string, string> {
  return {
    PATH: "/usr/bin:/bin",
    LC_ALL: "C",
    GIT_CONFIG_NOSYSTEM: "1",
    GIT_CONFIG_GLOBAL: "/dev/null",
    GIT_TERMINAL_PROMPT: "0",
    GIT_OPTIONAL_LOCKS: "0",
    GIT_PAGER: "cat",
    // git asks for HOME only to find settings that the two lines above turn off.
    HOME: "/var/empty",
  };
}

/** The board a checkout names, or undefined: a file of its own, not a link, small, and valid. */
export function boardOf(checkout: string): string | undefined {
  const folder = join(checkout, ".zones");
  const path = join(folder, "board.json");
  let fd: number | undefined;
  try {
    // Neither the folder nor the file may be a link: the core reads this one file and no
    // other, wherever a link would point.
    if (!lstatSync(folder).isDirectory()) return undefined;
    const link = lstatSync(path);
    if (!link.isFile() || link.size > BOARD_FILE_MAX) return undefined;
    fd = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
    const stat = fstatSync(fd);
    if (!stat.isFile() || stat.size > BOARD_FILE_MAX) return undefined;
    const buffer = Buffer.alloc(BOARD_FILE_MAX + 1);
    const read = readSync(fd, buffer, 0, buffer.length, 0);
    return boardIn(buffer.subarray(0, read));
  } catch {
    return undefined;
  } finally {
    if (fd !== undefined) closeSync(fd);
  }
}

/**
 * The board a .zones/board.json's bytes name, or undefined: 16 KiB at most, a JSON object, and
 * a tenant and a repo as a board's id holds them. A host's file is read by these rules too
 * (CC-64), once its program has sent it.
 */
export function boardIn(bytes: Uint8Array): string | undefined {
  if (bytes.length > BOARD_FILE_MAX) return undefined;
  let value: unknown;
  try {
    value = JSON.parse(Buffer.from(bytes).toString("utf8"));
  } catch {
    return undefined;
  }
  if (typeof value !== "object" || value === null || Array.isArray(value)) return undefined;
  const { tenant, repo } = value as Record<string, unknown>;
  if (typeof tenant !== "string" || typeof repo !== "string") return undefined;
  if (!BOARD_PART.test(tenant) || !BOARD_PART.test(repo)) return undefined;
  return `${tenant}/${repo}`;
}

/** The binding of one folder, from two read-only git commands and the board's file. */
export async function bindingOf(programs: Programs, cwd: string): Promise<Binding> {
  const options = { env: gitEnv(), cwd: "/", timeoutMs: 5000, maxBytes: 16 * 1024 };
  // No fsmonitor, whatever the checkout's own config says: these two commands run no program.
  const top = await programs.run([GIT, "-c", "core.fsmonitor=false", "-C", cwd, "rev-parse", "--show-toplevel"], options);
  if (top.status !== 0) return {};
  const checkout = top.stdout.replace(/\n$/, "");
  if (!checkout.startsWith("/") || checkout.includes("\n")) return {};
  const binding: Binding = { checkout };
  const head = await programs.run([GIT, "-c", "core.fsmonitor=false", "-C", cwd, "symbolic-ref", "--short", "-q", "HEAD"], options);
  const branch = head.stdout.replace(/\n$/, "");
  if (head.status === 0 && branch !== "" && !branch.includes("\n") && branch.length <= BRANCH_MAX) binding.branch = branch;
  const board = boardOf(checkout);
  if (board !== undefined) {
    binding.board = board;
    const task = taskIdFromBranch(binding.branch);
    // A task's id is 40 characters at most, as the board's views hold it.
    if (task !== null && task.length <= TASK_ID_MAX) binding.task = task;
  }
  return binding;
}
