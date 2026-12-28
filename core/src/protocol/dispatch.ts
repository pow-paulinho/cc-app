// The core's side of the protocol: one request in, at most one answer out.
//
// Every line the core writes answers a request the app sent, with the id the app
// gave it. A line that is not a request (not JSON, not an object, or without an id)
// gets no answer at all, only a note on stderr: the app takes any line it did not
// ask for as something else speaking through the core, and ends the core. Work that
// takes time is answered when it ends, or with a typed timeout once the time the
// request states has passed; the core never sends anything unasked.

import { Sessions } from "../auth/sessions.ts";
// CC-75
import { Account, type AccountWriteFields } from "../auth/account.ts";
import { BOARD_PROTOCOL, type BoardClient, type BoardCredential, isBase } from "../board/client.ts";
import { Exports } from "../board/export.ts";
import { find } from "../board/find.ts";
import { givenAnswers, heldAnswers } from "../board/gate-rules.ts";
import type { ListFilters, ListPages } from "../board/list.ts";
import { Pages, type PlaceParam, placeProblem } from "../board/pages.ts";
import { readinessOf } from "../board/readiness.ts";
import { Reader } from "../board/reader.ts";
import { invalidBoards, type Registry } from "../board/registry.ts";
import { type WriteAction, Writes } from "../board/writes.ts";
import { type AdminList, AdminReads } from "../board/admin-reads.ts";
import { isPreviewAction, planBodyOf } from "../board/plan-writes.ts";
import { setupFrom } from "../board/setup-read.ts";
import { taskSpecOf } from "../board/task-spec.ts";
import { Pairings } from "../pairing/pairing.ts";
import { redact, type Runtime } from "../runtime/index.ts";
import { bundledHerdr, bundledHook, LocalSessions } from "../sessions/sessions.ts";
import type { StartParams } from "../sessions/start.ts";
import { type CycleAnswer, type CycleRequest, CycleRuns } from "../sessions/cycle.ts";
import { taskIdFromBranch } from "../sessions/binding.ts";
// CC-64
import { HostSessions } from "../sessions/hosts.ts";
// CC-73
import { searchable, searchBoards } from "../board/board-search.ts";
import pkg from "../../package.json" with { type: "json" };
import {
  PLAN_BODY_MAX_BYTES,
  DEFAULT_TIMEOUT_MS,
  ENVELOPE_FIELDS,
  type ErrorCode,
  FIND_ROWS,
  MAX_TIMEOUT_MS,
  type Method,
  MIN_TIMEOUT_MS,
  MORE_PARTS,
  params as PARAMS,
  PARAMS_OPTIONAL,
  PROTOCOL,
  REQUEST_ID,
} from "./messages.ts";
import { cut, problems } from "./schema.ts";

export const NAME = "cc-core";
export const VERSION: string = pkg.version;

export type Id = number | string;
export type Answer = { id: Id; result: unknown } | { id: Id; error: { code: ErrorCode; message: string } };

/** A method's typed failure, answered as an error with its code. */
class Refusal extends Error {
  constructor(
    readonly code: ErrorCode,
    message: string,
  ) {
    super(message);
  }
}

type Handler = (params: Record<string, unknown>, signal: AbortSignal) => unknown | Promise<unknown>;

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** A method's name as an error message quotes it, cut short when it is long. */
function quoted(method: string): string {
  return JSON.stringify(method.length > 80 ? `${cut(method, 80)}…` : method);
}

export class Core {
  private readonly inFlight = new Set<AbortController>();
  private readonly handlers: Record<Method, Handler>;
  /** The services, by origin, whose /health this core has read, or is reading, since it started. */
  private readonly servicesChecked = new Set<string>();
  /** A board.write under way: the core sends one write at a time, to any board. */
  private writing = false;
  /** CC-62: the one run of cycle the core holds, until cycle.wait answers its end. */
  private readonly cycleRuns = new CycleRuns();

