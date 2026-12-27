// The board's lists (CC-31): what board.list answers from what the reader holds of a board.
// Its columns, their order and their cut; each of the console's filters, alone and together;
// the stat chips; the filters' choices; what counts as stuck; the largest answer against the
// app's line; and, through the core on a clock the tests move, that it reads nothing.
//
// The tasks are recorded as the board writes them (GET tasks, apps/api/src/store.ts's Task),
// and reach the lists as the reader's own facts do, through tasksFrom.

import { afterEach, describe, expect, test } from "bun:test";
import { BoardClient } from "../../src/board/client.ts";
import { answersFrom, pendingRecordsOf } from "../../src/board/gate-rules.ts";
import { type BoardList, buildList, encodeList, type ListFilters, type ListInput, type ListRow, type Stuck } from "../../src/board/list.ts";
import { readinessOf } from "../../src/board/readiness.ts";
import { Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import {
  type GrantFacts,
  plansFrom,
  type RequestFacts,
  requestsFrom,
  type ReviewFacts,
  reviewsFrom,
  type TaskFacts,
  tasksFrom,
  type ZoneFacts,
  zonesFrom,
} from "../../src/board/view.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { BOARD_LIST_MAX_BYTES, BOARD_LIST_ROWS, MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, type StubTask, startStubBoard, stubGrant, stubPlan, stubPr, stubRequest, stubTask, stubZone } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const HOUR = 3_600_000;
const NOW = Date.parse("2026-12-25T12:00:00.000Z");
const at = (hoursAgo: number) => new Date(NOW - hoursAgo * HOUR).toISOString();

/** A spec the gate takes: every answer given, no zone declared. */
const SCOPED = {
  goal: "Say what it does.",
  non_goals: "Say what it must not do.",
  acceptance_criteria: ["It works."],
  affected_zones: [],
} satisfies Partial<StubTask>;

/** A recorded task, as GET tasks writes it. */
const recorded = (fields: Partial<StubTask> & { id: string; title: string; state: string }) => stubTask(BOARD, fields);

/** A board's tasks as the board recorded them: every state, owners, zones, topics and plans. */
function recordedBoard(): StubTask[] {
  return [
    recorded({ id: "CC-40", title: "Show the board's settings", state: "Triage", created_at: at(2), requested_by: "owner@example.com" }),
    recorded({ id: "CC-41", title: "Export the board to a file", state: "Triage", created_at: at(9), requested_by: null }),
    recorded({
      id: "CC-30",
      title: "The task page, complete",
      state: "Todo",
      priority: "high",
      created_at: at(30),
      owner: null,
      requested_by: "agent",
      topics: ["frontend", "backend"],
      plan_id: "P-1",
      plan_item: "14",
      goal: "Show everything the board holds of a task.",
    }),
    recorded({
      id: "CC-32",
      title: "Sign in with an emailed code",
      state: "Todo",
      priority: "urgent",
      created_at: at(20),
      requested_by: "agent",
      topics: ["security"],
      ...SCOPED,
      affected_zones: [{ id: "keys", mode: "write" }],
    }),
    recorded({
      id: "CC-34",
      title: "Café: notes for the reviewer",
      state: "Todo",
      created_at: at(40),
      requested_by: "paulo@example.com",
      topics: ["docs"],
      ...SCOPED,
    }),
    recorded({
      id: "CC-31",
      title: "The board's lists and filters",
      state: "In Progress",
      updated_at: at(1),
      owner: "agent",
      topics: ["frontend", "backend"],
      plan_id: "P-1",
      plan_item: "15",
      ...SCOPED,
    }),
    recorded({
      id: "CC-29",
      title: "The request page, with its decision",
      state: "In Progress",
      updated_at: at(3),
      owner: "agent",
      topics: ["frontend"],
      ...SCOPED,
      affected_zones: [{ id: "release", mode: "write" }],
    }),
    recorded({ id: "CC-28", title: "A setting in the menu", state: "In Progress", updated_at: at(2), owner: "agent", ...SCOPED }),
    recorded({ id: "CC-27", title: "The imports guard", state: "In Review", updated_at: at(5), owner: "agent", topics: ["qa"], ...SCOPED }),
    recorded({
      id: "CC-24",
      title: "Find with ⌘K",
      state: "Done",
      updated_at: at(48),
      owner: "agent",
      topics: ["frontend", "backend", "qa"],
      plan_id: "P-1",
      plan_item: "12",
      ...SCOPED,
    }),
    recorded({ id: "CC-21", title: "Pages inside the app", state: "Done", updated_at: at(24), owner: "paulo@example.com", ...SCOPED }),
    recorded({ id: "CC-19", title: "Read pipes on a thread", state: "Canceled", updated_at: at(100), owner: "agent", ...SCOPED }),
  ];
}

const ZONES = zonesFrom({
  zones: [
    stubZone({ zone_id: "keys", name: "Keys and the Keychain", risk: "high" }),
    stubZone({ zone_id: "release", name: "Release and signing", risk: "high" }),
  ],
})!;
const PLANS = plansFrom({ plans: [stubPlan({ id: "P-1", title: "CC for Mac" })] })!;

type Grants = Record<string, GrantFacts | null>;

/** What the reader holds of the recorded board: its tasks, read; its zones and plans when given. */
function input(
  tasks: StubTask[] | null = recordedBoard(),
  facts: { zones?: ZoneFacts[]; requests?: RequestFacts[]; grants?: Grants; withPlans?: boolean } = {},
): ListInput {
  const grants = facts.grants ?? { "CC-31": { expires: NOW + 4 * HOUR, zones: [], zonesLeftOut: 0 }, "CC-29": null };
  return {
    board: BOARD,
    status: "ok",
    lastOkAt: NOW - 20_000,
    tasks: tasks === null ? undefined : tasksFrom({ tasks })!,
    requests: facts.requests ?? [],
    zones: facts.zones,
    plans: facts.withPlans === false ? undefined : PLANS,
    grant: (task) => grants[task],
  };
}

/** Each column as its row ids, in order. */
function ids(list: BoardList): Record<string, string[]> {
  return Object.fromEntries(Object.entries(list.columns ?? {}).map(([key, column]) => [key, column.rows.map((row) => row.id)]));
}

/** The ids the filters keep, over every column, in the columns' order. */
const kept = (filters: ListFilters, from: ListInput = input()) => Object.values(ids(buildList(from, filters))).flat();

describe("the columns", () => {
  test("every state is a column, Canceled too, each in its own order, with its count", () => {
    const list = buildList(input(), {});
    expect(ids(list)).toEqual({
      // The oldest asked for first, as the board lists them.
      triage: ["CC-41", "CC-40"],
      // By priority, then the oldest first.
      todo: ["CC-32", "CC-30", "CC-34"],
      // The most recently updated first.
      in_progress: ["CC-31", "CC-28", "CC-29"],
      in_review: ["CC-27"],
      done: ["CC-21", "CC-24"],
      canceled: ["CC-19"],
    });
    expect(Object.values(list.columns!).every((column) => column.left_out === 0)).toBe(true);
    expect(list.total).toBe(12);
    expect(list.shown).toBe(12);
    expect(list.filters).toEqual({});
    expect(list.status).toBe("ok");
    expect(list.last_ok_at).toBe(new Date(NOW - 20_000).toISOString());
  });

  test("a row holds what the console's card names: who has it, its plan, zones, topics and grant", () => {
    const list = buildList(input(undefined, { zones: ZONES }), {});
    const rows = Object.fromEntries(Object.values(list.columns!).flatMap((column) => column.rows.map((row) => [row.id, row])));
    expect(rows["CC-30"]).toEqual({
      id: "CC-30",
      title: "The task page, complete",
      priority: "high",
      // No owner: whoever asked for it, as the console names a person.
      owner: "agent",
      plan_id: "P-1",
      plan_item: "14",
      zones: { rows: [], left_out: 0 },
      topics: { rows: ["frontend", "backend"], left_out: 0 },
      // Recorded with no update since it was filed.
      updated_at: "2026-12-11T09:00:00.000Z",
      stuck: { why: "spec", missing: ["non_goals", "acceptance_criteria"] },
    });
    // The part of an address before its @; unassigned when the board names nobody.
    expect(rows["CC-34"]!.owner).toBe("paulo");
    expect(rows["CC-41"]!.owner).toBe("unassigned");
    // Two topics, as the console's card shows two, and how many more.
    expect(rows["CC-24"]!.topics).toEqual({ rows: ["frontend", "backend"], left_out: 1 });
    expect(rows["CC-29"]!.zones).toEqual({ rows: ["release"], left_out: 0 });
    // A grant only In Progress: read, none, or not read yet.
    expect(rows["CC-31"]!.grant).toEqual({ state: "granted", expires: new Date(NOW + 4 * HOUR).toISOString() });
    expect(rows["CC-29"]!.grant).toEqual({ state: "none" });
    expect(rows["CC-28"]!.grant).toEqual({ state: "unread" });
    expect(rows["CC-27"]!.grant).toBeUndefined();
  });

  test("an empty column lists nothing and counts none", () => {
    const tasks = recordedBoard().filter((task) => task.state !== "In Review");
    const list = buildList(input(tasks), {});
    expect(list.columns!.in_review).toEqual({ rows: [], left_out: 0 });
    expect(list.stats!.in_review).toBe(0);
  });

  test("a board with no tasks has every column empty, every count 0 and no choice", () => {
    const list = buildList(input([]), {});
    expect(list.total).toBe(0);
    expect(list.shown).toBe(0);
    expect(list.stats).toEqual({ open: 0, in_review: 0, in_progress: 0, todo: 0, triage: 0 });
    for (const column of Object.values(list.columns!)) expect(column).toEqual({ rows: [], left_out: 0 });
    expect(list.options).toEqual({
      zones: { rows: [], left_out: 0 },
      owners: { rows: [], left_out: 0 },
      topics: { rows: [], left_out: 0 },
      plans: { rows: [], left_out: 0 },
    });
  });

  test("a board whose tasks have not been read yet has no columns, counts or choices", () => {
    const list = buildList({ ...input(null), status: "unchecked", lastOkAt: undefined }, { stuck: true });
    expect(list).toEqual({ board: BOARD, status: "unchecked", filters: { stuck: true } });
    expect(problems(MESSAGE_TYPES["board.list.result"]!, { id: 1, result: { board: BOARD, revision: "0123456789abcdef", list } })).toEqual([]);
  });

  test("a column longer than 30 lists its first 30 and says how many it left out; a filter narrows it", () => {
    const done = Array.from({ length: 75 }, (_, i) =>
      recorded({ id: `CC-${100 + i}`, title: `Closed ${i}`, state: "Done", updated_at: at(i), owner: i % 3 === 0 ? "agent" : "owner" }),
    );
    const list = buildList(input(done), {});
    expect(list.columns!.done.rows).toHaveLength(BOARD_LIST_ROWS.column);
    expect(list.columns!.done.left_out).toBe(45);
    // The most recently closed first.
    expect(list.columns!.done.rows[0]!.id).toBe("CC-100");
    expect(list.shown).toBe(75);
    const agent = buildList(input(done), { owner: "agent" });
    expect(agent.columns!.done.rows).toHaveLength(25);
    expect(agent.columns!.done.left_out).toBe(0);
    expect(agent.shown).toBe(25);
    expect(agent.total).toBe(75);
  });

  test("a task whose id the reader holds empty, or of a state the board does not have, is neither listed nor counted", () => {
    const tasks = [
      ...recordedBoard(),
      recorded({ id: "", title: "No id to open it by", state: "Todo" }),
      recorded({ id: "CC-90", title: "A state of tomorrow", state: "Parked" }),
      recorded({ id: "ccm_0123456789abcdef0123456789abcdef", title: "Shaped like a key", state: "Todo" }),
    ];
    const list = buildList(input(tasks), {});
    expect(list.total).toBe(13);
    expect(list.shown).toBe(13);
    const listed = Object.values(ids(list)).flat();
    expect(listed).not.toContain("");
    expect(listed).not.toContain("CC-90");
    // A key-shaped id is redacted, as everywhere: its row is listed as the reader holds it.
    expect(listed.filter((id) => id.startsWith("ccm_"))).toEqual([expect.not.stringContaining("0123456789abcdef")]);
  });
});

describe("the filters", () => {
  test("text matches the id and the title, case and diacritics aside, the query trimmed", () => {
    expect(kept({ query: "cc-3" })).toEqual(["CC-32", "CC-30", "CC-34", "CC-31"]);
    expect(kept({ query: "  PAGE " })).toEqual(["CC-30", "CC-29", "CC-21"]);
    expect(kept({ query: "cafe" })).toEqual(["CC-34"]);
    expect(kept({ query: "board's   lists" })).toEqual(["CC-31"]);
    // The id and the title together, as the console joins them.
    expect(kept({ query: "cc-31 the board" })).toEqual(["CC-31"]);
    expect(kept({ query: "nothing like it" })).toEqual([]);
    // Spaces alone narrow nothing.
    expect(kept({ query: "   " })).toHaveLength(12);
  });

  test("a zone keeps the tasks that declare it, and no zone those that declare none", () => {
    expect(kept({ zone: "release" })).toEqual(["CC-29"]);
    expect(kept({ zone: "keys" })).toEqual(["CC-32"]);
    expect(kept({ no_zone: true })).not.toContain("CC-29");
    expect(kept({ no_zone: true })).not.toContain("CC-32");
    expect(kept({ no_zone: true })).toHaveLength(10);
    expect(kept({ zone: "" })).toHaveLength(12);
  });

  test("an owner keeps that person's tasks, as the list names them", () => {
    expect(kept({ owner: "paulo" })).toEqual(["CC-34", "CC-21"]);
    expect(kept({ owner: "unassigned" })).toEqual(["CC-41"]);
    expect(kept({ owner: "owner" })).toEqual(["CC-40"]);
    expect(kept({ owner: "agent" })).toHaveLength(8);
  });

  test("a topic keeps the tasks that declare it", () => {
    expect(kept({ topic: "frontend" })).toEqual(["CC-30", "CC-31", "CC-29", "CC-24"]);
    expect(kept({ topic: "qa" })).toEqual(["CC-27", "CC-24"]);
    expect(kept({ topic: "release" })).toEqual([]);
  });

  test("a plan keeps the tasks in it", () => {
    expect(kept({ plan: "P-1" })).toEqual(["CC-30", "CC-31", "CC-24"]);
    expect(kept({ plan: "P-2" })).toEqual([]);
  });

  test("a stat chip's state keeps the tasks in that state, and the stat chips count the whole board whatever the filters", () => {
    expect(kept({ state: "In Progress" })).toEqual(["CC-31", "CC-28", "CC-29"]);
    expect(kept({ state: "Canceled" })).toEqual(["CC-19"]);
    const filtered = buildList(input(), { state: "Todo", owner: "agent" });
    expect(filtered.stats).toEqual({ open: 9, in_review: 1, in_progress: 3, todo: 3, triage: 2 });
    expect(filtered.stats).toEqual(buildList(input(), {}).stats!);
    expect(filtered.shown).toBe(2);
    expect(filtered.total).toBe(12);
  });

  test("stuck keeps a Todo the gate would refuse and a task In Progress with no grant", () => {
    // Zones not read: the spec and the grant alone.
    expect(kept({ stuck: true })).toEqual(["CC-30", "CC-29"]);
    expect(kept({ stuck: false })).toHaveLength(12);
  });

  test("the filters narrow together, and the list says which it applied", () => {
    const filters = { topic: "frontend", owner: "agent", query: "page" };
    const list = buildList(input(), filters);
    expect(Object.values(ids(list)).flat()).toEqual(["CC-30", "CC-29"]);
    expect(list.filters).toEqual(filters);
    expect(kept({ topic: "frontend", stuck: true, plan: "P-1" })).toEqual(["CC-30"]);
  });

  test("the choices are what the board's tasks use, whatever the filters, with each zone's name and plan's title once read", () => {
    const list = buildList(input(undefined, { zones: ZONES }), { owner: "paulo" });
    expect(list.options).toEqual({
      zones: {
        rows: [
          { id: "keys", name: "Keys and the Keychain" },
          { id: "release", name: "Release and signing" },
        ],
        left_out: 0,
      },
      owners: { rows: ["agent", "owner", "paulo", "unassigned"], left_out: 0 },
      topics: { rows: ["backend", "docs", "frontend", "qa", "security"], left_out: 0 },
      plans: { rows: [{ id: "P-1", title: "CC for Mac" }], left_out: 0 },
    });
    // Before zones and plans are read, their ids alone.
    const early = buildList(input(undefined, { withPlans: false }), {});
    expect(early.options!.zones.rows).toEqual([{ id: "keys" }, { id: "release" }]);
    expect(early.options!.plans.rows).toEqual([{ id: "P-1" }]);
  });
});

describe("stuck", () => {
  const pending = (task: string, zone: string) =>
    requestsFrom({ requests: [stubRequest({ id: `REQ-${task}`, task_id: task, zone_id: zone, reason: "It needs the zone." })] })!;
  const stuckOf = (from: ListInput, id: string) =>
    Object.values(buildList(from, {}).columns!)
      .flatMap((column) => column.rows)
      .find((row) => row.id === id)?.stuck;

  test("a Todo missing an answer is stuck on its spec, with the answers it lacks in the gate's order", () => {
    const tasks = [
      recorded({ id: "CC-1", title: "Nothing answered", state: "Todo", affected_zones: null as never }),
      recorded({ id: "CC-2", title: "Spaces for a goal", state: "Todo", ...SCOPED, goal: "   " }),
      recorded({ id: "CC-3", title: "Answered", state: "Todo", ...SCOPED }),
    ];
    expect(stuckOf(input(tasks), "CC-1")).toEqual({
      why: "spec",
      missing: ["goal", "non_goals", "acceptance_criteria", "affected_zones"],
    });
    expect(stuckOf(input(tasks), "CC-2")).toEqual({ why: "spec", missing: ["goal"] });
    expect(stuckOf(input(tasks), "CC-3")).toBeUndefined();
  });

  test("a Todo that declares a zone the zone map does not hold is stuck, once zones are read", () => {
    const tasks = [recorded({ id: "CC-1", title: "Old zone", state: "Todo", ...SCOPED, affected_zones: [{ id: "gone", mode: "read" }] })];
    expect(stuckOf(input(tasks), "CC-1")).toBeUndefined();
    expect(stuckOf(input(tasks, { zones: ZONES }), "CC-1")).toEqual({ why: "zone", zone: "gone" });
  });

  test("a Todo whose high-risk zone, declared for writing, has an access request pending is stuck; with none it is not", () => {
    const tasks = recordedBoard();
    // CC-32 writes keys, a high-risk zone: an approval the core does not read may exist.
    expect(stuckOf(input(tasks, { zones: ZONES }), "CC-32")).toBeUndefined();
    expect(stuckOf(input(tasks, { zones: ZONES, requests: pending("CC-32", "keys") }), "CC-32")).toEqual({
      why: "approval",
      zone: "keys",
    });
    // A request for another task, or another zone, is not this one's.
    expect(stuckOf(input(tasks, { zones: ZONES, requests: pending("CC-30", "keys") }), "CC-32")).toBeUndefined();
    expect(stuckOf(input(tasks, { zones: ZONES, requests: pending("CC-32", "release") }), "CC-32")).toBeUndefined();
    // Read, or of lower risk, needs no owner's say-so.
    const read = [recorded({ id: "CC-5", title: "Reads keys", state: "Todo", ...SCOPED, affected_zones: [{ id: "keys", mode: "read" }] })];
    expect(stuckOf(input(read, { zones: ZONES, requests: pending("CC-5", "keys") }), "CC-5")).toBeUndefined();
    const low = zonesFrom({ zones: [stubZone({ zone_id: "keys", name: "Keys", risk: "low" })] })!;
    expect(stuckOf(input(tasks, { zones: low, requests: pending("CC-32", "keys") }), "CC-32")).toBeUndefined();
  });

  // CC-85: the Board page's stuck rows, a task's page and the scope form ask one copy of the board's rules.
  test("a stuck Todo is stuck for what the same copy of the board's rules says of it on its page and in the scope form", () => {
    const tasks = [
      recorded({ id: "CC-1", title: "Nothing answered", state: "Todo", affected_zones: null as never }),
      recorded({ id: "CC-2", title: "Spaces for a goal", state: "Todo", ...SCOPED, goal: "   " }),
      recorded({ id: "CC-3", title: "An empty criterion", state: "Todo", ...SCOPED, acceptance_criteria: ["  "] }),
      recorded({ id: "CC-4", title: "Old zone", state: "Todo", ...SCOPED, affected_zones: [{ id: "gone", mode: "read" }] }),
      recorded({ id: "CC-5", title: "Writes keys", state: "Todo", ...SCOPED, affected_zones: [{ id: "keys", mode: "write" }] }),
      recorded({ id: "CC-6", title: "Reads keys", state: "Todo", ...SCOPED, affected_zones: [{ id: "keys", mode: "read" }] }),
      recorded({ id: "CC-7", title: "Answered", state: "Todo", ...SCOPED }),
    ];
    const requests = pending("CC-5", "keys");
    const from = input(tasks, { zones: ZONES, requests });
    const said = tasks.map((task) => {
      const readiness = readinessOf({
        board: BOARD,
        task: task.id,
        answers: answersFrom(task),
        zones: ZONES,
        requests: pendingRecordsOf(requests),
        now: new Date(NOW),
      });
      const first = readiness.zones?.[0];
      const stuck: Stuck | undefined =
        readiness.spec.length > 0 ? { why: "spec", missing: readiness.spec.map((gap) => gap.field) } : first && { why: first.why, zone: first.zone };
      return [task.id, stuck] as const;
    });
    expect(tasks.map((task) => [task.id, stuckOf(from, task.id)] as const)).toEqual(said);
    expect(said.filter(([, stuck]) => stuck).map(([id]) => id)).toEqual(["CC-1", "CC-2", "CC-4", "CC-5"]);
    // The board's gate takes a list of criteria that has one, blank or not; no rule of the core's says otherwise.
    expect(stuckOf(from, "CC-3")).toBeUndefined();
  });

  test("a task In Progress is stuck when its grant was read and found none, and not while it is unread", () => {
    expect(stuckOf(input(), "CC-29")).toEqual({ why: "grant" });
    expect(stuckOf(input(), "CC-28")).toBeUndefined();
    expect(stuckOf(input(), "CC-31")).toBeUndefined();
  });

  test("Triage, In Review, Done and Canceled are never stuck", () => {
    const tasks = ["Triage", "In Review", "Done", "Canceled"].map((state, i) =>
      recorded({ id: `CC-${i}`, title: state, state, affected_zones: null as never }),
    );
    const list = buildList(input(tasks), { stuck: true });
    expect(list.shown).toBe(0);
  });
});

describe("the largest answer", () => {
  test("every column, row and choice full, and every text at its length in three-byte characters, fits half the app's line", () => {
    const wide = (n: number) => "€".repeat(n);
    const zones: ZoneFacts[] = Array.from({ length: 70 }, (_, i) => ({
      id: `${wide(37)}${String(i).padStart(3, "0")}`,
      name: wide(60),
      risk: "high",
      owner: "owner",
      policy: "deny",
      paths: 1,
    }));
    const tasks: TaskFacts[] = [];
    const requests: RequestFacts[] = [];
    const states = ["Triage", "Todo", "In Progress", "In Review", "Done", "Canceled"];
    for (const state of states) {
      // A column of two pages and more, its second page full (CC-72).
      for (let i = 0; i < 70; i++) {
        const n = tasks.length;
        const id = `${wide(36)}${String(n).padStart(4, "0")}`;
        const zone = zones[n % zones.length]!.id;
        tasks.push({
          id,
          plain: false,
          title: wide(120),
          state,
          priority: "urgent",
          created: NOW - n,
          updated: NOW - n,
          updatedRaw: "",
          planId: `${wide(37)}${String(n % 60).padStart(3, "0")}`,
          planItem: wide(40),
          zones: [zone, zones[(n + 1) % zones.length]!.id, zones[(n + 2) % zones.length]!.id, zones[(n + 3) % zones.length]!.id].map(
            (id) => ({ id, write: true }),
          ),
          owner: `${wide(97)}${String(n % 70).padStart(3, "0")}`,
          topics: [0, 1, 2].map((k) => `${wide(37)}${String((n + k) % 40).padStart(3, "0")}`),
          missing: [],
        });
        // Every Todo waits on its zone's owner: the longest reason a row can carry.
        requests.push({ id: `R-${n}`, taskId: id, zoneId: zone, mode: "write", reason: "", alternative: "", requestedBy: "" });
      }
    }
    const list = buildList(
      {
        board: BOARD,
        status: "outside_perimeter",
        lastOkAt: NOW,
        tasks,
        requests,
        zones,
        plans: Array.from({ length: 60 }, (_, i) => ({
          id: `${wide(37)}${String(i).padStart(3, "0")}`,
          title: wide(120),
          state: "active" as const,
          counts: PLANS[0]!.counts,
        })),
        grant: () => ({ expires: NOW, zones: [], zonesLeftOut: 0 }),
        // Every task with the flags that take the most bytes (CC-72): in review, attention and a
        // record that says another state, beside the most pull requests open a count says.
        reviews: new Map(
          tasks.map((task) => [
            task.id,
            { prs: Number.MAX_SAFE_INTEGER, merged: false, attention: true, stale: true, open: Number.MAX_SAFE_INTEGER, record: wide(40) },
          ]),
        ),
      },
      {},
      { triage: 1, todo: 1, in_progress: 1, in_review: 1, done: 1, canceled: 1 },
    );
    // The filters at their longest, as the request may send them.
    list.filters = {
      query: wide(200),
      zone: wide(40),
      no_zone: false,
      owner: wide(100),
      topic: wide(40),
      plan: wide(40),
      stuck: false,
      state: "In Progress",
      merged: false,
    };
    // The pages at their largest, as the request may send them, and each column's first row as far down as a count says (CC-72).
    const most = Number.MAX_SAFE_INTEGER;
    list.pages = { triage: most, todo: most, in_progress: most, in_review: most, done: most, canceled: most };
    for (const column of Object.values(list.columns!)) column.from = most;
    for (const column of Object.values(list.columns!)) expect(column.rows).toHaveLength(BOARD_LIST_ROWS.column);
    expect(list.columns!.in_review.rows.every((row) => row.signals?.join() === "attention,diverges" && row.open_prs === most)).toBe(true);
    expect(list.columns!.todo.rows.every((row) => row.stuck?.why === "approval")).toBe(true);
    expect(list.options!.zones.rows).toHaveLength(BOARD_LIST_ROWS.zones);
    expect(list.options!.owners.rows).toHaveLength(BOARD_LIST_ROWS.owners);
    expect(list.options!.topics.rows).toHaveLength(BOARD_LIST_ROWS.topics);
    expect(list.options!.plans.rows).toHaveLength(BOARD_LIST_ROWS.plans);
    const answer = { id: Number.MAX_SAFE_INTEGER, result: { board: BOARD, revision: "0123456789abcdef", list } };
    expect(problems(MESSAGE_TYPES["board.list.result"]!, answer)).toEqual([]);
    const bytes = Buffer.byteLength(JSON.stringify(answer));
    expect(bytes).toBeLessThan(BOARD_LIST_MAX_BYTES);
    // PROTOCOL.md says how large.
    expect(bytes).toBe(401_910);
    expect(Buffer.byteLength(encodeList(list))).toBeLessThan(bytes);
  });
});

// --- Through the core ------------------------------------------------------------------------

const KEY = "ccm_list0123456789abcdef0123";
const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A core on a test clock, reading the recorded board on a stub board in this process. */
function setup() {
  const stub = startStubBoard({ [BOARD]: KEY });
  stubs.push(stub);
  const clock = new TestClock(NOW);
  const { runtime, sent, logged } = testRuntime(clock, stub);
  const client = new BoardClient(runtime);
  const registry = new Registry(client, runtime);
  const core = new Core(runtime, client, registry, new Reader(runtime, client, registry));
  let next = 0;
  const call = async (method: string, params?: unknown): Promise<Answer> => {
    const answer = await core.handle(JSON.stringify({ id: ++next, method, params }));
    if (answer === null) throw new Error(`${method} went unanswered`);
    return answer as Answer;
  };
  const pair = () => call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] });
  return { stub, clock, sent, logged, call, pair };
}

