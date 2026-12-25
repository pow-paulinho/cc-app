// The app's read-only pages: a task, the board's access requests, its zones, its plans,
// and a plan (PROTOCOL.md, "Pages"). The app opens a page with page.open, reads what the
// core holds of it with page.view, and closes it with page.close.
//
// A page is read when it opens, and again when the board reader's own reads show its thing
// changed (reader.ts, ReaderChange): a task whose updated_at moved, the pending requests,
// the zones, the plans; a page whose read met no answer tries again after the next read of
// the board that works; and a page of a board given another key is read with it. The task's
// page the app reads has its history, its note, its checks and its pull requests, which move
// no updated_at, read again once its last read is a minute old (PAGES.partsEveryMs). No page
// reads on a timer of its own: the app's page.view of the page on screen calls for that. What a page read
// is kept in memory while the page is open, and only there: nothing goes to disk, and the
// log says how many requests a page read took, never what they brought. A task's page asks
// the board for its related tasks once, after its first read that worked, only in the room
// beyond the pages' share (CC-35).
//
// Page reads share the board's budget with the reader. Every GET goes through the same
// client, and so counts on the same per-board meter, and none goes once the board has had
// the reader's 19 in the last minute. The reader's schedule, a full read a minute with zones
// and plans and ten grants, needs 14 of them at most: the pages have the other five a
// minute to themselves (PAGES.share), so a page shows at once even as the reader reads its
// first grants. Beyond those, a page's GET waits until the board has had fewer than
// PAGES.ceiling requests in the last minute, less the grants the reader has still to read
// within it, and is sent with that as its limit, leaving the last four for a full read.
// So the reads the reader's schedule plans go when they would with no page open. A read it
// could not plan for, a full read the app asks for or a window coming forward calls for, a
// retry, or a grant a task's moved updated_at calls for, can wait behind page reads until
// the minute's oldest requests age, which is less than a minute.
// Page reads wait in line behind the budget, the page opened last first: a page read
// a moment ago and closed is dropped from the line, and its reads still to come are never
// sent. Closing a page, the window (reader.visible false) or stdin stops its reads.

import { abortError, type Runtime } from "../runtime/index.ts";
import { PAGE_ROWS } from "../protocol/messages.ts";
import type { BoardClient, BoardCredential, GetResult } from "./client.ts";
import {
  grantDetails,
  type PageFacts,
  plainId,
  planPageFrom,
  plansPageFrom,
  type Related,
  relatedFrom,
  relatedPath,
  requestsPageFrom,
  type TaskBase,
  taskBaseFrom,
  taskPageWith,
  zonesPageFrom,
} from "./page-view.ts";
import { READER, type Reader, type ReaderChange } from "./reader.ts";
import type { Registry } from "./registry.ts";
import { grantView, line } from "./view.ts";
import { createHash } from "node:crypto";

export const PAGES = {
  /**
   * Page requests a minute, retries included, that go whatever the reader's schedule, while
   * the board has had fewer than the reader's 19 in the last minute: that schedule, a full
   * read a minute with zones and plans, or with the task facts (four), and ten grants, needs
   * 14 of them at most.
   */
  share: READER.perMinute - 4 - READER.grantsPerMinute,
  /**
   * Beyond their share, a page's GET is sent only while the board has had fewer than this
   * many requests in the last minute, retries included, less the grant reads the reader has
   * still to send within the minute (Reader.grantsDueWithin), and with that as the client's
   * limit: the four above it are a full read's (tasks, the pending requests, and zones and
   * plans or the task facts).
   */
  ceiling: 15,
  /** How often a page's GET that waits for room looks again: the room grows as the reader reads its grants. */
  recheckMs: 1_000,
  /** The most pages the core holds open. Opening one more closes the one opened longest ago. */
  open: 16,
  /**
   * A task's page the app reads (page.view: the one on screen) has its parts that no
   * updated_at moves for, its history, its note, its checks and its pull requests, read again
   * this long after its last read: two GETs a minute, for that page only.
   */
  partsEveryMs: 60_000,
} as const;

