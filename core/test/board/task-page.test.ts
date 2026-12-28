// A task's page, complete (CC-35): each part the board returns for a task, read from the
// stub board's answers in the board's own shapes, and the related tasks, asked once when
// the page opens. And the review signals of GET task-facts, which ride the reader's slower
// schedule, on the room's rows In Review.

import { afterEach, describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Pages } from "../../src/board/pages.ts";
import {
  cutPacketToFit,
  dropNoteTextToFit,
  packetFrom,
  relatedFrom,
  relatedPath,
  type TaskPage,
  taskBaseFrom,
  taskPageFrom,
} from "../../src/board/page-view.ts";
import { READER, Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import { reviewsFrom, signalsOf } from "../../src/board/view.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, PACKET_ROWS, PACKET_TEXT, PAGE_MAX_BYTES, PAGE_ROWS, PAGE_TEXT, TASK_PAGE_ROWS } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import {
  type StubBoard,
  type StubProof,
  startStubBoard,
  stubEvent,
  stubGrant,
  stubNote,
  stubPacket,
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
    // The related query names the files the task expected to touch; its overlaps go after it, as
    // it expects files (CC-73), and its mentions last (CC-42).
    expect(t.reads().at(-1)).toBe("tasks/CC-40/mentions");
    expect(t.reads().at(-2)).toBe("tasks/CC-40/overlaps");
    expect(t.reads().at(-3)).toBe(
      "related?q=Can%20the%20core%20read%20the%20board%27s%20audit%3F&task=CC-40&limit=10&paths=core%2Fsrc%2Fboard%2Faudit.ts%2Ccore%2Ftest%2F%2A%2A",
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
    // CC-51: the meta's commit the branch left main at, and what the .md record says.
    expect(task.base_sha).toBe("abc1234");
    expect(task.record_state).toBe("In Review");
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
    for (const key of ["time_box", "plan", "proof", "attention", "grant_details", "suggestion", "base_sha", "record_state", "packet"]) {
      expect(Object.hasOwn(task, key)).toBe(false);
    }
  });
});

