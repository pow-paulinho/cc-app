// The writes of plans (CC-39): each a row of the one table, typed, sent once and never again,
// naming the credential it carries; a change previewed first, which the board writes nothing
// for; a plan's body whole for a person to change; and the board's words passed on whole.

import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { BoardClient, type BoardCredential } from "../../src/board/client.ts";
import { PLAN_WRITES, PREVIEWS, planBodyOf, previewOf } from "../../src/board/plan-writes.ts";
import { WRITES, Writes } from "../../src/board/writes.ts";
import { PLAN_LIMITS, PREVIEW_ROWS, WRITE_ACTIONS } from "../../src/protocol/messages.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { startStubBoard, stubPlan, stubTask } from "../stub-board.ts";
import { PERSON_ONLY, textHash } from "../stub-plans.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_stubplans0123456789abcdef";
const stub = startStubBoard({ [BOARD]: KEY });
afterAll(() => stub.stop());
const board: BoardCredential = { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY };
const facts = stub.facts();
const signal = () => new AbortController().signal;
const PREFIX = "/v1/pow/cc-app/";

function testRuntime() {
  let now = Date.parse("2026-12-25T10:00:00Z");
  const logged: string[] = [];
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => now,
    monotonic: () => now,
    sleep,
    log: (message) => logged.push(message),
  };
  return { runtime, logged, advance: (ms: number) => (now += ms) };
}

let clock: ReturnType<typeof testRuntime>;
let writes: Writes;
/** The requests these tests meant to send, each once: the last test counts them against what the stub received. */
let meant = 0;
const writesSince = (from: number) => stub.requests.slice(from).filter((request) => request.method !== "GET");

const MARKDOWN = [
  "# Plans on the Mac",
  "",
  "Plans made and run from the Mac.",
  "",
  "## From the machine key",
  "- A new plan from Markdown",
  "- A change, with its impact first",
  "",
  "### Exit",
  "- A draft made from Markdown reads as the console's",
  "",
  "### Not yet",
  "- Activating from the app",
  "",
  "## The person's steps",
  "- Activate and close",
].join("\n");

beforeEach(() => {
  clock = testRuntime();
  writes = new Writes(clock.runtime, new BoardClient(clock.runtime));
  facts.pairer = "owner@example.com";
});

/** The plan the stub's board holds now, as GET plans/<id> answers it. */
async function readPlan(id: string) {
  const response = await fetch(`${stub.base}${PREFIX}plans/${id}`, { headers: { authorization: `Bearer ${KEY}` } });
  return (await response.json()) as { plan: Record<string, unknown> };
}

