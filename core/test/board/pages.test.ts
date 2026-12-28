// The app's read-only pages (CC-21), on a clock the tests move: what a page reads and
// when, what it holds, what it says when the board answers anything but its facts, and
// that pages and the board reader together keep a board under 20 requests a minute.

import { afterEach, describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { buildView, type GrantFacts, type PlanFacts, revisionOf, type TaskFacts } from "../../src/board/view.ts";
import { PAGES, Pages } from "../../src/board/pages.ts";
import {
  cutMentionsToFit,
  cutPacketToFit,
  dropDraftToFit,
  dropNoteTextToFit,
  mentionsFrom,
  type PlanPage,
  planPageFrom,
  relatedFrom,
  requestsPageAt,
  requestsPageFrom,
  type TaskPage,
  taskPageFrom,
} from "../../src/board/page-view.ts";
import { READER, Reader } from "../../src/board/reader.ts";
import { dropReadinessToFit } from "../../src/board/readiness.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import {
  MESSAGE_TYPES,
  NOTE_PARTS,
  // CC-51.
  PACKET_ROWS,
  PACKET_TEXT,
  PAGE_MAX_BYTES,
  PAGE_ROWS,
  PAGE_TEXT,
  // CC-38.
  DRAFT_ROWS,
  DRAFT_TEXT,
  SCOPE_FIELDS,
  PLAN_COUNTS,
  PLAN_PAGE_ROWS,
  PLAN_PAGE_TEXT,
  SIGNALS,
  TASK_MENTIONS,
  TASK_PAGE_ROWS,
  TASK_PAGE_TEXT,
  VIEW_LEFT_OUT_IDS,
  VIEW_MAX_BYTES,
  VIEW_MOST_MAX_BYTES,
  VIEW_ROWS,
  VIEW_ROWS_MOST,
  VIEW_TEXT,
} from "../../src/protocol/messages.ts";
// CC-73
import { OVERLAP_PATHS, WINDOW_ROWS } from "../../src/protocol/messages.ts";
import { READINESS_TEXT } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import {
  type StubBoard,
  startStubBoard,
  stubEvent,
  stubGrant,
  stubNote,
  stubPlan,
  stubPr,
  stubRequest,
  stubTask,
  stubZone,
} from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_pages0123456789abcdef";
const MINUTE = 60_000;
const PREFIX = `/v1/${BOARD}/`;

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };
type Place = { kind: "task" | "plan"; id: string } | { kind: "requests" | "zones" | "plans" | "owners" | "settings" };

/** A core on a test clock, reading a stub board in this process. */
function setup() {
  const keys: Record<string, string> = { [BOARD]: KEY };
  const stub = startStubBoard(keys);
  stubs.push(stub);
  const clock = new TestClock();
  const { runtime, sent, logged, hold } = testRuntime(clock, stub);
  const client = new BoardClient(runtime);
  const registry = new Registry(client, runtime);
  const reader = new Reader(runtime, client, registry);
  const pages = new Pages(runtime, client, registry, reader);
  const core = new Core(runtime, client, registry, reader, undefined, pages);
  let next = 0;
  const call = async (method: string, params?: unknown): Promise<Answer> => {
    const answer = (await core.handle(JSON.stringify({ id: ++next, method, params }))) as Answer | null;
    if (answer === null) throw new Error(`${method} went unanswered`);
    expect(problems(MESSAGE_TYPES[answer.error ? "error" : `${method}.result`]!, answer)).toEqual([]);
    return answer;
  };
  const pair = (key = KEY) =>
    call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key }] });
  const open = async (place: Place, board = BOARD): Promise<string> => {
    const answer = await call("page.open", { board, place });
    expect(answer.error).toBeUndefined();
    return answer.result.page;
  };
  const page = async (id: string): Promise<Record<string, any>> => {
    const answer = await call("page.view", { page: id });
    expect(answer.error).toBeUndefined();
    return { ...answer.result.view, revision: answer.result.revision };
  };
  /** Requests to the board's own routes, without /health. */
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX));
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  const facts = stub.facts();
  return { stub, facts, keys, clock, runtime, sent, logged, hold, client, registry, reader, pages, core, call, pair, open, page, reads, at };
}

type Setup = ReturnType<typeof setup>;

/** A task with something in every part of its page. */
function fullTask(t: Setup) {
  const { facts, at } = t;
  facts.tasks.push(
    stubTask(BOARD, {
      id: "CC-7",
      title: "Every click opens inside the app",
      state: "In Review",
      goal: "A click that opened the console opens a page in the app.",
      non_goals: "No writes to the board.\nNo web view.",
      acceptance_criteria: ["The link test lists every link.", "Each page has its states drawn.", "Under 20 a minute."],
      topics: ["swiftui", "core"],
      priority: "high",
      affected_zones: [
        { id: "core", mode: "write" },
        { id: "app", mode: "read" },
      ],
      branch: "task/CC-7-pages",
      owner: "agent",
      quality_gate: "standard",
      plan_id: "P-1",
      plan_item: "pages",
      created_at: at(-9e6),
      updated_at: at(-2e6),
    }),
    stubTask(BOARD, { id: "CC-8", title: "Another", state: "Todo", created_at: at(-8e6), updated_at: at(-8e6) }),
  );
  facts.checks.push({ task_id: "CC-7", idx: 1, checked_by: "owner@example.com", checked_at: at(-1_000), text_hash: "h" });
  facts.notes.push(
    stubNote({ task_id: "CC-7", kind: "reply", body: "Working on it.", at: at(-5_000), author: "agent" }),
    stubNote({
      task_id: "CC-7",
      body: "## Done\n- The pages.",
      summary: { done: ["The pages.", "The link test."], extra: [], different: ["No web view."], verification: ["bun test"] },
      criteria: { 0: "Met: LinkTests.", 2: "Met: the budget test." },
      at: at(-2_000),
      author: "agent",
    }),
  );
  facts.prs.push(
    stubPr({ task_id: "CC-7", number: 12, title: "CC-7: the pages", state: "MERGED" }),
    stubPr({ task_id: "CC-7", number: 14, title: "CC-7: more", state: "DRAFT" }),
    stubPr({ task_id: "CC-8", number: 15, title: "CC-8", state: "OPEN" }),
  );
  facts.files.push(
    { task_id: "CC-7", path: "core/src/board/pages.ts", status: "added", source: "diff", recorded_at: at(0) },
    { task_id: "CC-7", path: "app/Sources/Place.swift", status: "modified", source: "diff", recorded_at: at(0) },
    { task_id: "CC-8", path: "other.ts", status: "added", source: "diff", recorded_at: at(0) },
  );
  facts.events.push(
    stubEvent({ task_id: "CC-7", t: at(-9_000), type: "gate_passed", reason: `gate passed — expires ${at(8 * 3_600_000)} zones=core`, actor: "owner@example.com" }),
    stubEvent({ task_id: "CC-7", t: at(-3_000), type: "transition", reason: "In Progress → In Review — handed in", actor: "agent" }),
    stubEvent({ task_id: "CC-7", t: at(-4_000), type: "mutation", tool: "Edit", path: "core/src/board/pages.ts" }),
    stubEvent({ task_id: "CC-8", t: at(-1_000), type: "transition", reason: "Triage → Todo" }),
  );
}

/** A plan's computed view, as GET plans/<id> gives it (pow/commitcycle apps/api/src/plans.ts, PlanView). */
function planView(id: string, title: string) {
  return {
    id,
    title,
    state: "active",
    outcome: null,
    rev: 3,
    goal: "All of CC in the menu bar.",
    stage_gate: null,
    owner: "owner@example.com",
    created_by: "owner@example.com",
    current_phase: "phase-2",
    counts: { unfiled: 1, open: 1, in_progress: 1, in_review: 0, stale: 0, declared: 0, proved: 1, items: 4, unplanned: 1, holds: 0, proposals: 0 },
    not_yet: [],
    phases: [
      {
        key: "phase-1",
        title: "The reader",
        heading: "Phase 1 · The reader",
        goal: "Read the board.",
        items: [
          { key: "a", ref: "1.1", text: "Read the tasks", consumer: null, state: "proved", why: "", tasks: [{ task_id: "CC-2", title: "The core", state: "Done", current: true, unbound: false, hold: null, proof: null }] },
        ],
        exit: [],
        not_yet: [],
        complete: true,
        counts: {},
      },
      {
        key: "phase-2",
        title: "The pages",
        heading: "Phase 2 · The pages",
        goal: null,
        items: [
          { key: "pages", ref: "2.1", text: "Every click opens inside", consumer: null, state: "in_progress", why: "CC-7 is In Progress", tasks: [{ task_id: "CC-7", title: "Every click opens inside the app", state: "In Progress", current: true, unbound: false, hold: null, proof: null }] },
          { key: "keys", ref: "2.2", text: "The keyboard", consumer: null, state: "unfiled", why: "", tasks: [] },
        ],
        exit: [],
        not_yet: [],
        complete: false,
        counts: {},
      },
    ],
    unplanned: [{ task_id: "CC-9", title: "A fix", state: "Done", hold: null }],
    holds: [],
    proposals: [],
  };
}

describe("a task's page", () => {
  test("four reads, then its related tasks once and its mentions, and the task as the console's drawer shows it", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-7" });
    expect(id).toMatch(/^page-\d+$/);
    // Nothing is read before the clock moves: loading.
    expect(await t.page(id)).toMatchObject({ page: id, board: BOARD, place: { kind: "task", id: "CC-7" }, state: "loading" });
    await t.clock.advance(0);
    expect(t.reads().map((request) => request.path.slice(PREFIX.length))).toEqual([
      "tasks/CC-7",
      "tasks/CC-7/dossier",
      "tasks/CC-7/files",
      "tasks/CC-7/events?limit=25&order=newest",
      // Its related tasks, once it shows (CC-35): its title, the task itself left out; the ten
      // the board answers at most, a page of which the page shows (CC-73).
      "related?q=Every%20click%20opens%20inside%20the%20app&task=CC-7&limit=10",
      // Its mentions, after each read of it that worked (CC-42).
      "tasks/CC-7/mentions",
      // The board's repository, which its pull requests on github.com link to, last (CC-73).
      "pr-policy",
    ]);
    const view = await t.page(id);
    expect(view.state).toBe("content");
    expect(view.updating).toBe(false);
    expect(view.last_ok_at).toBe(new Date(t.clock.now).toISOString());
    const task = view.task as TaskPage;
    expect(task).toMatchObject({
      id: "CC-7",
      title: "Every click opens inside the app",
      state: "In Review",
      priority: "high",
      topics: { rows: ["swiftui", "core"], left_out: 0 },
      goal: "A click that opened the console opens a page in the app.",
      non_goals: "No writes to the board.\nNo web view.",
      quality_gate: "standard",
      branch: "task/CC-7-pages",
      owner: "agent",
      requested_by: "owner@example.com",
      plan_id: "P-1",
      plan_item: "pages",
      zones: { rows: [{ id: "core", mode: "write" }, { id: "app", mode: "read" }], left_out: 0 },
      // A grant is read only for a task In Progress.
      grant: { state: "none" },
      files: {
        rows: [
          { path: "app/Sources/Place.swift", status: "modified" },
          { path: "core/src/board/pages.ts", status: "added" },
        ],
        left_out: 0,
      },
      prs: {
        rows: [
          { number: 14, title: "CC-7: more", state: "draft" },
          { number: 12, title: "CC-7: the pages", state: "merged" },
        ],
        left_out: 0,
      },
    });
    // The criteria with the person's checks, and the hand-in note's evidence by criterion.
    expect(task.criteria.rows).toEqual([
      { text: "The link test lists every link.", evidence: "Met: LinkTests." },
      { text: "Each page has its states drawn.", checked_by: "owner@example.com", checked_at: t.at(-1_000) },
      { text: "Under 20 a minute.", evidence: "Met: the budget test." },
    ]);
    // The hand-in note rather than the last reply, by its headings.
    expect(task.note).toEqual({
      kind: "hand_in",
      at: t.at(-2_000),
      author: "agent",
      parts: [
        { part: "done", items: { rows: ["The pages.", "The link test."], left_out: 0 } },
        { part: "different", items: { rows: ["No web view."], left_out: 0 } },
        { part: "verification", items: { rows: ["bun test"], left_out: 0 } },
      ],
      // CC-51: and the note whole, which the console's "See the full note" opens.
      text: "## Done\n- The pages.",
    });
    // A board that sends no review packet: the page holds nothing of one (CC-51).
    expect(task.packet).toBeUndefined();
    // The history, newest first, worded as the console's drawer words it.
    expect(task.history).toEqual({
      rows: [
        { at: t.at(-3_000), head: "In Progress → In Review", note: "handed in", by: "agent" },
        { at: t.at(-4_000), head: "mutation · Edit", note: "core/src/board/pages.ts" },
        {
          at: t.at(-9_000),
          head: "Gate passed, grant issued",
          note: `expires ${t.at(8 * 3_600_000)} · zones: core`,
          by: "owner@example.com",
        },
      ],
      more: false,
    });
    // The log says how the read went, never what it brought.
    const lines = t.logged.filter((message) => message.startsWith("page "));
    expect(lines).toHaveLength(4);
    expect(lines[0]).toMatch(/^page pow\/cc-app task: ok, 4 of 4 reads, \d+ ms$/);
    expect(lines[1]).toMatch(/^page pow\/cc-app task \(related\): ok, \d+ ms$/);
    expect(lines[2]).toMatch(/^page pow\/cc-app task \(mentions\): ok, \d+ ms$/);
    // CC-73: and the board's repository, last, never what it is.
    expect(lines[3]).toMatch(/^page pow\/cc-app pr-policy \(links\): ok, \d+ ms$/);
    for (const message of t.logged) expect(message).not.toContain("Every click");
  });

  test("a task In Progress shows its grant as the reader read it, and a later read of the grant shows at once", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-2", title: "The core", state: "In Progress", updated_at: t.at(-1_000) }));
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-2" });
    await t.clock.advance(0);
    expect((await t.page(id)).task.grant).toEqual({ state: "unread" });
    t.facts.grants.set("CC-2", stubGrant(BOARD, { task_id: "CC-2", expires: t.at(3_600_000), zones: [{ id: "core", mode: "write" }] }));
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    expect((await t.page(id)).task.grant).toEqual({
      state: "granted",
      expires: t.at(3_600_000),
      zones: { rows: [{ id: "core", mode: "write" }], left_out: 0 },
    });
  });

  test("the last reply stands in for a hand-in note while the task is under way, and a note without headings is shown whole", async () => {
    const t = setup();
    t.facts.tasks.push(
      stubTask(BOARD, { id: "CC-3", title: "Under way", state: "In Progress" }),
      stubTask(BOARD, { id: "CC-4", title: "Not started", state: "Todo" }),
    );
    t.facts.notes.push(
      stubNote({ task_id: "CC-3", kind: "reply", body: "First line.\nSecond line.", at: t.at(-1_000), author: "agent" }),
      stubNote({ task_id: "CC-4", kind: "reply", body: "Not shown.", at: t.at(-1_000) }),
    );
    await t.pair();
    const under = await t.open({ kind: "task", id: "CC-3" });
    const todo = await t.open({ kind: "task", id: "CC-4" });
    await t.clock.advance(0);
    expect((await t.page(under)).task.note).toEqual({
      kind: "reply",
      at: t.at(-1_000),
      author: "agent",
      parts: [],
      text: "First line.\nSecond line.",
    });
    expect((await t.page(todo)).task.note).toBeUndefined();
  });

  test("one page of history, the newest 25, and whether there is more", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-5", title: "Busy", state: "In Progress" }));
    for (let i = 0; i < 40; i++) {
      t.facts.events.push(stubEvent({ task_id: "CC-5", t: t.at(-100_000 + i * 1_000), type: "mutation", tool: "Edit", path: `f${i}.ts` }));
    }
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-5" });
    await t.clock.advance(0);
    const history = (await t.page(id)).task.history;
    expect(history.rows).toHaveLength(PAGE_ROWS.history);
    expect(history.rows[0].note).toBe("f39.ts");
    expect(history.rows[24].note).toBe("f15.ts");
    expect(history.more).toBe(true);
  });

  test("a task of 5,000 files keeps what its pages show of the task and the files, never the board's whole answers", async () => {
    const t = setup();
    fullTask(t);
    const task = t.facts.tasks.find((candidate) => candidate.id === "CC-7")!;
    // A field no page shows, as long as the board's answer can carry.
    (task as Record<string, unknown>).spec = "A spec no page shows. ".repeat(10_000);
    for (let i = 0; i < 5_000; i++) {
      t.facts.files.push({ task_id: "CC-7", path: `core/src/generated/part-${String(i).padStart(4, "0")}-of-the-generated-code.ts`, status: "added", source: "diff", recorded_at: t.at(0) });
    }
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    const kept = () => {
      const pages = (t.pages as unknown as { pages: Map<string, { held?: unknown }> }).pages;
      return JSON.stringify(pages.get(id)?.held ?? null).length;
    };
    const first = await t.page(id);
    expect(first.task.files.rows).toHaveLength(PAGE_ROWS.files);
    expect(first.task.files.left_out).toBe(5_002 - PAGE_ROWS.files);
    // CC-73: every file shows, a page at a time, and what the page keeps to show again with its
    // parts is no more than what its pages show.
    const every: unknown[] = [];
    for (let from = 0; from < 5_002; from += PAGE_ROWS.files) {
      expect(await t.call("page.more", { page: id, part: "files", from })).toMatchObject({ result: { outcome: "shown" } });
      const files = (await t.page(id)).task.files;
      expect(files.from).toBe(from === 0 ? undefined : from);
      expect(files.rows.length + files.left_out).toBe(5_002);
      every.push(...files.rows);
    }
    expect(every).toHaveLength(5_002);
    expect(new Set(every.map((file) => (file as { path: string }).path)).size).toBe(5_002);
    expect(kept()).toBeLessThanOrEqual(JSON.stringify(first.task).length + JSON.stringify(every).length);
    await t.call("page.more", { page: id, part: "files", from: 0 });
    // A minute on, a read of its parts alone shows the same task and files with them.
    t.facts.prs.push(stubPr({ task_id: "CC-7", number: 16, title: "CC-7: the parts", state: "OPEN" }));
    await t.clock.advance(61_000);
    await t.page(id);
    await t.clock.advance(0);
    const later = await t.page(id);
    expect(later.task.prs.rows[0]).toMatchObject({ number: 16 });
    // CC-72: the pull request open is counted among the task's flags too.
    expect(later.task.open_prs).toBe((first.task.open_prs ?? 0) + 1);
    expect({ ...later.task, prs: first.task.prs, open_prs: first.task.open_prs }).toEqual(first.task);
    expect(kept()).toBeLessThanOrEqual(JSON.stringify(later.task).length + JSON.stringify(every).length);
  });
});