describe("board.list through the core", () => {
  test("answers from what the reader read, sends no request, logs nothing, and answers unchanged for the revision the app holds", async () => {
    const t = setup();
    const facts = t.stub.facts(BOARD);
    facts.tasks.push(...recordedBoard());
    facts.grants.set("CC-31", stubGrant(BOARD, { task_id: "CC-31", expires: at(-4) }));
    facts.zones.push(stubZone({ zone_id: "keys", name: "Keys and the Keychain", risk: "high" }));
    facts.requests.push(stubRequest({ id: "REQ-1", task_id: "CC-32", zone_id: "keys", reason: "It stores the session." }));
    await t.pair();

    // Not read yet: the board's status, and nothing listed.
    const before = await t.call("board.list", { board: BOARD });
    expect(problems(MESSAGE_TYPES["board.list.result"]!, before)).toEqual([]);
    expect(before.result.list).toEqual({ board: BOARD, status: "unchecked", filters: {} });

    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const requests = t.sent.length;
    const logged = t.logged.length;

    const answer = await t.call("board.list", { board: BOARD, filters: { stuck: true } });
    expect(problems(MESSAGE_TYPES["board.list.result"]!, answer)).toEqual([]);
    expect(answer.result.list.filters).toEqual({ stuck: true });
    expect(ids(answer.result.list)).toEqual({
      triage: [],
      // Its spec; and the pending request for its high-risk zone.
      todo: ["CC-32", "CC-30"],
      // The reader read their grants and found none; CC-31's grant is on record.
      in_progress: ["CC-28", "CC-29"],
      in_review: [],
      done: [],
      canceled: [],
    });
    expect(answer.result.list.total).toBe(12);
    expect(answer.result.list.options.zones.rows).toContainEqual({ id: "keys", name: "Keys and the Keychain" });

    // The revision the app holds: unchanged, with nothing else.
    const again = await t.call("board.list", { board: BOARD, filters: { stuck: true }, revision: answer.result.revision });
    expect(again.result).toEqual({ board: BOARD, revision: answer.result.revision, unchanged: true });
    // Other filters, other lists.
    const all = await t.call("board.list", { board: BOARD, revision: answer.result.revision });
    expect(all.result.revision).not.toBe(answer.result.revision);
    expect(all.result.list.shown).toBe(12);
    for (const filters of [{ query: "page" }, { zone: "keys" }, { owner: "agent" }, { topic: "qa" }, { plan: "P-1" }, { state: "Done" }]) {
      expect((await t.call("board.list", { board: BOARD, filters })).result.list.filters).toEqual(filters);
    }
    await t.clock.settle();
    // No request to the board, and no line in the log, whatever was asked.
    expect(t.sent.length).toBe(requests);
    expect(t.logged.length).toBe(logged);

    // A task the board changes is listed as the next read has it.
    const task = facts.tasks.find((candidate) => candidate.id === "CC-30")!;
    Object.assign(task, SCOPED, { updated_at: new Date(NOW + 30_000).toISOString() });
    await t.clock.advance(60_000);
    const later = await t.call("board.list", { board: BOARD, filters: { stuck: true }, revision: answer.result.revision });
    expect(later.result.list.columns.todo.rows.map((row: { id: string }) => row.id)).toEqual(["CC-32"]);
  });

  test("a board the core holds no key for, and filters that name a zone and none, are refused", async () => {
    const t = setup();
    await t.pair();
    expect((await t.call("board.list", { board: "pow/other" })).error?.code).toBe("unknown_board");
    const both = await t.call("board.list", { board: BOARD, filters: { zone: "keys", no_zone: true } });
    expect(both.error?.code).toBe("invalid_params");
    for (const filters of [{ query: "x".repeat(201) }, { state: "Parked" }, { owner: 4 }, { stuck: "yes" }, { extra: 1 }]) {
      expect((await t.call("board.list", { board: BOARD, filters })).error?.code).toBe("invalid_params");
    }
    // A zone with no_zone false is a zone.
    expect((await t.call("board.list", { board: BOARD, filters: { zone: "keys", no_zone: false } })).result).toBeDefined();
  });
});

