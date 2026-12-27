// Hand in, close and send back in the task's own worktree (CC-62, CC-83). The core finds the
// worktree of a board's checkout that has a task's branch checked out, with one read-only git
// command, `/usr/bin/git worktree list --porcelain`, in the environment of every git the core
// runs (binding.ts), with no hook and no fsmonitor; and, once a person confirmed it behind
// Touch ID or the Mac's password, it runs there the one cycle command the move is: `cycle
// verify --close` for a close, with one --evidence for each link and --override once when a
// reason is given; `cycle start <task> --reason` for a send-back; and, since CC-83, `cycle
// submit --note` for a hand-in, so that the board gets the files the branch changed with the
// note, as it does when the person hands in from their terminal. cycle runs by the absolute
// path the app names, in an environment the core builds whole, HOME, a fixed PATH and LC_ALL,
// so it answers on the person's own login, as it would in their terminal; and its words come
// back as it printed them, with how it ended. A close can take minutes, more than a request
// may last, so cycle.run sets it going and cycle.wait answers its end (CycleRuns).
//
// The core runs no other cycle command and no git command that writes. What cycle itself
// writes in the worktree is cycle's, as when the person runs it: a close's audit record and
// the task's record; a hand-in's record and AGENTS.md's CC block when cycle settles it, the
// commit that carries them, the task's grant file it removes and the CLAUDE.local.md it clears.

import { statSync } from "node:fs";
import { basename, dirname } from "node:path";
import { type CYCLE_ACTIONS, CYCLE_TEXT, MOVE_TEXT, SESSION_TEXT, type WORKTREE_MISSES } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { redact } from "../runtime/index.ts";
import { boardOf, gitEnv, taskIdFromBranch } from "./binding.ts";
import { GIT, type Programs, SYSTEM_PATH } from "./programs.ts";

export type WorktreeMiss = (typeof WORKTREE_MISSES)[number];
export type CycleAction = (typeof CYCLE_ACTIONS)[number];

export type WorktreeAnswer =
  | { board: string; checkout: string; branch: string; status: "found"; worktree: string }
  | { board: string; checkout: string; branch: string; status: "not_found"; reason: WorktreeMiss; worktree?: string; names?: string }
  | { board: string; checkout: string; branch: string; status: "failed"; message: string };

/** A close's fields, a send-back's or a hand-in's, as cycle.run's request carries them. */
export type CycleFields = { task: string; evidence?: string[]; override?: string; reason?: string; note?: string };

export type CycleRequest = {
  board: string;
  cycle: string;
  checkout: string;
  branch: string;
  worktree: string;
  action: CycleAction;
  fields: CycleFields;
};

type Printed = { stdout: string; stderr: string; cut?: true };

export type CycleAnswer =
  | ({ board: string; action: CycleAction; status: "done"; task: string; worktree: string } & Printed)
  | ({ board: string; action: CycleAction; status: "refused"; task: string; worktree: string; exit: number } & Printed)
  | ({ board: string; action: CycleAction; status: "failed"; task: string; worktree: string; ran: boolean; message: string } & Partial<Printed>);

/** cycle set going: how it ends comes with `ended`, which never rejects. */
export type CycleStart = { status: "running"; ended: Promise<CycleAnswer> };

/** How long git may take to list the worktrees, as for a session's folder. */
export const WORKTREE_GIT_MS = 5000;
/** The most bytes of git's list the core reads: a few hundred worktrees. */
export const WORKTREE_LIST_MAX = 256 * 1024;
/**
 * How long cycle may run before the core ends it: minutes, as a close checks the diff, can run
 * the task's checks, mirrors the task's events and asks the board, each request of its own
 * under its own limit.
 */
export const CYCLE_RUN_MS = 10 * 60_000;
/** The most bytes of each of cycle's streams the core keeps; past it, cycle runs on, and the rest is dropped. */
export const CYCLE_READ_MAX = 64 * 1024;
/** An answer's message: the protocol's 500 characters. */
const MESSAGE_MAX = 500;

/** Whether a path may be the cycle the app names: absolute, on one line, and named cycle. */
export function isCyclePath(path: string): boolean {
  return path.startsWith("/") && !/[\0\n\r]/.test(path) && basename(path) === "cycle";
}