describe("the board's pages", () => {
  test("access requests: pending first, then the decided ones, each newest first, named by what the reader holds", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-2", title: "The core", state: "In Progress" }));
    t.facts.zones.push(stubZone({ zone_id: "core", name: "The core" }));
    t.facts.requests.push(
      stubRequest({ id: "REQ-1", task_id: "CC-2", zone_id: "core", reason: "Old.", state: "approved", decided_by: "owner@example.com", decided_at: t.at(-1_000), created_at: t.at(-9_000) }),
      stubRequest({ id: "REQ-2", task_id: "CC-2", zone_id: "core", reason: "It reads the board.", alternative: "Read less.", created_at: t.at(-5_000) }),
      stubRequest({ id: "REQ-3", task_id: "CC-9", zone_id: "brand", reason: "Newer.", mode: "read", created_at: t.at(-2_000) }),
      stubRequest({ id: "REQ-4", task_id: "CC-2", zone_id: "core", reason: "Denied.", state: "denied", decided_by: "owner@example.com", decided_at: t.at(-3_000), created_at: t.at(-8_000) }),
    );
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const id = await t.open({ kind: "requests" });
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(t.reads().filter((r) => r.path === `${PREFIX}access-requests`)).toHaveLength(1);
    expect(view.state).toBe("content");
    expect(view.requests.rows.map((row: any) => row.id)).toEqual(["REQ-3", "REQ-2", "REQ-1", "REQ-4"]);
    expect(view.requests.rows[1]).toEqual({
      id: "REQ-2",
      task_id: "CC-2",
      task_title: "The core",
      zone_id: "core",
      zone_name: "The core",
      mode: "write",
      reason: "It reads the board.",
      alternative: "Read less.",
      requested_by: "owner@example.com",
      state: "pending",
      created_at: t.at(-5_000),
      zone_owner: "owner@example.com",
    });
    expect(view.requests.rows[0].task_title).toBeUndefined();
    expect(view.requests.rows[2]).toMatchObject({ state: "approved", decided_by: "owner@example.com", decided_at: t.at(-1_000) });
  });

  test("zones: the map, each with its owner, its default policy and its paths", async () => {
    const t = setup();
    t.facts.zones.push(
      stubZone({ zone_id: "zone-10", name: "Ten", paths: ["a/**"], default_policy: "deny", risk: "high" }),
      stubZone({ zone_id: "zone-2", name: "Two", paths: ["b/**", "c.ts"], owner: "pat@example.com" }),
    );
    await t.pair();
    const id = await t.open({ kind: "zones" });
    await t.clock.advance(0);
    // Nothing is live before the reader reads the board's tasks (CC-34). The riskiest first (CC-72).
    const live = { open: 0, waiting: 0, owner_zones: 1, owner_waiting: 0, declared: { rows: [], left_out: 0 } };
    expect((await t.page(id)).zones).toEqual({
      rows: [
        {
          id: "zone-10",
          name: "Ten",
          risk: "high",
          owner: "owner@example.com",
          default_policy: "deny",
          paths: { rows: ["a/**"], left_out: 0 },
          resolution: "member",
          ...live,
        },
        {
          id: "zone-2",
          name: "Two",
          risk: "medium",
          owner: "pat@example.com",
          default_policy: "open",
          paths: { rows: ["b/**", "c.ts"], left_out: 0 },
          resolution: "stranger",
          ...live,
        },
      ],
      left_out: 0,
    });
  });

  test("plans: the active ones first, and a plan's phases, items and their tasks", async () => {
    const t = setup();
    t.facts.plans.push(
      stubPlan({ id: "P-2", title: "Closed", state: "closed", outcome: "achieved" }),
      stubPlan({ id: "P-1", title: "CC for Mac", current_phase: "Phase 2 · The pages" }),
    );
    t.facts.planViews.set("P-1", planView("P-1", "CC for Mac"));
    await t.pair();
    const plans = await t.open({ kind: "plans" });
    const plan = await t.open({ kind: "plan", id: "P-1" });
    await t.clock.advance(0);
    expect((await t.page(plans)).plans.rows.map((row: any) => [row.id, row.state, row.outcome])).toEqual([
      ["P-1", "active", undefined],
      ["P-2", "closed", "achieved"],
    ]);
    const view = (await t.page(plan)).plan as PlanPage;
    expect(view).toMatchObject({ id: "P-1", title: "CC for Mac", state: "active", goal: "All of CC in the menu bar.", current_phase: "phase-2" });
    expect(view.phases.rows.map((phase) => [phase.heading, phase.complete, phase.items.rows.map((item) => item.state)])).toEqual([
      ["Phase 1 · The reader", true, ["proved"]],
      ["Phase 2 · The pages", false, ["in_progress", "unfiled"]],
    ]);
    expect(view.phases.rows[1]!.items.rows[0]).toEqual({
      key: "pages",
      ref: "2.1",
      text: "Every click opens inside",
      state: "in_progress",
      why: "CC-7 is In Progress",
      tasks: { rows: [{ task_id: "CC-7", title: "Every click opens inside the app", state: "In Progress", current: true, unbound: false }], left_out: 0 },
    });
    expect(view.unplanned).toEqual({ rows: [{ task_id: "CC-9", title: "A fix", state: "Done" }], left_out: 0 });
  });
});

/** GET plans/<id> as the board answered it: recorded with its own planView (see recorded/README.md). */
const recorded = (name: "draft" | "active" | "closed") =>
  JSON.parse(readFileSync(join(import.meta.dir, "recorded", `plan-${name}.json`), "utf8")) as { plan: Record<string, any>; revisions: unknown[] };