// --- A page at a time, the merged chip and the card flags (CC-72) ----------------------------

/** What GET task-facts says of the recorded board: pull requests and records, as the board writes them. */
function recordedFacts(): Map<string, ReviewFacts> {
  return reviewsFrom({
    prs: [
      // CC-27, in review: its one pull request merged, as GitHub said it.
      stubPr({ task_id: "CC-27", number: 1, title: "CC-27", state: "MERGED", verified: true }),
      // CC-31, in progress: two open, one of them a draft, and one closed.
      stubPr({ task_id: "CC-31", number: 2, title: "CC-31", state: "OPEN" }),
      stubPr({ task_id: "CC-31", number: 3, title: "CC-31", state: "DRAFT" }),
      stubPr({ task_id: "CC-31", number: 4, title: "CC-31", state: "CLOSED" }),
      // CC-24, done: one left open.
      stubPr({ task_id: "CC-24", number: 5, title: "CC-24", state: "OPEN" }),
    ],
    meta: [
      // CC-29's .md record still says Todo; CC-28's says what the board says.
      { task_id: "CC-29", record_state: "Todo" },
      { task_id: "CC-28", record_state: "In Progress" },
      { task_id: "CC-27", attention: "The closing gate refused the merge: a check failed." },
    ],
  })!;
}