export type PlaceParam =
  | { kind: "task"; id: string }
  | { kind: "plan"; id: string }
  | { kind: "requests" }
  | { kind: "zones" }
  | { kind: "plans" };

type PageState = "loading" | "content" | "not_found" | "unreachable" | "not_paired" | "refused";

type Page = {
  id: string;
  board: string;
  place: PlaceParam;
  /** The board and the place: a page opened twice is one page, held twice. */
  key: string;
  /** How many times it was opened and not closed. */
  holds: number;
  /** The order it was last opened in: the line serves the latest first, and the oldest is closed first. */
  order: number;
  state: PageState;
  message?: string;
  facts?: PageFacts;
  /** When the last read that worked ended, on the wall clock. */
  lastOkAt?: number;
  /** A read is owed: it opened, or what it shows changed. */
  due: boolean;
  /**
   * A task's page on screen is owed a read of its parts: its dossier and its history, which
   * change with no change to the task's updated_at (PAGES.partsEveryMs).
   */
  parts: boolean;
  /** When the last read that worked ended, on the monotonic clock. */
  readAt?: number;
  /**
   * A task's page: what its last full read brought of the task and its files, cut down to
   * what the page shows of them, in memory only, which a read of its parts alone shows again
   * with the parts it reads.
   */
  held?: TaskBase;
  /** The read under way, which closing the page aborts. */
  reading: AbortController | null;
  /**
   * A task's page: the tasks GET related found for it, asked once, after the first read of
   * the page that worked (CC-35); `relatedOwed` until it has been asked, and `relating`
   * while it is, which closing the page aborts.
   */
  related?: Related;
  relatedOwed: boolean;
  relating: AbortController | null;
  /** The key the read under way goes with. */
  readingWith?: BoardCredential;
  /**
   * The key the page was last read with, or found the board refusing: a page whose board
   * gets any other key is read again with it.
   */
  readWith?: BoardCredential;
};

export class Pages {
  private readonly pages = new Map<string, Page>();
  /** Each board's line of page reads, while one runs. */
  private readonly lines = new Map<string, { controller: AbortController; wake: (() => void) | null }>();
  /** When each request the pages sent a board went, retries included, on the monotonic clock. */
  private readonly sent = new Map<string, number[]>();
  private next = 0;
  private opened = 0;

  constructor(
    private readonly runtime: Runtime,
    private readonly client: BoardClient,
    private readonly registry: Registry,
    private readonly reader: Reader,
  ) {
    reader.onChange = (board, change) => this.changed(board, change);
  }

  /** Opens a page, or holds one already open of the same place again. Undefined: no such board. */
  open(board: string, place: PlaceParam): string | undefined {
    if (!this.registry.credential(board)) return undefined;
    const key = JSON.stringify([board, place.kind, "id" in place ? place.id : null]);
    const order = ++this.opened;
    for (const page of this.pages.values()) {
      if (page.key !== key) continue;
      page.holds += 1;
      page.order = order;
      return page.id;
    }
    if (this.pages.size >= PAGES.open) {
      const oldest = [...this.pages.values()].sort((a, b) => a.order - b.order)[0];
      if (oldest) this.drop(oldest);
    }
    const id = `page-${++this.next}`;
    this.pages.set(id, {
      id,
      board,
      place,
      key,
      holds: 1,
      order,
      state: "loading",
      due: true,
      parts: false,
      reading: null,
      relatedOwed: place.kind === "task",
      relating: null,
    });
    this.serve(board);
    return id;
  }

  /** Lets go of a page; once nothing holds it, its reads stop and what it read is forgotten. */
  close(id: string): boolean {
    const page = this.pages.get(id);
    if (!page) return false;
    page.holds -= 1;
    if (page.holds <= 0) this.drop(page);
    return true;
  }

  /** Closes every page: the window closed, or the core is exiting. */
  closeAll(): void {
    for (const page of [...this.pages.values()]) this.drop(page);
    for (const line of this.lines.values()) line.controller.abort();
    this.lines.clear();
  }

