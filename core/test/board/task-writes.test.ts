// A task's writes before the gate, and asking for access (CC-38): rows of the one action
// table, each sent once, never again, and the board's answers and refusals passed on in its
// own words, against the stub board, which answers them as the board's routes do.

import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { BoardClient, type BoardCredential } from "../../src/board/client.ts";
import { WRITES, Writes } from "../../src/board/writes.ts";
import { TASK_WRITE_ACTIONS, WRITE_ACTIONS } from "../../src/protocol/messages.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { startStubBoard, stubRequest, stubTask, stubZone } from "../stub-board.ts";

const KEY = "ccm_stubtaskwrites0123456789abcd";
const stub = startStubBoard({ "pow/cc-app": KEY });
afterAll(() => stub.stop());
const board: BoardCredential = { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY };
const facts = stub.facts();
const signal = () => new AbortController().signal;

let logged: string[] = [];
let writes: Writes;
/** The writes these tests meant to send, each once: the last test counts them against what the stub received. */
let meant = 0;

beforeEach(() => {
  let now = Date.parse("2026-12-25T10:00:00Z");
  logged = [];
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => now,
    monotonic: () => (now += 1),
    sleep,
    log: (message) => logged.push(message),
  };
  writes = new Writes(runtime, new BoardClient(runtime));
  facts.members = 1;
  facts.pairer = "owner@example.com";
  facts.interview = "not_configured";
  facts.tasks.length = 0;
  facts.requests.length = 0;
  facts.events.length = 0;
  facts.zones.length = 0;
  facts.zones.push(stubZone({ zone_id: "core", name: "The core", risk: "high" }), stubZone({ zone_id: "app", name: "The app" }));
  facts.tasks.push(
    stubTask("pow/cc-app", { id: "CC-3", title: "Read the board", state: "Triage" }),
    stubTask("pow/cc-app", { id: "CC-4", title: "Show the board", state: "Todo", affected_zones: [{ id: "core", mode: "write" }] }),
    stubTask("pow/cc-app", { id: "CC-5", title: "Ship the board", state: "In Progress", quality_gate: "none" }),
  );
  facts.planViews.set("P-1", {
    id: "P-1",
    state: "active",
    phases: [{ key: "f1", heading: "First", items: [{ key: "2", text: "A menu bar app that shows the board" }] }],
  });
  facts.planViews.set("P-2", { id: "P-2", state: "draft", phases: [] });
});

/** The writes the stub received since `from`, with their bodies. */
const sentSince = (from: number) =>
  stub.requests
    .slice(from)
    .filter((request) => request.method !== "GET")
    .map((request) => [request.method, request.path, JSON.parse(request.body ?? "{}")]);

/** Sends one write the stub is to receive, once. */
async function send(action: (typeof TASK_WRITE_ACTIONS)[number], fields: Record<string, unknown>) {
  meant++;
  return writes.send(board, action, fields, signal());
}

