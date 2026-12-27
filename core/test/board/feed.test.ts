// Following the events feed while no window shows boards (reader.follow), on a clock the
// tests move: the stub board's clock is the test's, so the board's Date header and the
// times it writes on its own events are the board's clock, and the Mac's wall clock can
// be set apart from it.

import { afterEach, describe, expect, test } from "bun:test";
import { BoardClient } from "../../src/board/client.ts";
import { feedFrom } from "../../src/board/feed.ts";
import { READER, Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import type { BoardView } from "../../src/board/view.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import {
  type BoardFacts,
  EVENTS_PAGE,
  type StubBoard,
  type StubEvent,
  startStubBoard,
  stubEvent,
  stubGrant,
  stubRequest,
  stubTask,
} from "../stub-board.ts";
import { fetchError, TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_feed0123456789abcdef";
const MINUTE = 60_000;
const PREFIX = `/v1/${BOARD}/`;

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A core on a test clock, reading a stub board whose clock is the test's. */
function setup(options: { dateHeader?: boolean } = {}) {
  const clock = new TestClock();
  const keys: Record<string, string> = { [BOARD]: KEY };
  const stub = startStubBoard(keys, { now: () => clock.now });
  stubs.push(stub);
  if (options.dateHeader === false) {
    // A board behind something that drops the Date header.
    const handle = stub.handle;
    stub.handle = async (request) => {
      const answer = await handle(request);
      const headers = new Headers(answer.headers);
      headers.delete("date");
      return new Response(answer.body, { status: answer.status, headers });
    };
  }
  // What the board answered, and when: a read counts as made only once it worked.
  const answered: { at: number; path: string; status: number }[] = [];
  // While `down` is set, the board's routes answer 503, as a board that cannot be reached;
  // a path in `broken` answers 500 every time, as one thing the board fails on.
  const outage = { down: false, broken: new Set<string>() };
  const handle = stub.handle;
  stub.handle = async (request) => {
    const url = new URL(request.url);
    const answer =
      outage.down && url.pathname.startsWith(PREFIX)
        ? new Response(JSON.stringify({ error: "down" }), { status: 503, headers: { "content-type": "application/json" } })
        : outage.broken.has(url.pathname + url.search)
          ? new Response(JSON.stringify({ error: "It threw." }), { status: 500, headers: { "content-type": "application/json" } })
          : await handle(request);
    answered.push({ at: clock.now, path: url.pathname + url.search, status: answer.status });
    return answer;
  };
  const { runtime, sent, logged, hold, fail } = testRuntime(clock, stub);
  const client = new BoardClient(runtime);
  const registry = new Registry(client, runtime);
  const reader = new Reader(runtime, client, registry);
  const core = new Core(runtime, client, registry, reader);
  let next = 0;
  const call = async (method: string, params?: unknown): Promise<Answer> => {
    const answer = await core.handle(JSON.stringify({ id: ++next, method, params }));
    if (answer === null) throw new Error(`${method} went unanswered`);
    return answer as Answer;
  };
  const pair = (key = KEY) =>
    call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key }] });
  const view = async (): Promise<BoardView & { revision: string }> => {
    const answer = await call("board.view", { board: BOARD });
    expect(problems(MESSAGE_TYPES["board.view.result"]!, answer)).toEqual([]);
    return { ...answer.result.view, revision: answer.result.revision };
  };
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX));
  const feeds = () => reads().filter((request) => request.path.startsWith(`${PREFIX}events`));
  /** The `since` each read of the feed sent, decoded as the board reads it. */
  const sinces = () => feeds().map((request) => new URL(`http://x${request.path}`).searchParams.get("since"));
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  const facts = stub.facts();
  return { stub, facts, clock, sent, answered, outage, logged, hold, fail, client, registry, reader, core, call, pair, view, reads, feeds, sinces, at };
}
type Setup = ReturnType<typeof setup>;

/** The board's own acts, as the board does them: the facts change, and it writes its event with its clock. */
function board(t: Setup) {
  /** An act whose event is dated `flightMs` before it lands: the board dates it when the act begins. */
  const write = (type: string, task_id: string, flightMs = 0, reason = type) =>
    t.facts.events.push(stubEvent({ task_id, t: t.at(-flightMs), type, reason, actor: "owner@example.com" }));
  const task = (id: string) => t.facts.tasks.find((candidate) => candidate.id === id)!;
  const move = (id: string, state: string, type: string, flightMs = 0) => {
    const moved = task(id);
    const from = moved.state;
    moved.state = state;
    moved.updated_at = t.at(0);
    if (state === "In Progress") t.facts.grants.set(id, stubGrant(BOARD, { task_id: id, expires: t.at(8 * 3_600_000) }));
    if (from === "In Progress") t.facts.grants.delete(id);
    write(type, id, flightMs, `${from} → ${state}`);
  };
  return {
    write,
    task,
    move,
    gatePassed: (id: string, flightMs = 0) => move(id, "In Progress", "gate_passed", flightMs),
    handIn: (id: string, flightMs = 0) => move(id, "In Review", "transition", flightMs),
    close: (id: string, flightMs = 0) => move(id, "Done", "close", flightMs),
    cancel: (id: string, flightMs = 0) => move(id, "Canceled", "canceled", flightMs),
    request: (id: string, taskId: string, flightMs = 0) => {
      t.facts.requests.push(
        stubRequest({ id, task_id: taskId, zone_id: "core", reason: "It needs the core.", created_at: t.at(-flightMs) }),
      );
      write("access_requested", taskId, flightMs);
    },
    decide: (id: string, state: "approved" | "denied", flightMs = 0) => {
      const request = t.facts.requests.find((candidate) => candidate.id === id)!;
      request.state = state;
      request.decided_at = t.at(-flightMs);
      write(state === "approved" ? "access_approved" : "access_denied", request.task_id, flightMs);
    },
  };
}

/** `count` rows a minute's worth of hook log, mirrored by machines: most dated a moment ago, one in ten up to an hour ahead. */
function mirror(t: Setup, count: number, random: () => number) {
  for (let i = 0; i < count; i++) {
    const ahead = random() < 0.1;
    const offset = ahead ? Math.ceil(random() * 3_600_000) : -Math.floor(random() * 5_000);
    t.facts.events.push(
      stubEvent({
        task_id: `CC-${1 + Math.floor(random() * 1_500)}`,
        t: t.at(offset),
        type: "mutation",
        tool: "Edit",
        path: `src/file-${Math.floor(random() * 500)}.ts`,
        actor: "agent",
      }),
    );
  }
}

/** A seeded generator, so the flood is the same every run. */
function seeded(seed: number) {
  let state = seed;
  return () => {
    state = (state * 1_103_515_245 + 12_345) % 2_147_483_648;
    return state / 2_147_483_648;
  };
}

/** The most of `times` that fall within any 60 seconds. */
function mostInAMinute(times: number[]): number {
  const sorted = [...times].sort((a, b) => a - b);
  let most = 0;
  for (let i = 0, j = 0; i < sorted.length; i++) {
    while (sorted[i]! - sorted[j]! >= MINUTE) j++;
    most = Math.max(most, i - j + 1);
  }
  return most;
}

/** The stub's counts, as a view counts them. */
function countsOf(facts: BoardFacts) {
  const count = (state: string) => facts.tasks.filter((task) => task.state === state).length;
  return {
    triage: count("Triage"),
    todo: count("Todo"),
    in_progress: count("In Progress"),
    in_review: count("In Review"),
    done: count("Done"),
    canceled: count("Canceled"),
  };
}

