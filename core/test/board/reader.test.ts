// The board reader, on a clock the tests move: what it reads and when, what its view
// holds, and what it does when the board answers anything but its lists.

import { afterEach, describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { READER, Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import {
  type BoardView,
  buildView,
  type GrantFacts,
  line,
  naturalCompare,
  paragraph,
  type PlanFacts,
  type RequestFacts,
  revisionOf,
  type TaskFacts,
  type ZoneFacts,
} from "../../src/board/view.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, VIEW_LEFT_OUT_IDS, VIEW_MAX_BYTES, VIEW_ROWS, VIEW_TEXT } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import {
  type StubBoard,
  startStubBoard,
  stubGrant,
  stubPlan,
  stubRequest,
  stubTask,
  stubZone,
} from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_reader0123456789abcdef";
const MINUTE = 60_000;
const PREFIX = `/v1/${BOARD}/`;

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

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
  /** Requests to the board's own routes, without /health. */
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX));
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  return { stub, keys, clock, sent, logged, hold, client, registry, reader, core, call, pair, view, reads, at };
}

/** A board with a few of everything: three tasks In Progress, one In Review, one Todo, one Done. */
function smallBoard(t: ReturnType<typeof setup>) {
  const facts = t.stub.facts();
  const at = t.at;
  facts.tasks.push(
    stubTask(BOARD, { id: "CC-1", title: "First", state: "In Progress", created_at: at(-9e6), updated_at: at(-3e6) }),
    stubTask(BOARD, { id: "CC-2", title: "Second", state: "In Progress", created_at: at(-8e6), updated_at: at(-2e6) }),
    stubTask(BOARD, { id: "CC-3", title: "Third", state: "Todo", priority: "low", created_at: at(-7e6), updated_at: at(-7e6) }),
    stubTask(BOARD, { id: "CC-4", title: "Fourth", state: "In Progress", created_at: at(-6e6), updated_at: at(-1e6) }),
    stubTask(BOARD, { id: "CC-5", title: "Fifth", state: "In Review", created_at: at(-5e6), updated_at: at(-5e5) }),
    stubTask(BOARD, { id: "CC-6", title: "Sixth", state: "Done", created_at: at(-4e6), updated_at: at(-4e6) }),
  );
  facts.grants.set("CC-1", stubGrant(BOARD, { task_id: "CC-1", expires: at(3 * MINUTE) }));
  facts.grants.set("CC-4", stubGrant(BOARD, { task_id: "CC-4", expires: at(8 * 3_600_000) }));
  facts.requests.push(
    stubRequest({ id: "REQ-1", task_id: "CC-2", zone_id: "core", reason: "It reads the board.", created_at: at(-60_000) }),
  );
  facts.zones.push(stubZone({ zone_id: "core", name: "The core", paths: ["core/**"] }));
  facts.plans.push(stubPlan({ id: "P-1", title: "CC for Mac", current_phase: "The reader" }));
  return facts;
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

/** When each grant read went, by the test's clock. */
const grantReads = (t: ReturnType<typeof setup>) => t.reads().filter((r) => r.path.endsWith("/grant")).map((r) => r.at);

/** No 10 of `times` within a minute of each other's first. */
function tenAMinute(times: number[]): boolean {
  const sorted = [...times].sort((a, b) => a - b);
  return sorted.every((at, i) => i < 10 || at - sorted[i - 10]! >= MINUTE);
}

/** A board with `count` tasks In Progress, CC-1 the most recently updated, each with a grant for `hours`. */
function inProgressBoard(t: ReturnType<typeof setup>, count: number, hours = 8) {
  const facts = t.stub.facts();
  for (let i = 1; i <= count; i++) {
    facts.tasks.push(stubTask(BOARD, { id: `CC-${i}`, title: `Task ${i}`, state: "In Progress", updated_at: t.at(-i * 1_000) }));
    facts.grants.set(`CC-${i}`, stubGrant(BOARD, { task_id: `CC-${i}`, expires: t.at(hours * 3_600_000) }));
  }
  return facts;
}

describe("the budget", () => {
  test("ten minutes of a window brought forward and refreshed every second stay under 20 requests a minute", async () => {
    const t = setup();
    const facts = t.stub.facts();
    const start = t.clock.now;
    // 1,500 tasks: 40 In Progress, and the rest in every other state.
    const states: [string, number][] = [
      ["In Progress", 40],
      ["In Review", 200],
      ["Todo", 300],
      ["Done", 900],
      ["Triage", 50],
      ["Canceled", 10],
    ];
    const priorities = ["urgent", "high", "medium", "low", "none"];
    let n = 0;
    for (const [state, count] of states) {
      for (let i = 0; i < count; i++) {
        n += 1;
        facts.tasks.push(
          stubTask(BOARD, {
            id: `CC-${n}`,
            title: `Task ${n}`,
            state,
            priority: priorities[n % 5],
            created_at: t.at(-n * MINUTE),
            updated_at: t.at(-n * 1_000),
          }),
        );
      }
    }
    // Grants for most tasks In Progress: three expire after four minutes, the rest hold for hours.
    const expires = new Map<string, number>();
    for (let i = 1; i <= 36; i++) {
      const ms = start + (i <= 3 ? 4 * MINUTE : 8 * 3_600_000);
      expires.set(`CC-${i}`, ms);
      facts.grants.set(
        `CC-${i}`,
        stubGrant(BOARD, { task_id: `CC-${i}`, expires: new Date(ms).toISOString(), zones: [{ id: "core", mode: "write" }] }),
      );
    }
    for (let i = 1; i <= 30; i++) {
      facts.requests.push(stubRequest({ id: `REQ-${i}`, task_id: `CC-${i}`, zone_id: "core", reason: `Reason ${i}` }));
    }
    for (let i = 1; i <= 10; i++) facts.zones.push(stubZone({ zone_id: `zone-${i}`, name: `Zone ${i}` }));
    for (let i = 1; i <= 5; i++) facts.plans.push(stubPlan({ id: `P-${i}`, title: `Plan ${i}` }));
    expect(facts.tasks).toHaveLength(1_500);

    await t.pair();
    // When a task's updated_at changed on the board, by task.
    const changed = new Map<string, number[]>();
    const patch = (id: string) => {
      const task = facts.tasks.find((candidate) => candidate.id === id)!;
      task.title = `${task.title}, patched`;
      task.updated_at = new Date(t.clock.now).toISOString();
      changed.set(id, [...(changed.get(id) ?? []), t.clock.now]);
    };

    let revision: string | undefined;
    let views = 0;
    for (let second = 0; second < 600; second++) {
      expect(await t.call("reader.visible", second === 0 ? { visible: true } : { visible: true, forward: true })).toMatchObject({
        result: { visible: true },
      });
      expect((await t.call("board.refresh", { board: BOARD })).result.outcome).toBeOneOf(["reading", "too_soon"]);
      if (second % 2 === 0) {
        const answer = await t.call("board.view", revision === undefined ? { board: BOARD } : { board: BOARD, revision });
        if (answer.result.view) views += 1;
        revision = answer.result.revision;
      }
      if (second === 150) patch("CC-5");
      if (second === 330) patch("CC-7");
      await t.clock.advance(1_000);
    }

    const reads = t.reads();
    // Only GETs, and only the reader's six routes.
    for (const request of t.sent) expect(request.method).toBe("GET");
    for (const request of reads) {
      expect(request.path).toMatch(
        /^\/v1\/pow\/cc-app\/(tasks|access-requests\?state=pending|zones|plans|task-facts|tasks\/CC-\d+\/grant)$/,
      );
    }
    // Under 20 in any 60 seconds.
    let most = 0;
    for (let i = 0; i < reads.length; i++) {
      let count = 0;
      for (let j = i; j < reads.length && reads[j]!.at - reads[i]!.at < MINUTE; j++) count += 1;
      most = Math.max(most, count);
    }
    expect(most).toBeLessThan(20);

    // Lists: never twice within 20 seconds; zones and plans never twice within a minute.
    const times = (path: string) => reads.filter((request) => request.path === `${PREFIX}${path}`).map((r) => r.at);
    const gaps = (list: number[]) => list.slice(1).map((at, i) => at - list[i]!);
    const tasks = times("tasks");
    expect(tasks.length).toBeGreaterThanOrEqual(25);
    expect(Math.min(...gaps(tasks))).toBeGreaterThan(READER.floorMs);
    expect(times("access-requests?state=pending")).toHaveLength(tasks.length);
    expect(Math.min(...gaps(times("zones")))).toBeGreaterThan(MINUTE);
    expect(Math.min(...gaps(times("plans")))).toBeGreaterThan(MINUTE);
    // The task facts, as zones and plans (CC-35).
    expect(times("task-facts").length).toBeGreaterThanOrEqual(2);
    expect(Math.min(...gaps(times("task-facts")))).toBeGreaterThan(MINUTE);

    // A task's grant at most once in 10 minutes, unless its updated_at changed or the grant expired.
    const grants = new Map<string, number[]>();
    for (const request of reads) {
      const match = /\/tasks\/(CC-\d+)\/grant$/.exec(request.path);
      if (match) grants.set(match[1]!, [...(grants.get(match[1]!) ?? []), request.at]);
    }
    for (const [task, list] of grants) {
      for (let i = 1; i < list.length; i++) {
        const [a, b] = [list[i - 1]!, list[i]!];
        const updated = (changed.get(task) ?? []).some((at) => at > a && at <= b);
        const expiry = expires.get(task);
        const expired = expiry !== undefined && expiry > a && expiry <= b;
        expect({ task, gap: b - a, allowed: b - a >= 10 * MINUTE || updated || expired }).toMatchObject({ allowed: true });
      }
    }
    // The grant of each task In Progress was read, the 30 the view lists before the rest,
    // and never more than 10 in a minute.
    expect(grants.size).toBe(40);
    const first = (from: number, to: number) =>
      Array.from({ length: to - from + 1 }, (_, i) => grants.get(`CC-${from + i}`)![0]!);
    expect(Math.max(...first(1, VIEW_ROWS.in_progress))).toBeLessThan(Math.min(...first(VIEW_ROWS.in_progress + 1, 40)));
    const grantTimes = [...grants.values()].flat().sort((a, b) => a - b);
    for (let i = 0; i + 10 < grantTimes.length; i++) expect(grantTimes[i + 10]! - grantTimes[i]!).toBeGreaterThanOrEqual(MINUTE);
    // A changed task's grant is read again soon after the change, and an expired grant
    // soon after it expired: well before the 10-minute read, which falls at 600 s.
    const readWithin = (task: string, from: number) =>
      grants.get(task)!.some((at) => at >= from && at - from <= 2 * MINUTE);
    for (const [task, times] of changed) for (const at of times) expect({ task, soon: readWithin(task, at) }).toEqual({ task, soon: true });
    for (const task of ["CC-1", "CC-2", "CC-3"]) expect({ task, soon: readWithin(task, expires.get(task)!) }).toEqual({ task, soon: true });

    const view = await t.view();
    expect(view.status).toBe("ok");
    expect(view.counts).toEqual({ triage: 50, todo: 300, in_progress: 40, in_review: 200, done: 900, canceled: 10 });
    expect(view.in_progress?.rows.every((row) => row.grant.state !== "unread")).toBe(true);
    expect(views).toBeGreaterThan(0);
    // One line per full read, with the board, the tasks, the bytes and the time.
    const lines = t.logged.filter((message) => message.startsWith("read "));
    expect(lines).toHaveLength(tasks.length);
    for (const message of lines) expect(message).toMatch(/^read pow\/cc-app: 1500 tasks, \d+ bytes, \d+ ms$/);
  }, 60_000);
});

describe("the budget, when retries and boards.set take some of it", () => {
  test("with the first try of every request answered 503, retries and all, a board gets under 20 requests a minute", async () => {
    const t = setup();
    inProgressBoard(t, 40, 1);
    await t.pair();
    // Each request's first try gets a 503, and the retry 250 ms later the board's answer.
    const handle = t.stub.handle;
    let tries = 0;
    t.stub.handle = (request) => {
      if (new URL(request.url).pathname.startsWith(PREFIX) && tries++ % 2 === 0) {
        return Promise.resolve(Response.json({ error: "down" }, { status: 503, headers: { "cc-protocol": "1" } }));
      }
      return handle(request);
    };
    for (let second = 0; second < 300; second++) {
      await t.call("reader.visible", second === 0 ? { visible: true } : { visible: true, forward: true });
      await t.call("board.refresh", { board: BOARD });
      await t.clock.advance(1_000);
    }
    // The reads would take more than the board's 19 a minute: the cap binds, and holds.
    expect(mostInAMinute(t.reads().map((request) => request.at))).toBe(READER.perMinute);
  });

  test("a retry the old key sends after a new key came still counts, and the reader waits for room", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    for (let i = 0; i < 17; i++) await t.call("board.check", { board: BOARD });
    t.stub.next(`${PREFIX}mode`, { status: 503, body: { error: "down" } });
    t.stub.next(`${PREFIX}mode`, { status: 503, body: { error: "down" } });
    const check = t.call("board.check", { board: BOARD });
    await t.clock.settle();
    // While the 18th check waits to try again, a new key comes; its two retries still go.
    const fresh = "ccm_rekeyed0123456789abcdef";
    t.keys[BOARD] = fresh;
    await t.pair(fresh);
    await t.clock.advance(2_000);
    await check;
    expect(t.reads()).toHaveLength(20);
    expect(t.client.sentInLastMinute(BOARD)).toHaveLength(20);
    // The window opens: the reader's first request waits until the board has had fewer than 19 in a minute.
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(2 * MINUTE);
    const reads = t.reads();
    const first = reads[20]!;
    expect(first.path).toBe(`${PREFIX}tasks`);
    expect(reads.slice(0, 20).filter((r) => first.at - r.at < MINUTE).length).toBeLessThan(19);
  });

  for (const [variant, key] of [
    ["the same key", KEY],
    ["a new key", "ccm_repaired0123456789abcdef"],
  ] as const) {
    test(`a board dropped and paired again with ${variant} within the minute keeps that minute's grant reads`, async () => {
      const t = setup();
      inProgressBoard(t, 12);
      await t.pair();
      await t.call("reader.visible", { visible: true });
      await t.clock.advance(5_000);
      expect(grantReads(t)).toHaveLength(10);
      await t.call("boards.set", { boards: [] });
      t.keys[BOARD] = key;
      await t.pair(key);
      await t.clock.advance(16_000);
      await t.call("reader.visible", { visible: true, forward: true });
      await t.clock.advance(3 * MINUTE);
      // Its grants are read again, being dropped took them, but never 11 in a minute.
      expect(grantReads(t).length).toBeGreaterThan(12);
      expect(tenAMinute(grantReads(t))).toBe(true);
    });
  }
});

