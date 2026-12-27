// This Mac's Claude Code sessions (CC-52), as the core learns them and sessions.view shows
// them: each one's engine and folder; the branch, board and task its folder's checkout names;
// who started it; its state and since when.
//
// Three sources, none of which writes anything the person keeps:
//   - cc-hook, which Claude Code runs for each hook, tells the core's socket the moment a
//     session starts, works, waits, ends its turn or ends (socket.ts, states.ts);
//   - `claude agents --json`, the claude the app names, read at the first request and every
//     30 seconds while the app asks, adds the sessions no hook reported, without doubles
//     (agents.ts);
//   - the app's own herdr-core lists its terminals with their labels and parent, which, with
//     the processes' parents from ps, says who started a session (herdr.ts, programs.ts).
//
// CC-65: and Codex's sessions beside them, each with its engine (codex.ts): the app's own
// herdr-core's terminals it started for Codex, with the state Codex reports in them; cc-hook,
// which Codex runs as its notify program when a turn ends; and, for any other, ps, which names
// each codex, and lsof, which tells the folder it works in.
//
// Nothing starts before the app first asks: a core that never shows sessions starts no
// herdr-core, opens no socket and runs no program. Each answer comes at once with what the
// core holds, after waiting VIEW_WAIT_MS at most for the reads that answer was due; reads
// still under way land in the next one.

import { createHash } from "node:crypto";
import { existsSync } from "node:fs";
import { dirname, join } from "node:path";
import type { CodexMessage, HookMessage } from "../hook/message.ts";
import {
  type AGENTS_STATUSES,
  type HERDR_STATUSES,
  type HOOKS_STATUSES,
  type SESSION_ENGINES,
  type SESSION_SOURCES,
  type SESSION_STARTERS,
  SESSIONS_ROWS,
  type TERMINAL_REFUSALS,
} from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import type { Runtime } from "../runtime/index.ts";
import { AGENTS_EVERY_MS, isClaudePath, listAgents, type Agent } from "./agents.ts";
import { type AttachCommand, attachCommand } from "./attach.ts";
import { type Binding, bindingOf } from "./binding.ts";
import { type CheckoutAnswer, checkCheckout } from "./checkout.ts";
import { codexKey, signatureOf, stateOfTerminal } from "./codex.ts";
import { type CycleAnswer, type CycleRequest, type CycleStart, findWorktree, startCycle, type WorktreeAnswer } from "./cycle.ts";
import {
  CC_LABEL,
  type CoreEnvironment,
  ENGINE_LABEL,
  HerdrClient,
  herdrEnv,
  herdrHome,
  type HerdrPlaces,
  herdrSocket,
  startHerdr,
  type Terminal,
} from "./herdr.ts";
import { ancestry, processParents, Programs, workingFolders } from "./programs.ts";
import { HookListener, socketFolder } from "./socket.ts";
import { type StartAnswer, type StartHost, type StartParams, startSession } from "./start.ts";
import { type SessionState, stateOfHook, type StateOf, type WaitingFor } from "./states.ts";

/** The most sessions the core holds; past it, it forgets the ones that ended first. */
export const SESSIONS_HELD = 200;
/** How long an ended session stays in the view. */
export const ENDED_KEEP_MS = 10 * 60_000;
/** How long an answer waits for the reads it was due. */
export const VIEW_WAIT_MS = 1500;
/** How often, at most, the core reads the processes and herdr-core's terminals, and each folder's branch. */
export const PROCESSES_EVERY_MS = 2000;
export const TERMINALS_EVERY_MS = 2000;
export const BINDING_EVERY_MS = 10_000;
/** How long after a failed start the core tries herdr-core again. */
export const HERDR_RETRY_MS = 60_000;


export type SessionRow = {
  id: string;
  engine: (typeof SESSION_ENGINES)[number];
  cwd: string;
  branch?: string;
  board?: string;
  task?: string;
  started_by: (typeof SESSION_STARTERS)[number];
  lead?: string;
  terminal?: string;
  state: SessionState;
  waiting_for?: WaitingFor;
  since: string;
  pid?: number;
  name?: string;
  heard_from: (typeof SESSION_SOURCES)[number];
};

export type SessionsView = {
  sessions: { rows: SessionRow[]; left_out: number };
  /** With `running`, how many of herdr-core's terminals are live, once it has listed them (CC-57). */
  herdr: { status: (typeof HERDR_STATUSES)[number]; terminals?: number; message?: string };
  hooks: { status: (typeof HOOKS_STATUSES)[number]; socket?: string; message?: string };
  agents: { status: (typeof AGENTS_STATUSES)[number]; message?: string };
};

export type SessionsAnswer = { revision: string; view: SessionsView } | { revision: string; unchanged: true };

/** CC-61: the attach the terminal view runs for a terminal, with the size it opens at; or why there is none. */
export type AttachAnswer =
  | ({ terminal: string; status: "ok"; cols?: number; rows?: number } & AttachCommand)
  | { terminal: string; status: "refused"; reason: (typeof TERMINAL_REFUSALS)[number] };

