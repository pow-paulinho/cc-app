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
import { TestClock, testRuntime } from "../test-clock.ts";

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
  const { runtime, sent, logged, hold } = testRuntime(clock, stub);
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
  return { stub, facts, clock, sent, logged, hold, registry, reader, core, call, pair, view, reads, feeds, sinces, at };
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
    expect(t.reads().map((r) => r.path)).toEqual([`${PREFIX}tasks`, `${PREFIX}access-requests?state=pending`]);
    const view = await t.view();
    expect(view.status).toBe("ok");
    expect(view.counts).toEqual(countsOf(t.facts));
    // No zones, plans or grants with no window: the menu shows none of them.
    await t.clock.advance(5 * MINUTE);
    expect(t.reads().every((r) => /\/(tasks|access-requests\?state=pending|events(\?since=.*)?)$/.test(r.path))).toBe(true);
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
  test("1,500 tasks and 1,000 mirrored rows a minute, some dated an hour ahead: under 20 requests a minute with no window, with one open, and between, and no board-written event missed", async () => {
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
        t.facts.tasks.push(
          stubTask(BOARD, { id: `CC-${n}`, title: `Task ${n}`, state, created_at: t.at(-n * MINUTE), updated_at: t.at(-n * 60_000) }),
        );
      }
    }
    for (let i = 1; i <= 30; i++) t.facts.requests.push(stubRequest({ id: `REQ-${i}`, task_id: `CC-${i}`, zone_id: "core", reason: `R${i}` }));
    // An hour of the hook log already mirrored, before the core starts.
    for (let minute = 0; minute < 60; minute++) mirror(t, 1_000, random);
    for (const event of t.facts.events) event.t = new Date(Date.parse(event.t) - (60 - (n++ % 60)) * MINUTE).toISOString();
    expect(t.facts.tasks).toHaveLength(1_500);

    const act = board(t);
    await following(t);
    // Every board-written event, and when it landed.
    const acts: { type: string; task: string; at: number }[] = [];
    const record = (type: string, task: string) => acts.push({ type, task, at: t.clock.now });
    let todo = 241; // CC-241 to CC-540 are Todo
    let review = 41; // CC-41 to CC-240 are In Review
    let requests = 30;

    /** One phase: `minutes` of the flood, 1,000 rows a minute in steps of 10 seconds, with the board's acts mixed in. */
    const run = async (minutes: number, quiet: boolean, window: boolean) => {
      for (let step = 0; step < minutes * 6; step++) {
        mirror(t, step % 6 === 5 ? 165 : 167, random);
        if (window && step % 3 === 0) await t.call("reader.visible", { visible: true, forward: true });
        if (!quiet && step % 5 === 2) {
          // One of the seven, in turn, some dated up to 20 seconds before they land.
          const flight = Math.floor(random() * 20_000);
          switch (acts.length % 7) {
            case 0:
              act.gatePassed(`CC-${todo}`, flight);
              record("gate_passed", `CC-${todo++}`);
              break;
            case 1:
              act.handIn(`CC-${todo - 1}`, flight);
              record("transition", `CC-${todo - 1}`);
              break;
            case 2:
              act.close(`CC-${review}`, flight);
              record("close", `CC-${review++}`);
              break;
            case 3:
              act.cancel(`CC-${review}`, flight);
              record("canceled", `CC-${review++}`);
              break;
            case 4:
              act.request(`REQ-${++requests}`, "CC-1", flight);
              record("access_requested", "CC-1");
              break;
            case 5:
              act.decide(`REQ-${requests}`, "approved", flight);
              record("access_approved", "CC-1");
              break;
            default:
              act.decide(`REQ-${requests - 30}`, "denied", flight);
              record("access_denied", `CC-${requests - 30}`);
          }
        }
        await t.clock.advance(10_000);
      }
    };

    const phases: { from: number; to: number; window: boolean; quiet: boolean }[] = [];
    const phase = async (minutes: number, quiet: boolean, window: boolean) => {
      const from = t.clock.now;
      await run(minutes, quiet, window);
      phases.push({ from, to: t.clock.now, window, quiet });
    };
    // Twenty quiet minutes with no window: nothing that counts changes.
    await phase(20, true, false);
    // Twenty minutes with the board's acts, with no window.
    await phase(20, false, false);
    // A window, brought forward every 30 seconds, for ten minutes, the acts going on.
    await t.call("reader.visible", { visible: true });
    await phase(10, false, true);
    // It closes, and twenty more minutes go by, the last ten quiet.
    await t.call("reader.visible", { visible: false });
    await phase(10, false, false);
    await phase(10, true, false);

    const reads = t.reads();
    for (const request of t.sent) expect(request.method).toBe("GET");
    // Under 20 in any 60 seconds, in every phase and across their edges.
    expect(mostInAMinute(reads.map((r) => r.at))).toBeLessThan(20);
    // While nothing that counts changes, the feed costs a few requests a minute, and does not grow.
    for (const quiet of phases.filter((p) => p.quiet && !p.window)) {
      const last = reads.filter((r) => r.at >= quiet.to - 5 * MINUTE && r.at < quiet.to);
      expect(last.length / 5).toBeLessThanOrEqual(6);
    }
    // No board-written event missed: with no window, each is acted on within two refreshes
    // of landing (its task read, or the pending list); with one, the window's next full read covers it.
    for (const done of acts) {
      const inWindow = phases.some((p) => p.window && done.at >= p.from && done.at < p.to);
      const within = done.at + (inWindow ? 2 * MINUTE : 2 * READER.feedEveryMs + 5_000);
      const path = done.type.startsWith("access_") ? `${PREFIX}access-requests?state=pending` : `${PREFIX}tasks/${done.task}`;
      const read = reads.some(
        (r) => r.at > done.at && r.at <= within && (r.path === path || (inWindow && r.path === `${PREFIX}tasks`)),
      );
      expect({ ...done, read }).toEqual({ ...done, read: true });
    }
    expect(acts.length).toBeGreaterThanOrEqual(48);
    // And the menu's numbers are the board's.
    const view = await t.view();
    expect(view.status).toBe("ok");
    expect(view.counts).toEqual(countsOf(t.facts));
    expect(view.requests?.left_out ?? 0).toBe(Math.max(t.facts.requests.filter((r) => r.state === "pending").length - 20, 0));
    // The log names the board and how much, never what was read.
    for (const message of t.logged.filter((line) => line.startsWith("events "))) {
      expect(message).toMatch(/^events pow\/cc-app: (\d+ board events|\w+), \d+ pages, \d+ bytes, \d+ ms$/);
    }
  }, 120_000);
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
