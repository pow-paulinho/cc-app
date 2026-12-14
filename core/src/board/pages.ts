// The app's read-only pages: a task, the board's access requests, its zones, its plans,
// and a plan (PROTOCOL.md, "Pages"). The app opens a page with page.open, reads what the
// core holds of it with page.view, and closes it with page.close.
//
// A page is read when it opens, and again only when the board reader's own reads show its
// thing changed (reader.ts, ReaderChange): a task whose updated_at moved, the pending
// requests, the zones, the plans; and a page whose read met no answer tries again after the
// next read of the board that works. No page reads on a timer of its own. What a page read
// is kept in memory while the page is open, and only there: nothing goes to disk, and the
// log says how many requests a page read took, never what they brought.
//
// Page reads share the board's budget with the reader. Every GET goes through the same
// client, and so counts on the same per-board meter; a page's GET waits until the board has
// had fewer than PAGES.ceiling requests in the last minute and is sent with that as its
// limit, so pages never take the last four of the reader's 19, which a full read needs on
// time. Page reads wait in line behind the budget, the page opened last first: a page read
// a moment ago and closed is dropped from the line, and its reads still to come are never
// sent. Closing a page, the window (reader.visible false) or stdin stops its reads.

import { abortError, type Runtime } from "../runtime/index.ts";
import { PAGE_ROWS } from "../protocol/messages.ts";
import type { BoardClient, BoardCredential, GetResult } from "./client.ts";
import { type PageFacts, plainId, planPageFrom, plansPageFrom, requestsPageFrom, taskPageFrom, zonesPageFrom } from "./page-view.ts";
import { READER, type Reader, type ReaderChange } from "./reader.ts";
import type { Registry } from "./registry.ts";
import { grantView, line } from "./view.ts";
import { createHash } from "node:crypto";

export const PAGES = {
  /**
   * A page's GET is sent only while the board has had fewer than this many requests in the
   * last minute, retries included, and with this as the client's limit: the reader's own
   * full read (tasks, the pending requests, zones and plans) always finds its four under the
   * reader's 19.
   */
  ceiling: 15,
  /** The most pages the core holds open. Opening one more closes the one opened longest ago. */
  open: 16,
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
  /** The read under way, which closing the page aborts. */
  reading: AbortController | null;
};

/** How many GETs a page read takes. */
const cost = (place: PlaceParam) => (place.kind === "task" ? 4 : 1);

export class Pages {
  private readonly pages = new Map<string, Page>();
  /** Each board's line of page reads, while one runs. */
  private readonly lines = new Map<string, { controller: AbortController; wake: (() => void) | null }>();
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
    this.pages.set(id, { id, board, place, key, holds: 1, order, state: "loading", due: true, reading: null });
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

  /** boards.set changed the boards: a page of a board paired again with a new key is read again. */
  boardsChanged(): void {
    for (const page of this.pages.values()) {
      if (this.registry.credential(page.board) && page.state === "not_paired") page.due = true;
    }
    for (const board of new Set([...this.pages.values()].map((page) => page.board))) this.serve(board);
  }

  /** A page as the app shows it, and its revision; undefined when no page has that id. */
  view(id: string): { view: Record<string, unknown>; revision: string } | undefined {
    const page = this.pages.get(id);
    if (!page) return undefined;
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
    if (page.facts && state !== "not_found" && state !== "not_paired") Object.assign(view, this.withGrant(page, page.facts));
    const clean = JSON.parse(JSON.stringify(view)) as Record<string, unknown>;
    const revision = createHash("sha256").update(JSON.stringify(clean)).digest("hex").slice(0, 16);
    return { view: clean, revision };
  }

  /** A task's grant as the reader holds it now: a grant read after the page was read shows. */
  private withGrant(page: Page, facts: PageFacts): PageFacts {
    if (!("task" in facts) || facts.task.state !== "In Progress") return facts;
    return { task: { ...facts.task, grant: grantView(this.reader.grantOf(page.board, facts.task.id)) } };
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
    void this.run(board, line)
      .catch((error: unknown) => {
        if (!line.controller.signal.aborted) {
          this.runtime.log(`the pages of ${board} stopped (${error instanceof Error ? error.name : typeof error})`);
        }
      })
      .finally(() => {
        if (this.lines.get(board) === line) this.lines.delete(board);
      });
  }

