// A task's page, complete (CC-35): each part the board returns for a task, read from the
// stub board's answers in the board's own shapes, and the related tasks, asked once when
// the page opens. And the review signals of GET task-facts, which ride the reader's slower
// schedule, on the room's rows In Review.

import { afterEach, describe, expect, test } from "bun:test";
import { BoardClient } from "../../src/board/client.ts";
import { Pages } from "../../src/board/pages.ts";
import { relatedFrom, relatedPath, type TaskPage, taskBaseFrom } from "../../src/board/page-view.ts";
import { READER, Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import { reviewsFrom, signalsOf } from "../../src/board/view.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, TASK_PAGE_ROWS } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import {
  type StubBoard,
  type StubProof,
  startStubBoard,
  stubGrant,
  stubPlan,
  stubPr,
  stubTask,
  stubZone,
} from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_taskpage0123456789abcdef";
const MINUTE = 60_000;
const PREFIX = `/v1/${BOARD}/`;

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A core on a test clock, reading a stub board in this process, with its pages. */
function setup() {
  const stub = startStubBoard({ [BOARD]: KEY });
  stubs.push(stub);
  const clock = new TestClock();
  const { runtime, sent, logged } = testRuntime(clock, stub);
  const client = new BoardClient(runtime);
  const registry = new Registry(client, runtime);
  const reader = new Reader(runtime, client, registry);
  const pages = new Pages(runtime, client, registry, reader);
  const core = new Core(runtime, client, registry, reader, undefined, pages);
  let next = 0;
  const call = async (method: string, params?: unknown): Promise<Answer> => {
    const answer = (await core.handle(JSON.stringify({ id: ++next, method, params }))) as Answer | null;
    if (answer === null) throw new Error(`${method} went unanswered`);
    expect(problems(MESSAGE_TYPES[answer.error ? "error" : `${method}.result`]!, answer)).toEqual([]);
    return answer;
  };
  const pair = () => call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] });
  const open = async (id: string): Promise<string> => (await call("page.open", { board: BOARD, place: { kind: "task", id } })).result.page;
  const page = async (id: string): Promise<Record<string, any>> => (await call("page.view", { page: id })).result.view;
  const task = async (id: string): Promise<TaskPage> => (await page(id)).task as TaskPage;
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX)).map((request) => request.path.slice(PREFIX.length));
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  return { stub, facts: stub.facts(), clock, sent, logged, call, pair, open, page, task, reads, at };
}

type Setup = ReturnType<typeof setup>;

/** A verifier's proof as the dossier gives it, every criterion judged. */
function proof(task: string, verdicts: StubProof["criteria"][number]["verdict"][], at: string): StubProof {
  return {
    task_id: task,
    verdict: verdicts.includes("fail") ? "fail" : verdicts.includes("unclear") ? "unclear" : "pass",
    verifier: "verifier",
    by: "agent",
    at,
    summary: "One criterion fails.",
    criteria: verdicts.map((verdict, i) => ({ n: i + 1, verdict, note: `Note ${i + 1}.`, evidence: i === 0 ? ["https://captures.example/1"] : [] })),
    evidence: ["https://captures.example/run"],
  };
}

