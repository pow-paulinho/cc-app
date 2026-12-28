// CC-74 through the core as the app calls it: each fixture of core/protocol/fixtures/ask/ sent in
// order to a core in this process that holds a person's session, reading the stub board, and
// answered as its result fixture says, once; the person's writes not sent without a session; and
// task.spec, a task's spec whole, each field whole or named in its cut.

import { afterAll, describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Writes } from "../../src/board/writes.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { startStubBoard, stubTask } from "../stub-board.ts";

const FIXTURES = join(import.meta.dir, "..", "..", "protocol", "fixtures");
const ASK = join(FIXTURES, "ask");
const KEY = "ccm_stubaskproto0123456789abcd";
const SESSION = "s_askproto_0123456789abcdef01";
const NOW = Date.parse("2026-12-27T10:00:00.000Z");
const stub = startStubBoard({ "pow/cc-app": KEY }, { now: () => NOW });
afterAll(() => stub.stop());
const facts = stub.facts();
stub.sessions.push({ token: SESSION, email: "owner@example.com", label: "mac", created_at: "2026-12-27T09:00:00.000Z", expires_at: "2027-01-26T09:00:00.000Z", last_seen_at: null });

const fixture = (folder: string, name: string) => JSON.parse(readFileSync(join(folder, `${name}.json`), "utf8"));
const names = readdirSync(ASK)
  .filter((file) => file.endsWith(".json"))
  .map((file) => file.slice(0, -".json".length))
  .sort();
/** The fixtures in the order they are sent: each one's board state follows from the last. */
const ORDER = ["task.scope", "task.scope.after-gate", "task.amend", "task.cancel", "task.cancel.person"] as const;

/** A core in this process, reading the stub board, its waits cut short and each request's own 10 s whole. */
function inProcessCore() {
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms, signal) => sleep(Math.min(ms, 5), signal),
    log: () => {},
  };
  const client = new BoardClient({ ...runtime, sleep });
  const registry = new Registry(client, runtime);
  const writes = new Writes({ ...runtime, sleep }, client);
  return new Core(runtime, client, registry, undefined, undefined, undefined, writes);
}

const line = (value: unknown) => JSON.stringify(value);
const setBoards = line({ id: 1, method: "boards.set", params: { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] } });
const setSession = line({ id: 2, method: "session.set", params: { sessions: [{ base: stub.base, token: SESSION }] } });
const writesSent = () => stub.requests.filter((request) => request.method !== "GET").length;

function ready() {
  facts.members = 2;
  facts.pairer = "owner@example.com";
  facts.tasks.length = 0;
  facts.events.length = 0;
  facts.grants.clear();
  facts.planViews.clear();
  const spec = {
    goal: "A core that reads the board.",
    non_goals: "It does not write to the board.",
    acceptance_criteria: ["It reads the board.", "It answers every request it reads."],
  };
  facts.tasks.push(
    stubTask("pow/cc-app", { id: "CC-5", title: "The menu", state: "Todo", plan_id: "P-1", plan_item: "2", ...spec }),
    stubTask("pow/cc-app", { id: "CC-8", title: "The menu, again", state: "In Review", plan_id: "P-1", plan_item: "2", ...spec }),
    stubTask("pow/cc-app", { id: "CC-7", title: "Unscoped", state: "Todo" }),
    stubTask("pow/cc-app", {
      id: "CC-2",
      title: "The core",
      state: "In Progress",
      priority: "high",
      topics: ["backend"],
      quality_gate: "none",
      affected_zones: [{ id: "core", mode: "write" }],
      expected_files: ["core/src/", "core/PROTOCOL.md"],
      ...spec,
    }),
  );
  facts.planViews.set("P-1", {
    id: "P-1",
    phases: [
      {
        key: "f1",
        items: [
          {
            key: "2",
            ref: "P-1#2",
            text: "The menu",
            state: "in_review",
            tasks: [
              { task_id: "CC-5", state: "Todo", current: true },
              { task_id: "CC-8", state: "In Review", current: true },
            ],
          },
        ],
      },
    ],
  });
}

describe("the fixtures of core/protocol/fixtures/ask", () => {
  test("are a request and a result for each of CC-74's writes in order, and the refusals that lead to them", () => {
    expect(names).toEqual(ORDER.flatMap((name) => [`${name}.request`, `${name}.result`]).sort());
  });

  test.each(names)("%s decodes, and encodes again to the same JSON", (name) => {
    const schema = MESSAGE_TYPES[name.endsWith(".request") ? "board.write.request" : "board.write.result"]!;
    const value = fixture(ASK, name);
    expect(problems(schema, value)).toEqual([]);
    expect(rebuild(schema, value)).toEqual(value);
  });

  test("sent in order to a core that holds a person's session, each is answered as its result says, once", async () => {
    ready();
    const core = inProcessCore();
    await core.handle(setBoards);
    expect(await core.handle(setSession)).toEqual({ id: 2, result: { sessions: [{ base: stub.base }] } });
    for (const name of ORDER) {
      const from = writesSent();
      expect(await core.handle(line(fixture(ASK, `${name}.request`)))).toEqual(fixture(ASK, `${name}.result`));
      expect(writesSent()).toBe(from + 1);
    }
    expect(facts.tasks.find((task) => task.id === "CC-7")).toMatchObject({ title: "The menu's spec", expected_files: ["app/Sources/CCStudioModel/Tasks/", "core/src/board/ask-writes.ts"] });
    expect(facts.tasks.find((task) => task.id === "CC-2")?.goal).toBe("A core that reads every board this Mac holds.");
    expect(facts.events.find((event) => event.type === "ask_amended")?.actor).toBe("owner@example.com");
    expect(facts.tasks.find((task) => task.id === "CC-5")?.state).toBe("Canceled");
    core.abortAll();
  });

  test("a person's write goes nowhere from a core that holds no session for the board's service", async () => {
    ready();
    const core = inProcessCore();
    await core.handle(setBoards);
    const from = writesSent();
    for (const name of ["task.amend", "task.cancel.person"]) {
      const answer = (await core.handle(line(fixture(ASK, `${name}.request`)))) as { result: Record<string, unknown> };
      expect(answer.result).toEqual({
        board: "pow/cc-app",
        action: name,
        status: "failed",
        sent: false,
        message: `This Mac is not signed in at ${new URL(stub.base).host}, so nothing was sent.`,
      });
      expect(problems(MESSAGE_TYPES["board.write.result"]!, answer)).toEqual([]);
    }
    expect(writesSent()).toBe(from);
    core.abortAll();
  });
});

