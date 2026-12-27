// The core's writes (CC-29): the one table of what it can send a board, each sent once,
// never again, counted against the board's budget, and the board's refusal passed on in its
// own words.

import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { type AdminAction, ADMIN_WRITES } from "../../src/board/admin-writes.ts";
import { BoardClient, type BoardCredential } from "../../src/board/client.ts";
import { credentialOf, request, WRITE, WRITES, Writes } from "../../src/board/writes.ts";
import { DECISIONS, MOVE_ACTIONS, PLAN_WRITE_ACTIONS, TIME_BOXES, WRITE_ACTIONS } from "../../src/protocol/messages.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { notSolo, startStubBoard, stubRequest, stubZone } from "../stub-board.ts";

const KEY = "ccm_stubwrites0123456789abcdef";
const stub = startStubBoard({ "pow/cc-app": KEY });
afterAll(() => stub.stop());
const board: BoardCredential = { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY };
const facts = stub.facts();
const signal = () => new AbortController().signal;

/** A runtime on the stub's loopback, with a clock the test moves, real waits, and its log. */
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
let client: BoardClient;
let writes: Writes;
/** The writes these tests meant to send, each once: the last test counts them against what the stub received. */
let meant = 0;

beforeEach(() => {
  clock = testRuntime();
  client = new BoardClient(clock.runtime);
  writes = new Writes(clock.runtime, client);
  facts.members = 1;
  facts.pairer = "owner@example.com";
  facts.requests.length = 0;
  facts.events.length = 0;
  facts.zones.length = 0;
  facts.zones.push(stubZone({ zone_id: "core", name: "The core" }));
  facts.requests.push(
    stubRequest({ id: "REQ-1", task_id: "CC-3", zone_id: "core", reason: "It reads the board." }),
    stubRequest({ id: "REQ-2", task_id: "CC-4", zone_id: "core", mode: "read", reason: "It shows the board." }),
  );
});

/** The actions request() maps; CC-41's rows are sent through their own, admin-writes.test.ts. */
type TableAction = Exclude<(typeof WRITE_ACTIONS)[number], AdminAction>;
const TABLE_ACTIONS = WRITE_ACTIONS.filter((action): action is TableAction => !Object.hasOwn(ADMIN_WRITES, action));
/** Fields that fit each of CC-39's plan actions. */
const PLAN_BODY = { stage_gate: "advise", not_yet: [], phases: [{ key: "f1", title: "One", exit: [], not_yet: [], items: [{ key: "1", text: "An item" }] }] };
const PLAN_FIELDS = {
  "plan.create": { markdown: "## One\n- An item" },
  "plan.change": { plan: "P-2", base_rev: 1, title: "A plan", body: PLAN_BODY },
  "plan.propose": { plan: "P-1", text: "Split the first item." },
  "plan.link": { task: "CC-3", plan: "P-1", item: "1" },
  "plan.unlink": { task: "CC-3" },
  "plan.change.person": { plan: "P-1", base_rev: 1, title: "A plan", body: PLAN_BODY },
  "plan.activate": { plan: "P-2", base_rev: 1 },
  "plan.close": { plan: "P-1", outcome: "achieved" },
  "plan.exit": { plan: "P-1", phase: "f1", hash: "0123456789abcdef0123456789abcdef", checked: true },
  "plan.decide": { plan: "P-1", proposal: 1, decision: "accept" },
  "plan.confirm": { task: "CC-3" },
  "plan.link.person": { task: "CC-3", plan: "P-1", item: "1" },
  "plan.unlink.person": { task: "CC-3" },
};