describe("the table's plan rows", () => {
  test("follow CC-40's moves in the protocol's list, before CC-74's and CC-41's rows, in the table's order, and each names its credential", () => {
    const after = WRITE_ACTIONS.indexOf("task.close") + 1;
    expect([...WRITE_ACTIONS].slice(after, WRITE_ACTIONS.indexOf("task.amend"))).toEqual([
      "plan.create",
      "plan.change",
      "plan.propose",
      "plan.link",
      "plan.unlink",
      "plan.change.person",
      "plan.activate",
      "plan.close",
      "plan.exit",
      "plan.decide",
      "plan.confirm",
      "plan.link.person",
      "plan.unlink.person",
    ]);
    const before = WRITE_ACTIONS.indexOf("task.amend");
    expect(Object.keys(PLAN_WRITES)).toEqual([...WRITE_ACTIONS].slice(after, before));
    expect(Object.keys(WRITES).slice(after, before)).toEqual(Object.keys(PLAN_WRITES));
  });

  test("each maps its fields to exactly one request, pinned whole", () => {
    const body = { stage_gate: "advise" as const, not_yet: [], phases: [{ key: "f1", title: "One", exit: [], not_yet: [], items: [{ key: "1", text: "An item" }, { text: "A new one" }] }] };
    const change = { plan: "P-2", base_rev: 1, title: "Plans on the Mac", body };
    expect(PLAN_WRITES["plan.create"]({ markdown: "# A\n## B\n- c" })).toEqual({ method: "POST", path: "plans", body: { markdown: "# A\n## B\n- c", state: "draft" }, credential: "machine" });
    expect(PLAN_WRITES["plan.create"]({ markdown: "## B\n- c", title: "A" })).toEqual({
      method: "POST",
      path: "plans",
      body: { markdown: "## B\n- c", title: "A", state: "draft" },
      credential: "machine",
    });
    expect(PLAN_WRITES["plan.change"]({ ...change, note: "Why" })).toEqual({
      method: "PUT",
      path: "plans/P-2",
      body: { base_rev: 1, title: "Plans on the Mac", body, note: "Why" },
      credential: "machine",
    });
    expect(PLAN_WRITES["plan.propose"]({ plan: "P-1", text: "A step of its own" })).toEqual({
      method: "POST",
      path: "plans/P-1/proposals",
      body: { text: "A step of its own" },
      credential: "machine",
    });
    expect(PLAN_WRITES["plan.link"]({ task: "CC-9", plan: "P-1", item: "3" })).toEqual({ method: "PUT", path: "tasks/CC-9/plan", body: { plan: "P-1#3" }, credential: "machine" });
    expect(PLAN_WRITES["plan.link"]({ task: "CC-9", plan: "P-1" })).toEqual({ method: "PUT", path: "tasks/CC-9/plan", body: { plan: "P-1" }, credential: "machine" });
    expect(PLAN_WRITES["plan.unlink"]({ task: "CC-9" })).toEqual({ method: "PUT", path: "tasks/CC-9/plan", body: { plan: null }, credential: "machine" });
    expect(
      PLAN_WRITES["plan.change.person"]({
        ...change,
        decisions: [
          { task: "CC-30", do: "confirm" },
          { task: "CC-7", do: "move", to: "3" },
        ],
      }),
    ).toEqual({
      method: "PUT",
      path: "plans/P-2",
      body: { base_rev: 1, title: "Plans on the Mac", body, decisions: { "CC-30": "confirm", "CC-7": { do: "move", to: "3" } } },
      credential: "person",
    });
    expect(PLAN_WRITES["plan.activate"]({ plan: "P-2", base_rev: 2 })).toEqual({ method: "POST", path: "plans/P-2/activate", body: { base_rev: 2 }, credential: "person" });
    expect(PLAN_WRITES["plan.close"]({ plan: "P-1", outcome: "achieved", summary: "Done." })).toEqual({
      method: "POST",
      path: "plans/P-1/close",
      body: { outcome: "achieved", summary: "Done." },
      credential: "person",
    });
    expect(PLAN_WRITES["plan.close"]({ plan: "P-1", outcome: "abandoned" })).toEqual({ method: "POST", path: "plans/P-1/close", body: { outcome: "abandoned" }, credential: "person" });
    const hash = "207438e12ed2bc5603321594840e253d";
    expect(PLAN_WRITES["plan.exit"]({ plan: "P-1", phase: "f2", hash, checked: true })).toEqual({
      method: "PUT",
      path: `plans/P-1/exit/f2/${hash}`,
      body: { checked: true },
      credential: "person",
    });
    expect(PLAN_WRITES["plan.decide"]({ plan: "P-1", proposal: 4, decision: "reject", reason: "Not now." })).toEqual({
      method: "PUT",
      path: "plans/P-1/proposals/4",
      body: { decision: "reject", reason: "Not now." },
      credential: "person",
    });
    expect(PLAN_WRITES["plan.decide"]({ plan: "P-1", proposal: 5, decision: "accept" })).toEqual({
      method: "PUT",
      path: "plans/P-1/proposals/5",
      body: { decision: "accept" },
      credential: "person",
    });
    expect(PLAN_WRITES["plan.confirm"]({ task: "CC-21" })).toEqual({ method: "PUT", path: "tasks/CC-21/plan", body: { confirm: true }, credential: "person" });
    expect(PLAN_WRITES["plan.link.person"]({ task: "CC-7", plan: "P-1", item: "3" })).toEqual({ method: "PUT", path: "tasks/CC-7/plan", body: { plan: "P-1#3" }, credential: "person" });
    expect(PLAN_WRITES["plan.unlink.person"]({ task: "CC-7" })).toEqual({ method: "PUT", path: "tasks/CC-7/plan", body: { plan: null }, credential: "person" });
    // A preview is the change's request with `preview: true`, and never a note.
    expect(PREVIEWS["plan.change"]({ ...change, note: "Why" })).toEqual({
      method: "PUT",
      path: "plans/P-2",
      body: { base_rev: 1, title: "Plans on the Mac", body, preview: true },
      credential: "machine",
    });
    expect(PREVIEWS["plan.change.person"](change).credential).toBe("person");
  });

  test("fields past the board's limits, or not the table's, are not sent: the core cuts nothing", async () => {
    const from = stub.requests.length;
    const phase = { title: "One", exit: [], not_yet: [], items: [{ text: "An item" }] };
    const body = { stage_gate: "advise", not_yet: [], phases: [phase] };
    const change = { plan: "P-2", base_rev: 1, title: "Plans", body };
    for (const [action, fields] of [
      ["plan.create", { markdown: "   " }],
      ["plan.create", { markdown: "x".repeat(PLAN_LIMITS.markdown + 1) }],
      ["plan.create", { markdown: "## A\n- b", title: "x".repeat(PLAN_LIMITS.title + 1) }],
      ["plan.change", { ...change, plan: "P-2/../../mcp" }],
      ["plan.change", { ...change, base_rev: 0 }],
      ["plan.change", { ...change, title: "  " }],
      ["plan.change", { ...change, note: "x".repeat(PLAN_LIMITS.note + 1) }],
      ["plan.change", { ...change, body: { ...body, stage_gate: "strict" } }],
      ["plan.change", { ...change, body: { ...body, phases: [{ ...phase, items: [{ text: "x".repeat(PLAN_LIMITS.text + 1) }] }] } }],
      ["plan.change", { ...change, body: { ...body, phases: [{ ...phase, items: [{ key: "../x", text: "An item" }] }] } }],
      ["plan.change", { ...change, body: { ...body, phases: [{ ...phase, exit: [" "] }] } }],
      ["plan.change", { ...change, body: { ...body, phases: Array.from({ length: PLAN_LIMITS.phases + 1 }, () => phase) } }],
      ["plan.change", { ...change, body: { ...body, phases: Array.from({ length: 4 }, () => ({ ...phase, items: Array.from({ length: 100 }, () => ({ text: "An item" })) })) } }],
      ["plan.propose", { plan: "P-1", text: " " }],
      ["plan.link", { task: "CC-9/../x", plan: "P-1" }],
      ["plan.link", { task: "CC-9", plan: "P-1", item: "a/b" }],
      ["plan.unlink", { task: "" }],
      ["plan.change.person", { ...change, decisions: [{ task: "CC-7", do: "move" }] }],
      ["plan.change.person", { ...change, decisions: [{ task: "CC-7", do: "cancel", to: "3" }] }],
      ["plan.change.person", { ...change, decisions: [{ task: "CC-7", do: "drop" }] }],
      ["plan.change.person", { ...change, decisions: [{ task: "CC-7", do: "cancel" }, { task: "CC-7", do: "defer" }] }],
      ["plan.close", { plan: "P-1", outcome: "finished" }],
      ["plan.exit", { plan: "P-1", phase: "f2", hash: "../../x", checked: true }],
      ["plan.decide", { plan: "P-1", proposal: 0, decision: "accept" }],
      ["plan.decide", { plan: "P-1", proposal: 1, decision: "maybe" }],
    ] as const) {
      await expect(writes.send(board, action, fields, signal())).rejects.toThrow("not a write the core can send");
    }
    // A preview carries the body alone: no note, no decisions.
    await expect(writes.preview(board, "plan.change", { ...change, note: "Why" }, signal())).rejects.toThrow("not a preview the core can send");
    await expect(writes.preview(board, "plan.change.person", { ...change, decisions: [] }, signal())).rejects.toThrow("not a preview the core can send");
    expect(writesSince(from)).toEqual([]);
  });
});