/**
 * cycle's environment, built whole: HOME, where cycle keeps the person's login; the system's
 * PATH after cycle's own folder, where an install of it keeps the node its first line names
 * (`#!/usr/bin/env node`), and git; and the C locale. Nothing else of the core's, or of the app's.
 */
export function cycleEnv(cycle: string, home: string): Record<string, string> {
  const own = dirname(cycle);
  const path = [own, ...SYSTEM_PATH.split(":").filter((folder) => folder !== own)].join(":");
  return { HOME: home, PATH: path, LC_ALL: "C" };
}

/**
 * The one command a move runs, with what the person typed, trimmed: a close's evidence each
 * after its own --evidence, and its override once; a send-back's reason after --reason; a
 * hand-in's note after --note, whole, its lines and all (CC-83). Each value is an argument of
 * its own, never a shell's text, and cycle takes the one after a flag as that flag's value,
 * whatever it looks like.
 */
export function cycleArgv(cycle: string, action: CycleAction, fields: CycleFields): string[] {
  if (action === "task.close") {
    const argv = [cycle, "verify", "--close"];
    for (const link of fields.evidence ?? []) argv.push("--evidence", link.trim());
    const override = fields.override?.trim();
    if (override) argv.push("--override", override);
    return argv;
  }
  if (action === "task.hand_in") return [cycle, "submit", "--note", (fields.note ?? "").trim()];
  return [cycle, "start", fields.task, "--reason", (fields.reason ?? "").trim()];
}

/**
 * Whether `note` is one a hand-in sends (CC-83): it says something, and, trimmed, is within what
 * the board keeps of a note (MOVE_TEXT.note, the board's NOTE_MAX), as board.write's hand-in
 * holds it. cycle submit sends the note it is given, and the board cuts a longer one short.
 */
export function isHandInNote(note: unknown): note is string {
  if (typeof note !== "string") return false;
  const said = note.trim();
  return said !== "" && said.length <= MOVE_TEXT.note;
}

type Listed = { path: string; branch?: string; prunable: boolean };

/** git's `worktree list --porcelain -z`, each worktree with its branch; null when it is not in that form. */
export function readWorktrees(text: string): Listed[] | null {
  const worktrees: Listed[] = [];
  let current: Listed | undefined;
  for (const line of text.split("\0")) {
    if (line === "") {
      if (current) worktrees.push(current);
      current = undefined;
      continue;
    }
    if (line.startsWith("worktree ")) {
      if (current) worktrees.push(current);
      current = { path: line.slice("worktree ".length), prunable: false };
      continue;
    }
    // Every other line belongs to the worktree named before it.
    if (!current) return null;
    if (line.startsWith("branch ")) current.branch = line.slice("branch ".length);
    else if (line === "prunable" || line.startsWith("prunable ")) current.prunable = true;
  }
  if (current) worktrees.push(current);
  return worktrees;
}

function isFolder(path: string): boolean {
  try {
    return statSync(path).isDirectory();
  } catch {
    return false;
  }
}

/**
 * The worktree of `checkout` that has `branch` checked out, for `board`: `found`, with its top
 * folder as git names it; `not_found`, with the reason, when none has it, more than one has it,
 * git lists one whose folder is gone, it names no board or another, or the checkout is not one
 * any more; or `failed`, when git could not say.
 */