describe("a task's page, complete", () => {
  test("a spike: its kind, its time box and the files it expected to touch", async () => {
    const t = setup();
    t.facts.tasks.push(
      stubTask(BOARD, {
        id: "CC-40",
        title: "Can the core read the board's audit?",
        state: "In Progress",
        mode: "spike",
        time_box: t.at(7 * 24 * 3_600_000),
        expected_files: ["core/src/board/audit.ts", "core/test/**"],
      }),
    );
    await t.pair();
    const id = await t.open("CC-40");
    await t.clock.advance(0);
    const task = await t.task(id);
    expect(task).toMatchObject({
      mode: "spike",
      time_box: t.at(7 * 24 * 3_600_000),
      expected_files: { rows: ["core/src/board/audit.ts", "core/test/**"], left_out: 0 },
      triage_draft: false,
      signals: [],
    });
    expect(task.plan).toBeUndefined();
    expect(task.proof).toBeUndefined();
    // The related query names the files the task expected to touch; its mentions go after it (CC-42).
    expect(t.reads().at(-1)).toBe("tasks/CC-40/mentions");
    expect(t.reads().at(-2)).toBe(
      "related?q=Can%20the%20core%20read%20the%20board%27s%20audit%3F&task=CC-40&limit=5&paths=core%2Fsrc%2Fboard%2Faudit.ts%2Ccore%2Ftest%2F%2A%2A",
    );
  });

  test("a held task in a plan: the plan, its phase, the item and its hold, as GET tasks/<id> gives them", async () => {
    const t = setup();
    t.facts.tasks.push(
      stubTask(BOARD, { id: "CC-41", title: "The task page", state: "In Progress", plan_id: "P-2", plan_item: "3.1", plan_hold: "Waiting for the owner" }),
      stubTask(BOARD, { id: "CC-42", title: "Unplanned", state: "Todo", plan_id: "P-2", plan_item: null }),
    );
    t.facts.planContexts.set("CC-41", {
      plan: { id: "P-2", title: "CC for Mac, v2", goal: "Everything inside the app.", rev: 4, state: "active" },
      phase: { title: "Pages", heading: "Phase 3 · Pages", goal: null, not_yet: [] },
      item: { ref: "3.1", text: "The task page, complete" },
      bound_text_changed: true,
      hold: "Waiting for the owner",
      siblings: [{ ref: "3.2", text: "The plan page", state: "open", tasks: [] }],
    });
    await t.pair();
    const held = await t.open("CC-41");
    const unplanned = await t.open("CC-42");
    await t.clock.advance(0);
    expect((await t.task(held)).plan).toEqual({
      id: "P-2",
      title: "CC for Mac, v2",
      state: "active",
      rev: 4,
      phase: "Phase 3 · Pages",
      item: { ref: "3.1", text: "The task page, complete" },
      changed: true,
      hold: "Waiting for the owner",
    });
    // A task on no item, whose answer carries no plan_context: what the task says of its plan.
    expect((await t.task(unplanned)).plan).toEqual({ id: "P-2", changed: false });
  });

  test("a task In Review with failed proofs: the verdict on each criterion, the proof's summary, why the gate refused, and its signals", async () => {
    const t = setup();
    t.facts.tasks.push(
      stubTask(BOARD, {
        id: "CC-43",
        title: "The menu",
        state: "In Review",
        acceptance_criteria: ["It lists the tasks.", "", "It opens each.", "It says when it read."],
      }),
    );
    t.facts.proofs.set("CC-43", proof("CC-43", ["pass", "fail", "fail"], t.at(-60_000)));
    t.facts.prs.push(stubPr({ task_id: "CC-43", number: 7, title: "CC-43: the menu", state: "MERGED", verified: true }));
    t.facts.metas.push({
      task_id: "CC-43",
      base_sha: "abc1234",
      record_state: "In Review",
      record_owner: null,
      record_seen_at: null,
      attention: "The closing gate refused the merge: a check failed.",
    });
    await t.pair();
    const id = await t.open("CC-43");
    await t.clock.advance(0);
    const task = await t.task(id);
    // The proof's n counts the task's criteria from 1, the empty one included.
    expect(task.criteria.rows.map((row) => row.proof)).toEqual([
      { verdict: "pass", note: "Note 1.", captures: 1 },
      { verdict: "fail", note: "Note 3.", captures: 0 },
      undefined,
    ]);
    expect(task.proof).toEqual({ verdict: "fail", verifier: "verifier", by: "agent", at: t.at(-60_000), summary: "One criterion fails.", captures: 1 });
    expect(task.attention).toBe("The closing gate refused the merge: a check failed.");
    expect(task.prs.rows).toEqual([{ number: 7, title: "CC-43: the menu", state: "merged", verified: true }]);
    expect(task.signals).toEqual(["merged", "attention"]);
  });

  test("a task In Progress: the grant's branch, its holder, who issued it and when", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-44", title: "The grant", state: "In Progress" }));
    t.facts.grants.set(
      "CC-44",
      stubGrant(BOARD, {
        task_id: "CC-44",
        expires: t.at(3_600_000),
        branch: "task/CC-44-the-grant",
        holder: { path: "/Users/owner/code/cc-app", branch: "task/CC-44-the-grant" },
        issued_by: "owner@example.com",
        issued_at: t.at(-3_600_000),
      }),
    );
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const id = await t.open("CC-44");
    await t.clock.advance(0);
    expect((await t.task(id)).grant_details).toEqual({
      branch: "task/CC-44-the-grant",
      holder: { path: "/Users/owner/code/cc-app", branch: "task/CC-44-the-grant" },
      issued_by: "owner@example.com",
      issued_at: t.at(-3_600_000),
    });
  });

  test("a task in Triage shows what auto-triage drafted; once triaged, only that it had a draft", async () => {
    const t = setup();
    const draft = JSON.stringify({
      goal: "Show the task page.",
      non_goals: "No writes.",
      acceptance_criteria: ["It shows each part.", "It is drawn."],
      affected_zones: [],
      quality_gate: "standard",
      topics: [],
      priority: "high",
      quick_confirm: false,
      prompt_version: 3,
      drafted_at: "2026-12-11T09:00:00.000Z",
    });
    t.facts.tasks.push(
      stubTask(BOARD, { id: "CC-45", title: "Triaged soon", state: "Triage", triage_draft: draft }),
      stubTask(BOARD, { id: "CC-46", title: "Triaged", state: "Todo", triage_draft: draft }),
      stubTask(BOARD, { id: "CC-47", title: "A draft this core cannot read", state: "Triage", triage_draft: "{not json" }),
    );
    await t.pair();
    const [triage, todo, broken] = [await t.open("CC-45"), await t.open("CC-46"), await t.open("CC-47")];
    await t.clock.advance(0);
    expect(await t.task(triage)).toMatchObject({
      triage_draft: true,
      suggestion: { goal: "Show the task page.", non_goals: "No writes.", criteria: { rows: ["It shows each part.", "It is drawn."], left_out: 0 } },
    });
    expect(await t.task(todo)).toMatchObject({ triage_draft: true });
    expect((await t.task(todo)).suggestion).toBeUndefined();
    expect((await t.task(broken)).suggestion).toBeUndefined();
  });

  test("a task with no facts: standard, no time box, no files expected, no plan, no proof, no signals, and no related task", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-48", title: "Bare", state: "Todo" }));
    await t.pair();
    const id = await t.open("CC-48");
    await t.clock.advance(0);
    const task = await t.task(id);
    expect(task).toMatchObject({
      mode: "standard",
      expected_files: { rows: [], left_out: 0 },
      triage_draft: false,
      signals: [],
      // Search off: the board finds none.
      related: { state: "read", rows: { rows: [], left_out: 0 } },
    });
    for (const key of ["time_box", "plan", "proof", "attention", "grant_details", "suggestion"]) expect(Object.hasOwn(task, key)).toBe(false);
  });
});