describe("with the machine key, against the stub board", () => {
  test("a new plan from Markdown: one POST, a draft, recorded as made by whoever paired the key", async () => {
    const from = stub.requests.length;
    meant += 1;
    const outcome = await writes.send(board, "plan.create", { markdown: MARKDOWN }, signal());
    expect(outcome).toEqual({ status: "done", plan: "P-1", rev: 1, recorded_by: "owner@example.com" });
    const sent = writesSince(from);
    expect(sent.map((request) => [request.method, request.path])).toEqual([["POST", `${PREFIX}plans`]]);
    expect(JSON.parse(sent[0]!.body ?? "")).toEqual({ markdown: MARKDOWN, state: "draft" });
    const { plan } = await readPlan("P-1");
    expect(plan).toMatchObject({ id: "P-1", title: "Plans on the Mac", state: "draft", rev: 1, goal: "Plans made and run from the Mac." });
    expect(facts.plans.map((summary) => [summary.id, summary.state])).toEqual([["P-1", "draft"]]);
    expect(clock.logged).toEqual([expect.stringMatching(/^write pow\/cc-app: plan\.create, done, \d+ ms$/)]);
  });

  test("Markdown with no items, or a plan with no title, is refused in the board's words", async () => {
    meant += 2;
    expect(await writes.send(board, "plan.create", { markdown: "# Only a title\n\nNo phases." }, signal())).toEqual({
      status: "refused",
      http: 422,
      message: 'no items found: a plan needs "## Phase" headings with "- item" bullets under them, or a docs/fases task table',
    });
    expect(await writes.send(board, "plan.create", { markdown: "## A phase\n- An item" }, signal())).toEqual({ status: "refused", http: 400, message: "a plan needs a title" });
  });

  test("plan.body: the draft's body whole, every key, and the hash the board gives each exit criterion", async () => {
    const { plan } = await readPlan("P-1");
    const body = planBodyOf({ plan }, "P-1");
    expect(body).toEqual({
      rev: 1,
      state: "draft",
      title: "Plans on the Mac",
      body: {
        goal: "Plans made and run from the Mac.",
        stage_gate: "advise",
        not_yet: [],
        phases: [
          {
            key: "f1",
            title: "From the machine key",
            exit: ["A draft made from Markdown reads as the console's"],
            not_yet: ["Activating from the app"],
            items: [
              { key: "1", text: "A new plan from Markdown" },
              { key: "2", text: "A change, with its impact first" },
            ],
          },
          { key: "f2", title: "The person's steps", exit: [], not_yet: [], items: [{ key: "3", text: "Activate and close" }] },
        ],
      },
    });
    const exit = ((plan.phases as Record<string, unknown>[])[0]!.exit as { hash: string }[])[0]!;
    expect(exit.hash).toBe(textHash("A draft made from Markdown reads as the console's"));
    // The stub's hash is the board's: the recorded draft's, for its text.
    expect(textHash("VoiceOver reads every row")).toBe("44497b6922dcef0ebd107ec52b9d4286");
  });

  test("a change previewed: the board says what it does and writes nothing; the same body sent is the next revision", async () => {
    const { plan } = await readPlan("P-1");
    const current = planBodyOf({ plan }, "P-1");
    if (!current || current === "refused") throw new Error("no body");
    const body = structuredClone(current.body) as Record<string, any>;
    body.phases[0].items[1].text = "A change, with what it does shown before it is sent";
    body.phases[0].items.push({ text: "Propose, link and unlink" });
    const fields = { plan: "P-1", base_rev: 1, title: "Plans on the Mac", body };
    const from = stub.requests.length;
    meant += 1;
    const preview = await writes.preview(board, "plan.change", fields, signal());
    expect(preview).toEqual({
      status: "preview",
      rev: 1,
      changes: {
        rows: [
          { what: "item_added", key: "4", phase: "From the machine key", text: "Propose, link and unlink" },
          { what: "item_changed", key: "2", phase: "From the machine key", before: "A change, with its impact first", after: "A change, with what it does shown before it is sent" },
        ],
        left_out: 0,
      },
      // A draft has no work to protect.
      impact: { rows: [], left_out: 0 },
    });
    const sent = writesSince(from);
    expect(sent.map((request) => [request.method, request.path])).toEqual([["PUT", `${PREFIX}plans/P-1`]]);
    expect(JSON.parse(sent[0]!.body ?? "")).toEqual({ base_rev: 1, title: "Plans on the Mac", body, preview: true });
    expect((await readPlan("P-1")).plan.rev).toBe(1);
    expect(clock.logged).toEqual([expect.stringMatching(/^preview pow\/cc-app: plan\.change, preview, \d+ ms$/)]);

    meant += 1;
    expect(await writes.send(board, "plan.change", { ...fields, note: "Propose, link and unlink are an item of their own." }, signal())).toEqual({
      status: "done",
      plan: "P-1",
      rev: 2,
    });
    expect((await readPlan("P-1")).plan).toMatchObject({ rev: 2 });
    expect(facts.planRevisions.get("P-1")?.at(-1)).toMatchObject({ rev: 2, author: "owner@example.com", note: "Propose, link and unlink are an item of their own." });
  });

  test("a preview of the body the plan has is unchanged; a change made against an older revision is refused with what moved", async () => {
    const { plan } = await readPlan("P-1");
    const current = planBodyOf({ plan }, "P-1");
    if (!current || current === "refused") throw new Error("no body");
    meant += 2;
    expect(await writes.preview(board, "plan.change", { plan: "P-1", base_rev: 2, title: current.title, body: current.body }, signal())).toEqual({ status: "unchanged" });
    expect(await writes.send(board, "plan.change", { plan: "P-1", base_rev: 1, title: "Another title", body: current.body }, signal())).toEqual({
      status: "refused",
      http: 409,
      message: "P-1 moved to r2 since r1; your change is not applied. Here is what changed meanwhile — review it and send yours against r2.",
    });
  });

  test("an active plan's change is a person's: the board's 403, word for word", async () => {
    facts.plans.push(stubPlan({ id: "P-9", title: "Active", state: "active" }));
    facts.planViews.set("P-9", {
      id: "P-9",
      title: "Active",
      state: "active",
      rev: 1,
      phases: [{ key: "f1", title: "One", exit: [], not_yet: [], items: [{ key: "1", text: "An item" }] }],
    });
    const body = { stage_gate: "advise", not_yet: [], phases: [{ key: "f1", title: "One", exit: [], not_yet: [], items: [{ key: "1", text: "An item, changed" }] }] };
    meant += 2;
    expect(await writes.preview(board, "plan.change", { plan: "P-9", base_rev: 1, title: "Active", body }, signal())).toEqual({ status: "refused", http: 403, message: PERSON_ONLY });
    expect(await writes.send(board, "plan.change", { plan: "P-9", base_rev: 1, title: "Active", body }, signal())).toEqual({ status: "refused", http: 403, message: PERSON_ONLY });
  });

  test("a proposal, in the person's words, by whoever paired the key", async () => {
    const from = stub.requests.length;
    meant += 1;
    expect(await writes.send(board, "plan.propose", { plan: "P-1", text: "The Studio's pages each get a step of their own." }, signal())).toEqual({
      status: "done",
      proposal: 1,
      recorded_by: "owner@example.com",
    });
    expect(JSON.parse(writesSince(from)[0]!.body ?? "")).toEqual({ text: "The Studio's pages each get a step of their own." });
    expect((await readPlan("P-1")).plan.proposals).toEqual([expect.objectContaining({ n: 1, text: "The Studio's pages each get a step of their own.", author: "owner@example.com" })]);
  });

  test("a task linked to an item, moved to the plan's unplanned work, and taken out; finished work on an item is a person's call", async () => {
    facts.tasks.push(
      stubTask(BOARD, { id: "CC-39", title: "Plans on the Mac", state: "In Progress" }),
      stubTask(BOARD, { id: "CC-40", title: "Done work", state: "Done" }),
    );
    meant += 4;
    expect(await writes.send(board, "plan.link", { task: "CC-39", plan: "P-1", item: "1" }, signal())).toEqual({ status: "done", task: "CC-39" });
    let items = ((await readPlan("P-1")).plan.phases as { items: { key: string; tasks: { task_id: string }[] }[] }[])[0]!.items;
    expect(items.find((item) => item.key === "1")!.tasks.map((task) => task.task_id)).toEqual(["CC-39"]);
    expect(await writes.send(board, "plan.link", { task: "CC-39", plan: "P-1" }, signal())).toEqual({ status: "done", task: "CC-39" });
    expect((await readPlan("P-1")).plan.unplanned).toEqual([expect.objectContaining({ task_id: "CC-39" })]);
    expect(await writes.send(board, "plan.unlink", { task: "CC-39" }, signal())).toEqual({ status: "done", task: "CC-39" });
    expect((await readPlan("P-1")).plan.unplanned).toEqual([]);
    expect(await writes.send(board, "plan.link", { task: "CC-40", plan: "P-1", item: "1" }, signal())).toEqual({
      status: "refused",
      http: 403,
      message:
        "CC-40 is Done: putting it on P-1#1 says that work satisfies the item, and that is a person's call. Link it to P-1 instead, as unplanned work, and a person moves it onto P-1#1 from the plan's page.",
    });
    items = ((await readPlan("P-1")).plan.phases as { items: { key: string; tasks: { task_id: string }[] }[] }[])[0]!.items;
    expect(items.find((item) => item.key === "1")!.tasks).toEqual([]);
  });
});