describe("grants", () => {
  test("a task that leaves the rows the view lists and comes back keeps the last read of its grant", async () => {
    const t = setup();
    const facts = inProgressBoard(t, VIEW_ROWS.in_progress + 1);
    const start = t.clock.now;
    const until = (seconds: number) => t.clock.advance(start + seconds * 1_000 - t.clock.now);
    const listed = async () => (await t.view()).in_progress!.rows.some((row) => row.id === "CC-30");
    const cc30 = () => t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-30/grant`).map((r) => (r.at - start) / 1_000);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    // Ten grants a minute, the listed ones first: CC-30's is read in the third minute.
    await until(240);
    expect(cc30()).toEqual([120]);
    // CC-31 changes and goes to the top of the list: CC-30 drops out of it...
    facts.tasks.find((task) => task.id === "CC-31")!.updated_at = t.at(0);
    await until(300);
    expect(await listed()).toBe(false);
    // ...and comes back once CC-1 goes to In Review.
    const first = facts.tasks.find((task) => task.id === "CC-1")!;
    first.state = "In Review";
    first.updated_at = t.at(0);
    await until(360);
    expect(await listed()).toBe(true);
    // Nothing called for its grant: it is read again 10 minutes after the last read of it.
    await until(719);
    expect(cc30()).toEqual([120]);
    await until(721);
    expect(cc30()).toEqual([120, 720]);
  });

  test("grants are read only while the board's last full read worked", async () => {
    const t = setup();
    const facts = smallBoard(t);
    facts.grants.get("CC-1")!.expires = t.at(90_000);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const cc1 = () => t.reads().filter((r) => r.path === `${PREFIX}tasks/CC-1/grant`).length;
    expect(cc1()).toBe(1);
    // The full read at 60 s fails: three tries, three 503s.
    for (let i = 0; i < 3; i++) t.stub.next(`${PREFIX}tasks`, { status: 503, body: { error: "down" } });
    await t.clock.advance(MINUTE + 2_000);
    expect((await t.view()).status).toBe("unreachable");
    // CC-1's grant expires at 90 s, and waits for the full read at 120 s that works.
    await t.clock.advance(40_000);
    expect(cc1()).toBe(1);
    await t.clock.advance(20_000);
    expect((await t.view()).status).toBe("ok");
    expect(cc1()).toBe(2);
  });
});

describe("the facts", () => {
  test("each kind of fact changed on the board shows in the view after the next read, and the revision follows the view", async () => {
    const t = setup();
    const facts = smallBoard(t);
    const start = t.clock.now;
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    // Every view seen, by revision: one revision is one view, and one view one revision.
    const seen = new Map<string, string>();
    const look = async () => {
      const view = await t.view();
      const { revision, ...rest } = view;
      const json = JSON.stringify(rest);
      if (seen.has(revision)) expect(seen.get(revision)).toBe(json);
      for (const [other, otherJson] of seen) if (otherJson === json) expect(other).toBe(revision);
      seen.set(revision, json);
      return view;
    };
    const first = await look();
    expect(first.status).toBe("ok");
    expect(first.last_ok_at).toBe(new Date(start).toISOString());
    expect(first.counts).toEqual({ triage: 0, todo: 1, in_progress: 3, in_review: 1, done: 1, canceled: 0 });
    expect(first.in_progress?.rows.map((row) => [row.id, row.grant.state])).toEqual([
      ["CC-4", "granted"],
      ["CC-2", "none"],
      ["CC-1", "granted"],
    ]);
    expect(first.requests?.rows[0]).toMatchObject({ id: "REQ-1", task_title: "Second", zone_name: "The core" });

    // Asked again with its revision, the view is unchanged.
    expect((await t.call("board.view", { board: BOARD, revision: first.revision })).result).toEqual({
      board: BOARD,
      revision: first.revision,
      unchanged: true,
    });

    // A task's state, a new task, a patched title and a new request: the next full read shows them.
    const third = facts.tasks.find((task) => task.id === "CC-3")!;
    third.state = "In Progress";
    third.updated_at = t.at(0);
    facts.tasks.push(stubTask(BOARD, { id: "CC-7", title: "Seventh", state: "Todo", priority: "urgent", created_at: t.at(0) }));
    facts.tasks.find((task) => task.id === "CC-5")!.title = "Fifth, patched";
    facts.requests.push(stubRequest({ id: "REQ-2", task_id: "CC-3", zone_id: "core", reason: "Another.", created_at: t.at(0) }));
    // A renewed grant: CC-1's, which held for three minutes, now holds for nine hours.
    facts.grants.get("CC-1")!.expires = new Date(start + 9 * 3_600_000).toISOString();
    // Nothing is read before the next full read is due: the revision stays.
    await t.clock.advance(30_000);
    expect((await look()).revision).toBe(first.revision);
    await t.clock.advance(30_000);
    const second = await look();
    expect(second.revision).not.toBe(first.revision);
    expect(second.counts).toEqual({ triage: 0, todo: 1, in_progress: 4, in_review: 1, done: 1, canceled: 0 });
    expect(second.todo?.rows.map((row) => row.id)).toEqual(["CC-7"]);
    expect(second.in_review?.rows[0]?.title).toBe("Fifth, patched");
    expect(second.requests?.rows.map((row) => row.id)).toEqual(["REQ-2", "REQ-1"]);
    expect(second.in_progress?.rows.find((row) => row.id === "CC-3")?.grant.state).toBe("none");
    // The renewal is not read before CC-1's grant was due to expire...
    const cc1 = () => second.in_progress?.rows.find((row) => row.id === "CC-1")?.grant;
    expect(cc1()).toMatchObject({ state: "granted", expires: new Date(start + 3 * MINUTE).toISOString() });
    // ...and is read then.
    await t.clock.advance(3 * MINUTE - 60_000);
    const renewed = await look();
    expect(renewed.in_progress?.rows.find((row) => row.id === "CC-1")?.grant).toMatchObject({
      state: "granted",
      expires: new Date(start + 9 * 3_600_000).toISOString(),
    });

    // A zone and a plan: read every 5 minutes, or on a refresh once they are a minute old.
    facts.zones.push(stubZone({ zone_id: "release", name: "Release and signing", risk: "high", default_policy: "deny" }));
    facts.plans[0]!.current_phase = "The menu";
    facts.plans[0]!.counts.in_progress = 2;
    await t.clock.advance(21_000);
    expect((await t.call("board.refresh", { board: BOARD })).result.outcome).toBe("reading");
    await t.clock.advance(0);
    const refreshed = await look();
    expect(refreshed.zones?.rows.map((row) => row.id)).toEqual(["core", "release"]);
    expect(refreshed.plans?.rows[0]).toMatchObject({ current_phase: "The menu", counts: { in_progress: 2 } });

    // An expired grant: CC-4's, which held for hours, has expired on the board. The next
    // read of it, ten minutes after the last, shows it.
    const expiredAt = new Date(t.clock.now - MINUTE).toISOString();
    facts.grants.get("CC-4")!.expires = expiredAt;
    await t.clock.advance(10 * MINUTE);
    const expired = await look();
    expect(expired.in_progress?.rows.find((row) => row.id === "CC-4")?.grant).toMatchObject({ state: "granted", expires: expiredAt });
    expect(Date.parse(expiredAt)).toBeLessThan(t.clock.now);

    // The same facts read again change only the time of the last good read.
    const before = await look();
    await t.clock.advance(MINUTE);
    const after = await look();
    expect(after.revision).not.toBe(before.revision);
    expect({ ...after, revision: "", last_ok_at: "" }).toEqual({ ...before, revision: "", last_ok_at: "" });
    expect(seen.size).toBeGreaterThan(5);
  });

  test("the revision is the view's content: two cores reading the same board at the same time agree", async () => {
    const a = setup();
    const b = setup();
    for (const t of [a, b]) {
      smallBoard(t);
      await t.pair();
      await t.call("reader.visible", { visible: true });
      await t.clock.advance(5 * MINUTE);
    }
    const [one, two] = [await a.view(), await b.view()];
    // The two stubs listen on different ports; nothing in the view names the base.
    expect(one.revision).toBe(two.revision);
    expect(one).toEqual(two);
  });

  test("the fixture's revision is its view's", () => {
    const fixture = JSON.parse(readFileSync(join(import.meta.dir, "../../protocol/fixtures/board.view.result.json"), "utf8"));
    expect(revisionOf(fixture.result.view)).toBe(fixture.result.revision);
  });
});

describe("the statuses", () => {
  /** A board read once, then given `answer` at its next full read. */
  async function readThen(answer: Parameters<StubBoard["next"]>[1]) {
    const t = setup();
    smallBoard(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const good = await t.view();
    expect(good.status).toBe("ok");
    t.stub.next(`${PREFIX}tasks`, answer);
    await t.clock.advance(MINUTE);
    const view = await t.view();
    // The lists stay as the last good read left them.
    const lists = (v: BoardView) => ({ ...v, status: "", message: "", until: "", revision: "" });
    expect(lists(view)).toEqual(lists(good));
    expect(view.last_ok_at).toBe(good.last_ok_at!);
    return { t, view, good };
  }

  test("ok, then updating while a full read is under way, with the last good view", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    expect((await t.view()).status).toBe("unchecked");
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const good = await t.view();
    expect(good.status).toBe("ok");
    const release = t.hold(`${PREFIX}tasks`);
    await t.clock.advance(MINUTE);
    const updating = await t.view();
    expect(updating.status).toBe("updating");
    expect(updating.message).toBeUndefined();
    expect({ ...updating, status: "", revision: "" }).toEqual({ ...good, status: "", revision: "" });
    await release();
    const done = await t.view();
    expect(done.status).toBe("ok");
    expect(Date.parse(done.last_ok_at!)).toBeGreaterThan(Date.parse(good.last_ok_at!));
  });

  test("cannot be reached, with the time of the last good read", async () => {
    const { t, view, good } = await readThen({ status: 503, body: { error: "down" } });
    // Two retries, 250 ms and a second later, before the board is unreachable.
    t.stub.next(`${PREFIX}tasks`, { status: 503, body: { error: "down" } });
    t.stub.next(`${PREFIX}tasks`, { status: 503, body: { error: "down" } });
    expect(view.status).toBe("updating");
    await t.clock.advance(2_000);
    const unreachable = await t.view();
    expect(unreachable).toMatchObject({ status: "unreachable", last_ok_at: good.last_ok_at });
    expect(unreachable.message).toContain("503");
    expect(unreachable.in_progress).toEqual(good.in_progress!);
  });

  test("not paired any more: never read again until paired again, and the key is kept", async () => {
    const { t, view } = await readThen({ status: 401, body: { error: "That session is not valid any more. Sign in again." } });
    expect(view.status).toBe("not_paired");
    const before = t.reads().length;
    for (let second = 0; second < 600; second++) {
      await t.call("reader.visible", { visible: true, forward: true });
      expect((await t.call("board.refresh", { board: BOARD })).result.outcome).toBe("not_paired");
      await t.clock.advance(1_000);
    }
    expect(t.reads().length).toBe(before);
    expect(t.registry.credential(BOARD)?.key).toBe(KEY);
    expect((await t.call("boards.status")).result.boards).toMatchObject([{ board: BOARD, status: "not_paired" }]);
    // Paired again: a new key, which the board accepts, is read.
    const fresh = "ccm_paired0123456789abcdef";
    t.keys[BOARD] = fresh;
    await t.pair(fresh);
    await t.clock.advance(0);
    expect((await t.view()).status).toBe("ok");
    expect(t.reads().length).toBeGreaterThan(before);
  });

  test("wrong board: 404 'No such board.'", async () => {
    const { view } = await readThen({ status: 404, body: { error: "No such board." } });
    expect(view).toMatchObject({ status: "wrong_board", message: "pow/cc-app: No such board." });
  });

  test("paused until a stated time, at least a minute on, and read again then", async () => {
    const { t, view } = await readThen({
      status: 429,
      body: { ok: false, failures: [{ field: "rate", message: "Too many requests. Slow down and try again shortly." }] },
      headers: { "cc-rate": "limited" },
    });
    expect(view.status).toBe("paused");
    const pausedAt = t.clock.now;
    expect(Date.parse(view.until!) - pausedAt).toBeGreaterThanOrEqual(MINUTE - 1_000);
    const before = t.reads().length;
    expect((await t.call("board.refresh", { board: BOARD })).result.outcome).toBe("paused");
    while (t.clock.now < Date.parse(view.until!) - 1_000) {
      await t.call("reader.visible", { visible: true, forward: true });
      await t.clock.advance(1_000);
    }
    expect(t.reads().length).toBe(before);
    await t.clock.advance(2_000);
    expect(t.reads().length).toBeGreaterThan(before);
    expect((await t.view()).status).toBe("ok");
  });

  test("too old: 426", async () => {
    const { view } = await readThen({
      status: 426,
      body: { error: "this client speaks cc-protocol 1 and the board requires 2 or newer — upgrade the CLI" },
    });
    expect(view).toMatchObject({ status: "too_old" });
    expect(view.message).toContain("cc-protocol 1");
  });

  test("outside the board's perimeter: a web page", async () => {
    const { view } = await readThen({ text: "<!doctype html><title>Sign in</title>", noProtocolHeader: true });
    expect(view.status).toBe("outside_perimeter");
  });

  test("outside the board's perimeter: a redirect", async () => {
    const { view } = await readThen({ status: 302, headers: { location: "https://sso.example.com/login" } });
    expect(view).toMatchObject({ status: "outside_perimeter" });
    expect(view.message).toContain("sso.example.com");
  });

  test("a list the core cannot read is rejected, and the last good view stays", async () => {
    const { view } = await readThen({ body: { tasks: "not a list" } });
    expect(view).toMatchObject({ status: "rejected" });
  });

  test("a request that never gets an answer is given up after three tries of 10 seconds, and the board is read again on time", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const good = await t.view();
    const release = t.hold(`${PREFIX}tasks`);
    await t.clock.advance(MINUTE);
    expect((await t.view()).status).toBe("updating");
    // Three tries of 10 seconds each, and the waits of 250 ms and a second between them.
    await t.clock.advance(3 * READER.requestTimeoutMs + 1_250 - 1);
    expect((await t.view()).status).toBe("updating");
    await t.clock.advance(1);
    const unreachable = await t.view();
    expect(unreachable).toMatchObject({ status: "unreachable", last_ok_at: good.last_ok_at });
    expect(unreachable.message).toEndWith("did not answer within 10 s.");
    expect(unreachable.in_progress).toEqual(good.in_progress!);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks`)).toHaveLength(4);
    // The board answers again: the next full read, a minute after the last one started, reads it.
    await release();
    await t.clock.advance(MINUTE - 3 * READER.requestTimeoutMs - 1_250);
    expect((await t.view()).status).toBe("ok");
  });

  test("a grant read that never gets an answer holds up nothing else", async () => {
    const t = setup();
    const facts = smallBoard(t);
    await t.pair();
    t.hold(`${PREFIX}tasks/CC-4/grant`);
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    facts.tasks.find((task) => task.id === "CC-3")!.state = "Done";
    await t.clock.advance(2 * MINUTE);
    expect(t.reads().filter((r) => r.path === `${PREFIX}tasks`)).toHaveLength(3);
    expect((await t.view()).todo?.rows).toEqual([]);
  });

  test("board.view follows a status that board.check or the service's /health found, without another read", async () => {
    const t = setup();
    smallBoard(t);
    // /health answers with a web page: the board, not read yet, is outside the perimeter.
    t.stub.next("/health", { text: "<!doctype html><title>Sign in</title>", noProtocolHeader: true });
    await t.pair();
    expect((await t.view()).status).toBe("unchecked");
    await t.clock.settle();
    expect((await t.view()).status).toBe("outside_perimeter");
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    expect((await t.view()).status).toBe("ok");
    t.stub.next(`${PREFIX}mode`, { status: 401, body: { error: "That session is not valid any more. Sign in again." } });
    expect((await t.call("board.check", { board: BOARD })).result.status).toBe("not_paired");
    const reads = t.reads().length;
    expect((await t.view()).status).toBe("not_paired");
    expect(t.reads()).toHaveLength(reads);
  });
});

