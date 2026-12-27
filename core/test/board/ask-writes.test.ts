// A task's writes as the person signed in on this Mac (CC-74): their rows of the action table,
// each with the person's session and never the machine key, sent once and never again; the ask
// amended after the gate, which the stub board refuses to a machine's key in the board's words
// and takes from a person on the record; a cancel the board takes only from a person, refused to
// the machine key with 403 about the plan before anything changes, then sent as the person on a
// confirmation of its own; and task.scope's title and expected files, as the board keeps them.

import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { ASK_WRITES } from "../../src/board/ask-writes.ts";
import { BoardClient, type BoardCredential } from "../../src/board/client.ts";
import { request, WRITES, Writes } from "../../src/board/writes.ts";
import { ASK_ACTIONS, WRITE_ACTIONS } from "../../src/protocol/messages.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { provedWithout } from "../stub-board-moves.ts";
import { askMessage, expectedFiles, startStubBoard, stubEvent, stubTask } from "../stub-board.ts";

const KEY = "ccm_stubask0123456789abcdef012";
const NOW = Date.parse("2026-12-27T10:00:00.000Z");
const stub = startStubBoard({ "pow/cc-app": KEY }, { now: () => NOW });
afterAll(() => stub.stop());
const board: BoardCredential = { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY };
const facts = stub.facts();
const signal = () => new AbortController().signal;
const host = new URL(stub.base).host;

let logged: string[];
let writes: Writes;
/** The writes these tests meant to send, each once: the last test counts them against what the stub received. */
let meant = 0;

const spec = {
  goal: "A menu that shows the board.",
  non_goals: "It does not write to the board.",
  acceptance_criteria: ["It shows the board.", "It reads nothing it does not show."],
};

/** P-1's view as GET plans/P-1 gives it: its item 2, on which CC-5 and CC-8 stand, CC-8 handed in. */
function planOn(other: { state: string; current: boolean }) {
  facts.planViews.set("P-1", {
    id: "P-1",
    title: "CC for Mac",
    state: "active",
    rev: 3,
    phases: [
      {
        key: "f1",
        title: "The Studio",
        items: [
          {
            key: "2",
            ref: "P-1#2",
            text: "The menu",
            state: "in_review",
            tasks: [
              { task_id: "CC-5", title: "The menu", state: "Todo", current: true },
              { task_id: "CC-8", title: "The menu, again", state: other.state, current: other.current },
            ],
          },
        ],
      },
    ],
  });
}

beforeEach(() => {
  logged = [];
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => NOW,
    monotonic: () => performance.now(),
    sleep,
    log: (message) => logged.push(message),
  };
  writes = new Writes(runtime, new BoardClient(runtime));
  facts.members = 2;
  facts.pairer = "owner@example.com";
  facts.events.length = 0;
  facts.grants.clear();
  facts.planViews.clear();
  facts.tasks.length = 0;
  facts.tasks.push(
    stubTask("pow/cc-app", { id: "CC-5", title: "The menu", state: "Todo", plan_id: "P-1", plan_item: "2", ...spec }),
    stubTask("pow/cc-app", { id: "CC-8", title: "The menu, again", state: "In Review", plan_id: "P-1", plan_item: "2", ...spec }),
    stubTask("pow/cc-app", { id: "CC-7", title: "Unscoped", state: "Todo" }),
    stubTask("pow/cc-app", { id: "CC-2", title: "The core", state: "In Progress", branch: "task/CC-2-the-core", ...spec }),
    stubTask("pow/cc-app", { id: "CC-4", title: "The window", state: "In Review", branch: "task/CC-4-the-window", ...spec }),
    stubTask("pow/cc-app", { id: "CC-3", title: "Paused", state: "Todo", ...spec }),
  );
  // CC-3 passed the gate once, and was paused back to Todo since: its ask stays bound.
  facts.events.push(stubEvent({ task_id: "CC-3", t: "2026-12-26T10:00:00.000Z", type: "gate_passed", actor: "owner@example.com" }));
  planOn({ state: "In Review", current: true });
});

/** A session of `email`, a member of pow, which the stub board holds as auth.verify would have handed it over (CC-37). */
function sessionOf(email = "owner@example.com"): string {
  if (!stub.users.some((user) => user.email === email)) stub.users.push({ email, orgs: { pow: "member" } });
  const token = `s${stub.sessions.length}_${crypto.randomUUID().replaceAll("-", "")}`;
  stub.sessions.push({ token, email, label: "mac", created_at: "2026-12-27T09:00:00.000Z", expires_at: "2027-01-26T09:00:00.000Z", last_seen_at: null });
  return token;
}