  /**
   * boards.set changed the boards. A page of a board that has another key now is read again
   * with it, whatever it showed: its read under way with the old key stops, and nothing more
   * goes with that key. A page of a board dropped stops reading, and is read once a key
   * comes again.
   */
  boardsChanged(): void {
    for (const page of this.pages.values()) {
      const credential = this.registry.credential(page.board);
      if (page.reading && page.readingWith !== credential) {
        page.reading.abort();
        page.due = true;
      } else if (credential && !page.reading && page.readWith !== credential) {
        page.due = true;
      }
    }
    for (const board of new Set([...this.pages.values()].map((page) => page.board))) this.serve(board);
  }

  /** A page as the app shows it, and its revision; undefined when no page has that id. */
  view(id: string): { view: Record<string, unknown>; revision: string } | undefined {
    const page = this.pages.get(id);
    if (!page) return undefined;
    this.partsDue(page);
    let state = page.state;
    let message = page.message;
    // Not paired any more: the board refused the key, or the core holds none for it now.
    if (!this.registry.credential(page.board) || this.client.blocked(page.board)?.kind === "not_paired") {
      state = "not_paired";
      message = undefined;
    }
    const view: Record<string, unknown> = {
      page: page.id,
      board: page.board,
      place: page.place,
      state,
      updating: page.reading !== null,
    };
    if (message !== undefined) view.message = line(message, 500);
    if (page.lastOkAt !== undefined) view.last_ok_at = new Date(page.lastOkAt).toISOString();
    // What the last good read found, but for a page the board no longer has.
    if (page.facts && state !== "not_found" && state !== "not_paired") Object.assign(view, this.withRelated(page, this.withGrant(page, page.facts)));
    const clean = JSON.parse(JSON.stringify(view)) as Record<string, unknown>;
    const revision = createHash("sha256").update(JSON.stringify(clean)).digest("hex").slice(0, 16);
    return { view: clean, revision };
  }

  /**
   * The task's page the app reads: once its last read is a minute old, its parts are owed a
   * read. Its history, its note, its checks and its pull requests change with no change to
   * the task's updated_at, which the reader's reads would show (PROTOCOL.md, "Pages").
   */
  private partsDue(page: Page): void {
    if (page.place.kind !== "task" || page.state !== "content" || page.reading || page.due || page.parts) return;
    if (page.readAt === undefined || this.runtime.monotonic() - page.readAt < PAGES.partsEveryMs) return;
    page.parts = true;
    this.serve(page.board);
  }

  /** A task's grant as the reader holds it now: a grant read after the page was read shows. */
  private withGrant(page: Page, facts: PageFacts): PageFacts {
    if (!("task" in facts) || facts.task.state !== "In Progress") return facts;
    const grant = this.reader.grantOf(page.board, facts.task.id);
    return { task: { ...facts.task, grant: grantView(grant), grant_details: grantDetails(grant) } };
  }

  /** A task's related tasks as GET related gave them, once it has been asked (CC-35). */
  private withRelated(page: Page, facts: PageFacts): PageFacts {
    if (!("task" in facts) || !page.related) return facts;
    return { task: { ...facts.task, related: page.related } };
  }

  /**
   * A write the board did (board.write): its access requests' page, and the page of the task
   * it concerns, read again now, as the next read of the board would have them.
   */
  wrote(board: string, task?: string): void {
    let any = false;
    for (const page of this.pages.values()) {
      if (page.board !== board) continue;
      if (page.place.kind === "requests" || (page.place.kind === "task" && page.place.id === task)) {
        page.due = true;
        any = true;
      }
    }
    if (any) this.serve(board);
  }

  /** What the reader's reads found changed: the pages it concerns read again. */
  private changed(board: string, change: ReaderChange): void {
    let any = false;
    for (const page of this.pages.values()) {
      if (page.board !== board) continue;
      if (this.concerns(page, change)) {
        page.due = true;
        any = true;
      }
    }
    if (any) this.serve(board);
  }

