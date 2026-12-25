// The core's writes (CC-29): the one table of what it can send a board, each sent once,
// never again, counted against the board's budget, and the board's refusal passed on in its
// own words.

import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { BoardClient, type BoardCredential } from "../../src/board/client.ts";
import { WRITE, WRITES, Writes } from "../../src/board/writes.ts";
import { DECISIONS, WRITE_ACTIONS } from "../../src/protocol/messages.ts";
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

/** The writes the stub received since `from`. */
const writesSince = (from: number) => stub.requests.slice(from).filter((request) => request.method !== "GET");

describe("the action table", () => {
  test("holds exactly the listed actions, each mapped to one request under the board", () => {
    expect([...WRITE_ACTIONS]).toEqual([
      "access.decide",
      "task.create",
      "task.file",
      "task.scope",
      "task.todo",
      "task.interview",
      "access.request",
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
    });
    expect(WRITES["access.decide"]({ request: "REQ-7", decision: "denied" })).toEqual({
      method: "POST",
      path: "access-requests/REQ-7/resolve",
      body: { state: "denied", ttl_hours: null, channel: "mac" },
    });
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
      expect(body.ttl_hours).toBeNull();
      expect(DECISIONS as readonly string[]).toContain(body.state);
    }
  });
});
