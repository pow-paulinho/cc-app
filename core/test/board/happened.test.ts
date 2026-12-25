// What happened on a board, from the board's own events in the feed the reader already
// follows (CC-32): a decision on an access request, and a task closed, sent back, paused or
// canceled. The rows come from a recorded page of the board's events feed, as the board
// writes them (recorded/events-page.json), dated on the test's clock.

import { afterEach, describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { feedFrom, happenedOf } from "../../src/board/feed.ts";
import { READER, Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import type { BoardView, EventRow } from "../../src/board/view.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, VIEW_ROWS } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, type StubEvent, startStubBoard, stubEvent, stubTask } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_happened0123456789abcdef";
const MINUTE = 60_000;
const PREFIX = `/v1/${BOARD}/`;

/** The recorded page: the board's own rows of every kind, its machines' rows, and rows that must say nothing. */
const RECORDED = JSON.parse(readFileSync(join(import.meta.dir, "recorded", "events-page.json"), "utf8")) as { events: StubEvent[] };

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A stub board on a test clock, with a task for every id the recorded page names. */
function board() {
  const clock = new TestClock();
  const stub = startStubBoard({ [BOARD]: KEY }, { now: () => clock.now });
  stubs.push(stub);
  const facts = stub.facts();
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  for (let n = 9; n <= 22; n++) {
    facts.tasks.push(stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state: "In Progress", created_at: at(-9e6), updated_at: at(-9e6) }));
  }
  /** Writes the recorded rows, the first dated `fromMs` from now and each a second after the one before. */
  const record = (fromMs: number) => {
    RECORDED.events.forEach((row, i) => {
      const t = at(fromMs + i * 1_000);
      // A time not in the board's own form stays so: such a row says nothing.
      facts.events.push({ ...row, t: row.t.endsWith(".000Z") ? t : `${t.slice(0, 19)}Z` });
    });
  };
  return { clock, stub, facts, at, record };
}
type Board = ReturnType<typeof board>;

/** A core on the board: an app launched, or launched again. */
function core(b: Board) {
  const { runtime, sent } = testRuntime(b.clock, b.stub);
  const client = new BoardClient(runtime);
  const registry = new Registry(client, runtime);
  const reader = new Reader(runtime, client, registry);
  const handler = new Core(runtime, client, registry, reader);
  let next = 0;
  const call = async (method: string, params?: unknown): Promise<Answer> => {
    const answer = await handler.handle(JSON.stringify({ id: ++next, method, params }));
    if (answer === null) throw new Error(`${method} went unanswered`);
    return answer as Answer;
  };
  const view = async (): Promise<BoardView & { revision: string }> => {
    const answer = await call("board.view", { board: BOARD });
    expect(problems(MESSAGE_TYPES["board.view.result"]!, answer)).toEqual([]);
    return { ...answer.result.view, revision: answer.result.revision };
  };
  /** Pairs the board and follows it with no window, through its first full read. */
  const follow = async () => {
    await call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: b.stub.base, key: KEY }] });
    await call("reader.follow", { follow: true });
    await b.clock.advance(0);
  };
  const quit = () => reader.stop();
  return { call, view, follow, quit, sent, reads: () => sent.filter((r) => r.path.startsWith(PREFIX)) };
}

/** What the recorded page says happened, newest first, as the view lists it. */
const RECORDED_HAPPENED: Omit<EventRow, "t">[] = [
  { kind: "approved", task_id: "CC-21", task_title: "Task 21" },
  { kind: "canceled", task_id: "CC-18", task_title: "Task 18" },
  { kind: "paused", task_id: "CC-17", task_title: "Task 17" },
  { kind: "paused", task_id: "CC-16", task_title: "Task 16" },
  { kind: "sent_back", task_id: "CC-11", task_title: "Task 11" },
  { kind: "closed", task_id: "CC-10", task_title: "Task 10" },
  { kind: "denied", task_id: "CC-13", task_title: "Task 13", zone_name: "Database schema", mode: "read" },
  { kind: "approved", task_id: "CC-12", task_title: "Task 12", zone_name: "Release and signing", mode: "write" },
];