describe("a person's steps, without a person's session", () => {
  test("each is answered failed, sent: false, and nothing leaves this Mac", async () => {
    const from = stub.requests.length;
    const body = { stage_gate: "advise", not_yet: [], phases: [{ key: "f1", title: "One", exit: [], not_yet: [], items: [{ key: "1", text: "An item" }] }] };
    const host = new URL(stub.base).host;
    for (const [action, fields] of [
      ["plan.change.person", { plan: "P-1", base_rev: 2, title: "Plans", body, decisions: [{ task: "CC-30", do: "confirm" }] }],
      ["plan.activate", { plan: "P-1", base_rev: 2 }],
      ["plan.close", { plan: "P-1", outcome: "abandoned", summary: "Not now." }],
      ["plan.exit", { plan: "P-1", phase: "f1", hash: "0123456789abcdef0123456789abcdef", checked: true }],
      ["plan.decide", { plan: "P-1", proposal: 1, decision: "reject", reason: "Not now." }],
      ["plan.confirm", { task: "CC-40" }],
      ["plan.link.person", { task: "CC-40", plan: "P-1", item: "1" }],
      ["plan.unlink.person", { task: "CC-40" }],
    ] as const) {
      expect(await writes.send(board, action, fields, signal())).toEqual({ status: "failed", sent: false, message: `This Mac is not signed in at ${host}, so nothing was sent.` });
    }
    expect(await writes.preview(board, "plan.change.person", { plan: "P-1", base_rev: 2, title: "Plans", body }, signal())).toEqual({
      status: "failed",
      sent: false,
      message: `This Mac is not signed in at ${host}, so nothing was sent.`,
    });
    expect(writesSince(from)).toEqual([]);
  });
});