/** The writes the stub received since `from`, with their bodies and whether they carried the board's key. */
const sentSince = (from: number) =>
  stub.requests
    .slice(from)
    .filter((sent) => sent.method !== "GET")
    .map((sent) => [sent.method, sent.path, JSON.parse(sent.body ?? "{}")]);
const task = (id: string) => facts.tasks.find((candidate) => candidate.id === id);

describe("CC-74's rows", () => {
  test("follow CC-39's plans in the protocol's list and in the table, before CC-41's rows, each pinned whole with the person's session", () => {
    expect([...ASK_ACTIONS]).toEqual(["task.amend", "task.cancel.person"]);
    const after = WRITE_ACTIONS.indexOf("plan.unlink.person") + 1;
    expect([...WRITE_ACTIONS].slice(after, after + 2)).toEqual([...ASK_ACTIONS]);
    expect(WRITE_ACTIONS[after + 2]).toBe("settings.mode");
    expect(Object.keys(WRITES).slice(after, after + 2)).toEqual(Object.keys(ASK_WRITES));
    expect(ASK_WRITES["task.amend"]({ task: "CC-2", goal: "A menu that shows the board whole." })).toEqual({
      method: "PUT",
      path: "tasks/CC-2",
      body: { goal: "A menu that shows the board whole." },
      credential: "person",
    });
    expect(ASK_WRITES["task.amend"]({ task: "CC-2", acceptance_criteria: ["One."], non_goals: "", goal: "A goal." })).toEqual({
      method: "PUT",
      path: "tasks/CC-2",
      body: { goal: "A goal.", non_goals: "", acceptance_criteria: ["One."] },
      credential: "person",
    });
    expect(ASK_WRITES["task.cancel.person"]({ task: "CC-5", reason: "Covered by CC-8." })).toEqual({
      method: "POST",
      path: "tasks/CC-5/transition",
      body: { to: "Canceled", reason: "Covered by CC-8." },
      credential: "person",
    });
    // The machine key's cancel is CC-40's, as it was.
    expect(WRITES["task.cancel"]({ task: "CC-5", reason: "Covered by CC-8." }).credential).toBe("machine");
  });

  test("take only the ask's fields, at least one, each as task.scope takes it, and a cancel's reason", () => {
    expect(request("task.amend", { task: "CC-2" })).toBeNull();
    expect(request("task.amend", { task: "CC-2/../x", goal: "A goal." })).toBeNull();
    expect(request("task.amend", { task: "CC-2", goal: "  " })).toBeNull();
    expect(request("task.amend", { task: "CC-2", goal: "x".repeat(20_001) })).toBeNull();
    expect(request("task.amend", { task: "CC-2", non_goals: 3 })).toBeNull();
    expect(request("task.amend", { task: "CC-2", acceptance_criteria: ["One.", ""] })).toBeNull();
    expect(request("task.amend", { task: "CC-2", acceptance_criteria: Array.from({ length: 101 }, () => "One.") })).toBeNull();
    // A title, or a zone, is not the ask: an amendment sends none of it.
    expect(request("task.amend", { task: "CC-2", title: "Another title" })).toBeNull();
    expect(request("task.amend", { task: "CC-2", goal: "A goal.", title: "Another title" })?.body).toEqual({ goal: "A goal." });
    expect(request("task.amend", { task: "CC-2", goal: "x".repeat(20_000) })?.body).toEqual({ goal: "x".repeat(20_000) });
    expect(request("task.cancel.person", { task: "CC-5" })).toBeNull();
    expect(request("task.cancel.person", { task: "CC-5", reason: "   " })).toBeNull();
    expect(request("task.cancel.person", { task: "CC-5", reason: "x".repeat(501) })).toBeNull();
    expect(request("task.cancel.person", { task: "CC-5", reason: "  Covered by CC-8.  " })?.body).toEqual({ to: "Canceled", reason: "Covered by CC-8." });
  });
});

