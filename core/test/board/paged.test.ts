// Every row, a page at a time (CC-72): the requests, the zones, the plans and a plan's items,
// each past the cut it had, through page.view's `list_page`, on a clock the tests move. And the
// console's card flags, from GET task-facts, on every row of the board's view and lists: read
// with the reader's own reads, so that nothing here reads more of the board.

import { afterEach, describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { type HeldPlan, planPageAt, planPages } from "../../src/board/page-view.ts";
import { Pages } from "../../src/board/pages.ts";
import { READER, Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, PAGE_ROWS } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, startStubBoard, stubGrant, stubPlan, stubPr, stubRequest, stubTask, stubZone } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_paged0123456789abcdef";
const MINUTE = 60_000;
const PREFIX = `/v1/${BOARD}/`;

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A core on a test clock, with pages, reading a stub board in this process. */
function setup() {
  const stub = startStubBoard({ [BOARD]: KEY });
  stubs.push(stub);
  const clock = new TestClock();
  const { runtime, sent } = testRuntime(clock, stub);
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
  const pair = () => call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] });
  const open = async (place: Record<string, string>) => (await call("page.open", { board: BOARD, place })).result.page as string;
  /** The page's view at `listPage`, or as it opens when none is given. */
  const view = async (page: string, listPage?: number) => {
    const answer = await call("page.view", listPage === undefined ? { page } : { page, list_page: listPage });
    expect(answer.error).toBeUndefined();
    return { ...answer.result.view, revision: answer.result.revision };
  };
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX));
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  return { stub, facts: stub.facts(), clock, call, pair, open, view, reads, at };
}

/** A list's rows, a page at a time, as [rows, left_out, from]. */
const shape = (list: { rows: unknown[]; left_out: number; from?: number }) => [list.rows.length, list.left_out, list.from];

describe("the requests, a page at a time", () => {
  test("every request on some page, those waiting first, with how many wait in all; a page past the last is the last, and turning reads nothing", async () => {
    const t = setup();
    for (let i = 0; i < 130; i++) {
      const waiting = i < 70;
      t.facts.requests.push(
        stubRequest({
          id: `REQ-${String(i).padStart(3, "0")}`,
          task_id: `CC-${i}`,
          zone_id: "core",
          reason: `Request ${i}.`,
          state: waiting ? "pending" : "approved",
          decided_by: waiting ? null : "owner@example.com",
          decided_at: waiting ? null : t.at(-i * 1_000),
          created_at: t.at(-i * 1_000),
        }),
      );
    }
    await t.pair();
    const id = await t.open({ kind: "requests" });
    await t.clock.advance(0);
    const first = await t.view(id);
    const reads = t.reads().length;
    const pages = [first, await t.view(id, 1), await t.view(id, 2)];
    expect(pages.map((page) => [...shape(page.requests), page.requests.pending])).toEqual([
      [60, 70, undefined, 70],
      [60, 70, 60, 70],
      [10, 120, 120, 70],
    ]);
    // Each once: the waiting ones, newest first, then the decided ones.
    const ids = pages.flatMap((page) => page.requests.rows.map((row: { id: string }) => row.id));
    expect(new Set(ids).size).toBe(130);
    expect(ids.slice(0, 70).every((id) => Number(id.slice(4)) < 70)).toBe(true);
    expect(pages[0]!.requests.rows[0].id).toBe("REQ-000");
    // Past the last: the last. Each page its own revision.
    expect((await t.view(id, 9)).requests).toEqual(pages[2]!.requests);
    expect(new Set(pages.map((page) => page.revision)).size).toBe(3);
    expect(t.reads().length).toBe(reads);
  });
});

describe("the zones, a page at a time", () => {
  test("every zone of the map on some page, the riskiest first, then by name, each owner's share counting the whole map", async () => {
    const t = setup();
    for (let i = 0; i < 130; i++) {
      t.facts.zones.push(stubZone({ zone_id: `zone-${i}`, name: `Zone ${i}`, owner: i % 2 ? "pat@example.com" : "owner@example.com" }));
    }
    // Last in the map, and the riskiest: first on the first page, whatever the map's order.
    t.facts.zones.push(stubZone({ zone_id: "release", name: "Release and signing", risk: "high" }));
    t.facts.zones.push(stubZone({ zone_id: "docs", name: "Docs", risk: "low" }));
    await t.pair();
    const id = await t.open({ kind: "zones" });
    await t.clock.advance(0);
    const reads = t.reads().length;
    const pages = [await t.view(id), await t.view(id, 1), await t.view(id, 2)];
    expect(pages.map((page) => shape(page.zones))).toEqual([
      [60, 72, undefined],
      [60, 72, 60],
      [12, 120, 120],
    ]);
    const ids = pages.flatMap((page) => page.zones.rows.map((row: { id: string }) => row.id));
    // Names compared as a person reads them: Zone 2 before Zone 10.
    expect(ids).toEqual(["release", ...Array.from({ length: 130 }, (_, i) => `zone-${i}`), "docs"]);
    expect(pages[2]!.zones.rows[0]).toMatchObject({ id: "zone-119", owner_zones: 65 });
    expect(t.reads().length).toBe(reads);
  });
});

