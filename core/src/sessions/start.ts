// Starting a scoped task's session through the gate (CC-60): session.start, a write the person
// confirmed behind Touch ID or the Mac's password, as board.write is. The app sends it only from
// its confirmation sheet, one at a time, and the core runs one start at a time.
//
// A start, in a sibling worktree of the board's checkout on this Mac, cut from origin/main:
//
//   1. the core's own checks, before anything runs: the checkout is still the board's top folder
//      (checkout.check, CC-57); the worktree, `<the checkout's parent>/<its name>-<task>`, is not
//      there yet and holds no session as sessions.view sees it (one session per checkout); the
//      app carries cc-hook, the core listens for hooks and its herdr-core runs;
//   2. `git fetch origin main` in the checkout, by /usr/bin/git: the one git the core runs with
//      the person's own git settings, for their credentials, with no prompt (the core has no
//      terminal, and GIT_TERMINAL_PROMPT=0) and the ssh agent's socket when the app handed one.
//      When it fails, nothing is made: the person may confirm again a start from the origin/main
//      the checkout already has (skip_fetch), which the app never chooses for them;
//   3. `git worktree add --detach <worktree> origin/main` in the checkout, with none of the
//      person's git settings, as every other git the core runs;
//   4. `cycle start <task>` in the worktree, by the cycle the app names, on the person's own
//      cycle login: the gate, which writes CLAUDE.local.md there when it passes;
//   5. herdr-core runs the claude the app names in the worktree, in a terminal labelled with the
//      board and the task, with cc-hook given in --settings as a JSON string. No prompt, and no
//      file written: the session finds its task in CLAUDE.local.md.
//
// No git the core runs runs a hook or an fsmonitor of the repository's: each gets
// core.hooksPath=/dev/null and core.fsmonitor=false.
//
// To start again, in a worktree whose task is In Progress and that holds no session: the same
// checks, then that the worktree is there and on the task's branch, then step 5 alone.
//
// CC-65: a start that names the codex the app names, in claude's place, starts a Codex session
// the same way, and at step 5 herdr-core runs that codex in the worktree with only command-line
// settings (codexArgs): cc-hook as its notify program, which tells the core when a turn ends, no
// history of the prompts, and no check for an update. No prompt, no --trust and no sandbox or
// approval flag: the person's own Codex settings apply, and nothing is written under Codex's
// home or to any setting of theirs. Its terminal carries ENGINE_LABEL besides the others.
//
// Each program runs by its absolute path in an environment the core builds whole (below), with
// stdin empty, and each step has a time limit inside the request's minute. A step that fails or
// refuses ends the start there, with the program's own words as it printed them. The worktree is
// kept, whatever happened: the core never removes or cleans one, and never stops a session.

import { lstatSync } from "node:fs";
import { userInfo } from "node:os";
import { basename, dirname, join } from "node:path";
import { HOOK_EVENTS, NOTIFICATIONS, WAITING_TOOLS } from "../hook/message.ts";
import { START_PRINTED_MAX, type START_REFUSALS, type START_STEPS, SESSION_TEXT } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { bindingOf, gitEnv } from "./binding.ts";
import { type CheckoutAnswer, checkCheckout } from "./checkout.ts";
import { BOARD_LABEL, CALL_MS, CC_LABEL, type CoreEnvironment, ENGINE_LABEL, type HerdrClient, TASK_LABEL, type TerminalStart } from "./herdr.ts";
import { GIT, GIT_SAFE, type Programs, type Ran, SYSTEM_PATH } from "./programs.ts";

export type StartStep = (typeof START_STEPS)[number];
export type StartRefusal = (typeof START_REFUSALS)[number];

export type StartParams = {
  board: string;
  task: string;
  checkout: string;
  cycle: string;
  /** A start again: claude alone, in the worktree the core cut. */
  again?: true;
  /** A start from the origin/main the checkout already has, confirmed again once a fetch failed. */
  skip_fetch?: true;
} & (
  | { claude: string; codex?: undefined }
  /** CC-65: a Codex session's start, which names the codex the app names in claude's place. */
  | { codex: string; claude?: undefined }
);

