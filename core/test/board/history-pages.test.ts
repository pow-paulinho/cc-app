// The audit trail, a task's whole history and the files' history (CC-33), on a clock the
// tests move: each page is one GET when the app asks for it, under the board's budget,
// cut to the protocol's line with a note when cut, and read from recorded board answers.

import { afterEach, describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { auditPageFrom, auditRecordsFrom, filePageFrom, recentFilesPageFrom, taskPageFrom } from "../../src/board/page-view.ts";
import { Pages, placeProblem } from "../../src/board/pages.ts";
import { Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import {
  AUDIT_KINDS,
  HISTORY_ROWS,
  HISTORY_TEXT,
  MESSAGE_TYPES,
  PAGE_MAX_BYTES,
  PAGE_ROWS,
  PAGE_TEXT,
} from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import { type StubBoard, type StubFile, startStubBoard, stubEvent, stubTask } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_history0123456789abcdef";
const MINUTE = 60_000;
const PREFIX = `/v1/${BOARD}/`;

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A core on a test clock, reading a stub board in this process. */
function setup() {
  const stub = startStubBoard({ [BOARD]: KEY });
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
  const pair = () => call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] });
  const open = async (place: Record<string, unknown>): Promise<string> => {
    const answer = await call("page.open", { board: BOARD, place });
    expect(answer.error).toBeUndefined();
    return answer.result.page;
  };
  const page = async (id: string): Promise<Record<string, any>> => {
    const answer = await call("page.view", { page: id });
    expect(answer.error).toBeUndefined();
    return answer.result.view;
  };
  const more = async (id: string, part?: string, from?: number): Promise<string> => {
    const answer = await call("page.more", part ? (from === undefined ? { page: id, part } : { page: id, part, from }) : { page: id });
    expect(answer.error).toBeUndefined();
    return answer.result.outcome;
  };
  /** The page's requests to the board's own routes, by path and query, without the prefix. */
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX)).map((request) => request.path.slice(PREFIX.length));
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  const facts = stub.facts();
  return { stub, facts, clock, sent, logged, hold, call, pair, open, page, more, reads, at };
}

type Setup = ReturnType<typeof setup>;

/** Tasks with history: blocks, escalations, approvals and closes, as the gate writes them. */
function trail(t: Setup) {
  const { facts, at } = t;
  facts.tasks.push(
    stubTask(BOARD, { id: "CC-1", title: "The zones", state: "Done" }),
    stubTask(BOARD, { id: "CC-2", title: "The core", state: "In Progress" }),
    stubTask(BOARD, { id: "CC-3", title: "The reader", state: "In Review" }),
    stubTask(BOARD, { id: "CC-4", title: "The window", state: "Todo" }),
  );
  const event = (task_id: string, type: string, offset: number) => stubEvent({ task_id, t: at(offset), type, reason: `${type} — why` });
  facts.events.push(
    event("CC-1", "transition", -90_000),
    event("CC-1", "close", -80_000),
    event("CC-2", "block", -70_000),
    event("CC-2", "block", -60_000),
    event("CC-2", "access_requested", -50_000),
    event("CC-2", "access_approved", -40_000),
    event("CC-3", "reverted", -30_000),
    event("CC-3", "access_denied", -20_000),
    event("CC-4", "transition", -10_000),
  );
}