export async function findWorktree(programs: Programs, board: string, checkout: string, branch: string): Promise<WorktreeAnswer> {
  const missed = (reason: WorktreeMiss, more: { worktree?: string; names?: string } = {}): WorktreeAnswer => ({
    board,
    checkout,
    branch,
    status: "not_found",
    reason,
    ...more,
  });
  const failed = (message: string): WorktreeAnswer => ({ board, checkout, branch, status: "failed", message: cut(message, MESSAGE_MAX) });

  if (!isFolder(checkout)) return missed("not_a_checkout");
  // Read-only, with no fsmonitor and no hook whatever the checkout's own config says, and the
  // person's settings ignored, as every git the core runs.
  const argv = [GIT, "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-C", checkout, "worktree", "list", "--porcelain", "-z"];
  const ran = await programs.run(argv, { env: gitEnv(), cwd: "/", timeoutMs: WORKTREE_GIT_MS, maxBytes: WORKTREE_LIST_MAX });
  if (ran.timedOut) return failed(`git did not list the worktrees within ${WORKTREE_GIT_MS / 1000} s.`);
  if (ran.tooLong) return failed("git listed more worktrees than the core reads.");
  // git ends with 128 when it finds no repository there.
  if (ran.status === 128) return missed("not_a_checkout");
  if (ran.status !== 0) {
    const why = ran.stderr.trim().split("\n")[0]?.slice(0, 300) ?? "";
    return failed(`/usr/bin/git could not list the worktrees${why ? `: ${why}` : "."}`);
  }
  const worktrees = readWorktrees(ran.stdout);
  if (worktrees === null) return failed("git listed the worktrees in a form the core does not read.");
  // The task's branch, exactly as git's branch line names it: a worktree on a detached HEAD has
  // none, and never matches, whatever commit it is at.
  const holding = worktrees.filter((worktree) => worktree.branch === `refs/heads/${branch}`);
  const [one] = holding;
  if (one === undefined) return missed("no_worktree");
  // git checks a branch out in one worktree at most, unless told to anyway: then which is the
  // task's own is not git's to say, and cycle runs in neither.
  if (holding.length > 1) return missed("several");
  if (!one.path.startsWith("/") || /[\0\n\r]/.test(one.path) || one.path.length > SESSION_TEXT.path) {
    return failed("git names the worktree by a path the core does not take.");
  }
  if (one.prunable || !isFolder(one.path)) return missed("gone", { worktree: one.path });
  // The board its own .zones/board.json names, read as every checkout's is: cycle there answers to it.
  const names = boardOf(one.path);
  if (names === undefined) return missed("no_board", { worktree: one.path });
  if (names !== board) return missed("other_board", { worktree: one.path, names });
  return { board, checkout, branch, status: "found", worktree: one.path };
}

/** One of cycle's streams as an answer carries it: as printed, but for a key, cut to the protocol's size. */
function kept(text: string): { text: string; cut: boolean } {
  const clean = redact(text);
  const short = cut(clean, CYCLE_TEXT.printed);
  return { text: short, cut: short.length < clean.length };
}

/**
 * Sets the move's one cycle command going in the task's worktree, once: `running`, with its end
 * to come, or `failed`, `ran: false`, when it was not set going. The worktree is found again
 * first: cycle runs only in the one the person confirmed, while it still has the task's branch
 * and names the board. Its end is `done` when cycle ended with 0, `refused` with its exit
 * otherwise, each with what it printed; `failed` when it could not be started, `ran: false`, or
 * did not end on its own, `ran: true`, as it may then have done the move. Throws when the
 * branch does not bind the task, a hand-in's note is not one the board keeps, or a value holds
 * a NUL, which no program's argument can carry: the request is not one the core takes.
 */
