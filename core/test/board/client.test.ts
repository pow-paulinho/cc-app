// The board client against the stub board: every answer the board can give maps to
// a typed result, and the client only ever reads.

import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { BoardClient, type BoardCredential, boardUrl, isBase, isBoardName } from "../../src/board/client.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { startStubBoard } from "../stub-board.ts";

const KEY = "ccm_stub0123456789abcdef";
const stub = startStubBoard({ "pow/cc-app": KEY });
afterAll(() => stub.stop());

/**
 * A runtime on the real network (the stub's loopback) with a clock the test moves. Its
 * waits last 5 ms at most, and it records how long each was asked to be.
 */
function testRuntime() {
  let now = Date.parse("2026-12-11T18:00:00Z");
  const slept: number[] = [];
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => now,
    // One clock for both: these tests move it by hand.
    monotonic: () => now,
    sleep: (ms, signal) => {
      slept.push(ms);
      return sleep(Math.min(ms, 5), signal);
    },
    log: () => {},
  };
  return { runtime, slept, advance: (ms: number) => (now += ms) };
}

/**
 * A server that starts the board's answer, a 200 of JSON with the board's header, and
 * drops the connection halfway through the body.
 */
function startDroppingServer() {
  let connections = 0;
  const server = Bun.listen({
    hostname: "127.0.0.1",
    port: 0,
    socket: {
      open() {
        connections++;
      },
      data(socket) {
        socket.write(
          'HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncc-protocol: 1\r\ncontent-length: 40\r\n\r\n{"mode":"mem',
        );
        socket.flush();
        setTimeout(() => socket.terminate(), 10);
      },
    },
  });
  return { base: `http://127.0.0.1:${server.port}`, connections: () => connections, stop: () => server.stop(true) };
}

/** A runtime whose waits before a retry hold until `release()`; `asleep` settles at the first one. */
function gatedRuntime(base: Runtime) {
  let release!: () => void;
  let sleeping!: () => void;
  const gate = new Promise<void>((resolve) => (release = resolve));
  const asleep = new Promise<void>((resolve) => (sleeping = resolve));
  const runtime: Runtime = {
    ...base,
    sleep: () => {
      sleeping();
      return gate;
    },
  };
  return { runtime, asleep, release };
}

const board: BoardCredential = { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY };
const signal = () => new AbortController().signal;
let client: BoardClient;
let clock: ReturnType<typeof testRuntime>;

beforeEach(() => {
  clock = testRuntime();
  client = new BoardClient(clock.runtime, { retryDelaysMs: [250, 1000] });
});

const requestsTo = (path: string) => stub.requests.filter((r) => r.path === path).length;