describe("the plans, a page at a time", () => {
  test("every plan on some page, the active ones first", async () => {
    const t = setup();
    for (let i = 0; i < 120; i++) {
      t.facts.plans.push(stubPlan({ id: `P-${i + 1}`, title: `Plan ${i + 1}`, state: i % 4 === 0 ? "closed" : "active" }));
    }
    await t.pair();
    const id = await t.open({ kind: "plans" });
    await t.clock.advance(0);
    const pages = [await t.view(id), await t.view(id, 1), await t.view(id, 2)];
    expect(pages.map((page) => shape(page.plans))).toEqual([
      [50, 70, undefined],
      [50, 70, 50],
      [20, 100, 100],
    ]);
    const rows = pages.flatMap((page) => page.plans.rows as { id: string; state: string }[]);
    expect(new Set(rows.map((row) => row.id)).size).toBe(120);
    expect(rows.slice(0, 90).every((row) => row.state === "active")).toBe(true);
  });
});

/** A plan's view as GET plans/<id> answers it: `sizes[i]` items in phase i. */
function planOf(id: string, sizes: number[]) {
  return {
    id,
    title: "Every item",
    state: "active",
    outcome: null,
    rev: 1,
    goal: null,
    stage_gate: null,
    owner: "owner@example.com",
    created_by: "owner@example.com",
    current_phase: "phase-1",
    counts: { open: sizes.reduce((sum, size) => sum + size, 0), items: sizes.reduce((sum, size) => sum + size, 0) },
    not_yet: [],
    phases: sizes.map((size, p) => ({
      key: `phase-${p + 1}`,
      heading: `Phase ${p + 1}`,
      goal: null,
      items: Array.from({ length: size }, (_, i) => ({ key: `${p + 1}.${i + 1}`, ref: `${p + 1}.${i + 1}`, text: `Item ${p + 1}.${i + 1}`, state: "open", why: "", tasks: [] })),
      exit: [{ text: `Phase ${p + 1} is done.`, hash: null }],
      not_yet: [],
      complete: false,
    })),
    unplanned: [],
    holds: [],
    proposals: [],
  };
}

