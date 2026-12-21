// Pairing against the stub board: pair.start, the poll every 2 seconds, pair.wait,
// pair.cancel and pair.revoke, in this process on a clock the test moves, and in the real
// core as the app runs it. The last test holds every request these tests sent to
// pairing's three: POST and DELETE /v1/pair, and GET /v1/pair/<poll token>.

import { afterAll, describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { PAIRING, Pairings } from "../../src/pairing/pairing.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type Queued, type StubBoard, startStubBoard } from "../stub-board.ts";
import { fetchError, type Sent, TestClock, testRuntime } from "../test-clock.ts";

const LABEL = "CC for Mac · Mac15,6 · 2026-12-12";
const KEY = "ccm_0123456789abcdef0123456789abcdef";
const START = Date.parse("2026-12-12T09:00:00.000Z");

/** Every request each test sent, by the runtime that sent it or by the stub that got it. */
const everySent: Array<{ method: string; path: string }> = [];
const stubs: StubBoard[] = [];
afterAll(() => {
  for (const stub of stubs) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/**
 * A core in this process whose fetch the stub answers, on a clock the test moves. The
 * stub's own clock is the test's, so a code's 10 minutes pass when the test says.
 */
function pairingCore(options: { boards?: Record<string, string>; frozenBoardClock?: boolean } = {}) {
  const clock = new TestClock(START);
  const stub = startStubBoard(options.boards ?? {}, { now: options.frozenBoardClock ? () => START : () => clock.now });
  stubs.push(stub);
  const { runtime, sent, logged, hold, holdAnswers, reset, fail } = testRuntime(clock, stub);
  const client = new BoardClient(runtime);
  const core = new Core(runtime, client, new Registry(client, runtime), undefined, new Pairings(runtime));
  let id = 0;
  const answers: Answer[] = [];
  /** One request, answered: every answer must fit the protocol's schema for it. */
  const call = async (method: string, params: unknown, timeout_ms = 15_000): Promise<Answer> => {
    const answer = (await core.handle(JSON.stringify({ id: ++id, method, params, timeout_ms }))) as Answer;
    const type = answer.error ? "error" : `${method}.result`;
    expect(problems(MESSAGE_TYPES[type]!, answer)).toEqual([]);
    answers.push(answer);
    return answer;
  };
  const start = async () => {
    const answer = await call("pair.start", { base: stub.base, label: LABEL });
    expect(answer.result?.status).toBe("waiting");
    return answer.result as { pairing: string; code: string; expires_at: string };
  };
  const gets = () => sent.filter((request) => request.method === "GET");
  return {
    clock,
    stub,
    core,
    call,
    start,
    sent,
    gets,
    logged,
    hold,
    holdAnswers,
    reset,
    fail,
    answers,
    /** Checked by each test at its end: no answer and no log line holds a poll token. */
    done() {
      everySent.push(...sent);
      const tokens = stub.pairings.map((pairing) => pairing.pollToken);
      for (const text of [...answers.map((a) => JSON.stringify(a)), ...logged]) {
        for (const token of tokens) expect(text).not.toContain(token);
        expect(text).not.toMatch(/pair_[0-9a-f]{8,}/);
      }
      for (const line of logged) expect(line).not.toMatch(/ccm_[0-9a-f]{8,}/);
    },
  };
}

const at = (sent: Sent[]) => sent.map((request) => request.at - START);

describe("asking for a code", () => {
  test("pair.start sends one POST with the label, and answers the code and its expiry, never the poll token", async () => {
    const t = pairingCore();
    const answer = await t.call("pair.start", { base: t.stub.base, label: LABEL });
    const pairing = t.stub.pairings[0]!;
    expect(answer.result).toEqual({
      status: "waiting",
      pairing: expect.stringMatching(/^[0-9a-f-]{36}$/),
      code: pairing.code,
      expires_at: "2026-12-12T09:10:00.000Z",
    });
    expect(pairing.code).toMatch(/^[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}$/);
    expect(pairing.label).toBe(LABEL);
    expect(t.sent.map((r) => `${r.method} ${r.path}`)).toEqual(["POST /v1/pair"]);
    expect(t.stub.requests[0]).toMatchObject({ method: "POST", authorized: false, protocol: "1" });
    expect(t.logged).toEqual(["pairing: 127.0.0.1:" + new URL(t.stub.base).port + " gave a code"]);
    t.done();
  });

  test.each<{ name: string; answer: Queued; message: (host: string) => string }>([
    {
      name: "a 429 from the door",
      answer: {
        status: 429,
        body: { ok: false, failures: [{ field: "rate", message: "Too many attempts from here. Wait a minute and try again." }] },
        headers: { "cc-rate": "limited" },
      },
      message: () => "Too many attempts from here. Wait a minute and try again.",
    },
    {
      name: "a 503",
      answer: { status: 503, body: { error: "down" } },
      message: (host: string) => `${host} answered 503, and nothing was sent again.`,
    },
    {
      name: "a 426",
      answer: {
        status: 426,
        body: { error: "this client speaks cc-protocol 0 and the board requires 1 or newer — upgrade the CLI" },
      },
      message: () => "this client speaks cc-protocol 0 and the board requires 1 or newer — upgrade the CLI",
    },
    {
      name: "a redirect to a sign-in",
      answer: { status: 302, headers: { location: "https://sso.example.com/login" }, noProtocolHeader: true },
      message: (host: string) => `${host} redirected to sso.example.com: something stands in front of the board, such as a sign-in.`,
    },
    {
      name: "a 201 from a page that is not the board",
      answer: { status: 201, text: "<!doctype html><title>Welcome</title>", noProtocolHeader: true },
      message: (host: string) => `${host} answered with a web page, not the board's API.`,
    },
  ])("pair.start is sent once and reports $name in the board's words", async ({ answer, message }) => {
    const t = pairingCore();
    t.stub.next("/v1/pair", answer, undefined, "POST");
    const host = new URL(t.stub.base).host;
    expect((await t.call("pair.start", { base: t.stub.base, label: LABEL })).result).toEqual({
      status: "failed",
      message: message(host),
    });
    await t.clock.advance(120_000);
    expect(t.sent.map((r) => r.method)).toEqual(["POST"]);
    t.done();
  });

  test("a POST that gets no answer within 10 seconds is reported, and not sent again", async () => {
    const t = pairingCore();
    const release = t.hold("/v1/pair");
    const answering = t.call("pair.start", { base: t.stub.base, label: LABEL });
    await t.clock.advance(PAIRING.requestTimeoutMs);
    const host = new URL(t.stub.base).host;
    expect((await answering).result).toEqual({
      status: "failed",
      message: `${host} did not answer within 10 s, and nothing was sent again.`,
    });
    await release();
    await t.clock.advance(120_000);
    expect(t.sent.map((r) => r.method)).toEqual(["POST"]);
    expect(t.stub.pairings).toHaveLength(0);
    t.done();
  });

  test("a POST whose connection is closed under it is reported, and not sent again", async () => {
    const t = pairingCore();
    t.reset("/v1/pair", "POST");
    const host = new URL(t.stub.base).host;
    expect((await t.call("pair.start", { base: t.stub.base, label: LABEL })).result).toEqual({
      status: "failed",
      message: `Could not reach ${host}: the connection was reset, and nothing was sent again.`,
    });
    await t.clock.advance(120_000);
    expect(t.sent.map((r) => `${r.method} ${r.path}`)).toEqual(["POST /v1/pair"]);
    t.done();
  });

  test("the door's ten a minute: an eleventh POST or DELETE within the minute is refused, in the board's words", async () => {
    const t = pairingCore();
    for (let i = 0; i < 6; i++) await t.start();
    for (let i = 0; i < 4; i++) {
      expect((await t.call("pair.revoke", { base: t.stub.base, key: KEY })).result.status).toBe("not_held");
    }
    expect((await t.call("pair.start", { base: t.stub.base, label: LABEL })).result).toEqual({
      status: "failed",
      message: "Too many attempts from here. Wait a minute and try again.",
    });
    expect(t.stub.pairings).toHaveLength(6);
    await t.clock.advance(60_000);
    await t.start();
    expect(t.stub.pairings).toHaveLength(7);
    t.done();
  });

  test("pair.start and pair.revoke reach only https, or http on this machine", async () => {
    const t = pairingCore();
    for (const [method, params] of [
      ["pair.start", { base: "http://dash.commitcycle.com", label: LABEL }],
      ["pair.revoke", { base: "http://dash.commitcycle.com", key: KEY }],
    ] as const) {
      expect(await t.call(method, params)).toMatchObject({
        error: { code: "invalid_params", message: "$.params.base must be https, or http on this machine." },
      });
    }
    expect(t.sent).toHaveLength(0);
    t.done();
  });
});

describe("waiting for the key", () => {
  test("the core asks every 2 seconds, and pair.wait hands over the key once, for the board the person chose", async () => {
    const t = pairingCore();
    const { pairing, code } = await t.start();
    await t.clock.advance(6_000);
    expect(at(t.gets())).toEqual([2_000, 4_000, 6_000]);
    expect(t.gets()[0]?.path).toBe(`/v1/pair/${t.stub.pairings[0]?.pollToken}`);
    expect(t.stub.requests.filter((r) => r.method === "GET").every((r) => !r.authorized && r.protocol === "1")).toBe(true);

    const waiting = t.call("pair.wait", { pairing });
    expect(t.stub.approve(code, "pow/commitcycle")).toBeNull();
    await t.clock.advance(2_000);
    const machine = t.stub.machines[0]!;
    expect((await waiting).result).toEqual({
      pairing,
      status: "paired",
      tenant: "pow",
      repo: "commitcycle",
      key: machine.key,
    });
    expect(machine.label).toBe(LABEL);
    // The poll stops, and the core forgets the pairing and its key.
    await t.clock.advance(10_000);
    expect(t.gets()).toHaveLength(4);
    expect(await t.call("pair.wait", { pairing })).toEqual({
      id: expect.any(Number),
      error: { code: "unknown_pairing", message: `This core holds no pairing ${pairing}.` },
    });
    expect(t.logged).toContain("pairing: ended paired with pow/commitcycle");
    t.done();
  });

  test("a key handed over while nobody waits is held until a pair.wait takes it", async () => {
    const t = pairingCore();
    const { pairing, code } = await t.start();
    t.stub.approve(code, "pow/cc-app");
    await t.clock.advance(60_000);
    expect(t.gets()).toHaveLength(1);
    expect((await t.call("pair.wait", { pairing })).result).toMatchObject({ status: "paired", key: t.stub.machines[0]?.key });
    t.done();
  });

  test("a pair.wait whose time runs out is answered timeout and takes nothing: the next one gets the key", async () => {
    const t = pairingCore();
    const { pairing, code } = await t.start();
    expect(await t.call("pair.wait", { pairing }, 100)).toMatchObject({
      error: { code: "timeout", message: "pair.wait did not finish within 100 ms." },
    });
    t.stub.approve(code, "pow/cc-app");
    await t.clock.advance(2_000);
    expect((await t.call("pair.wait", { pairing })).result.status).toBe("paired");
    t.done();
  });

  test.each([
    {
      name: "expired after 10 minutes",
      make: async (t: ReturnType<typeof pairingCore>) => {
        await t.clock.advance(10 * 60_000);
      },
      status: "gone",
      message: "That pairing expired — codes last 10 minutes. Run it again.",
      polls: 300,
    },
    {
      name: "unknown to the board",
      make: async (t: ReturnType<typeof pairingCore>) => {
        t.stub.pairings.splice(0);
        await t.clock.advance(2_000);
      },
      status: "gone",
      message: "That pairing does not exist.",
      polls: 1,
    },
    {
      name: "already collected",
      make: async (t: ReturnType<typeof pairingCore>) => {
        t.stub.pairings[0]!.collected = true;
        await t.clock.advance(2_000);
      },
      status: "lost",
      message: "That pairing was already collected.",
      polls: 1,
    },
  ])("a code $name ends the pairing with the board's own message", async ({ make, status, message, polls }) => {
    const t = pairingCore();
    const { pairing } = await t.start();
    const waiting = t.call("pair.wait", { pairing });
    await make(t);
    expect((await waiting).result).toEqual({ pairing, status, message });
    expect(t.gets()).toHaveLength(polls);
    await t.clock.advance(10_000);
    expect(t.gets()).toHaveLength(polls);
    t.done();
  });

  test("a collect answer lost on the way is reported lost, and the machine the board made stays live", async () => {
    const t = pairingCore();
    const { pairing, code } = await t.start();
    t.stub.approve(code, "pow/cc-app");
    t.stub.dropCollect(code);
    const waiting = t.call("pair.wait", { pairing });
    await t.clock.advance(4_000);
    expect((await waiting).result).toEqual({ pairing, status: "lost", message: "That pairing was already collected." });
    // The key was made on the first poll, whose answer never arrived; the second learned it.
    expect(at(t.gets())).toEqual([2_000, 4_000]);
    expect(t.stub.machines).toHaveLength(1);
    expect(t.stub.opens(t.stub.machines[0]!.key)).toBe("pow/cc-app");
    t.done();
  });

  test("the poll asks again after no answer, a 5xx or a 429, and gives up 11 minutes on", async () => {
    // The board's clock stands still: its code never expires, and only the core's limit ends the wait.
    const t = pairingCore({ frozenBoardClock: true });
    const { pairing } = await t.start();
    t.stub.next("/v1/pair/", { status: 503, body: { error: "down" } }, undefined, "GET");
    t.stub.next(
      "/v1/pair/",
      { text: "{not json", status: 200, headers: { "content-type": "application/json; charset=utf-8" } },
      undefined,
      "GET",
    );
    t.stub.next(
      "/v1/pair/",
      { status: 429, body: { ok: false, failures: [{ field: "rate", message: "Too many requests. Slow down and try again shortly." }] } },
      undefined,
      "GET",
    );
    await t.clock.advance(6_000);
    await t.clock.advance(PAIRING.slowDownMs);
    expect(at(t.gets())).toEqual([2_000, 4_000, 6_000, 6_000 + PAIRING.slowDownMs]);
    const waiting = t.call("pair.wait", { pairing });
    await t.clock.advance(PAIRING.pollLimitMs);
    const host = new URL(t.stub.base).host;
    expect((await waiting).result).toEqual({
      pairing,
      status: "failed",
      message: `${host} did not hand over a key before the code expired: ask for a new code.`,
    });
    const polls = t.gets().length;
    await t.clock.advance(60_000);
    expect(t.gets()).toHaveLength(polls);
    t.done();
  });

  test("a sign-in in front of the board ends the pairing, with the reason", async () => {
    const t = pairingCore();
    const { pairing } = await t.start();
    t.stub.next("/v1/pair/", { status: 200, text: "<!doctype html><title>Sign in</title>", noProtocolHeader: true }, undefined, "GET");
    const waiting = t.call("pair.wait", { pairing });
    await t.clock.advance(2_000);
    expect((await waiting).result).toEqual({
      pairing,
      status: "failed",
      message: `${new URL(t.stub.base).host} answered with a web page, not the board's API.`,
    });
    t.done();
  });

  test("a poll that gets no answer within 10 seconds counts as none: the next goes out 2 seconds later, never two at once", async () => {
    const t = pairingCore();
    const { pairing, code } = await t.start();
    const release = t.hold("/v1/pair/");
    const waiting = t.call("pair.wait", { pairing }, 60_000);
    await t.clock.advance(11_900);
    // The first poll, at 2 s, is still on its way: no other goes out meanwhile.
    expect(at(t.gets())).toEqual([2_000]);
    // At 12 s its 10 seconds are up, and it counts as no answer; the next goes 2 seconds on.
    await t.clock.advance(2_100);
    expect(at(t.gets())).toEqual([2_000, 14_000]);
    // The person types the code, and the board answers that poll within its 10 seconds.
    t.stub.approve(code, "pow/cc-app");
    await t.clock.advance(5_000);
    expect(at(t.gets())).toEqual([2_000, 14_000]);
    await release();
    expect((await waiting).result).toEqual({
      pairing,
      status: "paired",
      tenant: "pow",
      repo: "cc-app",
      key: t.stub.machines[0]!.key,
    });
    // The first poll never reached the board, and the second made the one key.
    expect(t.stub.machines).toHaveLength(1);
    await t.clock.advance(60_000);
    expect(at(t.gets())).toEqual([2_000, 14_000]);
    t.done();
  });

  test("pair.cancel while the poll that collects the key is on its way waits for its answer: the key reaches pair.wait", async () => {
    const t = pairingCore();
    const { pairing, code } = await t.start();
    t.stub.approve(code, "pow/cc-app");
    const release = t.holdAnswers("/v1/pair/");
    const waiting = t.call("pair.wait", { pairing });
    // The poll at 2 s reaches the board, which makes the key; its answer is on its way.
    await t.clock.advance(2_000);
    expect(t.stub.machines).toHaveLength(1);
    let answered = false;
    const canceling = t.call("pair.cancel", { pairing }).then((answer) => {
      answered = true;
      return answer;
    });
    await t.clock.advance(5_000);
    // pair.cancel waits for that answer, and no other poll goes out.
    expect(answered).toBe(false);
    expect(t.gets()).toHaveLength(1);
    await release();
    expect((await canceling).result).toEqual({ pairing, canceled: false });
    expect((await waiting).result).toEqual({
      pairing,
      status: "paired",
      tenant: "pow",
      repo: "cc-app",
      key: t.stub.machines[0]!.key,
    });
    await t.clock.advance(60_000);
    expect(t.gets()).toHaveLength(1);
    expect(t.logged).toContain("pairing: ended paired with pow/cc-app");
    t.done();
  });

  test("pair.cancel while that poll is on its way, and its answer is lost: pair.wait answers lost, unconfirmed", async () => {
    const t = pairingCore();
    const { pairing, code } = await t.start();
    t.stub.approve(code, "pow/cc-app");
    t.stub.dropCollect(code);
    const release = t.holdAnswers("/v1/pair/");
    const waiting = t.call("pair.wait", { pairing });
    await t.clock.advance(2_000);
    const canceling = t.call("pair.cancel", { pairing });
    await t.clock.advance(1_000);
    await release();
    const host = new URL(t.stub.base).host;
    expect((await canceling).result).toEqual({ pairing, canceled: false });
    expect((await waiting).result).toEqual({
      pairing,
      status: "lost",
      unconfirmed: true,
      message: `A poll of ${host} got no answer the core could read, so the board may have made a key that never arrived. Then the pairing was canceled.`,
    });
    // The board made the key, and holds it open: the person revokes it in the console.
    expect(t.stub.opens(t.stub.machines[0]!.key)).toBe("pow/cc-app");
    await t.clock.advance(60_000);
    expect(t.gets()).toHaveLength(1);
    t.done();
  });

  test("a newer pair.start while an older pairing's poll is on its way: that poll's answer still ends the older one", async () => {
    const t = pairingCore();
    const first = await t.start();
    t.stub.approve(first.code, "pow/cc-app");
    const release = t.holdAnswers("/v1/pair/");
    const waiting = t.call("pair.wait", { pairing: first.pairing });
    await t.clock.advance(2_000);
    expect(t.stub.machines).toHaveLength(1);
    const second = await t.start();
    await release();
    expect((await waiting).result).toEqual({
      pairing: first.pairing,
      status: "paired",
      tenant: "pow",
      repo: "cc-app",
      key: t.stub.machines[0]!.key,
    });
    // The newer one is the only one asked about from then on.
    await t.clock.advance(2_000);
    const tokens = t.gets().map((r) => r.path);
    expect(tokens).toEqual([`/v1/pair/${t.stub.pairings[0]!.pollToken}`, `/v1/pair/${t.stub.pairings[1]!.pollToken}`]);
    expect((await t.call("pair.cancel", { pairing: second.pairing })).result).toEqual({ pairing: second.pairing, canceled: true });
    t.done();
  });

  test("an older pairing's outcome waits for its own pair.wait, whatever pair.start comes after", async () => {
    const t = pairingCore();
    const host = new URL(t.stub.base).host;
    const first = await t.start();
    t.stub.approve(first.code, "pow/cc-app");
    t.stub.dropCollect(first.code);
    const release = t.holdAnswers("/v1/pair/");
    await t.clock.advance(2_000);
    expect(t.stub.machines).toHaveLength(1);
    // A second pair.start stops the first while its poll is on its way, and that poll's
    // answer is lost; a third stops the second, before anyone asked how either ended.
    const second = await t.start();
    await release();
    const third = await t.start();
    expect((await t.call("pair.wait", { pairing: first.pairing })).result).toEqual({
      pairing: first.pairing,
      status: "lost",
      unconfirmed: true,
      message: `A poll of ${host} got no answer the core could read, so the board may have made a key that never arrived. Then the pairing was canceled.`,
    });
    expect((await t.call("pair.wait", { pairing: second.pairing })).result).toEqual({ pairing: second.pairing, status: "canceled" });
    // The board made the first one's key, and holds it open: the person revokes it in the console.
    expect(t.stub.opens(t.stub.machines[0]!.key)).toBe("pow/cc-app");
    expect(await t.call("pair.wait", { pairing: first.pairing }, 1_000)).toMatchObject({ error: { code: "unknown_pairing" } });
    expect((await t.call("pair.cancel", { pairing: third.pairing })).result).toEqual({ pairing: third.pairing, canceled: true });
    t.done();
  });

  test("pair.cancel after a poll that went unanswered, before the next: lost, unconfirmed; once the board says the code waits, canceled", async () => {
    const t = pairingCore();
    const host = new URL(t.stub.base).host;
    const first = await t.start();
    t.stub.next("/v1/pair/", { status: 503, body: { error: "down" } }, undefined, "GET");
    await t.clock.advance(3_000);
    expect((await t.call("pair.cancel", { pairing: first.pairing })).result).toEqual({ pairing: first.pairing, canceled: false });
    expect((await t.call("pair.wait", { pairing: first.pairing })).result).toEqual({
      pairing: first.pairing,
      status: "lost",
      unconfirmed: true,
      message: `A poll of ${host} got no answer the core could read, so the board may have made a key that never arrived. Then the pairing was canceled.`,
    });

    const second = await t.start();
    t.stub.next("/v1/pair/", { status: 503, body: { error: "down" } }, undefined, "GET");
    await t.clock.advance(5_000);
    // The poll at 4 s found the code still waiting: no key was made.
    expect((await t.call("pair.cancel", { pairing: second.pairing })).result).toEqual({ pairing: second.pairing, canceled: true });
    expect((await t.call("pair.wait", { pairing: second.pairing })).result).toEqual({ pairing: second.pairing, status: "canceled" });
    t.done();
  });

  test.each([
    {
      name: "11 minutes pass",
      end: async (t: ReturnType<typeof pairingCore>) => {
        for (let i = 0; i < 400; i++) t.stub.next("/v1/pair/", { status: 503, body: { error: "down" } }, undefined, "GET");
        await t.clock.advance(PAIRING.pollLimitMs);
      },
      then: () => "Then the code expired before the board said whether it had.",
    },
    {
      name: "a sign-in answers the next poll",
      end: async (t: ReturnType<typeof pairingCore>) => {
        t.stub.next("/v1/pair/", { status: 200, text: "<!doctype html><title>Sign in</title>", noProtocolHeader: true }, undefined, "GET");
        await t.clock.advance(2_000);
      },
      then: (host: string) => `Then the pairing stopped: ${host} answered with a web page, not the board's API.`,
    },
  ])("a lost answer, then $name: lost, unconfirmed, and the key the board made stays live", async ({ end, then }) => {
    const t = pairingCore();
    const { pairing, code } = await t.start();
    t.stub.approve(code, "pow/cc-app");
    t.stub.dropCollect(code);
    // The poll at 2 s makes the key, and a proxy's 502 replaces its answer.
    await t.clock.advance(2_000);
    expect(t.stub.machines).toHaveLength(1);
    const waiting = t.call("pair.wait", { pairing }, 60_000);
    await end(t);
    const host = new URL(t.stub.base).host;
    expect((await waiting).result).toEqual({
      pairing,
      status: "lost",
      unconfirmed: true,
      message: `A poll of ${host} got no answer the core could read, so the board may have made a key that never arrived. ${then(host)}`,
    });
    expect(t.stub.opens(t.stub.machines[0]!.key)).toBe("pow/cc-app");
    expect(t.logged).toContain("pairing: ended lost, unconfirmed");
    t.done();
  });

  test("pair.cancel stops the poll, and a pair.wait waiting on it answers canceled", async () => {
    const t = pairingCore();
    const { pairing } = await t.start();
    await t.clock.advance(2_000);
    const waiting = t.call("pair.wait", { pairing });
    expect((await t.call("pair.cancel", { pairing })).result).toEqual({ pairing, canceled: true });
    expect((await waiting).result).toEqual({ pairing, status: "canceled" });
    await t.clock.advance(60_000);
    expect(t.gets()).toHaveLength(1);
    expect(await t.call("pair.cancel", { pairing })).toMatchObject({ error: { code: "unknown_pairing" } });
    t.done();
  });

  test("pair.cancel leaves a key the board already handed over for pair.wait", async () => {
    const t = pairingCore();
    const { pairing, code } = await t.start();
    t.stub.approve(code, "pow/cc-app");
    await t.clock.advance(2_000);
    expect((await t.call("pair.cancel", { pairing })).result).toEqual({ pairing, canceled: false });
    expect((await t.call("pair.wait", { pairing })).result.status).toBe("paired");
    t.done();
  });

  test("a new pair.start cancels the pairing still under way: one code at a time", async () => {
    const t = pairingCore();
    const first = await t.start();
    const second = await t.start();
    expect((await t.call("pair.wait", { pairing: first.pairing })).result).toEqual({
      pairing: first.pairing,
      status: "canceled",
    });
    await t.clock.advance(4_000);
    const secondToken = t.stub.pairings[1]?.pollToken;
    expect(t.gets().map((r) => r.path)).toEqual([`/v1/pair/${secondToken}`, `/v1/pair/${secondToken}`]);
    expect(second.code).not.toBe(first.code);
    t.done();
  });

  test("the core exiting stops every poll", async () => {
    const t = pairingCore();
    await t.start();
    await t.clock.advance(2_000);
    t.core.abortAll();
    await t.clock.advance(60_000);
    expect(t.gets()).toHaveLength(1);
    t.done();
  });
});

describe("revoking a key", () => {
  test("pair.revoke sends one DELETE with the key; a 200 revokes it, and a second is a 401", async () => {
    const t = pairingCore({ boards: { "pow/cc-app": KEY } });
    expect((await t.call("pair.revoke", { base: t.stub.base, key: KEY })).result).toEqual({
      status: "revoked",
      tenant: "pow",
      repo: "cc-app",
    });
    expect(t.stub.opens(KEY)).toBeNull();
    expect((await t.call("pair.revoke", { base: t.stub.base, key: KEY })).result).toEqual({
      status: "not_held",
      message: "That is not a machine key this board is holding open.",
    });
    expect(t.stub.requests.map((r) => `${r.method} ${r.path} ${r.authorized}`)).toEqual([
      "DELETE /v1/pair true",
      "DELETE /v1/pair true",
    ]);
    t.done();
  });

  test("a key the core paired is revoked the same way", async () => {
    const t = pairingCore();
    const { pairing, code } = await t.start();
    t.stub.approve(code, "pow/cc-app");
    await t.clock.advance(2_000);
    const { key } = (await t.call("pair.wait", { pairing })).result;
    expect(t.stub.opens(key)).toBe("pow/cc-app");
    expect((await t.call("pair.revoke", { base: t.stub.base, key })).result.status).toBe("revoked");
    expect(t.stub.opens(key)).toBeNull();
    t.done();
  });

  test.each<{ name: string; answer: Queued; message: (host: string) => string }>([
    { name: "a 503", answer: { status: 503, body: { error: "down" } }, message: (h: string) => `${h} answered 503, and nothing was sent again.` },
    {
      name: "a 429",
      answer: {
        status: 429,
        body: { ok: false, failures: [{ field: "rate", message: "Too many attempts from here. Wait a minute and try again." }] },
      },
      message: () => "Too many attempts from here. Wait a minute and try again.",
    },
    {
      name: "a sign-in page's 200",
      answer: { status: 200, text: "<!doctype html><title>Sign in</title>", noProtocolHeader: true },
      message: (h: string) => `${h} answered with a web page, not the board's API.`,
    },
  ])("pair.revoke reports $name as failed, sends nothing again, and the key stays live", async ({ answer, message }) => {
    const t = pairingCore({ boards: { "pow/cc-app": KEY } });
    t.stub.next("/v1/pair", answer, undefined, "DELETE");
    const host = new URL(t.stub.base).host;
    expect((await t.call("pair.revoke", { base: t.stub.base, key: KEY })).result).toEqual({
      status: "failed",
      message: message(host),
    });
    await t.clock.advance(120_000);
    expect(t.sent.map((r) => r.method)).toEqual(["DELETE"]);
    expect(t.stub.opens(KEY)).toBe("pow/cc-app");
    t.done();
  });

  test("a DELETE whose connection is closed under it is reported, not sent again, and the key stays live", async () => {
    const t = pairingCore({ boards: { "pow/cc-app": KEY } });
    t.reset("/v1/pair", "DELETE");
    expect((await t.call("pair.revoke", { base: t.stub.base, key: KEY })).result).toEqual({
      status: "failed",
      message: `Could not reach ${new URL(t.stub.base).host}: the connection was reset, and nothing was sent again.`,
    });
    await t.clock.advance(120_000);
    expect(t.sent.map((r) => `${r.method} ${r.path}`)).toEqual(["DELETE /v1/pair"]);
    expect(t.stub.opens(KEY)).toBe("pow/cc-app");
    t.done();
  });

  test("a DELETE that gets no answer within 10 seconds is reported, and not sent again", async () => {
    const t = pairingCore({ boards: { "pow/cc-app": KEY } });
    const release = t.hold("/v1/pair");
    const answering = t.call("pair.revoke", { base: t.stub.base, key: KEY });
    await t.clock.advance(PAIRING.requestTimeoutMs);
    expect((await answering).result).toEqual({
      status: "failed",
      message: `${new URL(t.stub.base).host} did not answer within 10 s, and nothing was sent again.`,
    });
    await release();
    await t.clock.advance(120_000);
    expect(t.sent.map((r) => r.method)).toEqual(["DELETE"]);
    t.done();
  });
});

/** Every name a JavaScript error goes by: none is a word a person reads. */
const ERROR_NAME = /\b(Error|TypeError|RangeError|SyntaxError|ReferenceError|AbortError|TimeoutError|DOMException|AggregateError|EvalError|URIError)\b/;

describe("a board that cannot be reached is named in plain words, never with a JavaScript error's name", () => {
  // The board client's words since CC-14 (core/src/network/unreachable.ts), and then what
  // it means for the pairing, as CC-5 wrote it: nothing was sent again.
  const words: [code: string | undefined, message: string][] = [
    ["ECONNREFUSED", "Could not reach dash.commitcycle.com: it refused the connection, and nothing was sent again."],
    ["ENOTFOUND", "Could not reach dash.commitcycle.com: this Mac could not look up its address, and nothing was sent again."],
    ["EAI_AGAIN", "Could not reach dash.commitcycle.com: this Mac could not look up its address, and nothing was sent again."],
    ["ECONNRESET", "Could not reach dash.commitcycle.com: the connection was reset, and nothing was sent again."],
    ["ETIMEDOUT", "Could not reach dash.commitcycle.com: the connection timed out, and nothing was sent again."],
    ["EPROTO", "Could not reach dash.commitcycle.com: the secure connection failed, and nothing was sent again."],
    ["DEPTH_ZERO_SELF_SIGNED_CERT", "Could not reach dash.commitcycle.com: the secure connection failed, and nothing was sent again."],
    ["SELF_SIGNED_CERT_IN_CHAIN", "Could not reach dash.commitcycle.com: the secure connection failed, and nothing was sent again."],
    ["UNABLE_TO_GET_ISSUER_CERT_LOCALLY", "Could not reach dash.commitcycle.com: the secure connection failed, and nothing was sent again."],
    ["UNABLE_TO_VERIFY_LEAF_SIGNATURE", "Could not reach dash.commitcycle.com: the secure connection failed, and nothing was sent again."],
    ["CERT_HAS_EXPIRED", "Could not reach dash.commitcycle.com: the secure connection failed, and nothing was sent again."],
    ["ERR_TLS_CERT_ALTNAME_INVALID", "Could not reach dash.commitcycle.com: the secure connection failed, and nothing was sent again."],
    ["ERR_SOMETHING_NEW", "Could not reach dash.commitcycle.com, and nothing was sent again."],
    [undefined, "Could not reach dash.commitcycle.com, and nothing was sent again."],
  ];
  for (const [code, message] of words) {
    test(`pair.start and pair.revoke whose request fails with ${code ?? "no code"}`, async () => {
      const t = pairingCore();
      const base = "https://dash.commitcycle.com";
      t.fail("/v1/pair", "POST", fetchError(code));
      t.fail("/v1/pair", "DELETE", fetchError(code));
      const started = (await t.call("pair.start", { base, label: LABEL })).result;
      const revoked = (await t.call("pair.revoke", { base, key: KEY })).result;
      expect(started).toEqual({ status: "failed", message });
      expect(revoked).toEqual({ status: "failed", message });
      for (const answer of [started, revoked]) expect(answer.message).not.toMatch(ERROR_NAME);
      await t.clock.advance(120_000);
      expect(t.sent.map((r) => `${r.method} ${r.path}`)).toEqual(["POST /v1/pair", "DELETE /v1/pair"]);
      t.done();
    });
  }

  test("a poll that reaches nothing goes unanswered, and what the pairing then says names no error", async () => {
    const t = pairingCore();
    const { pairing } = await t.start();
    t.fail("/v1/pair/", "GET", fetchError("ENOTFOUND"));
    await t.clock.advance(2_000);
    const host = new URL(t.stub.base).host;
    expect((await t.call("pair.cancel", { pairing })).result).toEqual({ pairing, canceled: false });
    const outcome = (await t.call("pair.wait", { pairing })).result;
    expect(outcome).toEqual({
      pairing,
      status: "lost",
      unconfirmed: true,
      message: `A poll of ${host} got no answer the core could read, so the board may have made a key that never arrived. Then the pairing was canceled.`,
    });
    expect(outcome.message).not.toMatch(ERROR_NAME);
    t.done();
  });
});

// The real core, as the app runs it: the compiled executable when CC_CORE_BIN names one,
// or the source with bun, with HOME, TMPDIR and its working directory new and empty.
const CORE_DIR = join(import.meta.dir, "..", "..");
const COMPILED = process.env.CC_CORE_BIN;
const CORE_COMMAND = COMPILED ? [COMPILED] : [process.execPath, "run", join(CORE_DIR, "src/main.ts")];

/**
 * The real core in a process of its own, with HOME, TMPDIR and its working directory new
 * and empty: `call` sends one request and waits for its answer, and `close` ends its input
 * and gives back what it wrote, however often it is called.
 */
function realCore() {
  const dirs = ["home", "tmp", "work"].map((name) => mkdtempSync(join(tmpdir(), `cc-pairing-${name}-`)));
  const [home, tmp, work] = dirs as [string, string, string];
  const proc = Bun.spawn(CORE_COMMAND, {
    cwd: work,
    stdin: "pipe",
    stdout: "pipe",
    stderr: "pipe",
    env: {
      PATH: process.env.PATH ?? "/usr/bin:/bin",
      HOME: home,
      TMPDIR: tmp,
      ...(COMPILED ? {} : { BUN_RUNTIME_TRANSPILER_CACHE_PATH: "0" }),
    },
  });
  const stderr = new Response(proc.stderr).text();
  let stdout = "";
  const waiting = new Map<number, (answer: Answer) => void>();
  const reading = (async () => {
    const decoder = new TextDecoder();
    let buffer = "";
    for await (const chunk of proc.stdout) {
      const text = decoder.decode(chunk, { stream: true });
      stdout += text;
      buffer += text;
      for (let end = buffer.indexOf("\n"); end !== -1; end = buffer.indexOf("\n")) {
        const answer = JSON.parse(buffer.slice(0, end)) as Answer;
        buffer = buffer.slice(end + 1);
        waiting.get(answer.id)?.(answer);
        waiting.delete(answer.id);
      }
    }
  })();
  let next = 0;
  let closed: Promise<{ stdout: string; log: string; exitCode: number | null }> | undefined;
  return {
    call: (method: string, params: unknown, timeout_ms = 15_000) =>
      new Promise<Answer>((resolve) => {
        const id = ++next;
        waiting.set(id, resolve);
        proc.stdin.write(`${JSON.stringify({ id, method, params, timeout_ms })}\n`);
        void proc.stdin.flush();
      }),
    close() {
      closed ??= (async () => {
        try {
          await proc.stdin.end();
          await proc.exited;
          await reading;
          return { stdout, log: await stderr, exitCode: proc.exitCode };
        } finally {
          for (const dir of dirs) rmSync(dir, { recursive: true, force: true });
        }
      })();
      return closed;
    },
  };
}

test(`${COMPILED ? "the compiled core" : "the core run from source"} pairs, hands the key over once, and writes no poll token`, async () => {
  const stub = startStubBoard({});
  stubs.push(stub);
  const core = realCore();
  const call = core.call;
  try {
    expect((await call("boards.set", { boards: [] })).result).toEqual({ boards: [] });
    const started = (await call("pair.start", { base: stub.base, label: LABEL })).result;
    expect(started.status).toBe("waiting");
    expect(stub.approve(started.code, "pow/cc-app")).toBeNull();
    const paired = (await call("pair.wait", { pairing: started.pairing }, 10_000)).result;
    const key = stub.machines[0]?.key ?? "";
    expect(paired).toEqual({ pairing: started.pairing, status: "paired", tenant: "pow", repo: "cc-app", key });
    expect((await call("pair.revoke", { base: stub.base, key })).result.status).toBe("revoked");

    const { stdout, log, exitCode } = await core.close();
    const token = stub.pairings[0]?.pollToken ?? "";
    // The key is on stdout once, in the answer that hands it over; the poll token never.
    expect(stdout.split(key)).toHaveLength(2);
    expect(stdout).not.toContain(token);
    expect(stdout).not.toMatch(/pair_[0-9a-f]{8,}/);
    expect(log).not.toContain(key);
    expect(log).not.toContain(token);
    expect(log).not.toMatch(/(ccm|pair)_[0-9a-f]{8,}/);
    expect(log).toContain("pairing: ended paired with pow/cc-app");
    expect(exitCode).toBe(0);
    everySent.push(...stub.requests);
  } finally {
    await core.close();
  }
}, 20_000);

/**
 * A board on this machine's loopback that answers one request on each connection, and
 * reads the next one that comes on that connection and then closes it without an answer,
 * as a board's edge closes a connection it holds idle just as a request is written. Bun
 * sends a GET, a PUT or a DELETE again on its own when that happens to a pooled connection.
 */
async function closingBoard() {
  const { createServer } = await import("node:net");
  const seen: string[] = [];
  const sockets = new Set<import("node:net").Socket>();
  const server = createServer((socket) => {
    sockets.add(socket);
    socket.on("close", () => sockets.delete(socket));
    socket.on("error", () => {});
    let answered = 0;
    let buffer = "";
    socket.on("data", (chunk) => {
      buffer += chunk.toString("latin1");
      for (let end = buffer.indexOf("\r\n\r\n"); end !== -1; end = buffer.indexOf("\r\n\r\n")) {
        const head = buffer.slice(0, end);
        const length = Number(/content-length:\s*(\d+)/i.exec(head)?.[1] ?? 0);
        if (buffer.length < end + 4 + length) return;
        buffer = buffer.slice(end + 4 + length);
        const line = head.split("\r\n")[0] ?? "";
        seen.push(line.replace(/ HTTP\/1\.1$/, ""));
        if (answered++ > 0) {
          socket.destroy();
          return;
        }
        const [status, body] = line.startsWith("DELETE ")
          ? ["200 OK", '{"ok":true,"tenant":"pow","repo":"cc-app","label":"CC for Mac"}']
          : line.startsWith("POST ")
            ? ["503 Service Unavailable", '{"error":"down"}']
            : ["200 OK", '{"ok":true,"protocol":1,"min_protocol":1}'];
        socket.write(
          `HTTP/1.1 ${status}\r\ncontent-type: application/json\r\ncc-protocol: 1\r\ncontent-length: ${body.length}\r\nconnection: keep-alive\r\n\r\n${body}`,
        );
      }
    });
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", () => resolve()));
  const port = (server.address() as import("node:net").AddressInfo).port;
  return {
    base: `http://127.0.0.1:${port}`,
    seen,
    stop() {
      for (const socket of sockets) socket.destroy();
      server.close();
    },
  };
}

test(`${COMPILED ? "the compiled core" : "the core run from source"} sends pair.revoke's DELETE and pair.start's POST once, on a board that closes a connection it held`, async () => {
  const board = await closingBoard();
  const core = realCore();
  try {
    expect((await core.call("boards.set", { boards: [] })).result).toEqual({ boards: [] });
    // A GET leaves a connection to the board in the pool.
    expect((await core.call("service.health", { base: board.base })).result?.status).toBe("ok");
    expect((await core.call("pair.revoke", { base: board.base, key: KEY })).result).toEqual({
      status: "revoked",
      tenant: "pow",
      repo: "cc-app",
    });
    expect((await core.call("pair.start", { base: board.base, label: LABEL })).result).toEqual({
      status: "failed",
      message: `${new URL(board.base).host} answered 503, and nothing was sent again.`,
    });
    expect(board.seen.filter((line) => line !== "GET /health")).toEqual(["DELETE /v1/pair", "POST /v1/pair"]);
    expect((await core.close()).exitCode).toBe(0);
  } finally {
    await core.close();
    board.stop();
  }
}, 20_000);

/**
 * A server on this machine's loopback that is no board: `plain` answers a TLS handshake with
 * plain HTTP, as a port that does not speak TLS does; `dropping` sends the head of an answer
 * and part of its body, then closes the connection. Each answers once on a connection, however
 * the request arrives. `seen` holds each request line it read.
 */
function brokenServer(kind: "plain" | "dropping") {
  const seen: string[] = [];
  const answered = new WeakSet<object>();
  const server = Bun.listen({
    hostname: "127.0.0.1",
    port: 0,
    socket: {
      data(socket, chunk) {
        const line = Buffer.from(chunk).toString("latin1").split("\r\n")[0] ?? "";
        if (/^[A-Z]+ \//.test(line)) seen.push(line.replace(/ HTTP\/1\.1$/, ""));
        if (answered.has(socket)) return;
        answered.add(socket);
        socket.write(
          kind === "plain"
            ? "HTTP/1.1 400 Bad Request\r\ncontent-length: 0\r\nconnection: close\r\n\r\n"
            : 'HTTP/1.1 201 Created\r\ncontent-type: application/json\r\ncc-protocol: 1\r\ncontent-length: 80\r\n\r\n{"code":"KX7P',
        );
        socket.flush();
        setTimeout(() => socket.terminate(), 10);
      },
    },
  });
  return { host: `127.0.0.1:${server.port}`, seen, stop: () => server.stop(true) };
}

test(`${COMPILED ? "the compiled core" : "the core run from source"} says in plain words why pair.start and pair.revoke reached no board, and sends neither again`, async () => {
  // Both broken servers listen before the stub board frees its port: started after, either
  // could be handed that port, and the refused case would then reach a live server (CC-23).
  const plain = brokenServer("plain");
  const dropping = brokenServer("dropping");
  const closed = startStubBoard({});
  const refusing = new URL(closed.base).host;
  closed.stop();
  const core = realCore();
  try {
    expect([plain.host, dropping.host]).not.toContain(refusing);
    expect((await core.call("boards.set", { boards: [] })).result).toEqual({ boards: [] });
    const cases: [base: string, message: string][] = [
      [`http://${refusing}`, `Could not reach ${refusing}: it refused the connection, and nothing was sent again.`],
      [`https://${plain.host}`, `Could not reach ${plain.host}: the secure connection failed, and nothing was sent again.`],
      [`http://${dropping.host}`, `${dropping.host} stopped answering midway, and nothing was sent again.`],
    ];
    for (const [base, message] of cases) {
      const started = (await core.call("pair.start", { base, label: LABEL })).result;
      const revoked = (await core.call("pair.revoke", { base, key: KEY })).result;
      expect(started).toEqual({ status: "failed", message });
      expect(revoked).toEqual({ status: "failed", message });
      for (const answer of [started, revoked]) expect(answer.message).not.toMatch(ERROR_NAME);
    }
    expect(dropping.seen).toEqual(["POST /v1/pair", "DELETE /v1/pair"]);
    const { stdout, exitCode } = await core.close();
    expect(stdout).not.toMatch(ERROR_NAME);
    expect(exitCode).toBe(0);
  } finally {
    await core.close();
    plain.stop();
    dropping.stop();
  }
}, 20_000);

describe("after every test above", () => {
  test("every request the pairing tests sent was POST or DELETE /v1/pair, or GET /v1/pair/<poll token>, and none reached /v1/mcp", () => {
    expect(everySent.length).toBeGreaterThan(100);
    for (const request of everySent) {
      const shape = `${request.method} ${request.path.replace(/^\/v1\/pair\/pair_[0-9a-f]{32}$/, "/v1/pair/<poll token>")}`;
      expect(["POST /v1/pair", "DELETE /v1/pair", "GET /v1/pair/<poll token>"]).toContain(shape);
      expect(request.path === "/v1/mcp" || request.path.startsWith("/v1/mcp/")).toBe(false);
    }
  });
});