describe("a person's steps, with the session of a person signed in (CC-37)", () => {
  /** A session of owner@example.com, an owner of pow, as the board's verify hands one over. */
  const SESSION = "personsession0123456789abcdefABCDEF_-xyz012";
  const person = (from: number) => writesSince(from).every((request) => request.authorized);
  let id = "";
  const view = async () => (await readPlan(id)).plan as Record<string, unknown> & { rev: number; phases: { key: string; exit: { text: string; hash: string; checked_by: string | null }[]; items: { key: string; text: string }[] }[] };

  test("each carries the person's session, never the machine key, and the board records the person", async () => {
    stub.sessions.push({ token: SESSION, email: "owner@example.com", label: "CC for Mac", created_at: "2026-12-25T09:00:00.000Z", expires_at: "2099-01-01T00:00:00.000Z", last_seen_at: null });
    facts.pairer = "pairer@example.com";
    meant += 1;
    const made = await writes.send(board, "plan.create", { markdown: MARKDOWN, title: "A person's plan" }, signal());
    if (made.status !== "done" || !made.plan) throw new Error("no draft");
    id = made.plan;
    facts.tasks.push(
      stubTask(BOARD, { id: "CC-50", title: "On the first item", state: "In Progress" }),
      stubTask(BOARD, { id: "CC-51", title: "Finished work", state: "Done" }),
    );
    meant += 1;
    expect(await writes.send(board, "plan.link", { task: "CC-50", plan: id, item: "1" }, signal())).toEqual({ status: "done", task: "CC-50" });

    // Activation names the revision the person read: an older one is refused in the board's words.
    const from = stub.requests.length;
    let seen = "";
    meant += 2;
    expect(await writes.send(board, "plan.activate", { plan: id, base_rev: 2 }, signal(), SESSION, (session) => (seen = session))).toEqual({
      status: "refused",
      http: 409,
      message: `${id} moved to r1 since r2, the revision you read; nothing was activated. Read it again before you activate it.`,
    });
    expect(await writes.send(board, "plan.activate", { plan: id, base_rev: 1 }, signal(), SESSION)).toEqual({ status: "done", plan: id, rev: 1 });
    expect((await view()).state).toBe("active");
    expect(seen).toBe("");
    expect(person(from)).toBe(true);
  });

  test("an exit criterion checked by its hash, and checked no more", async () => {
    const exit = (await view()).phases[0]!.exit[0]!;
    meant += 2;
    expect(await writes.send(board, "plan.exit", { plan: id, phase: "f1", hash: exit.hash, checked: true }, signal(), SESSION)).toEqual({ status: "done", plan: id, rev: 1 });
    expect((await view()).phases[0]!.exit[0]!.checked_by).toBe("owner@example.com");
    expect(await writes.send(board, "plan.exit", { plan: id, phase: "f1", hash: exit.hash, checked: false }, signal(), SESSION)).toEqual({ status: "done", plan: id, rev: 1 });
    expect((await view()).phases[0]!.exit[0]!.checked_by).toBeNull();
  });

  test("a proposal decided: rejected with why, in the person's name", async () => {
    meant += 2;
    expect(await writes.send(board, "plan.propose", { plan: id, text: "Split the first item." }, signal())).toMatchObject({ status: "done", proposal: 1 });
    expect(await writes.send(board, "plan.decide", { plan: id, proposal: 1, decision: "reject", reason: "It is one step." }, signal(), SESSION)).toEqual({
      status: "done",
      proposal: 1,
      recorded_by: "owner@example.com",
    });
    expect((await view()).proposals).toEqual([]);
  });

  test("an active plan's change: previewed with what it does to the work on its items, then sent with the person's choice", async () => {
    const { plan } = await readPlan(id);
    const current = planBodyOf({ plan }, id);
    if (!current || current === "refused") throw new Error("no body");
    const body = structuredClone(current.body);
    body.phases[0]!.items = body.phases[0]!.items.filter((item) => item.key !== "1");
    const fields = { plan: id, base_rev: 1, title: current.title, body };
    let seen = "";
    meant += 2;
    expect(await writes.preview(board, "plan.change.person", fields, signal(), SESSION, (session) => (seen = session))).toMatchObject({
      status: "preview",
      rev: 1,
      changes: { rows: [{ what: "item_removed", key: "1" }] },
      impact: { rows: [{ task_id: "CC-50", why: "removed", options: ["unplanned", "cancel", "move", "defer"], default: "unplanned" }], left_out: 0 },
    });
    expect(
      await writes.send(board, "plan.change.person", { ...fields, note: "The first item is done another way.", decisions: [{ task: "CC-50", do: "defer" }] }, signal(), SESSION),
    ).toEqual({ status: "done", plan: id, rev: 2 });
    expect(seen).toBe("");
    expect(facts.planRevisions.get(id)?.at(-1)).toMatchObject({ rev: 2, author: "owner@example.com", impact: [{ task_id: "CC-50", consequence: "defer", why: "removed" }] });
    expect((await view()).holds).toEqual([expect.objectContaining({ task_id: "CC-50" })]);
  });

  test("a hold settled, finished work placed and confirmed, and the plan closed", async () => {
    meant += 4;
    // Held: the machine key may not settle it; the person may.
    expect(await writes.send(board, "plan.link", { task: "CC-50", plan: id, item: "2" }, signal())).toMatchObject({ status: "refused", http: 403 });
    expect(await writes.send(board, "plan.link.person", { task: "CC-50", plan: id, item: "2" }, signal(), SESSION)).toEqual({ status: "done", task: "CC-50" });
    expect((await view()).holds).toEqual([]);
    expect(await writes.send(board, "plan.link.person", { task: "CC-51", plan: id, item: "2" }, signal(), SESSION)).toEqual({ status: "done", task: "CC-51" });
    expect(await writes.send(board, "plan.confirm", { task: "CC-51" }, signal(), SESSION)).toEqual({ status: "done", task: "CC-51" });
    meant += 1;
    expect(await writes.send(board, "plan.close", { plan: id, outcome: "achieved", summary: "Done from the Mac." }, signal(), SESSION)).toEqual({ status: "done", plan: id, rev: 2 });
    expect(await view()).toMatchObject({ state: "closed", outcome: "achieved", summary: "Done from the Mac." });
    // Open work stays on the board, outside the plan; finished work stays with it.
    expect(facts.tasks.find((task) => task.id === "CC-50")?.plan_id).toBeUndefined();
    expect(facts.tasks.find((task) => task.id === "CC-51")?.plan_id).toBe(id);
  });

  test("a session the board no longer takes: its 401 in the board's words, and the core told to forget it", async () => {
    let seen = "";
    meant += 1;
    expect(await writes.send(board, "plan.unlink.person", { task: "CC-51" }, signal(), "endedsession0123456789abcdefABCDEF_-", (session) => (seen = session))).toEqual({
      status: "refused",
      http: 401,
      message: "That session is not valid any more. Sign in again.",
    });
    expect(seen).toBe("endedsession0123456789abcdefABCDEF_-");
    facts.pairer = "owner@example.com";
  });
});

