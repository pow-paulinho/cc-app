// How near a task is to the gate (CC-85): the core's copy of the board's rules, asked through
// the core's own door to it (gate-rules.ts, readiness.ts) with what the board writes, answers
// what the board's rules answer. The cases are the board's own, from pow/commitcycle
// apps/api/test/gate.test.ts and apps/api/test/escalation.test.ts at the commit
// core/vendor/commitcycle/PROVENANCE.json names, each named as the board names it; the
// messages the board pins byte for byte are pinned here too. The tasks, zones and requests are
// the board's JSON (GET tasks/<id>, GET zones, GET access-requests), read as the core reads them.

import { describe, expect, test } from "bun:test";
import { checkApprovals } from "../../vendor/commitcycle/apps/api/src/rules.ts";
import { answersFrom, requestRecordsFrom, taskOf, zoneRecordsOf } from "../../src/board/gate-rules.ts";
import { type Readiness, readinessOf } from "../../src/board/readiness.ts";
import { type ZoneFacts, zonesFrom } from "../../src/board/view.ts";
import { type StubRequest, type StubTask, type StubZone, stubRequest, stubTask, stubZone } from "../stub-board.ts";

// The board's tests' scope, clock and zone map (gate.test.ts:12, 27, 29-32).
const BOARD = "acme/commitcycle";
const NOW = new Date("2026-08-04T11:00:00.000Z");
const ZONES: StubZone[] = [
  stubZone({ zone_id: "schema", name: "Database schema", risk: "high", owner: "paulo@commitcycle.com", paths: ["migrations/**"], default_policy: "read-only" }),
  stubZone({ zone_id: "web", name: "Marketing site", risk: "low", owner: "maria@example.com", paths: ["apps/web/**"], default_policy: "read-only" }),
];

/** gate.test.ts:34-45, `scopedTask`: a Todo whose spec the gate takes, writing a low-risk zone. */
const scoped = (id: string, patch: Partial<StubTask> = {}) =>
  stubTask(BOARD, {
    id,
    title: "Add a discount banner",
    state: "Todo",
    goal: "A dismissable banner on the pricing page.",
    non_goals: "Does not change the price or the discount calculation.",
    affected_zones: [{ id: "web", mode: "write" }],
    acceptance_criteria: ["the banner shows", "it can be dismissed", "the price is unchanged"],
    ...patch,
  });

/** gate.test.ts:166-170, `req`: REQ-7, pending, asking to write the schema. */
const request = (task: string, patch: Partial<StubRequest> = {}) =>
  stubRequest({
    id: "REQ-7",
    task_id: task,
    zone_id: "schema",
    mode: "write",
    reason: "add an index",
    alternative: "ship without the index and file it",
    requested_by: "agent",
    created_at: "2026-08-04T09:00:00.000Z",
    ...patch,
  });

/** An approval as the board's tests record one: decided at 10:00 by the zone's owner, for four hours. */
const approved = (id: string, task: string, patch: Partial<StubRequest> = {}) =>
  request(task, { id, state: "approved", decided_by: "paulo@commitcycle.com", decided_at: "2026-08-04T10:00:00.000Z", ttl_hours: 4, ...patch });

/**
 * What the core says of `task` with the board's zone map and `requests`, read as the core reads
 * them, at `now`. Each time, the zones it lists say together what the copy's checkApprovals says
 * of the whole declaration: asking zone by zone changes nothing the copy answers.
 */
function readiness(task: StubTask, requests: StubRequest[] | undefined, options: { zones?: StubZone[]; now?: Date } = {}): Readiness {
  const zones: ZoneFacts[] = zonesFrom({ zones: options.zones ?? ZONES }) ?? [];
  const held = requests && (requestRecordsFrom({ requests }, task.id) ?? undefined);
  const now = options.now ?? NOW;
  const answers = answersFrom(task);
  const said = readinessOf({ board: BOARD, task: task.id, answers, zones, requests: held, now });
  if (said.spec.length === 0 && held) {
    const whole = checkApprovals(taskOf(BOARD, task.id, answers), zoneRecordsOf(zones), held, now).map((failure) => failure.message);
    expect((said.zones ?? []).map((zone) => zone.message)).toEqual(whole);
  }
  return said;
}