describe("each answer the board gives maps to a typed result", () => {
  test("200 is ok, with the body, and the answer's Date header, the board's clock to the second", async () => {
    const before = Math.floor(Date.now() / 1000) * 1000;
    const answer = await client.get(board, "mode", signal());
    expect(answer.kind === "ok" && answer.date !== undefined && answer.date >= before && answer.date <= Date.now()).toBe(true);
    expect(answer).toEqual({
      kind: "ok",
      http: 200,
      date: expect.any(Number),
      body: { mode: "memory", chosen: false },
    });
  });

  test("400 is rejected, with the board's words", async () => {
    stub.next("/v1/pow/cc-app/tasks", { status: 400, body: { error: "Unknown filter." } });
    expect(await client.get(board, "tasks?state=nope", signal())).toEqual({
      kind: "rejected",
      http: 400,
      message: "Unknown filter.",
    });
  });

  test("401 is not paired any more, and the board is not called again until the key changes", async () => {
    const wrong = { ...board, key: "ccm_notthekey00000000" };
    const before = stub.requests.length;
    expect((await client.get(wrong, "mode", signal())).kind).toBe("not_paired");
    expect((await client.get(wrong, "mode", signal())).kind).toBe("not_paired");
    expect(stub.requests.length - before).toBe(1);
    client.forget("pow/cc-app");
    expect((await client.get(board, "mode", signal())).kind).toBe("ok");
  });

  test("a 401 or a 429 to a key replaced before its read began is that key's alone: the new key is still read", async () => {
    const old = { ...board, key: "ccm_notthekey00000000" };
    // boards.set brought the key the board takes; a read that captured the old one goes on.
    client.forget("pow/cc-app", board);
    expect((await client.get(old, "mode", signal())).kind).toBe("not_paired");
    stub.next("/v1/pow/cc-app/mode", { status: 429, body: { error: "Slow down." }, headers: { "cc-rate": "limited" } });
    expect((await client.get(old, "mode", signal())).kind).toBe("paused");
    expect(client.blocked("pow/cc-app")).toBeNull();
    expect((await client.get(board, "mode", signal())).kind).toBe("ok");
    // The key the entry is for is refused as before.
    stub.next("/v1/pow/cc-app/mode", { status: 401, body: { error: "Gone." } });
    expect((await client.get(board, "mode", signal())).kind).toBe("not_paired");
    expect(client.blocked("pow/cc-app")).toEqual({ kind: "not_paired" });
  });

  test('404 "No such board." is the wrong board', async () => {
    const other = { ...board, repo: "other" };
    expect(await client.get(other, "mode", signal())).toEqual({ kind: "wrong_board", message: "pow/other: No such board." });
  });

  test("404 {grant: null} is a normal answer, not an error", async () => {
    stub.next("/v1/pow/cc-app/tasks/CC-9/grant", { status: 404, body: { grant: null } });
    expect(await client.get(board, "tasks/CC-9/grant", signal())).toEqual({
      kind: "ok",
      http: 404,
      body: { grant: null },
      date: expect.any(Number),
    });
  });

  test("another 404 is not found", async () => {
    stub.next("/v1/pow/cc-app/tasks/CC-404", { status: 404, body: { error: "No such task." } });
    expect(await client.get(board, "tasks/CC-404", signal())).toEqual({ kind: "not_found", message: "No such task." });
  });

  test("426 is too old", async () => {
    stub.next("/v1/pow/cc-app/mode", { status: 426, body: { error: "Update the CLI." } });
    expect(await client.get(board, "mode", signal())).toEqual({ kind: "too_old", message: "Update the CLI." });
  });

  test("429 pauses the board for a minute: nothing is sent until then", async () => {
    stub.next("/v1/pow/cc-app/mode", {
      status: 429,
      body: { ok: false, failures: [{ field: "rate" }] },
      headers: { "cc-rate": "limited" },
    });
    const first = await client.get(board, "mode", signal());
    expect(first.kind).toBe("paused");
    expect(first.kind === "paused" && first.until).toBe(clock.runtime.now() + 60_000);
    const sent = requestsTo("/v1/pow/cc-app/mode");
    clock.advance(59_000);
    expect((await client.get(board, "mode", signal())).kind).toBe("paused");
    expect(requestsTo("/v1/pow/cc-app/mode")).toBe(sent);
    clock.advance(1_000);
    expect((await client.get(board, "mode", signal())).kind).toBe("ok");
    expect(requestsTo("/v1/pow/cc-app/mode")).toBe(sent + 1);
  });

  test("a 5xx is retried twice, then reported unreachable", async () => {
    for (let i = 0; i < 3; i++) stub.next("/v1/pow/cc-app/zones", { status: 503, text: "<html>Bad gateway</html>" });
    const before = requestsTo("/v1/pow/cc-app/zones");
    expect(await client.get(board, "zones", signal())).toEqual({
      kind: "unreachable",
      message: `${new URL(stub.base).host} answered 503.`,
    });
    expect(requestsTo("/v1/pow/cc-app/zones") - before).toBe(3);
    // With backoff: 250 ms before the first retry, 1 s before the second.
    expect(clock.slept).toEqual([250, 1000]);
  });

  test("with tries: 1, a 5xx is tried once and reported unreachable, with no retry and no wait", async () => {
    for (let i = 0; i < 3; i++) stub.next("/v1/pow/cc-app/plans", { status: 500, body: { error: "It threw." } });
    const before = requestsTo("/v1/pow/cc-app/plans");
    const meter = { bytes: 0, answers: 0 };
    expect((await client.get(board, "plans", signal(), { tries: 1, meter })).kind).toBe("unreachable");
    expect(requestsTo("/v1/pow/cc-app/plans") - before).toBe(1);
    expect(meter.answers).toBe(1);
    expect(clock.slept).toEqual([]);
    // The two answers left: the next read without tries gets the client's own retries.
    expect((await client.get(board, "plans", signal())).kind).toBe("ok");
    expect(requestsTo("/v1/pow/cc-app/plans") - before).toBe(4);
    expect(clock.slept).toEqual([250, 1000]);
  });

  test("a 5xx followed by an answer is the answer", async () => {
    stub.next("/v1/pow/cc-app/mode", { status: 502, body: { error: "upstream" } });
    expect((await client.get(board, "mode", signal())).kind).toBe("ok");
  });

  test("no answer at all is unreachable, after the retries", async () => {
    const closed = startStubBoard();
    const base = closed.base;
    closed.stop();
    const result = await client.get({ ...board, base }, "mode", signal());
    expect(result.kind).toBe("unreachable");
  });

  test("a connection that drops while the body arrives is no answer: tried again, then unreachable", async () => {
    const dropping = startDroppingServer();
    try {
      const result = await client.get({ ...board, base: dropping.base }, "mode", signal());
      expect(result.kind).toBe("unreachable");
      expect(dropping.connections()).toBe(3);
      expect(clock.slept).toEqual([250, 1000]);
    } finally {
      dropping.stop();
    }
  });

  test("a try with no answer within timeoutMs counts as none: tried again, then unreachable", async () => {
    // This runtime waits 5 ms at most, so the 10-second deadline passes long before the answers come.
    for (let i = 0; i < 3; i++) stub.next("/v1/pow/cc-app/mode", { delayMs: 2_000, body: { mode: "memory" } });
    const before = requestsTo("/v1/pow/cc-app/mode");
    const started = performance.now();
    expect(await client.get(board, "mode", signal(), { timeoutMs: 10_000 })).toEqual({
      kind: "unreachable",
      message: `${new URL(stub.base).host} did not answer within 10 s.`,
    });
    expect(requestsTo("/v1/pow/cc-app/mode") - before).toBe(3);
    expect(performance.now() - started).toBeLessThan(1_000);
    expect(clock.slept.filter((ms) => ms === 10_000)).toHaveLength(3);
  });

  test("a read waiting to try again sends nothing once another read of the board is paused", async () => {
    const gated = gatedRuntime(clock.runtime);
    const paused = new BoardClient(gated.runtime, { retryDelaysMs: [250, 1000] });
    stub.next("/v1/pow/cc-app/mode", { status: 503, body: { error: "Down." } });
    const waiting = paused.get(board, "mode", signal());
    await gated.asleep;
    stub.next("/v1/pow/cc-app/mode", { status: 429, body: { error: "Slow down." }, headers: { "cc-rate": "limited" } });
    expect((await paused.get(board, "mode", signal())).kind).toBe("paused");
    const sent = requestsTo("/v1/pow/cc-app/mode");
    gated.release();
    expect((await waiting).kind).toBe("paused");
    expect(requestsTo("/v1/pow/cc-app/mode")).toBe(sent);
  });

  test("a read waiting to try again sends nothing once the board has refused the key", async () => {
    const gated = gatedRuntime(clock.runtime);
    const refused = new BoardClient(gated.runtime, { retryDelaysMs: [250, 1000] });
    stub.next("/v1/pow/cc-app/mode", { status: 503, body: { error: "Down." } });
    const waiting = refused.get(board, "mode", signal());
    await gated.asleep;
    stub.next("/v1/pow/cc-app/mode", { status: 401, body: { error: "That session is not valid any more." } });
    expect((await refused.get(board, "mode", signal())).kind).toBe("not_paired");
    const sent = requestsTo("/v1/pow/cc-app/mode");
    gated.release();
    expect((await waiting).kind).toBe("not_paired");
    expect(requestsTo("/v1/pow/cc-app/mode")).toBe(sent);
  });

  test("the board's own words are redacted before they reach a message", async () => {
    stub.next("/v1/pow/cc-app/mode", {
      status: 400,
      body: { error: "pairing pair_9f8e7d6c5b4a3210 expired; key ccm_0123456789abcdef0123 refused" },
    });
    expect(await client.get(board, "mode", signal())).toEqual({
      kind: "rejected",
      http: 400,
      message: "pairing pair_[redacted] expired; key ccm_[redacted] refused",
    });
  });

  test("an HTML page, a redirect, or JSON without the cc-protocol header is outside the board's perimeter", async () => {
    stub.next("/v1/pow/cc-app/mode", { text: "<!doctype html><p>Sign in with Cloudflare Access</p>" });
    expect((await client.get(board, "mode", signal())).kind).toBe("outside_perimeter");
    stub.next("/v1/pow/cc-app/mode", {
      status: 302,
      headers: { location: "https://example.cloudflareaccess.com/cdn-cgi/access/login" },
      noProtocolHeader: true,
    });
    const redirect = await client.get(board, "mode", signal());
    expect(redirect).toEqual({
      kind: "outside_perimeter",
      message: `${new URL(stub.base).host} redirected to example.cloudflareaccess.com: something stands in front of the board, such as a sign-in.`,
    });
    stub.next("/v1/pow/cc-app/mode", { body: { mode: "memory" }, noProtocolHeader: true });
    expect((await client.get(board, "mode", signal())).kind).toBe("outside_perimeter");
  });
});