describe("a plan's page, complete (CC-30)", () => {
  test("a draft: its work not yet confirmed by a person, its exit criteria unchecked, and its revisions newest first", () => {
    const page = planPageFrom(recorded("draft"), "P-7")!;
    expect(page).toMatchObject({ id: "P-7", state: "draft", rev: 2, stage_gate: "advise", current_phase: "f1" });
    expect(page.summary).toBeUndefined();
    expect(page.not_yet).toEqual({ rows: ["Writing to a plan from the app", "Plans on more than one board at once"], left_out: 0 });
    const [first, second] = page.phases.rows;
    // CC-39: each with the hash of its whole text, which names it when a person checks it.
    expect(first!.exit).toEqual({
      rows: [
        { text: "The owner read the plan page on the Mac", hash: "d6b31981cfde84929db7a773f1f1c847" },
        { text: "VoiceOver reads every row", hash: "44497b6922dcef0ebd107ec52b9d4286" },
      ],
      left_out: 0,
    });
    expect(first!.not_yet).toEqual({ rows: ["Exit criteria checked from the app"], left_out: 0 });
    expect(second!.exit).toEqual({ rows: [], left_out: 0 });
    // The import put the work on its items: nobody confirmed it there yet.
    expect(first!.items.rows.map((item) => [item.state, item.tasks.rows.map((task) => [task.task_id, task.current, task.unbound])])).toEqual([
      ["in_progress", [["CC-30", false, true]]],
      ["stale", [["CC-21", false, true]]],
    ]);
    expect(first!.items.rows[1]!.why).toBe("CC-21 put on this item without a person's confirmation; confirm it, or file the difference once the plan is active.");
    expect(page.holds).toEqual({ rows: [], left_out: 0 });
    expect(page.proposals).toEqual({ rows: [], left_out: 0 });
    expect(page.decided).toEqual({ rows: [], left_out: 0 });
    expect(page.revisions.rows.map((revision) => [revision.rev, revision.author, revision.note, revision.impact.rows.length])).toEqual([
      [2, "machine:mac-mini", "A closed plan's outcome is its own item.", 0],
      [1, "machine:mac-mini", undefined, 0],
    ]);
  });

  test("an active plan: who checked each exit criterion and when, the holds, the proposals open and decided, and what each revision did", () => {
    const page = planPageFrom(recorded("active"), "P-1")!;
    expect(page).toMatchObject({ id: "P-1", state: "active", rev: 3, stage_gate: "enforce", current_phase: "f2", owner: "owner@example.com" });
    expect(page.counts).toMatchObject({ holds: 1, proposals: 2, items: 5 });
    expect(page.not_yet.rows).toEqual(["Windows and Linux", "AI code review"]);
    const [reader, studio] = page.phases.rows;
    expect(reader).toMatchObject({ heading: "Phase 1 — The reader", complete: true });
    expect(studio!.exit.rows).toEqual([
      {
        text: "Every page is drawn light and dark, at both sizes",
        checked_by: "owner@example.com",
        checked_at: "2026-12-21T11:00:00.000Z",
        hash: "90d07cc7334749e6e829cdfb9684076b",
      },
      { text: "VoiceOver reads every row of every page", hash: "207438e12ed2bc5603321594840e253d" },
      { text: "The owner opened each page from the menu", hash: "8a4302195bb14078739fdc3dd4b0b161" },
    ]);
    expect(studio!.not_yet.rows).toEqual(["Deciding from the app", "A queue of tasks to start"]);
    // A canceled task stands for no item: the console lists none, and neither does the page.
    const item = studio!.items.rows.find((row) => row.key === "5")!;
    expect(item.tasks).toEqual({ rows: [{ task_id: "CC-30", title: "The plan page, complete", state: "In Review", current: true, unbound: false }], left_out: 0 });
    expect(studio!.items.rows.find((row) => row.key === "4")!.tasks.rows).toEqual([
      { task_id: "CC-21", title: "Every click opens inside the app", state: "Done", current: false, unbound: false },
    ]);
    expect(page.holds.rows).toEqual([
      {
        task_id: "CC-7",
        title: "Notifications for a new request",
        state: "Todo",
        hold: 'P-1 r3 removed item 6 ("Notifications for a new request") — notifications wait for the decisions',
      },
    ]);
    expect(page.proposals.rows).toEqual([
      { n: 5, kind: "beyond", task_id: "CC-30", item_ref: "P-1#5", text: "- An item's tasks say which a person has not confirmed.", author: "owner@example.com" },
      {
        n: 4,
        kind: "different",
        task_id: "CC-30",
        item_ref: "P-1#5",
        text: "- Revisions show under the plan, not in a tab of their own.\n- Decided proposals list ten, as the console does.",
        author: "owner@example.com",
      },
    ]);
    expect(page.decided.rows).toEqual([
      { n: 3, state: "accepted", decided_by: "owner@example.com", rev: 2 },
      { n: 2, state: "rejected", decided_by: "owner@example.com", reason: "The zones have a page of their own." },
      { n: 1, state: "accepted", decided_by: "owner@example.com", reason: "Kept as one: the window and its pages ship together." },
    ]);
    expect(page.revisions.rows).toEqual([
      {
        rev: 3,
        author: "owner@example.com",
        at: "2026-12-22T16:00:00.000Z",
        note: "Notifications wait for the decisions.",
        impact: { rows: [{ task_id: "CC-7", consequence: "defer", why: "removed" }], left_out: 0 },
      },
      {
        rev: 2,
        author: "owner@example.com",
        at: "2026-12-20T12:00:00.000Z",
        note: "From proposal #3 (CC-21): Back goes back to the page under it.",
        impact: { rows: [{ task_id: "CC-21", consequence: "stale", why: "changed" }], left_out: 0 },
      },
      { rev: 1, author: "owner@example.com", at: "2026-12-01T09:00:00.000Z", impact: { rows: [], left_out: 0 } },
    ]);
  });

  test("a closed plan: how it ended and its summary, its line breaks kept, and no phase where the work is", () => {
    const page = planPageFrom(recorded("closed"), "P-2")!;
    expect(page).toMatchObject({ id: "P-2", state: "closed", outcome: "achieved", rev: 1, stage_gate: "advise" });
    expect(page.current_phase).toBeUndefined();
    expect(page.summary).toBe("Shipped to the first two boards.\nThe grant's renewal moved to P-3.");
    expect(page.phases.rows[0]!.exit.rows).toEqual([
      {
        text: "A task without four answers cannot start",
        checked_by: "owner@example.com",
        checked_at: "2026-11-29T15:00:00.000Z",
        hash: "fdf2e0af11ae6a7abf3c038fd738f99d",
      },
    ]);
    expect(page.phases.rows[0]!.items.rows.map((item) => [item.state, item.why])).toEqual([
      ["proved", "CC-2 closed through the gate; #2 merged, verified by GitHub."],
      ["declared", "CC-3's merge is claimed, not verified by GitHub"],
    ]);
    expect(page.not_yet).toEqual({ rows: [], left_out: 0 });
    expect(page.revisions.rows.map((revision) => revision.rev)).toEqual([1]);
  });

  test("a summary is a closed plan's, and a check is a person and a time together", () => {
    const answer = recorded("active");
    answer.plan.summary = "Written before the close.";
    answer.plan.phases[1].exit[1] = { text: "VoiceOver reads every row of every page", hash: "h", checked_by: null, checked_at: "2026-12-21T11:00:00.000Z" };
    answer.plan.stage_gate = "something new";
    const page = planPageFrom(answer, "P-1")!;
    expect(page.summary).toBeUndefined();
    expect(page.phases.rows[1]!.exit.rows[1]).toEqual({ text: "VoiceOver reads every row of every page" });
    expect(page.stage_gate).toBe("advise");
  });

  test("each part is cut to the page's limits: the exit criteria and the not-yet of the whole plan in its phases' order, each phase saying what it left out", () => {
    const answer = recorded("active");
    const phase = (key: string, exits: number, notYet: number) => ({
      key,
      heading: `Phase ${key}`,
      complete: false,
      items: [],
      exit: Array.from({ length: exits }, (_, i) => ({ text: `${key} exit ${i}`, hash: `${i}`, checked_by: null, checked_at: null })),
      not_yet: Array.from({ length: notYet }, (_, i) => `${key} later ${i}`),
    });
    answer.plan.phases = [phase("a", PLAN_PAGE_ROWS.exit - 2, 5), phase("b", 5, PLAN_PAGE_ROWS.phase_not_yet), phase("c", 1, 1)];
    answer.plan.not_yet = Array.from({ length: PLAN_PAGE_ROWS.not_yet + 4 }, (_, i) => `later ${i}`);
    answer.plan.holds = Array.from({ length: PLAN_PAGE_ROWS.holds + 3 }, (_, i) => ({ task_id: `CC-${i}`, title: "Held", state: "Todo", hold: `why ${i}` }));
    answer.plan.proposals = Array.from({ length: 30 }, (_, i) => ({
      plan_id: "P-1",
      n: i + 1,
      task_id: null,
      item_key: "404",
      kind: "note",
      text: "€".repeat(PLAN_PAGE_TEXT.line + 10),
      author: "agent",
      at: "2026-12-23T10:00:00.000Z",
      state: i % 2 === 0 ? "open" : "rejected",
      decided_by: i % 2 === 0 ? null : "owner@example.com",
      decided_at: null,
      reason: i % 2 === 0 ? null : "No.",
      rev: null,
    }));
    answer.revisions = Array.from({ length: PLAN_PAGE_ROWS.revisions + 2 }, (_, i) => ({
      rev: i + 1,
      author: "owner@example.com",
      at: "2026-12-01T09:00:00.000Z",
      note: null,
      impact: Array.from({ length: PLAN_PAGE_ROWS.impact + 1 }, (_, k) => ({ task_id: `CC-${10 - k}`, why: "changed", default: "rebind", chosen: k === 0 ? "nonsense" : undefined })),
    }));
    const page = planPageFrom(answer, "P-1")!;
    expect(page.phases.rows.map((row) => [row.exit.rows.length, row.exit.left_out])).toEqual([
      [PLAN_PAGE_ROWS.exit - 2, 0],
      [2, 3],
      [0, 1],
    ]);
    expect(page.phases.rows.map((row) => [row.not_yet.rows.length, row.not_yet.left_out])).toEqual([
      [5, 0],
      [PLAN_PAGE_ROWS.phase_not_yet - 5, 5],
      [0, 1],
    ]);
    expect(page.not_yet).toMatchObject({ left_out: 4 });
    expect(page.not_yet.rows).toHaveLength(PLAN_PAGE_ROWS.not_yet);
    expect(page.holds.left_out).toBe(3);
    // Fifteen open and fifteen decided, each list newest first; an item the plan has not is named by none.
    expect(page.proposals.rows.map((row) => row.n)).toEqual([29, 27, 25, 23, 21, 19, 17, 15, 13, 11]);
    expect(page.proposals.left_out).toBe(5);
    expect(page.proposals.rows[0]!.item_ref).toBeUndefined();
    expect(page.proposals.rows[0]!.text).toHaveLength(PLAN_PAGE_TEXT.line);
    expect(page.decided.rows.map((row) => row.n)).toEqual([30, 28, 26, 24, 22, 20, 18, 16, 14, 12]);
    expect(page.revisions.rows.map((row) => row.rev)).toEqual([10, 9, 8, 7, 6, 5, 4, 3]);
    expect(page.revisions.left_out).toBe(2);
    // A consequence this app does not know is left out; the rest are by task.
    expect(page.revisions.rows[0]!.impact).toEqual({
      rows: ["CC-7", "CC-8", "CC-9"].map((task_id) => ({ task_id, consequence: "rebind", why: "changed" })),
      left_out: 0,
    });
  });

  test("the page reads the recorded answer through the core, and shows it whole", async () => {
    const t = setup();
    const answer = recorded("active");
    t.facts.plans.push(stubPlan({ id: "P-1", title: "CC for Mac" }));
    t.facts.planViews.set("P-1", answer.plan);
    t.facts.planRevisions.set("P-1", answer.revisions);
    await t.pair();
    const plan = await t.open({ kind: "plan", id: "P-1" });
    await t.clock.advance(0);
    const view = await t.page(plan);
    expect(view.state).toBe("content");
    expect(view.plan).toEqual(planPageFrom(answer, "P-1"));
    expect(t.reads().map((r) => r.path.slice(PREFIX.length))).toContain("plans/P-1");
  });

  test("the largest plan page this core can build, every part full and every text at its length in three-byte characters, stays under 512 KiB", () => {
    const wide = (max: number) => "€".repeat(max);
    const at = "2026-12-11T18:00:00.123Z";
    const many = <T>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
    const counts = Object.fromEntries(PLAN_COUNTS.map((key) => [key, Number.MAX_SAFE_INTEGER]));
    const card = () => ({ task_id: wide(50), title: wide(PAGE_TEXT.title + 5), state: wide(PAGE_TEXT.name + 5), current: false, unbound: true, hold: wide(PLAN_PAGE_TEXT.line + 5) });
    const big = Number.MAX_SAFE_INTEGER;
    const plan = {
      id: "P-1",
      title: wide(PAGE_TEXT.title + 5),
      state: "closed",
      outcome: "abandoned",
      rev: big,
      stage_gate: "enforce",
      goal: wide(PAGE_TEXT.long + 5),
      owner: wide(PAGE_TEXT.person + 5),
      current_phase: wide(PAGE_TEXT.title + 5),
      summary: wide(PLAN_PAGE_TEXT.summary + 5),
      counts,
      not_yet: many(PLAN_PAGE_ROWS.not_yet + 1, () => wide(PLAN_PAGE_TEXT.line + 5)),
      // A page's most phases, sharing its most items (CC-72: a page holds no more of either), and one more on the next page.
      phases: many(PAGE_ROWS.phases + 1, () => ({
        key: wide(50),
        heading: wide(PAGE_TEXT.title + 5),
        goal: wide(PAGE_TEXT.long + 5),
        complete: false,
        items: many(PAGE_ROWS.items / PAGE_ROWS.phases, () => ({ key: wide(50), ref: wide(50), text: wide(PAGE_TEXT.title + 5), state: "in_review", why: wide(PAGE_TEXT.line + 5), tasks: many(PAGE_ROWS.item_tasks + 1, card) })),
        exit: many(PLAN_PAGE_ROWS.exit + 1, () => ({ text: wide(PLAN_PAGE_TEXT.line + 5), hash: "0123456789abcdef0123456789abcdef", checked_by: wide(PAGE_TEXT.person + 5), checked_at: at })),
        not_yet: many(PLAN_PAGE_ROWS.phase_not_yet + 1, () => wide(PLAN_PAGE_TEXT.line + 5)),
      })),
      unplanned: many(PAGE_ROWS.unplanned + 1, card),
      holds: many(PLAN_PAGE_ROWS.holds + 1, card),
      proposals: many(PLAN_PAGE_ROWS.proposals + PLAN_PAGE_ROWS.decided + 2, (i) => ({
        n: big - i,
        task_id: wide(50),
        item_key: "k",
        kind: "different",
        text: wide(PLAN_PAGE_TEXT.line + 5),
        author: wide(PAGE_TEXT.person + 5),
        state: i % 2 === 0 ? "open" : "rejected",
        decided_by: wide(PAGE_TEXT.person + 5),
        reason: wide(PLAN_PAGE_TEXT.line + 5),
        rev: big,
      })),
    };
    // Every item's key is the same: each proposal's item is one the plan has.
    plan.phases[0]!.items[0]!.key = "k";
    const revisions = many(PLAN_PAGE_ROWS.revisions + 1, (i) => ({
      rev: big - i,
      author: wide(PAGE_TEXT.person + 5),
      at,
      note: wide(PLAN_PAGE_TEXT.line + 5),
      impact: many(PLAN_PAGE_ROWS.impact + 1, () => ({ task_id: wide(50), why: "removed", default: "follow_up", chosen: "follow_up", move_to: wide(50), follow_up: wide(50) })),
    }));
    const page = planPageFrom({ plan, revisions }, "P-1")!;
    expect([page.phases.rows.length, page.phases.left_out, page.phases.rows.flatMap((phase) => phase.items.rows).length]).toEqual([
      PAGE_ROWS.phases,
      1,
      PAGE_ROWS.items,
    ]);
    expect(page.item_pages).toEqual({ at: 0, of: 2, from: 0, items: PAGE_ROWS.items + PAGE_ROWS.items / PAGE_ROWS.phases });
    expect(page.proposals.rows.every((row) => row.item_ref !== undefined)).toBe(true);
    for (const list of [page.not_yet, page.holds, page.proposals, page.decided, page.revisions, page.revisions.rows[0]!.impact]) {
      expect(list.left_out).toBeGreaterThan(0);
    }
    const view = {
      page: "page-999999999999999",
      board: `${"a".repeat(63)}/${"b".repeat(63)}`,
      place: { kind: "plan", id: "P-1" },
      state: "unreachable",
      updating: true,
      message: wide(500),
      last_ok_at: at,
      plan: page,
    };
    const answer = { id: Number.MAX_SAFE_INTEGER, result: { page: view.page, revision: "0123456789abcdef", view } };
    expect(problems(MESSAGE_TYPES["page.view.result"]!, answer)).toEqual([]);
    const bytes = new TextEncoder().encode(JSON.stringify(answer)).length;
    expect(bytes).toBeLessThan(PAGE_MAX_BYTES);
    // PROTOCOL.md states this figure; it moves only when the caps do.
    expect(bytes).toBe(LARGEST_PLAN_PAGE_BYTES);
  });

  test("page.view's plan fixture is the page the core builds of the recorded active plan, and its revision is its view's", () => {
    const fixture = JSON.parse(readFileSync(join(import.meta.dir, "..", "..", "protocol", "fixtures", "page.view", "plan.result.json"), "utf8"));
    expect(problems(MESSAGE_TYPES["page.view.result"]!, fixture)).toEqual([]);
    expect(fixture.result.view.plan).toEqual(JSON.parse(JSON.stringify(planPageFrom(recorded("active"), "P-1"))));
    const revision = createHash("sha256").update(JSON.stringify(fixture.result.view)).digest("hex").slice(0, 16);
    expect(fixture.result.revision).toBe(revision);
  });
});

describe("a page's states", () => {
  test("not found: a task or a plan the board has not, after one read", async () => {
    const t = setup();
    await t.pair();
    const task = await t.open({ kind: "task", id: "CC-404" });
    const plan = await t.open({ kind: "plan", id: "P-404" });
    await t.clock.advance(0);
    // When the read that found nothing ended: the page says when it looked.
    const looked = new Date(t.clock.now).toISOString();
    expect(await t.page(task)).toMatchObject({ state: "not_found", last_ok_at: looked });
    expect((await t.page(task)).task).toBeUndefined();
    expect(await t.page(plan)).toMatchObject({ state: "not_found", last_ok_at: looked });
    expect(t.reads().map((r) => r.path.slice(PREFIX.length)).sort()).toEqual(["plans/P-404", "tasks/CC-404"]);
  });

  test("not found: any page of a board that is not at its address any more, with the board's words", async () => {
    const t = setup();
    await t.pair();
    t.stub.next(`${PREFIX}zones`, { status: 404, body: { error: "No such board." } });
    const zones = await t.open({ kind: "zones" });
    await t.clock.advance(0);
    expect(await t.page(zones)).toMatchObject({ state: "not_found", message: `${BOARD}: No such board.`, last_ok_at: new Date(t.clock.now).toISOString() });
    expect((await t.page(zones)).zones).toBeUndefined();
  });

  test("unreachable, with what the last good read found and when", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    const good = await t.page(id);
    expect(good.state).toBe("content");
    // The task changes; the reader's next read sees it, and the page's read meets no answer.
    t.facts.tasks.find((task) => task.id === "CC-7")!.updated_at = t.at(0);
    for (let i = 0; i < 3; i++) t.stub.next(`${PREFIX}tasks/CC-7`, { status: 503, body: { error: "down" } });
    await t.clock.advance(MINUTE + 2_000);
    const down = await t.page(id);
    expect(down).toMatchObject({ state: "unreachable", last_ok_at: good.last_ok_at });
    expect(down.message).toContain("503");
    expect(down.task).toEqual(good.task);
    // The next read of the board that works reads the page again.
    await t.clock.advance(MINUTE);
    expect(await t.page(id)).toMatchObject({ state: "content" });
  });

  test("not paired any more: the board refused the key, or boards.set dropped it", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    t.stub.next(`${PREFIX}tasks/CC-7`, { status: 401, body: { error: "That session is not valid any more. Sign in again." } });
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    expect(await t.page(id)).toMatchObject({ state: "not_paired" });
    // Paired again with a key the board takes: read again.
    const fresh = "ccm_fresh0123456789abcdef";
    t.keys[BOARD] = fresh;
    await t.pair(fresh);
    await t.clock.advance(0);
    expect(await t.page(id)).toMatchObject({ state: "content" });
    // The board dropped: the page says so, and keeps none of what it read.
    await t.call("boards.set", { boards: [] });
    const dropped = await t.page(id);
    expect(dropped.state).toBe("not_paired");
    expect(dropped.task).toBeUndefined();
  });

  test("refused: an answer this app cannot read, or a protocol the board no longer speaks", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    t.stub.next(`${PREFIX}zones`, { body: { zones: "not a list" } });
    t.stub.next(`${PREFIX}plans`, { status: 426, body: { error: "upgrade" } });
    const zones = await t.open({ kind: "zones" });
    const plans = await t.open({ kind: "plans" });
    await t.clock.advance(0);
    expect(await t.page(zones)).toMatchObject({ state: "refused", message: "pow/cc-app answered in a shape this app cannot read." });
    expect(await t.page(plans)).toMatchObject({ state: "refused" });
  });

  test("updating while a read is under way, and the revision follows what the page shows", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    const release = t.hold(`${PREFIX}tasks/CC-7/files`);
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    const loading = await t.page(id);
    expect(loading).toMatchObject({ state: "loading", updating: true });
    await release();
    const done = await t.page(id);
    expect(done).toMatchObject({ state: "content", updating: false });
    expect(done.revision).not.toBe(loading.revision);
    expect(await t.call("page.view", { page: id, revision: done.revision })).toMatchObject({
      result: { page: id, revision: done.revision, unchanged: true },
    });
  });
});