  private concerns(page: Page, change: ReaderChange): boolean {
    const place = page.place;
    switch (change.kind) {
      case "read":
        // A read of the board worked: a page that met no answer, or a refusal, tries again.
        return page.state === "unreachable" || page.state === "refused";
      case "tasks":
        if (place.kind === "task") return change.ids.includes(place.id);
        if (place.kind === "plan") {
          const tasks = this.reader.held(page.board)?.tasks ?? [];
          return change.ids.some((id) => tasks.find((task) => task.id === id)?.planId === place.id);
        }
        return false;
      case "requests":
        return place.kind === "requests";
      case "zones":
        return place.kind === "zones";
      case "plans":
        return place.kind === "plans" || place.kind === "plan";
    }
  }

  private drop(page: Page): void {
    page.reading?.abort();
    page.reading = null;
    page.relating?.abort();
    page.relating = null;
    this.pages.delete(page.id);
  }

  /** Starts the board's line of page reads, or wakes it. */
  private serve(board: string): void {
    const running = this.lines.get(board);
    if (running) {
      running.wake?.();
      return;
    }
    const line = { controller: new AbortController(), wake: null as (() => void) | null };
    this.lines.set(board, line);
    void this.run(board, line).catch((error: unknown) => {
      if (!line.controller.signal.aborted) {
        this.runtime.log(`the pages of ${board} stopped (${error instanceof Error ? error.name : typeof error})`);
      }
    });
  }

  /**
   * The board's page reads, one at a time, until none is owed. Each waits for room under
   * the pages' budget first, then reads the page opened last of those owed a read: one
   * closed meanwhile is not read at all.
   */
  private async run(board: string, line: { controller: AbortController; wake: (() => void) | null }): Promise<void> {
    // The line ends in the same turn as it finds nothing owed, not a turn later: a page owed
    // a read from then on starts a line of its own rather than waking one that has ended.
    const end = () => {
      if (this.lines.get(board) === line) this.lines.delete(board);
    };
    try {
      await this.lineOf(board, line, end);
    } finally {
      end();
    }
  }

  private async lineOf(board: string, line: { controller: AbortController; wake: (() => void) | null }, end: () => void): Promise<void> {
    const signal = line.controller.signal;
    while (!signal.aborted) {
      const owed = () =>
        [...this.pages.values()]
          .filter((candidate) => candidate.board === board && (candidate.due || candidate.parts))
          .sort((a, b) => b.order - a.order)[0];
      const relating = [...this.pages.values()].filter((candidate) => candidate.board === board && relatedDue(candidate)).sort((a, b) => b.order - a.order)[0];
      if (!owed() && !relating) return end();
      const credential = this.registry.credential(board);
      const blocked = this.client.blocked(board);
      if (!credential || blocked?.kind === "not_paired") {
        // Nothing is read until boards.set brings a key the board takes: a page owed a read
        // now is read as soon as one comes (boardsChanged).
        for (const held of this.pages.values()) {
          if (held.board !== board || !(held.due || held.parts)) continue;
          held.due = false;
          held.parts = false;
          held.readWith = credential;
        }
        return end();
      }
      if (blocked?.kind === "paused") {
        await this.wait(line, blocked.resumeAt - this.runtime.monotonic(), signal);
        continue;
      }
      if (!owed() && relating) {
        // Owed only a page's related tasks (CC-35), which go only in the room beyond the
        // pages' share: a page opened meanwhile wakes the line, and is read first.
        const room = this.relatedRoom(board);
        if (room === undefined) await this.wait(line, PAGES.recheckMs, signal);
        else await this.readRelated(relating, credential, room, signal);
        continue;
      }
      try {
        await this.headroom(board, signal);
      } catch (error) {
        if (signal.aborted) return;
        throw error;
      }
      const page = owed();
      // A new key came while this waited: read with it, from the top.
      if (!page || this.registry.credential(board) !== credential) continue;
      // Owed a full read, or only its parts.
      const partsOnly = !page.due;
      page.due = false;
      page.parts = false;
      const controller = new AbortController();
      const abort = () => controller.abort();
      signal.addEventListener("abort", abort, { once: true });
      page.reading = controller;
      page.readingWith = credential;
      try {
        await this.read(page, credential, controller.signal, partsOnly);
        page.readWith = credential;
      } catch (error) {
        if (!controller.signal.aborted) throw error;
      } finally {
        signal.removeEventListener("abort", abort);
        if (page.reading === controller) {
          page.reading = null;
          page.readingWith = undefined;
        }
      }
    }
  }