/** A small board: two tasks In Progress, one In Review, two Todo, one Done, one pending request. */
function smallBoard(t: Setup) {
  const add = (id: string, state: string, ago: number) =>
    t.facts.tasks.push(stubTask(BOARD, { id, title: `Task ${id}`, state, created_at: t.at(-ago - 1e6), updated_at: t.at(-ago) }));
  add("CC-1", "In Progress", 5 * MINUTE);
  add("CC-2", "In Progress", 4 * MINUTE);
  add("CC-3", "In Review", 3 * MINUTE);
  add("CC-4", "Todo", 2 * MINUTE);
  add("CC-5", "Todo", 90_000);
  add("CC-6", "Done", 10 * MINUTE);
  t.facts.grants.set("CC-1", stubGrant(BOARD, { task_id: "CC-1", expires: t.at(8 * 3_600_000) }));
  t.facts.requests.push(stubRequest({ id: "REQ-1", task_id: "CC-2", zone_id: "core", reason: "It reads.", created_at: t.at(-MINUTE) }));
}

/** Pairs the board and follows it with no window, through its first full read. */
async function following(t: Setup) {
  await t.pair();
  expect(await t.call("reader.follow", { follow: true })).toMatchObject({ result: { follow: true } });
  await t.clock.advance(0);
}

describe("following", () => {
  test("nothing is read with no window until the app asks the core to follow, and nothing once it stops", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    await t.clock.advance(10 * MINUTE);
    expect(t.reads()).toEqual([]);
    await t.call("reader.follow", { follow: true });
    await t.clock.advance(0);
    // The task facts too, whose review signals the menu shows (CC-35).
    expect(t.reads().map((r) => r.path)).toEqual([`${PREFIX}tasks`, `${PREFIX}access-requests?state=pending`, `${PREFIX}task-facts`]);
    const view = await t.view();
    expect(view.status).toBe("ok");
    expect(view.counts).toEqual(countsOf(t.facts));
    // No zones, plans or grants with no window: the menu shows none of them.
    await t.clock.advance(5 * MINUTE);
    expect(t.reads().every((r) => /\/(tasks|access-requests\?state=pending|task-facts|events(\?since=.*)?)$/.test(r.path))).toBe(true);
    expect(await t.call("reader.follow", { follow: false })).toMatchObject({ result: { follow: false } });
    const before = t.reads().length;
    await t.clock.advance(30 * MINUTE);
    expect(t.reads()).toHaveLength(before);
  });

  test("the feed is read every 30 seconds after the full read, and every task again every 15 minutes", async () => {
    const t = setup();
    smallBoard(t);
    await following(t);
    await t.clock.advance(31 * MINUTE);
    const tasks = t.reads().filter((r) => r.path === `${PREFIX}tasks`).map((r) => r.at);
    // A refresh every 30 seconds: the feed, or every task when the safety net is due.
    const rounds = [...new Set([...t.feeds().map((r) => r.at), ...tasks])].sort((a, b) => a - b);
    const gaps = rounds.slice(1).map((at, i) => at - rounds[i]!);
    expect(t.feeds()[0]!.at).toBe(t.reads()[0]!.at + READER.feedEveryMs);
    expect(Math.max(...gaps)).toBe(READER.feedEveryMs);
    expect(Math.min(...gaps)).toBe(READER.feedEveryMs);
    expect(tasks.map((at) => at - tasks[0]!)).toEqual([0, READER.safetyNetMs, 2 * READER.safetyNetMs]);
    // The interval PROTOCOL.md states, at most a minute.
    expect(READER.feedEveryMs).toBeLessThanOrEqual(MINUTE);
  });

  test("with a window open, the reader keeps the window's reads and reads no feed; it follows again once the window closes", async () => {
    const t = setup();
    smallBoard(t);
    await following(t);
    await t.clock.advance(2 * MINUTE + 5_000);
    await t.call("reader.visible", { visible: true });
    const opened = t.clock.now;
    await t.clock.advance(5 * MINUTE);
    const during = t.reads().filter((r) => r.at >= opened);
    expect(during.some((r) => r.path.includes("/events"))).toBe(false);
    expect(during.filter((r) => r.path === `${PREFIX}tasks`).length).toBeGreaterThanOrEqual(5);
    expect(during.some((r) => r.path === `${PREFIX}zones`)).toBe(true);
    await t.clock.advance(5_000);
    await t.call("reader.visible", { visible: false });
    const closed = t.clock.now;
    await t.clock.advance(2 * MINUTE);
    const after = t.reads().filter((r) => r.at >= closed);
    // The window's last full read is recent: the feed takes over from it, with no other full read.
    expect(after.some((r) => r.path === `${PREFIX}tasks`)).toBe(false);
    expect(after.filter((r) => r.path.includes("/events")).length).toBeGreaterThanOrEqual(3);
  });
});