type SessionRecord = {
  key: string;
  /** CC-65: the program it runs. */
  engine: (typeof SESSION_ENGINES)[number];
  sessionId?: string;
  cwd: string;
  pid?: number;
  name?: string;
  state: SessionState;
  waitingFor?: WaitingFor;
  /** The wall clock when this state began. */
  since: number;
  /** Whether a hook placed the state, which a poll does not then change. */
  placedByHook: boolean;
  heardFromHooks: boolean;
  heardFromAgents: boolean;
  /** The monotonic clock when it ended. */
  endedAt?: number;
  /** The monotonic clock when a hook or the list last told of it. */
  heardAt: number;
  // CC-65: a Codex session's.
  /** The app's herdr-core terminal it runs in, which the app started for it: herdr-core told of it. */
  hostedIn?: string;
  /** The last reading of herdr-core's terminal state placed, which is not placed again. */
  herdrSaid?: string;
};

export type LocalSessionsOptions = {
  /** herdr-core, and the folder that holds its config: beside the core, in the bundle. */
  hc?: string;
  configHome?: string;
  /** CC-60: cc-hook, beside the core, which the sessions the core starts run for each hook. */
  hook?: string;
  /**
   * The core's environment, of which it reads HOME, TMPDIR and the locale, and since CC-60
   * SSH_AUTH_SOCK, which only a start's git fetch gets; nothing else.
   */
  env: CoreEnvironment;
  platform?: string;
  /**
   * CC-65: where the core looks for the Codex sessions the app did not start: anywhere unless
   * told, and under this folder alone in the tests, whose machine may run a codex of its own.
   */
  codexUnder?: string;
};

/** Where the bundle keeps herdr-core and its config, beside a core at `execPath`. */
export function bundledHerdr(execPath: string): { hc: string; configHome: string } {
  const macos = dirname(execPath);
  return { hc: join(macos, "herdr-core"), configHome: join(dirname(macos), "Resources") };
}

/** CC-60: where the bundle keeps cc-hook, beside a core at `execPath`, as bun's build does too. */
export function bundledHook(execPath: string): string {
  return join(dirname(execPath), "cc-hook");
}

export function revisionOf(view: SessionsView): string {
  return createHash("sha256").update(JSON.stringify(view)).digest("hex").slice(0, 16);
}

export class LocalSessions {
  private readonly programs = new Programs();
  private readonly records = new Map<string, SessionRecord>();
  private started = false;
  private stopped = false;
  private claude?: string;
  private folder?: string;
  private folderProblem?: string;

  private listener?: HookListener;
  private hooks: SessionsView["hooks"] = { status: "failed", message: "The core has not opened its socket yet." };

  private herdr: SessionsView["herdr"] = { status: "starting" };
  private client?: HerdrClient;
  private herdrStarting?: Promise<void>;
  private herdrTriedAt = -Infinity;
  private herdrPid?: number;
  private terminalList: Terminal[] = [];
  /** Whether herdr-core has listed its terminals since it last started: until then, the view counts none. */
  private terminalsListed = false;
  private terminalsAt = -Infinity;
  private terminalsReading?: Promise<void>;

  private parents = new Map<number, number>();
  /** CC-65: the processes ps named codex, when it was read last. */
  private codexPids = new Set<number>();
  /** CC-65: when lsof was last asked for the folder of a codex it did not answer for. */
  private readonly folderTried = new Map<number, number>();
  private parentsRead = false;
  private parentsAt = -Infinity;
  /** When the processes the core holds were read: a session heard from since may not be in them. */
  private parentsTakenAt = -Infinity;
  private parentsReading?: Promise<void>;

  private readonly bindings = new Map<string, { binding?: Binding; at: number; reading?: Promise<void> }>();

  private agents: SessionsView["agents"] = { status: "off", message: "The app named no claude, so the core does not run claude agents --json." };
  private agentsAt = -Infinity;
  private agentsReading?: Promise<void>;
  private readonly onExit = () => this.listener?.close();

  constructor(
    private readonly runtime: Runtime,
    private readonly options: LocalSessionsOptions,
  ) {}

  /** The terminals herdr-core listed last: for the tests, which check what the core reads. */
  get terminals(): readonly Terminal[] {
    return this.terminalList;
  }

  /** The methods the core called on herdr-core, in order: for the tests. */
  get herdrCalls(): readonly string[] {
    return this.client?.called ?? [];
  }

  /** herdr-core's process, as its start reported it: for the tests. */
  get herdrProcess(): number | undefined {
    return this.herdrPid;
  }

  /** The hooks' socket, once the core listens on it. */
  get socket(): string | undefined {
    return this.listener?.path;
  }

