// board.write's moves of a task (CC-40), through the core as the app calls it: each fixture of
// core/protocol/fixtures/moves/ sent in order to a core in this process, reading the stub
// board, answered as its result fixture says, and every answer one the protocol's schema
// takes. A move's task page shows the move after its next read, and params that are not a
// move's are refused before anything is sent.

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

const FIXTURES = join(import.meta.dir, "..", "..", "protocol", "fixtures", "moves");
const KEY = "ccm_stubmovesproto0123456789ab";
const NOW = Date.parse("2026-12-25T10:00:00.000Z");
const stub = startStubBoard({ "pow/cc-app": KEY }, { now: () => NOW });
afterAll(() => stub.stop());
const facts = stub.facts();

const fixture = (name: string) => JSON.parse(readFileSync(join(FIXTURES, `${name}.json`), "utf8"));
const names = readdirSync(FIXTURES)
  .filter((file) => file.endsWith(".json"))
  .map((file) => file.slice(0, -".json".length))
  .sort();
/** The fixtures in the order they are sent: each one's board state follows from the last. */
const ORDER = [
  "task.start",
  "task.hand_in",
  "task.check",
  "task.close",
  "task.send_back",
  "task.renew",
  "task.pause",
  "task.cancel",
  "illegal",
] as const;
/** A reviewer's, which go with a person's session: this core holds none, so nothing is sent. */
const PERSON: readonly string[] = ["task.check", "task.close"];

/** A core in this process, reading the stub board, its waits cut short and each request's own 10 s whole. */
function inProcessCore() {
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms, signal) => sleep(Math.min(ms, 5), signal),
    log: () => {},
  };
  // A read keeps its own 10 s as a write does: cut to 5 ms, an answer a busy machine gives
  // later is tried again, and the tries spend the board's budget until the page's next read
  // waits a minute for room (CC-58).
  const client = new BoardClient({ ...runtime, sleep });
  const registry = new Registry(client, runtime);
  const writes = new Writes({ ...runtime, sleep }, client);
  return new Core(runtime, client, registry, undefined, undefined, undefined, writes);
}

const line = (value: unknown) => JSON.stringify(value);
const setBoards = line({ id: 1, method: "boards.set", params: { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] } });

function ready() {
  facts.members = 1;
  facts.pairer = "owner@example.com";
  facts.tasks.length = 0;
  facts.events.length = 0;
  facts.grants.clear();
  facts.tasks.push(
    stubTask("pow/cc-app", {
      id: "CC-5",
      title: "The menu",
      state: "Todo",
      goal: "A menu that shows the board.",
      non_goals: "It does not write to the board.",
      acceptance_criteria: ["It shows the board."],
    }),
  );
}

describe("the fixtures of core/protocol/fixtures/moves", () => {
  test("are a request and a result for each move, a reviewer's two included, and an illegal one", () => {
    expect(names).toEqual(ORDER.flatMap((name) => [`${name}.request`, `${name}.result`]).sort());
  });

  test.each(names)("%s decodes, and encodes again to the same JSON", (name) => {
    const schema = MESSAGE_TYPES[name.endsWith(".request") ? "board.write.request" : "board.write.result"]!;
    const value = fixture(name);
    expect(problems(schema, value)).toEqual([]);
    expect(rebuild(schema, value)).toEqual(value);
  });

  test("sent in order to the core, each is answered as its result says, once", async () => {
    ready();
    const core = inProcessCore();
    await core.handle(setBoards);
    for (const name of ORDER) {
      const from = stub.requests.filter((request) => request.method !== "GET").length;
      // The fixture names the board's service; here it is the stub's.
      const expected = JSON.parse(JSON.stringify(fixture(`${name}.result`)).replace("dash.commitcycle.com", new URL(stub.base).host));
      expect(await core.handle(line(fixture(`${name}.request`)))).toEqual(expected);
      expect(stub.requests.filter((request) => request.method !== "GET")).toHaveLength(from + (PERSON.includes(name) ? 0 : 1));
    }
    expect(facts.tasks[0]?.state).toBe("Canceled");
    core.abortAll();
  });
});