describe("the audit trail", () => {
  test("one GET: the board's totals, how many match, and a page of tasks in the board's order", async () => {
    const t = setup();
    trail(t);
    await t.pair();
    const id = await t.open({ kind: "audit" });
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(t.reads()).toEqual(["audit?sort=notable&limit=25"]);
    expect(view.state).toBe("content");
    expect(view.place).toEqual({ kind: "audit" });
    expect(view.audit.totals).toEqual({ block: 2, reverted: 1, access_requested: 1, access_approved: 1, access_denied: 1, close: 1 });
    expect(view.audit.count).toBe(4);
    // The most notable first, then the most events, then by id.
    expect(view.audit.rows.rows.map((row: { id: string }) => row.id)).toEqual(["CC-2", "CC-3", "CC-1", "CC-4"]);
    expect(view.audit.rows.rows[0]).toEqual({ id: "CC-2", title: "The core", total: 4, notable: 4, last_at: t.at(-40_000) });
    expect(view.audit.rows.left_out).toBe(0);
    expect(view.audit.next).toBeUndefined();
    expect(t.logged).toContain(`page ${BOARD} audit: ok, 1 of 1 reads, 0 ms`);
  });

  test("its search, kind, notable only, order and page go to the board, each value escaped, and the log never says them", async () => {
    const t = setup();
    trail(t);
    await t.pair();
    const id = await t.open({ kind: "audit", q: " core & zones!'()*~ é ", event_kind: "access_requested", notable: true, sort: "recent" });
    await t.clock.advance(0);
    expect(t.reads()).toEqual([
      "audit?sort=recent&limit=25&q=core%20%26%20zones%21%27%28%29%2A%7E%20%C3%A9&kind=access_requested&notable=1",
    ]);
    expect((await t.page(id)).audit.count).toBe(0);
    expect(t.logged.some((line) => line.includes("zones") || line.includes("access_requested"))).toBe(false);

    const found = await t.open({ kind: "audit", q: "READER", sort: "recent" });
    await t.clock.advance(0);
    expect((await t.page(found)).audit.rows.rows.map((row: { id: string }) => row.id)).toEqual(["CC-3"]);
  });

  test("a page of 25, and the next page by the board's cursor, with nothing repeated or skipped", async () => {
    const t = setup();
    for (let n = 1; n <= 60; n++) {
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state: "Todo" }));
      for (let i = 0; i < (n % 4) + 1; i++) t.facts.events.push(stubEvent({ task_id: `CC-${n}`, t: t.at(-n * 1_000 - i), type: i === 0 ? "block" : "transition" }));
    }
    await t.pair();
    const seen: string[] = [];
    let cursor: string | undefined;
    for (let page = 0; page < 3; page++) {
      const id = await t.open(cursor ? { kind: "audit", cursor } : { kind: "audit" });
      await t.clock.advance(0);
      const view = await t.page(id);
      expect(view.audit.count).toBe(60);
      seen.push(...view.audit.rows.rows.map((row: { id: string }) => row.id));
      cursor = view.audit.next;
      if (page < 2) expect(cursor).toBeString();
    }
    expect(cursor).toBeUndefined();
    expect(seen).toHaveLength(60);
    expect(new Set(seen).size).toBe(60);
    expect(t.reads()).toHaveLength(3);
    expect(t.reads()[1]).toMatch(/^audit\?sort=notable&limit=25&cursor=[A-Za-z0-9%]+$/);
  });

  test("read once: a change the reader sees reads it not again, and a read that met no answer is read again after the board's next", async () => {
    const t = setup();
    trail(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.call("reader.follow", { follow: true });
    t.stub.next(`${PREFIX}audit`, { status: 503, body: { error: "down" } });
    t.stub.next(`${PREFIX}audit`, { status: 503, body: { error: "down" } });
    t.stub.next(`${PREFIX}audit`, { status: 503, body: { error: "down" } });
    const id = await t.open({ kind: "audit" });
    await t.clock.advance(5_000);
    expect((await t.page(id)).state).toBe("unreachable");
    await t.clock.advance(MINUTE);
    expect((await t.page(id)).state).toBe("content");
    const audits = () => t.reads().filter((path) => path.startsWith("audit")).length;
    const before = audits();
    for (let minute = 0; minute < 5; minute++) {
      t.facts.tasks[minute % 4]!.updated_at = t.at(0);
      t.facts.events.push(stubEvent({ task_id: "CC-4", t: t.at(0), type: "block" }));
      await t.clock.advance(MINUTE);
    }
    expect(audits()).toBe(before);
  });

  test("a board's refusal of the query says the board's words", async () => {
    const t = setup();
    await t.pair();
    t.stub.next(`${PREFIX}audit`, { status: 400, body: { error: '"cursor" is not one this board issued' } });
    const id = await t.open({ kind: "audit", cursor: "bm90IGEgY3Vyc29y" });
    await t.clock.advance(0);
    expect(await t.page(id)).toMatchObject({ state: "refused", message: '"cursor" is not one this board issued' });
  });
});