describe("task.spec", () => {
  test("its fixtures decode, and the core answers the request as its result says", async () => {
    for (const type of ["task.spec.request", "task.spec.result"]) {
      const value = fixture(FIXTURES, type);
      expect(problems(MESSAGE_TYPES[type]!, value)).toEqual([]);
    }
    ready();
    const core = inProcessCore();
    await core.handle(setBoards);
    const from = stub.requests.length;
    expect(await core.handle(line(fixture(FIXTURES, "task.spec.request")))).toEqual(fixture(FIXTURES, "task.spec.result"));
    // One GET, and nothing else.
    expect(
      stub.requests
        .slice(from)
        .filter((request) => request.path.startsWith("/v1/pow/cc-app/"))
        .map((request) => `${request.method} ${request.path}`),
    ).toEqual(["GET /v1/pow/cc-app/tasks/CC-2"]);
    core.abortAll();
  });

  test("names in its cut each field it cannot answer whole, and answers the rest", async () => {
    ready();
    const task = facts.tasks.find((candidate) => candidate.id === "CC-2")!;
    task.goal = "x".repeat(20_001);
    task.non_goals = "Never send ccm_0123456789abcdef0123 anywhere.";
    task.acceptance_criteria = ["It reads the board.", ""];
    task.expected_files = Array.from({ length: 150 }, (_, i) => `core/src/${i}.ts`);
    const core = inProcessCore();
    await core.handle(setBoards);
    const answer = (await core.handle(line({ id: 3, method: "task.spec", params: { board: "pow/cc-app", task: "CC-2" } }))) as {
      result: Record<string, unknown>;
    };
    expect(problems(MESSAGE_TYPES["task.spec.result"]!, answer)).toEqual([]);
    expect(answer.result.cut).toEqual(["goal", "non_goals", "acceptance_criteria"]);
    expect(answer.result.goal).toBeUndefined();
    expect(answer.result.non_goals).toBeUndefined();
    expect(answer.result.acceptance_criteria).toBeUndefined();
    expect(answer.result.expected_files).toHaveLength(150);
    expect(answer.result.title).toBe("The core");
    expect(JSON.stringify(answer)).not.toContain("ccm_0123456789abcdef0123");
    core.abortAll();
  });

  // CC-87: the scope form declares none for a task that declares no list of zones, as the console's does.
  test("says of a task the board holds with no list of zones that it declares none, and answers the list empty", async () => {
    ready();
    const task = facts.tasks.find((candidate) => candidate.id === "CC-2")! as Record<string, unknown>;
    task.affected_zones = null;
    const core = inProcessCore();
    await core.handle(setBoards);
    const answer = (await core.handle(line({ id: 7, method: "task.spec", params: { board: "pow/cc-app", task: "CC-2" } }))) as {
      result: Record<string, unknown>;
    };
    expect(problems(MESSAGE_TYPES["task.spec.result"]!, answer)).toEqual([]);
    expect(answer.result.affected_zones).toEqual([]);
    expect(answer.result.zones_declared).toBe(false);
    expect(answer.result.cut).toEqual([]);
    // Without it, the answer is not task.spec's.
    const { zones_declared: _, ...without } = answer.result;
    expect(problems(MESSAGE_TYPES["task.spec.result"]!, { ...answer, result: without })).not.toEqual([]);
    core.abortAll();
  });

  test("of a task the board has not is not_found, and of a board this core holds no key for is refused", async () => {
    ready();
    const core = inProcessCore();
    await core.handle(setBoards);
    const missing = await core.handle(line({ id: 4, method: "task.spec", params: { board: "pow/cc-app", task: "CC-404" } }));
    expect(missing).toMatchObject({ id: 4, result: { board: "pow/cc-app", task: "CC-404", status: "not_found" } });
    expect(problems(MESSAGE_TYPES["task.spec.result"]!, missing)).toEqual([]);
    expect(await core.handle(line({ id: 5, method: "task.spec", params: { board: "pow/other", task: "CC-2" } }))).toMatchObject({
      id: 5,
      error: { code: "unknown_board" },
    });
    expect(await core.handle(line({ id: 6, method: "task.spec", params: { board: "pow/cc-app", task: "../x" } }))).toMatchObject({
      id: 6,
      error: { code: "invalid_params" },
    });
    core.abortAll();
  });
});