  /**
   * The view, or that it is unchanged since `revision`. Starts the sources at the first call.
   * A request that names no claude stops the list: the core runs no claude, and the sessions
   * only the list knew leave the view.
   */
  async view(params: { claude?: string; revision?: string }): Promise<SessionsAnswer> {
    if (params.claude === undefined) {
      if (this.claude !== undefined) {
        this.claude = undefined;
        for (const [key, record] of this.records) if (record.engine === "claude" && !record.heardFromHooks) this.records.delete(key);
      }
    } else if (params.claude !== this.claude) {
      if (!isClaudePath(params.claude)) throw new Error("claude must be an absolute path to a program named claude");
      this.claude = params.claude;
      this.agentsAt = -Infinity;
    }
    if (!this.started) await this.start();
    const due: Promise<unknown>[] = [this.readProcesses(), this.readTerminals(), this.readAgents()];
    for (const record of this.records.values()) due.push(this.readBinding(record.cwd));
    if (this.herdrStarting) due.push(this.herdrStarting);
    await Promise.race([Promise.allSettled(due), this.runtime.sleep(VIEW_WAIT_MS)]);
    this.placeCodex();
    this.endGoneProcesses();
    this.forget();
    const view = this.build();
    const revision = revisionOf(view);
    return params.revision === revision ? { revision, unchanged: true } : { revision, view };
  }

  /**
   * CC-57: whether `path` is the top folder of a checkout whose .zones/board.json names
   * `board`, read as a session's folder is. It starts none of the sources the view does.
   */
  checkout(board: string, path: string): Promise<CheckoutAnswer> {
    return checkCheckout(this.programs, board, path);
  }

  // --- CC-60: starting a session through the gate -----------------------------------------

  /** Whether a start is under way: the core runs one at a time. */
  private starting = false;
  /** The sources' start, which the first view or the first session's start begins. */
  private sourcesReady?: Promise<void>;

  /**
   * One session's start, or start again, that the person confirmed (start.ts). A start that
   * comes while one is under way is refused, and nothing of it runs.
   */
  async startSession(params: StartParams, signal?: AbortSignal): Promise<StartAnswer> {
    if (this.starting) {
      return {
        board: params.board,
        task: params.task,
        status: "refused",
        step: "check",
        reason: "busy",
        message: "Another session is starting: CC starts one at a time. Nothing of this one ran.",
      };
    }
    this.starting = true;
    try {
      return await startSession(this.startHost(), params, signal);
    } finally {
      this.starting = false;
    }
  }

  private startHost(): StartHost {
    return {
      programs: this.programs,
      env: this.options.env,
      platform: this.options.platform ?? process.platform,
      hook: () => (this.options.hook && existsSync(this.options.hook) ? this.options.hook : undefined),
      socket: async () => {
        await this.ready();
        return this.listener?.path ?? { why: this.hooks.message ?? "it has no socket." };
      },
      herdr: () => this.runningHerdr(),
      sessionIn: (folder) => this.sessionWorkingIn(folder),
      monotonic: () => this.runtime.monotonic(),
    };
  }

  /** The app's herdr-core once it runs, started or started again if it must be; or why not. */
  private async runningHerdr(): Promise<HerdrClient | { why: string }> {
    await this.ready();
    if (this.herdr.status === "running" && this.client?.closed) {
      this.herdr = { status: "failed", message: "herdr-core's connection closed." };
    }
    if (this.herdr.status === "failed" && this.runtime.monotonic() - this.herdrTriedAt >= HERDR_RETRY_MS) this.startHerdr();
    if (this.herdrStarting) await this.herdrStarting;
    const client = this.client;
    if (this.herdr.status === "running" && client && !client.closed) return client;
    return { why: this.herdr.message ?? `it is ${this.herdr.status}.` };
  }

  /** The session not over that works in `folder` or under it, as the view sees it after the reads it was due. */
  private async sessionWorkingIn(folder: string): Promise<string | undefined> {
    await this.ready();
    const due: Promise<unknown>[] = [this.readProcesses(), this.readTerminals(), this.readAgents()];
    await Promise.race([Promise.allSettled(due), this.runtime.sleep(VIEW_WAIT_MS)]);
    this.placeCodex();
    this.endGoneProcesses();
    for (const record of this.records.values()) {
      if (record.state !== "ended" && (record.cwd === folder || record.cwd.startsWith(`${folder}/`))) return record.key;
    }
    return undefined;
  }

  /**
   * CC-62: the worktree of the board's checkout that has a task's branch checked out, read
   * with git as a checkout is. It starts none of the sources the view does.
   */
  worktree(board: string, checkout: string, branch: string): Promise<WorktreeAnswer> {
    return findWorktree(this.programs, board, checkout, branch);
  }

  /**
   * CC-62: a close or a send-back a person confirmed, and since CC-83 a hand-in, set going as
   * cycle in the task's worktree, on the login cycle keeps under the core's HOME. Ended with the
   * rest when the core stops.
   */
  cycle(request: CycleRequest): Promise<CycleStart | CycleAnswer> {
    return startCycle(this.programs, request, this.options.env.HOME);
  }