describe("when a page reads", () => {
  test("once when it opens, and again only when the reader's reads show its thing changed", async () => {
    const t = setup();
    fullTask(t);
    t.facts.zones.push(stubZone({ zone_id: "core", name: "The core" }));
    t.facts.requests.push(stubRequest({ id: "REQ-1", task_id: "CC-7", zone_id: "core", reason: "Why." }));
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.call("reader.follow", { follow: true });
    const task = await t.open({ kind: "task", id: "CC-7" });
    const other = await t.open({ kind: "task", id: "CC-8" });
    const requests = await t.open({ kind: "requests" });
    const zones = await t.open({ kind: "zones" });
    const count = (path: string) => t.reads().filter((r) => r.path === `${PREFIX}${path}`).length;
    /** The page reads of a kind, by the lines they log: the reader reads the same lists. */
    const pageReads = (kind: string) => t.logged.filter((message) => message.startsWith(`page ${BOARD} ${kind}:`)).length;
    for (let minute = 0; minute < 10; minute++) {
      if (minute === 3) {
        t.facts.tasks.find((candidate) => candidate.id === "CC-7")!.updated_at = t.at(0);
      }
      if (minute === 5) t.facts.requests.push(stubRequest({ id: "REQ-2", task_id: "CC-8", zone_id: "core", reason: "More." }));
      if (minute === 7) t.facts.zones.push(stubZone({ zone_id: "app", name: "The app" }));
      await t.clock.advance(MINUTE);
    }
    expect(count("tasks/CC-7")).toBe(2);
    expect(count("tasks/CC-7/dossier")).toBe(2);
    expect(count("tasks/CC-8")).toBe(1);
    // The pending list the reader reads changed once: the page reads every request again then.
    expect(count("access-requests")).toBe(2);
    expect(pageReads("requests")).toBe(2);
    // The reader reads zones every 5 minutes: the change shows at its read after minute 7.
    expect(pageReads("zones")).toBe(2);
    expect(pageReads("task")).toBe(3);
    expect((await t.page(requests)).requests.rows).toHaveLength(2);
    expect((await t.page(zones)).zones.rows).toHaveLength(2);
    for (const id of [task, other]) expect((await t.page(id)).state).toBe("content");
  });

  test("the task's page on screen shows its history, its note, its checks and its pull requests within a minute, which move no updated_at", async () => {
    const t = setup();
    fullTask(t);
    // Under way, with no hand-in yet: the page shows the agent's last reply.
    t.facts.tasks.find((task) => task.id === "CC-7")!.state = "In Progress";
    t.facts.notes.splice(0, t.facts.notes.length, ...t.facts.notes.filter((note) => note.kind === "reply"));
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const id = await t.open({ kind: "task", id: "CC-7" });
    // Another task's page, open under it and not read by the app: its parts are not read again.
    const under = await t.open({ kind: "task", id: "CC-8" });
    await t.clock.advance(0);
    const first = await t.page(id);
    expect(first.state).toBe("content");
    // The agent works, and the reviewer checks: none of it moves the task's updated_at.
    t.facts.events.push(stubEvent({ task_id: "CC-7", t: t.at(1_000), type: "mutation", tool: "Write", path: "core/src/board/new.ts" }));
    t.facts.notes.push(stubNote({ task_id: "CC-7", kind: "reply", body: "Done with the reader.", at: t.at(2_000), author: "agent" }));
    t.facts.checks.push({ task_id: "CC-7", idx: 0, checked_by: "owner@example.com", checked_at: t.at(3_000), text_hash: "h" });
    t.facts.prs.push(stubPr({ task_id: "CC-7", number: 16, title: "CC-7: the parts", state: "OPEN" }));
    // The app reads the page on screen every two seconds.
    let shown = -1;
    for (let second = 0; second <= 90; second += 2) {
      const view = await t.page(id);
      if (shown < 0 && view.task.prs.rows.some((pr: { number: number }) => pr.number === 16)) shown = second;
      await t.clock.advance(2_000);
    }
    expect(shown).toBeGreaterThan(0);
    expect(shown).toBeLessThanOrEqual(62);
    const later = await t.page(id);
    expect(first.task.note).toMatchObject({ kind: "reply", text: "Working on it." });
    expect(later.task.note).toMatchObject({ kind: "reply", text: "Done with the reader." });
    expect(later.task.history.rows[0]).toMatchObject({ head: "mutation · Write" });
    expect(later.task.history.rows).toHaveLength(first.task.history.rows.length + 1);
    expect(later.task.criteria.rows[0].checked_by).toBe("owner@example.com");
    expect(first.task.criteria.rows[0].checked_by).toBeUndefined();
    // Two reads a minute, the dossier and the history, and nothing else of the task.
    const count = (path: string) => t.reads().filter((r) => r.path === `${PREFIX}${path}`).length;
    expect(count("tasks/CC-7")).toBe(1);
    expect(count("tasks/CC-7/files")).toBe(1);
    expect(count("tasks/CC-7/dossier")).toBe(2);
    expect(count(`tasks/CC-7/events?limit=25&order=newest`)).toBe(2);
    expect(count("tasks/CC-8/dossier")).toBe(1);
    expect(t.logged.filter((line) => line.startsWith(`page ${BOARD} task (its parts): ok, 2 of 2 reads`))).toHaveLength(1);
    expect((await t.page(under)).state).toBe("content");
  });

  test("a page opened twice is one page, read once, until both let go of it", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    const first = await t.open({ kind: "task", id: "CC-7" });
    const second = await t.open({ kind: "task", id: "CC-7" });
    expect(second).toBe(first);
    await t.clock.advance(0);
    // Its four reads, its mentions (CC-42), its related tasks once (CC-35), and the board's
    // repository its pull requests link to (CC-73).
    expect(t.reads()).toHaveLength(7);
    expect(await t.call("page.close", { page: first })).toMatchObject({ result: { page: first, closed: true } });
    expect((await t.page(first)).state).toBe("content");
    expect(await t.call("page.close", { page: first })).toMatchObject({ result: { closed: true } });
    expect(await t.call("page.view", { page: first })).toMatchObject({ error: { code: "unknown_page" } });
    expect(await t.call("page.close", { page: first })).toMatchObject({ result: { closed: false } });
  });

  test("closing a page aborts its read, and nothing of it is read later", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    const release = t.hold(`${PREFIX}tasks/CC-7/dossier`);
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    expect(t.reads()).toHaveLength(2);
    await t.call("page.close", { page: id });
    await release();
    await t.clock.advance(30 * MINUTE);
    expect(t.reads()).toHaveLength(2);
    expect(t.clock.sleeping).toBe(0);
    expect(t.logged.filter((message) => message.startsWith("page "))).toEqual([]);
  });

  test("a window that closes closes every page, and stdin's end stops their reads", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    await t.call("reader.visible", { visible: false });
    expect(await t.call("page.view", { page: id })).toMatchObject({ error: { code: "unknown_page" } });
    const before = t.reads().length;
    const again = await t.open({ kind: "task", id: "CC-8" });
    const release = t.hold(`${PREFIX}tasks/CC-8/dossier`);
    await t.clock.advance(0);
    t.core.abortAll();
    await release();
    await t.clock.advance(30 * MINUTE);
    expect(t.reads().length).toBe(before + 2);
    expect(again).not.toBe(id);
  });

  test("the pages opened last are read first, and a page closed before its turn is never read", async () => {
    const t = setup();
    for (let i = 1; i <= 6; i++) t.facts.tasks.push(stubTask(BOARD, { id: `CC-${i}`, title: `Task ${i}`, state: "Todo" }));
    await t.pair();
    // The board has had as many requests this minute as the reader's limit: no page reads until they age.
    for (let i = 0; i < READER.perMinute; i++) await t.call("board.check", { board: BOARD });
    const pages: string[] = [];
    for (let i = 1; i <= 5; i++) pages.push(await t.open({ kind: "task", id: `CC-${i}` }));
    await t.call("page.close", { page: pages[1]! });
    await t.clock.advance(10 * MINUTE);
    const firsts = t.reads().filter((r) => /tasks\/CC-\d+$/.test(r.path)).map((r) => r.path.slice(PREFIX.length));
    expect(firsts).toEqual(["tasks/CC-5", "tasks/CC-4", "tasks/CC-3", "tasks/CC-1"]);
    // Each in one go: its four reads before the next page's first. Their related tasks (CC-35),
    // then their mentions (CC-42), once none is owed a read, the page opened last first.
    expect(t.reads().map((r) => r.path.slice(PREFIX.length).split("/")[1])).toEqual([
      ...Array(READER.perMinute).fill(undefined),
      ...["CC-5", "CC-4", "CC-3", "CC-1"].flatMap((id) => [id, id, id, id]),
      ...Array(4).fill(undefined),
      ...["CC-5", "CC-4", "CC-3", "CC-1"],
    ]);
  });

  test("the core holds 16 pages at most: opening one more closes the one opened longest ago", async () => {
    const t = setup();
    for (let i = 1; i <= PAGES.open + 1; i++) t.facts.tasks.push(stubTask(BOARD, { id: `CC-${i}`, title: `Task ${i}`, state: "Todo" }));
    await t.pair();
    const pages: string[] = [];
    for (let i = 1; i <= PAGES.open + 1; i++) pages.push(await t.open({ kind: "task", id: `CC-${i}` }));
    expect(await t.call("page.view", { page: pages[0]! })).toMatchObject({ error: { code: "unknown_page" } });
    expect((await t.page(pages[1]!)).place).toEqual({ kind: "task", id: "CC-2" });
  });

  test("page.open refuses a board the core holds no key for, and an id it cannot put in a path", async () => {
    const t = setup();
    await t.pair();
    expect(await t.call("page.open", { board: "pow/other", place: { kind: "zones" } })).toMatchObject({ error: { code: "unknown_board" } });
    expect(await t.call("page.open", { board: BOARD, place: { kind: "task", id: "../mcp" } })).toMatchObject({ error: { code: "invalid_params" } });
    expect(await t.call("page.open", { board: BOARD, place: { kind: "task", id: "ccm_abcdef0123456789" } })).toMatchObject({
      error: { code: "invalid_params" },
    });
    expect(await t.call("page.open", { board: BOARD, place: { kind: "task" } })).toMatchObject({ error: { code: "invalid_params" } });
    expect(await t.call("page.view", { page: "page-99" })).toMatchObject({ error: { code: "unknown_page" } });
    expect(t.reads()).toEqual([]);
  });
});

describe("a new key", () => {
  const FRESH = "ccm_fresh0123456789abcdef";
  const refused = { status: 401, body: { error: "That session is not valid any more. Sign in again." } };
  const pageReads = (t: Setup) => t.reads().filter((request) => request.path.startsWith(`${PREFIX}tasks/CC-7`)).length;

  test("a page opened while the board refused the key is read as soon as boards.set brings one it takes", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    t.stub.next(`${PREFIX}mode`, refused);
    await t.call("board.check", { board: BOARD });
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    expect(await t.page(id)).toMatchObject({ state: "not_paired" });
    expect(pageReads(t)).toBe(0);
    t.keys[BOARD] = FRESH;
    await t.pair(FRESH);
    await t.clock.advance(0);
    expect(await t.page(id)).toMatchObject({ state: "content", task: { id: "CC-7" } });
    // Its four reads and its mentions (CC-42).
    expect(pageReads(t)).toBe(5);
  });

  test("a page that showed what it read when the key was refused is read again with the new key, not left as it was", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    expect((await t.page(id)).task.files.rows).toHaveLength(2);
    // The board stops taking the key: the reader's next read meets the 401.
    t.keys[BOARD] = FRESH;
    await t.clock.advance(MINUTE + 1_000);
    expect(t.client.blocked(BOARD)).toEqual({ kind: "not_paired" });
    expect(await t.page(id)).toMatchObject({ state: "not_paired" });
    // Meanwhile a file is recorded; then the board is paired again.
    t.facts.files.push({ task_id: "CC-7", path: "core/src/new.ts", status: "added", source: "diff", recorded_at: t.at(0) });
    await t.pair(FRESH);
    await t.clock.advance(0);
    const again = await t.page(id);
    expect(again.state).toBe("content");
    expect(again.task.files.rows).toHaveLength(3);
    // Each read its four, then its mentions (CC-42).
    expect(pageReads(t)).toBe(10);
  });

  test("a key that changes while a page waits for room between its reads: the rest go with the new key, and the board stays paired", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    // Eighteen requests this minute: the page's first read is the nineteenth, and the rest wait.
    for (let i = 0; i < READER.perMinute - 1; i++) await t.call("board.check", { board: BOARD });
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    expect(pageReads(t)).toBe(1);
    // Paired again: the board takes only the new key from now on.
    t.keys[BOARD] = FRESH;
    await t.pair(FRESH);
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(5 * MINUTE);
    expect(t.client.blocked(BOARD)).toBeNull();
    expect(await t.page(id)).toMatchObject({ state: "content" });
    expect((await t.call("board.view", { board: BOARD })).result.view.status).toBe("ok");
    // Nothing went with the old key once the new one came: the board refused no read.
    expect(t.logged.filter((message) => message.includes("not_paired"))).toEqual([]);
    expect(t.reads().filter((request) => request.path === `${PREFIX}tasks`).length).toBeGreaterThan(3);
  });

  test("a read under way when the key changes stops, and the page is read again with the new key", async () => {
    const t = setup();
    fullTask(t);
    await t.pair();
    const release = t.hold(`${PREFIX}tasks/CC-7`);
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    t.keys[BOARD] = FRESH;
    await t.pair(FRESH);
    await release();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(5 * MINUTE);
    expect(t.client.blocked(BOARD)).toBeNull();
    expect(await t.page(id)).toMatchObject({ state: "content" });
    expect(t.logged.filter((message) => message.includes("not_paired"))).toEqual([]);
  });

  test("a page owed a read the moment its board's line of reads ends is read all the same", async () => {
    // A page opened in any turn after the line's last read, before its line is gone.
    for (let turns = 0; turns < 8; turns++) {
      const t = setup();
      fullTask(t);
      await t.pair();
      const log = t.runtime.log;
      let opened: Promise<string> | null = null;
      t.runtime.log = (message: string) => {
        log(message);
        if (!message.startsWith(`page ${BOARD} task:`) || opened) return;
        const later = (n: number, then: () => void): void => (n === 0 ? then() : queueMicrotask(() => later(n - 1, then)));
        later(turns, () => {
          opened = t.open({ kind: "zones" });
        });
      };
      await t.open({ kind: "task", id: "CC-7" });
      await t.clock.advance(0);
      const zones = await (opened as Promise<string> | null)!;
      await t.clock.advance(0);
      expect({ turns, state: (await t.page(zones)).state }).toEqual({ turns, state: "content" });
    }
  });
});