describe("the action table's rows for a task and for asking for access", () => {
  test("come after CC-29's decision, each mapped to one request under the board", () => {
    // CC-40: the moves of a task after them, which move-writes.test.ts pins; CC-39's writes of
    // plans after those, pinned in plan-writes.test.ts; then CC-41's rows, which
    // admin-writes.test.ts pins.
    expect([...WRITE_ACTIONS].slice(0, 8)).toEqual([
      "access.decide",
      "task.create",
      "task.file",
      "task.scope",
      "task.todo",
      "task.interview",
      "access.request",
      // CC-37's decision as the signed-in person, after them.
      "access.decide.person",
    ]);
    expect(Object.keys(WRITES)).toEqual([...WRITE_ACTIONS]);
    // Pinned whole: a request changed, or one added, fails here. Each carries the machine key
    // (CC-37's credential column).
    expect(WRITES["task.create"]({ title: "Add a banner" })).toEqual({ method: "POST", path: "tasks", body: { title: "Add a banner" }, credential: "machine" });
    expect(WRITES["task.create"]({ title: "Add a banner", requested_by: "owner@example.com" })).toEqual({
      method: "POST",
      path: "tasks",
      body: { title: "Add a banner", requested_by: "owner@example.com" },
      credential: "machine",
    });
    expect(WRITES["task.file"]({ plan: "P-1", item: "2" })).toEqual({ method: "POST", path: "plans/P-1/items/2/tasks", body: {}, credential: "machine" });
    expect(WRITES["task.file"]({ plan: "P-1", item: "2", title: "The menu" })).toEqual({
      method: "POST",
      path: "plans/P-1/items/2/tasks",
      body: { title: "The menu" },
      credential: "machine",
    });
    expect(
      WRITES["task.scope"]({
        task: "CC-3",
        priority: "high",
        goal: "Shows the board.",
        affected_zones: [{ id: "core", mode: "read" }],
        non_goals: "",
      }),
    ).toEqual({
      method: "PUT",
      path: "tasks/CC-3",
      body: { goal: "Shows the board.", non_goals: "", affected_zones: [{ id: "core", mode: "read" }], priority: "high" },
      credential: "machine",
    });
    expect(WRITES["task.todo"]({ task: "CC-3" })).toEqual({ method: "POST", path: "tasks/CC-3/transition", body: { to: "Todo" }, credential: "machine" });
    expect(WRITES["task.interview"]({ request: "Add a banner" })).toEqual({
      method: "POST",
      path: "interview",
      body: { request: "Add a banner" },
      credential: "machine",
    });
    expect(
      WRITES["access.request"]({ task: "CC-4", zone: "core", mode: "write", reason: "It needs the core now.", alternative: "It waits for the owner." }),
    ).toEqual({
      method: "POST",
      path: "access-requests",
      body: { task_id: "CC-4", zone_id: "core", mode: "write", reason: "It needs the core now.", alternative: "It waits for the owner." },
      credential: "machine",
    });
  });

  test("fields the table does not hold are not sent: nothing reaches the board", async () => {
    const from = stub.requests.length;
    for (const [action, fields] of [
      ["task.create", { title: "   " }],
      ["task.create", { title: "x".repeat(301) }],
      ["task.create", { title: "A task", requested_by: "" }],
      ["task.create", { title: 7 }],
      ["task.file", { plan: "../mcp", item: "2" }],
      ["task.file", { plan: "P-1", item: "2/../../x" }],
      ["task.file", { plan: "P-1", item: "2", title: "" }],
      ["task.scope", { task: "CC-3" }],
      ["task.scope", { task: "CC-3/../x", goal: "A goal." }],
      ["task.scope", { task: "CC-3", goal: "  " }],
      ["task.scope", { task: "CC-3", acceptance_criteria: ["one", 2] }],
      ["task.scope", { task: "CC-3", acceptance_criteria: Array.from({ length: 101 }, () => "one") }],
      // CC-74: past what task.spec answers whole, a title of spaces, and expected files the board would keep otherwise.
      ["task.scope", { task: "CC-3", goal: "x".repeat(20_001) }],
      ["task.scope", { task: "CC-3", acceptance_criteria: ["x".repeat(2_001)] }],
      ["task.scope", { task: "CC-3", title: "  " }],
      ["task.scope", { task: "CC-3", title: "x".repeat(301) }],
      ["task.scope", { task: "CC-3", expected_files: ["./core/src/**"] }],
      ["task.scope", { task: "CC-3", expected_files: ["/core/src/**"] }],
      ["task.scope", { task: "CC-3", expected_files: ["../elsewhere"] }],
      ["task.scope", { task: "CC-3", expected_files: [" core/src/** "] }],
      ["task.scope", { task: "CC-3", expected_files: [""] }],
      ["task.scope", { task: "CC-3", expected_files: ["core/**", "core/**"] }],
      ["task.scope", { task: "CC-3", expected_files: Array.from({ length: 201 }, (_, i) => `core/${i}.ts`) }],
      ["task.scope", { task: "CC-3", affected_zones: [{ id: "core", mode: "admin" }] }],
      ["task.scope", { task: "CC-3", affected_zones: [{ id: "../x", mode: "read" }] }],
      ["task.scope", { task: "CC-3", mode: "experiment" }],
      ["task.scope", { task: "CC-3", priority: "now" }],
      ["task.scope", { task: "CC-3", topics: [""] }],
      ["task.todo", { task: "" }],
      ["task.interview", { request: "x".repeat(2001) }],
      ["task.interview", { request: "" }],
      ["access.request", { task: "CC-4", zone: "core", mode: "admin", reason: "It needs the core now.", alternative: "It waits." }],
      ["access.request", { task: "CC-4", zone: "core", mode: "write", reason: "", alternative: "It waits for the owner." }],
      ["access.request", { task: "CC-4", zone: "core/../x", mode: "write", reason: "It needs it.", alternative: "It waits." }],
      ["task.create", null],
    ] as const) {
      // The test sends what the types refuse.
      await expect(writes.send(board, action as never, fields, signal())).rejects.toThrow();
    }
    expect(stub.requests.length).toBe(from);
  });
});