describe("E14: the gate refuses an incomplete spec (gate.test.ts:68)", () => {
  test('blocks when "what it must not do" is missing, and says why in plain language', () => {
    const said = readiness(scoped("CC-1", { non_goals: null }), []);
    expect(said.ready).toBe(false);
    const failure = said.spec.find((one) => one.field === "non_goals");
    expect(failure?.message).toMatch(/must NOT do/);
    expect(failure?.message).not.toMatch(/null|undefined|validation/i);
  });

  test.each<[string, Partial<StubTask>]>([
    ["goal", { goal: null }],
    ["acceptance_criteria", { acceptance_criteria: [] }],
  ])("blocks when %s is missing", (field, patch) => {
    const said = readiness(scoped("CC-1", patch), []);
    expect(said.ready).toBe(false);
    expect(said.spec.some((failure) => failure.field === field)).toBe(true);
  });
});

describe("high-risk zones need their owner (gate.test.ts:98)", () => {
  test("refuses to open a high-risk zone with no approval, and names who can, and the command that files the request (CC-586)", () => {
    const said = readiness(scoped("CC-1", { affected_zones: [{ id: "schema", mode: "write" }] }), []);
    expect(said.ready).toBe(false);
    expect(said.zones).toEqual([
      {
        zone: "schema",
        why: "approval",
        message:
          '"Database schema" is high risk and needs paulo@commitcycle.com to approve write access before this can start. ' +
          'File the request: `cycle request-access CC-1 --zone schema --mode write --reason "..." --alternative "..."`',
      },
    ]);
  });

  test("prints one request-access line per refused zone: the command files one zone per run (CC-586)", () => {
    const zones = [
      ...ZONES,
      stubZone({ zone_id: "enforcement", name: "Enforcement layers", risk: "high", owner: "paulo@commitcycle.com", paths: ["packages/hook/**"], default_policy: "deny" }),
    ];
    const task = scoped("CC-9", {
      affected_zones: [
        { id: "schema", mode: "write" },
        { id: "enforcement", mode: "write" },
      ],
    });
    const said = readiness(task, [], { zones });
    expect(said.zones).toHaveLength(2);
    expect(said.zones?.[0]?.message).toContain('`cycle request-access CC-9 --zone schema --mode write --reason "..." --alternative "..."`');
    expect(said.zones?.[1]?.message).toContain('`cycle request-access CC-9 --zone enforcement --mode write --reason "..." --alternative "..."`');
  });

  test("keeps the command out of spec-incomplete refusals: the line renders only for approval-class blocks (CC-586)", () => {
    const said = readiness(scoped("CC-1", { goal: null, non_goals: null, acceptance_criteria: [] }), []);
    expect(said.spec.length).toBeGreaterThan(0);
    for (const failure of said.spec) expect(failure.message).not.toContain("request-access");
    // And unchanged means unchanged: one representative message, byte-exact.
    expect(said.spec.find((failure) => failure.field === "non_goals")?.message).toBe(
      "Say what this must NOT do. This is the field that prevents most accidents — " +
        "name the tempting adjacent change that is out of scope.",
    );
    // The console asks of the zones only once the spec is complete.
    expect(said.zones).toBeUndefined();
  });

  test("allows it once an access request is approved", () => {
    const task = scoped("CC-1", { affected_zones: [{ id: "schema", mode: "write" }] });
    expect(readiness(task, [approved("REQ-1", "CC-1")])).toEqual({ score: 5, spec: [], zones: [], ready: true });
  });

  describe("when a request is already waiting (CC-764)", () => {
    test("names the pending request, its owner and the board, and does not ask for another", () => {
      const said = readiness(scoped("CC-1", { affected_zones: [{ id: "schema", mode: "write" }] }), [request("CC-1")]);
      expect(said.ready).toBe(false);
      expect(said.zones).toEqual([
        {
          zone: "schema",
          why: "approval",
          request: "REQ-7",
          message:
            '"Database schema" is high risk and needs paulo@commitcycle.com to approve write access before this can start. ' +
            "REQ-7 already asks for it and is waiting on paulo@commitcycle.com — do not file another. " +
            "The owner answers it in the console, under Access requests on acme/commitcycle.",
        },
      ]);
      expect(said.zones?.[0]?.message).not.toContain("request-access");
    });

    test.each([
      ["another task", { task_id: "CC-999" }],
      ["a read", { mode: "read" }],
      ["a denied one", { state: "denied", decided_by: "paulo@commitcycle.com", decided_at: "2026-08-04T10:00:00.000Z" }],
    ] as const)("still files the request when the only one on record is %s", (_what, patch) => {
      const said = readiness(scoped("CC-1", { affected_zones: [{ id: "schema", mode: "write" }] }), [request("CC-1", patch)]);
      expect(said.ready).toBe(false);
      expect(said.zones?.[0]?.message).toContain("cycle request-access CC-1 --zone schema --mode write");
      expect(said.zones?.[0]?.request).toBeUndefined();
    });

    test("still opens on the approval, pending duplicates or not", () => {
      const task = scoped("CC-1", { affected_zones: [{ id: "schema", mode: "write" }] });
      expect(readiness(task, [request("CC-1"), approved("REQ-8", "CC-1")]).ready).toBe(true);
    });
  });

  test("does NOT accept another task's approval: that would be a standing unlock", () => {
    const said = readiness(scoped("CC-1", { affected_zones: [{ id: "schema", mode: "write" }] }), [approved("REQ-2", "CC-2")]);
    expect(said.ready).toBe(false);
    expect(said.zones?.[0]?.message).toMatch(/to approve/);
  });

  test("does not require approval to READ a high-risk zone (D-03)", () => {
    expect(readiness(scoped("CC-1", { affected_zones: [{ id: "schema", mode: "read" }] }), []).ready).toBe(true);
  });

  test("rejects a zone that does not exist rather than silently ignoring it", () => {
    const said = readiness(scoped("CC-1", { affected_zones: [{ id: "ghost", mode: "write" }] }), []);
    expect(said.zones?.[0]?.why).toBe("zone");
    expect(said.zones?.[0]?.message).toMatch(/not a zone in this repository/);
    // Not approval-class: request-access for a zone that does not exist would itself be refused.
    expect(said.zones?.[0]?.message).not.toContain("request-access");
  });
});