describe("the ask after the gate", () => {
  test("from the machine key, as task.scope, is refused in the board's words about the first field, and nothing changes", async () => {
    meant += 3;
    const goal = "A menu that shows the board and its plans.";
    expect(await writes.send(board, "task.scope", { task: "CC-2", goal }, signal())).toEqual({
      status: "refused",
      http: 422,
      message: askMessage("CC-2", ["goal"]),
      failures: [{ field: "goal", message: askMessage("CC-2", ["goal"]) }],
    });
    expect(askMessage("CC-2", ["goal"])).toBe(
      "The goal is what CC-2 was started to do, and its close is judged by it, so an agent does not change it after the gate (D-69). " +
        'If the work turned out different, say so under "Different from the ask" in the hand-in, where the reviewer reads it beside the ask. ' +
        "Only a person amends the ask, through their own signed-in session, not a machine's token.",
    );
    const criteria = ["It shows the board.", "It shows the plans."];
    expect(await writes.send(board, "task.scope", { task: "CC-4", non_goals: "Nothing else.", acceptance_criteria: criteria }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message: askMessage("CC-4", ["non_goals", "acceptance_criteria"]),
      failures: [{ field: "non_goals" }],
    });
    expect(askMessage("CC-4", ["non_goals", "acceptance_criteria"])).toStartWith(
      "The non-goals and the acceptance criteria are what CC-4 was started to do, and its close is judged by them, so an agent does not change them after the gate",
    );
    // Paused back to Todo after its start, CC-3's ask is still bound.
    expect(await writes.send(board, "task.scope", { task: "CC-3", goal }, signal())).toMatchObject({ status: "refused", http: 422 });
    expect(task("CC-2")?.goal).toBe(spec.goal);
    expect(task("CC-4")?.acceptance_criteria).toEqual(spec.acceptance_criteria);
    expect(facts.events.filter((event) => event.type === "ask_amended")).toEqual([]);
  });

  test("is not sent while this core holds no person's session, and never with the machine key", async () => {
    const from = stub.requests.length;
    expect(await writes.send(board, "task.amend", { task: "CC-2", goal: "A menu that shows the board and its plans." }, signal())).toEqual({
      status: "failed",
      sent: false,
      message: `This Mac is not signed in at ${host}, so nothing was sent.`,
    });
    expect(stub.requests.length).toBe(from);
  });

  test("as the person, changes only the fields sent, once, and the board records the text each replaced in their name", async () => {
    const person = sessionOf("reviewer@example.com");
    const from = stub.requests.length;
    meant++;
    const goal = "A menu that shows the board and its plans.";
    expect(await writes.send(board, "task.amend", { task: "CC-2", goal }, signal(), person)).toEqual({ status: "done", task: "CC-2" });
    expect(sentSince(from)).toEqual([["PUT", "/v1/pow/cc-app/tasks/CC-2", { goal }]]);
    expect(task("CC-2")).toMatchObject({ goal, non_goals: spec.non_goals, acceptance_criteria: spec.acceptance_criteria, state: "In Progress" });
    expect(facts.events.at(-1)).toMatchObject({
      task_id: "CC-2",
      type: "ask_amended",
      actor: "reviewer@example.com",
      reason: 'Ask amended — the goal was "A menu that shows the board."',
    });
    expect(logged.at(-1)).toMatch(/^write pow\/cc-app: task\.amend, done, \d+ ms$/);
    expect(logged.join("\n")).not.toContain(person);
  });

  test("In Review too, the non-goals and the criteria, each on the record", async () => {
    const person = sessionOf();
    meant++;
    const criteria = ["It shows the board.", "It shows the plans."];
    expect(await writes.send(board, "task.amend", { task: "CC-4", non_goals: "", acceptance_criteria: criteria }, signal(), person)).toEqual({
      status: "done",
      task: "CC-4",
    });
    expect(task("CC-4")).toMatchObject({ non_goals: "", acceptance_criteria: criteria, state: "In Review" });
    expect(facts.events.at(-1)?.reason).toBe(
      'Ask amended — the non-goals were "It does not write to the board."; ' +
        'the acceptance criteria were 1. "It shows the board." 2. "It reads nothing it does not show."',
    );
  });

  test("of a task the board has not, or with a session it no longer takes, is refused in its words, and the session is forgotten", async () => {
    meant += 2;
    const person = sessionOf();
    expect(await writes.send(board, "task.amend", { task: "CC-404", goal: "A goal." }, signal(), person)).toEqual({
      status: "refused",
      http: 404,
      message: "no such task",
    });
    const forgotten: string[] = [];
    stub.sessions.splice(stub.sessions.findIndex((session) => session.token === person), 1);
    expect(await writes.send(board, "task.amend", { task: "CC-2", goal: "A goal." }, signal(), person, (session) => forgotten.push(session))).toMatchObject({
      status: "refused",
      http: 401,
    });
    expect(forgotten).toEqual([person]);
    expect(task("CC-2")?.goal).toBe(spec.goal);
  });
});