export type StartAnswer =
  | {
      board: string;
      task: string;
      status: "started";
      /** CC-65: a Codex session's start says so; Claude Code's says nothing of its engine. */
      engine?: "codex";
      worktree: string;
      terminal: string;
      branch?: string;
      printed?: string;
    }
  | {
      board: string;
      task: string;
      status: "refused";
      step: StartStep;
      reason?: StartRefusal;
      message: string;
      worktree?: string;
      printed?: string;
    }
  | {
      board: string;
      task: string;
      status: "failed";
      step: StartStep;
      message: string;
      worktree?: string;
      printed?: string;
      /** After a fetch that failed: the commit the checkout's origin/main is at, which a start may begin from instead. */
      origin_main?: string;
    };

/** The whole start's time, inside the request's 60 seconds, which the app asks for. */
export const START_BUDGET_MS = 55_000;
/**
 * Each step's own limit, within what is left of the start's time. A fetch gets half a minute, not
 * a whole one: the start answers within the request's minute, and the steps after it need time.
 */
export const FETCH_MS = 30_000;
export const WORKTREE_MS = 20_000;
export const CYCLE_MS = 40_000;
/** How long the core reads where the checkout's origin/main is, after a fetch that failed. */
export const HELD_MS = 3000;
/** The least time a step is started with: with less left, the start ends before it, saying so. */
export const STEP_LEAST_MS = 1000;
/** The most bytes of a program's output the core keeps. */
export const STEP_MAX_BYTES = 64 * 1024;
/** The most lines of git's words an answer carries: its first ones, which say what failed. */
export const GIT_LINES = 20;
/** How long Claude Code gives each hook, as CC-9's settings do: cc-hook gives up sooner. */
export const HOOK_TIMEOUT_SECONDS = 2;
/** git fetch's own, besides: no maintenance afterwards, which would run on in the background, past the step's limit. */
export const NO_MAINTENANCE = ["-c", "maintenance.auto=false"] as const;

/** What the start needs of the sessions it runs beside (sessions.ts). */
export interface StartHost {
  readonly programs: Programs;
  /** The core's environment, of which a start reads HOME, TMPDIR, the locale and SSH_AUTH_SOCK. */
  readonly env: CoreEnvironment;
  readonly platform: string;
  /** cc-hook, beside the core, when the app carries it. */
  hook(): string | undefined;
  /** The hooks' socket, once the core listens on it, or why it does not. */
  socket(): Promise<string | { why: string }>;
  /** The app's herdr-core, once it runs, or why it does not. */
  herdr(): Promise<HerdrClient | { why: string }>;
  /** The session, as sessions.view sees it, that is not over and works in `folder` or under it. */
  sessionIn(folder: string): Promise<string | undefined>;
  monotonic(): number;
}

/** The worktree a task's session starts in: beside the checkout, named after it and the task. */
export function worktreeOf(checkout: string, task: string): string {
  return join(dirname(checkout), `${basename(checkout)}-${task}`);
}

/** The person's own login name, which a shell and cycle expect: from the system, not the environment. */
function account(env: Record<string, string>): void {
  try {
    const name = userInfo().username;
    if (name) {
      env.USER = name;
      env.LOGNAME = name;
    }
  } catch {
    // An account with no name: the program finds it itself.
  }
}

function locale(core: CoreEnvironment, env: Record<string, string>): void {
  for (const key of ["LANG", "LC_ALL", "LC_CTYPE"] as const) {
    const value = core[key];
    if (value) env[key] = value;
  }
}

/** A folder list with each folder once, in its first place. */
function pathOf(...folders: string[]): string {
  return [...new Set(folders.flatMap((folder) => folder.split(":")).filter((folder) => folder !== ""))].join(":");
}

/** The ssh agent's socket, as the app hands it to the core: an absolute path on one line, or nothing. */
export function agentSocket(core: CoreEnvironment): string | undefined {
  const socket = core.SSH_AUTH_SOCK;
  if (!socket || !socket.startsWith("/") || /[\0\n\r]/.test(socket) || socket.length > SESSION_TEXT.path) return undefined;
  return socket;
}