  /** Waits until `ms` pass or the line is woken. */
  private wait(line: { wake: (() => void) | null }, ms: number, signal: AbortSignal): Promise<void> {
    return new Promise((resolve) => {
      const nap = new AbortController();
      const done = () => {
        signal.removeEventListener("abort", done);
        if (line.wake === done) line.wake = null;
        nap.abort();
        resolve();
      };
      if (signal.aborted) return resolve();
      signal.addEventListener("abort", done, { once: true });
      line.wake = done;
      this.runtime.sleep(Math.max(ms, 1), nap.signal).then(done, () => {});
    });
  }

  /**
   * Waits until a page's GET may go, and gives the limit it goes with: while the pages have
   * sent the board fewer than their share in the last minute, what is left of it, under the
   * reader's 19; else their room, their ceiling less the grants the reader has still to read
   * within the minute, once the board has had fewer requests than that. It looks again every
   * PAGES.recheckMs.
   */
  private async headroom(board: string, signal: AbortSignal): Promise<number> {
    for (;;) {
      if (signal.aborted) throw abortError();
      const sent = this.client.sentInLastMinute(board).length;
      const own = this.sentBy(board).length;
      if (own < PAGES.share && sent < READER.perMinute) return Math.min(READER.perMinute, sent + PAGES.share - own);
      const room = PAGES.ceiling - this.reader.grantsDueWithin(board, 60_000);
      if (sent < room) return room;
      await this.runtime.sleep(PAGES.recheckMs, signal);
    }
  }

  /**
   * The times of the requests the pages sent the board in the last minute, oldest first: the
   * list a GET of theirs adds each try to as it goes, kept as one list, so that no try is lost.
   */
  private sentBy(board: string): number[] {
    const now = this.runtime.monotonic();
    let sent = this.sent.get(board);
    if (!sent) {
      sent = [];
      this.sent.set(board, sent);
    }
    while (sent.length > 0 && now - (sent[0] ?? now) >= 60_000) sent.shift();
    return sent;
  }

  /**
   * One GET of a page, under the pages' budget; one the budget stopped waits and goes again.
   * Null: the board has another key now, and nothing more goes with this one.
   */
  private async get(board: string, credential: BoardCredential, path: string, signal: AbortSignal): Promise<GetResult | null> {
    for (;;) {
      const room = await this.headroom(board, signal);
      if (this.registry.credential(board) !== credential) return null;
      const result = await this.client.get(credential, path, signal, {
        limit: room,
        timeoutMs: READER.requestTimeoutMs,
        sent: this.sentBy(board),
      });
      if (signal.aborted) throw abortError();
      if (result.kind !== "over_budget") return result;
    }
  }