describe("the feed's cursor", () => {
  test("since and next_since are sent back exactly as the board wrote them, and the row the inclusive since repeats is dropped", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await following(t);
    // A page and a half of a machine's rows dated in a form of its own, then the board's event.
    for (let i = 0; i < EVENTS_PAGE + 500; i++) {
      t.facts.events.push(stubEvent({ task_id: "CC-1", t: `${t.at(-50_000 + i).slice(0, 23)}+00:00`, type: "mutation", path: `f${i}` }));
    }
    act.handIn("CC-1");
    await t.clock.advance(READER.feedEveryMs);
    const sinces = t.sinces();
    // The second page's since is the first page's next_since, the 1000th row's t, as it was written.
    const ordered = [...t.facts.events].map((e) => e.t).sort();
    expect(sinces[1]).toBe(ordered[EVENTS_PAGE - 1]!);
    expect(sinces[1]).toEndWith("+00:00");
    // The task the board's event names is read once.
    const named = () => t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-1`);
    expect(named()).toHaveLength(1);
    expect((await t.view()).counts?.in_review).toBe(2);
    // Later refreshes read the event again, from a cursor at or before it, and drop it.
    await t.clock.advance(3 * READER.feedEveryMs);
    expect(named()).toHaveLength(1);
    for (const since of t.sinces().slice(2)) expect(since === null || since <= t.facts.events.at(-1)!.t).toBe(true);
  });

  test("a machine's row dated an hour ahead never moves the cursor past an event the board writes later", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await following(t);
    t.facts.events.push(stubEvent({ task_id: "CC-4", t: t.at(3_600_000), type: "mutation", path: "ahead.ts" }));
    await t.clock.advance(READER.feedEveryMs);
    // The board passes the gate on CC-4 ten seconds later: its event is dated before the machine's row.
    await t.clock.advance(10_000);
    act.gatePassed("CC-4");
    await t.clock.advance(READER.feedEveryMs);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-4`)).toHaveLength(1);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-4/grant`)).toHaveLength(1);
    const view = await t.view();
    expect(view.counts?.in_progress).toBe(3);
    expect(view.in_progress?.rows.find((row) => row.id === "CC-4")?.grant.state).toBe("granted");
    // No since was ever later than the board's clock less the margin.
    for (const request of t.feeds()) {
      const since = new URL(`http://x${request.path}`).searchParams.get("since");
      if (since !== null) expect(Date.parse(since)).toBeLessThanOrEqual(request.at - READER.feedMarginMs);
    }
  });

  test("an event the board dated when its act began, and wrote after the feed was read, is still read", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await following(t);
    for (let round = 0; round < 6; round++) {
      // A quick act, read at the next refresh, which a cursor at its time would pass...
      act.write("access_requested", "CC-2", 0);
      await t.clock.advance(READER.feedEveryMs);
    }
    // ...and a slow close that began 40 seconds ago, which lands only now.
    act.close("CC-3", 40_000);
    await t.clock.advance(READER.feedEveryMs);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-3`)).toHaveLength(1);
    expect((await t.view()).counts?.in_review).toBe(0);
  });

  test("each refresh reads each named task, the pending list and a grant at most once, and nothing else", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await following(t);
    const before = t.reads().length;
    act.request("REQ-2", "CC-1");
    act.request("REQ-3", "CC-1");
    act.decide("REQ-1", "approved");
    act.handIn("CC-2");
    act.gatePassed("CC-5");
    act.write("ask_amended", "CC-4");
    act.write("mention", "CC-4");
    act.write("plan", "CC-4");
    await t.clock.advance(READER.feedEveryMs);
    const paths = t.reads().slice(before).map((r) => r.path.slice(PREFIX.length)).filter((p) => !p.startsWith("events"));
    expect(paths.sort()).toEqual(["access-requests?state=pending", "tasks/CC-1", "tasks/CC-2", "tasks/CC-5", "tasks/CC-5/grant"]);
    const view = await t.view();
    expect(view.counts).toEqual(countsOf(t.facts));
    expect(view.requests?.rows.map((row) => row.id).sort()).toEqual(["REQ-2", "REQ-3"]);
    // Nothing new: the next refresh reads the feed only.
    const later = t.reads().length;
    await t.clock.advance(READER.feedEveryMs);
    expect(t.reads().slice(later).every((r) => r.path.includes("/events"))).toBe(true);
  });

  test("a patch writes no event: the safety net reads it within 15 minutes", async () => {
    const t = setup();
    smallBoard(t);
    await following(t);
    const task = t.facts.tasks.find((candidate) => candidate.id === "CC-4")!;
    task.title = "Patched";
    task.state = "In Review";
    await t.clock.advance(READER.safetyNetMs - 1_000);
    expect((await t.view()).counts?.in_review).toBe(1);
    await t.clock.advance(1_000);
    expect((await t.view()).counts?.in_review).toBe(2);
  });

  test("without the Date header, the board's own events and times still move the cursor, and none is missed", async () => {
    const t = setup({ dateHeader: false });
    smallBoard(t);
    const act = board(t);
    await following(t);
    const random = seeded(7);
    for (let minute = 0; minute < 20; minute++) {
      for (let second = 0; second < 60; second += 10) {
        mirror(t, 167, random);
        if (second === 30 && minute % 4 === 1) act.request(`REQ-${10 + minute}`, "CC-1");
        await t.clock.advance(10_000);
      }
    }
    await t.clock.advance(MINUTE);
    const view = await t.view();
    expect(view.requests?.rows).toHaveLength(6);
    expect(mostInAMinute(t.reads().map((r) => r.at))).toBeLessThan(20);
    // The cursor moved with the board's events.
    expect(new Set(t.sinces()).size).toBeGreaterThan(3);
  });
});

/** `minutes` of hook log already mirrored before now, 1,000 rows a minute, oldest first. */
function history(t: Setup, minutes: number) {
  const start = t.clock.now - minutes * MINUTE;
  for (let i = 0; i < minutes * 1_000; i++) {
    t.facts.events.push(
      stubEvent({ task_id: `CC-${1 + (i % 300)}`, t: new Date(start + i * 60).toISOString(), type: "mutation", tool: "Edit", path: `src/old-${i % 500}.ts`, actor: "agent" }),
    );
  }
}

/**
 * Where each refresh after `from`, up to `to`, read from: the head's since, then the
 * trail's. A refresh's reads go at one time on the test's clock, the board answering at once.
 */
function refreshSinces(t: Setup, from: number, to: number): (string | null)[] {
  return refreshes(t)
    .filter((refresh) => refresh.at > from && refresh.at <= to)
    .flatMap((refresh) => (refresh.sinces.length > 1 ? [refresh.sinces[0]!, refresh.sinces.at(-1)!] : refresh.sinces));
}

/** Each refresh's reads of the feed, by when they went: the head's pages, then the trail's. */
function refreshes(t: Setup): { at: number; sinces: (string | null)[] }[] {
  const found: { at: number; sinces: (string | null)[] }[] = [];
  for (const request of t.feeds()) {
    const since = new URL(`http://x${request.path}`).searchParams.get("since");
    const last = found.at(-1);
    if (last && last.at === request.at) last.sinces.push(since);
    else found.push({ at: request.at, sinces: [since] });
  }
  return found;
}