/**
 * git fetch's environment, the one git run that reads the person's own git settings: their HOME,
 * whose ~/.gitconfig and the system's settings name their credential helper (Apple's git keeps
 * osxkeychain in its system settings) and their ssh configuration; the ssh agent's socket, which
 * no other program of a start gets; no prompt; the system's folders; no optional locks; git's words in English.
 */
export function fetchEnv(core: CoreEnvironment): Record<string, string> {
  const env: Record<string, string> = {
    PATH: "/usr/bin:/bin",
    LC_ALL: "C",
    GIT_TERMINAL_PROMPT: "0",
    GIT_OPTIONAL_LOCKS: "0",
  };
  if (core.HOME) env.HOME = core.HOME;
  const socket = agentSocket(core);
  if (socket) env.SSH_AUTH_SOCK = socket;
  return env;
}

/**
 * cycle's environment: the person's HOME, whose ~/.commitcycle holds their own cycle login; a
 * fixed PATH, cycle's own folder first, where npm puts node beside it for the `#!/usr/bin/env
 * node` it starts through (the core does not read cycle's file to tell), then the system's
 * folders, for the git that cycle runs by name; TMPDIR; the locale; and the account's name.
 */
export function cycleEnv(cycle: string, core: CoreEnvironment): Record<string, string> {
  const env: Record<string, string> = { PATH: pathOf(dirname(cycle), SYSTEM_PATH) };
  if (core.HOME) env.HOME = core.HOME;
  if (core.TMPDIR) env.TMPDIR = core.TMPDIR;
  locale(core, env);
  account(env);
  return env;
}

/**
 * claude's environment in its terminal, the only one it gets: the person's HOME, a fixed PATH
 * (claude's own folder and cycle's, then the system's), the shell herdr-core starts, the
 * terminal herdr-core is (TERM and COLORTERM, as it gives every terminal), TMPDIR, the locale
 * and the account's name. Nothing of herdr-core's own (its XDG_* and HC_* variables), and never
 * the ssh agent's socket, which only git fetch gets.
 */
export function claudeEnv(claude: string, cycle: string, core: CoreEnvironment, platform: string): Record<string, string> {
  const env: Record<string, string> = {
    PATH: pathOf(dirname(claude), dirname(cycle), SYSTEM_PATH),
    SHELL: platform === "darwin" ? "/bin/zsh" : "/bin/sh",
    TERM: "xterm-256color",
    COLORTERM: "truecolor",
  };
  if (core.HOME) env.HOME = core.HOME;
  if (core.TMPDIR) env.TMPDIR = core.TMPDIR;
  locale(core, env);
  account(env);
  return env;
}

/**
 * CC-65: codex's environment in its terminal, the only one it gets: claude's, with codex's own
 * folder first on PATH, where npm puts node beside it for the `#!/usr/bin/env node` its codex
 * starts through. No CODEX_HOME: Codex keeps its records where it keeps them when the person runs
 * it, under their HOME.
 */
export function codexEnv(codex: string, cycle: string, core: CoreEnvironment, platform: string): Record<string, string> {
  return claudeEnv(codex, cycle, core, platform);
}

/**
 * CC-65: codex's arguments, and nothing else (docs/proofs/codex.md, CC-54): no daemon, so that
 * the session is the program herdr-core's terminal runs; cc-hook as its notify program, with
 * the core's socket as its first argument, to which Codex adds each turn's payload; no history
 * of the person's prompts; no check for an update at start-up. Each -c applies to this session
 * alone, as the session's own overrides, and replaces nothing in the person's settings files.
 * No prompt, no --trust, and no sandbox or approval flag: the person's own settings decide.
 */
export function codexArgs(hook: string, socket: string): string[] {
  return ["--no-daemon", "-c", `notify=${JSON.stringify([hook, socket])}`, "-c", 'history.persistence="none"', "-c", "check_for_update_on_startup=false"];
}

