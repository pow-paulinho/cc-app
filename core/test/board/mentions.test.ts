// A task's mentions on its page (CC-42): the mentions addressed to a task that no
// acknowledgement discharged, GET tasks/<id>/mentions with the board's key, after each read of
// the page that worked and beyond the pages' share, from the stub board's events in the board's
// own shapes. The app reads them; it sends no mention and acknowledges none.

import { afterEach, describe, expect, test } from "bun:test";
import { BoardClient } from "../../src/board/client.ts";
import { mentionsFrom, type TaskPage } from "../../src/board/page-view.ts";
import { Pages } from "../../src/board/pages.ts";
import { Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, TASK_MENTIONS } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, startStubBoard, stubMention, stubMentionAck, stubTask } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_mentions0123456789abcdef";
const MINUTE = 60_000;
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
  const { runtime, sent, logged, fail, hold } = testRuntime(clock, stub);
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
  const open = async (id: string): Promise<string> => (await call("page.open", { board: BOARD, place: { kind: "task", id } })).result.page;
  const page = async (id: string): Promise<Record<string, any>> => (await call("page.view", { page: id })).result.view;
  const task = async (id: string): Promise<TaskPage> => (await page(id)).task as TaskPage;
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX)).map((request) => request.path.slice(PREFIX.length));
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  return { stub, facts: stub.facts(), clock, sent, logged, fail, hold, call, pair, open, page, task, reads, at };
}

describe("the board's answer", () => {
  const SENT = "machine:cycle on build-runner-2";

  test("each mention is the task that sent it, when, the rest of the board's sentence word for word, and who sent it, newest first", () => {
    const answer = {
      mentions: [
        {
          t: "2026-12-25T09:00:00.000Z",
          to_task: "CC-7",
          zone: "core",
          actor: SENT,
          reason: "CC-12 → CC-7: the reader's schedule changes under you · zone core · claims checkout /Users/dev/cc-12",
        },
        { t: "2026-12-25T10:30:00.000Z", to_task: "CC-7", zone: null, actor: "owner@example.com", reason: "CC-14 → CC-7: rebase before you hand in" },
      ],
    };
    expect(mentionsFrom(answer, "CC-7", BOARD)).toEqual({
      state: "read",
      rows: {
        rows: [
          { at: "2026-12-25T10:30:00.000Z", from_task: "CC-14", words: "rebase before you hand in", by: "owner@example.com" },
          {
            at: "2026-12-25T09:00:00.000Z",
            from_task: "CC-12",
            words: "the reader's schedule changes under you · zone core · claims checkout /Users/dev/cc-12",
            by: SENT,
          },
        ],
        left_out: 0,
      },
    });
  });

  test("a sentence that names another task, or no task the app can open, is kept whole, with no task to open", () => {
    const answer = {
      mentions: [
        { t: "2026-12-25T09:00:00.000Z", to_task: "CC-7", zone: null, actor: SENT, reason: "CC-12 → CC-9: written to another task" },
        { t: "2026-12-25T09:01:00.000Z", to_task: "CC-7", zone: null, actor: SENT, reason: "../mcp → CC-7: a head that is no task's id" },
        { t: "2026-12-25T09:02:00.000Z", to_task: "CC-7", zone: null, actor: SENT, reason: "a sentence in another shape" },
      ],
    };
    const read = mentionsFrom(answer, "CC-7", BOARD);
    expect(read.state === "read" && read.rows.rows.map((row) => [row.from_task, row.words])).toEqual([
      [undefined, "a sentence in another shape"],
      [undefined, "../mcp → CC-7: a head that is no task's id"],
      [undefined, "CC-12 → CC-9: written to another task"],
    ]);
  });

  test("ten at most, the oldest left out and counted with any the board gave no sentence for; a key in the words is redacted", () => {
    const key = "ccm_0123456789abcdef0123456789abcdef";
    const answer = {
      mentions: [
        ...Array.from({ length: TASK_MENTIONS.rows + 2 }, (_, i) => ({
          t: `2026-12-25T09:${String(i).padStart(2, "0")}:00.000Z`,
          to_task: "CC-7",
          zone: null,
          actor: SENT,
          reason: `CC-${100 + i} → CC-7: the key ${key} is in this sentence`,
        })),
        { t: "2026-12-25T11:00:00.000Z", to_task: "CC-7", zone: null, actor: SENT, reason: null },
        "not a mention",
      ],
    };
    const read = mentionsFrom(answer, "CC-7", BOARD);
    if (read.state !== "read") throw new Error("not read");
    expect(read.rows.rows).toHaveLength(TASK_MENTIONS.rows);
    expect(read.rows.left_out).toBe(4);
    expect(read.rows.rows[0]?.from_task).toBe("CC-111");
    expect(JSON.stringify(read)).not.toContain(key);
    expect(read.rows.rows[0]?.words).toBe("the key ccm_[redacted] is in this sentence");
    const long = mentionsFrom({ mentions: [{ t: "x", reason: `CC-1 → CC-7: ${"w".repeat(TASK_MENTIONS.words + 50)}` }] }, "CC-7", BOARD);
    const cut = long.state === "read" ? long.rows.rows[0] : undefined;
    expect([cut?.at, cut?.from_task, cut?.words.length, cut?.words.endsWith("w…")]).toEqual([undefined, "CC-1", TASK_MENTIONS.words, true]);
  });

  test("an answer in another shape says so in place of the rows", () => {
    for (const body of [null, [], { mentions: "none" }, { open: [] }]) {
      expect(mentionsFrom(body, "CC-7", BOARD)).toEqual({ state: "failed", message: "pow/cc-app answered the mentions in a shape this app cannot read." });
    }
    expect(mentionsFrom({ mentions: [] }, "CC-7", BOARD)).toEqual({ state: "read", rows: { rows: [], left_out: 0 } });
  });
});

