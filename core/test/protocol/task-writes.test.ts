// board.write's task writes and asking for access (CC-38), through the core as the app calls
// it: each fixture of core/protocol/fixtures/board.write/ sent to a core in this process,
// reading the stub board, answered as its result fixture says, and every answer one the
// protocol's schema takes. And a task's page in Triage carries its scope, the board's
// auto-triage draft with it, and shows a scope the core sent after its next read.

import { afterAll, describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { taskPageFrom } from "../../src/board/page-view.ts";
import { Writes } from "../../src/board/writes.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { startStubBoard, stubTask, stubZone } from "../stub-board.ts";

const FIXTURES = join(import.meta.dir, "..", "..", "protocol", "fixtures", "board.write");
const KEY = "ccm_stubtaskproto0123456789abcd";
const stub = startStubBoard({ "pow/cc-app": KEY });
afterAll(() => stub.stop());
const facts = stub.facts();

const fixture = (name: string) => JSON.parse(readFileSync(join(FIXTURES, `${name}.json`), "utf8"));
// CC-39's plan.requests and plan.results beside them are pinned in plans.test.ts.
const names = readdirSync(FIXTURES)
  .filter((file) => file.endsWith(".json") && !file.startsWith("plan."))
  .map((file) => file.slice(0, -".json".length))
  .sort();
/** The actions in the order the fixtures are sent: each one's board state follows from the last. */
const ORDER = ["task.create", "task.file", "task.scope", "task.todo", "task.interview", "access.request"] as const;

/** A core in this process, reading the stub board, its waits cut short and each request's own 10 s whole. */
function inProcessCore() {
  const logged: string[] = [];
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms, signal) => sleep(Math.min(ms, 5), signal),
    log: (message) => logged.push(message),
  };
  // A read keeps its own 10 s as a write does: cut to 5 ms, an answer a busy machine gives
  // later is tried again, and the tries spend the board's budget until the page's next read
  // waits a minute for room (CC-58).
  const client = new BoardClient({ ...runtime, sleep });
  const registry = new Registry(client, runtime);
  const writes = new Writes({ ...runtime, sleep }, client);
  return { core: new Core(runtime, client, registry, undefined, undefined, undefined, writes), logged };
}

const line = (value: unknown) => JSON.stringify(value);
const setBoards = line({ id: 1, method: "boards.set", params: { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] } });

function ready() {
  facts.tasks.length = 0;
  facts.requests.length = 0;
  facts.events.length = 0;
  facts.zones.length = 0;
  facts.interview = "rules";
  facts.zones.push(stubZone({ zone_id: "core", name: "The core", risk: "high" }), stubZone({ zone_id: "app", name: "The app" }));
  facts.tasks.push(
    stubTask("pow/cc-app", {
      id: "CC-3",
      title: "Add a dismissable discount banner",
      state: "Triage",
      triage_draft: JSON.stringify({
        refusal: null,
        goal: "A dismissable discount banner on the pricing page.",
        non_goals: "Does not change the price.",
        acceptance_criteria: ["the banner shows", "it can be dismissed"],
        affected_zones: [{ id: "app", mode: "write", why: "The banner is drawn by the app." }],
        quality_gate: "visual review",
        topics: ["frontend"],
        priority: "medium",
        unknowns: [],
        quick_confirm: true,
        prompt_version: "v-stub",
        drafted_at: "2026-12-25T09:00:00.000Z",
      }),
    }),
    stubTask("pow/cc-app", { id: "CC-4", title: "Show the core state", state: "Todo", affected_zones: [{ id: "core", mode: "write" }] }),
  );
  facts.planViews.set("P-1", {
    id: "P-1",
    state: "active",
    phases: [{ key: "f1", heading: "First", items: [{ key: "2", text: "A menu bar app that shows the board" }] }],
  });
}

describe("the fixtures of board.write's task writes", () => {
  test("are a request and a result for every action CC-38 adds, and nothing else", () => {
    expect(names).toEqual(ORDER.flatMap((action) => [`${action}.request`, `${action}.result`]).sort());
  });

  test.each(names)("%s decodes, and encodes again to the same JSON", (name) => {
    const value = fixture(name);
    const schema = MESSAGE_TYPES[name.endsWith(".request") ? "board.write.request" : "board.write.result"]!;
    expect(problems(schema, value)).toEqual([]);
    expect(rebuild(schema, value)).toEqual(value);
  });

  test("sent in order to a core reading the stub board, each is answered as its result fixture says, once", async () => {
    ready();
    const { core, logged } = inProcessCore();
    await core.handle(setBoards);
    for (const action of ORDER) {
      const from = stub.requests.length;
      const answer = await core.handle(line(fixture(`${action}.request`)));
      expect({ action, answer }).toEqual({ action, answer: fixture(`${action}.result`) });
      expect(problems(MESSAGE_TYPES["board.write.result"]!, answer)).toEqual([]);
      expect(stub.requests.slice(from).filter((request) => request.method !== "GET")).toHaveLength(1);
    }
    expect(logged.filter((entry) => entry.startsWith("write "))).toHaveLength(ORDER.length);
    expect(logged.join("\n")).not.toContain(KEY);
    core.abortAll();
  });
});