describe("a plan's items, a page at a time", () => {
  test("every item of every phase on some page, a phase going on from where the last page stopped, each saying where its own are", async () => {
    const t = setup();
    t.facts.planViews.set("P-1", planOf("P-1", [50, 50, 50]));
    await t.pair();
    const id = await t.open({ kind: "plan", id: "P-1" });
    await t.clock.advance(0);
    const reads = t.reads().length;
    const pages = [await t.view(id), await t.view(id, 1), await t.view(id, 2)];
    const phases = (page: any) =>
      page.plan.phases.rows.map((phase: any) => [phase.key, phase.items.rows.length, phase.items.left_out, phase.items.from]);
    expect(pages.map(phases)).toEqual([
      [
        ["phase-1", 50, 0, undefined],
        ["phase-2", 10, 40, undefined],
      ],
      [
        ["phase-2", 40, 10, 10],
        ["phase-3", 20, 30, undefined],
      ],
      [["phase-3", 30, 20, 20]],
    ]);
    expect(pages.map((page) => [page.plan.item_pages, page.plan.phases.left_out])).toEqual([
      [{ at: 0, of: 3, from: 0, items: 150 }, 1],
      [{ at: 1, of: 3, from: 60, items: 150 }, 1],
      [{ at: 2, of: 3, from: 120, items: 150 }, 2],
    ]);
    // Every item once, in the plan's order.
    const refs = pages.flatMap((page) => page.plan.phases.rows.flatMap((phase: any) => phase.items.rows.map((item: any) => item.ref)));
    expect(refs).toEqual([1, 2, 3].flatMap((p) => Array.from({ length: 50 }, (_, i) => `${p}.${i + 1}`)));
    // A phase's exit criteria on each page it is on; the rest of the plan on every page.
    expect(pages[1]!.plan.phases.rows[0].exit.rows).toEqual([{ text: "Phase 2 is done." }]);
    expect((await t.view(id, 7)).plan).toEqual(pages[2]!.plan);
    expect(t.reads().length).toBe(reads);
  });

  test("a plan of one page says no page; its first page is the plan's page as it opens", async () => {
    const t = setup();
    t.facts.planViews.set("P-1", planOf("P-1", [3, 0, 2]));
    await t.pair();
    const id = await t.open({ kind: "plan", id: "P-1" });
    await t.clock.advance(0);
    const first = await t.view(id);
    expect(first.plan.item_pages).toBeUndefined();
    expect(first.plan.phases.rows.map((phase: any) => shape(phase.items))).toEqual([
      [3, 0, undefined],
      [0, 0, undefined],
      [2, 0, undefined],
    ]);
    expect(await t.view(id, 0)).toEqual(first);
    expect(await t.view(id, 3)).toEqual(first);
  });

  test("the pages: at most 12 phases and 60 items each; a phase of no item takes its place and no room; a plan of no phase has one page", () => {
    const phase = (items: number) => ({ key: "", heading: "", complete: false, exit: [], not_yet: [], items: Array.from({ length: items }, () => ({})) }) as never;
    const runs = (sizes: number[]) => planPages(sizes.map(phase)).map((page) => [page.from, page.phases.map((run) => [run.from, run.count])]);
    expect(runs([])).toEqual([[0, []]]);
    // Exactly a page of items, then a phase of none: it goes on the same page; the next with items, on the next.
    expect(runs([60, 0, 1])).toEqual([
      [0, [[0, 60], [0, 0]]],
      [60, [[0, 1]]],
    ]);
    // Twenty phases of none: twelve, then eight.
    expect(runs(Array.from({ length: 20 }, () => 0)).map(([from, run]) => [from, (run as unknown[]).length])).toEqual([
      [0, 12],
      [0, 8],
    ]);
    // Thirteen phases of five: twelve on the first page, sixty items; the thirteenth on the next.
    expect(runs(Array.from({ length: 13 }, () => 5)).map(([from, run]) => [from, (run as unknown[]).length])).toEqual([
      [0, 12],
      [60, 1],
    ]);
    // One phase of 150: three pages of it.
    expect(runs([150])).toEqual([
      [0, [[0, 60]]],
      [60, [[60, 60]]],
      [120, [[120, 30]]],
    ]);
  });

  test("each page caps the exit criteria and the not-yet across its own phases, in their order", () => {
    const held: HeldPlan = {
      id: "P-1",
      title: "",
      state: "active",
      stage_gate: "advise",
      counts: {} as never,
      not_yet: { rows: [], left_out: 0 },
      phases: Array.from({ length: 14 }, (_, p) => ({
        key: `phase-${p}`,
        heading: "",
        complete: false,
        exit: Array.from({ length: 3 }, (_, i) => ({ text: `${p}.${i}` })),
        not_yet: Array.from({ length: 2 }, (_, i) => `${p}.${i}`),
        items: [],
      })),
      unplanned: { rows: [], left_out: 0 },
      holds: { rows: [], left_out: 0 },
      proposals: { rows: [], left_out: 0 },
      decided: { rows: [], left_out: 0 },
      revisions: { rows: [], left_out: 0 },
    };
    const exits = (page: number) => planPageAt(held, page).phases.rows.map((phase) => [phase.exit.rows.length, phase.not_yet.rows.length]);
    // Twelve phases on the first page: 20 exit criteria and 12 not-yet among them, the first phases first.
    expect(exits(0)).toEqual([[3, 2], [3, 2], [3, 2], [3, 2], [3, 2], [3, 2], [2, 0], [0, 0], [0, 0], [0, 0], [0, 0], [0, 0]]);
    // The next page starts its own room.
    expect(exits(1)).toEqual([
      [3, 2],
      [3, 2],
    ]);
    expect(planPageAt(held, 1).item_pages).toEqual({ at: 1, of: 2, from: 0, items: 0 });
    expect(PAGE_ROWS.phases).toBe(12);
  });
});

