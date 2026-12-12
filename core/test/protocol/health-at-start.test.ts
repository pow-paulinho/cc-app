// The core reads each service's /health once, at the start: the first time
// boards.set brings a board there. What it finds reaches the app only as the state
// of that service's boards.

import { afterEach, expect, test } from "bun:test";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { type StubBoard, startStubBoard } from "../stub-board.ts";

const KEY = "ccm_0123456789abcdef0123456789abcdef";
const OTHER_KEY = "ccm_fedcba9876543210fedcba9876543210";
let stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs) {
    // Whatever the test did, the core sent the board only GETs, and nothing to /v1/mcp.
    for (const request of stub.requests) {
      expect(request.method).toBe("GET");
      expect(request.path === "/v1/mcp" || request.path.startsWith("/v1/mcp/")).toBe(false);
    }
    stub.stop();
  }
  stubs = [];
});

function stubBoard() {
  const stub = startStubBoard({ "pow/cc-app": KEY, "pow/other": OTHER_KEY });
  stubs.push(stub);
  return stub;
}

/** A core in this process, with retries that wait 5 ms at most. */
function core() {
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms, signal) => sleep(Math.min(ms, 5), signal),
    log: () => {},
  };
  const client = new BoardClient(runtime);
  return new Core(runtime, client, new Registry(client, runtime));
}

const setBoards = (base: string, boards: [string, string][]) =>
  JSON.stringify({
    id: 1,
    method: "boards.set",
    params: { boards: boards.map(([repo, key]) => ({ tenant: "pow", repo, base, key })) },
  });

async function statusOf(cc: Core, until: (status: string) => boolean = () => true) {
  const deadline = Date.now() + 3_000;
  while (true) {
    const answer = (await cc.handle('{"id":2,"method":"boards.status"}')) as {
      result: { boards: { board: string; status: string; message?: string; checked_at?: string }[] };
    };
    const boards = answer.result.boards;
    if (boards.every((board) => until(board.status)) || Date.now() > deadline) return boards;
    await Bun.sleep(10);
  }
}

const healthReads = (stub: StubBoard) => stub.requests.filter((request) => request.path === "/health");

test("boards.set reads each new service's /health once, without a key, and answers before it", async () => {
  const stub = stubBoard();
  stub.next("/health", { delayMs: 300, body: { ok: true, protocol: 1, min_protocol: 1 } });
  const cc = core();
  const started = performance.now();
  const answer = await cc.handle(setBoards(stub.base, [["cc-app", KEY], ["other", OTHER_KEY]]));
  expect(performance.now() - started).toBeLessThan(200);
  expect(answer).toMatchObject({ result: { boards: [{ status: "unchecked" }, { status: "unchecked" }] } });

  const deadline = Date.now() + 2_000;
  while (healthReads(stub).length === 0 && Date.now() < deadline) await Bun.sleep(10);
  await Bun.sleep(400);
  expect(healthReads(stub)).toEqual([{ method: "GET", path: "/health", authorized: false, protocol: "1" }]);
  // An ok service leaves its boards to be read.
  expect((await statusOf(cc)).map((board) => board.status)).toEqual(["unchecked", "unchecked"]);

  // The same service again, even with other keys: not read again.
  await cc.handle(setBoards(stub.base, [["cc-app", KEY]]));
  await cc.handle(setBoards(stub.base, [["cc-app", OTHER_KEY], ["other", OTHER_KEY]]));
  await Bun.sleep(200);
  expect(healthReads(stub)).toHaveLength(1);
});

test("a service behind a sign-in marks its boards outside the perimeter, now and when added later", async () => {
  const stub = stubBoard();
  stub.next("/health", {
    status: 302,
    noProtocolHeader: true,
    headers: { location: "https://pow.cloudflareaccess.com/cdn-cgi/access/login/dash.commitcycle.com" },
  });
  const cc = core();
  await cc.handle(setBoards(stub.base, [["cc-app", KEY]]));
  const [board] = await statusOf(cc, (status) => status !== "unchecked");
  expect(board).toMatchObject({ board: "pow/cc-app", status: "outside_perimeter" });
  expect(board?.message).toContain("redirected to pow.cloudflareaccess.com");
  expect(board?.checked_at).toBeUndefined();

  await cc.handle(setBoards(stub.base, [["cc-app", KEY], ["other", OTHER_KEY]]));
  expect((await statusOf(cc)).map((b) => b.status)).toEqual(["outside_perimeter", "outside_perimeter"]);
});

test("a service that needs a newer protocol marks its boards too old", async () => {
  const stub = stubBoard();
  stub.next("/health", { body: { ok: true, protocol: 2, min_protocol: 2 } });
  const cc = core();
  await cc.handle(setBoards(stub.base, [["cc-app", KEY]]));
  const [board] = await statusOf(cc, (status) => status !== "unchecked");
  expect(board).toMatchObject({ status: "too_old", message: "The board needs protocol 2 or later; this core speaks 1." });
});

test("a board already read keeps what its own read said", async () => {
  const stub = stubBoard();
  stub.next("/health", { delayMs: 300, text: "<html>Sign in</html>" });
  const cc = core();
  await cc.handle(setBoards(stub.base, [["cc-app", KEY], ["other", OTHER_KEY]]));
  expect(await cc.handle('{"id":3,"method":"board.check","params":{"board":"pow/cc-app"}}')).toMatchObject({
    result: { status: "ok" },
  });
  const boards = await statusOf(cc, (status) => status !== "unchecked");
  expect(boards.map((b) => [b.board, b.status])).toEqual([
    ["pow/cc-app", "ok"],
    ["pow/other", "outside_perimeter"],
  ]);
});

test("a service that does not answer marks its boards unreachable, and is not remembered for later boards", async () => {
  // A port that was just closed: nothing listens there.
  const closed = startStubBoard();
  const base = closed.base;
  closed.stop();
  const cc = core();
  await cc.handle(setBoards(base, [["cc-app", KEY]]));
  const [board] = await statusOf(cc, (status) => status !== "unchecked");
  expect(board).toMatchObject({ status: "unreachable" });
  await cc.handle(setBoards(base, [["cc-app", OTHER_KEY]]));
  expect((await statusOf(cc)).map((b) => b.status)).toEqual(["unchecked"]);
});

test("a read of /health still under way is aborted when the core ends", async () => {
  const stub = stubBoard();
  stub.next("/health", { delayMs: 5_000, body: { ok: true } });
  const cc = core();
  await cc.handle(setBoards(stub.base, [["cc-app", KEY]]));
  await Bun.sleep(50);
  cc.abortAll();
  await Bun.sleep(50);
  // Nothing was recorded from an aborted read: the board is still unchecked.
  expect((await statusOf(cc)).map((b) => b.status)).toEqual(["unchecked"]);
});