describe("a refresh that fails or stops part-way", () => {
  test("a read the board's events call for that fails stays owed: the board stays current, the head and the trail move on, and the next refresh tries it again, once", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    const t0 = t.clock.now;
    // A machine's rows that the head and the trail would each move to at the second refresh, not the first.
    t.facts.events.push(stubEvent({ task_id: "CC-4", t: t.at(-20_000), type: "mutation", path: "head.ts" }));
    t.facts.events.push(stubEvent({ task_id: "CC-4", t: t.at(-14 * MINUTE - 10_000), type: "mutation", path: "trail.ts" }));
    await following(t);
    await t.clock.advance(READER.feedEveryMs);
    const good = await t.view();
    expect(good.status).toBe("ok");
    expect(refreshSinces(t, t0, t.clock.now)).toEqual([new Date(t0 - MINUTE).toISOString(), new Date(t0 - 15 * MINUTE).toISOString()]);

    // CC-1 is handed in; its read answers 503 three times, which is the whole of one GET.
    act.handIn("CC-1");
    for (let i = 0; i < 3; i++) t.stub.next(`${PREFIX}tasks/CC-1`, { status: 503, body: { error: "down" } });
    const failedAt = t.clock.now;
    await t.clock.advance(READER.feedEveryMs + 2_000);
    expect(refreshSinces(t, failedAt, t.clock.now)).toEqual([new Date(t0 - MINUTE).toISOString(), new Date(t0 - 15 * MINUTE).toISOString()]);
    // The board answered everything, CC-1's read with a failure of that one thing: it is
    // current but for CC-1, which is owed, and the time of the last good read moves with it.
    const owed = await t.view();
    expect(owed.status).toBe("ok");
    expect(owed.counts?.in_review).toBe(1);
    expect(Date.parse(owed.last_ok_at!)).toBeGreaterThan(Date.parse(good.last_ok_at!));
    expect(t.logged.filter((line) => line.startsWith("owed "))).toEqual([
      "owed pow/cc-app: tasks/CC-1 failed (unreachable), 1 in a row; read again at the next refresh",
    ]);

    // The next refresh reads from where the rows moved the head and the trail, and tries
    // CC-1 again, once, though no new row names it.
    const release = t.hold(`${PREFIX}tasks/CC-1`);
    const nextAt = t.clock.now;
    await t.clock.advance(READER.feedEveryMs - 2_000);
    expect(refreshSinces(t, nextAt, t.clock.now)).toEqual([new Date(t0 - 20_000).toISOString(), new Date(t0 - 14 * MINUTE - 10_000).toISOString()]);
    expect((await t.view()).counts?.in_review).toBe(1);
    await release();
    const back = await t.view();
    expect(back.status).toBe("ok");
    expect(back.counts?.in_review).toBe(2);
    expect(Date.parse(back.last_ok_at!)).toBeGreaterThan(Date.parse(owed.last_ok_at!));
    // Nothing is owed: the next refresh reads the feed only, and CC-1 is not read again.
    const movedAt = t.clock.now;
    await t.clock.advance(READER.feedEveryMs);
    const handedIn = t.facts.events.find((event) => event.task_id === "CC-1")!.t;
    expect(refreshSinces(t, movedAt, t.clock.now)).toEqual([handedIn, new Date(t0 - 14 * MINUTE - 10_000).toISOString()]);
    await t.clock.advance(2 * READER.feedEveryMs);
    // Three tries in the refresh its event called for it, and one when it was owed.
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-1`)).toHaveLength(4);
  });

  test("one task whose read always fails holds up nothing else, and is tried less and less often: the board stays ok, another close is read at the next refresh, and the change shows at the read's first try once it works", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await following(t);
    await t.clock.advance(READER.feedEveryMs);
    // CC-1 is handed in, and the board answers 500 to every read of it; a minute and a half
    // later CC-2 is closed.
    t.outage.broken.add(`${PREFIX}tasks/CC-1`);
    act.handIn("CC-1");
    const from = t.clock.now;
    let closed = 0;
    const statuses: string[] = [];
    const lag: number[] = [];
    for (let step = 1; step <= 6 * 6; step++) {
      if (step === 9) {
        act.close("CC-2");
        closed = t.clock.now;
      }
      await t.clock.advance(10_000);
      if (step % 6 === 0) {
        const view = await t.view();
        statuses.push(view.status);
        lag.push(t.clock.now - Date.parse(view.last_ok_at!));
      }
    }
    // Six minutes of it: ok throughout, the last good read never more than a refresh ago,
    // and CC-2's close read at the next refresh.
    expect(statuses).toEqual(["ok", "ok", "ok", "ok", "ok", "ok"]);
    expect(Math.max(...lag)).toBeLessThanOrEqual(READER.feedEveryMs);
    const close = t.answered.find((a) => a.path === `${PREFIX}tasks/CC-2` && a.at > closed && a.status === 200)!;
    expect(close.at - closed).toBeLessThanOrEqual(READER.feedEveryMs);
    const view = await t.view();
    expect(view.counts?.done).toBe(2);
    expect(view.counts?.in_review).toBe(1);
    // The head and the trail moved past CC-1's event.
    const handedIn = t.facts.events.find((event) => event.task_id === "CC-1")!.t;
    const last = refreshes(t).at(-1)!;
    expect(last.sinces[0]! > handedIn).toBe(true);
    // CC-1 is read with the client's three tries in the refresh its event called for it,
    // then once at the next refresh, then once after a minute, two, and four: each wait
    // twice the last.
    const reads = t.reads().filter((r) => r.at > from);
    expect(reads.filter((r) => r.path === `${PREFIX}tasks/CC-1`).map((r) => r.at - from)).toEqual([
      30_000, 30_250, 31_250, 60_000, 120_000, 240_000,
    ]);
    expect(mostInAMinute(reads.map((r) => r.at))).toBeLessThanOrEqual(8);
    // The log says which read keeps failing, how often and when it is read next, once each
    // time the wait grows, and nothing the board answered.
    expect(t.logged.filter((line) => line.startsWith("owed "))).toEqual([
      "owed pow/cc-app: tasks/CC-1 failed (unreachable), 1 in a row; read again at the next refresh",
      "owed pow/cc-app: tasks/CC-1 failed (unreachable), 2 in a row; read again in 1 min",
      "owed pow/cc-app: tasks/CC-1 failed (unreachable), 3 in a row; read again in 2 min",
      "owed pow/cc-app: tasks/CC-1 failed (unreachable), 4 in a row; read again in 4 min",
    ]);
    expect(t.logged.some((line) => line.includes("threw"))).toBe(false);

    // The board reads CC-1 again: its change shows at the read's next try, four minutes on
    // from the last, well before the safety net.
    t.outage.broken.delete(`${PREFIX}tasks/CC-1`);
    const fixed = t.clock.now;
    await t.clock.advance(from + 480_000 - fixed - 1_000);
    expect((await t.view()).counts?.in_review).toBe(1);
    await t.clock.advance(1_000);
    const shown = await t.view();
    expect(shown.counts?.in_review).toBe(2);
    expect(shown.counts).toEqual(countsOf(t.facts));
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks`)).toHaveLength(1);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-1` && r.at > fixed)).toHaveLength(1);
    await t.clock.advance(2 * READER.feedEveryMs);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-1` && r.at > fixed)).toHaveLength(1);
    expect(t.logged.filter((line) => line.startsWith("owed "))).toHaveLength(4);
  });

  test("a read that always fails is owed until the safety net's full read reads every task: then it is read no more", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await following(t);
    const t0 = t.clock.now;
    t.outage.broken.add(`${PREFIX}tasks/CC-1`);
    act.handIn("CC-1");
    await t.clock.advance(READER.safetyNetMs - 1_000);
    expect((await t.view()).status).toBe("ok");
    expect((await t.view()).counts?.in_review).toBe(1);
    await t.clock.advance(1_000);
    // The full read holds CC-1 In Review, and nothing is owed any more.
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks`)).toHaveLength(2);
    const full = t.clock.now;
    expect((await t.view()).counts?.in_review).toBe(2);
    await t.clock.advance(3 * READER.feedEveryMs);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-1` && r.at >= full)).toHaveLength(0);
    expect((await t.view()).status).toBe("ok");
    expect(Date.parse((await t.view()).last_ok_at!)).toBeGreaterThan(t0 + READER.safetyNetMs);
  });

  test("a grant whose read always fails is tried less and less often, at most every 15 minutes, as the full read reads no grant; the board stays current, and the grant shows at its first try once the board answers it", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await following(t);
    await t.clock.advance(READER.feedEveryMs);
    // The gate passes CC-4, and for two hours the board answers 500 to every read of its grant.
    const grant = `${PREFIX}tasks/CC-4/grant`;
    t.outage.broken.add(grant);
    act.gatePassed("CC-4");
    const from = t.clock.now;
    const statuses = new Set<string>();
    const lag: number[] = [];
    for (let minute = 1; minute <= 120; minute++) {
      await t.clock.advance(MINUTE);
      const view = await t.view();
      statuses.add(view.status);
      lag.push(t.clock.now - Date.parse(view.last_ok_at!));
    }
    // The board is current throughout, but for the grant it owes: ok, and the last good read
    // never more than a refresh ago, not only at each full read.
    expect([...statuses]).toEqual(["ok"]);
    expect(Math.max(...lag)).toBeLessThanOrEqual(READER.feedEveryMs);
    expect((await t.view()).in_progress?.rows.find((row) => row.id === "CC-4")?.grant).toEqual({ state: "unread" });
    // Tried with the client's three tries in the refresh the gate called for it, then once a
    // try: at the next refresh, then after 1, 2, 4 and 8 minutes, then every 15.
    const tries = t.reads().filter((r) => r.path === grant).map((r) => r.at - from);
    expect(tries.slice(0, 3)).toEqual([30_000, 30_250, 31_250]);
    const gaps = tries.slice(3).map((at, i) => (at - (i === 0 ? 30_000 : tries[i + 2]!)) / 1_000);
    expect(gaps).toEqual([30, 60, 120, 240, 480, 900, 900, 900, 900, 900, 900]);
    // After the first half hour, under one grant read a minute: six in an hour and a half.
    const late = tries.filter((at) => at >= 30 * MINUTE);
    expect(late.length / 90).toBeLessThan(1);
    expect(late).toHaveLength(6);
    // One log line when it first failed and one each time its wait grew: six in two hours.
    expect(t.logged.filter((line) => line.startsWith("owed "))).toEqual([
      "owed pow/cc-app: tasks/CC-4/grant failed (unreachable), 1 in a row; read again at the next refresh",
      "owed pow/cc-app: tasks/CC-4/grant failed (unreachable), 2 in a row; read again in 1 min",
      "owed pow/cc-app: tasks/CC-4/grant failed (unreachable), 3 in a row; read again in 2 min",
      "owed pow/cc-app: tasks/CC-4/grant failed (unreachable), 4 in a row; read again in 4 min",
      "owed pow/cc-app: tasks/CC-4/grant failed (unreachable), 5 in a row; read again in 8 min",
      "owed pow/cc-app: tasks/CC-4/grant failed (unreachable), 6 in a row; read again in 15 min",
    ]);

    // The board answers the grant again: its next try reads it, and it is owed no more.
    t.outage.broken.delete(grant);
    const fixed = t.clock.now;
    const nextTry = from + tries.at(-1)! + READER.safetyNetMs;
    await t.clock.advance(nextTry - fixed - 1_000);
    expect(t.reads().filter((r) => r.path === grant && r.at > fixed)).toHaveLength(0);
    await t.clock.advance(1_000);
    expect(t.reads().filter((r) => r.path === grant && r.at > fixed)).toHaveLength(1);
    const read = await t.view();
    expect(read.status).toBe("ok");
    expect(read.in_progress?.rows.find((row) => row.id === "CC-4")?.grant.state).toBe("granted");
    await t.clock.advance(30 * MINUTE);
    expect(t.reads().filter((r) => r.path === grant && r.at > fixed)).toHaveLength(1);
    expect(t.logged.filter((line) => line.startsWith("owed "))).toHaveLength(6);
  }, 60_000);

  test("an owed read that reaches nothing says the board cannot be reached, and the rest wait with it for the next refresh", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await following(t);
    await t.clock.advance(READER.feedEveryMs);
    act.handIn("CC-1");
    act.handIn("CC-2");
    // The feed answers; then nothing does, for the three tries of CC-1's read.
    for (let i = 0; i < 3; i++) t.fail(`${PREFIX}tasks/CC-1`, "GET", fetchError("ECONNREFUSED", "Unable to connect."));
    const from = t.clock.now;
    await t.clock.advance(READER.feedEveryMs + 2_000);
    const down = await t.view();
    expect(down.status).toBe("unreachable");
    expect(down.message).toContain("refused the connection");
    expect(down.counts?.in_review).toBe(1);
    // CC-2's read waits for the next refresh with CC-1's; the log names no owed read, as none failed on its own.
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-2` && r.at > from)).toHaveLength(0);
    expect(t.logged.filter((line) => line.startsWith("owed "))).toEqual([]);
    expect(t.logged.at(-1)).toMatch(/^events pow\/cc-app: unreachable, 2 pages, \d+ bytes, \d+ ms$/);
    await t.clock.advance(READER.feedEveryMs - 2_000);
    const back = await t.view();
    expect(back.status).toBe("ok");
    expect(back.counts?.in_review).toBe(3);
    // Both read once more, from where the rows moved the head: their events are not read again.
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-1` && r.at > from)).toHaveLength(4);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-2` && r.at > from)).toHaveLength(1);
  });

  test("an owed read that met no answer holds the time of the last good read until it is read, though the board answers everything else", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await following(t);
    await t.clock.advance(READER.feedEveryMs);
    const good = await t.view();
    // The gate passes CC-5, and nothing answers the three tries of its grant's read.
    act.gatePassed("CC-5");
    for (let i = 0; i < 3; i++) t.fail(`${PREFIX}tasks/CC-5/grant`, "GET", fetchError("ECONNREFUSED", "Unable to connect."));
    await t.clock.advance(READER.feedEveryMs + 2_000);
    const down = await t.view();
    expect(down.status).toBe("unreachable");
    expect(down.last_ok_at).toBe(good.last_ok_at!);
    // A request names CC-5, whose own read the board then fails on: its grant waits for it.
    act.request("REQ-2", "CC-5");
    for (let i = 0; i < 3; i++) t.stub.next(`${PREFIX}tasks/CC-5`, { status: 500, body: { error: "It threw." } });
    await t.clock.advance(READER.feedEveryMs);
    const waiting = await t.view();
    expect(waiting.status).toBe("ok");
    expect(waiting.requests?.rows.map((row) => row.id).sort()).toEqual(["REQ-1", "REQ-2"]);
    expect(waiting.last_ok_at).toBe(good.last_ok_at!);
    // The next refresh reads the task, then the grant, each once: nothing holds it now.
    const from = t.clock.now;
    await t.clock.advance(READER.feedEveryMs);
    const back = await t.view();
    expect(back.in_progress?.rows.find((row) => row.id === "CC-5")?.grant.state).toBe("granted");
    expect(Date.parse(back.last_ok_at!)).toBeGreaterThan(Date.parse(good.last_ok_at!));
    const paths = t.reads().filter((r) => r.at > from).map((r) => r.path.slice(PREFIX.length)).filter((p) => !p.startsWith("events"));
    expect(paths).toEqual(["tasks/CC-5", "tasks/CC-5/grant"]);
  });

  test("the pending list and a grant whose reads fail stay owed: the full read reads the pending list and the tasks, and the grant is still read after it", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await following(t);
    const t0 = t.clock.now;
    // The last refresh before the safety net's full read.
    await t.clock.advance(READER.safetyNetMs - READER.feedEveryMs - 20_000);
    act.gatePassed("CC-5");
    act.request("REQ-2", "CC-1");
    act.handIn("CC-2");
    for (const path of ["tasks/CC-5/grant", "access-requests?state=pending", "tasks/CC-2"]) {
      for (let i = 0; i < 3; i++) t.stub.next(`${PREFIX}${path}`, { status: 500, body: { error: "It threw." } });
    }
    // The refresh, and the retries of the three reads that fail.
    await t.clock.advance(25_000);
    const owed = await t.view();
    expect(owed.status).toBe("ok");
    const five = owed.in_progress?.rows.find((row) => row.id === "CC-5");
    expect(five?.grant).toEqual({ state: "unread" });
    expect(owed.requests?.rows.map((row) => row.id)).toEqual(["REQ-1"]);
    expect(owed.counts?.in_review).toBe(1);
    expect(t.logged.filter((line) => line.startsWith("owed ")).map((line) => line.split(" ")[2])).toEqual([
      "tasks/CC-2",
      "access-requests?state=pending",
      "tasks/CC-5/grant",
    ]);
    // The safety net's full read reads every task and the pending list.
    await t.clock.advance(READER.feedEveryMs - 5_000);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks`)).toHaveLength(2);
    const full = t.clock.now;
    expect(full).toBe(t0 + READER.safetyNetMs);
    const read = await t.view();
    expect(read.counts?.in_review).toBe(2);
    expect(read.requests?.rows.map((row) => row.id).sort()).toEqual(["REQ-1", "REQ-2"]);
    // The next refresh reads the grant, which a full read does not, and nothing else it owed.
    await t.clock.advance(READER.feedEveryMs);
    const paths = t.reads().filter((r) => r.at > full).map((r) => r.path.slice(PREFIX.length)).filter((p) => !p.startsWith("events"));
    expect(paths).toEqual(["tasks/CC-5/grant"]);
    const done = await t.view();
    expect(done.in_progress?.rows.find((row) => row.id === "CC-5")?.grant.state).toBe("granted");
    expect(Date.parse(done.last_ok_at!)).toBeGreaterThan(full);
  });

  test("a refresh stopped part-way, by following stopping or a new key, keeps nothing either: the next reads the same rows again", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    const t0 = t.clock.now;
    t.facts.events.push(stubEvent({ task_id: "CC-4", t: t.at(-20_000), type: "mutation", path: "head.ts" }));
    t.facts.events.push(stubEvent({ task_id: "CC-4", t: t.at(-14 * MINUTE - 10_000), type: "mutation", path: "trail.ts" }));
    await following(t);
    await t.clock.advance(READER.feedEveryMs);
    let reviewed = 1;
    for (const [task, stop] of [
      ["CC-1", "follow"],
      ["CC-2", "key"],
    ] as const) {
      act.handIn(task);
      const release = t.hold(`${PREFIX}tasks/${task}`);
      const from = t.clock.now;
      await t.clock.advance(READER.feedEveryMs);
      const stopped = refreshSinces(t, from, t.clock.now);
      if (task === "CC-1") expect(stopped).toEqual([new Date(t0 - MINUTE).toISOString(), new Date(t0 - 15 * MINUTE).toISOString()]);
      if (stop === "follow") {
        await t.call("reader.follow", { follow: false });
        await t.call("reader.follow", { follow: true });
      } else {
        // A new key for the same board: its loop starts again, with what was read of it.
        const key = "ccm_feedfedcba9876543210";
        t.stub.machines.push({ key, tenant: "pow", repo: "cc-app", label: "This Mac", revoked: false });
        await t.pair(key);
      }
      await release();
      expect((await t.view()).counts?.in_review).toBe(reviewed);
      const again = t.clock.now;
      await t.clock.advance(READER.feedEveryMs);
      expect(refreshSinces(t, again, t.clock.now)).toEqual(stopped);
      expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/${task}` && r.at > again)).toHaveLength(1);
      reviewed += 1;
      expect((await t.view()).counts?.in_review).toBe(reviewed);
    }
  });
});

describe("what the board writes late", () => {
  test("the board's own writes, dated 90 seconds and 10 minutes before they land, are read by the trail before the safety net", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    const random = seeded(5);
    // Twenty minutes of the hook log already mirrored, and 1,000 rows a minute from now on:
    // the trail moves through it a page a refresh.
    history(t, 20);
    await following(t);
    const full = t.clock.now;
    await t.clock.advance(READER.feedEveryMs);
    // The board's janitor pauses CC-1 and its queue consumer CC-2, each dating the move when
    // its run began (autopilot.ts pauseExpired, worker.ts): the head has passed both times.
    act.move("CC-1", "Todo", "transition", 90_000);
    act.move("CC-2", "Todo", "transition", 10 * MINUTE);
    const landed = t.clock.now;
    const read = (task: string) => t.answered.find((a) => a.path === `${PREFIX}tasks/${task}` && a.at > landed && a.status === 200);
    for (let step = 0; step * 10_000 < READER.safetyNetMs - (landed - full) - 10_000; step++) {
      mirror(t, step % 6 === 5 ? 165 : 167, random);
      await t.clock.advance(10_000);
    }
    // Both read, one at a time, before the safety net reads every task again.
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks`)).toHaveLength(1);
    expect(read("CC-2")).toBeDefined();
    expect(read("CC-1")).toBeDefined();
    // The ten-minute one first: the trail reaches its time sooner.
    expect(read("CC-2")!.at).toBeLessThan(read("CC-1")!.at);
    const view = await t.view();
    expect(view.counts?.in_progress).toBe(0);
    expect(view.counts).toEqual(countsOf(t.facts));
    // Each refresh read from a minute behind the board's clock and from 15 minutes behind it.
    for (const refresh of refreshes(t)) {
      expect(Date.parse(refresh.sinces[0]!)).toBeLessThanOrEqual(refresh.at - READER.feedMarginMs);
      expect(Date.parse(refresh.sinces.at(-1)!)).toBeLessThanOrEqual(refresh.at - READER.trailMs);
    }
  });

  test("after a quiet stretch, the head starts at the board's clock and the trail 15 minutes before it: no backlog to page through", async () => {
    const t = setup();
    for (let i = 1; i <= 300; i++) {
      const state = i <= 40 ? "In Progress" : i <= 100 ? "In Review" : "Todo";
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${i}`, title: `Task ${i}`, state, created_at: t.at(-1e8 - i), updated_at: t.at(-61 * MINUTE - i * 1_000) }));
    }
    // An hour of the hook log behind the newest task: 60,000 rows.
    history(t, 60);
    const act = board(t);
    const random = seeded(9);
    await following(t);
    const start = t.clock.now;
    const flood = async (ms: number) => {
      for (let step = 0; step * 10_000 < ms; step++) {
        mirror(t, 167, random);
        await t.clock.advance(10_000);
      }
    };
    await flood(2 * MINUTE);
    act.close("CC-50");
    const landed = t.clock.now;
    await flood(5 * MINUTE);
    // The first refresh read from a minute and from 15 minutes before the full read.
    expect(refreshSinces(t, start, start + READER.feedEveryMs)).toEqual([new Date(start - MINUTE).toISOString(), new Date(start - 15 * MINUTE).toISOString()]);
    // The close is read at the next refresh.
    const read = t.answered.find((a) => a.path === `${PREFIX}tasks/CC-50` && a.at > landed && a.status === 200);
    expect(read!.at - landed).toBeLessThanOrEqual(READER.feedEveryMs);
    expect((await t.view()).counts).toEqual(countsOf(t.facts));
    // No backlog: two pages of the head and one of the trail a refresh, and the full read.
    expect(mostInAMinute(t.reads().filter((r) => r.at >= start).map((r) => r.at))).toBeLessThanOrEqual(8);
  });

  test("the full read's clock is the tasks answer's: a pending list that waits does not move the head past an event dated before it", async () => {
    const t = setup();
    smallBoard(t);
    const act = board(t);
    await t.pair();
    const credential = t.registry.credential(BOARD)!;
    // Eighteen requests to this board in this second: the pending list must wait for room.
    for (let i = 0; i < 18; i++) await t.client.get(credential, "mode", new AbortController().signal, {});
    await t.clock.advance(2_000);
    const tasksAt = t.clock.now;
    await t.call("reader.follow", { follow: true });
    await t.clock.advance(1_000);
    // CC-1 is handed in, its event dated 3.5 seconds before it lands: after the tasks answer
    // the full read holds, before the pending list's.
    act.handIn("CC-1", 3_500);
    await t.clock.advance(MINUTE + READER.feedEveryMs);
    const pending = t.reads().find((r) => r.path === `${PREFIX}access-requests?state=pending`)!;
    expect(pending.at - tasksAt).toBeGreaterThanOrEqual(55_000);
    // The head starts a minute before the tasks answer, before the event.
    expect(t.sinces()[0]).toBe(new Date(tasksAt - MINUTE).toISOString());
    const first = t.feeds()[0]!.at;
    expect(t.reads().some((r) => r.path === `${PREFIX}tasks/CC-1` && r.at >= first && r.at < first + 5_000)).toBe(true);
    expect((await t.view()).counts?.in_review).toBe(2);
  });

  test("without the Date header, a machine's row never moves the head: on an empty board, one dated an hour ahead, then the gate passes", async () => {
    const t = setup({ dateHeader: false });
    const act = board(t);
    t.facts.events.push(stubEvent({ task_id: "CC-1", t: t.at(-5_000), type: "mutation", path: "before.ts" }));
    const ahead = t.at(3_600_000);
    t.facts.events.push(stubEvent({ task_id: "CC-1", t: ahead, type: "mutation", path: "ahead.ts" }));
    await following(t);
    await t.clock.advance(READER.feedEveryMs);
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-1", title: "New", state: "Todo", created_at: t.at(0), updated_at: t.at(0) }));
    await t.clock.advance(5_000);
    act.gatePassed("CC-1");
    await t.clock.advance(4 * READER.feedEveryMs);
    expect(t.sinces()).not.toContain(ahead);
    for (const since of t.sinces()) if (since !== null) expect(since < ahead).toBe(true);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-1`)).toHaveLength(1);
    expect((await t.view()).counts?.in_progress).toBe(1);
  });
});