describe("a new task", () => {
  test("lands in Triage once, recorded as asked by the address sent, or by 'unknown' without one", async () => {
    const from = stub.requests.length;
    expect(await send("task.create", { title: "Add a dismissable banner", requested_by: "owner@example.com" })).toEqual({
      status: "done",
      task: "CC-6",
      recorded_by: "owner@example.com",
    });
    expect(await send("task.create", { title: "Add another banner" })).toEqual({ status: "done", task: "CC-7", recorded_by: "unknown" });
    expect(sentSince(from)).toEqual([
      ["POST", "/v1/pow/cc-app/tasks", { title: "Add a dismissable banner", requested_by: "owner@example.com" }],
      ["POST", "/v1/pow/cc-app/tasks", { title: "Add another banner" }],
    ]);
    expect(facts.tasks.slice(-2).map((task) => [task.id, task.state, task.requested_by])).toEqual([
      ["CC-6", "Triage", "owner@example.com"],
      ["CC-7", "Triage", "unknown"],
    ]);
    expect(logged).toEqual([expect.stringMatching(/^write pow\/cc-app: task\.create, done, \d+ ms$/), expect.stringMatching(/task\.create, done/)]);
  });

  test("the board's 400 is its sentence, word for word", async () => {
    stub.next("/v1/pow/cc-app/tasks", { status: 400, body: { error: "a title is required — one line is enough" } }, undefined, "POST");
    expect(await send("task.create", { title: "A task" })).toEqual({
      status: "refused",
      http: 400,
      message: "a title is required — one line is enough",
    });
  });

  test("a 5xx is failed, sent, never sent again, and the board may have filed it", async () => {
    stub.next("/v1/pow/cc-app/tasks", { status: 502, text: "<!doctype html>", noProtocolHeader: true }, undefined, "POST");
    const from = stub.requests.length;
    const outcome = await send("task.create", { title: "A task" });
    expect(outcome).toMatchObject({ status: "failed", sent: true });
    expect(outcome.status === "failed" && outcome.message).toContain("The board may have done it");
    expect(sentSince(from)).toHaveLength(1);
  });

  test("a 2xx without a task is a shape this app cannot read", async () => {
    stub.next("/v1/pow/cc-app/tasks", { status: 201, body: { ok: true } }, undefined, "POST");
    expect(await send("task.create", { title: "A task" })).toMatchObject({ status: "failed", sent: true });
  });
});

describe("a task filed on a plan's item", () => {
  test("is named after the item without a title, linked to it, and recorded as asked by whoever paired the key", async () => {
    const from = stub.requests.length;
    expect(await send("task.file", { plan: "P-1", item: "2" })).toEqual({
      status: "done",
      task: "CC-6",
      item: "P-1#2",
      recorded_by: "owner@example.com",
    });
    expect(sentSince(from)).toEqual([["POST", "/v1/pow/cc-app/plans/P-1/items/2/tasks", {}]]);
    const filed = facts.tasks.find((task) => task.id === "CC-6");
    expect([filed?.title, filed?.plan_id, filed?.plan_item, filed?.state]).toEqual(["A menu bar app that shows the board", "P-1", "2", "Triage"]);
  });

  test("on a draft plan, or an item the plan has not, is refused in the board's words", async () => {
    expect(await send("task.file", { plan: "P-2", item: "2" })).toEqual({
      status: "refused",
      http: 409,
      message: "P-2 is draft; tasks are filed on an active plan",
    });
    expect(await send("task.file", { plan: "P-1", item: "9" })).toEqual({ status: "refused", http: 404, message: "no item 9 in P-1" });
    expect(await send("task.file", { plan: "P-9", item: "1", title: "Something" })).toEqual({
      status: "refused",
      http: 404,
      message: "no plan P-9 on this board",
    });
  });
});