describe("the client keeps far under the key's allowance", () => {
  test("a board gets at most 60 requests in any minute; the 61st is refused without being sent", async () => {
    const before = requestsTo("/v1/pow/cc-app/mode");
    for (let i = 0; i < 60; i++) expect((await client.get(board, "mode", signal())).kind).toBe("ok");
    expect(await client.get(board, "mode", signal())).toEqual({
      kind: "over_budget",
      message: "This Mac already sent pow/cc-app 60 requests in the last minute.",
    });
    expect(requestsTo("/v1/pow/cc-app/mode") - before).toBe(60);
    clock.advance(60_000);
    expect((await client.get(board, "mode", signal())).kind).toBe("ok");
  });

  test("a new key does not start the minute again: what the old key sent still counts", async () => {
    const wrong = { ...board, key: "ccm_notthekey00000000" };
    for (let i = 0; i < 59; i++) expect((await client.get(board, "mode", signal())).kind).toBe("ok");
    expect((await client.get(wrong, "mode", signal())).kind).toBe("not_paired");
    client.forget("pow/cc-app");
    const before = requestsTo("/v1/pow/cc-app/mode");
    expect((await client.get(board, "mode", signal())).kind).toBe("over_budget");
    expect(requestsTo("/v1/pow/cc-app/mode") - before).toBe(0);
    clock.advance(60_000);
    expect((await client.get(board, "mode", signal())).kind).toBe("ok");
  });

  test("a try again that the budget stops ends with what the last try found, since it was sent", async () => {
    const tight = new BoardClient(clock.runtime, { budgetPerMinute: 2, retryDelaysMs: [250, 1000] });
    expect((await tight.get(board, "mode", signal())).kind).toBe("ok");
    stub.next("/v1/pow/cc-app/mode", { status: 503, body: { error: "Down." } });
    const before = requestsTo("/v1/pow/cc-app/mode");
    expect(await tight.get(board, "mode", signal())).toEqual({
      kind: "unreachable",
      message: `${new URL(stub.base).host} answered 503.`,
    });
    expect(requestsTo("/v1/pow/cc-app/mode") - before).toBe(1);
  });
});