describe("a page at a time (CC-72)", () => {
  const done = Array.from({ length: 75 }, (_, i) =>
    recorded({ id: `CC-${100 + i}`, title: `Closed ${i}`, state: "Done", updated_at: at(i), owner: i % 3 === 0 ? "agent" : "owner" }),
  );

  test("a column past one page lists the page asked for, every row on one page, with the board's count", () => {
    const pages = [0, 1, 2].map((page) => buildList(input(done), {}, { done: page }).columns!.done);
    expect(pages.map((column) => [column.rows.length, column.left_out, column.from])).toEqual([
      [30, 45, undefined],
      [30, 45, 30],
      [15, 60, 60],
    ]);
    // Every task once, in the column's order: the most recently closed first.
    expect(pages.flatMap((column) => column.rows.map((row) => row.id))).toEqual(done.map((task) => task.id));
    // The other columns stay on their first page.
    const list = buildList(input([...done, ...recordedBoard()]), {}, { done: 2 });
    expect(ids(list).todo).toEqual(["CC-32", "CC-30", "CC-34"]);
    expect(list.pages).toEqual({ done: 2 });
    expect(list.shown).toBe(87);
  });

  test("a page past a column's last lists its last; the filters apply before the pages", () => {
    expect(buildList(input(done), {}, { done: 9 }).columns!.done).toMatchObject({ left_out: 60, from: 60 });
    // 25 of the 75 are the agent's: one page, whatever page is asked.
    const agent = buildList(input(done), { owner: "agent" }, { done: 1 }).columns!.done;
    expect([agent.rows.length, agent.left_out, agent.from]).toEqual([25, 0, undefined]);
    expect(agent.rows.every((row) => row.owner === "agent")).toBe(true);
    // An empty column on any page lists nothing.
    expect(buildList(input(done), {}, { triage: 3 }).columns!.triage).toEqual({ rows: [], left_out: 0 });
  });
});