/** Fields that fit each action, for the tests that go through every row. */
const FIELDS: Record<TableAction, Record<string, unknown>> = {
  "access.decide": { request: "REQ-1", decision: "approved" },
  "task.create": { title: "Add a banner" },
  "task.file": { plan: "P-1", item: "2" },
  "task.scope": { task: "CC-3", goal: "Shows the board." },
  "task.todo": { task: "CC-3" },
  "task.interview": { request: "Add a banner" },
  "access.request": { task: "CC-4", zone: "core", mode: "write", reason: "It needs the core now.", alternative: "It waits for the owner." },
  "access.decide.person": { request: "REQ-1", decision: "approved", time_box: "4h" },
  // CC-40.
  "task.start": { task: "CC-5" },
  "task.pause": { task: "CC-2", reason: "Waits for the owner." },
  "task.cancel": { task: "CC-2", reason: "Not wanted." },
  "task.hand_in": { task: "CC-2", note: "## Done" },
  "task.renew": { task: "CC-2" },
  "task.send_back": { task: "CC-2", reason: "Name the board." },
  "task.check": { task: "CC-2", criterion: 1, checked: true },
  "task.close": { task: "CC-2", evidence: ["https://example.com/pr/1"] },
  // CC-39: plans (plan-writes.test.ts pins each request).
  ...PLAN_FIELDS,
  // CC-74: a task's writes as the person (ask-writes.test.ts pins each request).
  "task.amend": { task: "CC-2", goal: "Shows the board whole." },
  "task.cancel.person": { task: "CC-5", reason: "Covered by CC-8." },
};
const fieldsFor = (action: TableAction) => FIELDS[action];

/** The writes the stub received since `from`. */
const writesSince = (from: number) => stub.requests.slice(from).filter((request) => request.method !== "GET");