  constructor(
    private readonly runtime: Runtime,
    private readonly client: BoardClient,
    private readonly registry: Registry,
    private readonly reader: Reader = new Reader(runtime, client, registry),
    private readonly pairings: Pairings = new Pairings(runtime),
    private readonly pages: Pages = new Pages(runtime, client, registry, reader),
    private readonly writes: Writes = new Writes(runtime, client),
    private readonly exports: Exports = new Exports(runtime, client, registry),
    private readonly sessions: Sessions = new Sessions(runtime),
    // CC-41
    private readonly adminReads: AdminReads = new AdminReads(runtime, client),
    // CC-52: this Mac's Claude Code sessions, with what the bundle carries beside the core. Of
    // the core's environment they read HOME, TMPDIR and the locale, and no more; CC-60 adds
    // cc-hook, for the sessions the core starts, and SSH_AUTH_SOCK, which only a start's git
    // fetch gets.
    private readonly localSessions: LocalSessions = new LocalSessions(runtime, {
      ...bundledHerdr(process.execPath),
      hook: bundledHook(process.execPath),
      env: {
        HOME: process.env.HOME,
        TMPDIR: process.env.TMPDIR,
        LANG: process.env.LANG,
        LC_ALL: process.env.LC_ALL,
        LC_CTYPE: process.env.LC_CTYPE,
        SSH_AUTH_SOCK: process.env.SSH_AUTH_SOCK,
      },
    }),
    // CC-64: sessions on an SSH machine. Of the core's environment they read HOME and the
    // agent's socket, SSH_AUTH_SOCK, as the app hands them, and no more.
    private readonly hostSessions: HostSessions = new HostSessions(runtime, {
      env: { HOME: process.env.HOME, SSH_AUTH_SOCK: process.env.SSH_AUTH_SOCK },
    }),
    // CC-75: who the person signed in is, and a project or a repository made as them, with the
    // session the app handed back.
    private readonly account: Account = new Account(runtime, sessions),
  ) {
    this.handlers = {
      hello: (params) => this.hello(params),
      "boards.set": (params) => this.setBoards(params),
      "boards.status": () => ({ boards: this.registry.states() }),
      "board.check": (params, signal) => this.checkBoard(params, signal),
      "service.health": (params, signal) => this.health(params, signal),
      "reader.visible": (params) => this.readerVisible(params),
      "reader.follow": (params) => this.readerFollow(params),
      "board.view": (params) => this.boardView(params),
      "board.refresh": (params) => this.refreshBoard(params),
      // CC-52
      "sessions.view": (params) => this.sessionsView(params),
      // CC-57: a board's checkout on this Mac.
      "checkout.check": (params) => this.localSessions.checkout(params.board as string, params.path as string),
      // CC-60: a session's start through the gate, which only a confirmed write sends.
      "session.start": (params, signal) => this.localSessions.startSession(params as StartParams, signal),
      // CC-62: the task's own worktree, and a close or a send-back run there as cycle; CC-83: a hand-in too.
      "worktree.find": (params) =>
        this.localSessions.worktree(params.board as string, params.checkout as string, params.branch as string),
      "cycle.run": (params) => this.runCycle(params),
      "cycle.wait": (params, signal) => this.waitCycle(params.run as string, signal),
      // CC-61: the attach the app's terminal view runs for a session's terminal. The core runs none.
      "terminal.attach": (params) => this.localSessions.attach(params.terminal as string),
      "page.open": (params) => this.openPage(params),
      "page.view": (params) => this.pageView(params),
      "page.close": (params) => this.closePage(params),
      "pair.start": (params, signal) => this.startPairing(params, signal),
      "pair.wait": (params, signal) => this.waitForPairing(params, signal),
      "pair.cancel": (params, signal) => this.cancelPairing(params, signal),
      "pair.revoke": (params, signal) => this.revokeKey(params, signal),
      find: (params) => this.find(params),
      "board.list": (params) => this.boardList(params),
      // CC-85
      "gate.readiness": (params) => this.gateReadiness(params),
      "board.write": (params, signal) => this.write(params, signal),
      "page.more": (params) => this.morePage(params),
      // Pairing with an invite ticket, and the board's export (CC-36).
      "pair.ticket": (params) => this.ticketPairing(params),
      "export.start": (params, signal) => this.startExport(params, signal),
      "export.part": (params) => this.exportPart(params),
      "export.close": (params) => this.closeExport(params),
      "auth.code": (params, signal) => this.requestCode(params, signal),
      "auth.verify": (params, signal) => this.verify(params, signal),
      "session.set": (params) => this.setSessions(params),
      "session.list": (params, signal) => this.listSessions(params, signal),
      "session.revoke": (params, signal) => this.revokeSession(params, signal),
      "auth.logout": (params, signal) => this.signOut(params, signal),
      // CC-39.
      "board.preview": (params, signal) => this.preview(params, signal),
      "plan.body": (params, signal) => this.planBody(params, signal),
      // CC-41
      "board.mint": (params, signal) => this.write(params, signal),
      "admin.read": (params, signal) => this.adminRead(params, signal),
      // CC-82
      "setup.read": (params, signal) => this.setupRead(params, signal),
      // CC-64
      "hosts.view": (params) => this.hostsView(params),
      // CC-73: ⌘K's search of the boards, which the person chose.
      "find.board": (params, signal) => this.findBoard(params, signal),
      // CC-75
      "account.read": (params, signal) => this.account.read(this.serviceBase(params), signal),
      "account.write": (params, signal) => this.accountWrite(params, signal),
      // CC-74
      "task.spec": (params, signal) => this.taskSpec(params, signal),
    };
  }

  /** Ends every request still running, and every read: the app has gone, and nobody reads their answers. */
  abortAll(): void {
    this.localSessions.stop();
    // CC-64
    this.hostSessions.stop();
    this.reader.stop();
    this.pages.closeAll();
    this.pairings.stop();
    this.exports.release();
    for (const controller of this.inFlight) controller.abort();
  }

