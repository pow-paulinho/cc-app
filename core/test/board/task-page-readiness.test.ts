// How near a task is to the gate on its page (CC-85): a task in Triage or Todo says its spec
// counted as the console counts it, each answer it lacks in the gate's words, and once its spec
// is complete each zone the gate would refuse it for, from the core's copy of the board's rules
// (readiness.ts); the access requests the board approved, GET access-requests?state=approved, are
// read after each read of the page that worked, after its mentions and beyond the pages' share,
// while the task declares a zone that needs its owner's approval. Against the stub board, which
// answers each as the board's routes do.

import { afterEach, describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import type { TaskPage } from "../../src/board/page-view.ts";
import { Pages } from "../../src/board/pages.ts";
import { Reader, READER } from "../../src/board/reader.ts";
import { dropReadinessToFit, type Readiness } from "../../src/board/readiness.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, type StubTask, startStubBoard, stubRequest, stubTask, stubZone } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_readiness0123456789abcdef";
const MINUTE = 60_000;
const PREFIX = `/v1/${BOARD}/`;
const APPROVED = "access-requests?state=approved";

// The gate's words, as the board's apps/api/src/rules.ts writes them (validateSpec, checkZoneApprovals).
const GOAL = "Say what this should do. One sentence is enough.";
const NON_GOALS =
  "Say what this must NOT do. This is the field that prevents most accidents — name the tempting adjacent change that is out of scope.";
const CRITERIA = "Say how anyone would know this worked. It becomes the checklist at review.";
const ZONES = "Declare which risky areas this touches, or declare none.";
const NEEDS = `"Database schema" is high risk and needs owner@example.com to approve write access before this can start. `;
const waiting = (request: string) =>
  `${NEEDS}${request} already asks for it and is waiting on owner@example.com — do not file another. The owner answers it in the console, under Access requests on ${BOARD}.`;
const toFile = (task: string) =>
  `${NEEDS}File the request: \`cycle request-access ${task} --zone schema --mode write --reason "..." --alternative "..."\``;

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
  /** Paired, with a window showing boards: the reader reads the zone map and the pending requests. */
  const pair = async () => {
    await call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] });
    await call("reader.visible", { visible: true });
    await clock.advance(0);
  };
  const open = async (id: string): Promise<string> => (await call("page.open", { board: BOARD, place: { kind: "task", id } })).result.page;
  const page = async (id: string): Promise<Record<string, any>> => (await call("page.view", { page: id })).result.view;
  const task = async (id: string): Promise<TaskPage> => (await page(id)).task as TaskPage;
  const readiness = async (id: string): Promise<Readiness | undefined> => (await task(id)).readiness;
  const gate = async (task: string, answers: Record<string, unknown> = {}): Promise<Readiness> =>
    (await call("gate.readiness", { board: BOARD, task, answers })).result.readiness;
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX)).map((request) => request.path.slice(PREFIX.length));
  const approvalsRead = () => reads().filter((path) => path === APPROVED).length;
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  const facts = stub.facts();
  facts.zones.push(
    stubZone({ zone_id: "schema", name: "Database schema", risk: "high", owner: "owner@example.com", paths: ["migrations/**"] }),
    stubZone({ zone_id: "web", name: "Marketing site", risk: "low", owner: "maria@example.com", paths: ["apps/web/**"] }),
  );
  return { stub, facts, clock, sent, logged, call, pair, open, page, task, readiness, gate, reads, approvalsRead, at };
}

/** A task in Todo whose spec the gate takes, writing `zone`. */
const scoped = (id: string, zone: string, patch: Partial<StubTask> = {}) =>
  stubTask(BOARD, {
    id,
    title: "An index on the tasks table",
    state: "Todo",
    goal: "The board's lists read the tasks through an index.",
    non_goals: "It does not change a column.",
    acceptance_criteria: ["The board's lists read faster."],
    affected_zones: [{ id: zone, mode: "write" }],
    quality_gate: "visual review",
    ...patch,
  });