describe("the merged chip (CC-72)", () => {
  test("counts the tasks in review whose pull requests all merged, as GitHub said it, once the task facts are read", () => {
    expect(buildList(input(), {}).stats!.merged).toBeUndefined();
    const list = buildList({ ...input(), reviews: recordedFacts() }, {});
    expect(list.stats).toEqual({ open: 9, in_review: 1, merged: 1, in_progress: 3, todo: 3, triage: 2 });
    // None read for any task: 0, not unknown.
    expect(buildList({ ...input(), reviews: new Map() }, {}).stats!.merged).toBe(0);
    // A merge a client said, not GitHub: not merged.
    const unverified = reviewsFrom({ prs: [stubPr({ task_id: "CC-27", number: 1, title: "CC-27", state: "MERGED" })], meta: [] })!;
    expect(buildList({ ...input(), reviews: unverified }, {}).stats!.merged).toBe(0);
  });

  test("its filter keeps those tasks, with the other filters, and the chips still count the whole board", () => {
    const from = { ...input(), reviews: recordedFacts() };
    expect(kept({ merged: true }, from)).toEqual(["CC-27"]);
    expect(kept({ merged: true, owner: "paulo" }, from)).toEqual([]);
    expect(kept({ merged: true, state: "Done" }, from)).toEqual([]);
    expect(buildList(from, { merged: true }).stats).toEqual(buildList(from, {}).stats!);
    // Before the facts are read, it keeps nothing: no task is known merged.
    expect(kept({ merged: true })).toEqual([]);
  });
});