describe("the action table", () => {
  test("holds exactly the listed actions, each mapped to one request under the board", () => {
    // CC-40: and the moves of a task, after CC-37's, which move-writes.test.ts pins; CC-39's
    // writes of plans after them, pinned in plan-writes.test.ts; CC-41's rows last.
    expect([...WRITE_ACTIONS]).toEqual([
      "access.decide",
      "task.create",
      "task.file",
      "task.scope",
      "task.todo",
      "task.interview",
      "access.request",
      "access.decide.person",
      ...MOVE_ACTIONS,
      ...PLAN_WRITE_ACTIONS,
      // CC-74: ask-writes.test.ts pins each of these.
      "task.amend",
      "task.cancel.person",
      // CC-41: admin-writes.test.ts pins each of these.
      "settings.mode",
      "settings.failure_policy",
      "settings.pr_policy",
      "settings.proof",
      "zones.edit",
      "member.add",
      "member.role",
      "member.remove",
      "machine.revoke",
      "pair.approve",
      "pair.invite",
      "pair.connector",
    ]);
    expect(Object.keys(WRITES)).toEqual([...WRITE_ACTIONS]);
    expect([...DECISIONS]).toEqual(["approved", "denied"]);
    // Pinned whole: a request changed, or one added, fails here.
    expect(WRITES["access.decide"]({ request: "REQ-7", decision: "approved" })).toEqual({
      method: "POST",
      path: "access-requests/REQ-7/resolve",
      body: { state: "approved", ttl_hours: null, channel: "mac" },
      credential: "machine",
    });
    expect(WRITES["access.decide"]({ request: "REQ-7", decision: "denied" })).toEqual({
      method: "POST",
      path: "access-requests/REQ-7/resolve",
      body: { state: "denied", ttl_hours: null, channel: "mac" },
      credential: "machine",
    });
  });

  // CC-37: the person's decision, with their session and a time box.
  test("names the credential each action carries: the machine key, or the signed-in person's session", () => {
    expect(Object.fromEntries(TABLE_ACTIONS.map((action) => [action, credentialOf(request(action, fieldsFor(action))!)]))).toEqual({
      "access.decide": "machine",
      "task.create": "machine",
      "task.file": "machine",
      "task.scope": "machine",
      "task.todo": "machine",
      "task.interview": "machine",
      "access.request": "machine",
      "access.decide.person": "person",
      // CC-40: a reviewer's two as the person, the other moves with the machine key.
      "task.start": "machine",
      "task.pause": "machine",
      "task.cancel": "machine",
      "task.hand_in": "machine",
      "task.renew": "machine",
      "task.send_back": "machine",
      "task.check": "person",
      "task.close": "person",
      // CC-39: a machine key's plan writes, then a person's.
      "plan.create": "machine",
      "plan.change": "machine",
      "plan.propose": "machine",
      "plan.link": "machine",
      "plan.unlink": "machine",
      "plan.change.person": "person",
      "plan.activate": "person",
      "plan.close": "person",
      "plan.exit": "person",
      "plan.decide": "person",
      "plan.confirm": "person",
      "plan.link.person": "person",
      "plan.unlink.person": "person",
      // CC-74: the ask amended after the gate, and a cancel the board takes only from a person.
      "task.amend": "person",
      "task.cancel.person": "person",
    });
    // CC-41's rows, after it, each with the person's session: admin-writes.test.ts pins each whole.
    expect(WRITE_ACTIONS.slice(TABLE_ACTIONS.length)).toEqual(Object.keys(ADMIN_WRITES) as AdminAction[]);
    expect([...TIME_BOXES]).toEqual(["1h", "4h", "8h", "close"]);
    for (const [box, hours] of [
      ["1h", 1],
      ["4h", 4],
      ["8h", 8],
      ["close", null],
    ] as const) {
      expect(WRITES["access.decide.person"]({ request: "REQ-7", decision: "approved", time_box: box })).toEqual({
        method: "POST",
        path: "access-requests/REQ-7/resolve",
        body: { state: "approved", ttl_hours: hours, channel: "mac" },
        credential: "person",
      });
      // A denial opens nothing, for no time: null, as the console sends it.
      expect(WRITES["access.decide.person"]({ request: "REQ-7", decision: "denied", time_box: box })).toEqual({
        method: "POST",
        path: "access-requests/REQ-7/resolve",
        body: { state: "denied", ttl_hours: null, channel: "mac" },
        credential: "person",
      });
    }
    expect(request("access.decide.person", { request: "REQ-7", decision: "approved" })).toBeNull();
    expect(request("access.decide.person", { request: "REQ-7", decision: "approved", time_box: "2h" })).toBeNull();
    expect(request("access.decide.person", { request: "../x", decision: "approved", time_box: "1h" })).toBeNull();
  });

  test("an action or fields the table does not hold are not sent: nothing reaches the board", async () => {
    const from = stub.requests.length;
    for (const [action, fields] of [
      ["access.decide", { request: "../mcp", decision: "approved" }],
      ["access.decide", { request: "REQ-1/../../x", decision: "approved" }],
      ["access.decide", { request: "REQ-1", decision: "yes" }],
      ["access.decide", { request: "REQ-1" }],
      ["access.decide", null],
      ["task.close", { task: "CC-3" }],
    ] as const) {
      // The test sends what the types refuse.
      await expect(writes.send(board, action as never, fields, signal())).rejects.toThrow();
    }
    expect(stub.requests.length).toBe(from);
  });

  test("a board name that would reach /v1/mcp is refused before anything is sent", async () => {
    const from = stub.requests.length;
    await expect(
      writes.send({ ...board, tenant: "mcp" }, "access.decide", { request: "REQ-1", decision: "approved" }, signal()),
    ).rejects.toThrow();
    expect(stub.requests.length).toBe(from);
  });
});

