// The app's read-only pages: a task, the board's access requests, its zones, its plans,
// and a plan; the zones' owners and the board's settings (PROTOCOL.md, "Pages"). The app
// opens a page with page.open, reads what the core holds of it with page.view, and closes
// it with page.close.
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
// beyond the pages' share (CC-35). After each read of a task's page that worked, whole or of
// its parts, it asks for the mentions addressed to the task that no acknowledgement discharged
// (CC-42), one GET in the same room beyond the pages' share, after its related tasks and leaving
// one request of that room spare: they move no updated_at either, and the page shows meanwhile
// with the mentions its last read of them found. After them, a task's page in Triage or Todo
// that declares a zone needing its owner's approval asks for the access requests the board
// approved (CC-85): one GET in the same room, leaving the same one request spare, after each read
// of the page that worked, as its mentions, and on no timer or change of the reader's of its own.
// How near the task is to the gate reads them, and with them the pending ones the reader holds.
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
//
// The audit trail, the recently changed files and one file's history (CC-33) are one GET
// each, read when the page opens and again only after a read that met no answer: the
// board's own reads move none of them, and a page of them the app keeps on screen stays
// the page it asked for. A task's page reads the records its close wrote once the task is
// Done, which no read changes again, and an older page of its history when the app asks
// for one with page.more: each a GET of its own, in the same line and under the same budget.

import { abortError, redact, type Runtime } from "../runtime/index.ts";
import { HISTORY_ROWS, MORE_PARTS, PAGE_MAX_BYTES, PAGE_ROWS, RELATED_READ, WINDOW_ROWS } from "../protocol/messages.ts";
import type { BoardClient, BoardCredential, GetResult } from "./client.ts";
import {
  type AuditRecord,
  auditPageFrom,
  auditRecordsFrom,
  boardCursor,
  cutMentionsToFit,
  cutPacketToFit,
  dropDraftToFit,
  dropNoteTextToFit,
  filePageFrom,
  grantDetails,
  heldPlanFrom,
  historyNext,
  historyPageFrom,
  type HistoryLine,
  type Live,
  type Mentions,
  mentionsFrom,
  type Overlaps,
  overlapsFrom,
  ownersPageWith,
  type PageFacts,
  plainId,
  planPageAt,
  plansPageAt,
  plansPageFrom,
  prUrlsFrom,
  recentFilesPageFrom,
  Refused,
  type Related,
  relatedFrom,
  relatedPath,
  requestsPageAt,
  requestsPageFrom,
  settingsFrom,
  settingsPageWith,
  type TaskBase,
  taskBaseFrom,
  taskPageWith,
  windowOf,
  windowStart,
  zoneMapFrom,
  zonesPageWith,
} from "./page-view.ts";
import { githubPageFrom, GITHUB_READS, githubRepo, isPullRequestOf } from "./github-view.ts";
import { type AccessRequest, type Answers, pendingRecordsOf, requestRecordsFrom, taskAnswersFrom } from "./gate-rules.ts";
import { BEFORE_THE_GATE, dropReadinessToFit, needsApprovals, type Readiness, readinessOf } from "./readiness.ts";
import { READER, type Reader, type ReaderChange } from "./reader.ts";
import type { Registry } from "./registry.ts";
import { grantView, line, type Rows } from "./view.ts";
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
   * this long after its last read: two GETs a minute, for that page only, and then its
   * mentions (CC-42), beyond the pages' share.
   */
  partsEveryMs: 60_000,
} as const;

/**
 * CC-73: how long the core keeps a board's repository on GitHub, which its task pages link
 * pull requests to, before it reads GET pr-policy again: one request in ten minutes, beyond
 * the pages' share, and only while a task's page holds a pull request on github.com. `spare`:
 * the requests of that room it leaves, the pages' own five, so that it never takes one a page
 * opened next would need: in a busy minute it waits for the minute's oldest requests to age.
 */
export const PR_LINKS = { everyMs: 600_000, spare: PAGES.share } as const;

export type PlaceParam =
  | { kind: "task"; id: string }
  | { kind: "plan"; id: string }
  | { kind: "requests" }
  | { kind: "zones" }
  | { kind: "plans" }
  | AuditPlace
  | { kind: "files"; cursor?: string }
  | { kind: "file"; path: string }
  | { kind: "owners" }
  | { kind: "settings" }
  | { kind: "github" };

/** The audit trail as the app asks for it (CC-33): what the board's GET audit takes, each left out for its default. */
export type AuditPlace = {
  kind: "audit";
  q?: string;
  event_kind?: string;
  notable?: boolean;
  sort?: "notable" | "recent";
  cursor?: string;
};

/**
 * A task's history as its page holds it (CC-33): its newest page, and the older pages
 * page.more read, newest first, with the cursor of the page after the oldest held.
 */
type HeldHistory = {
  rows: HistoryLine[];
  next?: string;
  /** An older page was read: a read of the newest page is merged in, not put in its place. */
  extended: boolean;
  /**
   * CC-73: events newer than those held are not among them: an older page read past
   * HISTORY_ROWS.history_most lines dropped the newest held, or more events came than the
   * page holds. A read of the newest page keeps it for `newest`, and leaves these as they are.
   */
  newer: boolean;
};