describe("a task's page in Triage", () => {
  test("carries its mode, what it could not show whole, and the board's auto-triage draft, and shows a scope sent from here after its next read", async () => {
    ready();
    const { core } = inProcessCore();
    await core.handle(setBoards);
    await core.handle(line({ id: 2, method: "reader.visible", params: { visible: true } }));
    type TaskView = { state: string; goal?: string; scope?: unknown };
    const opened = (await core.handle(line({ id: 3, method: "page.open", params: { board: "pow/cc-app", place: { kind: "task", id: "CC-3" } } }))) as {
      result: { page: string };
    };
    const view = async () => {
      const answer = (await core.handle(line({ id: 4, method: "page.view", params: { page: opened.result.page } }))) as {
        result: { view: { task?: TaskView } };
      };
      expect(problems(MESSAGE_TYPES["page.view.result"]!, answer)).toEqual([]);
      return answer.result.view.task;
    };
    // 15 s: room for a busy machine, and short of the reader's 20 s floor, so what shows the
    // scope is the page's own read after the write, not the reader's next full read.
    const until = async (check: (task: TaskView | undefined) => boolean) => {
      const deadline = performance.now() + 15_000;
      while (!check(await view())) {
        if (performance.now() > deadline) throw new Error(JSON.stringify(await view()));
        await Bun.sleep(10);
      }
      return view();
    };

    expect((await until((task) => task !== undefined))?.scope).toEqual({
      mode: "standard",
      cut: [],
      draft: {
        goal: "A dismissable discount banner on the pricing page.",
        non_goals: "Does not change the price.",
        acceptance_criteria: ["the banner shows", "it can be dismissed"],
        affected_zones: [{ id: "app", mode: "write", why: "The banner is drawn by the app." }],
        quality_gate: "visual review",
        topics: ["frontend"],
        priority: "medium",
        unknowns: [],
      },
    });
    const sent = await core.handle(
      line({ id: 5, method: "board.write", params: { board: "pow/cc-app", action: "task.scope", fields: { task: "CC-3", goal: "Shows a banner." } } }),
    );
    expect(sent).toEqual({ id: 5, result: { board: "pow/cc-app", action: "task.scope", status: "done", task: "CC-3" } });
    expect((await until((task) => task?.goal === "Shows a banner."))?.goal).toBe("Shows a banner.");
    core.abortAll();
  }, 40_000);

  test("names the fields it could not show whole, and a task past the gate has no scope", () => {
    const task = (fields: Partial<Parameters<typeof stubTask>[1]>) =>
      taskPageFrom("CC-9", { task: { task: stubTask("pow/cc-app", { id: "CC-9", title: "A long one", state: "Todo", ...fields }) }, dossier: {}, files: {}, events: {} }, null);
    expect(task({ goal: "x".repeat(3_100), mode: "spike" })?.scope).toEqual({ mode: "spike", cut: ["goal"] });
    expect(
      task({
        non_goals: `Not the key ${KEY}.`,
        acceptance_criteria: Array.from({ length: 41 }, () => "one"),
        affected_zones: [{ id: "a zone with spaces", mode: "write" }],
        topics: ["y".repeat(101)],
        quality_gate: "z".repeat(101),
      })?.scope,
    ).toEqual({ mode: "standard", cut: ["non_goals", "acceptance_criteria", "affected_zones", "topics", "quality_gate"] });
    // A draft that is not JSON, or holds nothing to choose from, is none.
    expect(task({ triage_draft: "{not json" })?.scope).toEqual({ mode: "standard", cut: [] });
    expect(task({ triage_draft: JSON.stringify({ acceptance_criteria: [], unknowns: [] }) })?.scope).toEqual({ mode: "standard", cut: [] });
    expect(task({ state: "In Progress" })?.scope).toBeUndefined();
    expect(task({ state: "In Review" })?.scope).toBeUndefined();
  });
});