describe("the budget", () => {
  /**
   * Ten minutes of the Studio following a board of 300 tasks, 20 In Progress with grants,
   * with a person going through pages or with none open. For five minutes at a fast pace: a
   * new page every 6 seconds, ten a minute, the one before closed as the next opens, each
   * viewed every second while it is open; every fifth is one of the board's lists or a plan.
   * Then for five minutes at a reader's pace: a page a minute. Now and then a task changes.
   */
  async function tenMinutes(withPages: boolean) {
    const t = setup();
    const { facts } = t;
    for (let n = 1; n <= 300; n++) {
      const state = n <= 20 ? "In Progress" : n <= 60 ? "In Review" : n <= 160 ? "Todo" : "Done";
      facts.tasks.push(
        stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state, acceptance_criteria: ["One.", "Two."], created_at: t.at(-n * MINUTE), updated_at: t.at(-n * 1_000) }),
      );
      facts.events.push(stubEvent({ task_id: `CC-${n}`, t: t.at(-n * 1_000), type: "transition", reason: `Todo → ${state}` }));
      if (n <= 20) facts.grants.set(`CC-${n}`, stubGrant(BOARD, { task_id: `CC-${n}`, expires: t.at(8 * 3_600_000) }));
    }
    for (let i = 1; i <= 10; i++) facts.requests.push(stubRequest({ id: `REQ-${i}`, task_id: `CC-${i}`, zone_id: "core", reason: `Reason ${i}` }));
    for (let i = 1; i <= 5; i++) facts.zones.push(stubZone({ zone_id: `zone-${i}`, name: `Zone ${i}` }));
    for (let i = 1; i <= 3; i++) {
      facts.plans.push(stubPlan({ id: `P-${i}`, title: `Plan ${i}` }));
      facts.planViews.set(`P-${i}`, planView(`P-${i}`, `Plan ${i}`));
    }

    await t.pair();
    await t.call("reader.follow", { follow: true });
    await t.call("reader.visible", { visible: true });

    const places: Place[] = [{ kind: "requests" }, { kind: "zones" }, { kind: "plans" }, { kind: "plan", id: "P-2" }];
    const pages: { id: string; second: number; content?: number }[] = [];
    let revision: string | undefined;
    for (let second = 0; second < 600; second++) {
      const fast = second < 300;
      if (withPages && second % (fast ? 6 : 60) === 0) {
        const n = pages.length;
        const place: Place = n % 5 === 4 ? places[(n / 5) % places.length | 0]! : { kind: "task", id: `CC-${((n * 7) % 300) + 1}` };
        const next = await t.open(place);
        const before = pages.at(-1);
        if (before !== undefined) await t.call("page.close", { page: before.id });
        pages.push({ id: next, second });
        revision = undefined;
      }
      const page = pages.at(-1);
      if (page) {
        const answer = await t.call("page.view", revision === undefined ? { page: page.id } : { page: page.id, revision });
        revision = answer.result.revision;
        if (answer.result.view?.state === "content") page.content ??= second;
      }
      if (second % 2 === 0) await t.call("board.view", { board: BOARD });
      if (second % 45 === 0) facts.tasks[(second * 13) % 300]!.updated_at = t.at(0);
      await t.clock.advance(1_000);
    }
    return { t, pages, reads: t.reads() };
  }

  test("ten minutes of the Studio following, and pages opened and closed at a fast human pace, stay under 20 requests a minute", async () => {
    const { t, pages, reads } = await tenMinutes(true);
    for (const request of t.sent) expect(request.method).toBe("GET");
    // Under 20 in any 60 seconds.
    let most = 0;
    for (let i = 0; i < reads.length; i++) {
      let count = 0;
      for (let j = i; j < reads.length && reads[j]!.at - reads[i]!.at < MINUTE; j++) count += 1;
      most = Math.max(most, count);
    }
    expect(most).toBeLessThan(20);

    // The Studio's own reads on time: the lists, the pending requests and every grant read
    // when they are read with no page open, to the millisecond.
    const studio = (list: { at: number; path: string }[]) =>
      list.filter((r) => /^(tasks|access-requests\?state=pending|tasks\/CC-\d+\/grant)$/.test(r.path.slice(PREFIX.length))).map((r) => `${r.at} ${r.path}`);
    const alone = await tenMinutes(false);
    expect(studio(alone.reads).length).toBeGreaterThan(40);
    expect(studio(reads)).toEqual(studio(alone.reads));
    const tasks = reads.filter((r) => r.path === `${PREFIX}tasks`).map((r) => r.at);
    expect(Math.max(...tasks.slice(1).map((at, i) => at - tasks[i]!))).toBeLessThanOrEqual(READER.everyMs + 1_000);

    // Ten pages a minute ask more than the budget has room for: the pages wait their turn,
    // the one on screen first. In the first two minutes the reader reads the 20 grants, ten a
    // minute, and few pages show; after them, pages show every minute. At a reader's pace,
    // each page shows within the minute it is open. A task's page shown asks for its related
    // tasks once, in the room beyond the pages' share (CC-35): one request more than its four.
    for (let minute = 2; minute < 5; minute++) {
      const shown = pages.filter((page) => page.content !== undefined && Math.floor(page.second / 60) === minute);
      expect({ minute, shown: shown.length >= 2 }).toEqual({ minute, shown: true });
    }
    expect(pages.filter((page) => page.second < 300 && page.content !== undefined).length).toBeGreaterThanOrEqual(7);
    const slow = pages.filter((page) => page.second >= 300);
    expect(slow).toHaveLength(5);
    for (const page of slow) expect({ page: page.second, shown: page.content !== undefined }).toEqual({ page: page.second, shown: true });
    // Only the page on screen is read: a page closed before its turn never is.
    expect(t.logged.filter((message) => message.startsWith("page ")).length).toBeLessThan(pages.length);
  }, 60_000);

  /**
   * Twenty tasks In Progress, whose grants the reader reads ten a minute, and every ten
   * minutes again; at 9:30 a person opens four task pages in six seconds, sixteen requests,
   * just before the first ten grants come due at 10:00 with a full read that reads zones and
   * plans too.
   */
  async function grantsComingDue(withPages: boolean) {
    const t = setup();
    for (let n = 1; n <= 40; n++) {
      const state = n <= 20 ? "In Progress" : "Todo";
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state, created_at: t.at(-9e6), updated_at: t.at(-2e6) }));
      if (n <= 20) t.facts.grants.set(`CC-${n}`, stubGrant(BOARD, { task_id: `CC-${n}`, expires: t.at(8 * 3_600_000) }));
    }
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const start = t.clock.now;
    await t.clock.advance(9 * MINUTE + 30_000);
    const opened: string[] = [];
    if (withPages) {
      for (const id of ["CC-21", "CC-22", "CC-23", "CC-24"]) {
        opened.push(await t.open({ kind: "task", id }));
        await t.clock.advance(2_000);
      }
    }
    await t.clock.advance(6 * MINUTE);
    const studio = t
      .reads()
      .filter((r) => /^(tasks|access-requests\?state=pending|zones|plans|tasks\/CC-\d+\/grant)$/.test(r.path.slice(PREFIX.length)))
      .map((r) => `${Math.round((r.at - start) / 1_000)} s ${r.path.slice(PREFIX.length)}`);
    const states = await Promise.all(opened.map(async (id) => (await t.page(id)).state));
    return { t, studio, states };
  }

  test("pages opened just before grants come due put off none of the reader's reads, and still show once the grants are read", async () => {
    const alone = await grantsComingDue(false);
    const withPages = await grantsComingDue(true);
    // The grants due at 10:00, and the full read with zones and plans, go when they would.
    expect(alone.studio.filter((line) => line.startsWith("600 s ")).length).toBeGreaterThanOrEqual(12);
    expect(withPages.studio).toEqual(alone.studio);
    // The pages' share of the minute goes at once; the rest waits for the grants, and the
    // pages show within the five minutes after.
    expect(withPages.states).toEqual(["content", "content", "content", "content"]);
    let most = 0;
    const reads = withPages.t.reads();
    for (let i = 0; i < reads.length; i++) {
      let count = 0;
      for (let j = i; j < reads.length && reads[j]!.at - reads[i]!.at < MINUTE; j++) count += 1;
      most = Math.max(most, count);
    }
    expect(most).toBeLessThan(20);
  });

  /**
   * A hundred tasks In Progress, whose grants the reader reads ten a minute from the moment
   * the window opens. Ten seconds after it opens a person opens a task's page, then the
   * access requests; at 3:00, another task's page. Each is viewed every 250 ms until it shows.
   */
  async function manyInProgress(withPages: boolean) {
    const t = setup();
    for (let n = 1; n <= 110; n++) {
      const state = n <= 100 ? "In Progress" : "Todo";
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state, created_at: t.at(-9e6), updated_at: t.at(-2e6) }));
      if (n <= 100) t.facts.grants.set(`CC-${n}`, stubGrant(BOARD, { task_id: `CC-${n}`, expires: t.at(8 * 3_600_000) }));
    }
    for (let i = 1; i <= 5; i++) t.facts.zones.push(stubZone({ zone_id: `zone-${i}`, name: `Zone ${i}` }));
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const start = t.clock.now;
    const shown: { openedMs: number; place: string; afterMs: number }[] = [];
    const openAt = async (second: number, place: Place) => {
      await t.clock.advance(Math.max(0, start + second * 1_000 - t.clock.now));
      const id = await t.open(place);
      const opened = t.clock.now;
      while ((await t.page(id)).state !== "content" && t.clock.now - opened < 10 * MINUTE) await t.clock.advance(250);
      shown.push({ openedMs: opened - start, place: "id" in place ? place.id : place.kind, afterMs: t.clock.now - opened });
    };
    if (withPages) {
      await openAt(10, { kind: "task", id: "CC-101" });
      await openAt(12, { kind: "requests" });
      await openAt(180, { kind: "task", id: "CC-102" });
    }
    await t.clock.advance(Math.max(0, start + 7 * MINUTE - t.clock.now));
    const studio = t
      .reads()
      .filter((r) => /^(tasks|access-requests\?state=pending|zones|plans|tasks\/CC-\d+\/grant)$/.test(r.path.slice(PREFIX.length)))
      .map((r) => `${r.at - start} ms ${r.path.slice(PREFIX.length)}`);
    return { t, studio, shown };
  }

  test("with a hundred tasks In Progress, a page opened as the window opens shows within two seconds, and the reader's reads go when they would", async () => {
    const alone = await manyInProgress(false);
    const withPages = await manyInProgress(true);
    // The reader reads ten grants as the window opens, and ten more every minute after.
    expect(alone.studio.filter((line) => line.endsWith("/grant")).length).toBe(80);
    // Each page shows within two seconds, its reads in the room the reader's schedule leaves.
    expect(withPages.shown).toHaveLength(3);
    expect(withPages.shown.filter((page) => page.afterMs > 2_000)).toEqual([]);
    expect(withPages.studio).toEqual(alone.studio);
    let most = 0;
    const reads = withPages.t.reads();
    for (let i = 0; i < reads.length; i++) {
      let count = 0;
      for (let j = i; j < reads.length && reads[j]!.at - reads[i]!.at < MINUTE; j++) count += 1;
      most = Math.max(most, count);
    }
    expect(most).toBeLessThan(20);
  }, 60_000);

  test("beyond their share, pages leave room for the grants the reader has still to read this minute, and none while its last full read failed", async () => {
    const t = setup();
    for (let n = 1; n <= 20; n++) {
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state: "In Progress", created_at: t.at(-9e6), updated_at: t.at(-2e6) }));
      t.facts.grants.set(`CC-${n}`, stubGrant(BOARD, { task_id: `CC-${n}`, expires: t.at(8 * 3_600_000) }));
    }
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const start = t.clock.now;
    const grants = () => t.reads().filter((r) => r.path.endsWith("/grant")).length;
    const at = async (second: number) => t.clock.advance(start + second * 1_000 - t.clock.now);
    // Ten grants read as the window opened, and ten more due that the minute has no room for.
    await at(10);
    expect(grants()).toBe(10);
    expect(t.reader.grantsDueWithin(BOARD, MINUTE)).toBe(0);
    await at(70);
    expect(grants()).toBe(20);
    expect(t.reader.grantsDueWithin(BOARD, MINUTE)).toBe(0);
    // Ten minutes after the first read, the first ten come due again, and then the rest.
    await at(590);
    expect(t.reader.grantsDueWithin(BOARD, MINUTE)).toBe(10);
    await at(610);
    expect(grants()).toBe(30);
    expect(t.reader.grantsDueWithin(BOARD, MINUTE)).toBe(0);
    // The full read at 11:00 fails: no grant is read until one works, and none is reserved.
    for (let i = 0; i < 3; i++) t.stub.next(`${PREFIX}tasks`, { status: 503, body: { error: "down" } });
    await at(665);
    expect((await t.call("board.view", { board: BOARD })).result.view.status).toBe("unreachable");
    expect(grants()).toBe(30);
    expect(t.reader.grantsDueWithin(BOARD, MINUTE)).toBe(0);
    await at(725);
    expect(grants()).toBe(40);
  });

  test("a page waiting for room the reader turns out not to need reads within a second, not when the minute's requests age", async () => {
    const t = setup();
    for (let n = 1; n <= 30; n++) {
      const state = n <= 20 ? "In Progress" : "Todo";
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state, created_at: t.at(-9e6), updated_at: t.at(-2e6) }));
      if (n <= 20) t.facts.grants.set(`CC-${n}`, stubGrant(BOARD, { task_id: `CC-${n}`, expires: t.at(8 * 3_600_000) }));
    }
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const start = t.clock.now;
    const at = async (second: number) => t.clock.advance(start + second * 1_000 - t.clock.now);
    // 9:30: two task pages, eight requests, as ten grants come due at 10:00. The pages' share
    // goes at once; the rest waits for the grants' room.
    await at(570);
    const first = await t.open({ kind: "task", id: "CC-21" });
    const second = await t.open({ kind: "task", id: "CC-22" });
    await at(571);
    expect([(await t.page(first)).state, (await t.page(second)).state]).toEqual(["content", "loading"]);
    // 9:35: the ten tasks whose grants come due are handed in, and the person reads the board
    // again: the reader needs no room for their grants now, and the page reads at once.
    for (const task of t.facts.tasks.slice(0, 10)) task.state = "In Review";
    expect((await t.call("board.refresh", { board: BOARD })).result.outcome).toBe("reading");
    await at(575);
    expect(t.reader.grantsDueWithin(BOARD, MINUTE)).toBe(0);
    await at(577);
    expect((await t.page(second)).state).toBe("content");
  });

  test("a full read the reader could not plan for can wait behind page reads, less than a minute, and the board never has 20", async () => {
    const t = setup();
    for (let n = 1; n <= 30; n++) {
      const state = n <= 20 ? "In Progress" : "Todo";
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state, created_at: t.at(-9e6), updated_at: t.at(-2e6) }));
      if (n <= 20) t.facts.grants.set(`CC-${n}`, stubGrant(BOARD, { task_id: `CC-${n}`, expires: t.at(8 * 3_600_000) }));
    }
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const start = t.clock.now;
    const at = async (second: number) => t.clock.advance(start + second * 1_000 - t.clock.now);
    // The window opened with fourteen reads; at 0:10 a task's page and the access requests
    // take the pages' five, and the board has had 19.
    await at(10);
    const task = await t.open({ kind: "task", id: "CC-21" });
    const requests = await t.open({ kind: "requests" });
    await at(11);
    expect([(await t.page(task)).state, (await t.page(requests)).state]).toEqual(["content", "content"]);
    expect(t.client.sentInLastMinute(BOARD)).toHaveLength(READER.perMinute);
    // ⌘R at 0:25: its full read waits until the window's first reads are a minute old.
    await at(25);
    expect((await t.call("board.refresh", { board: BOARD })).result.outcome).toBe("reading");
    await at(2 * 60);
    const lists = t.reads().filter((r) => r.path === `${PREFIX}tasks`).map((r) => r.at - start);
    expect(lists).toEqual([0, 60_000, 120_000]);
    let most = 0;
    const reads = t.reads();
    for (let i = 0; i < reads.length; i++) {
      let count = 0;
      for (let j = i; j < reads.length && reads[j]!.at - reads[i]!.at < MINUTE; j++) count += 1;
      most = Math.max(most, count);
    }
    expect(most).toBe(READER.perMinute);
  });
});

describe("the fixture", () => {
  test("page.view's fixture holds a task page, and its revision is its view's", () => {
    const fixture = JSON.parse(readFileSync(join(import.meta.dir, "..", "..", "protocol", "fixtures", "page.view.result.json"), "utf8"));
    expect(problems(MESSAGE_TYPES["page.view.result"]!, fixture)).toEqual([]);
    const revision = createHash("sha256").update(JSON.stringify(fixture.result.view)).digest("hex").slice(0, 16);
    expect(fixture.result.revision).toBe(revision);
  });
});