describe("what the board answers", () => {
  test("a preview's impact: each task the change touches, the board's choices and its default, capped and counted", () => {
    const answer = {
      rev: 3,
      diff: {
        title: { before: "CC for Mac", after: "CC for Mac, read and write" },
        goal: null,
        stage_gate: { before: "advise", after: "enforce" },
        added: [{ key: "7", text: "A new item", phase: "The Studio" }],
        removed: [{ key: "6", text: "Notifications for a new request", phase: "The Studio" }],
        changed: [{ key: "5", before: "The plan page", after: "The plan page, with its steps", phase: "The Studio" }],
        moved: [{ key: "4", text: "Back", from: "The reader", to: "The Studio" }],
        phases: { added: ["The writes"], removed: [], renamed: [{ key: "f1", before: "Reader", after: "The reader" }] },
        exit: { added: [{ phase: "The Studio", text: "VoiceOver reads every sheet" }], removed: [] },
        not_yet: { added: [], removed: [{ phase: "The Studio", text: "Deciding from the app" }] },
        plan_not_yet: { added: ["Windows"], removed: [] },
      },
      impact: [
        { task_id: "CC-30", title: "The plan page", state: "In Review", item: "5", why: "changed", before: "The plan page", after: "The plan page, with its steps", options: ["stale", "confirm", "follow_up", "defer"], default: "stale" },
        { task_id: "CC-7", title: "Notifications", state: "Todo", item: "6", why: "removed", before: "Notifications for a new request", after: null, options: ["cancel", "unplanned", "move", "defer"], default: "defer" },
        // A row whose default is not among its options, or with a consequence the protocol does not know, is not one this app offers.
        { task_id: "CC-8", title: "Odd", state: "Todo", item: "6", why: "removed", before: "x", options: ["cancel"], default: "defer" },
        { task_id: "CC-9", title: "Odd", state: "Todo", item: "6", why: "removed", before: "x", options: ["explode"], default: "explode" },
      ],
    };
    expect(previewOf(answer)).toEqual({
      status: "preview",
      rev: 3,
      changes: {
        rows: [
          { what: "title", before: "CC for Mac", after: "CC for Mac, read and write" },
          { what: "stage_gate", before: "advise", after: "enforce" },
          { what: "item_added", key: "7", phase: "The Studio", text: "A new item" },
          { what: "item_removed", key: "6", phase: "The Studio", text: "Notifications for a new request" },
          { what: "item_changed", key: "5", phase: "The Studio", before: "The plan page", after: "The plan page, with its steps" },
          { what: "item_moved", key: "4", text: "Back", before: "The reader", after: "The Studio" },
          { what: "phase_added", text: "The writes" },
          { what: "phase_renamed", key: "f1", before: "Reader", after: "The reader" },
          { what: "exit_added", phase: "The Studio", text: "VoiceOver reads every sheet" },
          { what: "not_yet_removed", phase: "The Studio", text: "Deciding from the app" },
          { what: "plan_not_yet_added", text: "Windows" },
        ],
        left_out: 0,
      },
      impact: {
        rows: [
          { task_id: "CC-30", title: "The plan page", state: "In Review", item: "5", why: "changed", before: "The plan page", after: "The plan page, with its steps", options: ["stale", "confirm", "follow_up", "defer"], default: "stale" },
          { task_id: "CC-7", title: "Notifications", state: "Todo", item: "6", why: "removed", before: "Notifications for a new request", options: ["cancel", "unplanned", "move", "defer"], default: "defer" },
        ],
        left_out: 0,
      },
    });
    const many = { rev: 1, diff: { added: Array.from({ length: PREVIEW_ROWS.changes + 3 }, (_, i) => ({ key: String(i + 1), text: `Item ${i}`, phase: "One" })) }, impact: [] };
    const capped = previewOf(many);
    expect(capped?.status === "preview" && [capped.changes.rows.length, capped.changes.left_out]).toEqual([PREVIEW_ROWS.changes, 3]);
    expect(previewOf({ unchanged: true, plan: {} })).toEqual({ status: "unchanged" });
    expect(previewOf({ diff: {}, impact: [] })).toBeNull();
  });

  test("a preview the board answered for a person's change is passed on through the same once", async () => {
    // The stub answers this one as the board answers a signed-in person: queued, for the machine key the core sends.
    stub.next(`${PREFIX}plans/P-1`, {
      body: {
        rev: 2,
        diff: { added: [], removed: [{ key: "3", text: "Activate and close", phase: "The person's steps" }], changed: [], moved: [], phases: { added: [], removed: [], renamed: [] }, exit: { added: [], removed: [] }, not_yet: { added: [], removed: [] }, plan_not_yet: { added: [], removed: [] } },
        impact: [{ task_id: "CC-41", title: "Activate", state: "In Progress", item: "3", why: "removed", before: "Activate and close", after: null, options: ["unplanned", "cancel", "move", "defer"], default: "unplanned" }],
      },
    }, undefined, "PUT");
    const { plan } = await readPlan("P-1");
    const current = planBodyOf({ plan }, "P-1");
    if (!current || current === "refused") throw new Error("no body");
    const body = structuredClone(current.body);
    body.phases[1]!.items = [{ key: "3", text: "Activate" }];
    meant += 1;
    const preview = await writes.preview(board, "plan.change", { plan: "P-1", base_rev: 2, title: current.title, body }, signal());
    expect(preview).toMatchObject({
      status: "preview",
      rev: 2,
      changes: { rows: [{ what: "item_removed", key: "3" }] },
      impact: { rows: [{ task_id: "CC-41", why: "removed", options: ["unplanned", "cancel", "move", "defer"], default: "unplanned" }] },
    });
  });

  test("a done answer in a shape this app cannot read is failed, sent: the board may have done it", async () => {
    stub.next(`${PREFIX}plans`, { status: 201, body: { plan: { id: "not a plan" } } }, undefined, "POST");
    meant += 1;
    const outcome = await writes.send(board, "plan.create", { markdown: MARKDOWN }, signal());
    expect(outcome).toMatchObject({ status: "failed", sent: true });
    expect((outcome as { message: string }).message).toContain("in a shape this app cannot read");
  });

  test("a 5xx: not sent again", async () => {
    const from = stub.requests.length;
    stub.next(`${PREFIX}plans/P-1/proposals`, { status: 503, body: { error: "down" } }, undefined, "POST");
    meant += 1;
    expect(await writes.send(board, "plan.propose", { plan: "P-1", text: "Once." }, signal())).toMatchObject({ status: "failed", sent: true });
    await Bun.sleep(100);
    expect(writesSince(from)).toHaveLength(1);
  });

  test("a plan's body with a text past the board's limits, or one this core would redact, is refused, never cut", () => {
    const view = {
      id: "P-3",
      title: "Plan",
      state: "active",
      rev: 4,
      goal: null,
      stage_gate: "enforce",
      not_yet: [],
      phases: [{ key: "f1", title: "One", goal: "", exit: [{ text: "Exit", hash: "h" }], not_yet: [], items: [{ key: "1", text: "An item", consumer: null }] }],
    };
    expect(planBodyOf({ plan: view }, "P-3")).toEqual({
      rev: 4,
      state: "active",
      title: "Plan",
      body: { stage_gate: "enforce", not_yet: [], phases: [{ key: "f1", title: "One", exit: ["Exit"], not_yet: [], items: [{ key: "1", text: "An item" }] }] },
    });
    const long = structuredClone(view);
    long.phases[0]!.items[0]!.text = "x".repeat(PLAN_LIMITS.text + 1);
    expect(planBodyOf({ plan: long }, "P-3")).toBe("refused");
    const keyed = structuredClone(view);
    keyed.phases[0]!.items[0]!.text = "Use ccm_0123456789abcdef0123456789abcdef here";
    expect(planBodyOf({ plan: keyed }, "P-3")).toBe("refused");
    expect(planBodyOf({ plan: view }, "P-4")).toBeNull();
    expect(planBodyOf({ plan: { ...view, state: "gone" } }, "P-3")).toBeNull();
  });
});

describe("after every test above", () => {
  test("the stub received exactly the writes meant, each once, all under the board's plans and tasks, none to /v1/mcp", () => {
    const sent = stub.requests.filter((request) => request.method !== "GET");
    expect(sent).toHaveLength(meant);
    for (const request of sent) {
      expect(request.path.startsWith(PREFIX)).toBe(true);
      expect(request.path.slice(PREFIX.length)).toMatch(
        /^(plans(\/P-[0-9]+(\/proposals(\/[0-9]+)?|\/activate|\/close|\/exit\/f[0-9]+\/[0-9a-f]{32})?)?|tasks\/CC-[0-9]+\/plan)$/,
      );
      expect(["POST", "PUT"]).toContain(request.method);
    }
  });
});