describe("the console's card flags, from the reader's own reads", () => {
  test("board.view's and board.list's rows carry them, with the merged chip, and asking for them reads nothing more", async () => {
    const t = setup();
    t.facts.tasks.push(
      stubTask(BOARD, { id: "CC-60", title: "Merged", state: "In Review" }),
      stubTask(BOARD, { id: "CC-61", title: "Two open, the record behind", state: "In Progress", owner: "agent" }),
      stubTask(BOARD, { id: "CC-62", title: "Nothing to flag", state: "In Progress", owner: "agent" }),
    );
    t.facts.grants.set("CC-61", stubGrant(BOARD, { task_id: "CC-61", expires: t.at(-MINUTE) }));
    t.facts.prs.push(
      stubPr({ task_id: "CC-60", number: 1, title: "CC-60", state: "MERGED", verified: true }),
      stubPr({ task_id: "CC-61", number: 2, title: "CC-61", state: "OPEN" }),
      stubPr({ task_id: "CC-61", number: 3, title: "CC-61", state: "DRAFT" }),
    );
    t.facts.metas.push({ task_id: "CC-61", base_sha: null, record_state: "Todo", record_owner: null, record_seen_at: null });
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    // The task facts ride the next full read that reads neither zones nor plans (CC-35).
    await t.clock.advance(READER.everyMs);
    expect(t.reads().filter((r) => r.path === `${PREFIX}task-facts`)).toHaveLength(1);
    const reads = t.reads().length;
    const view = (await t.call("board.view", { board: BOARD, in_progress_rows: 150, in_review_rows: 150 })).result.view;
    const flags = (rows: { id: string; signals?: string[]; open_prs?: number }[]) => rows.map((row) => [row.id, row.signals, row.open_prs]);
    expect(flags(view.in_review.rows)).toEqual([["CC-60", ["merged"], undefined]]);
    expect(flags(view.in_progress.rows)).toEqual([
      ["CC-61", ["diverges"], 2],
      ["CC-62", undefined, undefined],
    ]);
    const list = (await t.call("board.list", { board: BOARD, filters: { merged: true } })).result.list;
    expect(list.stats.merged).toBe(1);
    expect(Object.values(list.columns).flatMap((column: any) => column.rows.map((row: any) => row.id))).toEqual(["CC-60"]);
    const all = (await t.call("board.list", { board: BOARD })).result.list;
    expect(flags(all.columns.in_progress.rows)).toEqual(flags(view.in_progress.rows));
    // The grant's expiry, for the app to say it expired by its own clock.
    expect(all.columns.in_progress.rows.find((row: any) => row.id === "CC-61").grant).toEqual({ state: "granted", expires: t.at(-MINUTE - READER.everyMs) });
    await t.clock.settle();
    expect(t.reads().length).toBe(reads);
  });

  test("in ten minutes the task facts are read twice, as before: once a full read that reads neither zones nor plans, never sooner than five minutes", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-60", title: "Merged", state: "In Review" }));
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    for (let minute = 0; minute < 10; minute++) {
      await t.clock.advance(MINUTE);
      await t.call("board.list", { board: BOARD, pages: { in_review: minute } });
      await t.call("board.view", { board: BOARD });
    }
    const times = t.reads()
      .filter((r) => r.path === `${PREFIX}task-facts`)
      .map((r) => r.at);
    expect(times).toHaveLength(2);
    expect(times[1]! - times[0]!).toBeGreaterThanOrEqual(READER.configEveryMs);
  });
});

describe("the fixtures", () => {
  /** page.view's answer of `page` at `listPage`, as the fixture `name` under page.view/ holds it, and its revision its view's. */
  async function holds(name: string, t: ReturnType<typeof setup>, page: string, listPage: number) {
    const answer = await t.call("page.view", { page, list_page: listPage });
    const path = join(import.meta.dir, "..", "..", "protocol", "fixtures", "page.view", `${name}.result.json`);
    const fixture = JSON.parse(readFileSync(path, "utf8"));
    expect(problems(MESSAGE_TYPES["page.view.result"]!, fixture)).toEqual([]);
    expect(fixture.result.view).toEqual(answer.result.view);
    const revision = createHash("sha256").update(JSON.stringify(fixture.result.view)).digest("hex").slice(0, 16);
    expect(fixture.result.revision).toBe(revision);
  }

  test("page.view's requests fixture is the second page the core builds of 61 requests, 40 of them waiting", async () => {
    const t = setup();
    for (let i = 0; i < 61; i++) {
      const waiting = i < 40;
      t.facts.requests.push(
        stubRequest({
          id: `REQ-${i + 1}`,
          task_id: `CC-${i + 1}`,
          zone_id: "release",
          reason: waiting ? "It signs the app." : "It moved the notarizing step.",
          state: waiting ? "pending" : "approved",
          decided_by: waiting ? null : "owner@example.com",
          decided_at: waiting ? null : t.at(-(i + 1) * MINUTE),
          created_at: t.at(-(i + 2) * MINUTE),
        }),
      );
    }
    t.facts.zones.push(stubZone({ zone_id: "release", name: "Release and signing", risk: "high" }));
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-61", title: "Notarize in the release script", state: "Done" }));
    await t.pair();
    // The reader's tasks and zones name the request's task and zone, and the zone's owner.
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const id = await t.open({ kind: "requests" });
    await t.clock.advance(0);
    await holds("requests", t, id, 1);
  });

  test("page.view's plan-pages fixture is the second page the core builds of a plan whose one phase has 61 items", async () => {
    const t = setup();
    t.facts.planViews.set("P-2", planOf("P-2", [61]));
    await t.pair();
    const id = await t.open({ kind: "plan", id: "P-2" });
    await t.clock.advance(0);
    await holds("plan-pages", t, id, 1);
  });
});