describe("the client only reads", () => {
  test("no board name or path can reach the board's own routes", () => {
    expect(isBoardName("mcp", "x")).toBe(false);
    expect(isBoardName("pair", "x")).toBe(false);
    expect(isBoardName("pow", "cc-app")).toBe(true);
    expect(() => boardUrl({ ...board, tenant: "mcp" }, "mode")).toThrow();
    expect(() => boardUrl(board, "../../mcp")).toThrow();
    expect(() => boardUrl(board, "/v1/mcp")).toThrow();
    expect(() => boardUrl(board, "tasks/../../x")).toThrow();
    // A dot segment is one whatever query follows it.
    expect(() => boardUrl(board, "..?x=1")).toThrow();
    expect(() => boardUrl(board, ".?x=1")).toThrow();
    expect(() => boardUrl(board, "tasks/..?state=open")).toThrow();
    expect(boardUrl(board, "access-requests?state=pending")).toBe(`${stub.base}/v1/pow/cc-app/access-requests?state=pending`);
    // The events feed's cursor, percent-escaped; a query never carries a raw ':' or '/'.
    expect(boardUrl(board, "events?since=2026-12-14T10%3A00%3A00.000Z")).toBe(
      `${stub.base}/v1/pow/cc-app/events?since=2026-12-14T10%3A00%3A00.000Z`,
    );
    expect(() => boardUrl(board, "events?since=2026-12-14T10:00:00.000Z")).toThrow();
    expect(() => boardUrl(board, "events?since=%2")).toThrow();
    expect(() => boardUrl(board, "..%2F..?since=x")).toThrow();
    // The board's identity routes, which it serves under /v1 before any board.
    for (const tenant of ["auth", "me", "projects", "pair", "machines", "members", "github"]) {
      expect(isBoardName(tenant, "x")).toBe(false);
    }
  });

  test("a tenant whose name only begins like a route of the board's is an ordinary board", async () => {
    expect(isBoardName("mcphee", "app")).toBe(true);
    expect(isBoardName("health", "app")).toBe(true);
    const mcphee = { ...board, tenant: "mcphee", repo: "app" };
    expect(boardUrl(mcphee, "mode")).toBe(`${stub.base}/v1/mcphee/app/mode`);
    // The stub holds no such board for this key: a typed answer, from a request that was sent.
    expect((await client.get(mcphee, "mode", signal())).kind).toBe("wrong_board");
    expect(requestsTo("/v1/mcphee/app/mode")).toBe(1);
  });

  test("a key travels only over https, or plain http on this machine's loopback", () => {
    expect(isBase("https://dash.commitcycle.com")).toBe(true);
    expect(isBase("http://127.0.0.1:8787")).toBe(true);
    expect(isBase("http://dash.commitcycle.com")).toBe(false);
    expect(isBase("https://user:pass@dash.commitcycle.com")).toBe(false);
    expect(isBase("https://dash.commitcycle.com/v1/mcp")).toBe(false);
  });
});