describe("scoping a task", () => {
  test("sends only the fields given, and the board keeps them", async () => {
    const from = stub.requests.length;
    const fields = {
      task: "CC-3",
      goal: "A dismissable banner on the pricing page.",
      non_goals: "Does not change the price.",
      acceptance_criteria: ["the banner shows", "it can be dismissed"],
      affected_zones: [{ id: "app", mode: "write" }],
      quality_gate: "visual review",
      mode: "spike",
      topics: ["frontend"],
      priority: "high",
    };
    expect(await send("task.scope", fields)).toEqual({ status: "done", task: "CC-3" });
    const { task: _, ...body } = fields;
    expect(sentSince(from)).toEqual([["PUT", "/v1/pow/cc-app/tasks/CC-3", body]]);
    const task = facts.tasks.find((candidate) => candidate.id === "CC-3");
    expect([task?.goal, task?.mode, task?.priority, task?.affected_zones]).toEqual([
      "A dismissable banner on the pricing page.",
      "spike",
      "high",
      [{ id: "app", mode: "write" }],
    ]);
  });

  test("a zone the board does not hold is its refusal, field by field and word for word", async () => {
    const outcome = await send("task.scope", { task: "CC-3", affected_zones: [{ id: "billing", mode: "write" }] });
    const words =
      'This board has no zone called "billing". It holds: core, app. Declaring one that does not exist gives the gate nothing to open and the closing check nothing to compare against.';
    expect(outcome).toEqual({ status: "refused", http: 422, message: words, failures: [{ field: "affected_zones", message: words }] });
    expect(facts.tasks.find((task) => task.id === "CC-3")?.affected_zones).toEqual([]);
  });

  test("a gate-bound field of a task past the gate, and a task the board has not, are its refusals", async () => {
    const frozen = await send("task.scope", { task: "CC-5", quality_gate: "QA sign-off" });
    expect(frozen).toMatchObject({ status: "refused", http: 422, failures: [{ field: "quality_gate" }] });
    expect(frozen.status === "refused" && frozen.message).toStartWith(
      "quality_gate is what the gate checked when CC-5 started, and the close judges the work by it",
    );
    expect(await send("task.scope", { task: "CC-99", goal: "A goal." })).toEqual({ status: "refused", http: 404, message: "no such task" });
  });
});

describe("Triage to Todo", () => {
  test("moves the task once; asked again, the board's refusal names the moves it allows", async () => {
    expect(await send("task.todo", { task: "CC-3" })).toEqual({ status: "done", task: "CC-3" });
    expect(facts.tasks.find((task) => task.id === "CC-3")?.state).toBe("Todo");
    const words = 'A task in "Todo" can only move to In Progress or Canceled — not Todo.';
    expect(await send("task.todo", { task: "CC-3" })).toEqual({
      status: "refused",
      http: 422,
      message: words,
      failures: [{ field: "state", message: words }],
    });
    expect(await send("task.todo", { task: "CC-99" })).toEqual({
      status: "refused",
      http: 422,
      message: "No task CC-99.",
      failures: [{ field: "task", message: "No task CC-99." }],
    });
  });
});

describe("the interview", () => {
  test("without a model is the board's 501 sentence, and nothing is sent again", async () => {
    const from = stub.requests.length;
    expect(await send("task.interview", { request: "Add a banner" })).toEqual({
      status: "refused",
      http: 501,
      message: "No model is configured for this deployment. Fill in the four fields directly.",
    });
    expect(sentSince(from)).toEqual([["POST", "/v1/pow/cc-app/interview", { request: "Add a banner" }]]);
  });

  test("answers its draft, cleaned and cut, with the board's notice", async () => {
    facts.interview = "rules";
    const outcome = await send("task.interview", { request: "Show the core's state in the menu" });
    expect(outcome.status).toBe("done");
    if (outcome.status !== "done") return;
    expect(outcome.draft?.goal).toBe("Show the core's state in the menu.");
    expect(outcome.draft?.affected_zones).toEqual([
      {
        id: "core",
        mode: "read",
        why: 'matched the word "core" in the request; a rule did not read the code, so confirm this zone or remove it',
      },
    ]);
    expect(outcome.draft?.unknowns).toHaveLength(4);
    expect(outcome.draft?.notice).toStartWith("No model is configured on this board, so nothing below was written by one.");
    expect(outcome.draft?.acceptance_criteria).toEqual([]);
  });

  test("a model that does not answer is failed, and never says the board may have done something", async () => {
    facts.interview = "unavailable";
    const outcome = await send("task.interview", { request: "Add a banner" });
    expect(outcome).toEqual({
      status: "failed",
      sent: true,
      message: `${new URL(stub.base).host} answered 503, and nothing was sent again. The interview writes nothing on the board, so nothing changed there.`,
    });
  });
});