describe("a task's page before the gate (CC-85)", () => {
  test("in Todo or Triage: its count, as the console counts it, and each answer it lacks in the gate's order and words; none after the gate", async () => {
    const t = setup();
    t.facts.tasks.push(
      stubTask(BOARD, { id: "CC-31", title: "Nothing answered", state: "Todo" }),
      // The board holds no list of its zones: undeclared, which the gate refuses, and the count still counts.
      stubTask(BOARD, { id: "CC-32", title: "A goal only", state: "Triage", goal: "A goal.", affected_zones: null as unknown as StubTask["affected_zones"] }),
      stubTask(BOARD, { id: "CC-33", title: "Started", state: "In Progress" }),
      // A blank criterion is a criterion to the gate, and a quality gate of none counts as one.
      stubTask(BOARD, { id: "CC-34", title: "Blank", state: "Todo", goal: "A goal.", non_goals: "  ", acceptance_criteria: [" "], quality_gate: "" }),
    );
    await t.pair();
    const todo = await t.open("CC-31");
    const triage = await t.open("CC-32");
    const started = await t.open("CC-33");
    const blank = await t.open("CC-34");
    // Four pages of four reads each: the budget reads them over a few minutes.
    await t.clock.advance(3 * MINUTE);
    expect(await t.readiness(todo)).toEqual({
      score: 2,
      spec: [
        { field: "goal", message: GOAL },
        { field: "non_goals", message: NON_GOALS },
        { field: "acceptance_criteria", message: CRITERIA },
      ],
      ready: false,
    });
    expect(await t.readiness(triage)).toEqual({
      score: 3,
      spec: [
        { field: "non_goals", message: NON_GOALS },
        { field: "acceptance_criteria", message: CRITERIA },
        { field: "affected_zones", message: ZONES },
      ],
      ready: false,
    });
    expect(await t.readiness(started)).toBeUndefined();
    expect(await t.readiness(blank)).toEqual({ score: 3, spec: [{ field: "non_goals", message: NON_GOALS }], ready: false });
    // None declares a zone that needs its owner: the board is not asked for an approval.
    expect(t.approvalsRead()).toBe(0);
  });

  test("its spec complete, writing a low-risk zone: the gate would take it, and the board is not asked for an approval", async () => {
    const t = setup();
    t.facts.tasks.push(scoped("CC-35", "web"));
    await t.pair();
    const id = await t.open("CC-35");
    await t.clock.advance(0);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [], ready: true });
    expect(t.approvalsRead()).toBe(0);
  });

  test("a zone the map does not hold is the gate's refusal, with no request read; the zone map not read yet says so", async () => {
    const t = setup();
    t.facts.tasks.push(scoped("CC-36", "ghost"));
    await t.call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: t.stub.base, key: KEY }] });
    const id = await t.open("CC-36");
    await t.clock.advance(0);
    // No window showed boards: the reader has not read the zone map.
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], unread: "zones", ready: false });
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    expect(await t.readiness(id)).toEqual({
      score: 5,
      spec: [],
      zones: [{ zone: "ghost", why: "zone", message: '"ghost" is not a zone in this repository. Run `cycle sync` if the zone map changed.' }],
      ready: false,
    });
    expect(t.approvalsRead()).toBe(0);
  });

  test("a high-risk zone it writes: the board's approved requests, read after the page; the zone waits on the request that asks for it, or the gate says to file one", async () => {
    const t = setup();
    t.facts.tasks.push(scoped("CC-30", "schema"), scoped("CC-37", "schema"));
    t.facts.requests.push(stubRequest({ id: "REQ-30", task_id: "CC-30", zone_id: "schema", reason: "An index.", created_at: t.at(-MINUTE) }));
    // Another task's approval opens nothing for these.
    t.facts.requests.push(
      stubRequest({ id: "REQ-29", task_id: "CC-29", zone_id: "schema", reason: "Another.", state: "approved", decided_by: "owner@example.com", decided_at: t.at(-MINUTE) }),
    );
    await t.pair();
    const asked = await t.open("CC-30");
    const unasked = await t.open("CC-37");
    // Two pages: the second one's after-reads wait for room in the next minute.
    await t.clock.advance(MINUTE);
    expect(t.approvalsRead()).toBeGreaterThanOrEqual(2);
    expect(await t.readiness(asked)).toEqual({
      score: 5,
      spec: [],
      zones: [{ zone: "schema", why: "approval", request: "REQ-30", message: waiting("REQ-30") }],
      ready: false,
    });
    expect(await t.readiness(unasked)).toEqual({ score: 5, spec: [], zones: [{ zone: "schema", why: "approval", message: toFile("CC-37") }], ready: false });
    // The board and how it went, never which task or zone.
    expect(t.logged.some((line) => /^page pow\/cc-app task \(approvals\): ok, \d+ ms$/.test(line))).toBe(true);
    for (const line of t.logged) expect(line).not.toContain("schema");
  });

  test("its owner's approval, until it runs out: the gate would take it, and then says to file again", async () => {
    const t = setup();
    t.facts.tasks.push(scoped("CC-30", "schema"));
    t.facts.requests.push(
      stubRequest({ id: "REQ-31", task_id: "CC-30", zone_id: "schema", reason: "An index.", state: "approved", decided_by: "owner@example.com", decided_at: t.at(-MINUTE), ttl_hours: 1 }),
      // An approved read never opens a write.
      stubRequest({ id: "REQ-32", task_id: "CC-30", zone_id: "schema", mode: "read", reason: "A look.", state: "approved", decided_by: "owner@example.com", decided_at: t.at(-MINUTE) }),
    );
    await t.pair();
    const id = await t.open("CC-30");
    await t.clock.advance(0);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [], ready: true });
    // An hour on, the approval has run out: the copy says so with the clock, with no read of its own.
    await t.clock.advance(60 * MINUTE);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [{ zone: "schema", why: "approval", message: toFile("CC-30") }], ready: false });
  });

  test("read again with the page's parts and on no change of the reader's; a request decided since is not known until then", async () => {
    const t = setup();
    t.facts.tasks.push(scoped("CC-30", "schema", { updated_at: new Date(0).toISOString() }));
    t.stub.next(`${PREFIX}${APPROVED}`, { status: 403, body: { error: "This key may not read the access requests." } });
    await t.pair();
    const id = await t.open("CC-30");
    await t.clock.advance(0);
    expect(t.approvalsRead()).toBe(1);
    // Refused: whether the owner approved is not known, so the zone is neither listed nor counted.
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [], unread: "requests", ready: false });
    expect(t.logged.some((line) => /task \(approvals\): refused/.test(line))).toBe(true);
    // A minute on, the page's parts are read, and the approvals after them.
    await t.clock.advance(MINUTE + 1_000);
    await t.page(id);
    await t.clock.advance(0);
    expect(t.approvalsRead()).toBe(2);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [{ zone: "schema", why: "approval", message: toFile("CC-30") }], ready: false });

    // A request filed: the reader's next read finds it pending, and the page says the zone waits
    // on it, with no read of the approvals, as no page.view called for the page's parts.
    t.facts.requests.push(stubRequest({ id: "REQ-33", task_id: "CC-30", zone_id: "schema", reason: "An index.", created_at: t.at(0) }));
    await t.clock.advance(READER.everyMs);
    expect(t.approvalsRead()).toBe(2);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [{ zone: "schema", why: "approval", request: "REQ-33", message: waiting("REQ-33") }], ready: false });
    // That page.view called for the parts, a minute old: the approvals are read after them.
    await t.clock.advance(0);
    expect(t.approvalsRead()).toBe(3);

    // Approved: the reader's next read finds it pending no more, and the approvals read before
    // it do not hold it. Whether its owner approved is not known: nothing is read for it.
    const request = t.facts.requests.find((one) => one.id === "REQ-33")!;
    Object.assign(request, { state: "approved", decided_by: "owner@example.com", decided_at: t.at(0), ttl_hours: 4 });
    await t.clock.advance(READER.everyMs);
    expect(t.approvalsRead()).toBe(3);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [], unread: "requests", ready: false });
    // The page's parts, which that page.view called for, and the approvals after them, which hold it.
    await t.clock.advance(0);
    expect(t.approvalsRead()).toBe(4);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [], ready: true });
    // Nothing is read again while no page.view calls for the parts.
    await t.clock.advance(3 * READER.everyMs);
    expect(t.approvalsRead()).toBe(4);
  });

  test("a request denied since they were read is not known either, until the page's parts read them again", async () => {
    const t = setup();
    t.facts.tasks.push(scoped("CC-30", "schema", { updated_at: new Date(0).toISOString() }));
    t.facts.requests.push(stubRequest({ id: "REQ-35", task_id: "CC-30", zone_id: "schema", reason: "An index.", created_at: t.at(-MINUTE) }));
    await t.pair();
    const id = await t.open("CC-30");
    await t.clock.advance(0);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [{ zone: "schema", why: "approval", request: "REQ-35", message: waiting("REQ-35") }], ready: false });
    Object.assign(t.facts.requests.find((one) => one.id === "REQ-35")!, { state: "denied", decided_by: "owner@example.com", decided_at: t.at(0) });
    await t.clock.advance(READER.everyMs);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [], unread: "requests", ready: false });
    await t.clock.advance(0);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [{ zone: "schema", why: "approval", message: toFile("CC-30") }], ready: false });
  });

  test("they go after the mentions, leaving one request of the room beyond the pages' share, and wait for it", async () => {
    const t = setup();
    t.facts.tasks.push(scoped("CC-30", "schema"));
    await t.pair();
    // The reader's full read made four requests this minute; five more make nine. The page's
    // four make 13 and its related tasks 14: one short of the room, which the approvals leave.
    for (let i = 0; i < 5; i++) await t.call("board.check", { board: BOARD });
    const id = await t.open("CC-30");
    await t.clock.advance(0);
    expect(t.approvalsRead()).toBe(0);
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [], unread: "requests", ready: false });
    await t.clock.advance(MINUTE);
    expect(t.approvalsRead()).toBe(1);
    const after = t.reads();
    expect(after.indexOf(APPROVED)).toBeGreaterThan(after.indexOf("tasks/CC-30/mentions"));
    expect(await t.readiness(id)).toEqual({ score: 5, spec: [], zones: [{ zone: "schema", why: "approval", message: toFile("CC-30") }], ready: false });
  });

  test("a task moved to In Progress says it no more, and its approvals are not read again", async () => {
    const t = setup();
    t.facts.tasks.push(scoped("CC-30", "schema", { updated_at: new Date(0).toISOString() }));
    await t.pair();
    const id = await t.open("CC-30");
    await t.clock.advance(0);
    expect((await t.readiness(id))?.score).toBe(5);
    const task = t.facts.tasks.find((one) => one.id === "CC-30")!;
    Object.assign(task, { state: "In Progress", updated_at: t.at(0) });
    await t.clock.advance(READER.everyMs);
    await t.page(id);
    await t.clock.advance(0);
    expect((await t.task(id)).state).toBe("In Progress");
    expect(await t.readiness(id)).toBeUndefined();
    const before = t.approvalsRead();
    t.facts.requests.push(stubRequest({ id: "REQ-34", task_id: "CC-30", zone_id: "schema", reason: "Late.", created_at: t.at(0) }));
    await t.clock.advance(READER.everyMs);
    expect(t.approvalsRead()).toBe(before);
  });

  test("the fixture is the page the core builds of a task in Todo whose zone waits on its owner", async () => {
    const t = setup();
    t.facts.tasks.push(scoped("CC-30", "schema"));
    t.facts.requests.push(stubRequest({ id: "REQ-30", task_id: "CC-30", zone_id: "schema", reason: "An index.", created_at: "2026-12-11T17:00:00.000Z" }));
    await t.pair();
    const id = await t.open("CC-30");
    await t.clock.advance(0);
    const answer = await t.call("page.view", { page: id });
    const fixture = JSON.parse(readFileSync(join(import.meta.dir, "..", "..", "protocol", "fixtures", "page.view", "task-readiness.result.json"), "utf8"));
    expect(problems(MESSAGE_TYPES["page.view.result"]!, fixture)).toEqual([]);
    expect(fixture.result.view).toEqual(answer.result.view);
    expect(fixture.result.view.task.readiness).toEqual({
      score: 5,
      spec: [],
      zones: [{ zone: "schema", why: "approval", request: "REQ-30", message: waiting("REQ-30") }],
      ready: false,
    });
    expect(fixture.result.revision).toBe(createHash("sha256").update(JSON.stringify(fixture.result.view)).digest("hex").slice(0, 16));
  });
});

