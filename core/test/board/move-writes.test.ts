// The moves of a task (CC-40): their rows of the action table, each sent once with the
// board's machine key and never again, and what the board answers, against the stub board as
// the gate answers: the move done, with the branch and the grant it holds, or refused in the
// gate's own words, an illegal move included. And a reviewer's check and close, with the
// session of the person signed in (CC-37), through the closing gate and its override.

import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { BoardClient, type BoardCredential } from "../../src/board/client.ts";
import { MOVE_WRITES } from "../../src/board/move-writes.ts";
import { taskPageFrom } from "../../src/board/page-view.ts";
import { WRITES, Writes } from "../../src/board/writes.ts";
import { MOVE_ACTIONS } from "../../src/protocol/messages.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { notSoloFor } from "../stub-board-moves.ts";
import { startStubBoard, stubEvent, stubGrant, stubPr, stubTask } from "../stub-board.ts";

const KEY = "ccm_stubmoves0123456789abcdef0";
const NOW = Date.parse("2026-12-25T10:00:00.000Z");
const stub = startStubBoard({ "pow/cc-app": KEY }, { now: () => NOW });
afterAll(() => stub.stop());
const board: BoardCredential = { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY };
const facts = stub.facts();
const signal = () => new AbortController().signal;
/** When a grant the stub issues at NOW ends: the gate's eight hours. */
const EIGHT_HOURS = "2026-12-25T18:00:00.000Z";

let logged: string[];
let client: BoardClient;
let writes: Writes;
/** The moves these tests meant to send, each once: the last test counts them against what the stub received. */
let meant = 0;

const spec = {
  goal: "A menu that shows the board.",
  non_goals: "It does not write to the board.",
  acceptance_criteria: ["It shows the board.", "It reads nothing it does not show."],
};

beforeEach(() => {
  logged = [];
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => NOW,
    monotonic: () => performance.now(),
    sleep,
    log: (message) => logged.push(message),
  };
  client = new BoardClient(runtime);
  writes = new Writes(runtime, client);
  facts.members = 1;
  facts.pairer = "owner@example.com";
  facts.events.length = 0;
  facts.notes.length = 0;
  facts.checks.length = 0;
  facts.prs.length = 0;
  facts.files.length = 0;
  facts.audits.length = 0;
  facts.grants.clear();
  facts.tasks.length = 0;
  facts.tasks.push(
    stubTask("pow/cc-app", { id: "CC-5", title: "The menu", state: "Todo", ...spec }),
    stubTask("pow/cc-app", { id: "CC-6", title: "Señales en el menú", state: "Todo", mode: "spike", ...spec }),
    stubTask("pow/cc-app", { id: "CC-7", title: "Unscoped", state: "Todo" }),
    stubTask("pow/cc-app", { id: "CC-2", title: "The core", state: "In Progress", branch: "task/CC-2-the-core", ...spec }),
    stubTask("pow/cc-app", { id: "CC-4", title: "The window", state: "In Review", branch: "task/CC-4-the-window", ...spec }),
    stubTask("pow/cc-app", { id: "CC-1", title: "The zones", state: "Done", ...spec }),
  );
  facts.grants.set("CC-2", stubGrant("pow/cc-app", { task_id: "CC-2", branch: "task/CC-2-the-core", expires: "2026-12-25T12:00:00.000Z" }));
});

/** A session of `email` the stub board holds, as auth.verify would have handed it over (CC-37). */
function sessionOf(email = "owner@example.com"): string {
  const token = `s${stub.sessions.length}_${crypto.randomUUID().replaceAll("-", "")}`;
  stub.sessions.push({ token, email, label: "mac", created_at: "2026-12-25T09:00:00.000Z", expires_at: "2027-01-24T09:00:00.000Z", last_seen_at: null });
  return token;
}

/** CC-4 handed in with two files, one of which the hook saw an agent's tool change, and its pull request merged. */
function handedIn(merge: "MERGED" | "OPEN" = "MERGED") {
  facts.prs.push(stubPr({ task_id: "CC-4", number: 4, title: "CC-4: The window", state: merge, verified: merge === "MERGED" }));
  for (const path of ["app/Sources/Window.swift", "app/Sources/Studio.swift"]) {
    facts.files.push({ task_id: "CC-4", path, status: "A", source: "git", recorded_at: "2026-12-25T08:00:00.000Z" });
  }
  facts.events.push(stubEvent({ task_id: "CC-4", t: "2026-12-25T07:00:00.000Z", type: "mutation", tool: "Edit", path: "app/Sources/Window.swift" }));
}