  /**
   * CC-61: the attach the app's terminal view runs to show `terminal` in the session place,
   * for a terminal a session of the view runs in, live in the list herdr-core gives now; for
   * any other, refused, saying why. The core starts nothing here, and nothing before the
   * app's first sessions.view: the view runs the attach (attach.ts).
   */
  async attach(terminal: string): Promise<AttachAnswer> {
    const refused = (reason: (typeof TERMINAL_REFUSALS)[number]): AttachAnswer => ({ terminal, status: "refused", reason });
    // Before the first sessions.view no view has listed a terminal.
    if (!this.started || this.stopped) return refused("not_listed");
    // The sources that view started, once they have (CC-60's ready, which starts none).
    await this.sourcesReady;
    // The list as herdr-core gives it now, not the one the last view was made from: waited
    // for as a view waits for its reads.
    const due: Promise<unknown>[] = [];
    if (this.herdrStarting) due.push(this.herdrStarting);
    this.terminalsAt = -Infinity;
    due.push(this.readTerminals());
    await Promise.race([Promise.allSettled(due), this.runtime.sleep(VIEW_WAIT_MS)]);
    const places = this.places();
    if (this.herdr.status !== "running" || !this.terminalsListed || typeof places === "string") return refused("herdr_not_running");
    const listed = this.terminalList.find((candidate) => candidate.address === terminal && candidate.live);
    if (!listed) return refused("terminal_ended");
    // A view made now: only a terminal one of its sessions runs in.
    if (!this.build().sessions.rows.some((row) => row.terminal === terminal)) return refused("not_listed");
    return {
      terminal,
      status: "ok",
      ...attachCommand(places, this.options.env, terminal, this.options.platform),
      ...(listed.cols !== undefined && listed.rows !== undefined ? { cols: listed.cols, rows: listed.rows } : {}),
    };
  }

  /** Stops listening, removes the socket and ends every program it started. herdr-core runs on. */
  stop(): void {
    this.stopped = true;
    this.listener?.close();
    this.client?.close();
    this.programs.stop();
    process.off("exit", this.onExit);
  }

  /** What one hook said: the state of its session now. */
  hear(message: HookMessage): void {
    if (this.stopped) return;
    const said = stateOfHook(message);
    let record = this.records.get(message.session_id);
    if (!record) {
      // A session the list held by its process alone is this one: it takes the hook's id.
      const listed = [...this.records.values()].find(
        (held) => held.engine === "claude" && held.sessionId === undefined && held.pid === message.pid,
      );
      if (listed) {
        this.records.delete(listed.key);
        listed.key = message.session_id;
        listed.sessionId = message.session_id;
        this.records.set(listed.key, listed);
        record = listed;
      }
    }
    if (!record) {
      record = {
        key: message.session_id,
        engine: "claude",
        sessionId: message.session_id,
        cwd: message.cwd,
        state: "started",
        since: this.runtime.now(),
        placedByHook: false,
        heardFromHooks: true,
        heardFromAgents: false,
        heardAt: this.runtime.monotonic(),
      };
      this.records.set(record.key, record);
      this.hold();
    }
    record.heardFromHooks = true;
    record.heardAt = this.runtime.monotonic();
    record.pid = message.pid;
    record.cwd = message.cwd;
    if (said !== null && "state" in said) {
      this.place(record, said.state);
      record.placedByHook = true;
    } else if (said !== null && !record.placedByHook) {
      this.place(record, said.hint);
    }
    void this.readBinding(record.cwd);
  }

  /**
   * CC-65: what Codex's notify said through cc-hook: the session whose codex ran it ended its
   * turn. Codex runs the hook itself, so the session's process is the hook's parent, or one
   * above it (npm's codex is node, which runs Codex's own program); else it is a session of its
   * own, held by the hook's parent, which placeCodex folds into the terminal it runs in.
   */
  hearCodex(message: CodexMessage): void {
    if (this.stopped) return;
    let record = this.codexSessionOf(message.pid);
    if (!record) {
      record = {
        key: codexKey(message.pid),
        engine: "codex",
        cwd: message.cwd,
        pid: message.pid,
        state: "turn_ended",
        since: this.runtime.now(),
        placedByHook: true,
        heardFromHooks: true,
        heardFromAgents: false,
        heardAt: this.runtime.monotonic(),
      };
      this.records.set(record.key, record);
      this.hold();
    }
    record.heardFromHooks = true;
    record.placedByHook = true;
    record.heardAt = this.runtime.monotonic();
    this.place(record, { state: "turn_ended" });
    void this.readBinding(record.cwd);
  }

  /** CC-65: the Codex session not over whose process is `pid` or the nearest above it. */
  private codexSessionOf(pid: number): SessionRecord | undefined {
    const live = [...this.records.values()].filter((record) => record.engine === "codex" && record.state !== "ended");
    const chain = this.parentsRead ? ancestry(pid, this.parents) : [pid];
    for (const at of chain) {
      const found = live.find((record) => record.pid === at);
      if (found) return found;
    }
    return undefined;
  }

  // --- Starting -------------------------------------------------------------------------

  private start(): Promise<void> {
    this.started = true;
    // CC-60: kept, so that a session's start that comes while the first view still opens the
    // socket waits for it, as that view does.
    this.sourcesReady = (async () => {
      process.on("exit", this.onExit);
      const tmp = this.options.env.TMPDIR;
      if (!tmp) this.folderProblem = "The core has no TMPDIR, so it has no folder of its own for its sockets.";
      else {
        try {
          this.folder = socketFolder(tmp);
        } catch (error) {
          this.folderProblem = (error as Error).message;
        }
      }
      await this.listen();
      this.startHerdr();
    })();
    return this.sourcesReady;
  }

  /** CC-60: the sources started, as the first view starts them, once they have. */
  private async ready(): Promise<void> {
    if (!this.started) await this.start();
    else await this.sourcesReady;
  }