describe("access.decide on a board with one member", () => {
  test("approves once, with the key and channel mac, in the name of whoever paired the key", async () => {
    const from = stub.requests.length;
    meant++;
    const outcome = await writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, signal());
    expect(outcome).toEqual({ status: "done", recorded_by: "owner@example.com", task: "CC-3" });
    const sent = writesSince(from);
    expect(sent).toHaveLength(1);
    expect(sent[0]).toMatchObject({
      method: "POST",
      path: "/v1/pow/cc-app/access-requests/REQ-1/resolve",
      authorized: true,
      protocol: "1",
    });
    expect(JSON.parse(sent[0]!.body ?? "")).toEqual({ state: "approved", ttl_hours: null, channel: "mac" });
    expect(facts.requests[0]).toMatchObject({ state: "approved", decided_by: "owner@example.com", ttl_hours: null });
    expect(facts.events.at(-1)).toMatchObject({ type: "access_approved", reason: "write on The core — approved — via mac" });
    // The log says which board, which action and how it ended: never the key.
    expect(clock.logged.at(-1)).toMatch(/^write pow\/cc-app: access\.decide, done, \d+ ms$/);
    expect(clock.logged.join("\n")).not.toContain(KEY);
  });

  test("denies once", async () => {
    const from = stub.requests.length;
    meant++;
    const outcome = await writes.send(board, "access.decide", { request: "REQ-2", decision: "denied" }, signal());
    expect(outcome).toEqual({ status: "done", recorded_by: "owner@example.com", task: "CC-4" });
    expect(writesSince(from)).toHaveLength(1);
    expect(facts.requests[1]).toMatchObject({ state: "denied", decided_by: "owner@example.com" });
    expect(facts.events.at(-1)).toMatchObject({ type: "access_denied", reason: "read on The core — denied — via mac" });
  });

  test("counts against the board's budget, and sends nothing once the budget is spent", async () => {
    for (let i = 0; i < 59; i++) expect(client.spend(board)).toBe(true);
    meant++;
    const first = await writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, signal());
    expect(first.status).toBe("done");
    expect(client.sentInLastMinute("pow/cc-app")).toHaveLength(60);
    const from = stub.requests.length;
    const second = await writes.send(board, "access.decide", { request: "REQ-2", decision: "approved" }, signal());
    expect(second).toEqual({
      status: "over_budget",
      message: "This Mac already sent pow/cc-app its most requests in the last minute, so nothing was sent.",
    });
    expect(stub.requests.length).toBe(from);
    // And the reads see the write counted: the budget is the board's.
    expect((await client.get(board, "mode", signal())).kind).toBe("over_budget");
    clock.advance(60_001);
    expect((await client.get(board, "mode", signal())).kind).toBe("ok");
  });

  test("sends nothing to a board that refused the key, or asked to be left alone", async () => {
    stub.next("/v1/pow/cc-app/mode", { status: 401, body: { error: "That session is not valid any more. Sign in again." } });
    expect((await client.get(board, "mode", signal())).kind).toBe("not_paired");
    const from = stub.requests.length;
    expect(await writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, signal())).toEqual({
      status: "failed",
      sent: false,
      message: "pow/cc-app no longer accepts this Mac's key, so nothing was sent.",
    });
    expect(stub.requests.length).toBe(from);

    client = new BoardClient(clock.runtime);
    writes = new Writes(clock.runtime, client);
    stub.next("/v1/pow/cc-app/mode", { status: 429, body: { error: "rate limited" }, headers: { "retry-after": "30" } });
    expect((await client.get(board, "mode", signal())).kind).toBe("paused");
    const paused = await writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, signal());
    expect(paused).toMatchObject({ status: "failed", sent: false });
    expect(stub.requests.length).toBe(from + 1);
  });
});