describe("health", () => {
  test("reads /health without a key", async () => {
    const result = await client.health(stub.base, signal());
    expect(result.kind).toBe("ok");
    expect(result.kind === "ok" && result.body.commit).toBe("21aeb122c7224b3545788a2e8585c7ab7e598898");
    expect(stub.requests.at(-1)).toEqual({ method: "GET", path: "/health", authorized: false, protocol: "1" });
  });

  test("an HTML page in its place is outside the perimeter", async () => {
    stub.next("/health", { text: "<!doctype html><p>Sign in</p>" });
    expect((await client.health(stub.base, signal())).kind).toBe("outside_perimeter");
  });

  test("a 5xx is tried again with the same backoff, then unreachable", async () => {
    for (let i = 0; i < 3; i++) stub.next("/health", { status: 502, text: "<html>Bad gateway</html>" });
    expect((await client.health(stub.base, signal())).kind).toBe("unreachable");
    expect(clock.slept).toEqual([250, 1000]);
  });

  test("a connection that drops while the body arrives is no answer either", async () => {
    const dropping = startDroppingServer();
    try {
      expect((await client.health(dropping.base, signal())).kind).toBe("unreachable");
      expect(dropping.connections()).toBe(3);
    } finally {
      dropping.stop();
    }
  });
});

describe("a board that cannot be reached is named in plain words, never with a JavaScript error's name", () => {
  /** A client whose every request fails as Bun's fetch does, with the error's `code`, if any. */
  function failing(code?: string) {
    const runtime: Runtime = {
      ...clock.runtime,
      fetch: async () => {
        throw Object.assign(new TypeError("fetch failed"), code === undefined ? {} : { code });
      },
    };
    return new BoardClient(runtime, { retryDelaysMs: [250, 1000] });
  }
  const remote = { ...board, base: "https://dash.commitcycle.com" };
  const words: [string | undefined, string][] = [
    ["ECONNREFUSED", "Could not reach dash.commitcycle.com: it refused the connection."],
    ["ENOTFOUND", "Could not reach dash.commitcycle.com: this Mac could not look up its address."],
    ["ECONNRESET", "Could not reach dash.commitcycle.com: the connection was reset."],
    ["ETIMEDOUT", "Could not reach dash.commitcycle.com: the connection timed out."],
    ["ERR_SOMETHING_NEW", "Could not reach dash.commitcycle.com."],
    [undefined, "Could not reach dash.commitcycle.com."],
  ];
  for (const [code, message] of words) {
    test(`a request that fails with ${code ?? "no code"}`, async () => {
      expect(await failing(code).get(remote, "mode", signal())).toEqual({ kind: "unreachable", message });
      expect(await failing(code).health(remote.base, signal())).toEqual({ kind: "unreachable", message });
    });
  }

  test("a port that refuses, as the network does, and no message carries an error's name", async () => {
    const closed = startStubBoard();
    const base = closed.base;
    closed.stop();
    const host = new URL(base).host;
    const message = `Could not reach ${host}: it refused the connection.`;
    expect(await client.get({ ...board, base }, "mode", signal())).toEqual({ kind: "unreachable", message });
    expect(await client.health(base, signal())).toEqual({ kind: "unreachable", message });
  });

  test("a connection that drops while the body arrives", async () => {
    const dropping = startDroppingServer();
    try {
      const host = new URL(dropping.base).host;
      const message = `${host} stopped answering midway.`;
      expect(await client.get({ ...board, base: dropping.base }, "mode", signal())).toEqual({ kind: "unreachable", message });
      expect(await client.health(dropping.base, signal())).toEqual({ kind: "unreachable", message });
    } finally {
      dropping.stop();
    }
  });
});

describe("after every test above", () => {
  test("every request the stub received is a GET with cc-protocol 1, and none reached /v1/mcp", () => {
    expect(stub.requests.length).toBeGreaterThan(70);
    for (const request of stub.requests) {
      expect(request.method).toBe("GET");
      expect(request.path === "/v1/mcp" || request.path.startsWith("/v1/mcp/")).toBe(false);
      expect(request.protocol).toBe("1");
    }
  });
});