export async function startCycle(
  programs: Programs,
  request: CycleRequest,
  home: string | undefined,
  limits: { timeoutMs?: number } = {},
): Promise<CycleStart | CycleAnswer> {
  const { board, cycle, checkout, branch, worktree, action, fields } = request;
  const task = fields.task;
  if (!isCyclePath(cycle)) throw new Error("cycle must be an absolute path to a program named cycle");
  if (taskIdFromBranch(branch) !== task) throw new Error(`${branch} does not bind ${task}`);
  if (action === "task.hand_in" && !isHandInNote(fields.note)) {
    throw new Error(`a hand-in's note must say something, in at most ${MOVE_TEXT.note} characters`);
  }
  const argv = cycleArgv(cycle, action, fields);
  if (argv.some((argument) => argument.includes("\0"))) throw new Error("a value holds a NUL character, which no argument can carry");
  const failed = (message: string, ran: boolean, printed?: Printed): CycleAnswer => ({
    board,
    action,
    status: "failed",
    task,
    worktree,
    ran,
    message: cut(message, MESSAGE_MAX),
    ...printed,
  });

  if (!home) return failed("The core knows no HOME, where cycle keeps your login, so cycle was not run.", false);
  const found = await findWorktree(programs, board, checkout, branch);
  if (found.status !== "found" || found.worktree !== worktree) {
    return failed(`${worktree} is no longer the worktree with ${branch} checked out in it, so cycle was not run.`, false);
  }

  const timeoutMs = limits.timeoutMs ?? CYCLE_RUN_MS;
  const limit = timeoutMs % 60_000 === 0 ? `${timeoutMs / 60_000} minutes` : `${timeoutMs / 1000} s`;
  // Started now, before the first await inside run(): its end comes later.
  const running = programs.run(argv, {
    env: cycleEnv(cycle, home),
    cwd: worktree,
    timeoutMs,
    maxBytes: CYCLE_READ_MAX,
    maxErrorBytes: CYCLE_READ_MAX,
    readsOn: true,
  });
  const ended = running.then((ran): CycleAnswer => {
    const stdout = kept(ran.stdout);
    const stderr = kept(ran.stderr);
    const printed: Printed = { stdout: stdout.text, stderr: stderr.text };
    if (ran.cut || stdout.cut || stderr.cut) printed.cut = true;
    if (ran.timedOut) return failed(`cycle did not end within ${limit}, so the core stopped it. It may have done it first.`, true, printed);
    if (ran.stopped) return failed("The core stopped as cycle ran, and ended it. It may have done it first.", true, printed);
    if (ran.signal) return failed(`cycle was ended by ${ran.signal} before it finished. It may have done it first.`, true, printed);
    // Not started: the program is not there or not to be run, or the core is stopping.
    if (ran.status === null) return failed(`cycle could not be started: ${ran.stderr.trim() || "the core did not run it"}.`, false);
    if (ran.status === 0) return { board, action, status: "done", task, worktree, ...printed };
    return { board, action, status: "refused", task, worktree, exit: Math.min(Math.max(ran.status, 1), 255), ...printed };
  });
  return {
    status: "running",
    ended: ended.catch(() => failed("cycle ended in a way the core could not read. It may have done it.", true)),
  };
}

/** Sets cycle going, and waits for its end: startCycle's answer, whole. */
export async function runCycle(
  programs: Programs,
  request: CycleRequest,
  home: string | undefined,
  limits: { timeoutMs?: number } = {},
): Promise<CycleAnswer> {
  const start = await startCycle(programs, request, home, limits);
  return start.status === "running" ? start.ended : start;
}

/**
 * The one run of cycle the core holds: under way, or ended and not answered yet. cycle.run
 * holds it, by an id of its own; cycle.wait answers its end, and the answer that carries it
 * takes it, so the core forgets the run. A wait whose time runs out takes nothing.
 */
export class CycleRuns {
  private held: { id: string; ended: Promise<CycleAnswer> } | undefined;

  /** Holds a run set going, in place of any the app did not ask about; its id. */
  hold(ended: Promise<CycleAnswer>): string {
    const id = crypto.randomUUID();
    this.held = { id, ended };
    return id;
  }

  /**
   * The run's end, once it has ended. Rejects with an AbortError when `signal` aborts first,
   * and takes nothing. Null when the core holds no such run.
   */
  async wait(id: string, signal: AbortSignal): Promise<({ run: string } & CycleAnswer) | null> {
    const run = this.held;
    if (!run || run.id !== id) return null;
    const answer = await untilAborted(run.ended, signal);
    // The request's time ran out as cycle ended: its answer is a timeout, so it takes
    // nothing, and the next cycle.wait gets the end.
    if (signal.aborted) throw abortError();
    if (this.held !== run) return null;
    this.held = undefined;
    return { run: id, ...answer };
  }
}

function abortError(): Error {
  const error = new Error("The request was aborted.");
  error.name = "AbortError";
  return error;
}

/** `promise`, or an AbortError as soon as `signal` aborts. */
function untilAborted<T>(promise: Promise<T>, signal: AbortSignal): Promise<T> {
  if (signal.aborted) return Promise.reject(abortError());
  return new Promise<T>((resolve, reject) => {
    const aborted = () => reject(abortError());
    signal.addEventListener("abort", aborted, { once: true });
    promise.then(
      (value) => {
        signal.removeEventListener("abort", aborted);
        resolve(value);
      },
      (error) => {
        signal.removeEventListener("abort", aborted);
        reject(error);
      },
    );
  });
}