/** The writes the stub received since `from`, with their bodies. */
const sentSince = (from: number) =>
  stub.requests
    .slice(from)
    .filter((request) => request.method !== "GET")
    .map((request) => [request.method, request.path, JSON.parse(request.body ?? "{}")]);
const task = (id: string) => facts.tasks.find((candidate) => candidate.id === id);

describe("the moves' rows", () => {
  test("are the listed actions, after CC-37's row in the action table, each one request under the board", () => {
    expect([...MOVE_ACTIONS]).toEqual([
      "task.start",
      "task.pause",
      "task.cancel",
      "task.hand_in",
      "task.renew",
      "task.send_back",
      "task.check",
      "task.close",
    ]);
    expect(Object.keys(MOVE_WRITES)).toEqual([...MOVE_ACTIONS]);
    // CC-39's writes of plans follow them, pinned in plan-writes.test.ts; then CC-41's rows,
    // which admin-writes.test.ts pins.
    const after = Object.keys(WRITES).indexOf("access.decide.person") + 1;
    expect(Object.keys(WRITES).slice(after, after + MOVE_ACTIONS.length)).toEqual([...MOVE_ACTIONS]);
    // Pinned whole: a request changed, or one added, fails here.
    expect(MOVE_WRITES["task.start"]({ task: "CC-5" })).toEqual({ method: "POST", path: "tasks/CC-5/transition", body: { to: "In Progress" }, credential: "machine" });
    expect(MOVE_WRITES["task.start"]({ task: "CC-5", branch: "task/CC-5-menu", checkout: "/Users/me/cc-app" })).toEqual({
      method: "POST",
      path: "tasks/CC-5/transition",
      body: { to: "In Progress", branch: "task/CC-5-menu", holder_path: "/Users/me/cc-app" },
      credential: "machine",
    });
    expect(MOVE_WRITES["task.pause"]({ task: "CC-2", reason: "Waiting on the design." })).toEqual({
      method: "POST",
      path: "tasks/CC-2/transition",
      body: { to: "Todo", reason: "Waiting on the design." },
      credential: "machine",
    });
    expect(MOVE_WRITES["task.cancel"]({ task: "CC-2", reason: "Not needed." })).toEqual({
      method: "POST",
      path: "tasks/CC-2/transition",
      body: { to: "Canceled", reason: "Not needed." },
      credential: "machine",
    });
    expect(MOVE_WRITES["task.hand_in"]({ task: "CC-2", note: "## Done\n- It." })).toEqual({
      method: "POST",
      path: "tasks/CC-2/transition",
      body: { to: "In Review", note: "## Done\n- It." },
      credential: "machine",
    });
    expect(MOVE_WRITES["task.renew"]({ task: "CC-2" })).toEqual({ method: "POST", path: "tasks/CC-2/grant/renew", body: {}, credential: "machine" });
    expect(MOVE_WRITES["task.send_back"]({ task: "CC-4", reason: "The banner does not dismiss." })).toEqual({
      method: "POST",
      path: "tasks/CC-4/transition",
      body: { to: "In Progress", reason: "The banner does not dismiss." },
      credential: "machine",
    });
    // A reviewer's two carry the person's session, never the machine key.
    expect(MOVE_WRITES["task.check"]({ task: "CC-4", criterion: 2, checked: true })).toEqual({
      method: "PUT",
      path: "tasks/CC-4/criteria/2",
      body: { checked: true },
      credential: "person",
    });
    expect(MOVE_WRITES["task.close"]({ task: "CC-4", evidence: ["https://example.com/capture"] })).toEqual({
      method: "POST",
      path: "tasks/CC-4/close",
      body: { evidence: ["https://example.com/capture"] },
      credential: "person",
    });
    expect(MOVE_WRITES["task.close"]({ task: "CC-4", evidence: [], override: "The files were moved by a rename script." })).toEqual({
      method: "POST",
      path: "tasks/CC-4/close",
      body: { evidence: [], override: { reason: "The files were moved by a rename script." } },
      credential: "person",
    });
    // The other six carry the board's machine key, as CC-29's and CC-38's rows do.
    for (const action of MOVE_ACTIONS.slice(0, 6)) expect(MOVE_WRITES[action]({ task: "CC-2", reason: "r", note: "n" } as never).credential).toBe("machine");
  });

  test("fields that are not a move's are not sent: nothing reaches the board", async () => {
    const from = stub.requests.length;
    for (const [action, fields] of [
      ["task.start", { task: "../mcp" }],
      ["task.start", { task: "CC-5/../../x" }],
      ["task.start", { task: "CC-5", branch: "two words" }],
      ["task.start", { task: "CC-5", branch: "" }],
      ["task.start", { task: "CC-5", branch: `task/${"x".repeat(200)}` }],
      ["task.start", { task: "CC-5", checkout: "relative/path" }],
      ["task.start", { task: "CC-5", checkout: "/tmp/a\nb" }],
      ["task.pause", { task: "CC-2" }],
      ["task.pause", { task: "CC-2", reason: "   " }],
      ["task.cancel", { task: "CC-2", reason: "x".repeat(501) }],
      ["task.hand_in", { task: "CC-2" }],
      ["task.hand_in", { task: "CC-2", note: "\n" }],
      ["task.send_back", { task: "CC-4", reason: 7 }],
      ["task.renew", { task: 2 }],
      ["task.renew", null],
      ["task.check", { task: "CC-4", criterion: 0, checked: true }],
      ["task.check", { task: "CC-4", criterion: 41, checked: true }],
      ["task.check", { task: "CC-4", criterion: 1.5, checked: true }],
      ["task.check", { task: "CC-4", criterion: 1 }],
      ["task.close", { task: "CC-4" }],
      ["task.close", { task: "CC-4", evidence: ["file:///etc/passwd"] }],
      ["task.close", { task: "CC-4", evidence: ["https://a b"] }],
      ["task.close", { task: "CC-4", evidence: Array.from({ length: 21 }, (_, i) => `https://example.com/${i}`) }],
      ["task.close", { task: "CC-4", evidence: [], override: " " }],
    ] as const) {
      // The test sends what the types refuse.
      await expect(writes.send(board, action as never, fields, signal())).rejects.toThrow();
    }
    expect(stub.requests.length).toBe(from);
  });
});