describe("the files' history", () => {
  /** Files three tasks changed, at times a minute apart. */
  function files(t: Setup) {
    const { facts, at } = t;
    facts.tasks.push(
      stubTask(BOARD, { id: "CC-1", title: "The zones", state: "Done", goal: "Agree the zones." }),
      stubTask(BOARD, { id: "CC-2", title: "The core", state: "In Progress", goal: "A core that reads the board." }),
      stubTask(BOARD, { id: "CC-3", title: "The reader", state: "In Review", goal: null }),
    );
    const file = (task_id: string, path: string, offset: number, source = "git"): StubFile => ({ task_id, path, status: "modified", source, recorded_at: at(offset) });
    facts.files.push(
      file("CC-1", "core/src/board/client.ts", -3 * MINUTE),
      file("CC-2", "core/src/board/client.ts", -2 * MINUTE),
      file("CC-2", "core/src/board/pages.ts", -2 * MINUTE),
      file("CC-3", "core/src/board/reader.ts", -MINUTE, "reported"),
      file("CC-3", "app/Package.swift", -MINUTE, "reported"),
    );
  }

  test("the recent files: one GET, the latest change of each path first, with how many tasks changed it", async () => {
    const t = setup();
    files(t);
    await t.pair();
    const id = await t.open({ kind: "files" });
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(t.reads()).toEqual(["files/recent?limit=50"]);
    expect(view.recent_files.rows.rows.map((row: { path: string }) => row.path)).toEqual([
      "core/src/board/reader.ts",
      "app/Package.swift",
      "core/src/board/pages.ts",
      "core/src/board/client.ts",
    ]);
    expect(view.recent_files.rows.rows[3]).toEqual({
      path: "core/src/board/client.ts",
      task_id: "CC-2",
      title: "The core",
      state: "In Progress",
      recorded_at: t.at(-2 * MINUTE),
      tasks: 2,
    });
    expect(view.recent_files.next).toBeUndefined();
  });

  test("50 to a page, and the next by the board's cursor", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-1", title: "Many files", state: "Done" }));
    for (let i = 0; i < 70; i++) {
      t.facts.files.push({ task_id: "CC-1", path: `src/file-${String(i).padStart(2, "0")}.ts`, status: "added", source: "git", recorded_at: t.at(-i * 1_000) });
    }
    await t.pair();
    const first = await t.open({ kind: "files" });
    await t.clock.advance(0);
    const one = (await t.page(first)).recent_files;
    expect(one.rows.rows).toHaveLength(HISTORY_ROWS.recent_files);
    const second = await t.open({ kind: "files", cursor: one.next });
    await t.clock.advance(0);
    const two = (await t.page(second)).recent_files;
    expect(two.rows.rows.map((row: { path: string }) => row.path)).toEqual(Array.from({ length: 20 }, (_, i) => `src/file-${50 + i}.ts`));
    expect(two.next).toBeUndefined();
  });

  test("one file: the tasks that changed it, newest first, each with why and where it stands", async () => {
    const t = setup();
    files(t);
    await t.pair();
    const id = await t.open({ kind: "file", path: "core/src/board/client.ts" });
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(t.reads()).toEqual(["files?path=core%2Fsrc%2Fboard%2Fclient.ts"]);
    expect(view.place).toEqual({ kind: "file", path: "core/src/board/client.ts" });
    expect(view.file).toEqual({
      path: "core/src/board/client.ts",
      folder: false,
      tasks: {
        rows: [
          { task_id: "CC-2", title: "The core", state: "In Progress", goal: "A core that reads the board.", status: "modified", source: "git", recorded_at: t.at(-2 * MINUTE), files: { rows: [], left_out: 0 } },
          { task_id: "CC-1", title: "The zones", state: "Done", goal: "Agree the zones.", status: "modified", source: "git", recorded_at: t.at(-3 * MINUTE), files: { rows: [], left_out: 0 } },
        ],
        left_out: 0,
      },
    });
  });

  test("a folder: each task once, with the files under it the task changed, and what an agent reported says so", async () => {
    const t = setup();
    files(t);
    for (let i = 0; i < 12; i++) t.facts.files.push({ task_id: "CC-1", path: `core/src/x/f${i}.ts`, status: "added", source: "git", recorded_at: t.at(-4 * MINUTE) });
    await t.pair();
    const id = await t.open({ kind: "file", path: "core/" });
    await t.clock.advance(0);
    const file = (await t.page(id)).file;
    expect(file.folder).toBe(true);
    expect(file.tasks.rows.map((row: { task_id: string }) => row.task_id)).toEqual(["CC-3", "CC-2", "CC-1"]);
    expect(file.tasks.rows[0]).toMatchObject({ source: "reported", files: { rows: ["core/src/board/reader.ts"], left_out: 0 } });
    expect(file.tasks.rows[0].goal).toBeUndefined();
    expect(file.tasks.rows[2].files.rows).toHaveLength(HISTORY_ROWS.file_paths);
    expect(file.tasks.rows[2].files.left_out).toBe(13 - HISTORY_ROWS.file_paths);
  });

  test("a file no task recorded: no rows, and a file of a task the board no longer has still names the task", async () => {
    const t = setup();
    files(t);
    t.facts.files.push({ task_id: "CC-99", path: "gone.ts", status: "deleted", source: "git", recorded_at: t.at(0) });
    await t.pair();
    const none = await t.open({ kind: "file", path: "nothing/here.ts" });
    const gone = await t.open({ kind: "file", path: "gone.ts" });
    await t.clock.advance(0);
    expect((await t.page(none)).file).toEqual({ path: "nothing/here.ts", folder: false, tasks: { rows: [], left_out: 0 } });
    expect((await t.page(gone)).file.tasks.rows[0]).toEqual({ task_id: "CC-99", status: "deleted", source: "git", recorded_at: t.at(0), files: { rows: [], left_out: 0 } });
  });
});