describe("the room's 'Show 30 more'", () => {
  test("board.view lists up to 150 tasks In Progress, and up to 150 In Review, 30 more at a time, each list as the room asks", async () => {
    const t = setup();
    for (let n = 1; n <= 200; n++) {
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state: n % 2 ? "In Progress" : "In Review", updated_at: t.at(-n * 1_000) }));
    }
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const view = async (rows: { in_progress_rows?: number; in_review_rows?: number } = {}) =>
      (await t.call("board.view", { board: BOARD, ...rows })).result.view;
    const lengths = (v: any) => [v.in_progress.rows.length, v.in_progress.left_out, v.in_review.rows.length, v.in_review.left_out];
    const first = await view();
    expect(lengths(first)).toEqual([30, 70, 30, 70]);
    expect(first.todo).toEqual((await view({ in_progress_rows: 60 })).todo);
    // Each list grows on its own: more of one leaves the other at its 30.
    const progress = await view({ in_progress_rows: 60 });
    expect(lengths(progress)).toEqual([60, 40, 30, 70]);
    const review = await view({ in_review_rows: 60 });
    expect(lengths(review)).toEqual([30, 70, 60, 40]);
    const both = await view({ in_progress_rows: 90, in_review_rows: 60 });
    expect(lengths(both)).toEqual([90, 10, 60, 40]);
    // The first 30 as they were, and the next 30 after them.
    expect(progress.in_progress.rows.slice(0, 30)).toEqual(first.in_progress.rows);
    expect(review.in_review.rows.slice(0, 30)).toEqual(first.in_review.rows);
    const most = await view({ in_progress_rows: VIEW_ROWS_MOST, in_review_rows: VIEW_ROWS_MOST });
    expect(lengths(most)).toEqual([100, 0, 100, 0]);
    for (const rows of [{ in_progress_rows: VIEW_ROWS_MOST + 1 }, { in_review_rows: VIEW_ROWS_MOST + 1 }, { in_progress_rows: VIEW_ROWS.in_progress - 1 }, { in_review_rows: VIEW_ROWS.in_review - 1 }, { rows: 60 }]) {
      expect(await t.call("board.view", { board: BOARD, ...rows })).toMatchObject({ error: { code: "invalid_params" } });
    }
  });

  test("asked for its most rows, the largest view this core can build stays under 544 KiB, and under 272 KiB at its first 30", () => {
    const wide = (max: number) => "€".repeat(max);
    const counts = Object.fromEntries(
      ["unfiled", "open", "in_progress", "in_review", "stale", "declared", "proved", "items", "unplanned", "holds", "proposals"].map((key) => [key, Number.MAX_SAFE_INTEGER]),
    ) as PlanFacts["counts"];
    const time = Date.parse("2026-12-11T18:00:00.123Z");
    const tasks: TaskFacts[] = [];
    for (const [s, state] of ["In Progress", "In Review", "Todo"].entries()) {
      // Enough that each list leaves out as many ids as it carries (CC-7).
      for (let i = 0; i < VIEW_ROWS_MOST + VIEW_LEFT_OUT_IDS; i++) {
        tasks.push({
          id: `${wide(VIEW_TEXT.id - 2)}${String.fromCharCode(0x4e00 + s)}${String.fromCharCode(0x4e00 + i)}`,
          plain: false,
          title: wide(VIEW_TEXT.title),
          state,
          nonGoals: wide(VIEW_TEXT.long),
          priority: "medium",
          created: time,
          updated: time + i,
          updatedRaw: "",
          planId: wide(VIEW_TEXT.id),
          planItem: wide(VIEW_TEXT.id),
        });
      }
    }
    const grant: GrantFacts = {
      expires: time,
      zones: Array.from({ length: VIEW_ROWS.grant_zones }, () => ({ id: wide(VIEW_TEXT.id), mode: "write" as const, expires: time })),
      zonesLeftOut: Number.MAX_SAFE_INTEGER,
    };
    const input = {
      board: `${"a".repeat(63)}/${"b".repeat(63)}`,
      status: "outside_perimeter" as const,
      message: wide(500),
      until: new Date(time).toISOString(),
      lastOkAt: time,
      tasks,
      requests: Array.from({ length: VIEW_ROWS.requests + VIEW_LEFT_OUT_IDS }, () => ({
        id: wide(VIEW_TEXT.id),
        taskId: tasks[0]!.id,
        zoneId: wide(VIEW_TEXT.id),
        mode: "write" as const,
        reason: wide(VIEW_TEXT.long),
        alternative: wide(VIEW_TEXT.long),
        requestedBy: wide(VIEW_TEXT.person),
        created: time,
      })),
      zones: Array.from({ length: 100 }, () => ({ id: wide(VIEW_TEXT.id), name: wide(VIEW_TEXT.name), risk: "medium" as const, owner: wide(VIEW_TEXT.person), policy: "read-only" as const, paths: Number.MAX_SAFE_INTEGER })),
      plans: Array.from({ length: 100 }, () => ({ id: wide(VIEW_TEXT.id), title: wide(VIEW_TEXT.title), state: "active" as const, counts, phase: wide(VIEW_TEXT.title) })),
      grants: new Map(tasks.map((task) => [task.id, grant])),
      // Every task with the flags that take the most bytes (CC-35, CC-72): in review, attention
      // and a record that says another state, beside the most pull requests open a count says;
      // In Progress, the same record and count. Merged would leave none open, and say less.
      reviews: new Map(
        tasks.map((task) => [
          task.id,
          { prs: Number.MAX_SAFE_INTEGER, merged: false, attention: true, stale: true, open: Number.MAX_SAFE_INTEGER, record: wide(40) },
        ]),
      ),
      // What happened (CC-32): every row of the list, each naming a task with the longest title.
      events: Array.from({ length: VIEW_ROWS.events }, () => ({
        t: new Date(time).toISOString(),
        kind: "sent_back" as const,
        task: tasks[0]!.id,
        zone: wide(VIEW_TEXT.name),
        mode: "write" as const,
      })),
      eventsLeftOut: Number.MAX_SAFE_INTEGER,
    };
    const bytes = (rows?: number) => {
      const view = buildView({ ...input, rows: { inProgress: rows, inReview: rows } });
      const answer = { id: Number.MAX_SAFE_INTEGER, result: { board: view.board, revision: revisionOf(view), view } };
      expect(problems(MESSAGE_TYPES["board.view.result"]!, answer)).toEqual([]);
      return new TextEncoder().encode(JSON.stringify(answer)).length;
    };
    expect(bytes()).toBeLessThan(VIEW_MAX_BYTES);
    expect(bytes(VIEW_ROWS_MOST)).toBeLessThan(VIEW_MOST_MAX_BYTES);
    // PROTOCOL.md states this figure; it moves only when the caps do.
    expect(bytes(VIEW_ROWS_MOST)).toBe(LARGEST_VIEW_AT_MOST_BYTES);
  });
});

/** The largest board.view answer at its most rows, in bytes, as PROTOCOL.md states it. */
const LARGEST_VIEW_AT_MOST_BYTES = 534_343;