describe("start", () => {
  test("moves a task in Todo to In Progress once, on the branch the gate derives, and answers the branch and the grant", async () => {
    const from = stub.requests.length;
    meant++;
    expect(await writes.send(board, "task.start", { task: "CC-5" }, signal())).toEqual({
      status: "done",
      task: "CC-5",
      branch: "task/CC-5-the-menu",
      expires: EIGHT_HOURS,
      recorded_by: "owner@example.com",
    });
    expect(sentSince(from)).toEqual([["POST", "/v1/pow/cc-app/tasks/CC-5/transition", { to: "In Progress" }]]);
    expect(task("CC-5")).toMatchObject({ state: "In Progress", branch: "task/CC-5-the-menu" });
    expect(facts.grants.get("CC-5")).toMatchObject({ branch: "task/CC-5-the-menu", issued_by: "owner@example.com" });
    expect(facts.grants.get("CC-5")?.holder).toBeUndefined();
    expect(logged.at(-1)).toMatch(/^write pow\/cc-app: task\.start, done, \d+ ms$/);
    expect(logged.join("\n")).not.toContain(KEY);
  });

  test("names the branch the session will use, and the folder it works in, which the grant holds", async () => {
    const from = stub.requests.length;
    meant += 2;
    expect(await writes.send(board, "task.start", { task: "CC-5", branch: "task/CC-5-menu", checkout: "/Users/owner/cc app" }, signal())).toMatchObject(
      { status: "done", task: "CC-5", branch: "task/CC-5-menu" },
    );
    expect(facts.grants.get("CC-5")?.holder).toEqual({ path: "/Users/owner/cc app", branch: "task/CC-5-menu" });
    // A spike's branch, from a title with accents.
    expect(await writes.send(board, "task.start", { task: "CC-6" }, signal())).toMatchObject({ branch: "spike/CC-6-senales-en-el-menu" });
    expect(sentSince(from)).toEqual([
      ["POST", "/v1/pow/cc-app/tasks/CC-5/transition", { to: "In Progress", branch: "task/CC-5-menu", holder_path: "/Users/owner/cc app" }],
      ["POST", "/v1/pow/cc-app/tasks/CC-6/transition", { to: "In Progress" }],
    ]);
  });

  test("refused by the gate is its words, every failure joined, and the task stays where it was", async () => {
    meant += 3;
    expect(await writes.send(board, "task.start", { task: "CC-7" }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message:
        "Say what this should do. One sentence is enough. " +
        "Say what this must NOT do. This is the field that prevents most accidents — name the tempting adjacent change that is out of scope. " +
        "Say how anyone would know this worked. It becomes the checklist at review.",
    });
    expect(await writes.send(board, "task.start", { task: "CC-5", branch: "task/CC-9-other" }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message:
        'The branch "task/CC-9-other" names CC-9, and this transition is for CC-5. ' +
        "Every layer resolves the task from the branch, so a grant minted here would bind the wrong one. " +
        "Pass the branch that names this task — or none, and the gate derives it.",
    });
    expect(await writes.send(board, "task.start", { task: "CC-5", branch: "task/CC-5..menu" }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message:
        '"task/CC-5..menu" is not a branch name git would accept (no spaces, control characters, ' +
        '~ ^ : ? * [ \\, "..", "@{" or ".lock" parts). Pass the branch the work is on — or none, and the gate derives it.',
    });
    expect(task("CC-5")?.state).toBe("Todo");
    expect(task("CC-7")?.state).toBe("Todo");
    expect(facts.grants.has("CC-5")).toBe(false);
  });

  test("refused, it carries the gate's words field by field too, as CC-38's writes do", async () => {
    meant++;
    const refused = await writes.send(board, "task.start", { task: "CC-7" }, signal());
    expect(refused.status === "refused" && refused.failures).toEqual([
      { field: "goal", message: "Say what this should do. One sentence is enough." },
      {
        field: "non_goals",
        message: "Say what this must NOT do. This is the field that prevents most accidents — name the tempting adjacent change that is out of scope.",
      },
      { field: "acceptance_criteria", message: "Say how anyone would know this worked. It becomes the checklist at review." },
    ]);
  });
});