describe("page.open of the audit trail and the files", () => {
  test("refuses what the core cannot send: a key, a control character, an empty path, a cursor the board did not issue", async () => {
    const t = setup();
    await t.pair();
    const refusals: Record<string, unknown>[] = [
      { kind: "audit", q: "ccm_0123456789abcdef0123" },
      { kind: "audit", q: "one\ntwo" },
      { kind: "audit", cursor: "not a cursor" },
      { kind: "audit", cursor: "x".repeat(HISTORY_TEXT.cursor + 1) },
      { kind: "audit", q: "x".repeat(HISTORY_TEXT.query + 1) },
      { kind: "audit", event_kind: "transition" },
      { kind: "audit", sort: "oldest" },
      { kind: "audit", page: 2 },
      { kind: "files", cursor: "a b" },
      { kind: "file", path: "" },
      { kind: "file", path: "  " },
      { kind: "file", path: "a\u0000b" },
      { kind: "file", path: "x".repeat(PAGE_TEXT.path + 1) },
      { kind: "file", path: "keys/pair_0123456789abcdef" },
      { kind: "file" },
    ];
    for (const place of refusals) {
      const answer = await t.call("page.open", { board: BOARD, place });
      expect({ place, code: answer.error?.code }).toEqual({ place, code: "invalid_params" });
    }
    expect(t.reads()).toEqual([]);
    expect(placeProblem({ kind: "file", path: "" })).toBe("$.params.place.path is not a path the core can send.");
    expect(placeProblem({ kind: "audit", q: "ccm_0123456789abcdef0123" })).toBe("$.params.place.q is not a search the core can send.");
    expect(placeProblem({ kind: "task", id: "../x" })).toBe("$.params.place.id is not an id the core can read.");
    expect(placeProblem({ kind: "audit", q: "fine", event_kind: "close", notable: false, sort: "recent" })).toBeUndefined();
  });

  test("a place opened twice is one page; a different query is another", async () => {
    const t = setup();
    trail(t);
    await t.pair();
    const one = await t.open({ kind: "audit", q: "core", sort: "recent" });
    const again = await t.open({ sort: "recent", q: "core", kind: "audit" });
    const other = await t.open({ kind: "audit", q: "core" });
    expect(again).toBe(one);
    expect(other).not.toBe(one);
    expect(await t.open({ kind: "file", path: "a.ts" })).toBe(await t.open({ kind: "file", path: "a.ts" }));
  });
});