describe("on a task's page", () => {
  test("read after the page's four, with the key, beyond the pages' share: the open ones, newest first, and never an acknowledged one", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-7", title: "Every click opens inside the app", state: "In Progress", updated_at: t.at(-1_000) }));
    t.facts.events.push(
      stubMention({ from: "CC-12", to: "CC-7", fact: "the reader's schedule changes under you", zone: "core", checkout: "/Users/dev/cc-12", t: t.at(-3_600_000) }),
      stubMention({ from: "CC-14", to: "CC-7", fact: "rebase before you hand in", t: t.at(-1_800_000), actor: "owner@example.com" }),
      stubMention({ from: "CC-15", to: "CC-7", fact: "this one was acknowledged already", t: t.at(-900_000) }),
      stubMention({ from: "CC-7", to: "CC-12", fact: "a mention this task sent, not one it got", t: t.at(-600_000) }),
    );
    t.facts.events.push(stubMentionAck({ task: "CC-7", mention: t.at(-900_000), t: t.at(-800_000) }));
    await t.pair();
    const id = await t.open("CC-7");
    await t.clock.advance(0);
    expect(t.reads().filter((path) => path.startsWith("tasks/CC-7"))).toEqual([
      "tasks/CC-7",
      "tasks/CC-7/dossier",
      "tasks/CC-7/files",
      "tasks/CC-7/events?limit=25&order=newest",
      "tasks/CC-7/mentions",
    ]);
    expect((await t.task(id)).mentions).toEqual({
      state: "read",
      rows: {
        rows: [
          { at: t.at(-1_800_000), from_task: "CC-14", words: "rebase before you hand in", by: "owner@example.com" },
          {
            at: t.at(-3_600_000),
            from_task: "CC-12",
            words: "the reader's schedule changes under you · zone core · claims checkout /Users/dev/cc-12",
            by: "machine:cycle on build-runner-2",
          },
        ],
        left_out: 0,
      },
    });
    // Nothing but reads: no mention is sent, none acknowledged.
    expect(t.sent.filter((request) => request.method !== "GET")).toEqual([]);
    // The log says how it went, never what a mention says.
    expect(t.logged.filter((line) => line.includes("(mentions)"))).toHaveLength(1);
    for (const line of t.logged) expect(line).not.toContain("rebase");
  });

  test("none waiting reads as none; before its read the page shows without them", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-7", title: "A task", state: "Todo", updated_at: t.at(-1_000) }));
    await t.pair();
    const release = t.hold(`${PREFIX}tasks/CC-7/mentions`);
    const id = await t.open("CC-7");
    await t.clock.advance(0);
    const before = await t.page(id);
    expect(before.state).toBe("content");
    expect(before.task.mentions).toEqual({ state: "unread" });
    await release();
    expect((await t.task(id)).mentions).toEqual({ state: "read", rows: { rows: [], left_out: 0 } });
  });

  test("a mention written while the page is on screen shows within a minute, with its parts", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-7", title: "A task", state: "In Progress", updated_at: t.at(-1_000) }));
    await t.pair();
    const id = await t.open("CC-7");
    await t.clock.advance(0);
    expect((await t.task(id)).mentions).toEqual({ state: "read", rows: { rows: [], left_out: 0 } });
    t.facts.events.push(stubMention({ from: "CC-9", to: "CC-7", fact: "the zone map changed under you", t: t.at(0) }));
    await t.clock.advance(MINUTE);
    await t.page(id);
    await t.clock.advance(1_000);
    const mentions = (await t.task(id)).mentions;
    expect(mentions?.state === "read" && mentions.rows.rows.map((row) => row.from_task)).toEqual(["CC-9"]);
    expect(t.reads().filter((path) => path === "tasks/CC-7/mentions")).toHaveLength(2);
  });

  test("a board without the route, or one that refuses it, says so in their place, and the page shows the rest", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-7", title: "A task", state: "Todo", updated_at: t.at(-1_000) }));
    await t.pair();
    t.stub.next(`${PREFIX}tasks/CC-7/mentions`, { status: 404, body: { error: "Not found." } });
    const id = await t.open("CC-7");
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(view.state).toBe("content");
    expect(view.task.title).toBe("A task");
    expect(view.task.mentions).toEqual({ state: "failed", message: "pow/cc-app has no mentions route to read." });
    // The next read of the page reads them again; a refusal is the board's own words.
    t.stub.next(`${PREFIX}tasks/CC-7/mentions`, { status: 403, body: { error: "This board reads mentions for its members only." } });
    await t.call("page.close", { page: id });
    const again = await t.open("CC-7");
    await t.clock.advance(0);
    expect((await t.task(again)).mentions).toEqual({ state: "failed", message: "This board reads mentions for its members only." });
  });

  test("they go last of all, leaving one request of the room beyond the pages' share for what a person asks next", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-7", title: "A task", state: "Todo", updated_at: t.at(-1_000) }));
    t.facts.events.push(stubMention({ from: "CC-9", to: "CC-7", fact: "the zone map changed under you", t: t.at(-60_000) }));
    await t.pair();
    // Nine requests this minute; the page's four make 13, its related tasks 14: one short of
    // the room, which the mentions leave.
    for (let i = 0; i < 9; i++) await t.call("board.check", { board: BOARD });
    const id = await t.open("CC-7");
    await t.clock.advance(0);
    expect(t.reads().filter((path) => path.startsWith("tasks/CC-7") || path.startsWith("related"))).toHaveLength(5);
    expect((await t.task(id)).mentions).toEqual({ state: "unread" });
    expect(t.reads()).not.toContain("tasks/CC-7/mentions");
    // Once the minute's first requests age, they go.
    await t.clock.advance(MINUTE);
    const mentions = (await t.task(id)).mentions;
    expect(mentions?.state === "read" && mentions.rows.rows.map((row) => row.from_task)).toEqual(["CC-9"]);
  });

  test("a read of them that meets no answer keeps what the last one found", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-7", title: "A task", state: "In Progress", updated_at: t.at(-1_000) }));
    t.facts.events.push(stubMention({ from: "CC-9", to: "CC-7", fact: "the zone map changed under you", t: t.at(-60_000) }));
    await t.pair();
    const id = await t.open("CC-7");
    await t.clock.advance(0);
    const first = (await t.task(id)).mentions;
    expect(first?.state).toBe("read");
    for (let i = 0; i < 5; i++) t.fail(`${PREFIX}tasks/CC-7/mentions`, "GET", new TypeError("fetch failed"));
    await t.clock.advance(MINUTE);
    await t.page(id);
    await t.clock.advance(MINUTE);
    expect((await t.task(id)).mentions).toEqual(first);
    expect(t.logged.some((line) => /task \(mentions\): unreachable/.test(line))).toBe(true);
  });
});