describe("stopping", () => {
  test("nothing is read while no window shows boards", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    expect((await t.call("board.refresh", { board: BOARD })).result.outcome).toBe("hidden");
    await t.clock.advance(30 * MINUTE);
    expect(t.reads()).toEqual([]);
    expect((await t.view()).status).toBe("unchecked");
  });

  test("a window that closes aborts the read under way, and no retry fires later", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    t.stub.next(`${PREFIX}tasks`, { status: 503, body: { error: "down" } });
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(100);
    // The first try got a 503; the retry waits 250 ms.
    expect(t.reads().map((r) => r.path)).toEqual([`${PREFIX}tasks`]);
    expect(await t.call("reader.visible", { visible: false })).toMatchObject({ result: { visible: false } });
    await t.clock.advance(30 * MINUTE);
    expect(t.reads()).toHaveLength(1);
    expect(t.clock.sleeping).toBe(0);
  });

  test("a window that closes while a request is in flight aborts it", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    const release = t.hold(`${PREFIX}tasks`);
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    expect((await t.view()).status).toBe("updating");
    await t.call("reader.visible", { visible: false });
    await release();
    await t.clock.advance(30 * MINUTE);
    expect(t.reads()).toHaveLength(1);
    expect((await t.view()).status).toBe("unchecked");
  });

  test("a board dropped by boards.set is no longer read, and its view goes with it", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    t.stub.next(`${PREFIX}tasks`, { status: 503, body: { error: "down" } });
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(100);
    expect(await t.call("boards.set", { boards: [] })).toMatchObject({ result: { boards: [] } });
    await t.clock.advance(30 * MINUTE);
    expect(t.reads()).toHaveLength(1);
    expect(await t.call("board.view", { board: BOARD })).toMatchObject({ error: { code: "unknown_board" } });
    expect(await t.call("board.refresh", { board: BOARD })).toMatchObject({ error: { code: "unknown_board" } });
  });

  test("a new key aborts the read with the old one, and reads with the new one once the floor allows", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    const release = t.hold(`${PREFIX}tasks`);
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const fresh = "ccm_rekeyed0123456789abcdef";
    t.keys[BOARD] = fresh;
    await t.pair(fresh);
    await release();
    await t.clock.advance(READER.floorMs);
    expect(t.reads()).toHaveLength(1);
    await t.clock.advance(1_000);
    const tasks = t.reads().filter((request) => request.path === `${PREFIX}tasks`);
    expect(tasks).toHaveLength(2);
    expect(tasks[1]!.at - tasks[0]!.at).toBeGreaterThan(READER.floorMs);
    expect((await t.view()).status).toBe("ok");
  });

  test("a new key at the same address keeps the view until the new key's read", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const good = await t.view();
    const fresh = "ccm_rekeyed0123456789abcdef";
    t.keys[BOARD] = fresh;
    await t.pair(fresh);
    const kept = await t.view();
    expect(kept.status).toBe("unchecked");
    expect({ ...kept, status: "", revision: "" }).toEqual({ ...good, status: "", revision: "" });
    await t.clock.advance(READER.floorMs + 1);
    expect((await t.view()).status).toBe("ok");
  });

  test("a board moved to another address keeps its minute: at most 10 grant reads in it, at either address", async () => {
    const t = setup();
    const facts = t.stub.facts();
    for (let i = 1; i <= 12; i++) {
      facts.tasks.push(stubTask(BOARD, { id: `CC-${i}`, title: `Task ${i}`, state: "In Progress", updated_at: t.at(-i * 1_000) }));
    }
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(5_000);
    const grants = () => t.reads().filter((request) => request.path.endsWith("/grant")).map((request) => request.at);
    expect(grants()).toHaveLength(10);
    // The test's fetch answers every address from the same stub.
    const moved = await t.call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: "http://127.0.0.1:1", key: KEY }] });
    expect(moved.result.boards[0].base).toBe("http://127.0.0.1:1");
    await t.clock.advance(3 * MINUTE);
    const times = grants();
    // Every task's grant is read again at the new address, and never 11 in a minute.
    expect(times.filter((at) => at > t.clock.now - 3 * MINUTE)).toHaveLength(12);
    for (let i = 0; i + 10 < times.length; i++) expect(times[i + 10]! - times[i]!).toBeGreaterThanOrEqual(MINUTE);
  });

  test("forward and refresh never read a board twice within 20 seconds", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(10_000);
    expect((await t.call("board.refresh", { board: BOARD })).result.outcome).toBe("too_soon");
    await t.call("reader.visible", { visible: false });
    await t.call("reader.visible", { visible: true });
    await t.call("reader.visible", { visible: true, forward: true });
    await t.clock.advance(5_000);
    expect(t.reads().filter((request) => request.path === `${PREFIX}tasks`)).toHaveLength(1);
    await t.clock.advance(6_000);
    await t.call("reader.visible", { visible: true, forward: true });
    await t.clock.advance(0);
    expect(t.reads().filter((request) => request.path === `${PREFIX}tasks`)).toHaveLength(2);
  });

  test("forward is true only with visible", async () => {
    const t = setup();
    expect(await t.call("reader.visible", { visible: false, forward: true })).toMatchObject({ error: { code: "invalid_params" } });
  });
});