describe("a task's whole history", () => {
  /** A task with `n` events a second apart, the newest a second ago. */
  function busy(t: Setup, n: number, state = "In Progress") {
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-5", title: "Busy", state }));
    for (let i = 0; i < n; i++) {
      t.facts.events.push(stubEvent({ task_id: "CC-5", t: t.at(-(n - i) * 1_000), type: "mutation", tool: "Edit", path: `f${i}.ts` }));
    }
  }

  test("Show older: page.more reads the next page by the board's cursor, one GET, and puts it after what the page holds", async () => {
    const t = setup();
    busy(t, 60);
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-5" });
    await t.clock.advance(0);
    const first = (await t.page(id)).task.history;
    expect(first.rows).toHaveLength(25);
    expect(first.more).toBe(true);
    expect(first.reading).toBeUndefined();

    const release = t.hold(`${PREFIX}tasks/CC-5/events?limit=25&order=newest&cursor=`);
    expect(await t.more(id)).toBe("reading");
    // Asked again while it reads: nothing more is asked for.
    expect(await t.more(id)).toBe("reading");
    const reading = await t.page(id);
    expect(reading.updating).toBe(true);
    expect(reading.task.history.reading).toBe(true);
    expect(reading.task.history.rows).toHaveLength(25);
    await release();
    await t.clock.advance(0);
    const second = (await t.page(id)).task.history;
    expect(second.rows).toHaveLength(50);
    expect(second.rows[0].note).toBe("f59.ts");
    expect(second.rows[25].note).toBe("f34.ts");
    expect(second.rows[49].note).toBe("f10.ts");
    expect(second.more).toBe(true);
    expect(second.reading).toBeUndefined();

    expect(await t.more(id)).toBe("reading");
    await t.clock.advance(0);
    const third = (await t.page(id)).task.history;
    expect(third.rows.map((row: { note: string }) => row.note)).toEqual(Array.from({ length: 60 }, (_, i) => `f${59 - i}.ts`));
    expect(third.more).toBe(false);
    expect(await t.more(id)).toBe("none");

    const older = t.reads().filter((path) => path.includes("cursor="));
    expect(older).toHaveLength(2);
    for (const path of older) expect(path).toMatch(/^tasks\/CC-5\/events\?limit=25&order=newest&cursor=[A-Za-z0-9%]+$/);
    expect(t.logged.filter((line) => line.startsWith(`page ${BOARD} task (its older events): ok, 1 of 1 reads`))).toHaveLength(2);
  });

  test("events at the same time across a page's edge are neither repeated nor skipped", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-5", title: "Busy", state: "In Progress" }));
    // 70 events, 40 of them at one time, which runs over two pages' edges.
    for (let i = 0; i < 70; i++) {
      const same = i >= 10 && i < 50;
      t.facts.events.push(stubEvent({ task_id: "CC-5", t: same ? t.at(-30_000) : t.at(-(70 - i) * 1_000), type: "mutation", tool: "Edit", path: `f${i}.ts` }));
    }
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-5" });
    await t.clock.advance(0);
    for (let press = 0; press < 2; press++) {
      expect(await t.more(id)).toBe("reading");
      await t.clock.advance(0);
    }
    const rows = (await t.page(id)).task.history.rows.map((row: { note: string }) => row.note);
    expect(rows).toHaveLength(70);
    expect(new Set(rows).size).toBe(70);
  });

  test("a later read of the newest page goes before what the page holds, and starts again after more events than a page", async () => {
    const t = setup();
    busy(t, 60);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const id = await t.open({ kind: "task", id: "CC-5" });
    await t.clock.advance(0);
    await t.more(id);
    await t.clock.advance(0);
    expect((await t.page(id)).task.history.rows).toHaveLength(50);
    // Three events: the page's parts are read again a minute after its last read.
    for (let i = 0; i < 3; i++) t.facts.events.push(stubEvent({ task_id: "CC-5", t: t.at(i * 1_000 + 1), type: "mutation", tool: "Write", path: `new${i}.ts` }));
    await t.clock.advance(MINUTE + 1_000);
    await t.page(id);
    await t.clock.advance(1_000);
    const merged = (await t.page(id)).task.history;
    expect(merged.rows).toHaveLength(53);
    expect(merged.rows.slice(0, 4).map((row: { note: string }) => row.note)).toEqual(["new2.ts", "new1.ts", "new0.ts", "f59.ts"]);
    expect(new Set(merged.rows.map((row: { note: string }) => row.note)).size).toBe(53);
    expect(merged.more).toBe(true);
    // Thirty more: the newest page and what the page holds no longer meet.
    for (let i = 0; i < 30; i++) t.facts.events.push(stubEvent({ task_id: "CC-5", t: t.at(10_000 + i * 1_000), type: "mutation", tool: "Write", path: `later${i}.ts` }));
    await t.clock.advance(MINUTE + 1_000);
    await t.page(id);
    await t.clock.advance(1_000);
    const again = (await t.page(id)).task.history;
    expect(again.rows).toHaveLength(25);
    expect(again.rows[0].note).toBe("later29.ts");
    expect(again.more).toBe(true);
  });

  test("a task of 260 events pages back to its first: past the 200 lines a page holds, its newest go, and newest shows them again", async () => {
    const t = setup();
    busy(t, 260);
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-5" });
    await t.clock.advance(0);
    // Past the pages' room in a minute, an older page waits for it, a second at a time.
    while ((await t.more(id)) === "reading") await t.clock.advance(1_000);
    // CC-73: ten older pages, to the first event, and the page holds the 200 oldest.
    const history = (await t.page(id)).task.history;
    expect(t.reads().filter((path) => path.includes("cursor="))).toHaveLength(10);
    expect(history.rows).toHaveLength(HISTORY_ROWS.history_most);
    expect(history.rows[0].note).toBe("f199.ts");
    expect(history.rows.at(-1).note).toBe("f0.ts");
    expect(history.newer).toBe(true);
    expect(history.more).toBe(false);
    expect(history.full).toBeUndefined();
    expect(await t.more(id)).toBe("none");
    // Its newest events again, with no read; and from them, older ones again. (A minute on, the
    // page's parts were read again meanwhile.)
    await t.clock.advance(0);
    const reads = t.reads().length;
    expect(await t.more(id, "newest")).toBe("shown");
    const newest = (await t.page(id)).task.history;
    expect(newest.rows.map((row: { note: string }) => row.note)).toEqual(Array.from({ length: 25 }, (_, i) => `f${259 - i}.ts`));
    expect(newest.newer).toBeUndefined();
    expect(newest.more).toBe(true);
    expect(t.reads()).toHaveLength(reads);
    expect(await t.more(id, "newest")).toBe("none");
    expect(await t.more(id)).toBe("reading");
    await t.clock.advance(0);
    expect((await t.page(id)).task.history.rows).toHaveLength(50);
  });

  test("a page past 200 lines keeps them as more events come, under events newer than them, and newest shows those", async () => {
    const t = setup();
    busy(t, 260);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    const id = await t.open({ kind: "task", id: "CC-5" });
    await t.clock.advance(0);
    while ((await t.more(id)) === "reading") await t.clock.advance(1_000);
    const held = (await t.page(id)).task.history.rows;
    expect(held).toHaveLength(HISTORY_ROWS.history_most);
    for (let i = 0; i < 3; i++) t.facts.events.push(stubEvent({ task_id: "CC-5", t: t.at(i * 1_000 + 1), type: "mutation", tool: "Write", path: `new${i}.ts` }));
    await t.clock.advance(MINUTE + 1_000);
    await t.page(id);
    await t.clock.advance(1_000);
    const kept = (await t.page(id)).task.history;
    expect(kept.rows).toEqual(held);
    expect(kept.newer).toBe(true);
    expect(await t.more(id, "newest")).toBe("shown");
    const newest = (await t.page(id)).task.history.rows.map((row: { note: string }) => row.note);
    expect(newest.slice(0, 4)).toEqual(["new2.ts", "new1.ts", "new0.ts", "f259.ts"]);
    expect(newest).toHaveLength(25);
  });

  test("an older read that meets no answer says so, and keeps what the page holds", async () => {
    const t = setup();
    busy(t, 60);
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-5" });
    await t.clock.advance(0);
    const good = await t.page(id);
    for (let i = 0; i < 3; i++) t.stub.next(`${PREFIX}tasks/CC-5/events`, { status: 503, body: { error: "down" } });
    await t.more(id);
    await t.clock.advance(5_000);
    const down = await t.page(id);
    expect(down.state).toBe("unreachable");
    expect(down.task.history.rows).toEqual(good.task.history.rows);
    expect(down.task.history.more).toBe(true);
    expect(t.logged.some((line) => line.startsWith(`page ${BOARD} task (its older events): unreachable, 0 of 1 reads`))).toBe(true);
  });

  test("page.more on a page no task's, or closed", async () => {
    const t = setup();
    trail(t);
    await t.pair();
    const id = await t.open({ kind: "audit" });
    expect(await t.more(id)).toBe("none");
    await t.call("page.close", { page: id });
    const answer = await t.call("page.more", { page: id });
    expect(answer.error?.code).toBe("unknown_page");
  });
});