describe("the card flags (CC-72)", () => {
  const rows = (list: BoardList) => Object.fromEntries(Object.values(list.columns!).flatMap((column) => column.rows.map((row) => [row.id, row])));

  test("each row carries the console's flags that apply in its state, and a row with none carries none", () => {
    const list = buildList({ ...input(), reviews: recordedFacts() }, {});
    const flags = Object.fromEntries(Object.entries(rows(list)).map(([id, row]) => [id, [row.signals, row.open_prs]]));
    expect(flags).toEqual({
      "CC-41": [undefined, undefined],
      "CC-40": [undefined, undefined],
      "CC-32": [undefined, undefined],
      "CC-30": [undefined, undefined],
      "CC-34": [undefined, undefined],
      // Two open, a draft among them: the closed one is not.
      "CC-31": [undefined, 2],
      // Its record says Todo.
      "CC-29": [["diverges"], undefined],
      // Its record says what the board says.
      "CC-28": [undefined, undefined],
      // Merged, and the gate refused the merge.
      "CC-27": [["merged", "attention"], undefined],
      // Open on a task Done: the console counts it in any state.
      "CC-24": [undefined, 1],
      "CC-21": [undefined, undefined],
      "CC-19": [undefined, undefined],
    });
    expect(problems(MESSAGE_TYPES["board.list.result"]!, { id: 1, result: { board: BOARD, revision: "0123456789abcdef", list } })).toEqual([]);
  });

  test("merged, attention and no PR in 14 days are a task's in review alone; a record that diverges and an open pull request, any state's", () => {
    const facts = (task: string) =>
      reviewsFrom({
        prs: [stubPr({ task_id: task, number: 1, title: task, state: "MERGED", verified: true })],
        meta: [{ task_id: task, attention: "Refused.", stale_since: at(400), record_state: "Triage" }],
      })!;
    const expected: [string, ListRow["signals"]][] = [
      ["CC-27", ["merged", "attention", "diverges"]],
      ["CC-31", ["diverges"]],
      ["CC-30", ["diverges"]],
      ["CC-21", ["diverges"]],
      // Its record says what the board says: no flag at all.
      ["CC-41", undefined],
    ];
    for (const [task, signals] of expected) {
      expect([task, rows(buildList({ ...input(), reviews: facts(task) }, {}))[task]!.signals]).toEqual([task, signals]);
    }
    // In review with no pull request for 14 days, and none since.
    const stale = reviewsFrom({ prs: [], meta: [{ task_id: "CC-27", stale_since: at(400) }] })!;
    expect(rows(buildList({ ...input(), reviews: stale }, {}))["CC-27"]!.signals).toEqual(["no_pr"]);
  });
});