describe("the owner decides, and the decision has teeth (escalation.test.ts:98)", () => {
  // escalation.test.ts:26-35, `scoped`: a Todo writing the schema.
  const task = scoped("CC-1", {
    title: "Add an index",
    goal: "Waitlist queries are slow.",
    non_goals: "Does not backfill existing rows.",
    affected_zones: [{ id: "schema", mode: "write" }],
    acceptance_criteria: ["the index exists", "signups still work"],
  });

  test("unblocks the gate once approved", () => {
    expect(readiness(task, [request("CC-1")]).ready).toBe(false);
    expect(readiness(task, [approved("REQ-1", "CC-1", { ttl_hours: null })]).ready).toBe(true);
  });

  test("leaves it blocked when denied", () => {
    expect(readiness(task, [request("CC-1", { state: "denied", decided_by: "paulo@commitcycle.com" })]).ready).toBe(false);
  });

  test("E5: an approved READ does not satisfy a write", () => {
    expect(readiness(task, [approved("REQ-1", "CC-1", { mode: "read" })]).ready).toBe(false);
  });

  describe("the TTL the owner chose has to actually run out", () => {
    test("an approval past its TTL stops counting", () => {
      const one = [approved("REQ-1", "CC-1", { ttl_hours: 1 })];
      expect(readiness(task, one, { now: new Date("2026-08-04T10:30:00.000Z") }).zones).toHaveLength(0);
      expect(readiness(task, one, { now: new Date("2026-08-04T11:30:00.000Z") }).zones).toHaveLength(1);
    });

    test('a null TTL means "until the task closes", not "forever unchecked"', () => {
      const unbound = [approved("REQ-1", "CC-1", { ttl_hours: null })];
      expect(readiness(task, unbound, { now: new Date("2027-01-01T00:00:00.000Z") }).zones).toHaveLength(0);
    });

    test("an undecided request has no TTL to expire", () => {
      // approvalExpired({ ttl_hours: 1, decided_at: null }) is false: an approval with no time stays one.
      const undated = [approved("REQ-1", "CC-1", { ttl_hours: 1, decided_at: null })];
      expect(readiness(task, undated, { now: new Date("2030-01-01T00:00:00.000Z") }).ready).toBe(true);
    });
  });
});