describe("an illegal move", () => {
  test("is the gate's sentence, word for word, and nothing moves", async () => {
    meant += 4;
    expect(await writes.send(board, "task.pause", { task: "CC-5", reason: "Waiting." }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message: 'A task in "Todo" can only move to In Progress or Canceled — not Todo.',
    });
    expect(await writes.send(board, "task.hand_in", { task: "CC-4", note: "Again." }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message: 'A task in "In Review" can only move to Done or In Progress — not In Review.',
    });
    expect(await writes.send(board, "task.cancel", { task: "CC-1", reason: "Done twice." }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message: '"Done" is final. Nothing moves out of it.',
    });
    expect(await writes.send(board, "task.send_back", { task: "CC-9", reason: "No such task." }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message: "No task CC-9.",
    });
    expect(facts.tasks.map((candidate) => candidate.state)).toEqual(["Todo", "Todo", "Todo", "In Progress", "In Review", "Done"]);
    expect(logged.at(-1)).toMatch(/^write pow\/cc-app: task\.send_back, refused \(422\), \d+ ms$/);
  });
});

describe("pause, cancel and hand in", () => {
  test("pause moves work In Progress back to Todo with its reason, and the grant goes back", async () => {
    const from = stub.requests.length;
    meant++;
    expect(await writes.send(board, "task.pause", { task: "CC-2", reason: "  Waiting on the design.  " }, signal())).toEqual({
      status: "done",
      task: "CC-2",
    });
    expect(sentSince(from)).toEqual([["POST", "/v1/pow/cc-app/tasks/CC-2/transition", { to: "Todo", reason: "Waiting on the design." }]]);
    expect(task("CC-2")?.state).toBe("Todo");
    expect(facts.grants.has("CC-2")).toBe(false);
    expect(facts.events.at(-1)).toMatchObject({
      type: "transition",
      actor: "owner@example.com",
      reason: "In Progress → Todo — Waiting on the design. — work left on task/CC-2-the-core, grant revoked",
    });
  });

  test("cancel drops a task with its reason", async () => {
    meant++;
    expect(await writes.send(board, "task.cancel", { task: "CC-5", reason: "Marketing pulled the campaign." }, signal())).toEqual({
      status: "done",
      task: "CC-5",
    });
    expect(task("CC-5")?.state).toBe("Canceled");
    expect(facts.events.at(-1)).toMatchObject({ type: "canceled", reason: "Todo → Canceled — Marketing pulled the campaign." });
  });

  test("hand in moves work to In Review with its note, which the board keeps", async () => {
    const from = stub.requests.length;
    meant++;
    const note = "## Done\n- The menu.\n\n## Verification\n- bun test\n\n## Criteria\n- 1: met";
    expect(await writes.send(board, "task.hand_in", { task: "CC-2", note }, signal())).toEqual({
      status: "done",
      task: "CC-2",
      note_kept: true,
    });
    expect(sentSince(from)).toEqual([["POST", "/v1/pow/cc-app/tasks/CC-2/transition", { to: "In Review", note }]]);
    expect(task("CC-2")?.state).toBe("In Review");
    expect(facts.notes.at(-1)).toMatchObject({ task_id: "CC-2", body: note, author: "owner@example.com" });
  });
});