  private async listen(): Promise<void> {
    if (!this.folder) {
      this.hooks = { status: "failed", message: this.folderProblem };
      return;
    }
    const listener = new HookListener(this.folder, (message) => ("engine" in message ? this.hearCodex(message) : this.hear(message)));
    try {
      await listener.listen();
      this.listener = listener;
      this.hooks = { status: "listening", socket: listener.path };
    } catch (error) {
      this.hooks = { status: "failed", message: (error as Error).message };
    }
  }

  private places(): HerdrPlaces | string {
    const { hc, configHome } = this.options;
    if (!hc || !configHome || !existsSync(hc)) return "missing";
    const home = this.options.env.HOME;
    if (!home) return "The core has no HOME, so herdr-core has no folder of its own.";
    if (!this.folder) return this.folderProblem ?? "The core has no folder for herdr-core's socket.";
    return { hc, configHome, home: herdrHome(home), runtime: this.folder };
  }

  private startHerdr(): void {
    if (this.stopped || this.herdrStarting) return;
    const places = this.places();
    if (places === "missing") {
      this.herdr = { status: "missing", message: "The app carries no herdr-core beside its core." };
      return;
    }
    if (typeof places === "string") {
      this.herdr = { status: "failed", message: places };
      return;
    }
    this.herdrTriedAt = this.runtime.monotonic();
    this.herdr = { status: "starting" };
    this.terminalsListed = false;
    this.herdrStarting = (async () => {
      try {
        const env = herdrEnv(places, this.options.env, this.options.platform);
        this.herdrPid = (await startHerdr(this.programs, places, env)).pid;
        const client = new HerdrClient(herdrSocket(places.runtime));
        this.client?.close();
        this.client = client;
        await client.open();
        if (this.stopped) return;
        this.herdr = { status: "running" };
        this.terminalsAt = -Infinity;
        await this.readTerminals();
      } catch (error) {
        this.client?.close();
        this.herdr = { status: "failed", message: (error as Error).message.slice(0, 300) };
      } finally {
        this.herdrStarting = undefined;
      }
    })();
  }

  // --- Reading --------------------------------------------------------------------------

  private readTerminals(): Promise<void> {
    if (this.herdr.status === "running" && this.client?.closed) {
      this.herdr = { status: "failed", message: "herdr-core's connection closed." };
    }
    if (this.herdr.status === "failed" && this.runtime.monotonic() - this.herdrTriedAt >= HERDR_RETRY_MS) this.startHerdr();
    const client = this.client;
    if (this.herdr.status !== "running" || !client || client.closed) return Promise.resolve();
    if (this.terminalsReading) return this.terminalsReading;
    if (this.runtime.monotonic() - this.terminalsAt < TERMINALS_EVERY_MS) return Promise.resolve();
    this.terminalsAt = this.runtime.monotonic();
    this.terminalsReading = client
      .terminals()
      .then(
        (terminals) => {
          this.terminalList = terminals;
          this.terminalsListed = true;
        },
        (error: Error) => {
          this.herdr = { status: "failed", message: error.message.slice(0, 300) };
          this.herdrTriedAt = this.runtime.monotonic();
        },
      )
      .finally(() => {
        this.terminalsReading = undefined;
      });
    return this.terminalsReading;
  }

  private readProcesses(): Promise<void> {
    if (this.parentsReading) return this.parentsReading;
    if (this.runtime.monotonic() - this.parentsAt < PROCESSES_EVERY_MS) return Promise.resolve();
    const takenAt = this.runtime.monotonic();
    this.parentsAt = takenAt;
    this.parentsReading = processParents(this.programs)
      .then(
        async (table) => {
          if (table !== null) {
            this.parents = table.parents;
            this.codexPids = table.codex;
            this.parentsRead = true;
            this.parentsTakenAt = takenAt;
            await this.findCodex(takenAt);
          }
        },
        () => {},
      )
      .finally(() => {
        this.parentsReading = undefined;
      });
    return this.parentsReading;
  }