describe("related tasks", () => {
  /** A task with two related tasks on the board, and itself among them as the board would never put it. */
  function related(t: Setup) {
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-50", title: "The task page", state: "In Review", updated_at: t.at(-MINUTE) }));
    t.facts.related.set("CC-50", [
      { task_id: "CC-21", title: "The pages", state: "Done", score: 0.9, shared: ["core/src/board/pages.ts", "a", "b"], why: "It built the pages.", via: ["files", "meaning"] },
      { task_id: "CC-50", title: "The task page", state: "In Review", score: 0.8, shared: [], why: null, via: ["words"] },
      { task_id: "CC-git", title: "Not a plain id/", state: "Todo", score: 0.1, shared: [], why: null, via: ["words", "unknown" as "words"] },
    ]);
  }

  test("asked once, after the page's first read: not with a read of its parts, nor when the task changes", async () => {
    const t = setup();
    related(t);
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const id = await t.open("CC-50");
    expect((await t.page(id)).task).toBeUndefined();
    await t.clock.advance(0);
    const asked = () => t.reads().filter((path) => path.startsWith("related?"));
    expect(asked()).toEqual(["related?q=The%20task%20page&task=CC-50&limit=5"]);
    expect((await t.task(id)).related).toEqual({
      state: "read",
      rows: {
        rows: [
          { task_id: "CC-21", title: "The pages", state: "Done", why: "It built the pages.", shared: ["core/src/board/pages.ts", "a"], via: ["meaning", "files"] },
          { task_id: "CC-git", title: "Not a plain id/", state: "Todo", shared: [], via: ["words"] },
        ],
        left_out: 0,
      },
    });
    // Its parts a minute on, and the task changed on the board: read again, related not asked.
    await t.clock.advance(MINUTE + 1_000);
    await t.page(id);
    await t.clock.advance(0);
    t.facts.tasks[0]!.updated_at = t.at(0);
    await t.clock.advance(2 * MINUTE);
    await t.page(id);
    await t.clock.advance(0);
    expect(t.reads().filter((path) => path === "tasks/CC-50").length).toBeGreaterThanOrEqual(2);
    expect(t.reads().filter((path) => path === "tasks/CC-50/dossier").length).toBeGreaterThanOrEqual(3);
    expect(asked()).toHaveLength(1);
    // The log says how it went, never what was asked or found.
    const lines = t.logged.filter((line) => line.includes("(related)"));
    expect(lines).toHaveLength(1);
    expect(lines[0]).toMatch(/^page pow\/cc-app task \(related\): ok, \d+ ms$/);
    for (const line of t.logged) expect(line).not.toContain("task page");
    // Opened again once closed: asked again.
    await t.call("page.close", { page: id });
    await t.open("CC-50");
    await t.clock.advance(0);
    expect(asked()).toHaveLength(2);
  });

  test("a related query that fails says so, and the page keeps what it read", async () => {
    const t = setup();
    related(t);
    await t.pair();
    t.stub.next("/v1/pow/cc-app/related", { status: 404, body: { error: "not found" } });
    const id = await t.open("CC-50");
    await t.clock.advance(0);
    const view = await t.page(id);
    expect(view.state).toBe("content");
    expect(view.task.related).toEqual({ state: "failed", message: "pow/cc-app has no related to read." });
    t.stub.next("/v1/pow/cc-app/related", { body: { found: [] } });
    const other = await t.open("CC-50");
    expect(other).toBe(id);
    await t.call("page.close", { page: id });
    await t.call("page.close", { page: id });
    const again = await t.open("CC-50");
    await t.clock.advance(0);
    expect((await t.task(again)).related).toEqual({ state: "failed", message: "pow/cc-app answered related in a shape this app cannot read." });
  });

  test("never in the pages' share: a page opened just after shows at once, and the related query waits for room", async () => {
    const t = setup();
    related(t);
    for (let n = 1; n <= 30; n++) {
      t.facts.tasks.push(stubTask(BOARD, { id: `CC-${100 + n}`, title: `Task ${n}`, state: "In Progress" }));
      t.facts.grants.set(`CC-${100 + n}`, stubGrant(BOARD, { task_id: `CC-${100 + n}`, expires: t.at(8 * 3_600_000) }));
    }
    for (let i = 1; i <= 3; i++) t.facts.zones.push(stubZone({ zone_id: `zone-${i}`, name: `Zone ${i}` }));
    t.facts.plans.push(stubPlan({ id: "P-1", title: "Plan" }));
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(5_000);
    const first = await t.open("CC-50");
    await t.clock.advance(0);
    const second = (await t.call("page.open", { board: BOARD, place: { kind: "requests" } })).result.page;
    await t.clock.advance(0);
    // The pages' share, five: the task's four reads and the requests' one.
    expect((await t.page(first)).state).toBe("content");
    expect((await t.page(second)).state).toBe("content");
    // The reader's full read and its ten grants, and the pages' five: the related query
    // waits until the board has had fewer than the pages' ceiling in the last minute.
    expect((await t.task(first)).related).toEqual({ state: "unread" });
    await t.clock.advance(2 * MINUTE);
    expect((await t.task(first)).related.state).toBe("read");
  });

  test("the path: the title and the expected files, each byte the board's path would not take escaped; none for a task with neither", () => {
    const base = taskBaseFrom("CC-1", { task: { task: { id: "CC-1", title: "Ça & 100% (über)", expected_files: ["a b/*.ts", "c,d"] } }, files: {} })!;
    expect(relatedPath(base)).toBe("related?q=%C3%87a%20%26%20100%25%20%28%C3%BCber%29&task=CC-1&limit=5&paths=a%20b%2F%2A.ts%2Cc%2Cd");
    expect(relatedPath({ ...base, title: "", expected_files: { rows: [], left_out: 0 } })).toBeUndefined();
    expect(relatedFrom({ related: "none" }, "CC-1")).toBeNull();
    expect(relatedFrom({ related: [], meaning: "off" }, "CC-1")).toEqual({ state: "read", rows: { rows: [], left_out: 0 } });
    const many = Array.from({ length: 9 }, (_, i) => ({ task_id: `CC-${i + 2}`, title: "t", state: "Done", score: 1, shared: [], why: null, via: [] }));
    expect(relatedFrom({ related: many }, "CC-1")).toMatchObject({ rows: { left_out: 9 - TASK_PAGE_ROWS.related } });
  });
});