describe("the statuses while following", () => {
  test("cannot be reached: the last counts stay with the time of the last good read, and the board recovers on its own", async () => {
    const t = setup();
    smallBoard(t);
    await following(t);
    await t.clock.advance(2 * READER.feedEveryMs);
    const good = await t.view();
    expect(good.status).toBe("ok");
    for (let i = 0; i < 9; i++) t.stub.next(`${PREFIX}events`, { status: 503, body: { error: "down" } });
    await t.clock.advance(READER.feedEveryMs + 2_000);
    const down = await t.view();
    expect(down.status).toBe("unreachable");
    expect(down.counts).toEqual(good.counts!);
    expect(down.last_ok_at).toBe(good.last_ok_at!);
    // Two more refreshes fail; the third reads it again, on its own.
    await t.clock.advance(2 * READER.feedEveryMs);
    expect((await t.view()).status).toBe("unreachable");
    board(t).handIn("CC-1");
    await t.clock.advance(READER.feedEveryMs);
    const back = await t.view();
    expect(back.status).toBe("ok");
    expect(back.counts?.in_review).toBe(2);
    expect(Date.parse(back.last_ok_at!)).toBeGreaterThan(Date.parse(good.last_ok_at!));
  });

  test("not paired any more: a 401 stops every read, keeps the counts, and a new key reads again", async () => {
    const t = setup();
    smallBoard(t);
    await following(t);
    const good = await t.view();
    t.stub.next(`${PREFIX}events`, { status: 401, body: { error: "That session is not valid any more. Sign in again." } });
    await t.clock.advance(READER.feedEveryMs);
    const view = await t.view();
    expect(view.status).toBe("not_paired");
    expect(view.counts).toEqual(good.counts!);
    const before = t.reads().length;
    await t.clock.advance(30 * MINUTE);
    expect(t.reads()).toHaveLength(before);
    expect(t.registry.credential(BOARD)?.key).toBe(KEY);
  });
});