describe("the clock", () => {
  test("the Mac's clock set back an hour moves no read: every interval keeps to the monotonic clock", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const start = t.clock.now;
    const times = (path: string) => t.reads().filter((r) => r.path === `${PREFIX}${path}`).map((r) => (r.at - start) / 1_000);
    t.clock.wallOffset = -3_600_000;
    await t.clock.advance(5 * MINUTE);
    expect(times("tasks")).toEqual([0, 60, 120, 180, 240, 300]);
    // CC-1's grant, which expires 3 minutes after the first read, is read again then.
    expect(times("tasks/CC-1/grant")).toEqual([0, 180]);
    // A refresh 30 seconds after the last read reads the board again.
    await t.clock.advance(30_000);
    expect((await t.call("board.refresh", { board: BOARD })).result.outcome).toBe("reading");
    await t.clock.advance(0);
    expect(times("tasks")).toEqual([0, 60, 120, 180, 240, 300, 330]);
    // The times the view shows follow the Mac's clock.
    expect((await t.view()).last_ok_at).toBe(new Date(t.clock.now - 3_600_000).toISOString());
  });

  test("a pause lasts its minute, whatever the Mac's clock does meanwhile", async () => {
    const t = setup();
    smallBoard(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    t.stub.next(`${PREFIX}tasks`, { status: 429, body: { ok: false }, headers: { "cc-rate": "limited" } });
    await t.clock.advance(MINUTE);
    expect((await t.view()).status).toBe("paused");
    t.clock.wallOffset = -3_600_000;
    await t.clock.advance(MINUTE - 1_000);
    expect((await t.view()).status).toBe("paused");
    await t.clock.advance(1_000);
    expect((await t.view()).status).toBe("ok");
  });
});