  /**
   * Reads a page: its GETs one after another, the first that fails deciding its state. With
   * `partsOnly`, a task's page reads its dossier and its history alone, and shows them with
   * the task and the files its last full read brought.
   */
  private async read(page: Page, credential: BoardCredential, signal: AbortSignal, partsOnly = false): Promise<void> {
    const board = page.board;
    const place = page.place;
    const started = this.runtime.monotonic();
    const held = place.kind === "task" && partsOnly ? page.held : undefined;
    const paths =
      place.kind === "task"
        ? [
            `tasks/${place.id}`,
            `tasks/${place.id}/dossier`,
            `tasks/${place.id}/files`,
            `tasks/${place.id}/events?limit=${PAGE_ROWS.history}&order=newest`,
          ].filter((_, index) => !held || index === 1 || index === 3)
        : place.kind === "plan"
          ? [`plans/${place.id}`]
          : place.kind === "requests"
            ? ["access-requests"]
            : [place.kind];
    const bodies: unknown[] = [];
    let outcome = "ok";
    try {
      for (const [index, path] of paths.entries()) {
        const result = await this.get(board, credential, path, signal);
        if (result === null) {
          // Read again from the top with the key the board has now.
          page.due = true;
          outcome = "new_key";
          return;
        }
        // The task or the plan the page is of: its own 404 says the board has none.
        if (result.kind === "not_found" && index === 0 && (place.kind === "task" || place.kind === "plan")) {
          if (held) {
            // Its dossier's 404: the task may be gone, which a full read says.
            page.due = true;
            outcome = "read_in_full";
            return;
          }
          this.settle(page, "not_found");
          // The read that found nothing worked: the page says when.
          page.lastOkAt = this.runtime.now();
          page.readAt = this.runtime.monotonic();
          outcome = "not_found";
          return;
        }
        if (result.kind !== "ok" || result.http < 200 || result.http >= 300) {
          outcome = this.failed(page, result, path);
          return;
        }
        bodies.push(result.body);
      }
      const built = this.facts(page, bodies, held);
      if (!built) {
        outcome = this.failed(page, { kind: "rejected", http: 200, message: `${board} answered in a shape this app cannot read.` }, paths[0] ?? "");
        return;
      }
      page.facts = built.facts;
      if (built.base) page.held = built.base;
      page.lastOkAt = this.runtime.now();
      page.readAt = this.runtime.monotonic();
      this.settle(page, "content");
    } finally {
      if (!signal.aborted) {
        const ms = Math.round(this.runtime.monotonic() - started);
        // The board, the kind of page and how it went: never what it holds.
        const kind = held ? `${place.kind} (its parts)` : place.kind;
        this.runtime.log(`page ${board} ${kind}: ${outcome}, ${bodies.length} of ${paths.length} reads, ${ms} ms`);
      }
    }
  }

  /**
   * What a read's answers show, and for a task's page, what it keeps of the task and its
   * files: what the page shows of them, and nothing else of their answers. A read of its
   * parts alone, the dossier and the history, shows them with what it kept.
   */
  private facts(page: Page, bodies: unknown[], held: TaskBase | undefined): { facts: PageFacts; base?: TaskBase } | null {
    const place = page.place;
    switch (place.kind) {
      case "task": {
        const base = held ?? taskBaseFrom(place.id, { task: bodies[0], files: bodies[2] });
        if (!base) return null;
        const parts = held ? { dossier: bodies[0], events: bodies[1] } : { dossier: bodies[1], events: bodies[3] };
        return { facts: { task: taskPageWith(base, parts, this.reader.grantOf(page.board, place.id)) }, base };
      }
      case "requests": {
        const requests = requestsPageFrom(bodies[0], this.reader.held(page.board));
        return requests && { facts: { requests } };
      }
      case "zones": {
        const zones = zonesPageFrom(bodies[0]);
        return zones && { facts: { zones } };
      }
      case "plans": {
        const plans = plansPageFrom(bodies[0]);
        return plans && { facts: { plans } };
      }
      case "plan": {
        const plan = planPageFrom(bodies[0], place.id);
        return plan && { facts: { plan } };
      }
    }
  }