/**
 * The settings a started session gets in --settings, as one JSON string: hooks and nothing else,
 * each running cc-hook in exec form with the core's socket as its one argument, for exactly the
 * events, tools and notifications the core relies on (src/hook/message.ts, CC-9's list). They
 * merge with the person's own settings, and replace none of them; nothing is written to a file.
 */
export function hookSettings(hook: string, socket: string): string {
  const groups: Record<string, { matcher?: string; hooks: Record<string, unknown>[] }[]> = {};
  const add = (event: string, matcher?: string) => {
    // Interrupt ignores async, so it goes without (CC-9).
    const handler = { type: "command", command: hook, args: [socket], timeout: HOOK_TIMEOUT_SECONDS, ...(event === "Interrupt" ? {} : { async: true }) };
    const group = matcher === undefined ? { hooks: [handler] } : { matcher, hooks: [handler] };
    (groups[event] ??= []).push(group);
  };
  for (const event of HOOK_EVENTS) {
    if (event === "PreToolUse") for (const tool of WAITING_TOOLS) add(event, tool);
    else if (event === "Notification") for (const notification of NOTIFICATIONS) add(event, notification);
    else add(event);
  }
  return JSON.stringify({ hooks: groups });
}

/** A program's words, as it printed them: what it wrote on stdout, then on stderr, cut to what an answer holds. */
export function wordsOf(ran: Ran): string | undefined {
  const words = [ran.stdout, ran.stderr].filter((part) => part !== "").join(ran.stdout.endsWith("\n") || ran.stdout === "" ? "" : "\n");
  return words === "" ? undefined : cut(words, START_PRINTED_MAX);
}

/** git's words: its first lines, as it printed them, which say what failed. */
export function gitWords(ran: Ran): string | undefined {
  const words = wordsOf(ran);
  if (words === undefined) return undefined;
  const lines = words.split("\n");
  return lines.length > GIT_LINES + 1 ? `${lines.slice(0, GIT_LINES).join("\n")}\n` : words;
}

/** The commit the checkout's origin/main is at, read without the person's settings; or undefined when it has none. */
async function heldMain(programs: Programs, checkout: string, signal?: AbortSignal): Promise<string | undefined> {
  const ran = await programs.run([GIT, ...GIT_SAFE, "rev-parse", "--verify", "-q", "refs/remotes/origin/main^{commit}"], {
    env: gitEnv(),
    cwd: checkout,
    timeoutMs: HELD_MS,
    maxBytes: 1024,
    signal,
  });
  const commit = ran.stdout.trim();
  return ran.status === 0 && /^[0-9a-f]{40}(?:[0-9a-f]{24})?$/.test(commit) ? commit : undefined;
}

/** What checkout.check's refusal says, for a start. */
function checkoutWords(answer: Exclude<CheckoutAnswer, { status: "ok" }>, board: string): string {
  if (answer.status === "failed") return answer.message;
  switch (answer.reason) {
    case "not_a_folder":
      return `The checkout chosen for ${board} is not a folder on this Mac any more: choose it again on the sessions page.`;
    case "not_a_checkout":
      return `The checkout chosen for ${board} is not a git checkout any more: choose it again on the sessions page.`;
    case "not_top_level":
      return `The checkout chosen for ${board} is not a checkout's top folder: choose its top folder on the sessions page.`;
    case "no_board":
      return `The checkout chosen for ${board} names no board in .zones/board.json any more.`;
    case "other_board":
      return `The checkout chosen for ${board} names ${answer.names ?? "another board"} in .zones/board.json now.`;
  }
}

/**
 * One start, or one start again: the core's checks, then each step, each by its absolute path in
 * the environment above, within START_BUDGET_MS and the request's `signal`.
 */