describe("what happened, from the board's own events (CC-32)", () => {
  test("a recorded page: each of the board's own events that says what happened is read in the board's words; nothing else is", () => {
    const page = feedFrom(RECORDED);
    expect(page).not.toBeNull();
    const said = page!.rows.filter((row) => row.happened).map((row) => [row.task, row.happened]);
    expect(said).toEqual([
      ["CC-12", { kind: "approved", zone: "Release and signing", mode: "write" }],
      ["CC-13", { kind: "denied", zone: "Database schema", mode: "read" }],
      // Of a close's three rows, its warning and its override say nothing: the move does.
      ["CC-10", { kind: "closed" }],
      ["CC-11", { kind: "sent_back" }],
      // A pause by a person and by the board's janitor alike.
      ["CC-16", { kind: "paused" }],
      ["CC-17", { kind: "paused" }],
      ["CC-18", { kind: "canceled" }],
      // A decision whose reason does not word the zone is still a decision.
      ["CC-21", { kind: "approved" }],
    ]);
    // A start, a renewal, a hand-in, a triage, a request, a proof and a machine's row that
    // quotes the board say nothing; nor does a row with a key for a task, or a time in
    // another form.
    for (const row of page!.rows.filter((r) => !r.happened)) expect(["CC-10", "CC-14", "CC-15", "CC-9", "CC-20", "CC-21", "CC-22", "CC-19", undefined]).toContain(row.task);
    expect(happenedOf("close", "warning — In Review → Done")).toBeUndefined();
    expect(happenedOf("transition", "In Review → In Progress")).toBeUndefined();
    expect(happenedOf("gate_passed", "In Progress → Todo")).toBeUndefined();
    expect(happenedOf("access_denied", null)).toEqual({ kind: "denied" });
    expect(happenedOf("access_approved", "write on ccm_0123456789abcdef0123456789abcdef — approved")).toEqual({
      kind: "approved",
      zone: "ccm_[redacted]",
      mode: "write",
    });
  });

  test("following, the view lists what happened once each, newest first, with each task's title, and nothing of a reason or of who did it", async () => {
    const b = board();
    const app = core(b);
    await app.follow();
    // No refresh from the feed yet: the list is not made.
    expect((await app.view()).events).toBeUndefined();

    await b.clock.advance(5_000);
    b.record(-4_000);
    // The refresh reads each task the rows name, within the reader's 19 requests a minute.
    await b.clock.advance(2 * MINUTE);
    const view = await app.view();
    expect(view.events?.rows.map(({ t, ...row }) => row)).toEqual(RECORDED_HAPPENED);
    expect(view.events?.left_out).toBe(0);
    // Each row carries the time the board wrote on it.
    expect(view.events?.rows[0]?.t).toBe(b.facts.events.find((e) => e.task_id === "CC-21" && e.type === "access_approved")?.t);
    const text = JSON.stringify(view.events);
    for (const words of ["owner@example.com", "board:janitor", "board's API", "Superseded", "sent back:", "sha256", "via mac", "for 4h", "ccm_"]) {
      expect(text).not.toContain(words);
    }

    // Read again by the trail at the next refreshes: kept once.
    await b.clock.advance(4 * READER.feedEveryMs);
    expect((await app.view()).events).toEqual(view.events);
    // No request the board was not already sent: the feed, the tasks its events name, the pending list, grants and the task facts (CC-35).
    for (const request of app.sent) expect(request.method).toBe("GET");
    for (const request of app.reads()) {
      expect(request.path).toMatch(/^\/v1\/pow\/cc-app\/(tasks|tasks\/CC-\d+|tasks\/CC-\d+\/grant|access-requests\?state=pending|task-facts|events(\?since=.*)?)$/);
    }
  });

  test("the list holds the newest 15, and counts the older ones it holds no more", async () => {
    const b = board();
    const app = core(b);
    await app.follow();
    await b.clock.advance(5_000);
    for (let i = 0; i < 20; i++) {
      b.facts.events.push(stubEvent({ task_id: `CC-${9 + (i % 14)}`, t: b.at(-4_000 + i * 10), type: "canceled", reason: "Todo → Canceled — Not needed." }));
    }
    await b.clock.advance(2 * MINUTE);
    const view = await app.view();
    expect(view.events?.rows).toHaveLength(VIEW_ROWS.events);
    expect(view.events?.left_out).toBe(5);
    expect(view.events?.rows[0]?.t).toBe(b.facts.events.at(-1)?.t);
    b.facts.events.push(
      stubEvent({ task_id: "CC-9", t: b.at(0), type: "close", reason: "In Review → Done" }),
      stubEvent({ task_id: "CC-10", t: b.at(1), type: "close", reason: "In Review → Done" }),
    );
    await b.clock.advance(2 * MINUTE);
    const later = await app.view();
    expect(later.events?.rows.slice(0, 2).map((row) => [row.task_id, row.kind])).toEqual([
      ["CC-10", "closed"],
      ["CC-9", "closed"],
    ]);
    expect(later.events?.left_out).toBe(7);
  });

  test("a core started afresh reads the last 15 minutes' events again, and nothing older: the app's ledger, not the core, tells them seen", async () => {
    const b = board();
    // Twenty minutes before the app starts, and ten minutes before.
    b.facts.events.push(stubEvent({ task_id: "CC-9", t: b.at(-20 * MINUTE), type: "close", reason: "In Review → Done" }));
    b.record(-10 * MINUTE);
    const first = core(b);
    await first.follow();
    await b.clock.advance(2 * MINUTE);
    const view = await first.view();
    // The trail reads 15 minutes back: what happened 10 minutes ago, not 20.
    expect(view.events?.rows.map(({ t, ...row }) => row)).toEqual(RECORDED_HAPPENED);
    first.quit();

    // The app quits and starts again two minutes later: a new core, with nothing of the last one's.
    await b.clock.advance(2 * MINUTE);
    const second = core(b);
    await second.follow();
    await b.clock.advance(2 * MINUTE);
    expect((await second.view()).events?.rows).toEqual(view.events?.rows);
    second.quit();
  });

  test("with a window open the feed is not read and the list is not made; a refresh whose feed read fails keeps nothing, and the next keeps it once", async () => {
    const b = board();
    const app = core(b);
    await app.call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: b.stub.base, key: KEY }] });
    await app.call("reader.visible", { visible: true });
    await b.clock.advance(0);
    b.record(-4_000);
    await b.clock.advance(3 * MINUTE);
    expect((await app.view()).events).toBeUndefined();
    expect(app.reads().some((r) => r.path.includes("/events"))).toBe(false);

    // The window closes: the feed takes over from its last full read, whose trail reads what
    // happened while it was open, in the 15 minutes before.
    const handle = b.stub.handle;
    let failing = 1;
    b.stub.handle = async (request) => {
      if (new URL(request.url).pathname.endsWith("/events") && failing > 0) {
        failing -= 1;
        return new Response(JSON.stringify({ error: "It threw." }), { status: 400, headers: { "content-type": "application/json", "cc-protocol": "1" } });
      }
      return handle(request);
    };
    await app.call("reader.follow", { follow: true });
    await app.call("reader.visible", { visible: false });
    await b.clock.advance(READER.feedEveryMs);
    expect((await app.view()).events).toBeUndefined();
    await b.clock.advance(2 * MINUTE);
    expect((await app.view()).events?.rows.map(({ t, ...row }) => row)).toEqual(RECORDED_HAPPENED);
  });
});