describe("renew", () => {
  test("gives the grant its time again on a board with one member, and answers when it ends now", async () => {
    const from = stub.requests.length;
    meant++;
    expect(await writes.send(board, "task.renew", { task: "CC-2" }, signal())).toEqual({
      status: "done",
      task: "CC-2",
      branch: "task/CC-2-the-core",
      expires: EIGHT_HOURS,
    });
    expect(sentSince(from)).toEqual([["POST", "/v1/pow/cc-app/tasks/CC-2/grant/renew", {}]]);
    expect(facts.grants.get("CC-2")?.expires).toBe(EIGHT_HOURS);
  });

  test("on a team board, or of work that is not running, is the board's refusal word for word", async () => {
    meant += 2;
    facts.members = 2;
    expect(await writes.send(board, "task.renew", { task: "CC-2" }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message: notSoloFor(2, "renewing a grant in place"),
    });
    facts.members = 1;
    expect(await writes.send(board, "task.renew", { task: "CC-5" }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message:
        'CC-5 is in "Todo", and only work that is running holds a grant to renew. ' +
        "Every way out of In Progress hands the grant back, so there is nothing here to extend — " +
        "start it again with `cycle start CC-5`, which re-runs the whole gate.",
    });
    expect(facts.grants.get("CC-2")?.expires).toBe("2026-12-25T12:00:00.000Z");
  });
});

describe("send back", () => {
  test("moves work In Review back to In Progress with what has to change, through the gate again", async () => {
    const from = stub.requests.length;
    meant++;
    expect(await writes.send(board, "task.send_back", { task: "CC-4", reason: "The banner does not dismiss on mobile." }, signal())).toEqual({
      status: "done",
      task: "CC-4",
      branch: "task/CC-4-the-window",
      expires: EIGHT_HOURS,
      recorded_by: "owner@example.com",
    });
    expect(sentSince(from)).toEqual([
      ["POST", "/v1/pow/cc-app/tasks/CC-4/transition", { to: "In Progress", reason: "The banner does not dismiss on mobile." }],
    ]);
    expect(facts.events.at(-1)?.reason).toBe(
      `In Review → In Progress — sent back: The banner does not dismiss on mobile. — grant issued for task/CC-4-the-window, expires ${EIGHT_HOURS}`,
    );
  });

  test("with a reason that quotes the grant line is refused in the gate's words", async () => {
    meant++;
    expect(await writes.send(board, "task.send_back", { task: "CC-4", reason: "See grant issued for main." }, signal())).toMatchObject({
      status: "refused",
      http: 422,
      message:
        'A send-back reason may not quote the grant line ("grant sha256=" or "grant issued for"). It is recorded on the same line ' +
        "as the grant this re-issues, and the enforcing gate reads the first one it finds. Say what has to change in other words.",
    });
    expect(task("CC-4")?.state).toBe("In Review");
  });
});