describe("the view's size", () => {
  test("1,500 tasks with 2,000-character titles and non-goals, and 200 pending requests, stay under 272 KiB", async () => {
    const t = setup();
    const facts = t.stub.facts();
    const long = (seed: string) => `${seed} `.padEnd(2_000, "word ");
    const states = ["In Progress", "In Review", "Todo", "Done", "Triage"];
    for (let i = 1; i <= 1_500; i++) {
      facts.tasks.push(
        stubTask(BOARD, {
          id: `CC-${i}`,
          title: long(`Title ${i}`),
          non_goals: long(`Non-goals ${i}\nand more`),
          state: states[i % 5]!,
          plan_id: "P-1",
          plan_item: `item-${i}`,
          created_at: t.at(-i * 1_000),
          updated_at: t.at(-i * 500),
        }),
      );
      if (i % 5 === 0) {
        facts.grants.set(
          `CC-${i}`,
          stubGrant(BOARD, {
            task_id: `CC-${i}`,
            expires: t.at(3_600_000),
            zones: Array.from({ length: 50 }, (_, z) => ({ id: `zone-${z}`, mode: "write" as const, expires: t.at(z * 1_000) })),
          }),
        );
      }
    }
    for (let i = 1; i <= 200; i++) {
      facts.requests.push(
        stubRequest({
          id: `REQ-${i}`,
          task_id: `CC-${i}`,
          zone_id: `zone-${i % 10}`,
          reason: long(`Reason ${i}`),
          alternative: long(`Alternative ${i}`),
          requested_by: long(`agent-${i}@example.com`),
          created_at: t.at(-i * 1_000),
        }),
      );
    }
    for (let i = 1; i <= 100; i++) {
      facts.zones.push(stubZone({ zone_id: `zone-${i}`, name: long(`Zone ${i}`), owner: long("owner"), paths: ["a/**", "b/**"] }));
    }
    for (let i = 1; i <= 50; i++) facts.plans.push(stubPlan({ id: `P-${i}`, title: long(`Plan ${i}`), current_phase: long("Phase") }));

    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(5 * MINUTE);
    const answer = await t.call("board.view", { board: BOARD });
    expect(problems(MESSAGE_TYPES["board.view.result"]!, answer)).toEqual([]);
    const view: BoardView = answer.result.view;
    const bytes = new TextEncoder().encode(JSON.stringify(view)).length;
    expect(bytes).toBeLessThan(VIEW_MAX_BYTES);
    expect(new TextEncoder().encode(JSON.stringify(answer)).length).toBeLessThan(VIEW_MAX_BYTES);

    expect(view.in_progress).toMatchObject({ left_out: 300 - VIEW_ROWS.in_progress });
    expect(view.in_progress!.rows).toHaveLength(VIEW_ROWS.in_progress);
    expect(view.in_review).toMatchObject({ left_out: 300 - VIEW_ROWS.in_review });
    expect(view.todo).toMatchObject({ left_out: 300 - VIEW_ROWS.todo });
    expect(view.requests).toMatchObject({ left_out: 200 - VIEW_ROWS.requests });
    expect(view.zones).toMatchObject({ left_out: 100 - VIEW_ROWS.zones });
    expect(view.plans).toMatchObject({ left_out: 50 - VIEW_ROWS.plans });
    const granted = view.in_progress!.rows.map((row) => row.grant).filter((grant) => grant.state === "granted");
    expect(granted.length).toBeGreaterThan(0);
    for (const grant of granted) {
      expect(grant.zones.rows).toHaveLength(VIEW_ROWS.grant_zones);
      expect(grant.zones.left_out).toBe(50 - VIEW_ROWS.grant_zones);
    }
    // Long text is cut, with an ellipsis.
    for (const row of view.in_progress!.rows) {
      expect(row.title.length).toBeLessThanOrEqual(VIEW_TEXT.title);
      expect(row.title.endsWith("…")).toBe(true);
    }
    for (const row of view.requests!.rows) {
      expect(row.task_non_goals!.length).toBe(VIEW_TEXT.long);
      expect(row.task_non_goals!.endsWith("…")).toBe(true);
      expect(row.reason.endsWith("…")).toBe(true);
      expect(row.alternative.endsWith("…")).toBe(true);
      expect(row.requested_by.length).toBeLessThanOrEqual(VIEW_TEXT.person);
    }
  }, 30_000);

  test("the largest view this core can build, every text at its length in three-byte characters, stays under 272 KiB", () => {
    const wide = (max: number) => "€".repeat(max);
    const counts = Object.fromEntries(
      ["unfiled", "open", "in_progress", "in_review", "stale", "declared", "proved", "items", "unplanned", "holds", "proposals"].map(
        (key) => [key, Number.MAX_SAFE_INTEGER],
      ),
    ) as PlanFacts["counts"];
    const time = Date.parse("2026-12-11T18:00:00.123Z");
    const tasks: TaskFacts[] = [];
    for (const [s, state] of ["In Progress", "In Review", "Todo"].entries()) {
      // Enough that each list leaves out as many ids as it carries (CC-7).
      for (let i = 0; i < VIEW_ROWS.in_review + VIEW_LEFT_OUT_IDS; i++) {
        tasks.push({
          // Unique, and three bytes a character like every other text.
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
    const requests: RequestFacts[] = Array.from({ length: VIEW_ROWS.requests + VIEW_LEFT_OUT_IDS }, () => ({
      id: wide(VIEW_TEXT.id),
      taskId: tasks[0]!.id,
      zoneId: wide(VIEW_TEXT.id),
      mode: "write",
      reason: wide(VIEW_TEXT.long),
      alternative: wide(VIEW_TEXT.long),
      requestedBy: wide(VIEW_TEXT.person),
      created: time,
    }));
    const zones: ZoneFacts[] = Array.from({ length: 100 }, () => ({
      id: wide(VIEW_TEXT.id),
      name: wide(VIEW_TEXT.name),
      risk: "medium",
      owner: wide(VIEW_TEXT.person),
      policy: "read-only",
      paths: Number.MAX_SAFE_INTEGER,
    }));
    zones[0]!.id = requests[0]!.zoneId;
    const plans: PlanFacts[] = Array.from({ length: 100 }, () => ({
      id: wide(VIEW_TEXT.id),
      title: wide(VIEW_TEXT.title),
      state: "active",
      counts,
      phase: wide(VIEW_TEXT.title),
    }));
    const view = buildView({
      board: `${"a".repeat(63)}/${"b".repeat(63)}`,
      status: "outside_perimeter",
      message: wide(500),
      until: new Date(time).toISOString(),
      lastOkAt: time,
      tasks,
      requests,
      zones,
      plans,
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
    });
    const answer = { id: Number.MAX_SAFE_INTEGER, result: { board: view.board, revision: revisionOf(view), view } };
    expect(problems(MESSAGE_TYPES["board.view.result"]!, answer)).toEqual([]);
    const bytes = new TextEncoder().encode(JSON.stringify(answer)).length;
    expect(bytes).toBeLessThan(VIEW_MAX_BYTES);
    // PROTOCOL.md states this figure; it moves only when the caps do.
    expect(bytes).toBe(LARGEST_VIEW_BYTES);
  });
});

describe("the ids a list left out (CC-7)", () => {
  const time = Date.parse("2026-12-11T18:00:00.000Z");
  const task = (n: number, state: string): TaskFacts => ({
    id: `CC-${n}`,
    plain: true,
    title: `Task ${n}`,
    state,
    priority: "none",
    created: time,
    // The higher the number, the more recently updated: the lists put it first.
    updated: time + n,
    updatedRaw: "",
  });
  const request = (n: number): RequestFacts => ({
    id: `REQ-${n}`,
    taskId: "CC-1",
    zoneId: "core",
    mode: "write",
    reason: "",
    alternative: "",
    requestedBy: "agent",
    created: time + n,
  });

  test("In Progress, In Review and the requests carry the ids of the rows they left out, in order, at most 100; the other lists, and a list that left none out, carry none", () => {
    const tasks = [
      ...Array.from({ length: 200 }, (_, i) => task(i + 1, "In Progress")),
      ...Array.from({ length: 40 }, (_, i) => task(1_000 + i, "In Review")),
      ...Array.from({ length: 50 }, (_, i) => task(2_000 + i, "Todo")),
    ];
    const requests = Array.from({ length: 21 }, (_, i) => request(i + 1));
    const view = buildView({ board: "pow/cc-app", status: "ok", tasks, requests, grants: new Map() });

    expect(view.in_progress?.rows).toHaveLength(VIEW_ROWS.in_progress);
    expect(view.in_progress?.left_out).toBe(170);
    // CC-200 to CC-171 are the rows; the next 100, CC-170 to CC-71, the ids; CC-70 and older, a count only.
    expect(view.in_progress?.left_out_ids).toEqual(Array.from({ length: VIEW_LEFT_OUT_IDS }, (_, i) => `CC-${170 - i}`));
    expect(view.in_review?.left_out).toBe(10);
    expect(view.in_review?.left_out_ids).toEqual(Array.from({ length: 10 }, (_, i) => `CC-${1_009 - i}`));
    expect(view.requests?.left_out_ids).toEqual(["REQ-1"]);
    expect(view.todo?.left_out).toBe(20);
    expect(view.todo).not.toHaveProperty("left_out_ids");

    // Asked for more rows, the ids start after them.
    const more = buildView({ board: "pow/cc-app", status: "ok", tasks, requests, grants: new Map(), rows: { inProgress: 150 } });
    expect(more.in_progress?.left_out_ids).toEqual(Array.from({ length: 50 }, (_, i) => `CC-${50 - i}`));

    // Nothing left out: no ids, and the view's JSON is what it was before the lists carried them.
    const small = buildView({ board: "pow/cc-app", status: "ok", tasks: tasks.slice(195, 205), requests: requests.slice(0, 2), grants: new Map() });
    expect(small.in_progress).not.toHaveProperty("left_out_ids");
    expect(small.in_review).not.toHaveProperty("left_out_ids");
    expect(small.requests).not.toHaveProperty("left_out_ids");
    expect(problems(MESSAGE_TYPES["board.view.result"]!, { id: 1, result: { board: view.board, revision: revisionOf(view), view } })).toEqual([]);
  });
});

/** The largest board.view answer, in bytes, as PROTOCOL.md states it. */
const LARGEST_VIEW_BYTES = 262_663;

describe("text", () => {
  test("one line: whitespace and control characters one space, keys redacted, lone surrogates replaced, cut with an ellipsis", () => {
    expect(line("  a\tb\r\n\u0000c d  ", 100)).toBe("a b c d");
    expect(line("key ccm_abcdef0123456789 here", 100)).toBe("key ccm_[redacted] here");
    expect(line("a\uD800b", 100)).toBe("a�b");
    expect(line("abcdefghij", 5)).toBe("abcd…");
    expect(line(`${"x".repeat(3)}😀😀`, 5)).toBe("xxx…");
    expect(line(42, 5)).toBeUndefined();
  });

  test("a key is redacted wherever it starts, even glued to a word, and a poll token where a word starts", () => {
    const key = `ccm_${"0123456789abcdef".repeat(2)}`;
    for (const before of ["", "token_", "x", "9", "%3D"]) expect(line(`a ${before}${key} b`, 200)).toBe(`a ${before}ccm_[redacted] b`);
    expect(paragraph(`a\ntoken_${key}`, 200)).toBe("a\ntoken_ccm_[redacted]");
    expect(line("pair_0123456789abcdef and repair_kit", 100)).toBe("pair_[redacted] and repair_kit");
  });

  test("a task id shaped like a key is redacted as any other text, the same in a request, and its grant is not read", async () => {
    const t = setup();
    const facts = t.stub.facts();
    const id = `ccm_${"0123456789abcdef".repeat(2)}`;
    facts.tasks.push(stubTask(BOARD, { id, title: "Odd", state: "In Progress" }));
    facts.requests.push(stubRequest({ id: "REQ-1", task_id: id, zone_id: "core", reason: "r" }));
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(MINUTE);
    const view = await t.view();
    expect(view.in_progress?.rows[0]?.id).toBe("ccm_[redacted]");
    expect(view.requests?.rows[0]).toMatchObject({ task_id: "ccm_[redacted]", task_title: "Odd" });
    expect(JSON.stringify(view)).not.toContain(id);
    expect(t.reads().filter((r) => r.path.endsWith("/grant"))).toEqual([]);
  });

  test("several lines keep their breaks", () => {
    expect(paragraph("one\r\ntwo\rthree\u0007\n\tfour", 100)).toBe("one\ntwo\nthree \n\tfour");
  });

  test("ids in their natural order", () => {
    expect(["CC-10", "CC-9", "CC-100", "CC-1", "P-2", "CC-09"].sort(naturalCompare)).toEqual([
      "CC-1",
      "CC-9",
      "CC-09",
      "CC-10",
      "CC-100",
      "P-2",
    ]);
  });
});