  /**
   * CC-65: each codex ps named that the core holds no session of yet, as a session of its own,
   * once lsof told the folder it works in: one the app did not start, which reports nothing but
   * that it runs. A codex under another codex is that one's, and one in a terminal the app
   * started for a Codex session is that session (placeCodex). One the system's first process
   * holds is no session a person works in: Codex's own daemon is one, which a start's
   * --no-daemon keeps the app's sessions from starting.
   */
  private async findCodex(takenAt: number): Promise<void> {
    const hosts = new Set<number>();
    for (const terminal of this.terminalList) {
      if (terminal.live && terminal.pid !== undefined && terminal.labels[ENGINE_LABEL.key] === ENGINE_LABEL.value) hosts.add(terminal.pid);
    }
    const now = this.runtime.monotonic();
    const asked: number[] = [];
    for (const pid of this.codexPids) {
      const parent = this.parents.get(pid);
      if (parent === undefined || parent <= 1) continue;
      const chain = ancestry(pid, this.parents);
      if (chain.slice(1).some((above) => this.codexPids.has(above)) || chain.some((at) => hosts.has(at))) continue;
      const held = this.records.get(codexKey(pid));
      if (held && (held.state !== "ended" || held.hostedIn !== undefined)) continue;
      const tried = this.folderTried.get(pid);
      if (tried !== undefined && now - tried < BINDING_EVERY_MS) continue;
      asked.push(pid);
    }
    for (const pid of this.folderTried.keys()) if (!this.codexPids.has(pid)) this.folderTried.delete(pid);
    if (asked.length === 0) return;
    const folders = await workingFolders(this.programs, asked, this.options.platform ?? process.platform);
    if (this.stopped) return;
    const under = this.options.codexUnder;
    const found: string[] = [];
    for (const pid of asked) {
      const folder = folders.get(pid);
      if (folder === undefined || (under !== undefined && folder !== under && !folder.startsWith(`${under}/`))) {
        this.folderTried.set(pid, now);
        continue;
      }
      this.folderTried.delete(pid);
      // Gone since ps listed it, or held since by its terminal or its notify.
      if (!this.codexPids.has(pid) || this.codexSessionOf(pid) !== undefined) continue;
      const record: SessionRecord = {
        key: codexKey(pid),
        engine: "codex",
        cwd: folder,
        pid,
        state: "not_reported",
        since: this.runtime.now(),
        placedByHook: false,
        heardFromHooks: false,
        heardFromAgents: false,
        heardAt: takenAt,
      };
      this.records.set(record.key, record);
      found.push(folder);
    }
    this.hold();
    // Its folder's board and task, within this view's wait: until then, the view does not list it.
    await Promise.allSettled(found.map((folder) => this.readBinding(folder)));
  }

  /**
   * CC-65: each of the app's own Codex terminals as its session: the folder herdr-core started
   * it in, and its state as Codex reports it there, placed when herdr-core's reading changes;
   * ended once the terminal has finished. A session in one that ps or notify told of before
   * herdr-core listed the terminal is folded into it. A turn's end notify told of is newer news
   * than a reading that reports nothing, or that began before it: that reading does not take it
   * back.
   */
  private placeCodex(): void {
    const hosts = new Map<number, { key: string; status: Terminal["status"] }>();
    const older = (status: Terminal["status"], than: number) => status === undefined || (status.at !== undefined && status.at < than);
    for (const terminal of this.terminalList) {
      if (terminal.labels[ENGINE_LABEL.key] !== ENGINE_LABEL.value || terminal.pid === undefined) continue;
      const key = codexKey(terminal.pid);
      let record = this.records.get(key);
      if (!terminal.live) {
        if (record?.hostedIn === terminal.address && record.state !== "ended") this.place(record, { state: "ended" });
        continue;
      }
      hosts.set(terminal.pid, { key, status: terminal.status });
      if (record && record.state === "ended" && record.hostedIn !== terminal.address) {
        this.records.delete(key);
        record = undefined;
      }
      if (!record) {
        if (terminal.cwd === undefined) continue;
        record = {
          key,
          engine: "codex",
          cwd: terminal.cwd,
          pid: terminal.pid,
          state: "started",
          since: this.runtime.now(),
          placedByHook: false,
          heardFromHooks: false,
          heardFromAgents: false,
          heardAt: this.runtime.monotonic(),
        };
        this.records.set(key, record);
        this.hold();
      }
      record.hostedIn = terminal.address;
      if (terminal.cwd !== undefined) record.cwd = terminal.cwd;
      const said = signatureOf(terminal.status);
      if (said !== record.herdrSaid) {
        record.herdrSaid = said;
        if (!(record.placedByHook && older(terminal.status, record.since))) this.place(record, stateOfTerminal(terminal.status), terminal.status?.at);
      }
      void this.readBinding(record.cwd);
    }
    if (hosts.size === 0) return;
    for (const record of [...this.records.values()]) {
      if (record.engine !== "codex" || record.hostedIn !== undefined || record.pid === undefined) continue;
      const chain = this.parentsRead ? ancestry(record.pid, this.parents) : [record.pid];
      const host = chain.map((pid) => hosts.get(pid)).find((found) => found !== undefined);
      const hosted = host === undefined ? undefined : this.records.get(host.key);
      if (!host || !hosted || hosted === record) continue;
      // npm's codex is node, which runs Codex's own program under it: notify's parent is that one.
      if (record.heardFromHooks) {
        hosted.heardFromHooks = true;
        if (record.state === "turn_ended" && older(host.status, record.since)) {
          hosted.placedByHook = true;
          this.place(hosted, { state: "turn_ended" }, record.since);
        }
      }
      this.records.delete(record.key);
    }
  }

  private readBinding(cwd: string): Promise<void> {
    const held = this.bindings.get(cwd);
    if (held?.reading) return held.reading;
    if (held && this.runtime.monotonic() - held.at < BINDING_EVERY_MS) return Promise.resolve();
    const entry = held ?? { at: -Infinity };
    entry.at = this.runtime.monotonic();
    entry.reading = bindingOf(this.programs, cwd)
      .then(
        (binding) => {
          entry.binding = binding;
        },
        // Never left unhandled, which would end the core: the folder keeps what it had.
        () => {},
      )
      .finally(() => {
        entry.reading = undefined;
      });
    this.bindings.set(cwd, entry);
    return entry.reading;
  }