describe("a reviewer's check and close", () => {
  test("are not sent while this core holds no person's session, and never with the machine key", async () => {
    const from = stub.requests.length;
    const host = new URL(stub.base).host;
    for (const [action, fields] of [
      ["task.check", { task: "CC-4", criterion: 1, checked: true }],
      ["task.close", { task: "CC-4", evidence: ["https://example.com/capture"], override: "The files were moved by a rename script." }],
    ] as const) {
      expect(await writes.send(board, action, fields, signal())).toEqual({
        status: "failed",
        sent: false,
        message: `This Mac is not signed in at ${host}, so nothing was sent.`,
      });
    }
    expect(stub.requests.length).toBe(from);
    expect(task("CC-4")?.state).toBe("In Review");
    // The board would refuse the machine key both, in its words.
    meant += 2;
    for (const [method, path, words] of [
      ["PUT", "tasks/CC-4/criteria/1", "Checking a criterion is a reviewer’s act — sign in to do it."],
      ["POST", "tasks/CC-4/close", "Closing is a reviewer’s act — sign in to do it."],
    ] as const) {
      const answer = await stub.handle(
        new Request(`${stub.base}/v1/pow/cc-app/${path}`, { method, headers: { authorization: `Bearer ${KEY}` }, body: "{}" }),
      );
      expect([answer.status, await answer.json()]).toEqual([403, { error: words }]);
    }
  });

  test("with the person's session, a check checks the criterion at its place in their name, and checks it no more", async () => {
    const person = sessionOf();
    meant += 3;
    expect(await writes.send(board, "task.check", { task: "CC-4", criterion: 2, checked: true }, signal(), person)).toEqual({
      status: "done",
      task: "CC-4",
    });
    expect(facts.checks).toEqual([{ task_id: "CC-4", idx: 1, checked_by: "owner@example.com", checked_at: "2026-12-25T10:00:00.000Z", text_hash: null }]);
    expect(await writes.send(board, "task.check", { task: "CC-4", criterion: 2, checked: false }, signal(), person)).toEqual({
      status: "done",
      task: "CC-4",
    });
    expect(facts.checks).toEqual([]);
    // A place the task does not have is the board's words.
    expect(await writes.send(board, "task.check", { task: "CC-4", criterion: 3, checked: true }, signal(), person)).toEqual({
      status: "refused",
      http: 404,
      message: "criterion 3 does not exist on CC-4 (it has 2)",
    });
    expect(logged.join("\n")).not.toContain(person);
  });

  test("a close the closing gate refuses comes back field by field; again with an override, it closes, signed by the person", async () => {
    const person = sessionOf();
    const evidence = ["https://example.com/capture"];
    // A pull request still open.
    handedIn("OPEN");
    meant++;
    expect(await writes.send(board, "task.close", { task: "CC-4", evidence }, signal(), person)).toEqual({
      status: "refused",
      http: 422,
      message: "#4 is still open. Merge before closing.",
      failures: [{ field: "prs", message: "#4 is still open. Merge before closing." }],
    });
    facts.prs.length = 0;
    facts.files.length = 0;
    facts.events.length = 0;
    handedIn();
    // A file the hook did not see change, while it saw another: the events check, which an override is for.
    const events = "1 changed file(s) have no mutation event, but 1 other(s) do: app/Sources/Studio.swift. The hook was running and these files avoided it.";
    meant++;
    expect(await writes.send(board, "task.close", { task: "CC-4", evidence }, signal(), person)).toEqual({
      status: "refused",
      http: 422,
      message: events,
      failures: [{ field: "events", message: events }],
    });
    expect(task("CC-4")?.state).toBe("In Review");
    // An override says why in at least four words: the board's 400 otherwise.
    meant++;
    expect(await writes.send(board, "task.close", { task: "CC-4", evidence, override: "A rename." }, signal(), person)).toMatchObject({
      status: "refused",
      http: 400,
      message: '"override.reason" is required: at least four words a reader of the record can weigh',
    });
    meant++;
    const reason = "The file was moved by a rename script, by hand.";
    expect(await writes.send(board, "task.close", { task: "CC-4", evidence, override: reason }, signal(), person)).toEqual({
      status: "done",
      task: "CC-4",
    });
    expect(task("CC-4")?.state).toBe("Done");
    expect(facts.events.filter((event) => event.type === "close").map((event) => [event.actor, event.reason])).toEqual([
      ["owner@example.com", `warning — ${events} Overridden by owner@example.com: ${reason}`],
      ["owner@example.com", `override — ${reason}`],
      ["owner@example.com", "In Review → Done"],
    ]);
    expect(sentSince(0).filter(([, path]) => path.endsWith("/close")).at(-1)).toEqual([
      "POST",
      "/v1/pow/cc-app/tasks/CC-4/close",
      { evidence, override: { reason } },
    ]);
  });

  test("a session the board no longer takes is refused 401, and the core is told to forget it", async () => {
    const person = sessionOf();
    stub.endSessions("owner@example.com");
    const forgotten: string[] = [];
    meant++;
    expect(await writes.send(board, "task.check", { task: "CC-4", criterion: 1, checked: true }, signal(), person, (session) => forgotten.push(session))).toMatchObject({
      status: "refused",
      http: 401,
    });
    expect(forgotten).toEqual([person]);
    expect(facts.checks).toEqual([]);
  });
});