/** CC-73: what page.more shows more of. */
type MorePart = (typeof MORE_PARTS)[number];
/** CC-73: the lists a page shows a page of at a time, of every row it holds. */
type WindowPart = keyof typeof WINDOW_ROWS;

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
  /**
   * A task's page: the mentions addressed to it that no acknowledgement discharged, as the
   * last read of them found (CC-42); `mentionsOwed` after each read of the page that worked,
   * and `mentioning` while they are read, which closing the page aborts.
   */
  mentions?: Mentions;
  mentionsOwed: boolean;
  mentioning: AbortController | null;
  /** The key the read under way goes with. */
  readingWith?: BoardCredential;
  /** A task's page is owed a read of the next older page of its history: page.more asked (CC-33). */
  older: boolean;
  /** That read is under way. */
  olderReading: boolean;
  /** A task Done is owed a read of the records its close wrote: page.more asked (CC-33). */
  records: boolean;
  /** That read is under way. */
  recordsReading: boolean;
  /** A task's history as the page holds it (CC-33). */
  history?: HeldHistory;
  /** A task Done: the records its close wrote, read once, as no read changes them again (CC-33). */
  audits?: Rows<AuditRecord>;
  // CC-73
  /** A task's page: its pull requests' addresses, by number, from its last read: they link it, and are never shown. */
  prUrls?: Map<number, string>;
  /** A task's page: the newest page of its history its last read brought, which `newest` shows again. */
  newest?: { rows: HistoryLine[]; next?: string };
  /**
   * A task's page: the open tasks that expect or touched the files it expects, as the last read
   * of them found; `overlapsOwed` after each full read of the page that worked, and `overlapping`
   * while they are read, which closing the page aborts.
   */
  overlaps?: Overlaps;
  overlapsOwed: boolean;
  overlapping: AbortController | null;
  // CC-85
  /**
   * A task's page: its answers as its last full read found them, the board's own before the core
   * cleaned or cut a text, which the copy of the board's rules reads (readiness.ts), in memory only.
   */
  answers?: Answers;
  /**
   * A task's page in Triage or Todo that declares a zone the copy refuses without its owner's
   * approval: the access requests of the task the board approved, as the last read of them found,
   * only what the copy reads of each, and `approvalsSaw` the ids of the task's pending requests
   * the reader held as they came, which tell one decided since (requestsFor). `approvalsOwed`
   * after each read of the page that worked, and `approving` while they are read, which closing
   * the page, or a page opened past PAGES.open, aborts.
   */
  approvals?: AccessRequest[];
  approvalsSaw?: string[];
  approvalsOwed: boolean;
  approving: AbortController | null;
  /** Where the page of each list the page shows starts, from 0: page.more moves it. */
  windows: Record<WindowPart, number>;
  /** The last view dropped the newest of the history it holds to fit: `newest` shows them again. */
  historyCut: boolean;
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
  /** CC-73: each board's repository on GitHub, as GET pr-policy last named it, and when, on the monotonic clock. */
  private readonly repos = new Map<string, { repo?: string; at: number }>();
  /** CC-73: the read of a board's repository under way, which closing every page aborts. */
  private readonly repoReads = new Map<string, AbortController>();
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
    const key = pageKey(board, place);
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
      mentionsOwed: false,
      mentioning: null,
      older: false,
      olderReading: false,
      records: false,
      recordsReading: false,
      // CC-73
      overlapsOwed: false,
      overlapping: null,
      // CC-85
      approvalsOwed: false,
      approving: null,
      windows: { files: 0, related: 0, overlaps: 0, tasks: 0 },
      historyCut: false,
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
    // CC-73
    for (const read of this.repoReads.values()) read.abort();
    this.repoReads.clear();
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

  /**
   * A page as the app shows it, and its revision; undefined when no page has that id.
   * `listPage`, from 0: the page of its list to show, for the requests, the zones, the plans
   * and a plan's phases and items (CC-72), cut from what the page holds, with no read.
   */
  view(id: string, listPage?: number): { view: Record<string, unknown>; revision: string } | undefined {
    const page = this.pages.get(id);
    if (!page) return undefined;
    this.partsDue(page);
    this.githubDue(page);
    this.linksDue(page); // CC-73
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
    if (page.facts && state !== "not_found" && state !== "not_paired") {
      const facts = this.completed(page, this.withMentions(page, this.withRelated(page, this.withHistory(page, page.facts))));
      Object.assign(view, this.shown(page, this.withReadiness(page, facts), listPage));
    }
    const clean = this.fit(page, JSON.parse(JSON.stringify(view)) as Record<string, unknown>);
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

  /**
   * The GitHub page the app reads (CC-36): once its last read is a minute old, it is owed a
   * read. What it shows, a pull request merged or a proof left, moves no task the reader
   * reads, so nothing else calls for one: it is read on demand, while it is on screen.
   */
  private githubDue(page: Page): void {
    if (page.place.kind !== "github" || page.state !== "content" || page.reading || page.due) return;
    if (page.readAt === undefined || this.runtime.monotonic() - page.readAt < PAGES.partsEveryMs) return;
    page.due = true;
    this.serve(page.board);
  }

  /**
   * What a page shows of its facts, with what the reader holds now: a task's grant read after
   * the page was read, and its details (CC-35); and what is live against the zones, the zones' owners' queues and the
   * quality gates in use, from the reader's tasks, pending requests and grants (CC-34).
   */
  private shown(page: Page, facts: PageFacts, listPage?: number): Record<string, unknown> {
    if ("map" in facts) {
      const live = this.liveOf(page.board);
      return page.place.kind === "owners" ? ownersPageWith(facts.map, live) : zonesPageWith(facts.map, live, listPage);
    }
    // CC-72: a page of the list, from every row the page holds.
    if ("requests" in facts) return { requests: requestsPageAt(facts.requests, listPage) };
    if ("plans" in facts) return { plans: plansPageAt(facts.plans, listPage) };
    if ("plan" in facts) return { plan: planPageAt(facts.plan, listPage) };
    if ("settings" in facts) return { settings: settingsPageWith(facts.settings, this.reader.held(page.board)?.tasks) };
    if (!("task" in facts) || facts.task.state !== "In Progress") return facts;
    const grant = this.reader.grantOf(page.board, facts.task.id);
    return { task: { ...facts.task, grant: grantView(grant), grant_details: grantDetails(grant) } };
  }

  /** A task's mentions as their last read found them, unread until one ended (CC-42). */
  private withMentions(page: Page, facts: PageFacts): PageFacts {
    if (!("task" in facts)) return facts;
    return { task: { ...facts.task, mentions: page.mentions ?? { state: "unread" } } };
  }

  /** A task's related tasks as GET related gave them, once it has been asked (CC-35). */
  private withRelated(page: Page, facts: PageFacts): PageFacts {
    if (!("task" in facts) || !page.related) return facts;
    return { task: { ...facts.task, related: page.related } };
  }

  /**
   * A task's page with its history as the page holds it, the newest page and the older ones
   * page.more read, and the records its close wrote (CC-33).
   */
  private withHistory(page: Page, facts: PageFacts): PageFacts {
    if (!("task" in facts)) return facts;
    const held = page.history;
    const history = held
      ? {
          rows: held.rows,
          more: held.next !== undefined,
          newer: held.newer ? (true as const) : undefined,
          reading: page.older || page.olderReading ? (true as const) : undefined,
        }
      : facts.task.history;
    const reading = page.records || page.recordsReading ? (true as const) : undefined;
    return { task: { ...facts.task, history, audits: page.audits, audits_reading: page.audits ? undefined : reading } };
  }

  /**
   * A view cut to PAGE_MAX_BYTES, less a KiB for the answer round it (CC-33): a task's page
   * drops the newest of its history beyond a page of it, and says newer events are not listed
   * (CC-73: the oldest it holds stay, which the next page.more reads on from), then its oldest
   * records, and says it was cut; then its scope's draft (CC-38); then its note's whole text
   * where the note's parts show it, and rows of what the board saw, which say so (CC-51); and
   * last its oldest mentions, which say so (CC-42). Every other page fits as it is: its lists
   * are capped, or shown a page at a time (CC-73).
   */
  private fit(page: Page, view: Record<string, unknown>): Record<string, unknown> {
    page.historyCut = false;
    const task = view.task as { history: { rows: unknown[]; more: boolean; newer?: true }; audits?: Rows<unknown>; cut?: true } | undefined;
    if (!task) return view;
    const most = PAGE_MAX_BYTES - 1_024;
    const bytes = () => Buffer.byteLength(JSON.stringify(view), "utf8");
    while (bytes() > most && task.history.rows.length > PAGE_ROWS.history) {
      task.history.rows = task.history.rows.slice(PAGE_ROWS.history);
      task.history.newer = true;
      task.cut = true;
      page.historyCut = true;
    }
    while (bytes() > most && task.audits && task.audits.rows.length > 0) {
      task.audits = { rows: task.audits.rows.slice(0, -1), left_out: task.audits.left_out + 1 };
      task.cut = true;
    }
    dropDraftToFit(view, most); // CC-38: a scope's draft.
    dropNoteTextToFit(view, most); // CC-51: the note's whole text, where its parts show it,
    dropReadinessToFit(view, most); // CC-85: how near the task is to the gate,
    cutPacketToFit(view, most); // CC-51: and then rows of what the board saw.
    cutMentionsToFit(view, most); // CC-42: last, the oldest mentions.
    return view;
  }

  /**
   * page.more: a task's page is owed the next older page of its history, read in the
   * board's line under the budget, its rows put after those it holds, and past
   * HISTORY_ROWS.history_most the newest it holds dropped (CC-73). `none`: the board holds no
   * older events, or the page is no task's, or has none read yet. With `audits`, a Done task's
   * page is owed a read of the records its close wrote: `none`, the page is of no task Done;
   * `full`, they were read. CC-73: with `newest`, the page shows its newest events again, and
   * with a list's part the page of it that holds row `from`: `shown`, with no read; `none`,
   * the page holds no such list, or already shows its newest events.
   */
  more(id: string, part: MorePart = "history", from = 0): "reading" | "none" | "full" | "shown" | undefined {
    const page = this.pages.get(id);
    if (!page) return undefined;
    // CC-73
    if (part === "newest") return this.showNewest(page);
    if (part === "files" || part === "related" || part === "overlaps" || part === "tasks") return this.showPage(page, part, from);
    if (part === "audits") {
      const task = page.facts && "task" in page.facts ? page.facts.task : undefined;
      if (page.place.kind !== "task" || task?.state !== "Done") return "none";
      if (page.audits !== undefined) return "full";
      if (!page.records && !page.recordsReading) {
        page.records = true;
        this.serve(page.board);
      }
      return "reading";
    }
    const held = page.history;
    if (page.place.kind !== "task" || !held) return "none";
    if (page.older || page.olderReading) return "reading";
    if (held.next === undefined) return "none";
    page.older = true;
    this.serve(page.board);
    return "reading";
  }

  /**
   * A write the board did (board.write): its access requests' page, and the page of the task
   * it concerns, read again now, as the next read of the board would have them. CC-38: and
   * the plan's page, and the plans', for a task filed on a plan's item. CC-39: and every
   * plan's page, and the plans', for a plan's write. CC-41: a change to the board's settings
   * rereads its Settings page, and one to its zone map that page. `action`: the write's.
   */
  wrote(board: string, task?: string, plan?: string, action?: string): void {
    // CC-73: the board's PR policy names its repository, which its pages link pull requests to.
    if (action === "settings.pr_policy") this.repos.delete(board);
    let any = false;
    const settings = action?.startsWith("settings.") === true;
    const zones = action === "zones.edit";
    const plans = action?.startsWith("plan.") === true;
    for (const page of this.pages.values()) {
      if (page.board !== board) continue;
      const filed = plan !== undefined && (page.place.kind === "plans" || (page.place.kind === "plan" && page.place.id === plan));
      const planned = plans && (page.place.kind === "plan" || page.place.kind === "plans");
      const admin = (settings && page.place.kind === "settings") || (zones && page.place.kind === "zones");
      if (filed || planned || admin || page.place.kind === "requests" || (page.place.kind === "task" && page.place.id === task)) {
        page.due = true;
        any = true;
      }
    }
    if (any) this.serve(board);
  }

  /** What the reader holds of a board that the zone map and its owners' page show (CC-34). */
  private liveOf(board: string): Live {
    const held = this.reader.held(board);
    return { tasks: held?.tasks, requests: held?.requests, grant: (task) => this.reader.grantOf(board, task) };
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
        // The settings too: a mode nobody chose follows whether the board has zones (CC-34).
        return place.kind === "zones" || place.kind === "owners" || place.kind === "settings";
      case "plans":
        return place.kind === "plans" || place.kind === "plan";
      default:
        // The audit trail and the files' history are read once, as each page is asked for.
        return false;
    }
  }

  private drop(page: Page): void {
    page.reading?.abort();
    page.reading = null;
    page.relating?.abort();
    page.relating = null;
    page.mentioning?.abort();
    page.mentioning = null;
    // CC-73
    page.overlapping?.abort();
    page.overlapping = null;
    // CC-85
    page.approving?.abort();
    page.approving = null;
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
          .filter((candidate) => candidate.board === board && (candidate.due || candidate.parts || candidate.records || candidate.older))
          .sort((a, b) => b.order - a.order)[0];
      const relating = [...this.pages.values()].filter((candidate) => candidate.board === board && relatedDue(candidate)).sort((a, b) => b.order - a.order)[0];
      const mentioning = [...this.pages.values()].filter((candidate) => candidate.board === board && mentionsDue(candidate)).sort((a, b) => b.order - a.order)[0];
      // CC-73: a task's overlaps, and the board's repository its pull requests link to.
      const overlapping = [...this.pages.values()].filter((candidate) => candidate.board === board && overlapsDue(candidate)).sort((a, b) => b.order - a.order)[0];
      // CC-85: a task's approved access requests.
      const approving = [...this.pages.values()].filter((candidate) => candidate.board === board && approvalsDue(candidate)).sort((a, b) => b.order - a.order)[0];
      const linking = this.linkDue(board);
      if (!owed() && !relating && !overlapping && !linking && !mentioning && !approving) return end();
      const credential = this.registry.credential(board);
      const blocked = this.client.blocked(board);
      if (!credential || blocked?.kind === "not_paired") {
        // Nothing is read until boards.set brings a key the board takes: a page owed a read
        // now is read as soon as one comes (boardsChanged).
        for (const held of this.pages.values()) {
          if (held.board !== board || !(held.due || held.parts || held.records || held.older)) continue;
          held.due = false;
          held.parts = false;
          held.records = false;
          held.older = false;
          held.readWith = credential;
        }
        return end();
      }
      if (blocked?.kind === "paused") {
        await this.wait(line, blocked.resumeAt - this.runtime.monotonic(), signal);
        continue;
      }
      if (!owed() && (relating || overlapping || linking || mentioning || approving)) {
        // Owed only a page's related tasks (CC-35) or its mentions (CC-42), which go only in the
        // room beyond the pages' share: a page opened meanwhile wakes the line, and is read
        // first. The related tasks first, then a task's overlaps (CC-73); the mentions after
        // them, leaving one request of that room for what a person asks for next (CC-42), and a
        // task's approved access requests after those, leaving the same (CC-85); the board's
        // repository last of all, leaving the pages' five (CC-73). None leaves less of the room
        // than the one before it, so while one waits for room, so does the rest.
        const room =
          relating || overlapping ? this.relatedRoom(board) : mentioning || approving ? this.relatedRoom(board, 1) : this.relatedRoom(board, PR_LINKS.spare);
        if (room === undefined) await this.wait(line, PAGES.recheckMs, signal);
        else if (relating) await this.readRelated(relating, credential, room, signal);
        else if (overlapping) await this.readOverlaps(overlapping, credential, room, signal);
        else if (mentioning) await this.readMentions(mentioning, credential, room, signal);
        else if (approving) await this.readApprovals(approving, credential, room, signal);
        else if (linking) await this.readRepo(board, credential, room, signal);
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
      // Owed a full read, or only its parts, or a Done task's records, or an older page of its
      // history: in that order.
      const kind = page.due ? "full" : page.parts ? "parts" : page.records ? "records" : "older";
      if (kind === "records") {
        page.records = false;
        page.recordsReading = true;
      } else if (kind === "older") {
        page.older = false;
        page.olderReading = true;
      } else {
        page.due = false;
        page.parts = false;
      }
      const controller = new AbortController();
      const abort = () => controller.abort();
      signal.addEventListener("abort", abort, { once: true });
      page.reading = controller;
      page.readingWith = credential;
      try {
        if (kind === "records") await this.readRecords(page, credential, controller.signal);
        else if (kind === "older") await this.readOlder(page, credential, controller.signal);
        else await this.read(page, credential, controller.signal, kind === "parts");
        page.readWith = credential;
      } catch (error) {
        if (!controller.signal.aborted) throw error;
      } finally {
        if (kind === "older") page.olderReading = false;
        if (kind === "records") page.recordsReading = false;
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
   * CC-39: one GET for something that is not a page held here (a plan's body, for a person to
   * change: plan.body), under the pages' budget and in line with them. Null: no key for the
   * board now.
   */
  async readOnce(board: string, path: string, signal: AbortSignal): Promise<GetResult | null> {
    const credential = this.registry.credential(board);
    if (!credential) return null;
    return this.get(board, credential, path, signal);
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
            : place.kind === "audit" || place.kind === "files" || place.kind === "file"
              ? [historyPath(place)]
              : (PAGE_READS[place.kind] ?? [place.kind]);
    const soft = SOFT_READS[place.kind] ?? 0;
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
        // A read the page shows the rest without: the board's refusal stands in for its answer (CC-34).
        if (index >= paths.length - soft) {
          const refused = refusalOf(result, board, path);
          if (refused) {
            bodies.push(refused);
            continue;
          }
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
      // CC-85: the task's answers as the board holds them, from its own answer, on a full read.
      if (place.kind === "task" && !held) page.answers = taskAnswersFrom(bodies[0]);
      if ("task" in built.facts) this.keepHistory(page, built.facts.task.history.rows, historyNext(held ? bodies[1] : bodies[3]));
      // CC-73: its pull requests' addresses, which link them on the page and are never shown.
      if (place.kind === "task") page.prUrls = prUrlsFrom(held ? bodies[0] : bodies[1]);
      page.lastOkAt = this.runtime.now();
      page.readAt = this.runtime.monotonic();
      this.settle(page, "content");
      // CC-42: its mentions, after it, beyond the pages' share.
      if (place.kind === "task") page.mentionsOwed = true;
      // CC-73: and after a full read, its overlaps.
      if (place.kind === "task" && !held) page.overlapsOwed = true;
      // CC-85: and after each, the access requests the board approved, while its readiness asks for them.
      if (place.kind === "task" && this.approvalsWanted(page)) page.approvalsOwed = true;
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
   * A task's history after a read of its newest page (CC-33). Until page.more read an older
   * page, the newest page is the history. After, the newest page is put before what the
   * page holds where the two meet; when they do not meet, more events came than one page
   * holds since the last read, and the history starts again from the newest page.
   */
  private keepHistory(page: Page, newest: HistoryLine[], next: string | undefined): void {
    // CC-73: kept for `newest`, whatever the page shows.
    page.newest = { rows: newest, next };
    const held = page.history;
    // CC-73: older events stay as they are, under the newer ones the page does not list.
    if (held?.newer) return;
    if (held?.extended) {
      const merged = mergeNewest(newest, held.rows);
      if (merged) {
        // CC-73: past what the page holds, it keeps what it holds, under events newer than them.
        if (merged.length <= HISTORY_ROWS.history_most) held.rows = merged;
        else held.newer = true;
        return;
      }
    }
    page.history = { rows: newest, next, extended: false, newer: false };
  }

  /**
   * Reads the records a Done task's close wrote, which page.more asked for (CC-33): one GET,
   * in the line under the budget. A board that keeps none, or refuses to give them, shows the task
   * without them; a read that met no answer says so as any read of the page does.
   */
  private async readRecords(page: Page, credential: BoardCredential, signal: AbortSignal): Promise<void> {
    if (page.place.kind !== "task" || page.audits !== undefined) return;
    const path = `tasks/${page.place.id}/audit`;
    const started = this.runtime.monotonic();
    let outcome = "ok";
    let reads = 0;
    try {
      const result = await this.get(page.board, credential, path, signal);
      if (result === null) {
        page.records = true;
        outcome = "new_key";
        return;
      }
      if (result.kind === "not_found" || result.kind === "rejected") {
        page.audits = { rows: [], left_out: 0 };
        outcome = result.kind;
        return;
      }
      if (result.kind !== "ok" || result.http < 200 || result.http >= 300) {
        outcome = this.failed(page, result, path);
        return;
      }
      reads = 1;
      page.audits = auditRecordsFrom(result.body);
    } finally {
      if (!signal.aborted) {
        const ms = Math.round(this.runtime.monotonic() - started);
        this.runtime.log(`page ${page.board} task (its audit records): ${outcome}, ${reads} of 1 reads, ${ms} ms`);
      }
    }
  }

  /**
   * Reads the next older page of a task's history, which page.more asked for, and puts its
   * rows after those the page holds (CC-33). One GET, in the line, under the budget; one
   * that fails says so as any read of the page does, and keeps what the page holds.
   */
  private async readOlder(page: Page, credential: BoardCredential, signal: AbortSignal): Promise<void> {
    const held = page.history;
    if (page.place.kind !== "task" || !held || held.next === undefined) return;
    const path = `tasks/${page.place.id}/events?limit=${PAGE_ROWS.history}&order=newest&cursor=${strict(held.next)}`;
    const started = this.runtime.monotonic();
    let outcome = "ok";
    let reads = 0;
    try {
      const result = await this.get(page.board, credential, path, signal);
      if (result === null) {
        outcome = "new_key";
        return;
      }
      if (result.kind !== "ok" || result.http < 200 || result.http >= 300) {
        outcome = this.failed(page, result, path);
        return;
      }
      reads = 1;
      const older = historyPageFrom(result.body);
      if (!older) {
        outcome = this.failed(page, { kind: "rejected", http: 200, message: `${page.board} answered in a shape this app cannot read.` }, path);
        return;
      }
      // The history started again meanwhile: this page of it is not of what the page holds.
      if (page.history !== held) {
        outcome = "started_again";
        return;
      }
      held.rows = [...held.rows, ...older.rows];
      held.next = older.next;
      held.extended = true;
      // CC-73: past what the page holds, the newest it holds go, and it pages on to the first event.
      if (held.rows.length > HISTORY_ROWS.history_most) {
        held.rows = held.rows.slice(held.rows.length - HISTORY_ROWS.history_most);
        held.newer = true;
      }
    } finally {
      if (!signal.aborted) {
        const ms = Math.round(this.runtime.monotonic() - started);
        this.runtime.log(`page ${page.board} task (its older events): ${outcome}, ${reads} of 1 reads, ${ms} ms`);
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
        // CC-73: every file, a page of which the page shows.
        const base = held ?? taskBaseFrom(place.id, { task: bodies[0], files: bodies[2] }, Number.POSITIVE_INFINITY);
        if (!base) return null;
        const parts = held ? { dossier: bodies[0], events: bodies[1] } : { dossier: bodies[1], events: bodies[3] };
        return { facts: { task: taskPageWith(base, parts, this.reader.grantOf(page.board, place.id)) }, base };
      }
      case "requests": {
        const requests = requestsPageFrom(bodies[0], this.reader.held(page.board));
        return requests && { facts: { requests } };
      }
      case "zones":
      case "owners": {
        const map = zoneMapFrom(bodies[0], bodies[1]);
        return map && { facts: { map } };
      }
      case "settings":
        return { facts: { settings: settingsFrom(bodies, page.board) } };
      case "plans": {
        const plans = plansPageFrom(bodies[0]);
        return plans && { facts: { plans } };
      }
      case "plan": {
        const plan = heldPlanFrom(bodies[0], place.id);
        return plan && { facts: { plan } };
      }
      case "audit": {
        const audit = auditPageFrom(bodies[0]);
        return audit && { facts: { audit } };
      }
      case "files": {
        const recent = recentFilesPageFrom(bodies[0]);
        return recent && { facts: { recent_files: recent } };
      }
      case "file": {
        // CC-73: every task, a page of which the page shows.
        const file = filePageFrom(bodies[0], place.path, Number.POSITIVE_INFINITY);
        return file && { facts: { file } };
      }
      case "github": {
        const github = githubPageFrom({ github: bodies[0], items: bodies[1], proofs: bodies[2] });
        return github && { facts: { github } };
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
      // CC-73: the ten the board answers at most, a page of which the page shows.
      const related = result.kind === "ok" && result.http >= 200 && result.http < 300 ? relatedFrom(result.body, id, RELATED_READ) : null;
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
   * A task's mentions (CC-42): GET tasks/<id>/mentions, after each read of its page that
   * worked, in the room beyond the pages' share as its related tasks, after them and leaving one
   * request of it for what a person asks for next (relatedRoom). What it meets is the
   * mentions' alone: the page keeps its state. The board's refusal, a route it has not, or an
   * answer in another shape says so in their place; no answer keeps what the last read of them
   * found. One the board's pause, a refused key or the budget stopped is asked again once the
   * board takes requests again. Nothing is sent but the GET: the app acknowledges none.
   */
  private async readMentions(page: Page, credential: BoardCredential, room: number, signal: AbortSignal): Promise<void> {
    if (page.place.kind !== "task") return;
    const id = page.place.id;
    page.mentionsOwed = false;
    const controller = new AbortController();
    const abort = () => controller.abort();
    signal.addEventListener("abort", abort, { once: true });
    page.mentioning = controller;
    const started = this.runtime.monotonic();
    let outcome = "ok";
    try {
      // Not counted in the pages' share, which it never takes (relatedRoom).
      const result = await this.client.get(credential, `tasks/${id}/mentions`, controller.signal, { limit: room, timeoutMs: READER.requestTimeoutMs });
      if (controller.signal.aborted) throw abortError();
      if (result.kind === "paused" || result.kind === "not_paired" || result.kind === "over_budget") {
        page.mentionsOwed = true;
        outcome = result.kind;
        return;
      }
      if (result.kind === "unreachable" || result.kind === "outside_perimeter") {
        outcome = result.kind;
        if (page.mentions?.state !== "read") page.mentions = { state: "failed", message: line(result.message, 500) ?? "" };
        return;
      }
      if (result.kind === "ok" && result.http >= 200 && result.http < 300) {
        page.mentions = mentionsFrom(result.body, id, page.board);
      } else {
        // A 404 (a board older than the route), another refusal, or an answer that says the board cannot be read.
        const said = refusalOf(result, page.board, "mentions")?.message ?? ("message" in result ? result.message : "");
        page.mentions = { state: "failed", message: line(said, 500) ?? "" };
      }
      if (page.mentions.state !== "read") outcome = "refused";
    } catch (error) {
      outcome = "aborted";
      if (!controller.signal.aborted) throw error;
    } finally {
      signal.removeEventListener("abort", abort);
      if (page.mentioning === controller) page.mentioning = null;
      if (outcome !== "aborted") {
        // The board and how it went: never what the mentions say.
        this.runtime.log(`page ${page.board} task (mentions): ${outcome}, ${Math.round(this.runtime.monotonic() - started)} ms`);
      }
    }
  }

  /**
   * The limit a page's related query goes with, or undefined while it may not go: only in
   * the pages' room beyond their share, their ceiling less the grants the reader has still to
   * read within the minute, so that it keeps no page from showing at once (CC-35). `spare`:
   * requests of that room it leaves, as a task's mentions leave one (CC-42).
   */
  private relatedRoom(board: string, spare = 0): number | undefined {
    const sent = this.client.sentInLastMinute(board).length;
    const room = PAGES.ceiling - this.reader.grantsDueWithin(board, 60_000) - spare;
    return sent < room ? room : undefined;
  }

  // --- The task page complete (CC-73) ---------------------------------------------------

  /**
   * What CC-73 adds to a page's facts: on a task's page, each pull request whose address is
   * that number's pull request of the board's repository on github.com marked linked, with the
   * repository beside them; its overlaps as their last read found them; and a page of its files,
   * its related tasks and its overlaps. On a file's page, a page of its tasks.
   */
  private completed(page: Page, facts: PageFacts): PageFacts {
    if ("file" in facts) return { file: { ...facts.file, tasks: windowOf(facts.file.tasks, page.windows.tasks, WINDOW_ROWS.tasks) } };
    if (!("task" in facts)) return facts;
    const task = facts.task;
    const repo = this.repos.get(page.board)?.repo;
    let linked = false;
    const prs = {
      ...task.prs,
      rows: task.prs.rows.map((pr) => {
        const url = page.prUrls?.get(pr.number);
        if (!repo || url === undefined || !isPullRequestOf(url, repo, pr.number)) return pr;
        linked = true;
        return { ...pr, linked: true as const };
      }),
    };
    const related = task.related.state === "read" ? { state: "read" as const, rows: windowOf(task.related.rows, page.windows.related, WINDOW_ROWS.related) } : task.related;
    const overlaps: Overlaps =
      page.overlaps?.state === "read"
        ? { state: "read", rows: windowOf(page.overlaps.rows, page.windows.overlaps, WINDOW_ROWS.overlaps) }
        : (page.overlaps ?? { state: "unread" });
    return {
      task: { ...task, files: windowOf(task.files, page.windows.files, WINDOW_ROWS.files), prs, related, overlaps, repo: linked ? repo : undefined },
    };
  }

  /**
   * page.more's `newest`: a task's page whose history no longer lists its newest events, as it
   * holds them or as its last view showed them, shows the newest page of them again, which its
   * last read brought, and pages back from there.
   */
  private showNewest(page: Page): "shown" | "none" {
    const held = page.history;
    if (page.place.kind !== "task" || !held || !(held.newer || page.historyCut) || !page.newest) return "none";
    page.history = { rows: page.newest.rows, next: page.newest.next, extended: false, newer: false };
    page.older = false;
    return "shown";
  }

  /**
   * page.more with a list's part: the page shows the page of that list that holds row `from`,
   * with no read. `none`: the page holds no such list.
   */
  private showPage(page: Page, part: WindowPart, from: number): "shown" | "none" {
    const facts = page.facts;
    const list =
      facts && "task" in facts
        ? part === "files"
          ? facts.task.files
          : part === "related"
            ? page.related?.state === "read"
              ? page.related.rows
              : undefined
            : part === "overlaps"
              ? page.overlaps?.state === "read"
                ? page.overlaps.rows
                : undefined
              : undefined
        : facts && "file" in facts && part === "tasks"
          ? facts.file.tasks
          : undefined;
    if (!list) return "none";
    page.windows[part] = windowStart(list.rows.length, from, WINDOW_ROWS[part]);
    return "shown";
  }

  /**
   * A task's overlaps: GET tasks/<id>/overlaps, after each full read of its page that worked,
   * in the room beyond the pages' share, after its related tasks. A task that expects no files
   * meets none: the board answers none without looking (overlap.ts, overlapsFor), so it is not
   * asked. What it meets is the overlaps' alone, as a task's mentions: the board's refusal, a
   * route it has not, or an answer in another shape says so in their place; no answer keeps
   * what the last read of them found. One the board's pause, a refused key or the budget
   * stopped is asked again once the board takes requests again.
   */
  private async readOverlaps(page: Page, credential: BoardCredential, room: number, signal: AbortSignal): Promise<void> {
    if (page.place.kind !== "task" || !page.held) return;
    const id = page.place.id;
    page.overlapsOwed = false;
    if (page.held.expected_files.rows.length === 0 && page.held.expected_files.left_out === 0) {
      page.overlaps = { state: "read", rows: { rows: [], left_out: 0 } };
      return;
    }
    const controller = new AbortController();
    const abort = () => controller.abort();
    signal.addEventListener("abort", abort, { once: true });
    page.overlapping = controller;
    const started = this.runtime.monotonic();
    let outcome = "ok";
    try {
      // Not counted in the pages' share, which it never takes (relatedRoom).
      const result = await this.client.get(credential, `tasks/${id}/overlaps`, controller.signal, { limit: room, timeoutMs: READER.requestTimeoutMs });
      if (controller.signal.aborted) throw abortError();
      if (result.kind === "paused" || result.kind === "not_paired" || result.kind === "over_budget") {
        page.overlapsOwed = true;
        outcome = result.kind;
        return;
      }
      if (result.kind === "unreachable" || result.kind === "outside_perimeter") {
        outcome = result.kind;
        if (page.overlaps?.state !== "read") page.overlaps = { state: "failed", message: line(result.message, 500) ?? "" };
        return;
      }
      const read = result.kind === "ok" && result.http >= 200 && result.http < 300 ? overlapsFrom(result.body, id) : null;
      if (read) {
        page.overlaps = read;
        page.windows.overlaps = windowStart(read.rows.rows.length, page.windows.overlaps, WINDOW_ROWS.overlaps);
        return;
      }
      outcome = "refused";
      const said =
        result.kind === "ok" && result.http >= 200 && result.http < 300
          ? `${page.board} answered overlaps in a shape this app cannot read.`
          : (refusalOf(result, page.board, "overlaps")?.message ?? ("message" in result ? result.message : ""));
      page.overlaps = { state: "failed", message: line(said, 500) ?? "" };
    } catch (error) {
      outcome = "aborted";
      if (!controller.signal.aborted) throw error;
    } finally {
      signal.removeEventListener("abort", abort);
      if (page.overlapping === controller) page.overlapping = null;
      if (outcome !== "aborted") {
        // The board and how it went: never which tasks or files.
        this.runtime.log(`page ${page.board} task (overlaps): ${outcome}, ${Math.round(this.runtime.monotonic() - started)} ms`);
      }
    }
  }

  // --- How near a task is to the gate (CC-85) --------------------------------------------

  /**
   * What a task's page in Triage or Todo adds: how near the task is to the gate, by the copy of
   * the board's rules (readiness.ts), as the view is built: from its answers as its last full read
   * found them, the zone map the reader holds, and the access requests (requestsFor).
   */
  private withReadiness(page: Page, facts: PageFacts): PageFacts {
    const readiness = "task" in facts ? this.readiness(page) : undefined;
    return readiness && "task" in facts ? { task: { ...facts.task, readiness } } : facts;
  }

  private readiness(page: Page): Readiness | undefined {
    if (!this.beforeTheGate(page) || page.place.kind !== "task" || !page.answers) return undefined;
    const held = this.reader.held(page.board);
    return readinessOf({
      board: page.board,
      task: page.place.id,
      answers: {},
      held: page.answers,
      zones: held?.zones,
      requests: this.requestsFor(page),
      now: new Date(this.runtime.now()),
    });
  }

  /**
   * The access requests the copy reads for a task's page: those of the task the board approved,
   * as its last read of them found, with the pending ones the reader holds now, which name the
   * request a zone waits on. Undefined, so unread, while either is not read, and when a request of
   * the task the reader held as pending as the approved ones came is pending no more and not among
   * them: decided since, which the page's next read of them, with its parts, tells.
   */
  private requestsFor(page: Page): AccessRequest[] | undefined {
    const pending = this.reader.held(page.board)?.requests;
    const approvals = page.approvals;
    if (!approvals || !pending) return undefined;
    const decided = (page.approvalsSaw ?? []).some((id) => !pending.some((request) => request.id === id) && !approvals.some((request) => request.id === id));
    return decided ? undefined : [...approvals, ...pendingRecordsOf(pending)];
  }

  /** A task's page whose last full read found the task in Triage or Todo. */
  private beforeTheGate(page: Page): boolean {
    return page.place.kind === "task" && page.held !== undefined && BEFORE_THE_GATE.includes(page.held.state);
  }

  /**
   * Whether a task's page needs the access requests the board approved: the task is in Triage or
   * Todo and declares a zone the reader's zone map holds that the copy refuses without its owner's
   * approval (readiness.ts, needsApprovals), whether or not its spec is complete yet, as its scope
   * form says it with the answers as the person types them.
   */
  private approvalsWanted(page: Page): boolean {
    if (!this.beforeTheGate(page) || page.place.kind !== "task" || !page.answers) return false;
    const zones = this.reader.held(page.board)?.zones;
    return needsApprovals({ board: page.board, task: page.place.id, declared: page.answers.affected_zones, zones, now: new Date(this.runtime.now()) });
  }

  /**
   * The access requests the copy reads for `task` on `board`, for gate.readiness, as the newest
   * open page of the task that read them holds them (requestsFor); undefined while none holds
   * them. Nothing is read for it.
   */
  requestsOf(board: string, task: string): AccessRequest[] | undefined {
    const read = [...this.pages.values()].filter(
      (page) => page.board === board && page.place.kind === "task" && page.place.id === task && page.approvals !== undefined,
    );
    const newest = read.sort((a, b) => b.order - a.order)[0];
    return newest && this.requestsFor(newest);
  }

  /**
   * A task's approved access requests: GET access-requests?state=approved, as the console reads
   * them for how near a task is to the gate (apps/dashboard/src/lib/board.ts, `approvals`), in the
   * room beyond the pages' share after its mentions, while its page needs them (approvalsWanted).
   * The page keeps those of the task, and of each only what the copy reads (gate-rules.ts,
   * requestRecordsFrom), with the ids of the task's pending requests the reader holds as they
   * come. One the board's pause, a refused key or the budget stopped is asked again once the board
   * takes requests again; no answer keeps what the last read found; the board's refusal, a route
   * it has not, or an answer in another shape leave them unread, which the page's readiness says
   * (`unread` `requests`).
   */
  private async readApprovals(page: Page, credential: BoardCredential, room: number, signal: AbortSignal): Promise<void> {
    if (page.place.kind !== "task") return;
    const id = page.place.id;
    page.approvalsOwed = false;
    if (!this.approvalsWanted(page)) return;
    const controller = new AbortController();
    const abort = () => controller.abort();
    signal.addEventListener("abort", abort, { once: true });
    page.approving = controller;
    const started = this.runtime.monotonic();
    let outcome = "ok";
    try {
      // Not counted in the pages' share, which it never takes (relatedRoom).
      const result = await this.client.get(credential, "access-requests?state=approved", controller.signal, { limit: room, timeoutMs: READER.requestTimeoutMs });
      if (controller.signal.aborted) throw abortError();
      if (result.kind === "paused" || result.kind === "not_paired" || result.kind === "over_budget") {
        page.approvalsOwed = true;
        outcome = result.kind;
        return;
      }
      if (result.kind === "unreachable" || result.kind === "outside_perimeter") {
        outcome = result.kind;
        return;
      }
      const read = result.kind === "ok" && result.http >= 200 && result.http < 300 ? requestRecordsFrom(result.body, id) : null;
      if (read) {
        // Only those the board approved: a pending one is the reader's, read with its own clock.
        page.approvals = read.filter((request) => request.state === "approved");
        page.approvalsSaw = (this.reader.held(page.board)?.requests ?? []).filter((request) => request.taskId === id).map((request) => request.id);
        return;
      }
      outcome = "refused";
      page.approvals = undefined;
      page.approvalsSaw = undefined;
    } catch (error) {
      outcome = "aborted";
      if (!controller.signal.aborted) throw error;
    } finally {
      signal.removeEventListener("abort", abort);
      if (page.approving === controller) page.approving = null;
      if (outcome !== "aborted") {
        // The board and how it went: never which tasks or zones.
        this.runtime.log(`page ${page.board} task (approvals): ${outcome}, ${Math.round(this.runtime.monotonic() - started)} ms`);
      }
    }
  }

  /**
   * A task's page the app reads: the board's repository, once PR_LINKS.everyMs passed since its
   * last read, while a page holds a pull request on github.com.
   */
  private linksDue(page: Page): void {
    if (page.place.kind === "task" && this.linkDue(page.board)) this.serve(page.board);
  }

  /**
   * Whether the board's repository is owed a read: an open task's page in content holds a
   * pull request on github.com, and the board's repository was last read PR_LINKS.everyMs ago
   * or never, and is not being read now.
   */
  private linkDue(board: string): boolean {
    if (this.repoReads.has(board)) return false;
    const known = this.repos.get(board);
    if (known && this.runtime.monotonic() - known.at < PR_LINKS.everyMs) return false;
    return [...this.pages.values()].some(
      (page) => page.board === board && page.state === "content" && [...(page.prUrls?.values() ?? [])].some((url) => onGithub(url)),
    );
  }

  /**
   * The board's repository on GitHub, which its pages link pull requests to: GET pr-policy's
   * `github_repo` (routes/board-config.ts), in the room beyond the pages' share less
   * PR_LINKS.spare, read again PR_LINKS.everyMs later, or at once after the board's PR policy
   * was written. No answer, a refusal, or an answer in another shape links none until then. One
   * the board's pause, a refused key or the budget stopped is asked again once the board takes
   * requests again.
   */
  private async readRepo(board: string, credential: BoardCredential, room: number, signal: AbortSignal): Promise<void> {
    const controller = new AbortController();
    const abort = () => controller.abort();
    signal.addEventListener("abort", abort, { once: true });
    this.repoReads.set(board, controller);
    const started = this.runtime.monotonic();
    let outcome = "ok";
    try {
      // Not counted in the pages' share, which it never takes (relatedRoom).
      const result = await this.client.get(credential, "pr-policy", controller.signal, { limit: room, timeoutMs: READER.requestTimeoutMs });
      if (controller.signal.aborted) throw abortError();
      if (result.kind === "paused" || result.kind === "not_paired" || result.kind === "over_budget") {
        outcome = result.kind;
        return;
      }
      const body = result.kind === "ok" && result.http >= 200 && result.http < 300 ? result.body : undefined;
      const said = typeof body === "object" && body !== null && "github_repo" in body ? (body as { github_repo: unknown }).github_repo : undefined;
      const repo = typeof said === "string" ? githubRepo(said) : undefined;
      if (said !== null && repo === undefined) outcome = result.kind === "ok" || result.kind === "rejected" || result.kind === "not_found" ? "refused" : result.kind;
      this.repos.set(board, { repo, at: this.runtime.monotonic() });
    } catch (error) {
      outcome = "aborted";
      if (!controller.signal.aborted) throw error;
    } finally {
      signal.removeEventListener("abort", abort);
      if (this.repoReads.get(board) === controller) this.repoReads.delete(board);
      if (outcome !== "aborted") {
        // The board and how it went: never its repository.
        this.runtime.log(`page ${board} pr-policy (links): ${outcome}, ${Math.round(this.runtime.monotonic() - started)} ms`);
      }
    }
  }

  private settle(page: Page, state: PageState, message?: string): void {
    page.state = state;
    page.message = message;
    if (state === "not_found") {
      page.facts = undefined;
      page.held = undefined;
      page.history = undefined;
      page.audits = undefined;
      // CC-73
      page.prUrls = undefined;
      page.newest = undefined;
      page.overlaps = undefined;
      // CC-85
      page.answers = undefined;
      page.approvals = undefined;
      page.approvalsSaw = undefined;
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

// --- The zones' owners and the board's settings (CC-34) ---------------------------------

/**
 * What the pages of CC-34 read, one after another: the zone map and its owners' page, the
 * zones and what the board says of their owners; the settings page, the repository's mode,
 * the failure policy, the PR policy and the proof settings (apps/api/src/routes/board-config.ts
 * and board-reads.ts). A page of any other kind reads its own path.
 */
const PAGE_READS: Partial<Record<PlaceParam["kind"], string[]>> = {
  zones: ["zones", "zone-owners"],
  owners: ["zones", "zone-owners"],
  settings: ["mode", "failure-policy", "pr-policy", "proof-config"],
  // The GitHub page and its proof queue (CC-36): GET github, github/items and proofs.
  github: [...GITHUB_READS],
};

/**
 * How many of a page's last reads it shows the rest without, when the board refuses them:
 * GET zone-owners annotates the map and never holds it up, as in the console; each of the
 * settings is its own card there, unknown on its own when its read fails.
 */
const SOFT_READS: Partial<Record<PlaceParam["kind"], number>> = { zones: 1, owners: 1, settings: 4 };

/**
 * The board's refusal of one read, where the page shows the rest without it: a 404 (the board
 * has no such route, as one older than the route answers), another 4xx with its sentence, or
 * an answer that is not a 2xx. Null for anything that says the board as a whole cannot be read
 * now, which decides the page's state as for any read.
 */
function refusalOf(result: GetResult, board: string, path: string): Refused | null {
  switch (result.kind) {
    case "not_found":
      return new Refused(`${board} has no ${path} route to read.`, true);
    case "rejected":
      return new Refused(result.message, false);
    case "ok":
      return result.http >= 200 && result.http < 300 ? null : new Refused(`${board} answered ${result.http}.`, result.http === 404);
    default:
      return null;
  }
}

/** Whether a place names something the core can read: a plain id for a task or a plan. */
export function validPlace(place: PlaceParam): boolean {
  return placeProblem(place) === undefined;
}

// --- The audit trail and the files' history (CC-33) --------------------------------------

/** What is wrong with a place, as page.open's refusal says it; undefined when the core can read it. */
export function placeProblem(place: PlaceParam): string | undefined {
  switch (place.kind) {
    case "task":
    case "plan":
      return plainId(place.id) ? undefined : "$.params.place.id is not an id the core can read.";
    case "audit":
      if (place.q !== undefined && !sendable(place.q)) return "$.params.place.q is not a search the core can send.";
      if (place.cursor !== undefined && boardCursor(place.cursor) === undefined) return "$.params.place.cursor is not a cursor the board issued.";
      return undefined;
    case "files":
      if (place.cursor !== undefined && boardCursor(place.cursor) === undefined) return "$.params.place.cursor is not a cursor the board issued.";
      return undefined;
    case "file":
      return place.path.trim() !== "" && sendable(place.path) ? undefined : "$.params.place.path is not a path the core can send.";
    default:
      return undefined;
  }
}

const CONTROL = /[\u0000-\u001f\u007f]/;
const LONE_SURROGATE = /[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/;

/** Text the core may put in a request: no control character, nothing half of a character, nothing shaped like a key. */
export function sendable(text: string): boolean {
  return !CONTROL.test(text) && !LONE_SURROGATE.test(text) && redact(text) === text;
}

/** A page's key: the board and every field of its place, in one order, so that a page opened twice is one page. */
function pageKey(board: string, place: PlaceParam): string {
  const fields = place as Partial<Record<"id" | "q" | "event_kind" | "notable" | "sort" | "cursor" | "path", unknown>>;
  return JSON.stringify([
    board,
    place.kind,
    fields.id ?? null,
    fields.q ?? null,
    fields.event_kind ?? null,
    fields.notable ?? null,
    fields.sort ?? null,
    fields.cursor ?? null,
    fields.path ?? null,
  ]);
}

/** A value as a query string carries it: every character but letters, digits and . _ - escaped, as the client's path check takes it. */
function strict(value: string): string {
  return encodeURIComponent(value).replace(/[!'()*~]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);
}

/** A query string of the pairs that have a value. */
function query(pairs: [string, string | undefined][]): string {
  return pairs
    .filter((pair): pair is [string, string] => pair[1] !== undefined && pair[1] !== "")
    .map(([key, value]) => `${key}=${strict(value)}`)
    .join("&");
}

/**
 * The one GET of an audit trail's, the recent files' or a file's page: GET audit with its
 * search, kind, notable, order, page and the console's 25; GET files/recent with its page
 * and the console's 50; GET files?path=.
 */
function historyPath(place: AuditPlace | { kind: "files"; cursor?: string } | { kind: "file"; path: string }): string {
  switch (place.kind) {
    case "audit":
      return `audit?${query([
        ["sort", place.sort ?? "notable"],
        ["limit", String(HISTORY_ROWS.audit)],
        ["q", place.q?.trim()],
        ["kind", place.event_kind],
        ["notable", place.notable ? "1" : undefined],
        ["cursor", place.cursor],
      ])}`;
    case "files":
      return `files/recent?${query([
        ["limit", String(HISTORY_ROWS.recent_files)],
        ["cursor", place.cursor],
      ])}`;
    case "file":
      return `files?${query([["path", place.path]])}`;
  }
}

const same = (a: HistoryLine, b: HistoryLine) => a.at === b.at && a.head === b.head && a.note === b.note && a.by === b.by;

/**
 * The newest page of a task's history put before what the page holds, where the two meet:
 * the first row of the newest page from which the rest of it is the head of what is held.
 * Null when they do not meet.
 */
function mergeNewest(newest: HistoryLine[], held: HistoryLine[]): HistoryLine[] | null {
  for (let start = 0; start < newest.length; start++) {
    const tail = newest.length - start;
    if (tail > held.length) continue;
    let meets = true;
    for (let i = 0; i < tail; i++) {
      if (!same(newest[start + i] as HistoryLine, held[i] as HistoryLine)) {
        meets = false;
        break;
      }
    }
    if (meets) return [...newest.slice(0, start), ...held];
  }
  return newest.length === 0 ? held : null;
}

/** A task's page owed its overlaps (CC-73): after each full read of it that worked, and not while another read of it runs. */
function overlapsDue(page: Page): boolean {
  return page.overlapsOwed && page.state === "content" && page.held !== undefined && !page.reading && !page.overlapping;
}

/** An address on github.com, over https: the one kind a pull request's row can link (CC-73). */
function onGithub(url: string): boolean {
  try {
    const parsed = new URL(url);
    return parsed.protocol === "https:" && parsed.hostname === "github.com";
  } catch {
    return false;
  }
}

/** A task's page owed its mentions (CC-42): after each read of it that worked, and not while another read of it runs. */
function mentionsDue(page: Page): boolean {
  return page.mentionsOwed && page.state === "content" && !page.reading && !page.mentioning;
}

/** A task's page owed the access requests the board approved (CC-85), and not while another read of it runs. */
function approvalsDue(page: Page): boolean {
  return page.approvalsOwed && page.state === "content" && !page.reading && !page.approving;
}

/** A task's page owed its related tasks (CC-35): asked once its first read worked, and not while another read of it runs. */
function relatedDue(page: Page): boolean {
  return page.relatedOwed && page.state === "content" && page.held !== undefined && !page.reading && !page.relating;
}