describe("asking for access", () => {
  test("makes a pending request once, recorded as asked by whoever paired the key; asked again, the board gives the same one", async () => {
    const fields = { task: "CC-4", zone: "core", mode: "write", reason: "It reads the core's own state.", alternative: "The menu shows the board only." };
    const from = stub.requests.length;
    expect(await send("access.request", fields)).toEqual({ status: "done", request: "REQ-1", task: "CC-4", recorded_by: "owner@example.com" });
    expect(await send("access.request", fields)).toEqual({ status: "done", request: "REQ-1", task: "CC-4", recorded_by: "owner@example.com" });
    expect(sentSince(from)).toEqual([
      [
        "POST",
        "/v1/pow/cc-app/access-requests",
        { task_id: "CC-4", zone_id: "core", mode: "write", reason: "It reads the core's own state.", alternative: "The menu shows the board only." },
      ],
      [
        "POST",
        "/v1/pow/cc-app/access-requests",
        { task_id: "CC-4", zone_id: "core", mode: "write", reason: "It reads the core's own state.", alternative: "The menu shows the board only." },
      ],
    ]);
    expect(facts.requests.map((request) => [request.id, request.state, request.requested_by])).toEqual([["REQ-1", "pending", "owner@example.com"]]);
    expect(facts.events.map((event) => event.reason)).toEqual([
      "write on The core — It reads the core's own state. (otherwise: The menu shows the board only.)",
    ]);
  });

  test("a short reason and alternative, and a zone the board has not, are its refusals, every one", async () => {
    facts.requests.push(stubRequest({ id: "REQ-7", task_id: "CC-3", zone_id: "core", reason: "It reads the board." }));
    const outcome = await send("access.request", { task: "CC-4", zone: "billing", mode: "read", reason: "Needs it.", alternative: "Waits." });
    const zone = '"billing" is not a zone in this repository. Run `cycle sync` if the zone map changed.';
    const reason = "Say why the work genuinely needs this, in a sentence of at least 4 words. The owner is deciding, not rubber-stamping.";
    const alternative =
      "Say what you would do if the answer were no, in at least 4 words. Half the time writing this down shows the access was not needed — and it gives the owner something to weigh the yes against.";
    expect(outcome).toEqual({
      status: "refused",
      http: 422,
      message: [zone, reason, alternative].join(" "),
      failures: [
        { field: "zone_id", message: zone },
        { field: "reason", message: reason },
        { field: "alternative", message: alternative },
      ],
    });
    expect(facts.requests.map((request) => request.id)).toEqual(["REQ-7"]);
  });

  test("redacts a key in the board's words", async () => {
    stub.next(
      "/v1/pow/cc-app/access-requests",
      { status: 422, body: { ok: false, failures: [{ field: "reason", message: `The key ${KEY} is not a reason.` }] } },
      undefined,
      "POST",
    );
    const outcome = await send("access.request", { task: "CC-4", zone: "core", mode: "read", reason: "It reads it again.", alternative: "It waits for it." });
    expect(JSON.stringify(outcome)).not.toContain(KEY);
    expect(logged.join("\n")).not.toContain(KEY);
  });
});

describe("after every test above", () => {
  test("the only writes the stub received are the table's, each once for each write sent, and none reached /v1/mcp", () => {
    const sent = stub.requests.filter((request) => request.method !== "GET");
    expect(sent.length).toBe(meant);
    for (const request of stub.requests) {
      expect(request.path === "/v1/mcp" || request.path.startsWith("/v1/mcp/")).toBe(false);
      expect(request.path.startsWith("/v1/pow/cc-app/")).toBe(true);
    }
    for (const request of sent) {
      expect([
        /^POST \/v1\/pow\/cc-app\/tasks$/,
        /^POST \/v1\/pow\/cc-app\/plans\/P-[0-9]+\/items\/[0-9]+\/tasks$/,
        /^PUT \/v1\/pow\/cc-app\/tasks\/CC-[0-9]+$/,
        /^POST \/v1\/pow\/cc-app\/tasks\/CC-[0-9]+\/transition$/,
        /^POST \/v1\/pow\/cc-app\/interview$/,
        /^POST \/v1\/pow\/cc-app\/access-requests$/,
      ].some((route) => route.test(`${request.method} ${request.path}`))).toBe(true);
    }
  });
});