describe("the board's refusal", () => {
  test("on a team board is its own 403 sentence, word for word, whole past 500 characters", async () => {
    facts.members = 2;
    const from = stub.requests.length;
    meant++;
    const outcome = await writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, signal());
    expect(outcome).toEqual({ status: "refused", http: 403, message: notSolo(2) });
    expect(notSolo(2).length).toBeGreaterThan(500);
    expect(notSolo(2).length).toBeLessThanOrEqual(WRITE.refusalMax);
    expect(writesSince(from)).toHaveLength(1);
    expect(facts.requests[0]?.state).toBe("pending");
    expect(clock.logged.at(-1)).toMatch(/^write pow\/cc-app: access\.decide, refused \(403\), \d+ ms$/);
    expect(clock.logged.join("\n")).not.toContain("members");
  });

  test("of a request already decided, or of one it does not hold, is its 422 sentence, and nothing is sent again", async () => {
    facts.requests[0]!.state = "denied";
    facts.requests[0]!.decided_by = "owner@example.com";
    const from = stub.requests.length;
    meant += 2;
    expect(await writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, signal())).toEqual({
      status: "refused",
      http: 422,
      message: "REQ-1 was already denied by owner@example.com.",
    });
    expect(await writes.send(board, "access.decide", { request: "REQ-9", decision: "approved" }, signal())).toEqual({
      status: "refused",
      http: 422,
      message: "No access request REQ-9.",
    });
    expect(writesSince(from)).toHaveLength(2);
  });

  test("joins every failure's message with a space, takes an error otherwise, and redacts keys", async () => {
    meant += 3;
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", {
      status: 403,
      body: { ok: false, failures: [{ field: "a", message: "First." }, { field: "b", message: "Second." }] },
    });
    expect(await writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, signal())).toEqual({
      status: "refused",
      http: 403,
      message: "First. Second.",
    });
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", { status: 401, body: { error: `Not ${KEY}.` } });
    expect(await writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, signal())).toEqual({
      status: "refused",
      http: 401,
      message: "Not ccm_[redacted].",
    });
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", { status: 409, body: {} });
    expect(await writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, signal())).toEqual({
      status: "refused",
      http: 409,
      message: "pow/cc-app refused it (409).",
    });
  });
});

describe("no usable answer", () => {
  const send = () => writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, signal());

  test("a 5xx is failed, sent, and never sent again", async () => {
    const from = stub.requests.length;
    meant++;
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", { status: 503, text: "<!doctype html>", noProtocolHeader: true });
    const outcome = await send();
    expect(outcome).toMatchObject({ status: "failed", sent: true });
    expect(outcome.status === "failed" && outcome.message).toContain("answered 503, and nothing was sent again.");
    expect(outcome.status === "failed" && outcome.message).toContain("The board may have done it");
    expect(writesSince(from)).toHaveLength(1);
  });

  test("an answer that never ends is failed after the write's own time, and never sent again", async () => {
    const from = stub.requests.length;
    meant++;
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", { delayMs: 500, body: { ok: true } });
    // Here the runtime's waits last 5 ms: the write's own 10 s runs out at once.
    writes = new Writes({ ...clock.runtime, sleep: (ms, signal) => sleep(Math.min(ms, 5), signal) }, client);
    const outcome = await send();
    expect(outcome).toMatchObject({ status: "failed", sent: true });
    expect(outcome.status === "failed" && outcome.message).toContain(
      `did not answer within ${WRITE.requestTimeoutMs / 1000} s, and nothing was sent again.`,
    );
    await Bun.sleep(600);
    expect(writesSince(from)).toHaveLength(1);
  });

  test("a redirect is not followed, and a web page or an answer without the header is not the board's", async () => {
    const from = stub.requests.length;
    meant += 3;
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", {
      status: 302,
      headers: { location: "https://sso.example.com/" },
      body: {},
    });
    expect(await send()).toMatchObject({ status: "failed", sent: true });
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", { status: 403, text: "<!doctype html><title>Access</title>" });
    expect(await send()).toMatchObject({ status: "failed", sent: true });
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", { status: 200, body: { ok: true }, noProtocolHeader: true });
    expect(await send()).toMatchObject({ status: "failed", sent: true });
    expect(writesSince(from)).toHaveLength(3);
    expect(facts.requests[0]?.state).toBe("pending");
  });

  test("an address nothing answers at is failed, sent, and never tried again", async () => {
    const closed = Bun.serve({ hostname: "127.0.0.1", port: 0, fetch: () => new Response("") });
    const base = `http://127.0.0.1:${closed.port}`;
    closed.stop(true);
    const outcome = await writes.send({ ...board, base }, "access.decide", { request: "REQ-1", decision: "approved" }, signal());
    expect(outcome).toMatchObject({ status: "failed", sent: true });
    expect(client.sentInLastMinute("pow/cc-app")).toHaveLength(1);
  });

  test("aborted, it rejects with an AbortError and sends nothing again", async () => {
    const from = stub.requests.length;
    meant++;
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", { delayMs: 300, body: { ok: true } });
    // The write's own time is the real 10 s: the abort comes first.
    const controller = new AbortController();
    const pending = writes.send(board, "access.decide", { request: "REQ-1", decision: "approved" }, controller.signal);
    await Bun.sleep(30);
    controller.abort();
    await expect(pending).rejects.toThrow("aborted");
    await Bun.sleep(350);
    expect(writesSince(from)).toHaveLength(1);
  });
});