describe("board.list's pages through the core (CC-72)", () => {
  test("lists the page asked of each column from what the reader holds, says which pages it was asked, and reads nothing for it", async () => {
    const t = setup();
    const facts = t.stub.facts(BOARD);
    for (let i = 0; i < 64; i++) {
      facts.tasks.push(recorded({ id: `CC-${200 + i}`, title: `Closed ${i}`, state: "Done", updated_at: at(i) }));
    }
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const requests = t.sent.length;
    const first = await t.call("board.list", { board: BOARD });
    const third = await t.call("board.list", { board: BOARD, pages: { done: 2 } });
    expect(problems(MESSAGE_TYPES["board.list.result"]!, third)).toEqual([]);
    expect(third.result.list.pages).toEqual({ done: 2 });
    expect(third.result.list.columns.done).toMatchObject({ left_out: 60, from: 60 });
    expect(third.result.list.columns.done.rows.map((row: { id: string }) => row.id)).toEqual(["CC-260", "CC-261", "CC-262", "CC-263"]);
    expect(third.result.revision).not.toBe(first.result.revision);
    // The page held: unchanged.
    const again = await t.call("board.list", { board: BOARD, pages: { done: 2 }, revision: third.result.revision });
    expect(again.result.unchanged).toBe(true);
    await t.clock.settle();
    expect(t.sent.length).toBe(requests);
    for (const pages of [{ done: -1 }, { done: 1.5 }, { done: "2" }, { parked: 1 }]) {
      expect((await t.call("board.list", { board: BOARD, pages })).error?.code).toBe("invalid_params");
    }
  });
});