  /** Answers one line, or returns null when the line is not a request. Never throws. */
  async handle(line: string): Promise<Answer | null> {
    if (line.trim() === "") return null;
    let request: unknown;
    try {
      request = JSON.parse(line);
    } catch {
      this.runtime.log("a line that is not JSON went unanswered");
      return null;
    }
    if (!isObject(request)) {
      this.runtime.log("a line that is not a JSON object went unanswered");
      return null;
    }
    const id = request.id;
    if (problems(REQUEST_ID, id).length > 0) {
      this.runtime.log("a request without a usable id went unanswered");
      return null;
    }
    const answerId = id as Id;
    const error = (code: ErrorCode, message: string): Answer => ({ id: answerId, error: { code, message } });

    const method = request.method;
    if (typeof method !== "string") return error("malformed", "A request names its method in a string.");
    const unknown = Object.keys(request).filter((key) => !ENVELOPE_FIELDS.has(key));
    if (unknown.length > 0) {
      return error("malformed", `A request has no field ${quoted(unknown[0] ?? "")}.`);
    }
    if (!Object.hasOwn(this.handlers, method)) {
      return error("unknown_method", `This core does not know the method ${quoted(method)}.`);
    }
    const timeout = request.timeout_ms ?? DEFAULT_TIMEOUT_MS;
    if (typeof timeout !== "number" || !Number.isInteger(timeout) || timeout < MIN_TIMEOUT_MS || timeout > MAX_TIMEOUT_MS) {
      return error("malformed", `timeout_ms is a whole number of milliseconds from ${MIN_TIMEOUT_MS} to ${MAX_TIMEOUT_MS}.`);
    }
    const known = method as Method;
    let params = request.params;
    if (params === undefined && PARAMS_OPTIONAL.has(known)) params = {};
    const found = params === undefined ? ["$.params is missing"] : problems(PARAMS[known], params, "$.params");
    // A problem names the field, which can be as long as the line: cut to the 500
    // characters an error message may have.
    if (found.length > 0) return error("invalid_params", cut(`${found[0]}.`, 500));

    const controller = new AbortController();
    this.inFlight.add(controller);
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      const work = Promise.resolve().then(() => this.handlers[known](params as Record<string, unknown>, controller.signal));
      const deadline = new Promise<never>((_, reject) => {
        timer = setTimeout(() => {
          controller.abort();
          reject(new Refusal("timeout", `${method} did not finish within ${timeout} ms.`));
        }, timeout);
      });
      const result = await Promise.race([work, deadline]);
      return { id: answerId, result };
    } catch (thrown) {
      if (thrown instanceof Refusal) return error(thrown.code, thrown.message);
      if (controller.signal.aborted) return null;
      this.runtime.log(`${method} failed inside the core (${thrown instanceof Error ? thrown.name : typeof thrown})`);
      return error("internal", `${method} failed inside the core.`);
    } finally {
      clearTimeout(timer);
      this.inFlight.delete(controller);
    }
  }

  private hello(params: Record<string, unknown>) {
    const theirs = params.protocol;
    if (typeof theirs === "number" && theirs !== PROTOCOL) {
      throw new Refusal(
        "protocol_mismatch",
        `This core speaks protocol ${PROTOCOL} and the app speaks ${theirs}: the app and its core come from different builds.`,
      );
    }
    return { name: NAME, version: VERSION, protocol: PROTOCOL };
  }

  private setBoards(params: Record<string, unknown>) {
    const boards = params.boards as BoardCredential[];
    const invalid = invalidBoards(boards);
    if (invalid) throw new Refusal("invalid_params", `${invalid}.`);
    this.registry.set(boards);
    this.reader.boardsChanged();
    this.pages.boardsChanged();
    for (const base of this.registry.origins()) {
      if (this.servicesChecked.has(base)) continue;
      this.servicesChecked.add(base);
      void this.checkService(base);
    }
    return { boards: this.registry.states() };
  }

  /**
   * Reads a service's /health once, at the start: the first time boards.set brings a
   * board there. It runs on after boards.set has answered, and answers nothing itself:
   * what it finds reaches the app as the state of the service's boards, in
   * boards.status. A service behind a sign-in, one that needs a newer protocol, or one
   * that does not answer marks its boards that have not been read yet.
   */
  private async checkService(base: string): Promise<void> {
    const controller = new AbortController();
    this.inFlight.add(controller);
    let timedOut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      controller.abort();
    }, DEFAULT_TIMEOUT_MS);
    try {
      const answer = await this.serviceHealth(base, controller.signal);
      if (answer.status !== "ok") this.registry.serviceAnswered(base, answer.status, answer.message);
    } catch {
      // Aborted. On a timeout the service did not answer; otherwise the core is exiting.
      if (timedOut) {
        this.registry.serviceAnswered(
          base,
          "unreachable",
          `${new URL(base).host}/health did not answer within ${DEFAULT_TIMEOUT_MS / 1000} s.`,
        );
      }
    } finally {
      clearTimeout(timer);
      this.inFlight.delete(controller);
    }
  }

  /** Reads a cheap route of the board with its key, and answers the board's state after it. */
  private async checkBoard(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.board as string;
    const credential = this.registry.credential(id);
    if (!credential) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    const result = await this.client.get(credential, "mode", signal);
    if (result.kind === "over_budget") throw new Refusal("over_budget", result.message);
    // boards.set may have removed the board, or replaced its key, while it was read.
    const state = this.registry.record(id, result, credential);
    if (!state) throw new Refusal("unknown_board", `This core no longer holds a key for ${id}.`);
    return state;
  }

  private readerVisible(params: Record<string, unknown>) {
    const visible = params.visible as boolean;
    const forward = params.forward === true;
    if (forward && !visible) throw new Refusal("invalid_params", "$.params.forward is true only with visible.");
    this.reader.setVisible(visible, forward);
    // No window shows a page any more: every page closes, and its reads stop.
    if (!visible) this.pages.closeAll();
    return { visible };
  }

  private readerFollow(params: Record<string, unknown>) {
    this.reader.setFollow(params.follow as boolean);
    return { follow: this.reader.following };
  }

  /** This Mac's sessions (CC-52): local, so it asks the board nothing. */
  private async sessionsView(params: Record<string, unknown>) {
    try {
      return await this.localSessions.view({ claude: params.claude as string | undefined, revision: params.revision as string | undefined });
    } catch (error) {
      throw new Refusal("invalid_params", (error as Error).message);
    }
  }

  /** CC-64: the sessions on the SSH hosts the person named, read with /usr/bin/ssh; it asks the board nothing. */
  private async hostsView(params: Record<string, unknown>) {
    try {
      return await this.hostSessions.view({ hosts: params.hosts as string[], revision: params.revision as string | undefined });
    } catch (error) {
      throw new Refusal("invalid_params", (error as Error).message);
    }
  }

  private boardView(params: Record<string, unknown>) {
    const id = params.board as string;
    const held = this.reader.view(id, {
      inProgress: params.in_progress_rows as number | undefined,
      inReview: params.in_review_rows as number | undefined,
    });
    if (!held) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    if (params.revision === held.revision) return { board: id, revision: held.revision, unchanged: true };
    return { board: id, revision: held.revision, view: held.view };
  }

  private refreshBoard(params: Record<string, unknown>) {
    const id = params.board as string;
    const outcome = this.reader.refresh(id);
    if (!outcome) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    return { board: id, outcome };
  }

  private openPage(params: Record<string, unknown>) {
    const id = params.board as string;
    const place = params.place as PlaceParam;
    const problem = placeProblem(place);
    if (problem) throw new Refusal("invalid_params", problem);
    const page = this.pages.open(id, place);
    if (!page) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    return { page };
  }

  private pageView(params: Record<string, unknown>) {
    const id = params.page as string;
    // CC-72: the page of the page's list the app shows.
    const held = this.pages.view(id, params.list_page as number | undefined);
    if (!held) throw new Refusal("unknown_page", `This core holds no page ${id}: it was closed.`);
    if (params.revision === held.revision) return { page: id, revision: held.revision, unchanged: true };
    return { page: id, revision: held.revision, view: held.view };
  }

  private closePage(params: Record<string, unknown>) {
    const id = params.page as string;
    return { page: id, closed: this.pages.close(id) };
  }

  /**
   * page.more (CC-33): the next older page of a task's history, or a Done task's records, owed a
   * read in the board's line. CC-73: or a task's newest events again, or a page of a list the
   * page holds, the one that holds row `from`, with no read.
   */
  private morePage(params: Record<string, unknown>) {
    const id = params.page as string;
    const outcome = this.pages.more(id, (params.part as (typeof MORE_PARTS)[number] | undefined) ?? "history", (params.from as number | undefined) ?? 0);
    if (!outcome) throw new Refusal("unknown_page", `This core holds no page ${id}: it was closed.`);
    return { page: id, outcome };
  }

  /**
   * Finds tasks, zones and plans in what the reader holds of every board the core holds a
   * key for (CC-24): it reads nothing, writes nothing, and keeps neither the query nor what
   * it found. Its log line has how many it found and the time it took, never the query.
   */
  private find(params: Record<string, unknown>) {
    const started = this.runtime.monotonic();
    const boards = this.registry.ids().map((board) => ({
      board,
      status: this.registry.state(board)?.status ?? "unchecked",
      ...this.reader.held(board),
    }));
    const result = find(boards, params.query as string, (params.limit as number | undefined) ?? FIND_ROWS);
    const ms = this.runtime.monotonic() - started;
    const found = result.matches.length + result.left_out;
    this.runtime.log(
      `find: ${result.matches.length} of ${found} matches, ${boards.length - result.unread.length} of ${boards.length} boards searched, ${result.stale.length} stale, ${ms.toFixed(1)} ms`,
    );
    return result;
  }

  /**
   * The board's lists (CC-31): every column's rows and counts, narrowed to the filters, from
   * what the reader holds of the board. It reads nothing and writes nothing, as find does,
   * and logs nothing: the app asks for it every two seconds while the Board page shows.
   */
  private boardList(params: Record<string, unknown>) {
    const id = params.board as string;
    const filters = (params.filters ?? {}) as ListFilters;
    if (filters.no_zone === true && filters.zone !== undefined) {
      throw new Refusal("invalid_params", "$.params.filters names a zone and no_zone: a task cannot both declare one and none.");
    }
    // CC-72: the page of each column the app shows.
    const held = this.reader.boardList(id, filters, params.pages as ListPages | undefined);
    if (!held) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    if (params.revision === held.revision) return { board: id, revision: held.revision, unchanged: true };
    return { board: id, revision: held.revision, list: held.list };
  }

  /**
   * How near a task is to the gate with the answers a person is typing in its scope form (CC-85),
   * by the board's rules the core holds a copy of (board/readiness.ts): from the zones the reader
   * holds, and the access requests as an open page of the task holds them, the approved ones it
   * read with the pending ones the reader holds (Pages.requestsOf, PROTOCOL.md). It reads nothing
   * and writes nothing, as find does, and logs nothing: the app asks as the person types, and the
   * answers are theirs.
   */
  private gateReadiness(params: Record<string, unknown>) {
    const board = params.board as string;
    if (!this.registry.credential(board)) throw new Refusal("unknown_board", `This core holds no key for ${board}.`);
    const task = params.task as string;
    const held = this.reader.held(board);
    // An answer left out is as the board holds it: as the reader last read the task.
    const facts = held?.tasks?.find((one) => one.id === task);
    const readiness = readinessOf({
      board,
      task,
      answers: givenAnswers(params.answers as Record<string, unknown>),
      held: facts && heldAnswers(facts),
      zones: held?.zones,
      // As an open page of the task holds them: none read, and a high-risk zone is unread.
      requests: this.pages.requestsOf(board, task),
      now: new Date(this.runtime.now()),
    });
    return { board, task, readiness };
  }

  /**
   * Sends one write a person confirmed in the app, once (board/writes.ts), and answers how it
   * ended: done, refused in the board's own words, or failed, saying whether it was sent.
   * Done, the board's next read comes as soon as the reader's floor allows, and the pages it
   * concerns read again.
   */
  private async write(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.board as string;
    const action = params.action as WriteAction;
    const credential = this.registry.credential(id) ?? this.newBoard(id, action, params.fields);
    if (!credential) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    if (this.writing) {
      return { board: id, action, status: "failed", sent: false, message: "Another decision is on its way to a board, so nothing was sent." };
    }
    this.writing = true;
    try {
      // The person's session at the board's service, for an action whose row names it (CC-37).
      const person = this.sessions.token(credential.base);
      let outcome: Awaited<ReturnType<Writes["send"]>>;
      try {
        outcome = await this.writes.send(credential, action, params.fields, signal, person, (session) =>
          this.sessions.forget(credential.base, session),
        );
      } catch (error) {
        // CC-39: fields the schema lets through and the table does not take, such as a plan's
        // title of spaces, or a move to no item. Nothing was sent.
        if (signal.aborted) throw error;
        throw new Refusal("invalid_params", "$.params.fields is not a write the board takes.");
      }
      switch (outcome.status) {
        case "over_budget":
          throw new Refusal("over_budget", outcome.message);
        case "done": {
          // CC-41: what a board.mint made goes back in its secret answer, and nowhere else.
          if (outcome.minted !== undefined) return { board: id, action, status: "done", ...outcome.minted };
          // CC-38: the interview writes nothing on the board, so nothing is read again for it.
          // CC-41: nor is a board this core holds no key for yet, a code confirmed into it.
          if (action !== "task.interview" && this.registry.credential(id)) {
            this.reader.wrote(id);
            const plan = action === "task.file" ? (params.fields as { plan?: string }).plan : undefined;
            // CC-39: a plan's write reads the board's plans' pages again too; CC-41: a change to
            // the settings or the zone map, that page (pages.ts).
            this.pages.wrote(id, outcome.task, plan, action);
          }
          // A decision, as the paired Mac or as the signed-in person (CC-37), names only who the board recorded.
          if (action === "access.decide" || action === "access.decide.person") {
            return outcome.recorded_by === undefined
              ? { board: id, action, status: "done" }
              : { board: id, action, status: "done", recorded_by: outcome.recorded_by };
          }
          const { status: _, ...made } = outcome;
          return { board: id, action, status: "done", ...made };
        }
        case "refused":
          return outcome.failures === undefined
            ? { board: id, action, status: "refused", http: outcome.http, message: outcome.message }
            : { board: id, action, status: "refused", http: outcome.http, message: outcome.message, failures: outcome.failures };
        case "failed":
          return { board: id, action, status: "failed", sent: outcome.sent, message: outcome.message };
      }
    } finally {
      this.writing = false;
    }
  }

  /**
   * CC-62: a close or a send-back a person confirmed in the app, and since CC-83 a hand-in, set
   * going once as cycle in the task's own worktree, on the person's own cycle login: the core
   * holds no key for it, and needs none. One at a time with the board's writes, as each is a
   * decision, until cycle ends. Done, or ended without saying, the board's next read comes soon
   * and the task's page reads again, when the core holds the board. cycle.wait answers its end.
   */
  private async runCycle(params: Record<string, unknown>) {
    const request = params as unknown as CycleRequest;
    const { board, action, worktree, fields } = request;
    if (taskIdFromBranch(request.branch) !== fields.task) {
      throw new Refusal("invalid_params", "$.params.branch does not bind $.params.fields.task.");
    }
    if (this.writing) {
      const message = "Another decision is on its way to a board, so cycle was not run.";
      return { board, action, status: "failed", task: fields.task, worktree, ran: false, message };
    }
    this.writing = true;
    const startedAt = this.runtime.monotonic();
    let start: Awaited<ReturnType<LocalSessions["cycle"]>>;
    try {
      start = await this.localSessions.cycle(request);
    } catch (error) {
      this.writing = false;
      // A request the schema lets through and cycle.ts does not take: nothing was run.
      throw new Refusal("invalid_params", cut(`${(error as Error).message}.`, 500));
    }
    if (start.status !== "running") {
      this.writing = false;
      return start;
    }
    const ended = start.ended
      .then((answer: CycleAnswer) => {
        const changed = answer.status === "done" || (answer.status === "failed" && answer.ran);
        if (changed && this.registry.credential(board)) {
          this.reader.wrote(board);
          this.pages.wrote(board, fields.task, undefined, action);
        }
        this.runtime.log(`cycle ${board}: ${action}, ${answer.status}, ${Math.round(this.runtime.monotonic() - startedAt)} ms`);
        return answer;
      })
      .finally(() => {
        this.writing = false;
      });
    return { board, action, status: "running", task: fields.task, worktree, run: this.cycleRuns.hold(ended) };
  }

  /** CC-62: how the run of cycle ended, once it has; `unknown` for a run this core does not hold. */
  private async waitCycle(run: string, signal: AbortSignal) {
    return (await this.cycleRuns.wait(run, signal)) ?? { run, status: "unknown" };
  }

  // --- Signing a person in (CC-37) ---------------------------------------------------------

  /** A service's base, as every sign-in request names it: https, or http on this machine. */
  private serviceBase(params: Record<string, unknown>): string {
    const base = params.base as string;
    if (!isBase(base)) throw new Refusal("invalid_params", "$.params.base must be https, or http on this machine.");
    return base;
  }

  private requestCode(params: Record<string, unknown>, signal: AbortSignal) {
    return this.sessions.requestCode(this.serviceBase(params), params.email as string, signal);
  }

  private verify(params: Record<string, unknown>, signal: AbortSignal) {
    return this.sessions.verify(this.serviceBase(params), params.email as string, params.code as string, signal);
  }

  /** The sessions the app holds, which replace the core's: one for each service at most. */
  private setSessions(params: Record<string, unknown>) {
    const sessions = params.sessions as { base: string; token: string }[];
    const origins = new Set<string>();
    for (const [index, session] of sessions.entries()) {
      if (!isBase(session.base)) {
        throw new Refusal("invalid_params", `$.params.sessions[${index}].base must be https, or http on this machine.`);
      }
      const at = new URL(session.base).origin;
      if (origins.has(at)) throw new Refusal("invalid_params", `$.params.sessions[${index}] names a service named before it.`);
      origins.add(at);
    }
    return this.sessions.set(sessions);
  }

  private listSessions(params: Record<string, unknown>, signal: AbortSignal) {
    return this.sessions.list(this.serviceBase(params), signal);
  }

  private revokeSession(params: Record<string, unknown>, signal: AbortSignal) {
    return this.sessions.revoke(this.serviceBase(params), params.session as string, signal);
  }

  private signOut(params: Record<string, unknown>, signal: AbortSignal) {
    return this.sessions.signOut(this.serviceBase(params), signal);
  }

  /**
   * CC-75: a new project, or a repository added to one, as the person signed in at the service
   * confirmed it: once, one at a time with every write to a board.
   */
  private async accountWrite(params: Record<string, unknown>, signal: AbortSignal) {
    const base = this.serviceBase(params);
    const action = params.action as "project.create" | "project.repo";
    if (this.writing) {
      return { action, status: "failed", sent: false, message: "Another decision is on its way to a board, so nothing was sent." };
    }
    this.writing = true;
    try {
      return await this.account.write(base, action, params.fields as AccountWriteFields, signal);
    } finally {
      this.writing = false;
    }
  }

  /**
   * CC-39: what a change to a plan would do, which the board answers and writes nothing for
   * (board/plan-writes.ts, PREVIEWS). It goes as a write does: once, one at a time with the
   * writes, within the budget.
   */
  private async preview(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.board as string;
    const action = params.action;
    if (!isPreviewAction(action)) throw new Refusal("invalid_params", "$.params.action is not a change the board previews.");
    const credential = this.registry.credential(id);
    if (!credential) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    if (this.writing) {
      return { board: id, action, status: "failed", sent: false, message: "Another decision is on its way to a board, so nothing was sent." };
    }
    this.writing = true;
    try {
      let outcome: Awaited<ReturnType<Writes["preview"]>>;
      try {
        // A person's change carries the person's session at the board's service (CC-37).
        outcome = await this.writes.preview(credential, action, params.fields, signal, this.sessions.token(credential.base), (session) =>
          this.sessions.forget(credential.base, session),
        );
      } catch (error) {
        if (signal.aborted) throw error;
        throw new Refusal("invalid_params", "$.params.fields is not a change the board takes.");
      }
      switch (outcome.status) {
        case "over_budget":
          throw new Refusal("over_budget", outcome.message);
        case "preview":
          return { board: id, action, status: "preview", rev: outcome.rev, changes: outcome.changes, impact: outcome.impact };
        case "unchanged":
          return { board: id, action, status: "unchanged" };
        case "refused":
          return { board: id, action, status: "refused", http: outcome.http, message: outcome.message };
        case "failed":
          return { board: id, action, status: "failed", sent: outcome.sent, message: outcome.message };
      }
    } finally {
      this.writing = false;
    }
  }

  /**
   * CC-74: a task's spec whole, as the board holds it, for a person to change: one GET
   * tasks/<task> within the pages' budget, held nowhere once answered (board/task-spec.ts).
   */
  private async taskSpec(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.board as string;
    const task = params.task as string;
    if (!this.registry.credential(id)) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    const started = this.runtime.monotonic();
    const result = await this.pages.readOnce(id, `tasks/${task}`, signal);
    const answer = ((): Record<string, unknown> => {
      if (result === null) return { status: "not_paired", message: `This core holds no key it can use for ${id} now.` };
      switch (result.kind) {
        case "ok": {
          const spec = taskSpecOf(result.body, task);
          return spec ? { status: "content", ...spec } : { status: "refused", message: `${id} answered in a shape this app cannot read.` };
        }
        case "not_found":
          return { status: "not_found", message: `${id} has no task ${task}.` };
        case "wrong_board":
          return { status: "not_found", message: result.message };
        case "not_paired":
          return { status: "not_paired", message: result.message };
        case "unreachable":
        case "outside_perimeter":
        case "paused":
        case "over_budget":
          return { status: "unreachable", message: result.message };
        case "rejected":
        case "too_old":
          return { status: "refused", message: result.message };
      }
    })();
    this.runtime.log(`task spec ${id}: ${answer.status}, ${Math.round(this.runtime.monotonic() - started)} ms`);
    return { board: id, task, ...answer };
  }

  /**
   * CC-39: a plan's body whole, as the board holds it, for a person to change: one GET
   * plans/<id> within the pages' budget, held nowhere once answered.
   */
  private async planBody(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.board as string;
    const plan = params.plan as string;
    if (!this.registry.credential(id)) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    const started = this.runtime.monotonic();
    const result = await this.pages.readOnce(id, `plans/${plan}`, signal);
    const answer = ((): Record<string, unknown> => {
      if (result === null) return { status: "not_paired", message: `This core holds no key it can use for ${id} now.` };
      switch (result.kind) {
        case "ok": {
          const body = planBodyOf(result.body, plan);
          if (body === "refused") {
            return { status: "refused", message: `${plan} holds text this app cannot change as it is. Change it in the console.` };
          }
          if (!body) return { status: "refused", message: `${id} answered in a shape this app cannot read.` };
          const content = { board: id, plan, status: "content", ...body };
          if (new TextEncoder().encode(JSON.stringify(content)).length > PLAN_BODY_MAX_BYTES) {
            return { status: "refused", message: `${plan} is too large to change from this Mac. Change it in the console.` };
          }
          return content;
        }
        case "not_found":
          return { status: "not_found", message: `${id} has no plan ${plan}.` };
        case "wrong_board":
          return { status: "not_found", message: result.message };
        case "not_paired":
          return { status: "not_paired", message: result.message };
        case "unreachable":
        case "outside_perimeter":
        case "paused":
        case "over_budget":
          return { status: "unreachable", message: result.message };
        case "rejected":
        case "too_old":
          return { status: "refused", message: result.message };
      }
    })();
    this.runtime.log(`plan body ${id}: ${answer.status}, ${Math.round(this.runtime.monotonic() - started)} ms`);
    return answer.board === undefined ? { board: id, plan, ...answer } : answer;
  }

  // --- CC-73 ---------------------------------------------------------------------------------

  /**
   * ⌘K's search of the boards the person chose (CC-73): their words, sent to each as GET
   * related?q=, one GET a board under the pages' budget, and only because the person chose to.
   * It keeps neither the words nor what the boards found, and its log line has how many boards
   * answered and the time it took, never the words.
   */
  private async findBoard(params: Record<string, unknown>, signal: AbortSignal) {
    const query = params.query as string;
    if (!searchable(query)) throw new Refusal("invalid_params", "These words hold a control character, or look like a key: the core sends them to no board.");
    const started = this.runtime.monotonic();
    const results = await searchBoards(this.pages, params.boards as string[], query, signal);
    const found = results.filter((result) => result.status === "found").length;
    this.runtime.log(`find board: ${found} of ${results.length} boards answered, ${Math.round(this.runtime.monotonic() - started)} ms`);
    return { results };
  }

  // --- CC-41 ---------------------------------------------------------------------------------

  /**
   * The board a pairing code is confirmed into while this Mac pairs with it (CC-41): the
   * core holds no key for it yet, so the write names the service it is on. Only pair.approve
   * may, and the request goes with the person's session alone: no key is in it.
   */
  private newBoard(id: string, action: WriteAction, fields: unknown): BoardCredential | undefined {
    if (action !== "pair.approve" || !isObject(fields) || typeof fields.base !== "string") return undefined;
    if (!isBase(fields.base)) throw new Refusal("invalid_params", "$.params.fields.base must be https, or http on this machine.");
    const [tenant, repo] = id.split("/");
    if (tenant === undefined || repo === undefined) return undefined;
    return { tenant, repo, base: fields.base, key: "" };
  }

  /** One of the lists a person's session reads: the organization's members, the board's machines, and its plan (CC-42). */
  private async adminRead(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.board as string;
    const credential = this.registry.credential(id);
    if (!credential) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    // The person's session at the board's service (CC-37): the core forgets one the board no longer takes.
    const outcome = await this.adminReads.read(credential, params.list as AdminList, signal, this.sessions.token(credential.base), (session) =>
      this.sessions.forget(credential.base, session),
    );
    if (outcome.status === "over_budget") throw new Refusal("over_budget", outcome.message);
    return outcome;
  }

  // --- CC-82 ---------------------------------------------------------------------------------

  /**
   * What a setup wrote into the board's repository, as the board renders it: one GET setup with
   * this Mac's key, the door GET zones has, within the pages' budget and in line with them, and
   * held nowhere once answered. The log line says how it ended, never a path or a word of it.
   */
  private async setupRead(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.board as string;
    if (!this.registry.credential(id)) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    const started = this.runtime.monotonic();
    const result = await this.pages.readOnce(id, "setup", signal);
    const answer = ((): Record<string, unknown> => {
      if (result === null) return { status: "not_paired", message: `This core holds no key it can use for ${id} now.` };
      switch (result.kind) {
        case "ok": {
          const setup = setupFrom(result.body);
          return setup ? { status: "read", ...setup } : { status: "refused", message: `${id} answered in a shape this app cannot read.` };
        }
        // A board that predates the route answers it as any route it does not have.
        case "not_found":
          return { status: "not_found", message: `${id} does not show what a setup wrote: its service predates it.` };
        case "wrong_board":
          return { status: "not_found", message: result.message };
        case "not_paired":
          return { status: "not_paired", message: result.message };
        case "unreachable":
        case "outside_perimeter":
        case "paused":
        case "over_budget":
          return { status: "unreachable", message: result.message };
        case "rejected":
        case "too_old":
          return { status: "refused", message: result.message };
      }
    })();
    this.runtime.log(`setup read ${id}: ${answer.status}, ${Math.round(this.runtime.monotonic() - started)} ms`);
    return { board: id, ...answer };
  }

  private async startPairing(params: Record<string, unknown>, signal: AbortSignal) {
    const base = params.base as string;
    if (!isBase(base)) throw new Refusal("invalid_params", "$.params.base must be https, or http on this machine.");
    return this.pairings.start(base, params.label as string, signal);
  }

  private async waitForPairing(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.pairing as string;
    const outcome = await this.pairings.wait(id, signal);
    if (!outcome) throw new Refusal("unknown_pairing", `This core holds no pairing ${id}.`);
    return outcome;
  }

  private async cancelPairing(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.pairing as string;
    const canceled = await this.pairings.cancel(id, signal);
    if (!canceled) throw new Refusal("unknown_pairing", `This core holds no pairing ${id}.`);
    return canceled;
  }

  private async revokeKey(params: Record<string, unknown>, signal: AbortSignal) {
    const base = params.base as string;
    if (!isBase(base)) throw new Refusal("invalid_params", "$.params.base must be https, or http on this machine.");
    return this.pairings.revoke(base, params.key as string, signal);
  }

  // --- Pairing with an invite ticket, and the board's export (CC-36) ---------------------

  /** Collects the key of an invite ticket the console made: pair.wait takes how it ends. */
  private ticketPairing(params: Record<string, unknown>) {
    const base = params.base as string;
    if (!isBase(base)) throw new Refusal("invalid_params", "$.params.base must be https, or http on this machine.");
    return this.pairings.ticketPairing(base, params.ticket as string);
  }

  private async startExport(params: Record<string, unknown>, signal: AbortSignal) {
    const id = params.board as string;
    const started = await this.exports.start(id, signal);
    if (!started) throw new Refusal("unknown_board", `This core holds no key for ${id}.`);
    return started;
  }

  private exportPart(params: Record<string, unknown>) {
    const id = params.export as string;
    const part = this.exports.part(id, params.part as number);
    if (!part) throw new Refusal("unknown_export", `This core holds no export ${id} with a part ${params.part as number}.`);
    return part;
  }

  private closeExport(params: Record<string, unknown>) {
    const id = params.export as string;
    return { export: id, closed: this.exports.close(id) };
  }

  private async health(params: Record<string, unknown>, signal: AbortSignal) {
    const base = params.base as string;
    // The rule boards.set keeps for a board's base: https, or http on this machine.
    if (!isBase(base)) throw new Refusal("invalid_params", "$.params.base must be https, or http on this machine.");
    return this.serviceHealth(base, signal);
  }

  /** What a service's GET /health says, in the shape of service.health's result. */
  private async serviceHealth(
    base: string,
    signal: AbortSignal,
  ): Promise<
    | { status: "ok"; base: string; [field: string]: unknown }
    | { status: "too_old" | "outside_perimeter" | "unreachable"; base: string; message: string }
  > {
    const origin = new URL(base).origin;
    const result = await this.client.health(base, signal);
    if (result.kind !== "ok") return { base: origin, status: result.kind, message: result.message };
    const body = result.body;
    const answer: Record<string, unknown> = { base: origin, status: "ok" };
    // Protocol numbers the app can hold: whole, not negative, and exact in a double.
    for (const field of ["protocol", "min_protocol"] as const) {
      const value = body[field];
      if (typeof value === "number" && Number.isSafeInteger(value) && value >= 0) answer[field] = value;
    }
    // The board's own words, cut to the lengths the protocol allows.
    const lengths = { latest: 50, ref: 100, commit: 64, started_at: 40 } as const;
    for (const [field, length] of Object.entries(lengths)) {
      const value = body[field];
      if (typeof value === "string") answer[field] = cut(redact(value), length);
    }
    const minimum = answer.min_protocol;
    if (typeof minimum === "number" && minimum > BOARD_PROTOCOL) {
      return {
        ...answer,
        base: origin,
        status: "too_old",
        message: `The board needs protocol ${minimum} or later; this core speaks ${BOARD_PROTOCOL}.`,
      };
    }
    return { ...answer, base: origin, status: "ok" };
  }
}