  private readAgents(): Promise<void> {
    const claude = this.claude;
    if (!claude) {
      this.agents = { status: "off", message: "The app named no claude, so the core does not run claude agents --json." };
      return Promise.resolve();
    }
    if (this.agentsReading) return this.agentsReading;
    if (this.runtime.monotonic() - this.agentsAt < AGENTS_EVERY_MS) return Promise.resolve();
    this.agentsAt = this.runtime.monotonic();
    if (this.agents.status === "off") this.agents = { status: "polling" };
    this.agentsReading = listAgents(this.programs, claude, this.options.env.HOME)
      .then(
        async (agents) => {
          if (this.stopped || claude !== this.claude) return;
          this.merge(agents);
          this.agents = { status: "polling" };
          await Promise.allSettled([...this.records.values()].map((record) => this.readBinding(record.cwd)));
        },
        (error: Error) => {
          this.agents = { status: "failed", message: error.message };
        },
      )
      .finally(() => {
        this.agentsReading = undefined;
      });
    return this.agentsReading;
  }

  // --- The sessions ---------------------------------------------------------------------

  /** A session's state, since `at` when the source said when it began (CC-65: herdr-core does), else now. */
  private place(record: SessionRecord, said: StateOf, at?: number): void {
    if (record.state !== said.state || record.waitingFor !== said.waitingFor) {
      record.state = said.state;
      record.since = at === undefined ? this.runtime.now() : Math.min(at, this.runtime.now());
      if (said.waitingFor === undefined) delete record.waitingFor;
      else record.waitingFor = said.waitingFor;
    }
    if (said.state === "ended") record.endedAt ??= this.runtime.monotonic();
    else delete record.endedAt;
  }

  /** The list's sessions, each matched to one the core holds by its id, else its process. */
  private merge(agents: Agent[]): void {
    const listed = new Set<string>();
    for (const agent of agents) {
      const key = agent.sessionId ?? (agent.pid !== undefined ? `pid:${agent.pid}` : agent.id !== undefined ? `agent:${agent.id}` : undefined);
      if (key === undefined) continue;
      let record = this.records.get(key);
      if (!record && agent.pid !== undefined) record = [...this.records.values()].find((held) => held.engine === "claude" && held.pid === agent.pid);
      if (!record) {
        record = {
          key,
          engine: "claude",
          cwd: agent.cwd,
          state: agent.state,
          since: this.runtime.now(),
          placedByHook: false,
          heardFromHooks: false,
          heardFromAgents: true,
          heardAt: this.runtime.monotonic(),
        };
        if (agent.sessionId !== undefined) record.sessionId = agent.sessionId;
        if (agent.waitingFor !== undefined) record.waitingFor = agent.waitingFor;
        if (agent.state === "ended") record.endedAt = this.runtime.monotonic();
        this.records.set(key, record);
      } else if (!record.placedByHook) {
        this.place(record, agent);
      } else if (agent.state === "ended") {
        // The hooks' state is fresher than any list, but a list that holds no live process for
        // the session says it has gone.
        this.place(record, { state: "ended" });
      }
      record.heardFromAgents = true;
      record.heardAt = this.runtime.monotonic();
      if (record.pid === undefined && agent.pid !== undefined) record.pid = agent.pid;
      if (agent.name !== undefined) record.name = agent.name;
      if (!record.heardFromHooks) record.cwd = agent.cwd;
      listed.add(record.key);
    }
    // A session only the list knew, which the list no longer holds, has ended.
    for (const record of this.records.values()) {
      if (record.heardFromAgents && !record.heardFromHooks && !listed.has(record.key) && record.state !== "ended") {
        this.place(record, { state: "ended" });
      }
    }
    this.hold();
  }

  /** A session whose process has gone has ended, whatever its last hook said. */
  private endGoneProcesses(): void {
    if (!this.parentsRead) return;
    for (const record of this.records.values()) {
      // Only processes read after the session was last heard from can say it has gone.
      if (record.heardAt >= this.parentsTakenAt) continue;
      if (record.pid !== undefined && record.state !== "ended" && !this.parents.has(record.pid)) {
        this.place(record, { state: "ended" });
      }
    }
  }

  /** Forgets sessions that ended long enough ago, and the folders no session it holds is in. */
  private forget(): void {
    const now = this.runtime.monotonic();
    for (const [key, record] of this.records) {
      if (record.endedAt !== undefined && now - record.endedAt >= ENDED_KEEP_MS) this.records.delete(key);
    }
    const folders = new Set([...this.records.values()].map((record) => record.cwd));
    for (const [cwd, entry] of this.bindings) if (!folders.has(cwd) && !entry.reading) this.bindings.delete(cwd);
    for (const pid of this.folderTried.keys()) if (!this.codexPids.has(pid)) this.folderTried.delete(pid);
  }

  /** Keeps at most SESSIONS_HELD, forgetting first the ones that ended first, then the oldest. */
  private hold(): void {
    if (this.records.size <= SESSIONS_HELD) return;
    const order = [...this.records.values()].sort(
      (a, b) => Number(b.endedAt !== undefined) - Number(a.endedAt !== undefined) || a.since - b.since,
    );
    for (const record of order.slice(0, this.records.size - SESSIONS_HELD)) this.records.delete(record.key);
  }