  /**
   * The board's page reads, one at a time, until none is owed. Each waits for room under
   * the pages' ceiling first, then reads the page opened last of those owed a read: one
   * closed meanwhile is not read at all.
   */
  private async run(board: string, line: { controller: AbortController; wake: (() => void) | null }): Promise<void> {
    const signal = line.controller.signal;
    while (!signal.aborted) {
      const owed = () =>
        [...this.pages.values()].filter((candidate) => candidate.board === board && candidate.due).sort((a, b) => b.order - a.order)[0];
      if (!owed()) return;
      const credential = this.registry.credential(board);
      const blocked = this.client.blocked(board);
      if (!credential || blocked?.kind === "not_paired") {
        // Nothing is read until boards.set brings a key the board takes.
        for (const held of this.pages.values()) if (held.board === board) held.due = false;
        return;
      }
      if (blocked?.kind === "paused") {
        await this.wait(line, blocked.resumeAt - this.runtime.monotonic(), signal);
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
      page.due = false;
      const controller = new AbortController();
      const abort = () => controller.abort();
      signal.addEventListener("abort", abort, { once: true });
      page.reading = controller;
      try {
        await this.read(page, credential, controller.signal);
      } catch (error) {
        if (!controller.signal.aborted) throw error;
      } finally {
        signal.removeEventListener("abort", abort);
        if (page.reading === controller) page.reading = null;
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

  /** Waits until the board has had fewer than the pages' ceiling of requests in the last minute. */
  private async headroom(board: string, signal: AbortSignal): Promise<void> {
    for (;;) {
      if (signal.aborted) throw abortError();
      const sent = this.client.sentInLastMinute(board);
      if (sent.length < PAGES.ceiling) return;
      const frees = (sent[sent.length - PAGES.ceiling] ?? 0) + 60_000;
      await this.runtime.sleep(Math.max(frees - this.runtime.monotonic(), 1), signal);
    }
  }

  /** One GET of a page, under the pages' ceiling; one the budget stopped waits and goes again. */
  private async get(board: string, credential: BoardCredential, path: string, signal: AbortSignal): Promise<GetResult> {
    for (;;) {
      await this.headroom(board, signal);
      const result = await this.client.get(credential, path, signal, {
        limit: PAGES.ceiling,
        timeoutMs: READER.requestTimeoutMs,
      });
      if (signal.aborted) throw abortError();
      if (result.kind !== "over_budget") return result;
    }
  }

  /** Reads a page: its GETs one after another, the first that fails deciding its state. */
  private async read(page: Page, credential: BoardCredential, signal: AbortSignal): Promise<void> {
    const board = page.board;
    const place = page.place;
    const started = this.runtime.monotonic();
    const paths =
      place.kind === "task"
        ? [
            `tasks/${place.id}`,
            `tasks/${place.id}/dossier`,
            `tasks/${place.id}/files`,
            `tasks/${place.id}/events?limit=${PAGE_ROWS.history}&order=newest`,
          ]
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
        // The task or the plan the page is of: its own 404 says the board has none.
        if (result.kind === "not_found" && index === 0 && (place.kind === "task" || place.kind === "plan")) {
          this.settle(page, "not_found");
          outcome = "not_found";
          return;
        }
        if (result.kind !== "ok" || result.http < 200 || result.http >= 300) {
          outcome = this.failed(page, result, path);
          return;
        }
        bodies.push(result.body);
      }
      const facts = this.facts(page, bodies);
      if (!facts) {
        outcome = this.failed(page, { kind: "rejected", http: 200, message: `${board} answered in a shape this app cannot read.` }, paths[0] ?? "");
        return;
      }
      page.facts = facts;
      page.lastOkAt = this.runtime.now();
      this.settle(page, "content");
    } finally {
      if (!signal.aborted) {
        const ms = Math.round(this.runtime.monotonic() - started);
        // The board, the kind of page and how it went: never what it holds.
        this.runtime.log(`page ${board} ${place.kind}: ${outcome}, ${bodies.length} of ${cost(place)} reads, ${ms} ms`);
      }
    }
  }

  private facts(page: Page, bodies: unknown[]): PageFacts | null {
    const place = page.place;
    switch (place.kind) {
      case "task": {
        const task = taskPageFrom(
          place.id,
          { task: bodies[0], dossier: bodies[1], files: bodies[2], events: bodies[3] },
          this.reader.grantOf(page.board, place.id),
        );
        return task && { task };
      }
      case "requests": {
        const requests = requestsPageFrom(bodies[0], this.reader.held(page.board));
        return requests && { requests };
      }
      case "zones": {
        const zones = zonesPageFrom(bodies[0]);
        return zones && { zones };
      }
      case "plans": {
        const plans = plansPageFrom(bodies[0]);
        return plans && { plans };
      }
      case "plan": {
        const plan = planPageFrom(bodies[0], place.id);
        return plan && { plan };
      }
    }
  }

  private settle(page: Page, state: PageState, message?: string): void {
    page.state = state;
    page.message = message;
    if (state === "not_found") page.facts = undefined;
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