describe("Spec n/5, as the console counts it (apps/dashboard/src/lib/task-panel.ts, specScoreOf)", () => {
  test("a task as intake makes it counts the risky areas, declared none, and its quality gate: 2/5", () => {
    const fresh = stubTask(BOARD, { id: "CC-1", title: "Make the pricing page nicer", state: "Triage" });
    const said = readiness(fresh, []);
    expect(said.score).toBe(2);
    expect(said.spec.map((failure) => failure.field)).toEqual(["goal", "non_goals", "acceptance_criteria"]);
  });

  test("every answer and a quality gate is 5/5; no quality gate is 4/5 and still nothing the gate asks", () => {
    expect(readiness(scoped("CC-1"), []).score).toBe(5);
    const ungated = readiness(scoped("CC-1", { quality_gate: "" }), []);
    expect(ungated).toEqual({ score: 4, spec: [], zones: [], ready: true });
  });

  test("risky areas the board holds as no list are unanswered, and still counted, as the console counts them", () => {
    const said = readiness(scoped("CC-1", { affected_zones: null as never }), []);
    expect(said.spec).toEqual([{ field: "affected_zones", message: "Declare which risky areas this touches, or declare none." }]);
    expect(said.score).toBe(5);
  });
});

describe("what the core has not read is not counted for or against a task", () => {
  const task = scoped("CC-1", { affected_zones: [{ id: "schema", mode: "write" }] });

  test("a complete spec with no zone map read is not ready, and says so", () => {
    const answers = answersFrom(task);
    expect(readinessOf({ board: BOARD, task: "CC-1", answers, zones: undefined, requests: [], now: NOW })).toEqual({
      score: 5,
      spec: [],
      unread: "zones",
      ready: false,
    });
  });

  test("a high-risk zone with no requests read is neither waiting nor approved: the requests are unread", () => {
    const said = readiness(task, undefined);
    expect(said).toEqual({ score: 5, spec: [], zones: [], unread: "requests", ready: false });
  });

  test("a zone off the map needs no request to tell", () => {
    const said = readiness(scoped("CC-1", { affected_zones: [{ id: "ghost", mode: "read" }, { id: "schema", mode: "write" }] }), undefined);
    expect(said.zones?.map((zone) => zone.why)).toEqual(["zone"]);
    expect(said.unread).toBe("requests");
  });

  test("a spec the gate refuses asks nothing of the zones, read or not", () => {
    const answers = answersFrom(scoped("CC-1", { goal: "   " }));
    expect(readinessOf({ board: BOARD, task: "CC-1", answers, zones: undefined, requests: undefined, now: NOW })).toEqual({
      score: 4,
      spec: [{ field: "goal", message: "Say what this should do. One sentence is enough." }],
      ready: false,
    });
  });
});

describe("ids as the reader holds them", () => {
  test("a zone whose id runs past the reader's cut is still the zone the task declares, and its request still waits for it", () => {
    const long = `schema-${"x".repeat(45)}`;
    const zones = [stubZone({ zone_id: long, name: "Database schema", risk: "high", owner: "paulo@commitcycle.com" })];
    const task = scoped("CC-1", { affected_zones: [{ id: long, mode: "write" }] });
    const answers = answersFrom(task);
    const held = zonesFrom({ zones }) ?? [];
    // The reader cuts the id: the zone map holds it shorter than the task declares it.
    expect(held[0]?.id).not.toBe(long);
    const requests = requestRecordsFrom({ requests: [request("CC-1", { zone_id: long })] }, "CC-1") ?? [];
    const said = readinessOf({ board: BOARD, task: "CC-1", answers, zones: held, requests, now: NOW });
    expect(said.zones?.map((zone) => [zone.why, zone.request])).toEqual([["approval", "REQ-7"]]);
    expect(said.zones?.[0]?.message).toStartWith('"Database schema" is high risk and needs paulo@commitcycle.com to approve write access');
    // Approved, it is not listed at all.
    const approvals = requestRecordsFrom({ requests: [approved("REQ-8", "CC-1", { zone_id: long })] }, "CC-1") ?? [];
    expect(readinessOf({ board: BOARD, task: "CC-1", answers, zones: held, requests: approvals, now: NOW })).toEqual({
      score: 5,
      spec: [],
      zones: [],
      ready: true,
    });
  });
});