  /** The session running in a terminal whose program is `pid`: its own, or the nearest under it. */
  private sessionIn(pid: number, except: SessionRecord): SessionRecord | undefined {
    let best: { record: SessionRecord; depth: number } | undefined;
    for (const record of this.records.values()) {
      if (record === except || record.pid === undefined) continue;
      const depth = ancestry(record.pid, this.parents).indexOf(pid);
      if (depth >= 0 && (best === undefined || depth < best.depth)) best = { record, depth };
    }
    return best?.record;
  }

  /**
   * Who started a session: through CC, when the herdr-core terminal it runs in carries the
   * label the core puts on its own; a Lead, when the session it was started from has no task,
   * found through herdr-core's parent terminal, else through its processes' parents; else
   * the person, elsewhere.
   */
  private starter(record: SessionRecord): Pick<SessionRow, "started_by" | "lead" | "terminal"> {
    // CC-65: a Codex session in a terminal the app started for it, also once it has ended.
    if (record.hostedIn !== undefined) return { started_by: "cc", terminal: record.hostedIn };
    if (record.pid === undefined) return { started_by: "you" };
    const chain = this.parentsRead ? ancestry(record.pid, this.parents) : [record.pid];
    const byPid = new Map<number, Terminal>();
    for (const terminal of this.terminalList) if (terminal.pid !== undefined && terminal.live) byPid.set(terminal.pid, terminal);
    const terminal = chain.map((pid) => byPid.get(pid)).find((found) => found !== undefined);
    const answer: Pick<SessionRow, "started_by" | "lead" | "terminal"> = { started_by: "you" };
    if (terminal) answer.terminal = terminal.address;
    if (terminal && terminal.labels[CC_LABEL.key] === CC_LABEL.value) return { ...answer, started_by: "cc" };
    let parent: SessionRecord | undefined;
    if (terminal?.parent !== undefined) {
      const above = this.terminalList.find((candidate) => candidate.address === terminal.parent);
      if (above?.pid !== undefined) parent = this.sessionIn(above.pid, record);
    }
    if (!parent) {
      const byProcess = new Map<number, SessionRecord>();
      for (const held of this.records.values()) if (held !== record && held.pid !== undefined) byProcess.set(held.pid, held);
      parent = chain
        .slice(1)
        .map((pid) => byProcess.get(pid))
        .find((found) => found !== undefined);
    }
    const binding = parent ? this.bindings.get(parent.cwd)?.binding : undefined;
    if (parent && binding && binding.task === undefined) return { ...answer, started_by: "lead", lead: parent.key };
    return answer;
  }

  /**
   * CC-65: whether a session is one the view lists. A Codex session that only ps told of is
   * one while it works in a board's checkout or one of its worktrees, as its folder binds it.
   */
  private listed(record: SessionRecord): boolean {
    if (record.engine !== "codex" || record.hostedIn !== undefined || record.heardFromHooks) return true;
    return this.bindings.get(record.cwd)?.binding?.board !== undefined;
  }

  private build(): SessionsView {
    const records = [...this.records.values()]
      .filter((record) => this.listed(record))
      .sort((a, b) => b.since - a.since || (a.key < b.key ? -1 : a.key > b.key ? 1 : 0));
    const rows = records.slice(0, SESSIONS_ROWS).map((record): SessionRow => {
      const binding = this.bindings.get(record.cwd)?.binding ?? {};
      const starter = this.starter(record);
      return {
        id: record.key,
        engine: record.engine,
        cwd: record.cwd,
        ...(binding.branch !== undefined ? { branch: binding.branch } : {}),
        ...(binding.board !== undefined ? { board: binding.board } : {}),
        ...(binding.task !== undefined ? { task: binding.task } : {}),
        started_by: starter.started_by,
        ...(starter.lead !== undefined ? { lead: starter.lead } : {}),
        ...(starter.terminal !== undefined ? { terminal: starter.terminal } : {}),
        state: record.state,
        ...(record.waitingFor !== undefined ? { waiting_for: record.waitingFor } : {}),
        since: new Date(record.since).toISOString(),
        ...(record.pid !== undefined ? { pid: record.pid } : {}),
        ...(record.name !== undefined ? { name: record.name } : {}),
        heard_from: record.heardFromHooks ? "hooks" : record.engine === "claude" ? "agents" : record.hostedIn !== undefined ? "herdr" : "processes",
      };
    });
    // Each message as the protocol holds it: 500 characters at most.
    const said = <T extends { message?: string }>(part: T): T => (part.message === undefined ? { ...part } : { ...part, message: cut(part.message, 500) });
    // CC-57: while herdr-core runs, how many of its terminals are live. The core never stops
    // it, so they run on when the app's window closes, and when the app quits.
    const herdr: SessionsView["herdr"] =
      this.herdr.status === "running" && this.terminalsListed
        ? { status: "running", terminals: this.terminalList.filter((terminal) => terminal.live).length }
        : this.herdr;
    return {
      sessions: { rows, left_out: records.length - rows.length },
      herdr: said(herdr),
      hooks: said(this.hooks),
      agents: said(this.agents),
    };
  }
}