describe("a cancel the board takes only from a person", () => {
  test("with the machine key is refused with 403 about the plan, in the board's words, and nothing changes", async () => {
    const from = stub.requests.length;
    meant++;
    const words =
      'P-1#2 ("The menu") is not proved, and without CC-5 it would stand on CC-8 alone. ' +
      "Taking CC-5 off the item or canceling it says that work satisfies the item as it reads now: a person decides that, not an agent.";
    expect(provedWithout(facts, task("CC-5")!)).toBe(words);
    expect(await writes.send(board, "task.cancel", { task: "CC-5", reason: "Covered by CC-8." }, signal())).toEqual({
      status: "refused",
      http: 403,
      message: words,
      failures: [{ field: "plan", message: words }],
    });
    expect(sentSince(from)).toEqual([["POST", "/v1/pow/cc-app/tasks/CC-5/transition", { to: "Canceled", reason: "Covered by CC-8." }]]);
    expect(task("CC-5")?.state).toBe("Todo");
    expect(facts.events.filter((event) => event.type === "canceled")).toEqual([]);
  });

  test("as the person, on a confirmation of its own, is the one cancel the board sees then, in their name", async () => {
    const person = sessionOf("reviewer@example.com");
    const from = stub.requests.length;
    meant++;
    expect(await writes.send(board, "task.cancel.person", { task: "CC-5", reason: "Covered by CC-8." }, signal(), person)).toEqual({
      status: "done",
      task: "CC-5",
    });
    expect(sentSince(from)).toEqual([["POST", "/v1/pow/cc-app/tasks/CC-5/transition", { to: "Canceled", reason: "Covered by CC-8." }]]);
    expect(task("CC-5")?.state).toBe("Canceled");
    expect(facts.events.at(-1)).toMatchObject({ task_id: "CC-5", type: "canceled", actor: "reviewer@example.com", reason: "Todo → Canceled — Covered by CC-8." });
  });

  test("as the person is not sent while this core holds no session", async () => {
    const from = stub.requests.length;
    expect(await writes.send(board, "task.cancel.person", { task: "CC-5", reason: "Covered by CC-8." }, signal())).toEqual({
      status: "failed",
      sent: false,
      message: `This Mac is not signed in at ${host}, so nothing was sent.`,
    });
    expect(stub.requests.length).toBe(from);
    expect(task("CC-5")?.state).toBe("Todo");
  });

  test("goes with the machine key when the rest of the item would not stand for it, or the task is on no plan", async () => {
    meant += 2;
    // CC-8 is still at work: without CC-5 the item would stand on nothing finished, so the key may cancel it.
    planOn({ state: "In Progress", current: true });
    task("CC-8")!.state = "In Progress";
    expect(provedWithout(facts, task("CC-5")!)).toBeNull();
    expect(await writes.send(board, "task.cancel", { task: "CC-5", reason: "Not wanted." }, signal())).toEqual({ status: "done", task: "CC-5" });
    expect(facts.events.at(-1)).toMatchObject({ type: "canceled", actor: "owner@example.com" });
    expect(await writes.send(board, "task.cancel", { task: "CC-7", reason: "Not wanted." }, signal())).toEqual({ status: "done", task: "CC-7" });
  });

  test("the rest of the item stands only on work that answers the item as it reads now", () => {
    planOn({ state: "In Review", current: false });
    expect(provedWithout(facts, task("CC-5")!)).toBeNull();
  });
});

describe("task.scope's title and expected files", () => {
  test("go as the board keeps them, before the gate, with the machine key", async () => {
    const from = stub.requests.length;
    meant++;
    const files = ["app/Sources/CCStudioModel/Tasks/**", "core/src/board/ask-writes.ts"];
    expect(await writes.send(board, "task.scope", { task: "CC-7", title: "The menu's spec", expected_files: files }, signal())).toEqual({
      status: "done",
      task: "CC-7",
    });
    expect(sentSince(from)).toEqual([["PUT", "/v1/pow/cc-app/tasks/CC-7", { title: "The menu's spec", expected_files: files }]]);
    expect(task("CC-7")).toMatchObject({ title: "The menu's spec", expected_files: files });
  });

  test("the stub keeps expected files as the board's normalizeExpectedFiles does", () => {
    expect(expectedFiles(["./a/b.ts", "/c/**", "../d", "a/b.ts", " ", 3, "  e  "])).toEqual(["a/b.ts", "c/**", "e"]);
    expect(expectedFiles(Array.from({ length: 250 }, (_, i) => `f${i}`))).toHaveLength(200);
    expect(expectedFiles("a")).toBeUndefined();
  });
});

describe("after every test above", () => {
  test("the only writes the stub received are the ones meant, each once, under the board's tasks", () => {
    const sent = stub.requests.filter((one) => one.method !== "GET");
    expect(sent.length).toBe(meant);
    for (const one of stub.requests) expect(one.path.startsWith("/v1/pow/cc-app/")).toBe(true);
    for (const one of sent) {
      expect(/^\/v1\/pow\/cc-app\/tasks\/CC-[0-9]+(\/transition)?$/.test(one.path)).toBe(true);
      expect(JSON.parse(one.body ?? "{}").actor).toBeUndefined();
    }
  });
});
