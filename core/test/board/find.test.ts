// Find (CC-24): what ⌘K answers from what the reader holds of every paired board. The
// order of its matches, the boards it names as not searched, its cap, and, through the core
// on a clock the tests move, that it reads nothing, logs no query, and answers 2,000 tasks
// on each of 20 boards well within 50 ms.

import { afterEach, describe, expect, test } from "bun:test";
import { BoardClient } from "../../src/board/client.ts";
import { find, type FindBoard, fold } from "../../src/board/find.ts";
import { Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import type { PlanFacts, RequestFacts, TaskFacts, ZoneFacts } from "../../src/board/view.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { FIND_ROWS, MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, startStubBoard, stubPlan, stubRequest, stubTask, stubZone } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

// --- Facts, as the reader holds them -------------------------------------------------------

const HOUR = 3_600_000;
const NOW = Date.parse("2026-12-22T12:00:00.000Z");

function task(id: string, title: string, state = "Todo", hoursAgo?: number): TaskFacts {
  return {
    id,
    plain: true,
    title,
    state,
    priority: "none",
    updated: hoursAgo === undefined ? undefined : NOW - hoursAgo * HOUR,
    updatedRaw: "",
  };
}

const zone = (id: string, name: string): ZoneFacts => ({ id, name, risk: "low", owner: "owner@example.com", policy: "open", paths: 1 });

function plan(id: string, title: string): PlanFacts {
  const counts = {
    unfiled: 0,
    open: 0,
    in_progress: 0,
    in_review: 0,
    stale: 0,
    declared: 0,
    proved: 0,
    items: 0,
    unplanned: 0,
    holds: 0,
    proposals: 0,
  };
  return { id, title, state: "active", counts };
}

function request(id: string, taskId: string, hoursAgo: number): RequestFacts {
  return {
    id,
    taskId,
    zoneId: "schema",
    mode: "write",
    reason: "It changes the schema.",
    alternative: "None.",
    requestedBy: "agent",
    created: NOW - hoursAgo * HOUR,
  };
}

const board = (name: string, facts: Partial<FindBoard> = {}): FindBoard => ({ board: name, status: "ok", tasks: [], ...facts });

/** Each match as `board kind id`, in order. */
const named = (boards: FindBoard[], query: string, limit?: number) =>
  find(boards, query, limit).matches.map((match) => `${match.board} ${match.kind} ${match.id}`);

// --- The order -----------------------------------------------------------------------------

describe("the order of matches", () => {
  test("an exact id comes first, whatever its case", () => {
    const boards = [
      board("pow/cc-app", {
        tasks: [task("CC-2", "Follow up on cc-24", "Todo", 1), task("CC-24", "Find tasks", "In Progress", 9), task("CC-240", "Other")],
      }),
    ];
    expect(named(boards, "cc-24")).toEqual(["pow/cc-app task CC-24", "pow/cc-app task CC-2"]);
    expect(named(boards, "CC-24")).toEqual(named(boards, "cc-24"));
    expect(named(boards, "  Cc-24 ")).toEqual(named(boards, "cc-24"));
  });

  test("a query of digits finds the task with that number on each board, and not one whose number only holds it", () => {
    const tasks = (name: string) => [
      task("CC-124", "Unrelated", "Todo", 1),
      task("CC-240", "Also unrelated", "Todo", 1),
      task("CC-24", "Find tasks", "In Progress", 5),
      task("CC-7", `24 hours on ${name}`, "Todo", 2),
    ];
    const boards = [board("pow/a", { tasks: tasks("a") }), board("pow/b", { tasks: tasks("b") })];
    expect(named(boards, "24")).toEqual(["pow/a task CC-24", "pow/b task CC-24", "pow/a task CC-7", "pow/b task CC-7"]);
    // Leading zeros name the same number.
    expect(named(boards, "024").slice(0, 2)).toEqual(["pow/a task CC-24", "pow/b task CC-24"]);
  });

  test("then a title that starts with the query, then one with a word that starts with it, then one that holds it", () => {
    const boards = [
      board("pow/cc-app", {
        tasks: [
          task("CC-1", "Proofreader for notes", "Todo", 1),
          task("CC-2", "The reader keeps a budget", "Todo", 2),
          task("CC-3", "Reader budget", "Todo", 3),
          task("CC-4", "Nothing to do with it", "Todo", 4),
          task("CC-5", "(reader) in brackets", "Todo", 5),
        ],
      }),
    ];
    expect(named(boards, "reader")).toEqual([
      "pow/cc-app task CC-3",
      "pow/cc-app task CC-2",
      "pow/cc-app task CC-5",
      "pow/cc-app task CC-1",
    ]);
    // A query of several words matches as a whole, at a word's start too.
    expect(named(boards, "keeps a bud")).toEqual(["pow/cc-app task CC-2"]);
  });

  test("ties go by board, then the most recently updated first", () => {
    const tasks = [task("CC-1", "The menu", "Done", 30), task("CC-2", "The menu bar", "Todo", 1), task("CC-3", "The menu again", "Todo")];
    const boards = [board("pow/b", { tasks }), board("pow/a", { tasks: [task("CC-9", "The menu", "Todo", 50)] })].sort((x, y) =>
      x.board < y.board ? -1 : 1,
    );
    expect(named(boards, "menu")).toEqual(["pow/a task CC-9", "pow/b task CC-2", "pow/b task CC-1", "pow/b task CC-3"]);
  });

  test("zones by id and name, plans by id and title; within a rank and board, tasks, then zones by name, then plans by title", () => {
    const boards = [
      board("pow/cc-app", {
        tasks: [task("CC-1", "Schema change", "Todo", 1)],
        zones: [zone("contracts", "Shared contracts"), zone("schema", "Database schema"), zone("migrations", "Schema migrations")],
        plans: [plan("P-1", "CC for Mac"), plan("P-12", "Schema clean-up"), plan("P-2", "A plan about schemas")],
      }),
    ];
    expect(named(boards, "schema")).toEqual([
      // The exact id.
      "pow/cc-app zone schema",
      // Starts with it: the task, then the zone, then the plan.
      "pow/cc-app task CC-1",
      "pow/cc-app zone migrations",
      "pow/cc-app plan P-12",
      // A word starts with it.
      "pow/cc-app plan P-2",
    ]);
    expect(named(boards, "p-1")).toEqual(["pow/cc-app plan P-1", "pow/cc-app plan P-12"]);
    expect(named(boards, "tract")).toEqual(["pow/cc-app zone contracts"]);
    expect(named(boards, "contr")).toEqual(["pow/cc-app zone contracts"]);
    // Two zones of one rank go by name.
    expect(named(boards, "s")).toContain("pow/cc-app zone migrations");
  });

  test("case and diacritics do not count, the query is trimmed and its spaces are one", () => {
    const boards = [
      board("pow/cc-app", {
        tasks: [task("CC-1", "Café au lait", "Todo", 1), task("CC-2", "Ünïcode titles", "Todo", 2), task("CC-3", "Naïve résumé", "Todo", 3)],
      }),
    ];
    expect(named(boards, "  CAFE ")).toEqual(["pow/cc-app task CC-1"]);
    expect(named(boards, "café")).toEqual(["pow/cc-app task CC-1"]);
    expect(named(boards, "unicode  titles")).toEqual(["pow/cc-app task CC-2"]);
    expect(named(boards, "resume")).toEqual(["pow/cc-app task CC-3"]);
    expect(fold("  Ünïcode\tTitles ")).toBe("unicode titles");
  });

  test("an empty query lists what waits, In Review then pending requests, then In Progress, each by board and newest first", () => {
    const boards = [
      board("pow/a", {
        tasks: [
          task("CC-1", "Old review", "In Review", 20),
          task("CC-2", "New review", "In Review", 1),
          task("CC-3", "Working", "In Progress", 3),
          task("CC-4", "Todo", "Todo", 1),
          task("CC-5", "Done", "Done", 1),
        ],
        requests: [request("REQ-1", "CC-3", 5), request("REQ-2", "CC-9", 1)],
      }),
      board("pow/b", {
        tasks: [task("CC-7", "Review", "In Review", 30), task("CC-8", "Working too", "In Progress", 1)],
        requests: [request("REQ-3", "CC-8", 2)],
      }),
    ];
    expect(named(boards, "")).toEqual([
      "pow/a task CC-2",
      "pow/a task CC-1",
      "pow/b task CC-7",
      "pow/a request REQ-2",
      "pow/a request REQ-1",
      "pow/b request REQ-3",
      "pow/a task CC-3",
      "pow/b task CC-8",
    ]);
    const answer = find(boards, "   ");
    // A request names its task, and that task's title when the reader holds it.
    expect(answer.matches.find((match) => match.id === "REQ-1")).toEqual({
      board: "pow/a",
      kind: "request",
      id: "REQ-1",
      title: "Working",
      task_id: "CC-3",
    });
    expect(answer.matches.find((match) => match.id === "REQ-2")).toMatchObject({ title: "", task_id: "CC-9" });
    expect(answer.matches[0]).toEqual({ board: "pow/a", kind: "task", id: "CC-2", title: "New review", state: "In Review" });
    // Capped as any answer.
    expect(find(boards, "", 3)).toMatchObject({ left_out: 5 });
    // A request is listed only for an empty query.
    expect(named(boards, "REQ-1")).toEqual([]);
  });
});

// --- The cap and the boards it could not search ---------------------------------------------

describe("what an answer holds", () => {
  test("at most 50 matches over every board, and how many it left out; fewer when asked", () => {
    const boards = ["pow/a", "pow/b", "pow/c"].map((name) =>
      board(name, { tasks: Array.from({ length: 30 }, (_, i) => task(`CC-${i + 1}`, `Task ${i + 1}`, "Todo", i)) }),
    );
    const all = find(boards, "task");
    expect(all.matches).toHaveLength(FIND_ROWS);
    expect(all.left_out).toBe(40);
    expect(all.matches.slice(0, 30).every((match) => match.board === "pow/a")).toBe(true);
    expect(all.matches[30]?.board).toBe("pow/b");
    const five = find(boards, "task", 5);
    expect(five.matches.map((match) => match.id)).toEqual(["CC-1", "CC-2", "CC-3", "CC-4", "CC-5"]);
    expect(five.left_out).toBe(85);
    expect(find(boards, "nothing like it")).toEqual({ matches: [], left_out: 0, paired: ["pow/a", "pow/b", "pow/c"], unread: [], stale: [] });
  });

  test("a board not read yet, one whose reads all failed, and one whose key stopped working are named and not searched", () => {
    const tasks = [task("CC-1", "The reader", "In Progress", 1)];
    const boards: FindBoard[] = [
      board("pow/a", { tasks }),
      { board: "pow/b", status: "unchecked" },
      { board: "pow/c", status: "unreachable" },
      board("pow/d", { status: "not_paired", tasks }),
      // Its reads fail now, after one worked: searched in that last good read.
      board("pow/e", { status: "unreachable", tasks }),
    ];
    const answer = find(boards, "reader");
    expect(answer.matches.map((match) => match.board)).toEqual(["pow/a", "pow/e"]);
    expect(answer.unread).toEqual([
      { board: "pow/b", status: "unchecked" },
      { board: "pow/c", status: "unreachable" },
      { board: "pow/d", status: "not_paired" },
    ]);
    expect(answer.paired).toEqual(["pow/a", "pow/b", "pow/c", "pow/d", "pow/e"]);
    expect(find(boards, "").unread).toEqual(answer.unread);
    expect(answer.stale).toEqual([{ board: "pow/e", status: "unreachable" }]);
  });

  test("a board whose reads fail after one worked is searched in that read, and named as stale, whatever the failure", () => {
    const tasks = [task("CC-1", "The reader", "In Review", 1)];
    const failures = ["unreachable", "paused", "wrong_board", "too_old", "outside_perimeter", "rejected"] as const;
    const boards: FindBoard[] = [
      board("pow/a", { tasks }),
      // Never read: unread, whatever its status, and so not stale.
      { board: "pow/b", status: "rejected" },
      ...failures.map((status, i) => board(`pow/f${i}`, { status, tasks })),
      // Not known to fail: a board the core has not checked since it started, or reads now.
      board("pow/u", { status: "unchecked", tasks }),
    ];
    const stale = failures.map((status, i) => ({ board: `pow/f${i}`, status }));
    for (const query of ["reader", "cc-1", "", "nothing like it"]) {
      const answer = find(boards, query);
      expect(answer.stale).toEqual(stale);
      expect(answer.unread).toEqual([{ board: "pow/b", status: "rejected" }]);
      expect(problems(MESSAGE_TYPES["find.result"]!, { id: 1, result: answer })).toEqual([]);
    }
    expect(named(boards, "reader")).toEqual([
      "pow/a task CC-1",
      ...failures.map((_, i) => `pow/f${i} task CC-1`),
      "pow/u task CC-1",
    ]);
  });

  test("a task, zone, plan or request whose id the reader holds empty is never answered, nor counted", () => {
    const boards = [
      board("pow/a", {
        tasks: [task("", "The reader", "In Review", 1), task("CC-1", "The reader", "In Review", 2), task("", "The reader", "In Progress", 3)],
        zones: [zone("", "The reader zone"), zone("reader", "Reading")],
        plans: [plan("", "The reader plan"), plan("P-1", "Reader plan")],
        requests: [request("", "CC-1", 1), request("REQ-1", "CC-1", 2), request("", "CC-1", 3)],
      }),
    ];
    // The zone by its id, the plan by its first word, the task by a word of its title.
    expect(named(boards, "reader")).toEqual(["pow/a zone reader", "pow/a plan P-1", "pow/a task CC-1"]);
    expect(find(boards, "reader").left_out).toBe(0);
    expect(named(boards, "")).toEqual(["pow/a task CC-1", "pow/a request REQ-1"]);
    expect(find(boards, "").left_out).toBe(0);
    for (const query of ["", "reader", "the", "e"]) {
      const ids = find(boards, query).matches.map((match) => `${match.kind} ${match.id}`);
      expect(ids.every((id) => !id.endsWith(" "))).toBe(true);
      expect(new Set(ids).size).toBe(ids.length);
    }
  });

  test("every answer fits the protocol's schema, text at its longest included", () => {
    const long = "é".repeat(120);
    const boards = Array.from({ length: 20 }, (_, i) =>
      board(`pow/board-${String(i).padStart(2, "0")}`, {
        tasks: Array.from({ length: 10 }, (_, j) => task(`CC-${j}`, long, "S".repeat(100), j)),
        zones: [zone("z".repeat(40), "é".repeat(60))],
        plans: [plan("P-1", long)],
        requests: [request("R".repeat(40), "CC-1", 1)],
      }),
    );
    for (const query of ["", "e", "é", "cc-1", "z"]) {
      const answer = find(boards, query);
      expect(problems(MESSAGE_TYPES["find.result"]!, { id: 1, result: answer })).toEqual([]);
    }
  });
});

// --- Through the core ------------------------------------------------------------------------

const BOARD = "pow/cc-app";
const KEY = "ccm_find0123456789abcdef0123";
const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A core on a test clock, reading `boards` (each with its key) on a stub board in this process. */
function setup(keys: Record<string, string> = { [BOARD]: KEY }) {
  const stub = startStubBoard(keys);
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
  const pair = () =>
    call("boards.set", {
      boards: Object.entries(keys).map(([name, key]) => {
        const [tenant, repo] = name.split("/");
        return { tenant, repo, base: stub.base, key };
      }),
    });
  return { stub, clock, sent, logged, call, pair };
}

describe("find through the core", () => {
  test("answers from what the reader read, sends no request, and logs the count and the time, never the query", async () => {
    const t = setup();
    const facts = t.stub.facts(BOARD);
    const at = (hours: number) => new Date(NOW - hours * HOUR).toISOString();
    facts.tasks.push(
      stubTask(BOARD, { id: "CC-1", title: "The quokka reader", state: "In Progress", updated_at: at(2) }),
      stubTask(BOARD, { id: "CC-2", title: "Quokka pages", state: "In Review", updated_at: at(1) }),
      stubTask(BOARD, { id: "CC-3", title: "Other", state: "Done", updated_at: at(1) }),
    );
    facts.requests.push(stubRequest({ id: "REQ-1", task_id: "CC-1", zone_id: "quokkas", reason: "It reads the zone." }));
    facts.zones.push(stubZone({ zone_id: "quokkas", name: "The quokkas" }));
    facts.plans.push(stubPlan({ id: "P-1", title: "A quokka plan" }));
    await t.pair();

    // Not read yet: the board is named, and nothing is found on it.
    const before = await t.call("find", { query: "quokka" });
    expect(before.result).toEqual({
      matches: [],
      left_out: 0,
      paired: [BOARD],
      unread: [{ board: BOARD, status: "unchecked" }],
      stale: [],
    });

    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const requests = t.sent.length;
    expect(t.sent.some((request) => request.path.endsWith("/plans"))).toBe(true);

    const answer = await t.call("find", { query: "quokka" });
    expect(problems(MESSAGE_TYPES["find.result"]!, answer)).toEqual([]);
    expect(answer.result).toEqual({
      matches: [
        { board: BOARD, kind: "task", id: "CC-2", title: "Quokka pages", state: "In Review" },
        { board: BOARD, kind: "task", id: "CC-1", title: "The quokka reader", state: "In Progress" },
        { board: BOARD, kind: "zone", id: "quokkas", title: "The quokkas" },
        { board: BOARD, kind: "plan", id: "P-1", title: "A quokka plan" },
      ],
      left_out: 0,
      paired: [BOARD],
      unread: [],
      stale: [],
    });
    const waiting = await t.call("find", { query: "", limit: 2 });
    expect(waiting.result.matches.map((match: { id: string }) => match.id)).toEqual(["CC-2", "REQ-1"]);
    expect(waiting.result.left_out).toBe(1);
    for (const query of ["cc-1", "1", "QUOKKA", "zone", ""]) await t.call("find", { query });
    await t.clock.settle();
    // No request to any board, whatever was asked.
    expect(t.sent.length).toBe(requests);

    const lines = t.logged.filter((line) => line.startsWith("find:"));
    expect(lines).toHaveLength(8);
    expect(lines[1]).toMatch(/^find: 4 of 4 matches, 1 of 1 boards searched, 0 stale, \d+\.\d ms$/);
    expect(lines[0]).toMatch(/^find: 0 of 0 matches, 0 of 1 boards searched, 0 stale, \d+\.\d ms$/);
    expect(t.logged.some((line) => /quokka/i.test(line))).toBe(false);

    // The next read's titles are what find searches: a title changed on the board is found
    // by its new words, and no longer by its old ones.
    const other = facts.tasks.find((task) => task.id === "CC-3")!;
    other.title = "Wombat notes";
    other.updated_at = new Date(NOW + 30_000).toISOString();
    // The window still shows the board: its next full read is a minute after the first.
    await t.clock.advance(60_000);
    expect(t.sent.length).toBeGreaterThan(requests);
    expect((await t.call("find", { query: "wombat" })).result.matches).toEqual([
      { board: BOARD, kind: "task", id: "CC-3", title: "Wombat notes", state: "Done" },
    ]);
    expect((await t.call("find", { query: "other" })).result.matches).toEqual([]);
  });

  test("a board that cannot be reached after a good read is searched in that read, and named as stale", async () => {
    const t = setup();
    t.stub.facts(BOARD).tasks.push(stubTask(BOARD, { id: "CC-1", title: "The quokka reader", state: "In Progress" }));
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const good = await t.call("find", { query: "quokka" });
    expect(good.result).toMatchObject({ unread: [], stale: [] });
    expect(good.result.matches.map((match: { id: string }) => match.id)).toEqual(["CC-1"]);

    // The next full read, a minute on, gets no answer: the read and its two retries.
    for (let i = 0; i < 3; i++) t.stub.next(`/v1/${BOARD}/tasks`, { status: 503, body: { error: "down" } });
    await t.clock.advance(60_000);
    await t.clock.advance(2_000);
    const stale = await t.call("find", { query: "quokka" });
    expect(problems(MESSAGE_TYPES["find.result"]!, stale)).toEqual([]);
    expect(stale.result).toEqual({
      matches: [{ board: BOARD, kind: "task", id: "CC-1", title: "The quokka reader", state: "In Progress" }],
      left_out: 0,
      paired: [BOARD],
      unread: [],
      stale: [{ board: BOARD, status: "unreachable" }],
    });
    expect(t.logged.at(-1)).toMatch(/^find: 1 of 1 matches, 1 of 1 boards searched, 1 stale, \d+\.\d ms$/);
  });

  test("a query longer than 200 characters, or a limit outside 1 to 50, is refused before anything is searched", async () => {
    const t = setup();
    await t.pair();
    for (const params of [{ query: "x".repeat(201) }, { query: "x", limit: 0 }, { query: "x", limit: 51 }, { query: 4 }, {}]) {
      expect((await t.call("find", params)).error?.code).toBe("invalid_params");
    }
    expect((await t.call("find", { query: "x".repeat(200), limit: 50 })).result).toBeDefined();
    expect(t.logged.some((line) => line.includes("xxxx"))).toBe(false);
  });

  test("2,000 tasks on each of 20 boards answer well within 50 ms, and no request goes", async () => {
    const names = Array.from({ length: 20 }, (_, i) => `pow/board-${String(i).padStart(2, "0")}`);
    const keys = Object.fromEntries(names.map((name, i) => [name, `ccm_find${String(i).padStart(2, "0")}0123456789abcdef`]));
    const t = setup(keys);
    const words = ["reader", "window", "menu", "pages", "grant", "zone", "plan", "budget", "feed", "core"];
    for (const name of names) {
      const facts = t.stub.facts(name);
      for (let n = 1; n <= 2_000; n++) {
        const title = `${words[n % 10]} ${words[(n * 7) % 10]} task number ${n} for the Mac, with a title of some length`;
        const states = ["Todo", "In Progress", "In Review", "Done", "Done"];
        facts.tasks.push(
          stubTask(name, { id: `CC-${n}`, title, state: states[n % 5]!, updated_at: new Date(NOW - n * 60_000).toISOString() }),
        );
      }
      for (let n = 1; n <= 20; n++) facts.zones.push(stubZone({ zone_id: `zone-${n}`, name: `Zone ${words[n % 10]} ${n}` }));
      for (let n = 1; n <= 10; n++) facts.plans.push(stubPlan({ id: `P-${n}`, title: `Plan ${words[n % 10]} ${n}` }));
    }
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const requests = t.sent.length;
    // Each find answered through the core, timed from the request's line to its answer. The
    // first after a read folds every title once; the rest find them folded.
    const times: [string, number][] = [];
    for (const query of ["cc-1999", "e", "reader", "number 1", "cc-17", "17", "", "zone core", "no such words anywhere"]) {
      const start = performance.now();
      const answer = await t.call("find", { query });
      times.push([query === "" ? "(empty)" : query, performance.now() - start]);
      expect(answer.result.matches.length).toBeLessThanOrEqual(FIND_ROWS);
      expect(answer.result.unread).toEqual([]);
      if (query === "cc-1999") expect(answer.result.matches).toHaveLength(20);
      // Every task and zone holds an "e", and seven plans in ten: window, grant and plan hold none.
      if (query === "e") expect(answer.result.matches.length + answer.result.left_out).toBe(40_000 + 400 + 140);
    }
    console.log(`find over 20 boards of 2,000 tasks: ${times.map(([query, ms]) => `${query} ${ms.toFixed(2)} ms`).join(", ")}`);
    expect(Math.max(...times.map(([, ms]) => ms))).toBeLessThan(50);
    expect(t.sent.length).toBe(requests);
  }, 60_000);
});
