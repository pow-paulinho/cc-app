// The task page complete (CC-73): a pull request linked only where its address is that
// number's pull request of the board's repository on github.com; the board's overlaps for the
// task, read after the page; every file, related task and a file's tasks, a page at a time; and
// the overlaps the intake's and the scoping's answers name. Against the stub board, which
// answers each as the board's routes do.

import { afterAll, afterEach, describe, expect, test } from "bun:test";
import { BoardClient } from "../../src/board/client.ts";
import { overlapRowsFrom, overlapsFrom, prUrlsFrom, type TaskPage, windowOf, windowStart } from "../../src/board/page-view.ts";
import { Pages, PR_LINKS } from "../../src/board/pages.ts";
import { Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import { Writes } from "../../src/board/writes.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { HISTORY_ROWS, MESSAGE_TYPES, OVERLAP_PATHS, PAGE_ROWS, RELATED_READ, TASK_PAGE_ROWS, WINDOW_ROWS } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { overlapsOf, type StubBoard, type StubRelated, startStubBoard, stubPr, stubTask } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_tasklinks0123456789abcdef";
const PREFIX = `/v1/${BOARD}/`;

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A core on a test clock, reading a stub board in this process, with its pages. */
function setup() {
  const stub = startStubBoard({ [BOARD]: KEY });
  stubs.push(stub);
  const clock = new TestClock();
  const { runtime, sent, logged } = testRuntime(clock, stub);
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
  const open = async (place: Record<string, unknown>): Promise<string> => (await call("page.open", { board: BOARD, place })).result.page;
  const page = async (id: string): Promise<Record<string, any>> => (await call("page.view", { page: id })).result.view;
  const task = async (id: string): Promise<TaskPage> => (await page(id)).task as TaskPage;
  const more = async (id: string, part: string, from?: number): Promise<string> =>
    (await call("page.more", from === undefined ? { page: id, part } : { page: id, part, from })).result.outcome;
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX)).map((request) => request.path.slice(PREFIX.length));
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  return { stub, facts: stub.facts(), clock, sent, logged, pages, call, pair, open, page, task, more, reads, at };
}