describe("a Done task's audit records", () => {
  const record = (n: number) =>
    `---\ntask: CC-1\nclosed_by: owner@example.com\n---\n\n# CC-1 — audit record ${n}\n\n## What was asked\n\nThe zones.\n\n## What changed\n\n- core/src/board/client.ts`;

  test("read when the app asks, one GET, newest first, each whole; asked again, they are not read again", async () => {
    const t = setup();
    trail(t);
    t.facts.audits.push(
      { task_id: "CC-1", closed_at: t.at(-80_000), closed_by: "owner@example.com", body: record(1) },
      { task_id: "CC-1", closed_at: t.at(-70_000), closed_by: "MCP connector · cc-app", body: record(2) },
      { task_id: "CC-2", closed_at: t.at(-70_000), closed_by: "other", body: "other" },
    );
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-1" });
    await t.clock.advance(0);
    const before = (await t.page(id)).task;
    expect(before.audits).toBeUndefined();
    expect(t.reads().some((path) => path.endsWith("/audit"))).toBe(false);
    const release = t.hold(`${PREFIX}tasks/CC-1/audit`);
    expect(await t.more(id, "audits")).toBe("reading");
    expect(await t.more(id, "audits")).toBe("reading");
    expect((await t.page(id)).task.audits_reading).toBe(true);
    await release();
    await t.clock.advance(0);
    const task = (await t.page(id)).task;
    expect(task.audits_reading).toBeUndefined();
    expect(task.audits).toEqual({
      rows: [
        { closed_at: t.at(-70_000), closed_by: "MCP connector · cc-app", text: record(2) },
        { closed_at: t.at(-80_000), closed_by: "owner@example.com", text: record(1) },
      ],
      left_out: 0,
    });
    expect(await t.more(id, "audits")).toBe("full");
    expect(t.reads().filter((path) => path === "tasks/CC-1/audit")).toHaveLength(1);
    expect(t.logged).toContain(`page ${BOARD} task (its audit records): ok, 1 of 1 reads, 0 ms`);
  });

  test("a task not Done has none to read; a board that keeps none shows the task without them", async () => {
    const t = setup();
    trail(t);
    await t.pair();
    const open = await t.open({ kind: "task", id: "CC-2" });
    const done = await t.open({ kind: "task", id: "CC-1" });
    await t.clock.advance(0);
    expect(await t.more(open, "audits")).toBe("none");
    t.stub.next(`${PREFIX}tasks/CC-1/audit`, { status: 404, body: { error: "not found" } });
    expect(await t.more(done, "audits")).toBe("reading");
    await t.clock.advance(0);
    const view = await t.page(done);
    expect(view.state).toBe("content");
    expect(view.task.audits).toEqual({ rows: [], left_out: 0 });
  });

  test("records cut to 12,000 characters, three at most", () => {
    const body = "€".repeat(HISTORY_TEXT.record + 500);
    const records = auditRecordsFrom({ audits: Array.from({ length: 5 }, (_, i) => ({ task_id: "CC-1", closed_at: `2026-12-0${i + 1}T00:00:00.000Z`, closed_by: "x", body })) });
    expect(records.rows).toHaveLength(HISTORY_ROWS.audits);
    expect(records.left_out).toBe(2);
    expect(records.rows[0]!.closed_at).toBe("2026-12-05T00:00:00.000Z");
    expect(records.rows[0]!.text).toHaveLength(HISTORY_TEXT.record);
    expect(records.rows[0]!.text.endsWith("…")).toBe(true);
    expect(auditRecordsFrom({ audits: "no" })).toEqual({ rows: [], left_out: 0 });
  });
});