describe("review signals", () => {
  test("on the console's terms: merged when GitHub said every pull request merged, attention, and no pull request in 14 days", () => {
    const reviews = reviewsFrom({
      prs: [
        { task_id: "CC-1", number: 1, state: "MERGED", verified: true },
        { task_id: "CC-1", number: 2, state: "MERGED", verified: true },
        { task_id: "CC-2", number: 3, state: "MERGED" },
        { task_id: "CC-3", number: 4, state: "OPEN", verified: true },
        { number: 5, state: "MERGED", verified: true },
      ],
      meta: [
        { task_id: "CC-1", attention: "The gate refused the merge." },
        { task_id: "CC-4", stale_since: "2026-12-01T00:00:00.000Z" },
        { task_id: "CC-3", stale_since: "2026-12-01T00:00:00.000Z", attention: " " },
      ],
    })!;
    expect(signalsOf(reviews.get("CC-1"))).toEqual(["merged", "attention"]);
    // A merge a client reported, not GitHub: no signal.
    expect(signalsOf(reviews.get("CC-2"))).toEqual([]);
    // Stale with a pull request open: not 'no PR'.
    expect(signalsOf(reviews.get("CC-3"))).toEqual([]);
    expect(signalsOf(reviews.get("CC-4"))).toEqual(["no_pr"]);
    expect(signalsOf(reviews.get("CC-5"))).toEqual([]);
    expect(reviewsFrom({ prs: [] })).toBeNull();
  });

  test("GET task-facts rides with a full read that reads neither zones nor plans, every five minutes, and the rows In Review carry the signals", async () => {
    const t = setup();
    t.facts.tasks.push(
      stubTask(BOARD, { id: "CC-60", title: "Merged", state: "In Review" }),
      stubTask(BOARD, { id: "CC-61", title: "Stale", state: "In Review" }),
      stubTask(BOARD, { id: "CC-62", title: "Merged, In Progress", state: "In Progress" }),
    );
    t.facts.prs.push(
      stubPr({ task_id: "CC-60", number: 1, title: "CC-60", state: "MERGED", verified: true }),
      stubPr({ task_id: "CC-62", number: 2, title: "CC-62", state: "MERGED", verified: true }),
    );
    t.facts.metas.push({ task_id: "CC-61", base_sha: null, record_state: null, record_owner: null, record_seen_at: null, stale_since: t.at(-15 * 24 * 3_600_000) });
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    // The first full read reads zones and plans: the task facts wait for the next.
    expect(t.reads().filter((path) => !path.endsWith("/grant"))).toEqual(["tasks", "access-requests?state=pending", "zones", "plans"]);
    await t.clock.advance(READER.everyMs);
    expect(t.reads().filter((path) => path === "task-facts")).toHaveLength(1);
    const view = (await t.call("board.view", { board: BOARD })).result.view;
    expect(view.in_review.rows.map((row: { id: string; signals?: string[] }) => [row.id, row.signals])).toEqual([
      ["CC-60", ["merged"]],
      ["CC-61", ["no_pr"]],
    ]);
    // No signal on a task In Progress, which the console flags otherwise.
    expect(JSON.stringify(view.in_progress)).not.toContain("signals");
    // Ten minutes on: read twice more, never within five minutes of the last, nor with zones or plans.
    await t.clock.advance(10 * MINUTE);
    const times = t.sent.filter((r) => r.path === `${PREFIX}task-facts`).map((r) => r.at);
    expect(times).toHaveLength(3);
    for (let i = 1; i < times.length; i++) expect(times[i]! - times[i - 1]!).toBeGreaterThanOrEqual(READER.configEveryMs);
    for (const at of times) {
      expect(t.sent.filter((r) => Math.abs(r.at - at) < 1_000 && /\/(zones|plans)$/.test(r.path))).toEqual([]);
    }
    // A task merged since: its signal shows after the next read of the task facts.
    t.facts.prs.push(stubPr({ task_id: "CC-61", number: 3, title: "CC-61", state: "MERGED", verified: true }));
    await t.clock.advance(5 * MINUTE);
    const later = (await t.call("board.view", { board: BOARD })).result.view;
    expect(later.in_review.rows.map((row: { signals?: string[] }) => row.signals)).toEqual([["merged"], ["merged"]]);
  });

  test("a task-facts read that fails fails nothing else: the board stays ok and the last signals stay", async () => {
    const t = setup();
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-70", title: "Merged", state: "In Review" }));
    t.facts.prs.push(stubPr({ task_id: "CC-70", number: 1, title: "CC-70", state: "MERGED", verified: true }));
    await t.pair();
    await t.call("reader.follow", { follow: true });
    await t.clock.advance(0);
    // Following, with no window: no zones nor plans, so the task facts ride the first full read.
    expect(t.reads()).toEqual(["tasks", "access-requests?state=pending", "task-facts"]);
    expect((await t.call("board.view", { board: BOARD })).result.view.in_review.rows[0].signals).toEqual(["merged"]);
    t.stub.next("/v1/pow/cc-app/task-facts", { status: 500, body: { error: "boom" } });
    t.stub.next("/v1/pow/cc-app/task-facts", { status: 500, body: { error: "boom" } });
    t.stub.next("/v1/pow/cc-app/task-facts", { status: 500, body: { error: "boom" } });
    await t.clock.advance(READER.safetyNetMs + 5_000);
    expect(t.reads().filter((path) => path === "task-facts").length).toBeGreaterThanOrEqual(2);
    const view = (await t.call("board.view", { board: BOARD })).result.view;
    expect(view.status).toBe("ok");
    expect(view.in_review.rows[0].signals).toEqual(["merged"]);
  });
});