// CC-37: a decision as the person signed in on this Mac, with their session.
describe("access.decide.person, with the signed-in person's session", () => {
  /** A live session of the stub's, as verify would have made it: tests here skip the mail. */
  const signIn = (email = "owner@example.com") => {
    const token = `stubsession${Math.random().toString(36).slice(2)}0123456789abcdef`.slice(0, 43);
    stub.sessions.push({
      token,
      email,
      label: "mac",
      created_at: "2026-12-25T09:00:00.000Z",
      expires_at: "2027-01-24T09:00:00.000Z",
      last_seen_at: null,
    });
    return token;
  };
  const decide = (token: string | undefined, fields: Record<string, unknown> = {}, onSignedOut?: (session: string) => void) =>
    writes.send(
      board,
      "access.decide.person",
      { request: "REQ-1", decision: "approved", time_box: "4h", ...fields },
      signal(),
      token,
      onSignedOut,
    );

  beforeEach(() => {
    stub.sessions.length = 0;
    stub.users.length = 0;
    stub.users.push({ email: "owner@example.com", orgs: { pow: "owner" } });
  });

  test("on a team board, decides once as the zone's owner, with their session, channel mac and the time box", async () => {
    facts.members = 2;
    const token = signIn();
    const from = stub.requests.length;
    meant++;
    expect(await decide(token)).toEqual({ status: "done", recorded_by: "owner@example.com", task: "CC-3" });
    const sent = writesSince(from);
    expect(sent).toHaveLength(1);
    expect(sent[0]).toMatchObject({ method: "POST", path: "/v1/pow/cc-app/access-requests/REQ-1/resolve", authorized: true });
    expect(JSON.parse(sent[0]!.body ?? "")).toEqual({ state: "approved", ttl_hours: 4, channel: "mac" });
    expect(facts.requests[0]).toMatchObject({ state: "approved", decided_by: "owner@example.com", ttl_hours: 4 });
    expect(facts.events.at(-1)).toMatchObject({
      type: "access_approved",
      actor: "owner@example.com",
      reason: "write on The core — approved — for 4h — via mac",
    });
    expect(clock.logged.at(-1)).toMatch(/^write pow\/cc-app: access\.decide\.person, done, \d+ ms$/);
    expect(clock.logged.join("\n")).not.toContain(token);
  });

  test("each time box is the board's ttl_hours, and a denial carries none", async () => {
    facts.members = 2;
    const token = signIn();
    facts.requests.push(
      stubRequest({ id: "REQ-3", task_id: "CC-5", zone_id: "core", reason: "It reads." }),
      stubRequest({ id: "REQ-4", task_id: "CC-6", zone_id: "core", reason: "It reads." }),
    );
    const from = stub.requests.length;
    meant += 4;
    expect((await decide(token, { request: "REQ-1", time_box: "1h" })).status).toBe("done");
    expect((await decide(token, { request: "REQ-2", time_box: "8h" })).status).toBe("done");
    expect((await decide(token, { request: "REQ-3", time_box: "close" })).status).toBe("done");
    expect((await decide(token, { request: "REQ-4", decision: "denied", time_box: "8h" })).status).toBe("done");
    expect(writesSince(from).map((request) => JSON.parse(request.body ?? "").ttl_hours)).toEqual([1, 8, null, null]);
    expect(facts.requests.map((request) => request.state)).toEqual(["approved", "approved", "approved", "denied"]);
  });

  test("with no session held, nothing is sent", async () => {
    const from = stub.requests.length;
    expect(await decide(undefined)).toEqual({
      status: "failed",
      sent: false,
      message: `This Mac is not signed in at ${new URL(stub.base).host}, so nothing was sent.`,
    });
    expect(stub.requests.length).toBe(from);
  });

  test("the zone's owner check and the placeholder's are the board's, in its words", async () => {
    facts.members = 2;
    const token = signIn();
    meant += 3;
    facts.zones[0]!.owner = "pat@example.com";
    const owned = await decide(token);
    expect(owned).toEqual({
      status: "refused",
      http: 403,
      message:
        "core is owned by pat@example.com, and this answer would come from owner@example.com. " +
        "An approval attributed to somebody who did not give it is worth less than no approval.",
    });
    // A placeholder's zone: an owner of the organization answers it, a member does not.
    facts.zones[0]!.owner = "todo@example.com";
    stub.users[0]!.orgs = { pow: "member" };
    const member = await decide(token);
    expect(member).toMatchObject({ status: "refused", http: 403 });
    expect(member.status === "refused" && member.message).toContain(
      "core has no owner yet (todo@example.com is cycle init's placeholder), so an owner of this organization answers its requests, and owner@example.com is not one.",
    );
    stub.users[0]!.orgs = { pow: "owner" };
    expect(await decide(token)).toEqual({ status: "done", recorded_by: "owner@example.com", task: "CC-3" });
  });

  test("a session the board no longer takes is refused 401 and heard, so the core forgets it", async () => {
    const token = signIn();
    stub.sessions.length = 0;
    const heard: string[] = [];
    meant++;
    const outcome = await decide(token, {}, (session) => heard.push(session));
    expect(outcome).toEqual({ status: "refused", http: 401, message: "That session is not valid any more. Sign in again." });
    expect(heard).toEqual([token]);
    expect(facts.requests[0]?.state).toBe("pending");
  });

  test("a key the board refused does not stop it; a paused board does", async () => {
    const token = signIn();
    stub.next("/v1/pow/cc-app/mode", { status: 401, body: { error: "That session is not valid any more. Sign in again." } });
    expect((await client.get(board, "mode", signal())).kind).toBe("not_paired");
    meant++;
    expect((await decide(token)).status).toBe("done");
    client = new BoardClient(clock.runtime);
    writes = new Writes(clock.runtime, client);
    stub.next("/v1/pow/cc-app/mode", { status: 429, body: { error: "rate limited" }, headers: { "retry-after": "30" } });
    expect((await client.get(board, "mode", signal())).kind).toBe("paused");
    const from = stub.requests.length;
    expect(await decide(token, { request: "REQ-2" })).toMatchObject({ status: "failed", sent: false });
    expect(stub.requests.length).toBe(from);
  });

  test("the board's words never carry the session back", async () => {
    const token = signIn();
    meant++;
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", { status: 403, body: { error: `Not with ${token}.` } });
    const outcome = await decide(token);
    expect(outcome).toEqual({ status: "refused", http: 403, message: "Not with [session]." });
    expect(JSON.stringify(outcome)).not.toContain(token);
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
      expect(request.method).toBe("POST");
      expect(request.path).toMatch(/^\/v1\/pow\/cc-app\/access-requests\/REQ-[0-9]+\/resolve$/);
      const body = JSON.parse(request.body ?? "");
      expect(Object.keys(body).sort()).toEqual(["channel", "state", "ttl_hours"]);
      expect(body.channel).toBe("mac");
      // Null, or the time box of a person's approval (CC-37).
      expect([null, 1, 4, 8]).toContain(body.ttl_hours);
      if (body.state === "denied") expect(body.ttl_hours).toBeNull();
      expect(DECISIONS as readonly string[]).toContain(body.state);
    }
  });
});