describe("cut to the line", () => {
  test("a task page that would pass 512 KiB drops its newest history beyond a page, then its oldest records, and says it was cut", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-5", title: "Wide", state: "Done" }));
    const wide = (n: number) => "€".repeat(n);
    const first = t.at(-260 * 1_000);
    for (let i = 0; i < 260; i++) {
      t.facts.events.push(stubEvent({ task_id: "CC-5", t: t.at(-(260 - i) * 1_000), type: "transition", reason: `${wide(PAGE_TEXT.line)}${i} — ${wide(PAGE_TEXT.line)}`, actor: wide(PAGE_TEXT.person) }));
    }
    for (let i = 0; i < 3; i++) t.facts.audits.push({ task_id: "CC-5", closed_at: t.at(-i), closed_by: wide(PAGE_TEXT.person), body: wide(HISTORY_TEXT.record) });
    await t.pair();
    const id = await t.open({ kind: "task", id: "CC-5" });
    await t.clock.advance(0);
    await t.more(id, "audits");
    await t.clock.advance(0);
    let outcome = await t.more(id);
    while (outcome === "reading") {
      await t.clock.advance(1_000);
      outcome = await t.more(id);
    }
    // CC-73: cut or not, the page reads on to the task's first event.
    expect(outcome).toBe("none");
    const answer = await t.call("page.view", { page: id });
    const bytes = new TextEncoder().encode(JSON.stringify(answer)).length;
    expect(bytes).toBeLessThanOrEqual(PAGE_MAX_BYTES);
    const task = answer.result.view.task;
    expect(task.cut).toBe(true);
    expect(task.history.newer).toBe(true);
    expect(task.history.more).toBe(false);
    expect(task.history.rows.length).toBeGreaterThanOrEqual(PAGE_ROWS.history);
    expect(task.history.rows.length).toBeLessThan(HISTORY_ROWS.history_most);
    // The newest went: the oldest the page holds stay, down to the first event.
    expect(task.history.rows.at(-1).at).toBe(first);
    // History goes first: the records stay while the history can give way.
    expect(task.audits.rows).toHaveLength(3);
    // What the view dropped, the page still has: its newest events again, which fit.
    expect(await t.more(id, "newest")).toBe("shown");
    const newest = (await t.call("page.view", { page: id })).result.view.task;
    expect(newest.history.rows).toHaveLength(PAGE_ROWS.history);
    expect(newest.history.newer).toBeUndefined();
    expect(newest.history.more).toBe(true);
    expect(newest.cut).toBeUndefined();
  });

  test("the largest audit trail, recent files and file pages this core can build stay under 512 KiB", () => {
    const wide = (max: number) => "€".repeat(max);
    const at = "2026-12-11T18:00:00.123Z";
    const many = (n: number, make: (i: number) => unknown) => Array.from({ length: n }, (_, i) => make(i));
    const cursor = "A".repeat(HISTORY_TEXT.cursor);
    const audit = auditPageFrom({
      rows: many(HISTORY_ROWS.audit + 5, (i) => ({ id: `${wide(50)}${i}`, title: wide(PAGE_TEXT.title + 5), total: Number.MAX_SAFE_INTEGER, notable: Number.MAX_SAFE_INTEGER, last_at: at })),
      totals: Object.fromEntries(AUDIT_KINDS.map((kind) => [kind, Number.MAX_SAFE_INTEGER])),
      count: 10_000,
      next_cursor: cursor,
    })!;
    const recent = recentFilesPageFrom({
      files: many(HISTORY_ROWS.recent_files + 5, () => ({ path: wide(PAGE_TEXT.path + 5), task_id: wide(50), title: wide(PAGE_TEXT.title + 5), state: wide(PAGE_TEXT.name + 5), recorded_at: at, tasks: Number.MAX_SAFE_INTEGER })),
      next: cursor,
    })!;
    const file = filePageFrom(
      {
        path: wide(PAGE_TEXT.path + 5),
        folder: true,
        touched_by: many(HISTORY_ROWS.file_tasks + 5, () => ({
          task_id: wide(50),
          title: wide(PAGE_TEXT.title + 5),
          state: wide(PAGE_TEXT.name + 5),
          goal: wide(HISTORY_TEXT.goal + 5),
          status: wide(50),
          source: "reported",
          recorded_at: at,
          files: many(HISTORY_ROWS.file_paths + 5, () => wide(PAGE_TEXT.path + 5)),
        })),
      },
      "src/",
    )!;
    expect(audit.count).toBe(10_000);
    expect(audit.next).toBe(cursor);
    for (const [field, facts, place] of [
      ["audit", audit, { kind: "audit", q: wide(HISTORY_TEXT.query), event_kind: "close", notable: true, sort: "recent", cursor }],
      ["recent_files", recent, { kind: "files", cursor }],
      ["file", file, { kind: "file", path: wide(PAGE_TEXT.path) }],
    ] as const) {
      const view = { page: "page-999999999999999", board: `${"a".repeat(63)}/${"b".repeat(63)}`, place, state: "unreachable", updating: true, message: wide(500), last_ok_at: at, [field]: facts };
      const answer = { id: Number.MAX_SAFE_INTEGER, result: { page: view.page, revision: "0123456789abcdef", view } };
      expect({ field, problems: problems(MESSAGE_TYPES["page.view.result"]!, answer) }).toEqual({ field, problems: [] });
      const bytes = new TextEncoder().encode(JSON.stringify(answer)).length;
      expect({ field, under: bytes < PAGE_MAX_BYTES }).toEqual({ field, under: true });
    }
  });

  test("a task page's audit records and its full history fit the schema", () => {
    const at = "2026-12-11T18:00:00.123Z";
    const page = taskPageFrom("CC-1", { task: { task: { id: "CC-1", title: "T", state: "Done" } }, dossier: {}, files: { files: [] }, events: { events: [] } }, null)!;
    const task = {
      ...page,
      history: { rows: Array.from({ length: HISTORY_ROWS.history_most }, () => ({ at, head: "h" })), more: true, newer: true },
      audits: auditRecordsFrom({ audits: [{ closed_at: at, closed_by: "x", body: "the record" }] }),
      cut: true,
    };
    const view = { page: "page-1", board: BOARD, place: { kind: "task", id: "CC-1" }, state: "content", updating: false, task };
    expect(problems(MESSAGE_TYPES["page.view.result"]!, { id: 1, result: { page: "page-1", revision: "0123456789abcdef", view } })).toEqual([]);
    const over = { ...task, history: { ...task.history, rows: [...task.history.rows, { at, head: "h" }] } };
    expect(problems(MESSAGE_TYPES["page.view.result"]!, { id: 1, result: { page: "page-1", revision: "0123456789abcdef", view: { ...view, task: over } } })).not.toEqual([]);
  });
});