describe("a move through the core", () => {
  test("is shown on its task's page after the page's next read", async () => {
    ready();
    const core = inProcessCore();
    await core.handle(setBoards);
    await core.handle(line({ id: 2, method: "reader.visible", params: { visible: true } }));
    const opened = (await core.handle(line({ id: 3, method: "page.open", params: { board: "pow/cc-app", place: { kind: "task", id: "CC-5" } } }))) as {
      result: { page: string };
    };
    const shown = async () => {
      const answer = (await core.handle(line({ id: 4, method: "page.view", params: { page: opened.result.page } }))) as {
        result: { view: { task?: { state: string; branch?: string; grant?: { status: string } } } };
      };
      return answer.result.view.task;
    };
    // 15 s: room for a busy machine, and short of the reader's 20 s floor, so what shows the
    // move is the page's own read after the write, not the reader's next full read.
    const until = async (check: (task: Awaited<ReturnType<typeof shown>>) => boolean) => {
      const deadline = performance.now() + 15_000;
      while (!check(await shown())) {
        if (performance.now() > deadline) throw new Error(JSON.stringify(await shown()));
        await Bun.sleep(10);
      }
    };
    await until((task) => task?.state === "Todo");
    expect(
      await core.handle(line({ id: 5, method: "board.write", params: { board: "pow/cc-app", action: "task.start", fields: { task: "CC-5" } } })),
    ).toEqual({
      id: 5,
      result: {
        board: "pow/cc-app",
        action: "task.start",
        status: "done",
        recorded_by: "owner@example.com",
        task: "CC-5",
        branch: "task/CC-5-the-menu",
        expires: "2026-12-25T18:00:00.000Z",
      },
    });
    await until((task) => task?.state === "In Progress" && task.branch === "task/CC-5-the-menu");
    core.abortAll();
  }, 40_000);

  test("never carries a method, a path, an actor or a field a move does not have: such params are refused, and nothing is sent", async () => {
    ready();
    const core = inProcessCore();
    await core.handle(setBoards);
    const from = stub.requests.length;
    for (const params of [
      { board: "pow/cc-app", action: "task.start", fields: { task: "CC-5" }, method: "PUT" },
      { board: "pow/cc-app", action: "task.start", fields: { task: "CC-5", to: "Done" } },
      { board: "pow/cc-app", action: "task.start", fields: { task: "CC-5", actor: "someone@example.com" } },
      { board: "pow/cc-app", action: "task.start", fields: { task: "CC-5", branch: "a branch" } },
      { board: "pow/cc-app", action: "task.start", fields: { task: "CC-5", checkout: "cc-app" } },
      { board: "pow/cc-app", action: "task.pause", fields: { task: "CC-5" } },
      { board: "pow/cc-app", action: "task.pause", fields: { task: "CC-5", reason: " " } },
      { board: "pow/cc-app", action: "task.hand_in", fields: { task: "CC-5", note: "x".repeat(20_001) } },
      { board: "pow/cc-app", action: "task.renew", fields: { task: "../mcp" } },
      { board: "pow/cc-app", action: "task.send_back", fields: { task: "CC-5", reason: "Why.", grant_hours: 100 } },
      { board: "pow/cc-app", action: "task.check", fields: { task: "CC-5", criterion: "1", checked: true } },
      { board: "pow/cc-app", action: "task.close", fields: { task: "CC-5", evidence: "https://example.com" } },
      { board: "pow/cc-app", action: "task.close", fields: { task: "CC-5", evidence: [], override: { reason: "Four words are here." } } },
      { board: "pow/cc-app", action: "task.done", fields: { task: "CC-5" } },
    ]) {
      expect(await core.handle(line({ id: 2, method: "board.write", params }))).toMatchObject({ error: { code: "invalid_params" } });
    }
    expect(stub.requests.length).toBe(from);
  });
});