describe("the budget", () => {
  test("1,500 tasks and 1,000 mirrored rows a minute, some dated an hour ahead: under 20 requests a minute with no window and with one, and no board-written event missed", async () => {
    const t = setup();
    const random = seeded(42);
    const states: [string, number][] = [
      ["In Progress", 40],
      ["In Review", 200],
      ["Todo", 300],
      ["Done", 900],
      ["Triage", 50],
      ["Canceled", 10],
    ];
    let n = 0;
    for (const [state, count] of states) {
      for (let i = 0; i < count; i++) {
        n += 1;
        // The newest task was last changed an hour ago: the feed starts at the board's clock all the same.
        t.facts.tasks.push(
          stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state, created_at: t.at(-1e8 - n), updated_at: t.at(-61 * MINUTE - n * 1_000) }),
        );
      }
    }
    for (let i = 1; i <= 30; i++) t.facts.requests.push(stubRequest({ id: `REQ-${i}`, task_id: `CC-${i}`, zone_id: "core", reason: `R${i}` }));
    // An hour of the hook log already mirrored, behind the newest task: 60,000 rows.
    history(t, 60);
    expect(t.facts.tasks).toHaveLength(1_500);

    const act = board(t);
    await following(t);

    /** Every board-written event: what it changed, when it landed, and the time it carries. */
    type Act = { type: string; task: string; request?: string; landed: number; dated: number; window: boolean };
    const acts: Act[] = [];
    const checked = new Set<Act>();
    /** When an act last changed each task and request. */
    const changed = new Map<string, number>();
    let windowOpen = false;
    let todo = 241; // CC-241 to CC-540 are Todo
    let review = 41; // CC-41 to CC-240 are In Review
    let requests = 30;
    let failed = 0;
    const record = (type: string, task: string, flight: number, request?: string) => {
      const a: Act = { type, task, landed: t.clock.now, dated: t.clock.now - flight, window: windowOpen };
      if (request) a.request = request;
      acts.push(a);
      changed.set(request ?? task, t.clock.now);
    };

    /**
     * When an act must show: with a window, at its next full reads; with none, within two
     * refreshes; one the board dated more than the head's minute before it landed, once the
     * trail has reached its time.
     */
    const deadline = (a: Act) =>
      a.window
        ? a.landed + 2 * MINUTE
        : a.landed - a.dated > READER.feedMarginMs
          ? Math.max(a.landed, a.dated + READER.trailMs) + 2 * READER.feedEveryMs + 5_000
          : a.landed + 2 * READER.feedEveryMs + 5_000;
    /**
     * No board-written event missed: by its deadline the board answered a read of what it
     * changed, sent after it landed (the task, or every task; the pending list), and the
     * view shows the change, unless a later act changed the same task or request again.
     */
    const check = async () => {
      const due = acts.filter((a) => !checked.has(a) && deadline(a) <= t.clock.now);
      if (due.length === 0) return;
      const view = await t.view();
      for (const a of due) {
        checked.add(a);
        const paths = a.type.startsWith("access_") ? [`${PREFIX}access-requests?state=pending`] : [`${PREFIX}tasks/${a.task}`, `${PREFIX}tasks`];
        const read = t.answered.some((r) => r.at > a.landed && r.at <= deadline(a) && r.status === 200 && paths.includes(r.path));
        let shown = true;
        if ((changed.get(a.request ?? a.task) ?? 0) <= a.landed) {
          const listed = (rows: { id: string }[] | undefined, id: string | undefined) => (rows ?? []).some((row) => row.id === id);
          if (a.type === "gate_passed") shown = listed(view.in_progress?.rows, a.task);
          if (a.type === "transition") shown = listed(view.in_review?.rows, a.task);
          if (a.type === "access_requested") shown = listed(view.requests?.rows, a.request);
          if (a.type === "access_approved" || a.type === "access_denied") shown = !listed(view.requests?.rows, a.request);
        }
        expect({ ...a, read, shown }).toEqual({ ...a, read: true, shown: true });
      }
    };

    const phases = new Map<string, { from: number; to: number }>();
    /**
     * One phase: `minutes` of the flood, 1,000 rows a minute in steps of 10 seconds, with
     * the board's acts mixed in when `acts`. With `late`, every fourth act is dated 90
     * seconds or 10 minutes before it lands, as the board's scheduled work and queue
     * consumer date theirs; with `fail`, each hand-in's first read answers 503 three times.
     */
    const run = async (name: string, minutes: number, options: { acts?: boolean; late?: boolean; fail?: boolean; forward?: boolean } = {}) => {
      const from = t.clock.now;
      for (let step = 0; step < minutes * 6; step++) {
        mirror(t, step % 6 === 5 ? 165 : 167, random);
        if (options.forward && step % 3 === 0) await t.call("reader.visible", { visible: true, forward: true });
        if (options.acts && step % 5 === 2) {
          const late = options.late && acts.length % 4 === 3;
          const flight = late ? (acts.length % 8 === 3 ? 90_000 : 10 * MINUTE) : Math.floor(random() * 20_000);
          // One of the seven, in turn.
          switch (acts.length % 7) {
            case 0:
              act.gatePassed(`CC-${todo}`, flight);
              record("gate_passed", `CC-${todo++}`, flight);
              break;
            case 1: {
              const task = `CC-${todo - 1}`;
              if (options.fail && !late) {
                failed += 1;
                for (let i = 0; i < 3; i++) t.stub.next(`${PREFIX}tasks/${task}`, { status: 503, body: { error: "down" } });
              }
              act.handIn(task, flight);
              record("transition", task, flight);
              break;
            }
            case 2:
              act.close(`CC-${review}`, flight);
              record("close", `CC-${review++}`, flight);
              break;
            case 3:
              act.cancel(`CC-${review}`, flight);
              record("canceled", `CC-${review++}`, flight);
              break;
            case 4:
              act.request(`REQ-${++requests}`, "CC-1", flight);
              record("access_requested", "CC-1", flight, `REQ-${requests}`);
              break;
            case 5:
              act.decide(`REQ-${requests}`, "approved", flight);
              record("access_approved", "CC-1", flight, `REQ-${requests}`);
              break;
            default:
              act.decide(`REQ-${requests - 30}`, "denied", flight);
              record("access_denied", `CC-${requests - 30}`, flight, `REQ-${requests - 30}`);
          }
        }
        await t.clock.advance(10_000);
        await check();
      }
      phases.set(name, { from, to: t.clock.now });
    };
    const most = (name: string) => {
      const phase = phases.get(name)!;
      return mostInAMinute(t.reads().filter((r) => r.at >= phase.from && r.at < phase.to).map((r) => r.at));
    };

    // Twenty quiet minutes with no window, then ten with one open: nothing that counts changes.
    await run("quiet", 20);
    await t.call("reader.visible", { visible: true });
    windowOpen = true;
    await run("quiet window", 10);
    await t.call("reader.visible", { visible: false });
    windowOpen = false;
    // Twenty minutes of the board's acts with no window, some dated late, some reads failing.
    await run("acts", 20, { acts: true, late: true, fail: true });
    // A window, brought forward every 30 seconds, for ten minutes, the acts going on.
    await t.call("reader.visible", { visible: true });
    windowOpen = true;
    await run("acts window", 10, { acts: true, forward: true });
    await t.call("reader.visible", { visible: false });
    windowOpen = false;
    await run("acts closed", 10, { acts: true });
    // A backlog: a minute after the safety net's next full read, the board cannot be reached
    // for 11 minutes while machines go on writing; then one machine sends 20,000 rows it
    // held, dated over the last 10 minutes.
    const fulls = () => t.reads().filter((r) => r.path === `${PREFIX}tasks`).length;
    const before = fulls();
    while (fulls() === before) await run("before the outage", 1 / 6);
    await run("before the outage", 1);
    expect(checked.size).toBe(acts.length);
    t.outage.down = true;
    await run("outage", 11);
    t.outage.down = false;
    for (let i = 0; i < 20_000; i++) {
      t.facts.events.push(stubEvent({ task_id: `CC-${1 + (i % 1_500)}`, t: t.at(-Math.floor(random() * 10 * MINUTE)), type: "mutation", path: `held-${i}.ts`, actor: "agent" }));
    }
    await run("backlog", 6);
    await run("quiet again", 20);

    const reads = t.reads();
    for (const request of t.sent) expect(request.method).toBe("GET");
    // Under 20 in any 60 seconds, in every phase and across their edges.
    expect(mostInAMinute(reads.map((r) => r.at))).toBeLessThan(20);
    // Where nothing the board's events name is owed, the reader never waits for the 19 it
    // allows itself: no 60 seconds hold more than 18. Quiet with no window, on this board
    // that answers at once: two refreshes a minute, each two pages of the head (the minute
    // and a half since the last, then the rows dated ahead) and one of the trail, and a full
    // read every 15 minutes: 8.
    expect(most("quiet")).toBeLessThanOrEqual(8);
    expect(most("quiet again")).toBeLessThanOrEqual(8);
    // Quiet with a window: the window's own reads, under the 19 of PROTOCOL.md ("The board
    // reader"), as the task facts never ride with zones and plans (CC-35).
    expect(most("quiet window")).toBeLessThanOrEqual(18);
    // Catching up after the outage: four pages of the head and one of the trail a refresh;
    // three refreshes share a minute when the first one's read was retried; and the full
    // read the safety net calls for, with its task facts: 18. Reading more pages a refresh
    // waits for the limit.
    expect(most("backlog")).toBeLessThanOrEqual(18);

    // Every act was checked, none missed, of all seven kinds, some late and some whose read failed.
    expect(checked.size).toBe(acts.length);
    expect(acts.length).toBe(48);
    expect(new Set(acts.map((a) => a.type)).size).toBe(7);
    expect(acts.filter((a) => a.landed - a.dated === 10 * MINUTE).length).toBeGreaterThanOrEqual(3);
    expect(acts.filter((a) => a.landed - a.dated === 90_000).length).toBeGreaterThanOrEqual(3);
    expect(failed).toBeGreaterThanOrEqual(3);
    expect(t.answered.filter((a) => /\/tasks\/CC-\d+$/.test(a.path) && a.status === 503)).toHaveLength(3 * failed);
    // And the menu's numbers are the board's.
    const view = await t.view();
    expect(view.status).toBe("ok");
    expect(view.counts).toEqual(countsOf(t.facts));
    expect(view.requests?.left_out ?? 0).toBe(Math.max(t.facts.requests.filter((r) => r.state === "pending").length - 20, 0));
    // The log names the board and how much, never what was read.
    for (const message of t.logged.filter((line) => line.startsWith("events "))) {
      expect(message).toMatch(/^events pow\/cc-app: (\d+ board events|\w+), \d+ pages, \d+ bytes, \d+ ms$/);
    }
  }, 300_000);
});

describe("the feed's pages", () => {
  test("a page names its rows' times, which rows the board wrote, and the task each names", () => {
    const rows = [
      stubEvent({ task_id: "CC-1", t: "2026-12-11T18:00:00.000Z", type: "gate_passed" }),
      stubEvent({ task_id: "CC-1", t: "2026-12-11T18:00:01Z", type: "mutation" }),
      stubEvent({ task_id: "ccm_0123456789abcdef0123456789abcdef", t: "2026-12-11T18:00:02.000Z", type: "close" }),
    ] satisfies StubEvent[];
    const page = feedFrom({ events: rows, next_since: "2026-12-11T18:00:02.000Z" });
    expect(page?.nextSince).toBe("2026-12-11T18:00:02.000Z");
    expect(page?.rows.map((row) => [row.t, row.board, row.task])).toEqual([
      ["2026-12-11T18:00:00.000Z", "gate_passed", "CC-1"],
      ["2026-12-11T18:00:01Z", undefined, undefined],
      // A task id shaped like a key is never read.
      ["2026-12-11T18:00:02.000Z", "close", undefined],
    ]);
    expect(feedFrom({ events: "no" })).toBeNull();
    expect(feedFrom({ events: [], next_since: 3 })).toBeNull();
  });
});