describe("the examples in core/protocol/fixtures/pages", () => {
  const folder = join(import.meta.dir, "..", "..", "protocol", "fixtures", "pages");
  const files = readdirSync(folder).filter((file) => file.endsWith(".json")).sort();

  test("an example of each new page, its place and page.more", () => {
    expect(files).toEqual([
      "page.more.request.audits.json",
      // CC-73: a page of a list, which the core shows with no read.
      "page.more.request.files.json",
      "page.more.result.full.json",
      "page.more.result.shown.json",
      "page.open.request.audit.json",
      "page.open.request.file.json",
      "page.open.request.files.json",
      "page.view.result.audit.json",
      "page.view.result.file.json",
      "page.view.result.files.json",
      "page.view.result.task-done.json",
      // CC-73: a task's pull request linked, and its overlaps.
      "page.view.result.task-links.json",
    ]);
  });

  test.each(files)("%s decodes as its type, encodes again to the same JSON, and a view's revision is its view's", (file) => {
    const type = file.split(".").slice(0, 3).join(".");
    const schema = MESSAGE_TYPES[type]!;
    expect(schema).toBeDefined();
    const value = JSON.parse(readFileSync(join(folder, file), "utf8"));
    expect(problems(schema, value)).toEqual([]);
    expect(rebuild(schema, value)).toEqual(value);
    if (type === "page.view.result") {
      expect(value.result.revision).toBe(createHash("sha256").update(JSON.stringify(value.result.view)).digest("hex").slice(0, 16));
    }
  });
});