describe("a pull request's link (CC-73)", () => {
  /** CC-7 with four pull requests: the board's own, one of another repository, one off github.com, and one whose number is not its address's. */
  function prs(t: ReturnType<typeof setup>) {
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-7", title: "Links", state: "In Review" }));
    t.facts.prs.push(
      stubPr({ task_id: "CC-7", number: 41, title: "CC-7: the board's own" }),
      stubPr({ task_id: "CC-7", number: 40, title: "CC-7: another repository", url: "https://github.com/someone/else/pull/40" }),
      stubPr({ task_id: "CC-7", number: 39, title: "CC-7: off github.com", url: "https://git.example.com/pow/cc-app/pull/39" }),
      stubPr({ task_id: "CC-7", number: 38, title: "CC-7: another number", url: "https://github.com/pow/cc-app/pull/12" }),
      stubPr({ task_id: "CC-7", number: 37, title: "CC-7: with a query", url: "https://github.com/pow/cc-app/pull/37?tab=files" }),
    );
  }

  test("links only the pull request whose address is its number's of the board's repository, on github.com, and names the repository", async () => {
    const t = setup();
    prs(t);
    t.facts.config.pr_repo = "pow/cc-app";
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-7" });
    await t.clock.advance(0);
    expect(t.reads().filter((path) => path === "pr-policy")).toHaveLength(1);
    const task = await t.task(id);
    expect(task.repo).toBe("pow/cc-app");
    expect(task.prs.rows.map((pr) => [pr.number, pr.linked ?? false])).toEqual([
      [41, true],
      [40, false],
      [39, false],
      [38, false],
      [37, false],
    ]);
    // No address leaves the core: the app builds the link from the repository and the number.
    expect(JSON.stringify(await t.page(id))).not.toContain("https://");
    // The log names the read, never the repository.
    expect(t.logged.some((line) => /^page pow\/cc-app pr-policy \(links\): ok, \d+ ms$/.test(line))).toBe(true);
  });

  test("a board that names no repository, or one GitHub could not have, links none", async () => {
    for (const repo of [null, "not a repository"]) {
      const t = setup();
      prs(t);
      t.facts.config.pr_repo = repo;
      await t.pair();
      const id = await t.open({ kind: "task", id: "CC-7" });
      await t.clock.advance(0);
      const task = await t.task(id);
      expect(task.repo).toBeUndefined();
      expect(task.prs.rows.some((pr) => pr.linked)).toBe(false);
    }
  });

  test("no pull request on github.com, no read of the board's repository", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-8", title: "Elsewhere", state: "In Review" }));
    t.facts.prs.push(stubPr({ task_id: "CC-8", number: 3, title: "CC-8", url: "https://git.example.com/pow/cc-app/pull/3" }));
    t.facts.config.pr_repo = "pow/cc-app";
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-8" });
    await t.clock.advance(0);
    expect(t.reads()).not.toContain("pr-policy");
    expect((await t.task(id)).prs.rows[0]?.linked).toBeUndefined();
  });

  test("the repository is read once in ten minutes for every page, at once after the board's PR policy is written, and a refusal links none", async () => {
    const t = setup();
    prs(t);
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-9", title: "Another", state: "In Review" }));
    t.facts.prs.push(stubPr({ task_id: "CC-9", number: 50, title: "CC-9" }));
    t.facts.config.pr_repo = "pow/cc-app";
    await t.pair();
    const first = await t.open({ kind: "task", id: "CC-7" });
    const second = await t.open({ kind: "task", id: "CC-9" });
    await t.clock.advance(0);
    const policy = () => t.reads().filter((path) => path === "pr-policy").length;
    // Two pages took twelve requests of the minute: the repository is read only while the room
    // beyond the pages' share has their five to spare, so it keeps no page opened next waiting.
    // Their pull requests are text meanwhile.
    expect(t.reads()).toHaveLength(12);
    expect(policy()).toBe(0);
    expect((await t.task(second)).prs.rows[0]?.linked).toBeUndefined();
    const third = await t.open({ kind: "plans" });
    await t.clock.advance(0);
    expect((await t.page(third)).state).toBe("content");
    expect(policy()).toBe(0);
    // Once the minute's requests age, it goes.
    await t.clock.advance(60_000);
    await t.clock.advance(0);
    expect(policy()).toBe(1);
    expect((await t.task(second)).prs.rows[0]?.linked).toBe(true);
    // The repository changes on the board: the pages link to the old one until ten minutes on.
    t.facts.config.pr_repo = "pow/elsewhere";
    await t.clock.advance(PR_LINKS.everyMs - 1_000);
    await t.page(first);
    await t.clock.advance(0);
    expect(policy()).toBe(1);
    await t.clock.advance(1_000);
    await t.page(first);
    await t.clock.advance(0);
    expect(policy()).toBe(2);
    expect((await t.task(first)).prs.rows.some((pr) => pr.linked)).toBe(false);
    // The PR policy written from this Mac, as board.write tells the pages a write it did: read
    // again at once, as the page is next read.
    t.facts.config.pr_repo = "pow/cc-app";
    t.stub.next(`${PREFIX}pr-policy`, { status: 403, body: { error: "This key may not read the PR policy." } }, undefined, "GET");
    t.pages.wrote(BOARD, undefined, undefined, "settings.pr_policy");
    await t.page(first);
    await t.clock.advance(0);
    expect(policy()).toBe(3);
    expect((await t.task(first)).repo).toBeUndefined();
    expect(t.logged.some((line) => /^page pow\/cc-app pr-policy \(links\): refused, \d+ ms$/.test(line))).toBe(true);
  });
});