  /**
   * A task's related tasks: GET related with the task's title and the files it expected to
   * touch, once, after the first read of its page that worked. What it meets is the related
   * tasks' alone: the page keeps its state, and a related query that failed is not asked
   * again until the page opens again. One the board's pause or a new key stopped is asked
   * once the board takes requests again.
   */
  private async readRelated(page: Page, credential: BoardCredential, room: number, signal: AbortSignal): Promise<void> {
    if (page.place.kind !== "task" || !page.held) return;
    const id = page.place.id;
    page.relatedOwed = false;
    const path = relatedPath(page.held);
    if (!path) {
      page.related = { state: "read", rows: { rows: [], left_out: 0 } };
      return;
    }
    const controller = new AbortController();
    const abort = () => controller.abort();
    signal.addEventListener("abort", abort, { once: true });
    page.relating = controller;
    const started = this.runtime.monotonic();
    let outcome = "ok";
    try {
      // Not counted in the pages' share, which it never takes (relatedRoom).
      const result = await this.client.get(credential, path, controller.signal, { limit: room, timeoutMs: READER.requestTimeoutMs });
      if (controller.signal.aborted) throw abortError();
      if (result.kind === "paused" || result.kind === "not_paired" || result.kind === "over_budget") {
        page.relatedOwed = true;
        outcome = result.kind;
        return;
      }
      const related = result.kind === "ok" && result.http >= 200 && result.http < 300 ? relatedFrom(result.body, id) : null;
      if (related) {
        page.related = related;
        return;
      }
      outcome = result.kind === "ok" ? "refused" : result.kind;
      const message =
        result.kind === "ok"
          ? `${page.board} answered related in a shape this app cannot read.`
          : result.kind === "not_found"
            ? `${page.board} has no related to read.`
            : result.message;
      page.related = { state: "failed", message: line(message, 500) ?? "" };
    } catch (error) {
      outcome = "aborted";
      if (!controller.signal.aborted) throw error;
    } finally {
      signal.removeEventListener("abort", abort);
      if (page.relating === controller) page.relating = null;
      if (outcome !== "aborted") {
        // The board and how it went: never what was asked, nor what it found.
        this.runtime.log(`page ${page.board} task (related): ${outcome}, ${Math.round(this.runtime.monotonic() - started)} ms`);
      }
    }
  }

  /**
   * The limit a page's related query goes with, or undefined while it may not go: only in
   * the pages' room beyond their share, their ceiling less the grants the reader has still to
   * read within the minute, so that it keeps no page from showing at once (CC-35).
   */
  private relatedRoom(board: string): number | undefined {
    const sent = this.client.sentInLastMinute(board).length;
    const room = PAGES.ceiling - this.reader.grantsDueWithin(board, 60_000);
    return sent < room ? room : undefined;
  }

  private settle(page: Page, state: PageState, message?: string): void {
    page.state = state;
    page.message = message;
    if (state === "not_found") {
      page.facts = undefined;
      page.held = undefined;
    }
  }

  /** What a failed GET makes of the page, and the word the log says for it. */
  private failed(page: Page, result: GetResult, path: string): string {
    switch (result.kind) {
      case "not_paired":
        this.settle(page, "not_paired");
        return "not_paired";
      case "paused":
      case "over_budget":
        // Read again once the board takes requests again.
        page.due = true;
        return result.kind;
      case "unreachable":
      case "outside_perimeter":
        this.settle(page, "unreachable", result.message);
        return result.kind;
      case "wrong_board":
        // The board itself is not at its address: nothing of it is found, whatever the page.
        this.settle(page, "not_found", result.message);
        page.lastOkAt = this.runtime.now();
        page.readAt = this.runtime.monotonic();
        return "wrong_board";
      case "not_found":
        this.settle(page, "refused", `${page.board} has no ${path.split("?")[0]} to read.`);
        return "refused";
      case "ok":
        this.settle(page, "refused", `${page.board} answered ${result.http}.`);
        return "refused";
      default:
        this.settle(page, "refused", result.message);
        return result.kind;
    }
  }
}

/** Whether a place names something the core can read: a plain id for a task or a plan. */
export function validPlace(place: PlaceParam): boolean {
  return !("id" in place) || plainId(place.id);
}

/** A task's page owed its related tasks (CC-35): asked once its first read worked, and not while another read of it runs. */
function relatedDue(page: Page): boolean {
  return page.relatedOwed && page.state === "content" && page.held !== undefined && !page.reading && !page.relating;
}