describe("size", () => {
  test("the largest task page this core can build, every text at its length in three-byte characters, stays under 512 KiB", () => {
    const wide = (max: number) => "€".repeat(max);
    const at = "2026-12-11T18:00:00.123Z";
    const many = (n: number, make: (i: number) => unknown) => Array.from({ length: n }, (_, i) => make(i));
    const task = {
      id: "CC-1",
      title: wide(PAGE_TEXT.title + 50),
      state: "In Review",
      goal: wide(PAGE_TEXT.long + 50),
      non_goals: wide(PAGE_TEXT.long + 50),
      quality_gate: wide(PAGE_TEXT.name + 5),
      branch: wide(PAGE_TEXT.path + 5),
      owner: wide(PAGE_TEXT.person + 5),
      requested_by: wide(PAGE_TEXT.person + 5),
      plan_id: wide(50),
      plan_item: wide(50),
      priority: "urgent",
      topics: many(PAGE_ROWS.topics + 3, () => wide(PAGE_TEXT.name + 5)),
      acceptance_criteria: many(PAGE_ROWS.criteria + 3, () => wide(PAGE_TEXT.line + 5)),
      affected_zones: many(PAGE_ROWS.task_zones + 3, () => ({ id: wide(50), mode: "write" })),
      created_at: at,
      updated_at: at,
      // CC-35's parts, each at its length.
      mode: "spike",
      time_box: wide(TASK_PAGE_TEXT.time_box + 5),
      expected_files: many(TASK_PAGE_ROWS.expected_files + 3, () => wide(PAGE_TEXT.glob + 5)),
      triage_draft: JSON.stringify({ goal: "Draft." }),
      plan_hold: wide(TASK_PAGE_TEXT.item + 5),
    };
    const planContext = {
      plan: { id: "P-1", title: wide(TASK_PAGE_TEXT.plan + 5), goal: wide(3000), rev: Number.MAX_SAFE_INTEGER, state: wide(PAGE_TEXT.name + 5) },
      phase: { title: wide(200), heading: wide(TASK_PAGE_TEXT.plan + 5), goal: null, not_yet: [] },
      item: { ref: wide(50), text: wide(TASK_PAGE_TEXT.item + 5) },
      bound_text_changed: true,
      hold: wide(TASK_PAGE_TEXT.item + 5),
      siblings: many(50, (i) => ({ ref: String(i), text: wide(300), state: "open", tasks: [] })),
    };
    const summary = Object.fromEntries(["done", "extra", "different", "verification", "review", "danger"].map((key) => [key, many(PAGE_ROWS.note_items + 3, () => wide(PAGE_TEXT.line + 5))]));
    const dossier = {
      hand_in: { kind: "hand_in", at, author: wide(PAGE_TEXT.person + 5), body: wide(20_000), summary, criteria: Object.fromEntries(many(PAGE_ROWS.criteria, (i) => [i, wide(PAGE_TEXT.line + 5)]) as [string, string][]) },
      reply: null,
      checks: many(PAGE_ROWS.criteria, (i) => ({ task_id: "CC-1", idx: i, checked_by: wide(PAGE_TEXT.person + 5), checked_at: at, text_hash: null })),
      prs: many(PAGE_ROWS.prs + 3, (i) => ({ number: Number.MAX_SAFE_INTEGER - i, title: wide(PAGE_TEXT.title + 5), state: "MERGED", verified: true })),
      // CC-51: the meta's commit and record too.
      meta: {
        task_id: "CC-1",
        attention: wide(TASK_PAGE_TEXT.summary + 5),
        stale_since: at,
        base_sha: wide(PACKET_TEXT.base_sha + 5),
        record_state: wide(PAGE_TEXT.name + 5),
      },
      proof: {
        task_id: "CC-1",
        verdict: "unclear",
        verifier: wide(PAGE_TEXT.person + 5),
        by: wide(PAGE_TEXT.person + 5),
        at,
        summary: wide(TASK_PAGE_TEXT.summary + 5),
        criteria: many(PAGE_ROWS.criteria + 3, (i) => ({ n: i + 1, verdict: "unclear", note: wide(TASK_PAGE_TEXT.proof_note + 5), evidence: many(999, () => "u") })),
        evidence: many(999, () => "u"),
      },
      // CC-51: the review packet, every list three past full and every text past its length, half
      // its files flagged (asserted) and half clean.
      ask: {
        orphan_claims: many(PACKET_ROWS.orphan_claims + 3, (i) => ({ n: Number.MAX_SAFE_INTEGER - i, claim: wide(PACKET_TEXT.claim + 5) })),
        amended: many(PACKET_ROWS.amended + 3, () => ({ t: at, actor: wide(PAGE_TEXT.person + 5), reason: wide(PACKET_TEXT.amended + 5) })),
      },
      files: {
        recorded_at: at,
        watched: true,
        zones_judged: true,
        rows: many(PACKET_ROWS.files + 3, (i) => ({
          path: `${wide(PAGE_TEXT.path)}${i}`,
          status: wide(VIEW_TEXT.id + 5),
          zone: wide(VIEW_TEXT.id + 5),
          declared: "write",
          events: many(999, () => ({ t: at, tool: "Edit" })),
          on_board: true,
        })),
      },
      labels: { files: many(PACKET_ROWS.files + 3, (i) => ({ path: `${wide(PAGE_TEXT.path)}${i}`, label: i % 2 === 0 ? "asserted" : "observed" })) },
      counts: { unwitnessed: Number.MAX_SAFE_INTEGER, unwatched: Number.MAX_SAFE_INTEGER },
      plan: null,
      decisions: many(PACKET_ROWS.decisions + 3, () => wide(PACKET_TEXT.decision + 5)),
    };
    const files = { files: many(PAGE_ROWS.files + 3, (i) => ({ path: `${wide(PAGE_TEXT.path)}${i}`, status: wide(PAGE_TEXT.name + 5) })) };
    const events = {
      events: many(PAGE_ROWS.history, () => ({ t: at, type: "transition", reason: `${wide(PAGE_TEXT.line + 5)} — ${wide(PAGE_TEXT.line + 5)}`, actor: wide(PAGE_TEXT.person + 5) })),
      next: "more",
    };
    const page = taskPageFrom("CC-1", { task: { task, plan_context: planContext }, dossier, files, events }, null)!;
    page.grant = {
      state: "granted",
      expires: at,
      zones: { rows: Array.from({ length: 4 }, () => ({ id: wide(40), mode: "write" as const, expires: at })), left_out: Number.MAX_SAFE_INTEGER },
    };
    // What only a task in Triage, or In Progress, shows, and what only the core's later reads
    // bring, each at its length on this one page all the same (CC-35).
    const triage = taskPageFrom(
      "CC-1",
      {
        task: {
          task: {
            ...task,
            state: "Triage",
            triage_draft: JSON.stringify({
              goal: wide(TASK_PAGE_TEXT.suggestion + 5),
              non_goals: wide(TASK_PAGE_TEXT.suggestion + 5),
              acceptance_criteria: many(TASK_PAGE_ROWS.suggestion_criteria + 3, () => wide(TASK_PAGE_TEXT.suggestion + 5)),
            }),
          },
        },
        dossier: {},
        files: {},
        events: {},
      },
      null,
    )!;
    page.suggestion = triage.suggestion;
    page.signals = [...SIGNALS];
    // CC-72: the most pull requests open a count says.
    page.open_prs = Number.MAX_SAFE_INTEGER;
    page.grant_details = {
      branch: wide(PAGE_TEXT.path),
      holder: { path: wide(PAGE_TEXT.path), branch: wide(PAGE_TEXT.path) },
      issued_by: wide(PAGE_TEXT.person),
      issued_at: at,
    };
    page.related = relatedFrom(
      {
        related: many(TASK_PAGE_ROWS.related + 3, (i) => ({
          task_id: `${wide(39)}${i}`,
          title: wide(TASK_PAGE_TEXT.related + 5),
          state: wide(TASK_PAGE_TEXT.state + 5),
          score: 1,
          shared: many(TASK_PAGE_ROWS.related_shared + 3, () => wide(TASK_PAGE_TEXT.related + 5)),
          why: wide(TASK_PAGE_TEXT.related + 5),
          via: ["meaning", "files", "words"],
        })),
      },
      "CC-1",
    )!;
    expect(page.suggestion?.criteria.rows).toHaveLength(TASK_PAGE_ROWS.suggestion_criteria);
    expect(page.related.state === "read" && page.related.rows.rows).toHaveLength(TASK_PAGE_ROWS.related);
    expect(page.criteria.rows.every((row) => row.proof?.note?.length === TASK_PAGE_TEXT.proof_note)).toBe(true);
    expect(page.plan?.hold?.length).toBe(TASK_PAGE_TEXT.item);
    // CC-38: a task in Triage or Todo carries its scope, every part of its draft full, on this
    // one page all the same. The draft is the last thing the page gives up to fit (below).
    page.scope = {
      mode: "standard",
      cut: [...SCOPE_FIELDS],
      draft: {
        refusal: wide(DRAFT_TEXT.line),
        goal: wide(DRAFT_TEXT.long),
        non_goals: wide(DRAFT_TEXT.long),
        acceptance_criteria: many(DRAFT_ROWS.criteria, () => wide(DRAFT_TEXT.line)) as string[],
        affected_zones: Array.from({ length: DRAFT_ROWS.zones }, (_, i) => ({ id: `z${"0".repeat(38)}${i % 10}`, mode: "write" as const, why: wide(DRAFT_TEXT.line) })),
        quality_gate: wide(PAGE_TEXT.name),
        topics: many(DRAFT_ROWS.topics, () => wide(PAGE_TEXT.name)) as string[],
        priority: "urgent",
        unknowns: many(DRAFT_ROWS.unknowns, () => wide(DRAFT_TEXT.line)) as string[],
        notice: wide(DRAFT_TEXT.notice),
      },
    };
    // CC-73: its overlaps, a page of them at their length; its pull requests linked, with the
    // repository; and each list that shows a page of what the core holds, at its last page.
    page.overlaps = {
      state: "read",
      rows: {
        rows: Array.from({ length: WINDOW_ROWS.overlaps }, (_, i) => ({
          task_id: `${wide(39)}${i}`,
          title: wide(TASK_PAGE_TEXT.related),
          state: wide(TASK_PAGE_TEXT.state),
          paths: { rows: Array.from({ length: OVERLAP_PATHS }, () => wide(TASK_PAGE_TEXT.related)), left_out: Number.MAX_SAFE_INTEGER },
          how: "expected" as const,
        })),
        left_out: Number.MAX_SAFE_INTEGER,
        from: Number.MAX_SAFE_INTEGER,
      },
    };
    page.repo = `${"o".repeat(39)}/${"n".repeat(100)}`;
    page.prs = { ...page.prs, rows: page.prs.rows.map((pr) => ({ ...pr, linked: true as const })) };
    // CC-85: how near it is to the gate, as only a task in Triage or Todo has it, at its largest:
    // each zone it can list refused and waiting on a request, the gate's words at their length.
    // The page gives it up whole after its note's whole text, before what the board saw (below).
    page.readiness = {
      score: 5,
      spec: [],
      zones: Array.from({ length: PAGE_ROWS.task_zones }, (_, i) => ({
        zone: `${wide(VIEW_TEXT.id - 1)}${i % 10}`,
        why: "approval" as const,
        request: wide(VIEW_TEXT.id),
        message: wide(READINESS_TEXT.message),
      })),
      ready: false,
    };
    page.files = { ...page.files, from: Number.MAX_SAFE_INTEGER };
    if (page.related.state === "read") page.related = { state: "read", rows: { ...page.related.rows, from: Number.MAX_SAFE_INTEGER } };
    const view = {
      page: "page-999999999999999",
      board: `${"a".repeat(63)}/${"b".repeat(63)}`,
      place: { kind: "task", id: "CC-1" },
      state: "unreachable",
      updating: true,
      message: wide(500),
      last_ok_at: at,
      task: page,
    };
    const answer = { id: Number.MAX_SAFE_INTEGER, result: { page: view.page, revision: "0123456789abcdef", view } };
    expect(problems(MESSAGE_TYPES["page.view.result"]!, answer)).toEqual([]);
    expect(page.note?.parts.map((part) => part.part)).toEqual([...NOTE_PARTS]);
    // CC-51: the note whole beside its parts, the meta, and what the board saw, each list full.
    expect(page.note?.text?.length).toBe(PAGE_TEXT.note);
    expect([page.base_sha?.length, page.record_state?.length]).toEqual([PACKET_TEXT.base_sha, PAGE_TEXT.name]);
    const packet = page.packet!;
    expect([packet.files, packet.orphan_claims, packet.amended, packet.decisions].map((list) => list.rows.length)).toEqual([
      PACKET_ROWS.files,
      PACKET_ROWS.orphan_claims,
      PACKET_ROWS.amended,
      PACKET_ROWS.decisions,
    ]);
    // With its scope's draft too, it would pass its line: the page drops the draft, and keeps
    // the rest of its scope (CC-38, Pages.fit).
    const most = PAGE_MAX_BYTES - 1_024;
    expect(new TextEncoder().encode(JSON.stringify(answer)).length).toBeGreaterThan(PAGE_MAX_BYTES);
    expect(dropDraftToFit(view, most)).toBe(true);
    expect(page.scope).toEqual({ mode: "standard", cut: [...SCOPE_FIELDS] });
    expect(dropDraftToFit(view, most)).toBe(false);
    // And still: then the note's whole text, its parts kept, and rows of what the board saw,
    // least telling first, the page saying it was cut (CC-51).
    expect(new TextEncoder().encode(JSON.stringify(answer)).length).toBeGreaterThan(most);
    expect(dropNoteTextToFit(view, most)).toBe(true);
    expect(page.note?.text).toBeUndefined();
    // CC-85: then how near it is to the gate, whole.
    expect(dropReadinessToFit(view, most)).toBe(true);
    expect(page.readiness).toBeUndefined();
    expect(dropReadinessToFit(view, most)).toBe(false);
    expect(cutPacketToFit(view, most)).toBe(true);
    expect(cutPacketToFit(view, most)).toBe(false);
    expect(page.cut).toBe(true);
    expect(problems(MESSAGE_TYPES["page.view.result"]!, answer)).toEqual([]);
    // It keeps the first of the files it flags, and gives up every other list's rows and every clean file.
    expect(packet.files.rows).toHaveLength(LARGEST_TASK_PAGE_PACKET_FILES);
    expect(packet.files.rows.every((file) => file.label === "asserted")).toBe(true);
    expect(packet.files.left_out).toBe(PACKET_ROWS.files + 3 - LARGEST_TASK_PAGE_PACKET_FILES);
    expect([packet.orphan_claims, packet.amended, packet.decisions].map((list) => [list.rows.length, list.left_out])).toEqual([
      [0, PACKET_ROWS.orphan_claims + 3],
      [0, PACKET_ROWS.amended + 3],
      [0, PACKET_ROWS.decisions + 3],
    ]);
    // Pages.fit cuts the view to `most`, and leaves the line's last KiB to the answer around it:
    // with CC-72's flags and CC-73's overlaps, the answer passes `most` and stays under the line.
    expect(new TextEncoder().encode(JSON.stringify(view)).length).toBeLessThanOrEqual(most);
    const bytes = new TextEncoder().encode(JSON.stringify(answer)).length;
    expect(bytes).toBeLessThanOrEqual(PAGE_MAX_BYTES);
    // PROTOCOL.md states these figures; they move only when the caps do.
    expect(bytes).toBe(LARGEST_TASK_PAGE_BYTES);
    // CC-42: and its mentions, each at its length, three more than it holds. They are the last
    // thing it gives up, the oldest first: it keeps what fits, says it was cut, and counts the rest.
    page.mentions = mentionsFrom(
      {
        mentions: many(TASK_MENTIONS.rows + 3, (i) => ({
          t: `2026-12-11T18:00:${String(i).padStart(2, "0")}.000Z`,
          to_task: "CC-1",
          zone: null,
          actor: wide(PAGE_TEXT.person + 5),
          reason: `${"C".repeat(37)}-${String(i).padStart(2, "0")} → CC-1: ${wide(TASK_MENTIONS.words + 5)}`,
        })),
      },
      "CC-1",
      view.board,
    );
    expect(page.mentions.state === "read" && page.mentions.rows.rows).toHaveLength(TASK_MENTIONS.rows);
    expect(problems(MESSAGE_TYPES["page.view.result"]!, answer)).toEqual([]);
    expect(new TextEncoder().encode(JSON.stringify(answer)).length).toBeGreaterThan(PAGE_MAX_BYTES - 1_024);
    // What the board saw gives up the rest of its rows first (CC-51), and the mentions still pass the line.
    expect(cutPacketToFit(view, PAGE_MAX_BYTES - 1_024)).toBe(true);
    expect(packet.files).toEqual({ rows: [], left_out: PACKET_ROWS.files + 3 });
    expect(new TextEncoder().encode(JSON.stringify(answer)).length).toBeGreaterThan(PAGE_MAX_BYTES - 1_024);
    expect(cutMentionsToFit(view, PAGE_MAX_BYTES - 1_024)).toBe(true);
    expect(page.cut).toBe(true);
    const kept = page.mentions.state === "read" ? page.mentions.rows : undefined;
    expect(kept?.rows.map((row) => row.from_task)).toEqual(["C".repeat(37) + "-12", "C".repeat(37) + "-11"].slice(0, LARGEST_TASK_PAGE_MENTIONS));
    expect(kept?.left_out).toBe(TASK_MENTIONS.rows + 3 - LARGEST_TASK_PAGE_MENTIONS);
    expect(cutMentionsToFit(view, PAGE_MAX_BYTES - 1_024)).toBe(false);
    expect(problems(MESSAGE_TYPES["page.view.result"]!, answer)).toEqual([]);
    expect(new TextEncoder().encode(JSON.stringify(view)).length).toBeLessThanOrEqual(PAGE_MAX_BYTES - 1_024);
    expect(new TextEncoder().encode(JSON.stringify(answer)).length).toBeLessThanOrEqual(PAGE_MAX_BYTES);
  });

  test("the largest plan page and the largest list of requests stay under 512 KiB", () => {
    const wide = (max: number) => "€".repeat(max);
    const at = "2026-12-11T18:00:00.123Z";
    const many = (n: number, make: (i: number) => unknown) => Array.from({ length: n }, (_, i) => make(i));
    const counts = Object.fromEntries(
      ["unfiled", "open", "in_progress", "in_review", "stale", "declared", "proved", "items", "unplanned", "holds", "proposals"].map((key) => [key, Number.MAX_SAFE_INTEGER]),
    );
    const card = () => ({ task_id: wide(50), title: wide(PAGE_TEXT.title + 5), state: wide(PAGE_TEXT.name + 5), current: true });
    const plan = {
      id: "P-1",
      title: wide(PAGE_TEXT.title + 5),
      state: "active",
      outcome: "achieved",
      goal: wide(PAGE_TEXT.long + 5),
      owner: wide(PAGE_TEXT.person + 5),
      current_phase: wide(PAGE_TEXT.title + 5),
      counts,
      // A page's most phases, sharing its most items (CC-72), and one more on the next page.
      phases: many(PAGE_ROWS.phases + 1, () => ({
        key: wide(50),
        heading: wide(PAGE_TEXT.title + 5),
        goal: wide(PAGE_TEXT.long + 5),
        complete: false,
        items: many(PAGE_ROWS.items / PAGE_ROWS.phases, () => ({ key: wide(50), ref: wide(50), text: wide(PAGE_TEXT.title + 5), state: "in_review", why: wide(PAGE_TEXT.line + 5), tasks: many(PAGE_ROWS.item_tasks + 1, card) })),
      })),
      unplanned: many(PAGE_ROWS.unplanned + 1, card),
    };
    const planPage = planPageFrom({ plan }, "P-1")!;
    const requests = requestsPageFrom(
      {
        requests: many(PAGE_ROWS.requests + 1, () => ({
          id: wide(50),
          task_id: wide(50),
          zone_id: wide(50),
          mode: "write",
          reason: wide(PAGE_TEXT.line + 5),
          alternative: wide(PAGE_TEXT.line + 5),
          requested_by: wide(PAGE_TEXT.person + 5),
          state: "approved",
          decided_by: wide(PAGE_TEXT.person + 5),
          decided_at: at,
          created_at: at,
        })),
      },
      { tasks: [], zones: [] },
    )!;
    for (const [field, facts] of [
      ["plan", planPage],
      // CC-72: a page of them, as page.view shows them.
      ["requests", requestsPageAt(requests)],
    ] as const) {
      const view = {
        page: "page-999999999999999",
        board: `${"a".repeat(63)}/${"b".repeat(63)}`,
        place: field === "plan" ? { kind: "plan", id: "P-1" } : { kind: "requests" },
        state: "content",
        updating: false,
        last_ok_at: at,
        [field]: facts,
      };
      const answer = { id: 1, result: { page: view.page, revision: "0123456789abcdef", view } };
      expect(problems(MESSAGE_TYPES["page.view.result"]!, answer)).toEqual([]);
      const bytes = new TextEncoder().encode(JSON.stringify(answer)).length;
      expect({ field, under: bytes < PAGE_MAX_BYTES }).toEqual({ field, under: true });
    }
  });
});

// --- The zones' owners and the board's settings (CC-34) ---------------------------------