describe("a task's overlaps (CC-73)", () => {
  /** CC-20 expects two files; CC-21 expects one of them, CC-22 touched the folder of the other, CC-23 is Done, CC-24 expects neither. */
  function overlapping(t: ReturnType<typeof setup>) {
    t.facts.tasks.push(
      stubTask(BOARD, { id: "CC-20", title: "The page", state: "Todo", expected_files: ["app/Sources/Page.swift", "core/src/board/pages.ts"] }),
      stubTask(BOARD, { id: "CC-21", title: "The other page", state: "In Progress", expected_files: ["app/Sources/Page.swift"] }),
      stubTask(BOARD, { id: "CC-22", title: "The board", state: "In Review" }),
      stubTask(BOARD, { id: "CC-23", title: "Done long ago", state: "Done", expected_files: ["app/Sources/Page.swift"] }),
      stubTask(BOARD, { id: "CC-24", title: "Elsewhere", state: "Todo", expected_files: ["README.md"] }),
    );
    t.facts.files.push({ task_id: "CC-22", path: "core/src/board/pages.ts", status: "M", source: "diff", recorded_at: t.at(-1_000) });
  }

  test("read after the page, the board's order and words: each task, its state, the task's paths it meets and how", async () => {
    const t = setup();
    overlapping(t);
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-20" });
    await t.clock.advance(0);
    expect(t.reads()).toContain("tasks/CC-20/overlaps");
    expect((await t.task(id)).overlaps).toEqual({
      state: "read",
      rows: {
        rows: [
          { task_id: "CC-21", title: "The other page", state: "In Progress", paths: { rows: ["app/Sources/Page.swift"], left_out: 0 }, how: "expected" },
          { task_id: "CC-22", title: "The board", state: "In Review", paths: { rows: ["core/src/board/pages.ts"], left_out: 0 }, how: "touched" },
        ],
        left_out: 0,
      },
    });
    expect(t.logged.some((line) => /^page pow\/cc-app task \(overlaps\): ok, \d+ ms$/.test(line))).toBe(true);
    for (const line of t.logged) expect(line).not.toContain("Page.swift");
  });

  test("unread until then; none for a task that expects no files, which the board is not asked", async () => {
    const t = setup();
    overlapping(t);
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-22" });
    expect((await t.page(id)).task).toBeUndefined();
    await t.clock.advance(0);
    expect(t.reads()).not.toContain("tasks/CC-22/overlaps");
    expect((await t.task(id)).overlaps).toEqual({ state: "read", rows: { rows: [], left_out: 0 } });
  });

  test("asked again after each full read, not with its parts; a refusal, a board without the route and no answer say so in the board's words", async () => {
    const t = setup();
    overlapping(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const id = await t.open({ kind: "task", id: "CC-20" });
    await t.clock.advance(0);
    const asked = () => t.reads().filter((path) => path === "tasks/CC-20/overlaps").length;
    expect(asked()).toBe(1);
    // A minute on, its parts alone: no overlaps.
    await t.clock.advance(61_000);
    await t.page(id);
    await t.clock.advance(0);
    expect(asked()).toBe(1);
    // The task changes: a full read, and its overlaps again, which the board refuses.
    t.stub.next(`${PREFIX}tasks/CC-20/overlaps`, { status: 403, body: { error: "This key may not read overlaps." } });
    const task = t.facts.tasks.find((candidate) => candidate.id === "CC-20")!;
    task.updated_at = t.at(0);
    task.title = "The page, changed";
    await t.clock.advance(2 * 60_000);
    await t.page(id);
    await t.clock.advance(0);
    expect(asked()).toBe(2);
    expect((await t.task(id)).overlaps).toEqual({ state: "failed", message: "This key may not read overlaps." });
    // A board older than the route.
    const older = setup();
    overlapping(older);
    older.stub.next(`${PREFIX}tasks/CC-20/overlaps`, { status: 404, body: { error: "Not found" } });
    await older.pair();
    const page = await older.open({ kind: "task", id: "CC-20" });
    await older.clock.advance(0);
    expect((await older.task(page)).overlaps).toEqual({ state: "failed", message: "pow/cc-app has no overlaps route to read." });
    // An answer in another shape.
    const odd = setup();
    overlapping(odd);
    odd.stub.next(`${PREFIX}tasks/CC-20/overlaps`, { body: { overlaps: "none" } });
    await odd.pair();
    const third = await odd.open({ kind: "task", id: "CC-20" });
    await odd.clock.advance(0);
    expect((await odd.task(third)).overlaps).toEqual({ state: "failed", message: "pow/cc-app answered overlaps in a shape this app cannot read." });
  });

  test("past a page, a page of them at a time, each with its first paths and how many more", async () => {
    const t = setup();
    const expected = Array.from({ length: 6 }, (_, i) => `src/f${i}.ts`);
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-1", title: "Wide", state: "Todo", expected_files: expected }));
    for (let i = 0; i < 23; i++) t.facts.tasks.push(stubTask(BOARD, { id: `CC-${100 + i}`, title: `Other ${i}`, state: "Todo", expected_files: expected }));
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-1" });
    await t.clock.advance(0);
    const first = (await t.task(id)).overlaps;
    if (first?.state !== "read") throw new Error("not read");
    expect(first.rows.rows).toHaveLength(WINDOW_ROWS.overlaps);
    expect(first.rows.left_out).toBe(23 - WINDOW_ROWS.overlaps);
    expect(first.rows.from).toBeUndefined();
    expect(first.rows.rows[0]).toMatchObject({ task_id: "CC-100", paths: { rows: expected.slice(0, OVERLAP_PATHS), left_out: 6 - OVERLAP_PATHS } });
    expect(await t.more(id, "overlaps", 22)).toBe("shown");
    const last = (await t.task(id)).overlaps;
    if (last?.state !== "read") throw new Error("not read");
    expect(last.rows).toMatchObject({ from: 20, left_out: 20 });
    expect(last.rows.rows.map((row) => row.task_id)).toEqual(["CC-120", "CC-121", "CC-122"]);
    // Past the last page: the last page.
    expect(await t.more(id, "overlaps", 900)).toBe("shown");
    expect((await t.task(id)).overlaps).toEqual(last);
    // No read for any of it.
    expect(t.reads().filter((path) => path.endsWith("/overlaps"))).toHaveLength(1);
  });

  test("the rows the board's answer gives, each once, the task itself left out, in the board's order", () => {
    expect(
      overlapRowsFrom(
        [
          { task_id: "CC-2", title: "  Two\nlines ", state: "Todo", paths: ["a", 3, "b", "c"], how: "touched" },
          { task_id: "CC-1", title: "Itself", state: "Todo", paths: ["a"], how: "expected" },
          { task_id: "CC-2", title: "Again", state: "Todo", paths: [], how: "expected" },
          { task_id: "", title: "No id", state: "Todo", paths: [], how: "expected" },
          { task_id: "CC-3", title: "Odd how", state: "In Review", paths: ["a"], how: "wrote" },
          "not a row",
        ],
        "CC-1",
      ),
    ).toEqual([
      { task_id: "CC-2", title: "Two lines", state: "Todo", paths: { rows: ["a", "b"], left_out: 1 }, how: "touched" },
      { task_id: "CC-3", title: "Odd how", state: "In Review", paths: { rows: ["a"], left_out: 0 }, how: "expected" },
    ]);
    expect(overlapsFrom({ overlaps: [] }, "CC-1")).toEqual({ state: "read", rows: { rows: [], left_out: 0 } });
    expect(overlapsFrom({ overlap: [] }, "CC-1")).toBeNull();
    expect(overlapsFrom([], "CC-1")).toBeNull();
  });

  test("the stub's overlaps are the board's: open tasks only, a folder meets what is under it, by id with numbers by their value", () => {
    const t = setup();
    t.facts.tasks.push(
      stubTask(BOARD, { id: "CC-10", title: "Ten", state: "Todo", expected_files: ["src/billing/"] }),
      stubTask(BOARD, { id: "CC-9", title: "Nine", state: "Triage", expected_files: ["src/billing/charge.ts"] }),
      stubTask(BOARD, { id: "CC-11", title: "Eleven", state: "Canceled", expected_files: ["src/billing/charge.ts"] }),
    );
    expect(overlapsOf(t.facts, "CC-1", ["src/billing/charge.ts"])).toEqual([
      { task_id: "CC-9", title: "Nine", state: "Triage", paths: ["src/billing/charge.ts"], how: "expected" },
      { task_id: "CC-10", title: "Ten", state: "Todo", paths: ["src/billing/charge.ts"], how: "expected" },
    ]);
    expect(overlapsOf(t.facts, "CC-1", [])).toEqual([]);
  });
});

describe("every row, a page at a time (CC-73)", () => {
  test("a task of 250 files shows each, a hundred at a time, with no read", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-3", title: "Wide", state: "In Review" }));
    for (let i = 0; i < 250; i++) t.facts.files.push({ task_id: "CC-3", path: `src/f${String(i).padStart(3, "0")}.ts`, status: "M", source: "diff", recorded_at: t.at(0) });
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-3" });
    await t.clock.advance(0);
    const reads = t.reads().length;
    const first = (await t.task(id)).files;
    expect(first.rows).toHaveLength(PAGE_ROWS.files);
    expect(first).toMatchObject({ left_out: 150 });
    expect(first.from).toBeUndefined();
    expect(await t.more(id, "files", 100)).toBe("shown");
    expect((await t.task(id)).files).toMatchObject({ from: 100, left_out: 150 });
    expect(await t.more(id, "files", 250)).toBe("shown");
    const last = (await t.task(id)).files;
    expect(last).toMatchObject({ from: 200, left_out: 200 });
    expect(last.rows.map((file) => file.path)).toEqual(Array.from({ length: 50 }, (_, i) => `src/f${200 + i}.ts`));
    expect(await t.more(id, "files", 0)).toBe("shown");
    expect((await t.task(id)).files).toEqual(first);
    expect(t.reads()).toHaveLength(reads);
  });

  test("ten related tasks, five at a time; page.more on a list the page does not hold says none", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-50", title: "The task page", state: "In Review" }));
    const related: StubRelated[] = Array.from({ length: 12 }, (_, i) => ({ task_id: `CC-${60 + i}`, title: `Related ${i}`, state: "Done", score: 1 - i / 100, shared: [], why: null, via: ["words"] }));
    t.facts.related.set("CC-50", related);
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-50" });
    // Not read yet: no list to show a page of.
    expect(await t.more(id, "related", 5)).toBe("none");
    await t.clock.advance(0);
    expect(t.reads()).toContain(`related?q=The%20task%20page&task=CC-50&limit=${RELATED_READ}`);
    const first = (await t.task(id)).related;
    if (first.state !== "read") throw new Error("not read");
    expect(first.rows.rows).toHaveLength(TASK_PAGE_ROWS.related);
    expect(first.rows.left_out).toBe(RELATED_READ - TASK_PAGE_ROWS.related);
    expect(await t.more(id, "related", 5)).toBe("shown");
    const second = (await t.task(id)).related;
    if (second.state !== "read") throw new Error("not read");
    expect(second.rows.from).toBe(5);
    expect(second.rows.rows.map((row) => row.task_id)).toEqual(["CC-65", "CC-66", "CC-67", "CC-68", "CC-69"]);
    expect(await t.more(id, "tasks", 40)).toBe("none");
  });

  test("a file of 90 tasks shows each, forty at a time", async () => {
    const t = setup();
    for (let i = 0; i < 90; i++) {
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${200 + i}`, title: `Task ${i}`, state: "Done", updated_at: t.at(-i * 1_000) }));
      t.facts.files.push({ task_id: `CC-${200 + i}`, path: "core/src/board/pages.ts", status: "M", source: "diff", recorded_at: t.at(-i * 1_000) });
    }
    await t.pair();
    const id = await t.open({ kind: "file", path: "core/src/board/pages.ts" });
    await t.clock.advance(0);
    const first = (await t.page(id)).file.tasks;
    expect(first.rows).toHaveLength(HISTORY_ROWS.file_tasks);
    expect(first.left_out).toBe(90 - HISTORY_ROWS.file_tasks);
    expect(await t.more(id, "tasks", 80)).toBe("shown");
    const last = (await t.page(id)).file.tasks;
    expect(last).toMatchObject({ from: 80, left_out: 80 });
    expect(last.rows).toHaveLength(10);
    expect(await t.more(id, "files", 100)).toBe("none");
  });

  test("a window: pages of a size from the first, the last when past the end, a list of one page whole", () => {
    const list = { rows: Array.from({ length: 25 }, (_, i) => i), left_out: 0 };
    expect(windowOf(list, 0, 10)).toEqual({ rows: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], left_out: 15 });
    expect(windowOf(list, 13, 10)).toEqual({ rows: [10, 11, 12, 13, 14, 15, 16, 17, 18, 19], left_out: 15, from: 10 });
    expect(windowOf(list, 99, 10)).toEqual({ rows: [20, 21, 22, 23, 24], left_out: 20, from: 20 });
    expect(windowOf({ rows: [1, 2], left_out: 0 }, 99, 10)).toEqual({ rows: [1, 2], left_out: 0 });
    expect(windowStart(0, 5, 10)).toBe(0);
    expect(windowStart(30, 30, 10)).toBe(20);
  });

  test("a pull request's address, by its number, kept from the dossier", () => {
    expect(
      prUrlsFrom({ prs: [{ number: 4, url: "https://github.com/pow/cc-app/pull/4" }, { number: 4, url: "https://elsewhere" }, { number: "5", url: "x" }, { number: 6 }] }),
    ).toEqual(new Map([[4, "https://github.com/pow/cc-app/pull/4"]]));
    expect(prUrlsFrom(null)).toEqual(new Map());
  });
});

describe("the overlaps an intake's and a scoping's answers name (CC-73)", () => {
  const stub = startStubBoard({ [BOARD]: KEY });
  afterAll(() => stub.stop());
  const facts = stub.facts();
  const board = { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY };
  const runtime: Runtime = { fetch: (url, init) => fetch(url, init), now: () => Date.now(), monotonic: () => performance.now(), sleep, log: () => {} };
  const writes = new Writes(runtime, new BoardClient(runtime));

  test("a scoping names the open tasks that expect or touched the files the task expects", async () => {
    facts.tasks.length = 0;
    facts.tasks.push(
      stubTask(BOARD, { id: "CC-3", title: "Read the board", state: "Triage", expected_files: ["core/src/board/reader.ts"] }),
      stubTask(BOARD, { id: "CC-4", title: "The reader", state: "In Progress", expected_files: ["core/src/board/"] }),
    );
    const done = await writes.send(board, "task.scope", { task: "CC-3", goal: "Reads the board." }, new AbortController().signal);
    expect(done).toEqual({
      status: "done",
      task: "CC-3",
      overlaps: { rows: [{ task_id: "CC-4", title: "The reader", state: "In Progress", paths: { rows: ["core/src/board/reader.ts"], left_out: 0 }, how: "expected" }], left_out: 0 },
    });
    // None: nothing said.
    facts.tasks.pop();
    expect(await writes.send(board, "task.scope", { task: "CC-3", goal: "Reads it." }, new AbortController().signal)).toEqual({ status: "done", task: "CC-3" });
  });

  test("an intake's answer, the first page of them and how many more", async () => {
    const overlaps = Array.from({ length: 12 }, (_, i) => ({ task_id: `CC-${10 + i}`, title: `T${i}`, state: "Todo", paths: ["a.ts"], how: "expected" }));
    stub.next(`/v1/${BOARD}/tasks`, { status: 201, body: { task: { id: "CC-99", title: "New", requested_by: "owner@example.com" }, overlaps } }, undefined, "POST");
    const done = await writes.send(board, "task.create", { title: "New" }, new AbortController().signal);
    expect(done).toMatchObject({ status: "done", task: "CC-99", recorded_by: "owner@example.com", overlaps: { left_out: 12 - WINDOW_ROWS.overlaps } });
    expect(done.status === "done" && done.overlaps?.rows).toHaveLength(WINDOW_ROWS.overlaps);
  });
});