describe("gate.readiness and the task's page (CC-85)", () => {
  test("it takes the approvals an open page of the task read, and reads nothing itself", async () => {
    const t = setup();
    t.facts.tasks.push(scoped("CC-30", "schema"));
    t.facts.requests.push(stubRequest({ id: "REQ-30", task_id: "CC-30", zone_id: "schema", reason: "An index.", created_at: t.at(-MINUTE) }));
    await t.pair();
    // No page of the task: its approvals are not read.
    expect(await t.gate("CC-30")).toEqual({ score: 5, spec: [], zones: [], unread: "requests", ready: false });
    const id = await t.open("CC-30");
    await t.clock.advance(0);
    const sent = t.reads().length;
    expect(await t.gate("CC-30", { non_goals: "It does not change a column, or another table's index." })).toEqual({
      score: 5,
      spec: [],
      zones: [{ zone: "schema", why: "approval", request: "REQ-30", message: waiting("REQ-30") }],
      ready: false,
    });
    // A zone the person declares as they type that its page does not: still the page's approvals.
    expect(await t.gate("CC-30", { affected_zones: [{ id: "web", mode: "write" }] })).toEqual({ score: 5, spec: [], zones: [], ready: true });
    expect(t.reads()).toHaveLength(sent);
    // Closed, the page's approvals go with it.
    await t.call("page.close", { page: id });
    expect(await t.gate("CC-30")).toEqual({ score: 5, spec: [], zones: [], unread: "requests", ready: false });
  });
});

describe("the page's fit (CC-85)", () => {
  test("a page that passes its line gives up how near the task is to the gate whole, and says it was cut; one under it keeps it", () => {
    const readiness: Readiness = { score: 5, spec: [], zones: [{ zone: "schema", why: "approval", message: toFile("CC-30") }], ready: false };
    const view = { page: "page-1", task: { id: "CC-30", readiness } as Record<string, unknown> };
    const bytes = Buffer.byteLength(JSON.stringify(view), "utf8");
    expect(dropReadinessToFit(view, bytes)).toBe(false);
    expect(view.task.readiness).toEqual(readiness);
    expect(view.task.cut).toBeUndefined();
    expect(dropReadinessToFit(view, bytes - 1)).toBe(true);
    expect(view.task.readiness).toBeUndefined();
    expect(view.task.cut).toBe(true);
    expect(dropReadinessToFit(view, 0)).toBe(false);
  });
});