describe("the zones' owners and the board's settings", () => {
  /** A board whose map has a member's zones, a stranger's, cycle init's placeholder's, and live work on them. */
  function liveBoard(t: Setup) {
    t.facts.memberEmails = ["owner@example.com", "Pat@Example.com", "sam@example.com"];
    t.facts.zones.push(
      stubZone({ zone_id: "core", name: "The core", risk: "high", owner: "owner@example.com", default_policy: "deny" }),
      stubZone({ zone_id: "app", name: "The app", risk: "medium", owner: "owner@example.com" }),
      stubZone({ zone_id: "brand", name: "Brand", risk: "low", owner: "pat@example.com", default_policy: "read-only" }),
      stubZone({ zone_id: "infra", name: "Infra", risk: "high", owner: "lee@elsewhere.com" }),
      stubZone({ zone_id: "new", name: "New", owner: "TODO@example.com" }),
    );
    t.facts.tasks.push(
      stubTask(BOARD, { id: "CC-1", title: "Old work", state: "Done", affected_zones: [{ id: "core", mode: "write" }], quality_gate: "regression suite", created_at: t.at(-9e6) }),
      stubTask(BOARD, { id: "CC-2", title: "Writes the core", state: "In Progress", affected_zones: [{ id: "core", mode: "write" }, { id: "app", mode: "read" }], quality_gate: "visual review", created_at: t.at(-8e6) }),
      stubTask(BOARD, { id: "CC-3", title: "Asks for the core", state: "In Progress", affected_zones: [{ id: "core", mode: "write" }], quality_gate: "visual review", created_at: t.at(-7e6) }),
      stubTask(BOARD, { id: "CC-4", title: "Asks for infra", state: "Todo", affected_zones: [{ id: "infra", mode: "write" }], created_at: t.at(-6e6) }),
    );
    // CC-2's grant names the core and the app; a Done task's old grant is no longer live.
    t.facts.grants.set("CC-2", stubGrant(BOARD, { task_id: "CC-2", expires: t.at(3_600_000), zones: [{ id: "core", mode: "write" }, { id: "app", mode: "read" }] }));
    t.facts.requests.push(
      stubRequest({ id: "REQ-1", task_id: "CC-3", zone_id: "core", reason: "It writes the core.", created_at: t.at(-5_000) }),
      stubRequest({ id: "REQ-2", task_id: "CC-4", zone_id: "infra", reason: "It writes infra.", created_at: t.at(-2_000) }),
      stubRequest({ id: "REQ-3", task_id: "CC-2", zone_id: "app", reason: "Decided.", state: "approved", decided_by: "owner@example.com", decided_at: t.at(-1_000), created_at: t.at(-9_000) }),
    );
  }

  test("the zone map: what is live on each zone, its owner's verdict and queue, and the tasks that declared it, two reads", async () => {
    const t = setup();
    liveBoard(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const id = await t.open({ kind: "zones" });
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(t.reads().filter((r) => r.path === `${PREFIX}zone-owners`)).toHaveLength(1);
    expect(t.logged.filter((line) => line.startsWith(`page ${BOARD} zones: ok, 2 of 2 reads`))).toHaveLength(1);
    expect(view.state).toBe("content");
    expect(view.zone_owners).toEqual({ determined: true, seats: 3 });
    expect(view.tasks_read).toBe(true);
    const byId = Object.fromEntries(view.zones.rows.map((row: any) => [row.id, row]));
    // The riskiest first, then by name (CC-72).
    expect(view.zones.rows.map((row: any) => [row.id, row.resolution])).toEqual([
      ["infra", "stranger"],
      ["core", "member"],
      ["new", "unowned"],
      ["app", "member"],
      ["brand", "member"],
    ]);
    expect(byId.core).toMatchObject({ open: 1, waiting: 1, owner_zones: 2, owner_waiting: 1 });
    // Live first: the task holding the grant, then the one waiting, then the rest in the board's order.
    expect(byId.core.declared).toEqual({
      rows: [
        { task_id: "CC-2", title: "Writes the core", state: "In Progress", mode: "write", granted: true, waiting: false },
        { task_id: "CC-3", title: "Asks for the core", state: "In Progress", mode: "write", granted: false, waiting: true },
        { task_id: "CC-1", title: "Old work", state: "Done", mode: "write", granted: false, waiting: false },
      ],
      left_out: 0,
    });
    expect(byId.app).toMatchObject({ open: 1, waiting: 0, owner_zones: 2, owner_waiting: 1 });
    expect(byId.app.declared.rows).toEqual([{ task_id: "CC-2", title: "Writes the core", state: "In Progress", mode: "read", granted: true, waiting: false }]);
    expect(byId.infra).toMatchObject({ owner: "lee@elsewhere.com", open: 0, waiting: 1, owner_zones: 1, owner_waiting: 1 });
    expect(byId.new).toMatchObject({ owner: "TODO@example.com", open: 0, waiting: 0, declared: { rows: [], left_out: 0 } });
  });

  test("a zone declared by many tasks shows three, the live ones first, and says how many it left out", async () => {
    const t = setup();
    t.facts.zones.push(stubZone({ zone_id: "core", name: "The core" }));
    for (let n = 1; n <= 9; n++) {
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state: n === 9 ? "In Progress" : "Done", affected_zones: [{ id: "core", mode: "write" }], created_at: t.at(-1e6 + n) }));
    }
    t.facts.grants.set("CC-9", stubGrant(BOARD, { task_id: "CC-9", expires: t.at(3_600_000), zones: [{ id: "core", mode: "write" }] }));
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const id = await t.open({ kind: "zones" });
    await t.clock.advance(0);
    const declared = (await t.page(id)).zones.rows[0].declared;
    expect(declared.rows.map((row: any) => row.task_id)).toEqual(["CC-9", "CC-1", "CC-2"]);
    expect(declared.left_out).toBe(6);
  });

  test("until the reader has read the board's tasks, nothing is live and the page says so", async () => {
    const t = setup();
    liveBoard(t);
    await t.pair();
    const id = await t.open({ kind: "zones" });
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(view.tasks_read).toBe(false);
    expect(view.zones.rows.every((row: any) => row.open === 0 && row.waiting === 0 && row.declared.rows.length === 0)).toBe(true);
    // The reader's first read shows at the next page.view, with no read of the page's own.
    const revision = view.revision;
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const later = await t.page(id);
    expect(later.tasks_read).toBe(true);
    expect(later.revision).not.toBe(revision);
    expect(t.logged.filter((line) => line.startsWith(`page ${BOARD} zones:`))).toHaveLength(1);
  });

  test("whether owners are members, when the board cannot say: no identity service, no members, an older board, a refusal", async () => {
    const cases: [string, (t: Setup) => void, string][] = [
      ["no identity service", (t) => (t.facts.memberEmails = null), "This board has no identity service, so who belongs to it cannot be established from here."],
      ["no members", (t) => (t.facts.memberEmails = []), "This board knows no members for this organization, so whether an owner is one of them cannot be established. An organization always has at least one member, so this is a board that cannot answer rather than an empty one."],
      ["an older board", (t) => t.stub.next(`${PREFIX}zone-owners`, { status: 404, body: { error: "not found" } }), "This board did not answer whether its zone owners are members, so they are shown unchecked."],
      ["a refusal", (t) => t.stub.next(`${PREFIX}zone-owners`, { status: 403, body: { error: "Not for this key." } }), "Whether these owners are members could not be established: Not for this key."],
      ["another shape", (t) => t.stub.next(`${PREFIX}zone-owners`, { body: { determined: "yes" } }), "This board did not answer whether its zone owners are members, so they are shown unchecked."],
    ];
    for (const [name, arrange, reason] of cases) {
      const t = setup();
      liveBoard(t);
      arrange(t);
      await t.pair();
      const id = await t.open({ kind: "zones" });
      await t.clock.advance(0);
      const view = await t.page(id);
      expect({ name, state: view.state, owners: view.zone_owners }).toEqual({ name, state: "content", owners: { determined: false, reason } });
      // Every owner unchecked, the placeholder's too, as the console shows them (zone-owners.ts, resolutionOf).
      expect({ name, resolutions: view.zones.rows.map((row: any) => row.resolution) }).toEqual({ name, resolutions: Array(5).fill("unknown") });
      t.stub.stop();
    }
  });

  test("owners: one row per person, and one for the zones nobody owns, the most waiting first, with their zones and what waits on them", async () => {
    const t = setup();
    liveBoard(t);
    t.facts.zones.push(stubZone({ zone_id: "blank", name: "Blank", owner: "" }));
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const id = await t.open({ kind: "owners" });
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(t.logged.filter((line) => line.startsWith(`page ${BOARD} owners: ok, 2 of 2 reads`))).toHaveLength(1);
    expect(view.zone_owners).toEqual({ determined: true, seats: 3 });
    expect(view.owners.rows.map((row: any) => [row.owner, row.resolution, row.high_risk, row.zones.rows.length, row.waiting.rows.length])).toEqual([
      ["owner@example.com", "member", 1, 2, 1],
      ["lee@elsewhere.com", "stranger", 1, 1, 1],
      ["TODO@example.com", "unowned", 0, 1, 0],
      ["pat@example.com", "member", 0, 1, 0],
      ["", "unowned", 0, 1, 0],
    ]);
    expect(view.owners.rows[0].zones.rows).toEqual([
      { id: "app", name: "The app", risk: "medium", default_policy: "open", declared: 1, waiting: 0 },
      { id: "core", name: "The core", risk: "high", default_policy: "deny", declared: 3, waiting: 1 },
    ]);
    expect(view.owners.rows[0].waiting.rows).toEqual([
      { id: "REQ-1", task_id: "CC-3", task_title: "Asks for the core", zone_id: "core", zone_name: "The core", mode: "write", created_at: t.at(-5_000) },
    ]);
    expect(view.owners.left_out).toBe(0);
  });

  test("settings: the repository's mode, the failure policy, the PR policy and where a verifier looks, four reads, and the gates the tasks carry", async () => {
    const t = setup();
    liveBoard(t);
    t.facts.config = {
      mode: null,
      failure_policy: "reads",
      pr_policy: "on",
      pr_repo: "pow/cc-app",
      pr_credential: null,
      proof_config: { urls: [{ label: "Preview", url: "https://preview.example.com" }], notes: "Open the preview.\nThen the logs.", ci_required: ["build", "test"] },
    };
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const id = await t.open({ kind: "settings" });
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(t.logged.filter((line) => line.startsWith(`page ${BOARD} settings: ok, 4 of 4 reads`))).toHaveLength(1);
    expect(view.settings).toEqual({
      // Nobody chose: a board with zones is in governance.
      mode: { state: "read", mode: "governance", chosen: false },
      failure_policy: { state: "read", policy: "reads" },
      pr_policy: {
        state: "read",
        pr_open: true,
        github_repo: "pow/cc-app",
        credential: "CC_GITHUB_TOKEN",
        never: { rows: ["pr.merge", "pr.automerge", "trunk-push"], left_out: 0 },
      },
      // Where a verifier looks, by its label: the page carries no address.
      proof: { state: "read", url_labels: { rows: ["Preview"], left_out: 0 }, notes: "Open the preview.\nThen the logs.", ci_required: { rows: ["build", "test"], left_out: 0 } },
      gates: {
        state: "read",
        tasks: 4,
        counts: {
          rows: [
            { gate: "none", tasks: 1 },
            { gate: "visual review", tasks: 2 },
            { gate: "regression suite", tasks: 1 },
          ].sort((a, b) => b.tasks - a.tasks || a.gate.localeCompare(b.gate)),
          left_out: 0,
        },
      },
    });
    expect(JSON.stringify(view)).not.toContain("preview.example.com");
  });

  test("settings: a part the board refuses or has no route for says why, and the rest show; a board that cannot be read fails the page", async () => {
    const t = setup();
    t.stub.next(`${PREFIX}failure-policy`, { status: 403, body: { error: "The failure policy is for owners." } });
    t.stub.next(`${PREFIX}pr-policy`, { status: 404, body: { error: "not found" } });
    t.stub.next(`${PREFIX}proof-config`, { body: { urls: "none" } });
    await t.pair();
    const id = await t.open({ kind: "settings" });
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(view.state).toBe("content");
    expect(view.settings).toEqual({
      mode: { state: "read", mode: "memory", chosen: false },
      failure_policy: { state: "unread", message: "The failure policy is for owners." },
      pr_policy: { state: "unread", message: `${BOARD} has no pr-policy route to read.` },
      proof: { state: "unread", message: `${BOARD} answered in a shape this app cannot read.` },
      gates: { state: "unread", message: "The board's tasks have not been read yet, so how many carry each gate is unknown rather than zero." },
    });

    const down = setup();
    for (let i = 0; i < 3; i++) down.stub.next(`${PREFIX}mode`, { status: 503, body: { error: "down" } });
    await down.pair();
    const other = await down.open({ kind: "settings" });
    await down.clock.advance(MINUTE);
    expect((await down.page(other)).state).toBe("unreachable");
    down.stub.stop();
  });

  test("the zone map, its owners' page and the settings read again when the reader's read of the zones changes, and not otherwise", async () => {
    const t = setup();
    liveBoard(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.call("reader.follow", { follow: true });
    const zones = await t.open({ kind: "zones" });
    const owners = await t.open({ kind: "owners" });
    const settings = await t.open({ kind: "settings" });
    const pageReads = (kind: string) => t.logged.filter((message) => message.startsWith(`page ${BOARD} ${kind}:`)).length;
    for (let minute = 0; minute < 10; minute++) {
      if (minute === 2) t.facts.requests.push(stubRequest({ id: "REQ-9", task_id: "CC-4", zone_id: "infra", reason: "More." }));
      if (minute === 7) t.facts.zones.push(stubZone({ zone_id: "docs", name: "Docs" }));
      await t.clock.advance(MINUTE);
    }
    expect([pageReads("zones"), pageReads("owners"), pageReads("settings")]).toEqual([2, 2, 2]);
    // A request the reader read shows on the map and the owners' page with no read of theirs.
    const infra = (await t.page(zones)).zones.rows.find((row: any) => row.id === "infra");
    expect(infra.waiting).toBe(2);
    expect((await t.page(owners)).owners.rows[0].owner).toBe("lee@elsewhere.com");
    expect((await t.page(settings)).settings.mode).toEqual({ state: "read", mode: "governance", chosen: false });
    expect((await t.page(zones)).zones.rows).toHaveLength(6);
  });

  test("the fixtures of the zone map, its owners and the settings are page.view answers the core could write", () => {
    for (const name of ["zones", "owners", "settings"]) {
      const fixture = JSON.parse(readFileSync(join(import.meta.dir, "..", "..", "protocol", "fixtures", "page.view", `${name}.result.json`), "utf8"));
      expect({ name, problems: problems(MESSAGE_TYPES["page.view.result"]!, fixture) }).toEqual({ name, problems: [] });
      expect(fixture.result.view.place).toEqual({ kind: name });
      const revision = createHash("sha256").update(JSON.stringify(fixture.result.view)).digest("hex").slice(0, 16);
      expect({ name, revision: fixture.result.revision }).toEqual({ name, revision });
    }
  });

  test("the largest zone map, owners' page and settings page stay under 512 KiB", () => {
    const wide = (max: number) => "€".repeat(max);
    const many = (n: number, make: (i: number) => unknown) => Array.from({ length: n }, (_, i) => make(i));
    const at = "2026-12-11T18:00:00.123Z";
    const zone = () => ({
      id: wide(VIEW_TEXT.id),
      name: wide(PAGE_TEXT.name),
      risk: "high",
      owner: wide(PAGE_TEXT.person),
      default_policy: "deny",
      paths: { rows: many(PAGE_ROWS.zone_paths, () => wide(PAGE_TEXT.glob)), left_out: Number.MAX_SAFE_INTEGER },
      resolution: "stranger",
      open: Number.MAX_SAFE_INTEGER,
      waiting: Number.MAX_SAFE_INTEGER,
      owner_zones: Number.MAX_SAFE_INTEGER,
      owner_waiting: Number.MAX_SAFE_INTEGER,
      declared: {
        rows: many(PAGE_ROWS.zone_tasks, () => ({ task_id: wide(VIEW_TEXT.id), title: wide(VIEW_TEXT.title), state: wide(PAGE_TEXT.name), mode: "write", granted: true, waiting: true })),
        left_out: Number.MAX_SAFE_INTEGER,
      },
    });
    const owner = () => ({
      owner: wide(PAGE_TEXT.person),
      resolution: "stranger",
      high_risk: Number.MAX_SAFE_INTEGER,
      zones: { rows: many(PAGE_ROWS.owner_zones, () => ({ id: wide(VIEW_TEXT.id), name: wide(PAGE_TEXT.name), risk: "high", default_policy: "deny", declared: Number.MAX_SAFE_INTEGER, waiting: Number.MAX_SAFE_INTEGER })), left_out: 0 },
      waiting: { rows: many(PAGE_ROWS.owner_waiting, () => ({ id: wide(VIEW_TEXT.id), task_id: wide(VIEW_TEXT.id), task_title: wide(VIEW_TEXT.title), zone_id: wide(VIEW_TEXT.id), zone_name: wide(PAGE_TEXT.name), mode: "write", created_at: at })), left_out: 0 },
    });
    const owners = many(PAGE_ROWS.owners, owner);
    // The zones and the requests are capped across the page: the first owner takes them all.
    for (const row of owners.slice(1) as any[]) {
      row.zones.rows = [];
      row.waiting.rows = [];
    }
    const names = (n: number) => ({ rows: many(n, () => wide(PAGE_TEXT.name)), left_out: Number.MAX_SAFE_INTEGER });
    const settings = {
      mode: { state: "read", mode: "governance", chosen: true },
      failure_policy: { state: "unread", message: wide(500) },
      pr_policy: { state: "read", pr_open: true, github_repo: wide(PAGE_TEXT.name), credential: wide(PAGE_TEXT.name), never: names(PAGE_ROWS.never) },
      proof: { state: "read", url_labels: names(PAGE_ROWS.proof_urls), notes: wide(PAGE_TEXT.long), ci_required: names(PAGE_ROWS.ci_required) },
      gates: { state: "read", tasks: Number.MAX_SAFE_INTEGER, counts: { rows: many(PAGE_ROWS.gates, () => ({ gate: wide(PAGE_TEXT.name), tasks: Number.MAX_SAFE_INTEGER })), left_out: Number.MAX_SAFE_INTEGER } },
    };
    const zoneOwners = { determined: false, reason: wide(500), seats: Number.MAX_SAFE_INTEGER };
    for (const [kind, facts] of [
      ["zones", { zones: { rows: many(PAGE_ROWS.zones, zone), left_out: Number.MAX_SAFE_INTEGER }, zone_owners: zoneOwners, tasks_read: true }],
      ["owners", { owners: { rows: owners, left_out: Number.MAX_SAFE_INTEGER }, zone_owners: zoneOwners, tasks_read: true }],
      ["settings", { settings }],
    ] as const) {
      const view = {
        page: "page-999999999999999",
        board: `${"a".repeat(63)}/${"b".repeat(63)}`,
        place: { kind },
        state: "unreachable",
        updating: true,
        message: wide(500),
        last_ok_at: at,
        ...facts,
      };
      const answer = { id: Number.MAX_SAFE_INTEGER, result: { page: view.page, revision: "0123456789abcdef", view } };
      expect({ kind, problems: problems(MESSAGE_TYPES["page.view.result"]!, answer) }).toEqual({ kind, problems: [] });
      const bytes = new TextEncoder().encode(JSON.stringify(answer)).length;
      expect({ kind, under: bytes < PAGE_MAX_BYTES }).toEqual({ kind, under: true });
      // PROTOCOL.md states these figures; they move only when the caps do.
      expect({ kind, bytes }).toEqual({ kind, bytes: LARGEST_CC34_PAGES_BYTES[kind] });
    }
  });
});

/** The largest page.view answers of CC-34's pages, in bytes, as PROTOCOL.md states them. */
const LARGEST_CC34_PAGES_BYTES: Record<"zones" | "owners" | "settings", number> = { zones: 481_544, owners: 130_064, settings: 27_788 };

/** The largest page.view answer of a task, in bytes, cut to fit as PROTOCOL.md states it; CC-73: with a page of its overlaps. */
const LARGEST_TASK_PAGE_BYTES = 523_287;

/** How many of the files of what the board saw the largest task page keeps, as PROTOCOL.md states it (CC-51). */
const LARGEST_TASK_PAGE_PACKET_FILES = 1;

/** How many of its mentions, each at its length, the largest task page keeps, as PROTOCOL.md states it (CC-42). */
const LARGEST_TASK_PAGE_MENTIONS = 0;

/** The largest page.view answer of a plan, every part full, in bytes, as PROTOCOL.md states it (CC-30). */
const LARGEST_PLAN_PAGE_BYTES = 508_922;