describe("sent once", () => {
  test("a 5xx is failed and sent: the board may have moved it, and it is never sent again", async () => {
    const from = stub.requests.length;
    meant++;
    stub.next("/v1/pow/cc-app/tasks/CC-5/transition", { status: 503, text: "<!doctype html>", noProtocolHeader: true });
    const outcome = await writes.send(board, "task.start", { task: "CC-5" }, signal());
    expect(outcome).toMatchObject({ status: "failed", sent: true });
    expect(outcome.status === "failed" && outcome.message).toContain("The board may have done it");
    expect(sentSince(from)).toHaveLength(1);
  });

  test("a 403 a person's rule gives, such as a cancel that would leave a plan's item proved, is its words", async () => {
    meant++;
    const words =
      'P-1#2 ("The menu") is not proved, and without CC-5 it would stand on CC-8 alone. ' +
      "Taking CC-5 off the item or canceling it says that work satisfies the item as it reads now: a person decides that, not an agent.";
    stub.next("/v1/pow/cc-app/tasks/CC-5/transition", { status: 403, body: { ok: false, failures: [{ field: "plan", message: words }] } });
    expect(await writes.send(board, "task.cancel", { task: "CC-5", reason: "Covered by CC-8." }, signal())).toMatchObject({
      status: "refused",
      http: 403,
      message: words,
    });
  });
});

describe("a criterion's place, which a check names", () => {
  test("the task page says it only where a blank criterion before it left the list", () => {
    const task = { id: "CC-3", title: "T", state: "In Review", acceptance_criteria: ["One.", "", "Three.", "Four."] };
    const dossier = { checks: [{ idx: 2, checked_by: "owner@example.com", checked_at: "2026-12-25T09:00:00.000Z" }] };
    const page = taskPageFrom("CC-3", { task: { task }, dossier, files: { files: [] }, events: { events: [] } }, null);
    expect(page?.criteria.rows.map((row) => [row.text, row.n, row.checked_by])).toEqual([
      ["One.", undefined, undefined],
      ["Three.", 3, "owner@example.com"],
      ["Four.", 4, undefined],
    ]);
  });
});

describe("after every test above", () => {
  test("the only writes the stub received are the moves' requests, each once for each move sent", () => {
    const sent = stub.requests.filter((request) => request.method !== "GET");
    expect(sent.length).toBe(meant);
    for (const request of sent) {
      expect(request.path).toMatch(/^\/v1\/pow\/cc-app\/tasks\/CC-[0-9]+\/(transition|grant\/renew|criteria\/[0-9]+|close)$/);
      expect(request.method).toBe(request.path.includes("/criteria/") ? "PUT" : "POST");
      const body = JSON.parse(request.body ?? "");
      expect(["to", "reason", "note", "branch", "holder_path", "checked", "evidence", "override"]).toEqual(expect.arrayContaining(Object.keys(body)));
      expect(body.actor).toBeUndefined();
    }
  });
});
