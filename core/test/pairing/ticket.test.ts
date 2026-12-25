// Pairing with an invite ticket (CC-36): pair.ticket, the GET that collects its key at
// once, and the outcomes pair.wait answers, against the stub board, in this process on a
// clock the test moves. The ticket is what the console's Connect a machine › From the
// board mints (stub.invite); the core collects it with the route a code's poll ends on.

import { afterAll, describe, expect, test } from "bun:test";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { PAIRING, Pairings } from "../../src/pairing/pairing.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, SECRET_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, startStubBoard } from "../stub-board.ts";
import { fetchError, TestClock, testRuntime } from "../test-clock.ts";

const START = Date.parse("2026-12-12T09:00:00.000Z");
const NOT_A_TICKET = "That link is not a connection invite. Copy it again from the board.";

const stubs: StubBoard[] = [];
const everySent: Array<{ method: string; path: string; keepalive: boolean | undefined }> = [];
afterAll(() => {
  for (const stub of stubs) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

function ticketCore(options: { frozenBoardClock?: boolean } = {}) {
  const clock = new TestClock(START);
  const stub = startStubBoard({}, { now: options.frozenBoardClock ? () => START : () => clock.now });
  stubs.push(stub);
  const test = testRuntime(clock, stub);
  /** How each request went out: whether it asked for a connection of its own. */
  const sent: Array<{ at: number; method: string; path: string; keepalive: boolean | undefined }> = [];
  const runtime = {
    ...test.runtime,
    fetch: (url: string, init: RequestInit & { keepalive?: boolean }) => {
      const target = new URL(url);
      sent.push({ at: clock.now - START, method: init.method ?? "GET", path: target.pathname + target.search, keepalive: init.keepalive });
      return test.runtime.fetch(url, init);
    },
  };
  const client = new BoardClient(runtime);
  const core = new Core(runtime, client, new Registry(client, runtime), undefined, new Pairings(runtime));
  let id = 0;
  const answers: Answer[] = [];
  const call = async (method: string, params: unknown, timeout_ms = 15_000): Promise<Answer> => {
    const answer = (await core.handle(JSON.stringify({ id: ++id, method, params, timeout_ms }))) as Answer;
    expect(problems(MESSAGE_TYPES[answer.error ? "error" : `${method}.result`]!, answer)).toEqual([]);
    answers.push(answer);
    return answer;
  };
  const ticket = async (value: string) => {
    const answer = await call("pair.ticket", { base: stub.base, ticket: value });
    expect(answer.result?.status).toBe("waiting");
    return answer.result.pairing as string;
  };
  return {
    clock,
    stub,
    core,
    call,
    ticket,
    sent,
    logged: test.logged,
    hold: test.hold,
    fail: test.fail,
    /** No answer and no log line holds a ticket, and no log line a key. */
    done() {
      everySent.push(...sent);
      const tokens = stub.pairings.map((pairing) => pairing.pollToken);
      for (const text of [...answers.map((a) => JSON.stringify(a)), ...test.logged]) {
        for (const token of tokens) expect(text).not.toContain(token);
        expect(text).not.toMatch(/pair_[0-9a-f]{8,}/);
      }
      for (const line of test.logged) expect(line).not.toMatch(/ccm_[0-9a-f]{8,}/);
    },
  };
}

describe("a ticket", () => {
  test("pair.ticket collects the key at once, on a connection of its own, and pair.wait hands it over for the board the console chose", async () => {
    const t = ticketCore();
    const ticket = t.stub.invite("pow/commitcycle");
    const pairing = await t.ticket(ticket);
    expect(pairing).toMatch(/^[0-9a-f-]{36}$/);
    const ended = await t.call("pair.wait", { pairing });
    const machine = t.stub.machines[0]!;
    expect(ended.result).toEqual({ pairing, status: "paired", tenant: "pow", repo: "commitcycle", key: machine.key });
    expect(machine.label).toBe("a machine");
    // One GET, at once, to the route a code's poll ends on, and nothing else.
    expect(t.sent).toEqual([{ at: 0, method: "GET", path: `/v1/pair/${ticket}`, keepalive: false }]);
    expect(t.stub.requests[0]).toMatchObject({ method: "GET", authorized: false, protocol: "1" });
    await t.clock.advance(60_000);
    expect(t.sent).toHaveLength(1);
    expect(t.logged).toEqual([`pairing: a ticket for ${new URL(t.stub.base).host}`, "pairing: ended paired with pow/commitcycle"]);
    t.done();
  });

  test("pair.ticket is a secret message, as the poll token it carries is one", () => {
    expect(SECRET_TYPES.has("pair.ticket.request")).toBe(true);
    expect(SECRET_TYPES.has("pair.ticket.result")).toBe(false);
  });

  test.each([
    {
      name: "the board does not know",
      make: (_stub: StubBoard) => `pair_${"0".repeat(32)}`,
      status: "gone",
      message: "That pairing does not exist.",
    },
    {
      name: "that expired",
      make: (stub: StubBoard) => {
        const ticket = stub.invite("pow/cc-app");
        stub.pairings.at(-1)!.expiresAt = START;
        return ticket;
      },
      status: "gone",
      message: "That pairing expired — codes last 10 minutes. Run it again.",
    },
    {
      // The console showed it, and `cycle connect` on another machine collected it first.
      name: "that another machine collected",
      make: (stub: StubBoard) => {
        const ticket = stub.invite("pow/cc-app");
        stub.pairings.at(-1)!.collected = true;
        return ticket;
      },
      status: "gone",
      message: "That pairing was already collected.",
    },
    {
      // A code's poll token, which nobody confirmed in the console: not an invite.
      name: "that still waits for a person",
      make: (stub: StubBoard) => {
        const ticket = stub.invite("pow/cc-app");
        stub.pairings.at(-1)!.approved = null;
        return ticket;
      },
      status: "failed",
      message: NOT_A_TICKET,
    },
  ])("a ticket $name ends at its first answer, with the board's words or cycle connect's", async ({ make, status, message }) => {
    const t = ticketCore();
    const pairing = await t.ticket(make(t.stub));
    expect((await t.call("pair.wait", { pairing })).result).toEqual({ pairing, status, message });
    await t.clock.advance(60_000);
    expect(t.sent).toHaveLength(1);
    expect(t.stub.machines).toHaveLength(0);
    t.done();
  });

  test("a ticket whose answer is lost on the way is lost: the board made a key the next GET learns of", async () => {
    const t = ticketCore();
    t.stub.invite("pow/cc-app");
    t.stub.dropCollect(t.stub.pairings.at(-1)!.code);
    const pairing = await t.ticket(t.stub.pairings.at(-1)!.pollToken);
    const waiting = t.call("pair.wait", { pairing });
    await t.clock.advance(PAIRING.pollMs);
    expect((await waiting).result).toEqual({ pairing, status: "lost", message: "That pairing was already collected." });
    expect(t.sent.map((request) => request.at)).toEqual([0, PAIRING.pollMs]);
    expect(t.sent.every((request) => request.keepalive === false)).toBe(true);
    expect(t.stub.machines).toHaveLength(1);
    t.done();
  });

  test("a board that does not answer is asked again every 2 seconds, for a minute, and then the pairing is lost, unconfirmed", async () => {
    const t = ticketCore();
    const ticket = t.stub.invite("pow/cc-app");
    for (let i = 0; i < 40; i++) t.fail("/v1/pair/", "GET", fetchError("ECONNREFUSED"));
    const pairing = await t.ticket(ticket);
    const waiting = t.call("pair.wait", { pairing }, 60_000);
    await t.clock.advance(PAIRING.ticketLimitMs + PAIRING.pollMs);
    const ended = (await waiting).result;
    expect(ended).toMatchObject({ pairing, status: "lost", unconfirmed: true });
    expect(ended.message).toContain("Then the core stopped asking.");
    expect(t.sent.length).toBe(PAIRING.ticketLimitMs / PAIRING.pollMs);
    expect(t.stub.machines).toHaveLength(0);
    t.done();
  });

  test("pair.cancel while its GET is on its way waits for that answer: the key still reaches pair.wait", async () => {
    const t = ticketCore();
    const ticket = t.stub.invite("pow/cc-app");
    const release = t.hold("/v1/pair/");
    const pairing = await t.ticket(ticket);
    const canceling = t.call("pair.cancel", { pairing });
    await t.clock.advance(1_000);
    await release();
    expect((await canceling).result).toEqual({ pairing, canceled: false });
    expect((await t.call("pair.wait", { pairing })).result).toMatchObject({ status: "paired", key: t.stub.machines[0]!.key });
    t.done();
  });

  test("a ticket stops a pairing still under way, as a newer pair.start does", async () => {
    const t = ticketCore();
    const started = await t.call("pair.start", { base: t.stub.base, label: "CC for Mac" });
    const older = started.result.pairing as string;
    const pairing = await t.ticket(t.stub.invite("pow/cc-app"));
    expect((await t.call("pair.wait", { pairing: older })).result).toEqual({ pairing: older, status: "canceled" });
    expect((await t.call("pair.wait", { pairing })).result.status).toBe("paired");
    t.done();
  });

  test("a ticket that is not one, or a base that is not https, is refused before anything is sent", async () => {
    const t = ticketCore();
    for (const ticket of ["ccm_0123456789abcdef0123456789abcdef", "pair_", "cycle connect pair_0123456789abcdef", `pair_${"a".repeat(201)}`]) {
      expect((await t.call("pair.ticket", { base: t.stub.base, ticket })).error?.code).toBe("invalid_params");
    }
    const answer = await t.call("pair.ticket", { base: "http://example.com", ticket: `pair_${"0".repeat(32)}` });
    expect(answer.error).toEqual({ code: "invalid_params", message: "$.params.base must be https, or http on this machine." });
    expect(t.sent).toHaveLength(0);
    // The refusal names the field, never the ticket.
    expect(JSON.stringify(answer)).not.toContain("pair_0");
    t.done();
  });
});

describe("after every test above", () => {
  test("every request these tests sent was GET /v1/pair/<ticket> on a connection of its own, or pair.start's POST", () => {
    expect(everySent.length).toBeGreaterThan(10);
    for (const request of everySent) {
      const shape = `${request.method} ${request.path.replace(/^\/v1\/pair\/pair_[0-9a-f]{32}$/, "/v1/pair/<ticket>")}`;
      expect(["POST /v1/pair", "GET /v1/pair/<ticket>"]).toContain(shape);
      expect(request.keepalive).toBe(false);
    }
  });
});