describe("what the board saw (CC-51)", () => {
  const A = "The story renders three cards.";
  const B = "Tab reaches each card.";
  const C = "The cards fit a phone.";
  const STRAY = "a claim for a criterion the task does not have";
  const AMENDED = 'Ask amended — the goal was "Ship the cards block (see D-12)"';

  /** CC-60 handed in, with the packet the board would build of it (pow/commitcycle apps/api/test/review-packet.test.ts). */
  function handedIn(t: Setup, packet: Partial<Parameters<typeof stubPacket>[0]> = {}) {
    t.facts.tasks.push(
      stubTask(BOARD, {
        id: "CC-60",
        title: "Cards",
        state: "In Review",
        goal: "Ship the cards block, keyboard first (see D-12)",
        acceptance_criteria: [A, B, C],
        affected_zones: [{ id: "ui", mode: "write" }],
      }),
    );
    t.facts.notes.push(
      stubNote({
        task_id: "CC-60",
        body: "## Done\n- The cards block.\n\n## Different from the ask\n- No carousel (D-7).",
        summary: { done: ["The cards block."], extra: [], different: ["No carousel (D-7)."], verification: [] },
        criteria: { 0: "the story renders three cards", 1: "tab reaches each card", 3: STRAY },
        at: t.at(-60_000),
      }),
    );
    t.facts.packets.set(
      "CC-60",
      stubPacket({
        ask: {
          goal: "Ship the cards block, keyboard first (see D-12)",
          criteria: [
            { n: 1, text: A, claim: "the story renders three cards" },
            { n: 2, text: B, claim: "tab reaches each card" },
            { n: 3, text: C, claim: null },
          ],
          orphan_claims: [{ n: 4, claim: STRAY }],
          zones: [{ id: "ui", mode: "write" }],
          amended: [{ t: t.at(-120_000), actor: "owner@example.com", reason: AMENDED }],
        },
        files: {
          recorded_at: t.at(-60_000),
          watched: true,
          zones_judged: true,
          rows: [
            // In the board's order, by path: one nothing stands behind, one in a zone the task did not declare.
            { path: "docs/cards.md", status: "A", zone: null, declared: null, events: [], on_board: false },
            { path: "src/api/count.ts", status: "M", zone: "api", declared: null, events: [{ t: t.at(-90_000), tool: "Edit" }], on_board: true },
            { path: "src/ui/cards.ts", status: "A", zone: "ui", declared: "write", events: [{ t: t.at(-90_000), tool: "Edit" }, { t: t.at(-80_000), tool: "Write" }], on_board: true },
            { path: "src/ui/list.ts", status: "M", zone: "ui", declared: "write", events: [], on_board: true },
          ],
        },
        labels: {
          criteria: [
            { n: 1, label: "asserted", by: null },
            { n: 2, label: "asserted", by: null },
            { n: 3, label: null, by: null },
          ],
          files: [
            { path: "docs/cards.md", label: "asserted" },
            { path: "src/api/count.ts", label: "observed" },
            { path: "src/ui/cards.ts", label: "observed" },
            { path: "src/ui/list.ts", label: "observed" },
          ],
        },
        counts: { unwitnessed: 1, unwatched: 2 },
        plan: { id: "P-1", title: "Cards", rev: 2, item: { ref: "P-1#1", text: "A Cards block, as D-3 says", state: "in_review", why: "CC-60 is In Review" } },
        decisions: ["D-3", "D-7", "D-12", "D-69"],
        ...packet,
      }),
    );
  }

  test("a recorded packet: each file with its zone, declared or not, its label and its events, the flagged first; the counts, a stray claim, an amendment and the decisions cited", async () => {
    const t = setup();
    handedIn(t);
    await t.pair();
    const id = await t.open("CC-60");
    await t.clock.advance(0);
    const task = await t.task(id);
    expect(task.packet).toEqual({
      watched: true,
      zones_judged: true,
      files: {
        rows: [
          // Asserted, then in a zone the task did not declare: the console flags both.
          { path: "docs/cards.md", status: "A", label: "asserted", events: 0 },
          { path: "src/api/count.ts", status: "M", zone: "api", label: "observed", events: 1 },
          { path: "src/ui/cards.ts", status: "A", zone: "ui", declared: "write", label: "observed", events: 2 },
          { path: "src/ui/list.ts", status: "M", zone: "ui", declared: "write", label: "observed", events: 0 },
        ],
        left_out: 0,
      },
      asserted: 1,
      unwitnessed: 1,
      unwatched: 2,
      orphan_claims: { rows: [{ n: 4, claim: STRAY }], left_out: 0 },
      amended: { rows: [{ at: t.at(-120_000), by: "owner@example.com", reason: AMENDED }], left_out: 0 },
      decisions: { rows: ["D-3", "D-7", "D-12", "D-69"], left_out: 0 },
    });
    // The criteria's labels are the criteria's checks and evidence, and the packet's plan the page's own: neither twice.
    expect(task.criteria.rows.map((row) => row.evidence)).toEqual(["the story renders three cards", "tab reaches each card", undefined]);
    expect(JSON.stringify(task.packet)).not.toContain("A Cards block");
    // A structured note keeps its parts, and its whole text beside them.
    expect(task.note?.parts.map((part) => part.part)).toEqual(["done", "different"]);
    expect(task.note?.text).toBe("## Done\n- The cards block.\n\n## Different from the ask\n- No carousel (D-7).");
  });

  test("no new request: the packet comes with the dossier the page reads, and comes again with its parts a minute on", async () => {
    const t = setup();
    handedIn(t);
    await t.pair();
    const id = await t.open("CC-60");
    await t.clock.advance(0);
    expect(t.reads()).toEqual(["tasks/CC-60", "tasks/CC-60/dossier", "tasks/CC-60/files", "tasks/CC-60/events?limit=25&order=newest", "related?q=Cards&task=CC-60&limit=10", "tasks/CC-60/mentions"]);
    expect((await t.task(id)).packet?.unwatched).toBe(2);
    // The board counts a tool call more that nothing watched: the parts' minute brings it, with the same two reads as before.
    t.facts.packets.get("CC-60")!.counts.unwatched = 3;
    const before = t.reads().length;
    await t.clock.advance(MINUTE);
    await t.page(id);
    await t.clock.advance(0);
    expect(t.reads().slice(before)).toEqual(["tasks/CC-60/dossier", "tasks/CC-60/events?limit=25&order=newest", "tasks/CC-60/mentions"]);
    expect((await t.task(id)).packet?.unwatched).toBe(3);
  });

  test("a board that sends no packet, or not all four of its parts the console needs, gives the page nothing of it", async () => {
    const t = setup();
    handedIn(t);
    t.facts.tasks.push(stubTask(BOARD, { id: "CC-61", title: "Older board", state: "In Review" }));
    await t.pair();
    const none = await t.open("CC-61");
    await t.clock.advance(0);
    expect(Object.hasOwn(await t.task(none), "packet")).toBe(false);
    // Each of ask, files, labels and counts, missing or in another shape.
    const whole = { ...stubPacket() } as Record<string, unknown>;
    expect(packetFrom(whole)).toBeDefined();
    for (const part of ["ask", "files", "labels", "counts"]) {
      expect(packetFrom({ ...whole, [part]: undefined })).toBeUndefined();
      expect(packetFrom({ ...whole, [part]: [] })).toBeUndefined();
    }
    // Plan and decisions are not needed: a packet without them has no decisions.
    expect(packetFrom({ ...whole, plan: undefined, decisions: undefined })?.decisions).toEqual({ rows: [], left_out: 0 });
  });

  test("a hook that never watched, and memory mode: zones are placed, not judged, so a file in an undeclared zone is not flagged", async () => {
    const t = setup();
    handedIn(t);
    const packet = t.facts.packets.get("CC-60")!;
    packet.files.watched = false;
    packet.files.zones_judged = false;
    await t.pair();
    const id = await t.open("CC-60");
    await t.clock.advance(0);
    const shown = (await t.task(id)).packet!;
    expect(shown.watched).toBe(false);
    expect(shown.zones_judged).toBe(false);
    // Only the asserted file first; the rest in the board's order.
    expect(shown.files.rows.map((file) => file.path)).toEqual(["docs/cards.md", "src/api/count.ts", "src/ui/cards.ts", "src/ui/list.ts"]);
    expect(shown.files.rows[1]).toEqual({ path: "src/api/count.ts", status: "M", zone: "api", label: "observed", events: 1 });
  });

  test("page.view's task-review fixture is the page the core builds of a task handed in with its packet, and its revision is its view's", async () => {
    const t = setup();
    handedIn(t);
    t.facts.checks.push({ task_id: "CC-60", idx: 0, checked_by: "owner@example.com", checked_at: t.at(-30_000), text_hash: null });
    t.facts.prs.push(stubPr({ task_id: "CC-60", number: 61, title: "CC-60: the cards block", state: "OPEN", verified: true }));
    // The task's .md record still says In Progress: the move into review did not update it.
    t.facts.metas.push({
      task_id: "CC-60",
      base_sha: "4f2a9c1e8b7d6a5f4e3d2c1b0a9f8e7d6c5b4a39",
      record_state: "In Progress",
      record_owner: null,
      record_seen_at: null,
    });
    t.facts.events.push(stubEvent({ task_id: "CC-60", t: t.at(-60_000), type: "transition", reason: "In Progress → In Review — handed in", actor: "agent" }));
    for (const file of t.facts.packets.get("CC-60")!.files.rows) {
      t.facts.files.push({ task_id: "CC-60", path: file.path, status: file.status, source: "git", recorded_at: t.at(-60_000) });
    }
    await t.pair();
    const id = await t.open("CC-60");
    await t.clock.advance(0);
    const answer = await t.call("page.view", { page: id });
    const path = join(import.meta.dir, "..", "..", "protocol", "fixtures", "page.view", "task-review.result.json");
    const fixture = JSON.parse(readFileSync(path, "utf8"));
    expect(problems(MESSAGE_TYPES["page.view.result"]!, fixture)).toEqual([]);
    expect(fixture.result.view).toEqual(answer.result.view);
    const revision = createHash("sha256").update(JSON.stringify(fixture.result.view)).digest("hex").slice(0, 16);
    expect(fixture.result.revision).toBe(revision);
  });

  test("each list capped and each text cut: its flagged files kept first, its newest amendments; a file with no label of its own reads asserted", () => {
    const many = <T,>(n: number, make: (i: number) => T): T[] => Array.from({ length: n }, (_, i) => make(i));
    const rows = many(PACKET_ROWS.files + 5, (i) => ({ path: `src/f${String(i).padStart(3, "0")}.ts`, status: "M", zone: "ui", declared: "write", events: [], on_board: true }));
    const packet = packetFrom({
      ask: {
        orphan_claims: [...many(PACKET_ROWS.orphan_claims + 2, (i) => ({ n: 10 + i, claim: "x".repeat(PACKET_TEXT.claim + 5) })), { n: "5", claim: "a number as text" }, { n: 6, claim: "" }],
        amended: [...many(PACKET_ROWS.amended + 3, (i) => ({ t: `2026-12-0${(i % 9) + 1}T00:00:00.000Z`, actor: `p${i}@example.com`, reason: `Amendment ${i}` })), { t: "x", actor: "a", reason: "" }],
      },
      files: { watched: true, zones_judged: true, rows: [...rows, { path: "", status: "A" }, { status: "A" }] },
      // The last three labelled asserted, one with a label this core does not know, which reads asserted too.
      labels: {
        files: rows.map((row, i) => ({ path: row.path, label: i < PACKET_ROWS.files + 2 ? "observed" : i === PACKET_ROWS.files + 4 ? "verified" : "asserted" })),
      },
      counts: { unwitnessed: -1, unwatched: "2" },
      decisions: [...many(PACKET_ROWS.decisions + 3, (i) => `D-${i + 1}`), "", 7],
    })!;
    expect(packet.files.rows).toHaveLength(PACKET_ROWS.files);
    expect(packet.files.left_out).toBe(5);
    expect(packet.files.rows.slice(0, 3).map((file) => [file.path, file.label])).toEqual([
      ["src/f102.ts", "asserted"],
      ["src/f103.ts", "asserted"],
      ["src/f104.ts", "asserted"],
    ]);
    expect(packet.files.rows[3]!.path).toBe("src/f000.ts");
    expect(packet.asserted).toBe(3);
    // Counts the board did not give as whole numbers read none.
    expect([packet.unwitnessed, packet.unwatched]).toEqual([0, 0]);
    expect(packet.orphan_claims.rows).toHaveLength(PACKET_ROWS.orphan_claims);
    expect(packet.orphan_claims.left_out).toBe(2);
    expect(packet.orphan_claims.rows[0]).toEqual({ n: 10, claim: `${"x".repeat(PACKET_TEXT.claim - 1)}…` });
    expect(packet.amended.rows.map((row) => row.reason)).toEqual(many(PACKET_ROWS.amended, (i) => `Amendment ${i + 3}`));
    expect(packet.amended.left_out).toBe(3);
    expect(packet.amended.rows[0]).toEqual({ at: "2026-12-04T00:00:00.000Z", by: "p3@example.com", reason: "Amendment 3" });
    expect(packet.decisions.rows).toHaveLength(PACKET_ROWS.decisions);
    expect(packet.decisions.left_out).toBe(3);
    const view = { page: "page-1", board: BOARD, place: { kind: "task", id: "CC-1" }, state: "content", updating: false, task: { ...bare(), packet } };
    expect(problems(MESSAGE_TYPES["page.view.result"]!, { id: 1, result: { page: "page-1", revision: "0123456789abcdef", view } })).toEqual([]);
  });

  test("to fit its line, a page gives up its note's whole text where its parts show it, then rows of what the board saw, its clean files first, and says it was cut", () => {
    const page = { ...bare(), note: { kind: "hand_in" as const, parts: [{ part: "done" as const, items: { rows: ["Done."], left_out: 0 } }], text: "n".repeat(PAGE_TEXT.note) } } as TaskPage;
    page.packet = packetFrom({
      ask: { orphan_claims: [{ n: 4, claim: STRAY }], amended: [{ t: "2026-12-01T00:00:00.000Z", actor: "a", reason: "Older" }, { t: "2026-12-02T00:00:00.000Z", actor: "a", reason: "Newer" }] },
      files: {
        watched: true,
        zones_judged: true,
        rows: [
          { path: "src/a.ts", status: "M", zone: "ui", declared: "write" },
          { path: "src/b.ts", status: "M", zone: "api", declared: null },
          { path: "src/c.ts", status: "M", zone: "ui", declared: "write" },
        ],
      },
      labels: { files: [{ path: "src/a.ts", label: "observed" }, { path: "src/b.ts", label: "observed" }, { path: "src/c.ts", label: "observed" }] },
      counts: { unwitnessed: 1, unwatched: 2 },
      decisions: ["D-1", "D-2"],
    });
    const view = { task: page } as Record<string, unknown>;
    const bytes = () => Buffer.byteLength(JSON.stringify(view), "utf8");
    // Under the line, nothing goes.
    expect(dropNoteTextToFit(view, bytes())).toBe(false);
    expect(cutPacketToFit(view, bytes())).toBe(false);
    expect(page.cut).toBeUndefined();
    // A byte over: the note's whole text goes first, and then the packet need give up nothing.
    expect(dropNoteTextToFit(view, bytes() - 1)).toBe(true);
    expect(page.note?.text).toBeUndefined();
    expect(page.note?.parts).toHaveLength(1);
    expect(page.cut).toBe(true);
    // A note with no parts keeps its text: it is all the note shows.
    const plain = { task: { ...bare(), note: { kind: "hand_in", parts: [], text: "The note." } } } as Record<string, unknown>;
    expect(dropNoteTextToFit(plain, 0)).toBe(false);
    // Then the packet, a row at a time while it is a byte over, least telling first: the clean
    // files, the last first (the file in an undeclared zone came first, and stays); the oldest
    // amendment; the decisions and the claims, the last first; and last the file it flags.
    delete page.cut;
    const packet = page.packet!;
    expect(packet.files.rows.map((file) => file.path)).toEqual(["src/b.ts", "src/a.ts", "src/c.ts"]);
    const gone: string[] = [];
    while (cutPacketToFit(view, bytes() - 1)) {
      gone.push(
        [
          packet.files.rows.map((file) => file.path).join(" "),
          packet.amended.rows.map((row) => row.reason).join(" "),
          packet.decisions.rows.join(" "),
          packet.orphan_claims.rows.map((row) => row.n).join(" "),
        ].join(" | "),
      );
    }
    expect(gone).toEqual([
      "src/b.ts src/a.ts | Older Newer | D-1 D-2 | 4",
      "src/b.ts | Older Newer | D-1 D-2 | 4",
      "src/b.ts | Newer | D-1 D-2 | 4",
      "src/b.ts |  | D-1 D-2 | 4",
      "src/b.ts |  | D-1 | 4",
      "src/b.ts |  |  | 4",
      "src/b.ts |  |  | ",
      " |  |  | ",
    ]);
    expect(view.task).toMatchObject({ cut: true });
    // What it counts, and whether the hook watched, stay.
    expect(page.packet).toEqual({
      watched: true,
      zones_judged: true,
      files: { rows: [], left_out: 3 },
      asserted: 0,
      unwitnessed: 1,
      unwatched: 2,
      orphan_claims: { rows: [], left_out: 1 },
      amended: { rows: [], left_out: 2 },
      decisions: { rows: [], left_out: 2 },
    });
    expect(cutPacketToFit(view, 0)).toBe(false);
  });

  test("a page that would pass 512 KiB through the core gives up its note's whole text and rows of what the board saw before its history's newest page, and says it was cut", async () => {
    const t = setup();
    const wide = (n: number) => "€".repeat(n);
    const many = <T,>(n: number, make: (i: number) => T): T[] => Array.from({ length: n }, (_, i) => make(i));
    t.facts.tasks.push(
      stubTask(BOARD, {
        id: "CC-62",
        title: "Wide",
        state: "In Review",
        goal: wide(PAGE_TEXT.long),
        non_goals: wide(PAGE_TEXT.long),
        acceptance_criteria: many(PAGE_ROWS.criteria, (i) => `${wide(PAGE_TEXT.line - 3)}${i}`),
      }),
    );
    for (let i = 0; i < PAGE_ROWS.files; i++) {
      t.facts.files.push({ task_id: "CC-62", path: `${wide(PAGE_TEXT.path - 3)}${i}`, status: "M", source: "git", recorded_at: t.at(-60_000) });
    }
    const items = many(PAGE_ROWS.note_items, () => wide(PAGE_TEXT.line));
    t.facts.notes.push(
      stubNote({
        task_id: "CC-62",
        body: wide(PAGE_TEXT.note),
        summary: { done: items, extra: items, different: items, verification: items },
        criteria: Object.fromEntries(many(PAGE_ROWS.criteria, (i) => [i, wide(PAGE_TEXT.line)])),
      }),
    );
    for (let i = 0; i < PAGE_ROWS.history; i++) {
      t.facts.events.push(stubEvent({ task_id: "CC-62", t: t.at(-(i + 1) * 1_000), type: "transition", reason: `${wide(PAGE_TEXT.line)} — ${wide(PAGE_TEXT.line)}`, actor: "agent" }));
    }
    const paths = many(PACKET_ROWS.files, (i) => `${wide(PAGE_TEXT.path - 3)}${i}`);
    t.facts.packets.set(
      "CC-62",
      stubPacket({
        ask: { amended: many(PACKET_ROWS.amended, (i) => ({ t: t.at(-i), actor: "owner@example.com", reason: wide(PACKET_TEXT.amended) })) },
        files: { rows: paths.map((path) => ({ path, status: "M", zone: "core", declared: "write" as const, events: [], on_board: true })) },
        labels: { files: paths.map((path, i) => ({ path, label: i % 10 === 0 ? ("asserted" as const) : ("observed" as const) })) },
        counts: { unwitnessed: 4, unwatched: 5 },
      }),
    );
    await t.pair();
    const id = await t.open("CC-62");
    await t.clock.advance(0);
    const answer = await t.call("page.view", { page: id });
    expect(new TextEncoder().encode(JSON.stringify(answer)).length).toBeLessThanOrEqual(PAGE_MAX_BYTES);
    const task = answer.result.view.task as TaskPage;
    expect(task.cut).toBe(true);
    // The note's whole text went, its parts stay; the newest page of history stays whole.
    expect(task.note?.text).toBeUndefined();
    expect(task.note?.parts).toHaveLength(4);
    expect(task.history.rows).toHaveLength(PAGE_ROWS.history);
    // What the board saw gave up clean files from the last: the ten asserted ones lead, and stay,
    // and so do its amendments, while a clean file can give way.
    const packet = task.packet!;
    expect(packet.files.left_out).toBeGreaterThan(0);
    expect(packet.files.rows.length).toBeGreaterThan(10);
    expect(packet.files.rows.length + packet.files.left_out).toBe(PACKET_ROWS.files);
    expect(packet.files.rows.slice(0, 10).every((file) => file.label === "asserted")).toBe(true);
    expect(packet.amended.rows).toHaveLength(PACKET_ROWS.amended);
    expect([packet.asserted, packet.unwitnessed, packet.unwatched]).toEqual([10, 4, 5]);
    // CC-73: a page cut to fit reads on from the oldest it holds, cut or not: here the board holds no older events.
    expect((await t.call("page.more", { page: id })).result).toEqual({ page: id, outcome: "none" });
  });
});

/** A task's page with nothing in it but its task. */
function bare(): TaskPage {
  return taskPageFrom("CC-1", { task: { task: { id: "CC-1", title: "T", state: "In Review" } }, dossier: {}, files: { files: [] }, events: { events: [] } }, null)!;
}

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
    expect(asked()).toEqual(["related?q=The%20task%20page&task=CC-50&limit=10"]);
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
    expect(relatedPath(base)).toBe("related?q=%C3%87a%20%26%20100%25%20%28%C3%BCber%29&task=CC-1&limit=10&paths=a%20b%2F%2A.ts%2Cc%2Cd");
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
    expect(signalsOf(reviews.get("CC-1"), "In Review")).toEqual(["merged", "attention"]);
    // A merge a client reported, not GitHub: no signal.
    expect(signalsOf(reviews.get("CC-2"), "In Review")).toEqual([]);
    // Stale with a pull request open: not 'no PR'.
    expect(signalsOf(reviews.get("CC-3"), "In Review")).toEqual([]);
    expect(signalsOf(reviews.get("CC-4"), "In Review")).toEqual(["no_pr"]);
    expect(signalsOf(reviews.get("CC-5"), "In Review")).toEqual([]);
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