export async function startSession(host: StartHost, params: StartParams, signal?: AbortSignal): Promise<StartAnswer> {
  const { board, task, checkout, cycle } = params;
  // CC-65: the program the session runs, claude or codex, and the step herdr-core runs it at.
  const engine: "claude" | "codex" = params.codex !== undefined ? "codex" : "claude";
  const program = params.codex ?? params.claude ?? "";
  const again = params.again === true;
  const deadline = host.monotonic() + START_BUDGET_MS;
  const refused = (reason: StartRefusal, message: string, worktree?: string): StartAnswer => ({
    board,
    task,
    status: "refused",
    step: "check",
    reason,
    message: cut(message, 500),
    ...(worktree !== undefined ? { worktree } : {}),
  });
  const failed = (step: StartStep, message: string, worktree?: string, words?: string): StartAnswer => ({
    board,
    task,
    status: "failed",
    step,
    message: cut(message, 500),
    ...(worktree !== undefined ? { worktree } : {}),
    ...(words !== undefined ? { printed: words } : {}),
  });

  // --- The core's checks: nothing runs before they all pass -------------------------------
  // /usr/bin/env takes a word with = in it for a variable, so a claude (or a codex) whose path
  // has one could not be started through it.
  if (program.includes("=")) {
    return refused(
      engine === "codex" ? "codex_path" : "claude_path",
      `CC starts ${engine} through /usr/bin/env, which reads a path with = in it as a variable: choose a ${engine} whose path has none.`,
    );
  }
  const checked = await checkCheckout(host.programs, board, checkout);
  if (checked.status === "failed") return failed("check", checked.message);
  if (checked.status === "refused") return refused("checkout", checkoutWords(checked, board));
  const worktree = worktreeOf(checkout, task);
  if (worktree.length > SESSION_TEXT.path) {
    return refused("checkout", `The worktree's path would be longer than ${SESSION_TEXT.path} characters.`);
  }
  // One session per checkout, as sessions.view sees it.
  const session = await host.sessionIn(worktree);
  if (session !== undefined) {
    return refused("holds_session", `A session already works in ${task}'s worktree: one session per checkout. CC starts no other there.`, worktree);
  }
  let branch: string | undefined;
  let there = false;
  try {
    lstatSync(worktree);
    there = true;
  } catch {
    // Nothing there.
  }
  if (!again) {
    if (there) {
      return refused(
        "worktree_exists",
        `Something is already at ${task}'s worktree. CC cuts a session's worktree only where nothing is, and never removes one.`,
        worktree,
      );
    }
  } else {
    let folder = false;
    try {
      folder = lstatSync(worktree).isDirectory();
    } catch {
      // Not there.
    }
    if (!folder) return refused("no_worktree", `${task} has no worktree beside the checkout: CC starts again only in the worktree it cut.`, worktree);
    const binding = await bindingOf(host.programs, worktree);
    if (binding.checkout !== worktree || binding.board !== board || binding.task !== task) {
      const on = binding.branch !== undefined ? `on ${binding.branch}` : "on no branch of the task";
      return refused("not_the_task", `${task}'s worktree is ${on}, not ${task}'s branch on ${board}: CC starts ${engine} again only on the task's own branch.`, worktree);
    }
    branch = binding.branch;
  }
  const hook = host.hook();
  if (hook === undefined) return refused("no_hook", "The app carries no cc-hook beside its core, so a session it starts could not tell it its state.", worktree);
  const socket = await host.socket();
  if (typeof socket !== "string") return refused("hooks", `The core does not listen for hooks: ${socket.why}`, worktree);
  const herdr = await host.herdr();
  if ("why" in herdr) return refused("herdr", `The app's herdr-core is not running: ${herdr.why}`, worktree);

  // --- The steps -----------------------------------------------------------------------
  // Each gets its own limit, within what is left of the start's time; herdr-core's call keeps
  // its own few seconds at the end. Once the request is aborted, no step starts at all.
  const limit = (cap: number) => (signal?.aborted ? 0 : Math.min(cap, deadline - CALL_MS - host.monotonic()));
  const run = (argv: string[], env: Record<string, string>, cwd: string, timeoutMs: number) =>
    host.programs.run(argv, { env, cwd, timeoutMs, maxBytes: STEP_MAX_BYTES, signal });
  let printed: string | undefined;

  if (!again) {
    let left: number;
    if (params.skip_fetch !== true) {
      left = limit(FETCH_MS);
      if (left < STEP_LEAST_MS) return failed("fetch", "There was no time left to fetch origin's main: nothing was made.", worktree);
      const fetch = await run([GIT, ...GIT_SAFE, ...NO_MAINTENANCE, "fetch", "origin", "main"], fetchEnv(host.env), checkout, left);
      if (fetch.timedOut || fetch.status !== 0) {
        const how = fetch.timedOut ? `did not finish within ${Math.round(left / 1000)} s` : `ended with exit ${fetch.status ?? "by signal"}`;
        const words = gitWords(fetch);
        const held = await heldMain(host.programs, checkout, signal);
        return {
          board,
          task,
          status: "failed",
          step: "fetch",
          message: `git fetch origin main ${how}: nothing was made.`,
          worktree,
          ...(words !== undefined ? { printed: words } : {}),
          ...(held !== undefined ? { origin_main: held } : {}),
        };
      }
    }

    left = limit(WORKTREE_MS);
    if (left < STEP_LEAST_MS) return failed("worktree", "There was no time left to cut the worktree: nothing was made.", worktree);
    const add = await run([GIT, ...GIT_SAFE, "worktree", "add", "--detach", worktree, "origin/main"], gitEnv(), checkout, left);
    if (add.timedOut || add.status !== 0) {
      const how = add.timedOut ? `did not finish within ${Math.round(left / 1000)} s` : `ended with exit ${add.status ?? "by signal"}`;
      return failed("worktree", `git worktree add ${how}. CC removes nothing: whatever git left there stays.`, worktree, gitWords(add));
    }

    left = limit(CYCLE_MS);
    if (left < STEP_LEAST_MS) return failed("gate", "There was no time left to run cycle start. The worktree is kept.", worktree);
    const gate = await run([cycle, "start", task], cycleEnv(cycle, host.env), worktree, left);
    if (gate.timedOut) return failed("gate", `cycle start did not finish within ${Math.round(left / 1000)} s. The worktree is kept.`, worktree, wordsOf(gate));
    const words = wordsOf(gate);
    if (gate.status !== 0) {
      return {
        board,
        task,
        status: "refused",
        step: "gate",
        message: cut(`cycle start ${task} ended with exit ${gate.status ?? "by signal"}: the gate did not start it. The worktree is kept.`, 500),
        worktree,
        ...(words !== undefined ? { printed: words } : {}),
      };
    }
    printed = words;
    branch = (await bindingOf(host.programs, worktree)).branch;
  }

  // A request whose time ran out was answered already: claude does not start after it.
  if (signal?.aborted) return failed(engine, `The request's time ran out before ${engine} started. The worktree is kept.`, worktree);
  const labels = { [CC_LABEL.key]: CC_LABEL.value, [BOARD_LABEL]: board, [TASK_LABEL]: task };
  const start: TerminalStart =
    engine === "codex"
      ? {
          program,
          args: codexArgs(hook, socket),
          env: codexEnv(program, cycle, host.env, host.platform),
          cwd: worktree,
          labels: { ...labels, [ENGINE_LABEL.key]: ENGINE_LABEL.value },
        }
      : { program, args: ["--settings", hookSettings(hook, socket)], env: claudeEnv(program, cycle, host.env, host.platform), cwd: worktree, labels };
  try {
    const terminal = await herdr.startTerminal(start);
    return {
      board,
      task,
      status: "started",
      ...(engine === "codex" ? { engine } : {}),
      worktree,
      terminal: terminal.address,
      ...(branch !== undefined ? { branch } : {}),
      ...(printed !== undefined ? { printed } : {}),
    };
  } catch (error) {
    const why = cut((error as Error).message, START_PRINTED_MAX);
    return failed(engine, `herdr-core did not start ${engine}${again ? "" : `, after the gate started ${task}`}. The worktree is kept.`, worktree, why);
  }
}
