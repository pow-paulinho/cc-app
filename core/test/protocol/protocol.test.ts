// The protocol's contract: the fixtures, the table in PROTOCOL.md, and how the core
// answers, in process and as a real process on a pipe.

import { afterAll, describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Writes } from "../../src/board/writes.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, SECRET_TYPES } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { notSolo, startStubBoard, stubRequest, stubZone } from "../stub-board.ts";

const CORE_DIR = join(import.meta.dir, "..", "..");
const FIXTURES = join(CORE_DIR, "protocol", "fixtures");
const KEY = "ccm_0123456789abcdef0123456789abcdef";
const stub = startStubBoard({ "pow/cc-app": KEY });
afterAll(() => stub.stop());
/**
 * The board.write requests the tests below sent that the core was to send on: the last test
 * holds the board's writes to exactly these, each once.
 */
let writesMeant = 0;

const fixtureTypes = readdirSync(FIXTURES)
  .filter((file) => file.endsWith(".json"))
  .map((file) => file.slice(0, -".json".length))
  .sort();
const fixture = (type: string) => JSON.parse(readFileSync(join(FIXTURES, `${type}.json`), "utf8"));

describe("the fixtures and the table", () => {
  test("every message type has one fixture, and every fixture is a message type", () => {
    expect(fixtureTypes).toEqual(Object.keys(MESSAGE_TYPES).sort());
  });

  test("PROTOCOL.md's table names exactly the fixtures' types, and marks the secret ones", () => {
    const text = readFileSync(join(CORE_DIR, "PROTOCOL.md"), "utf8");
    const section = text.slice(text.indexOf("## Message types"));
    const rows = [...section.matchAll(/^\| `([a-z.]+)` \| [^|]+ \| ([^|]+) \|/gm)].map((m) => ({
      type: m[1] ?? "",
      secret: (m[2] ?? "").includes("yes"),
    }));
    expect(rows.map((row) => row.type).sort()).toEqual(fixtureTypes);
    expect(rows.filter((row) => row.secret).map((row) => row.type)).toEqual([...SECRET_TYPES]);
  });

  test.each(fixtureTypes)("%s decodes, and encodes again to the same JSON", (type) => {
    const value = fixture(type);
    const schema = MESSAGE_TYPES[type]!;
    expect(problems(schema, value)).toEqual([]);
    expect(rebuild(schema, value)).toEqual(value);
  });

  test.each(fixtureTypes)("%s fails with a field the protocol does not know, at any depth", (type) => {
    const schema = MESSAGE_TYPES[type]!;
    const top = { ...fixture(type), unexpected: true };
    expect(problems(schema, top)).toContain("$.unexpected is not a field this protocol knows");
    const inner = fixture(type);
    const nested = inner.params ?? inner.result ?? inner.error;
    if (nested && typeof nested === "object") {
      // A list of boards' records, as boards.set's; find.board's names them only (CC-73).
      const target = Array.isArray(nested.boards) && typeof nested.boards[0] === "object" ? nested.boards[0] : nested;
      target.unexpected = 1;
      expect(problems(schema, inner).some((p) => p.endsWith("unexpected is not a field this protocol knows"))).toBe(true);
    }
  });
});

/**
 * A core in this process, reading the stub board, with the network's real clock. Its waits
 * last 5 ms at most, unless `waits` says they last as long as they are asked to; each
 * request's own 10 s lasts whole either way.
 */
function inProcessCore(waits: "short" | "whole" = "short") {
  const logged: string[] = [];
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms, signal) => sleep(waits === "short" ? Math.min(ms, 5) : ms, signal),
    log: (message) => logged.push(message),
  };
  // A read keeps its own 10 s as a write does: cut to 5 ms, an answer a busy machine gives
  // later is tried again, and the tries spend the board's budget until the page's next read
  // waits a minute for room (CC-58).
  const client = new BoardClient({ ...runtime, sleep });
  const registry = new Registry(client, runtime);
  // A write keeps its own 10 s whatever the other waits: cut short, a slow first answer would
  // fail it.
  const writes = new Writes({ ...runtime, sleep }, client);
  return { core: new Core(runtime, client, registry, undefined, undefined, undefined, writes), logged };
}

const line = (value: unknown) => JSON.stringify(value);
const setBoards = (id: number, key = KEY) =>
  line({ id, method: "boards.set", params: { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key }] } });

describe("the core's answers", () => {
  test("a line that is not a request gets no answer, only a note on stderr", async () => {
    const { core, logged } = inProcessCore();
    expect(await core.handle("not json")).toBeNull();
    expect(await core.handle("[1,2]")).toBeNull();
    expect(await core.handle('{"method":"hello"}')).toBeNull();
    expect(await core.handle('{"id":0,"method":"hello"}')).toBeNull();
    expect(await core.handle('{"id":"has space","method":"hello"}')).toBeNull();
    expect(logged).toHaveLength(5);
  });

  test("ids are echoed, numbers and strings alike", async () => {
    const { core } = inProcessCore();
    expect(await core.handle('{"id":42,"method":"hello"}')).toMatchObject({ id: 42, result: { name: "cc-core" } });
    expect(await core.handle('{"id":"app-7","method":"hello"}')).toMatchObject({ id: "app-7" });
  });

  test("an envelope with a field it does not have, or a bad timeout, is malformed", async () => {
    const { core } = inProcessCore();
    expect(await core.handle('{"id":1,"method":"hello","extra":1}')).toEqual({
      id: 1,
      error: { code: "malformed", message: 'A request has no field "extra".' },
    });
    expect(await core.handle('{"id":2,"method":"hello","timeout_ms":5}')).toMatchObject({ error: { code: "malformed" } });
  });

  test("an unknown method is named", async () => {
    const { core } = inProcessCore();
    expect(await core.handle('{"id":3,"method":"board.approve"}')).toEqual({
      id: 3,
      error: { code: "unknown_method", message: 'This core does not know the method "board.approve".' },
    });
    expect(await core.handle('{"id":4,"method":"toString"}')).toMatchObject({ error: { code: "unknown_method" } });
  });

  test("params that do not fit the method are refused, naming the first problem", async () => {
    const { core } = inProcessCore();
    expect(await core.handle('{"id":5,"method":"board.check","params":{"board":"no slash"}}')).toEqual({
      id: 5,
      error: { code: "invalid_params", message: "$.params.board is not in the expected form." },
    });
    expect(await core.handle('{"id":6,"method":"board.check"}')).toEqual({
      id: 6,
      error: { code: "invalid_params", message: "$.params is missing." },
    });
  });

  test("a protocol the core does not speak is refused at hello, with a clear error", async () => {
    const { core } = inProcessCore();
    expect(await core.handle('{"id":7,"method":"hello","params":{"protocol":2}}')).toEqual({
      id: 7,
      error: {
        code: "protocol_mismatch",
        message: "This core speaks protocol 1 and the app speaks 2: the app and its core come from different builds.",
      },
    });
  });

  test("boards.set holds the boards, answers their state without keys, and refuses what it cannot hold", async () => {
    const { core } = inProcessCore();
    const answer = await core.handle(setBoards(8));
    expect(answer).toEqual({ id: 8, result: { boards: [{ board: "pow/cc-app", base: stub.base, status: "unchecked" }] } });
    expect(JSON.stringify(answer)).not.toContain(KEY);
    const twice = line({
      id: 9,
      method: "boards.set",
      params: {
        boards: [
          { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY },
          { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY },
        ],
      },
    });
    expect(await core.handle(twice)).toMatchObject({ error: { code: "invalid_params" } });
    const clear = line({
      id: 10,
      method: "boards.set",
      params: { boards: [{ tenant: "pow", repo: "cc-app", base: "http://dash.commitcycle.com", key: KEY }] },
    });
    expect(await core.handle(clear)).toMatchObject({ error: { code: "invalid_params" } });
  });

  test("board.check reads the board with its key, and boards.status reports what it learned", async () => {
    const { core } = inProcessCore();
    await core.handle(setBoards(11));
    const checked = await core.handle('{"id":12,"method":"board.check","params":{"board":"pow/cc-app"}}');
    expect(checked).toMatchObject({ id: 12, result: { board: "pow/cc-app", status: "ok" } });
    expect(await core.handle('{"id":13,"method":"board.check","params":{"board":"pow/other"}}')).toMatchObject({
      error: { code: "unknown_board" },
    });
    await core.handle(setBoards(14, "ccm_revoked00000000000000"));
    expect(await core.handle('{"id":15,"method":"board.check","params":{"board":"pow/cc-app"}}')).toMatchObject({
      result: { status: "not_paired" },
    });
    expect(await core.handle('{"id":16,"method":"boards.status"}')).toMatchObject({
      result: { boards: [{ board: "pow/cc-app", status: "not_paired" }] },
    });
  });

  test("service.health reports the board's own fields", async () => {
    const { core } = inProcessCore();
    expect(await core.handle(line({ id: 17, method: "service.health", params: { base: stub.base } }))).toEqual({
      id: 17,
      result: {
        base: stub.base,
        status: "ok",
        protocol: 1,
        min_protocol: 1,
        latest: "0.1.26",
        ref: "main",
        commit: "21aeb122c7224b3545788a2e8585c7ab7e598898",
        started_at: "2026-12-11T18:22:23.198Z",
      },
    });
  });

  test("service.health reads only https, or http on this machine", async () => {
    const { core } = inProcessCore();
    for (const [id, base] of [
      [30, "http://dash.commitcycle.com"],
      [31, "https://user:pass@dash.commitcycle.com"],
    ] as const) {
      expect(await core.handle(line({ id, method: "service.health", params: { base } }))).toEqual({
        id,
        error: { code: "invalid_params", message: "$.params.base must be https, or http on this machine." },
      });
    }
    // Not an address at all: the message schema refuses these before the method sees them.
    for (const [id, base] of [
      [32, "ftp://127.0.0.1"],
      [33, "not an address"],
    ] as const) {
      expect(await core.handle(line({ id, method: "service.health", params: { base } }))).toMatchObject({
        id,
        error: { code: "invalid_params" },
      });
    }
  });

  test("a field named after one of every object's own members is as unknown as any other", async () => {
    const { core } = inProcessCore();
    for (const name of ["constructor", "toString", "__proto__", "hasOwnProperty", "valueOf"]) {
      const answer = await core.handle(`{"id":40,"method":"board.check","params":{"board":"pow/cc-app","${name}":1}}`);
      expect(answer).toEqual({
        id: 40,
        error: { code: "invalid_params", message: `$.params.${name} is not a field this protocol knows.` },
      });
      expect(await core.handle(`{"id":41,"method":"hello","params":{"protocol":1,"${name}":"x"}}`)).toMatchObject({
        error: { code: "invalid_params" },
      });
    }
  });

  test("a request with a million fields is checked without overflowing the stack", () => {
    const board: Record<string, unknown> = { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY };
    for (let i = 0; i < 1_000_000; i++) board[`f${i}`] = 1;
    const request = { id: 7, method: "boards.set", params: { boards: [board] } };
    expect(problems(MESSAGE_TYPES["boards.set.request"]!, request)).toHaveLength(1_000_000);
  });

  test("an id is a whole number up to 2^53 - 1, which both sides hold exactly, or a string", async () => {
    const { core, logged } = inProcessCore();
    expect(await core.handle('{"id":9007199254740991,"method":"hello"}')).toMatchObject({ id: 9007199254740991 });
    expect(await core.handle('{"id":9007199254740992,"method":"hello"}')).toBeNull();
    expect(await core.handle('{"id":1e21,"method":"hello"}')).toBeNull();
    expect(logged).toEqual([
      "a request without a usable id went unanswered",
      "a request without a usable id went unanswered",
    ]);
  });

  test("an invalid_params message fits the 500 characters an error message may have", async () => {
    const { core } = inProcessCore();
    const field = "x".repeat(2_000);
    const answer = await core.handle(`{"id":42,"method":"board.check","params":{"board":"pow/cc-app","${field}":1}}`);
    expect(answer).toMatchObject({ id: 42, error: { code: "invalid_params" } });
    expect(problems(MESSAGE_TYPES.error!, answer)).toEqual([]);
  });

  test("a message cut to its length never splits a character in two", async () => {
    const { core } = inProcessCore();
    await core.handle(setBoards(43));
    stub.next("/v1/pow/cc-app/mode", { status: 400, body: { error: `${"x".repeat(499)}😀` } });
    const answer = (await core.handle('{"id":44,"method":"board.check","params":{"board":"pow/cc-app"}}')) as {
      result: { status: string; message: string };
    };
    expect(answer.result.status).toBe("rejected");
    expect(answer.result.message).toBe("x".repeat(499));
  });

  test("a board removed while it is read is answered unknown_board, never an empty answer", async () => {
    const { core } = inProcessCore();
    await core.handle(setBoards(45));
    stub.next("/v1/pow/cc-app/mode", { delayMs: 300, body: { mode: "memory" } });
    const checking = core.handle('{"id":46,"method":"board.check","params":{"board":"pow/cc-app"}}');
    await Bun.sleep(50);
    expect(await core.handle('{"id":47,"method":"boards.set","params":{"boards":[]}}')).toEqual({
      id: 47,
      result: { boards: [] },
    });
    expect(await checking).toEqual({
      id: 46,
      error: { code: "unknown_board", message: "This core no longer holds a key for pow/cc-app." },
    });
  });

  test("a read made with a key since replaced answers for that key, and leaves the new key's state alone", async () => {
    const { core } = inProcessCore();
    // The old key, which the board refuses while the new one is handed over.
    await core.handle(setBoards(48, "ccm_fedcba9876543210fedcba9876543210"));
    stub.next("/v1/pow/cc-app/mode", { delayMs: 300, status: 401, body: { error: "That session is not valid any more." } });
    const checking = core.handle('{"id":49,"method":"board.check","params":{"board":"pow/cc-app"}}');
    await Bun.sleep(50);
    await core.handle(setBoards(50));
    expect(await checking).toMatchObject({ id: 49, result: { board: "pow/cc-app", status: "not_paired" } });
    expect(await core.handle('{"id":51,"method":"boards.status"}')).toMatchObject({
      result: { boards: [{ board: "pow/cc-app", status: "unchecked" }] },
    });
    expect(await core.handle('{"id":52,"method":"board.check","params":{"board":"pow/cc-app"}}')).toMatchObject({
      result: { status: "ok" },
    });
  });

  test("service.health passes on only protocol numbers the app can hold", async () => {
    const { core } = inProcessCore();
    stub.next("/health", { body: { ok: true, protocol: 1e300, min_protocol: -1, latest: "0.1.26" } });
    expect(await core.handle(line({ id: 53, method: "service.health", params: { base: stub.base } }))).toEqual({
      id: 53,
      result: { base: stub.base, status: "ok", latest: "0.1.26" },
    });
  });

  test("work that outlasts the time the request states is answered with a typed timeout", async () => {
    const { core } = inProcessCore();
    await core.handle(setBoards(18));
    stub.next("/v1/pow/cc-app/mode", { delayMs: 3_000, body: { mode: "memory" } });
    const started = performance.now();
    const answer = await core.handle('{"id":19,"method":"board.check","params":{"board":"pow/cc-app"},"timeout_ms":200}');
    expect(answer).toEqual({ id: 19, error: { code: "timeout", message: "board.check did not finish within 200 ms." } });
    expect(performance.now() - started).toBeLessThan(1_000);
  });
});

describe("board.write", () => {
  const facts = stub.facts();
  const write = (id: number, request: string, decision = "approved", board = "pow/cc-app") =>
    line({ id, method: "board.write", params: { board, action: "access.decide", fields: { request, decision } }, timeout_ms: 20_000 });
  const ready = (members = 1) => {
    facts.members = members;
    facts.requests.length = 0;
    facts.zones.length = 0;
    facts.zones.push(stubZone({ zone_id: "core", name: "The core" }));
    facts.requests.push(
      stubRequest({ id: "REQ-1", task_id: "CC-3", zone_id: "core", reason: "It reads the board." }),
      stubRequest({ id: "REQ-2", task_id: "CC-3", zone_id: "core", reason: "It reads the board again." }),
    );
  };
  const writes = () => stub.requests.filter((request) => request.method !== "GET");

  test("approves and denies on a board with one member, once each, and the requests' page shows it after its next read", async () => {
    ready();
    const { core, logged } = inProcessCore();
    await core.handle(setBoards(1));
    await core.handle(line({ id: 2, method: "reader.visible", params: { visible: true } }));
    const opened = (await core.handle(line({ id: 3, method: "page.open", params: { board: "pow/cc-app", place: { kind: "requests" } } }))) as {
      result: { page: string };
    };
    const states = async () => {
      const answer = (await core.handle(line({ id: 4, method: "page.view", params: { page: opened.result.page } }))) as {
        result: { view: { requests?: { rows: { id: string; state: string; decided_by?: string }[] } } };
      };
      return answer.result.view.requests?.rows ?? [];
    };
    // 15 s: room for a busy machine, and short of the reader's 20 s floor, so what shows the
    // decisions is the page's own read after the writes, not the reader's next full read.
    const until = async (check: (rows: { id: string; state: string; decided_by?: string }[]) => boolean) => {
      const deadline = performance.now() + 15_000;
      while (!check(await states())) {
        if (performance.now() > deadline) throw new Error(JSON.stringify(await states()));
        await Bun.sleep(10);
      }
    };
    await until((rows) => rows.find((row) => row.id === "REQ-1")?.state === "pending");

    const from = writes().length;
    writesMeant += 2;
    expect(await core.handle(write(5, "REQ-1"))).toEqual({
      id: 5,
      result: { board: "pow/cc-app", action: "access.decide", status: "done", recorded_by: "owner@example.com" },
    });
    expect(await core.handle(write(6, "REQ-2", "denied"))).toEqual({
      id: 6,
      result: { board: "pow/cc-app", action: "access.decide", status: "done", recorded_by: "owner@example.com" },
    });
    const sent = writes().slice(from);
    expect(sent.map((request) => [request.method, request.path, JSON.parse(request.body ?? "")])).toEqual([
      ["POST", "/v1/pow/cc-app/access-requests/REQ-1/resolve", { state: "approved", ttl_hours: null, channel: "mac" }],
      ["POST", "/v1/pow/cc-app/access-requests/REQ-2/resolve", { state: "denied", ttl_hours: null, channel: "mac" }],
    ]);
    await until((rows) => {
      const [one, two] = ["REQ-1", "REQ-2"].map((id) => rows.find((row) => row.id === id));
      return one?.state === "approved" && two?.state === "denied" && one.decided_by === "owner@example.com";
    });
    expect(facts.events.slice(-2).map((event) => event.reason)).toEqual([
      "write on The core — approved — via mac",
      "write on The core — denied — via mac",
    ]);
    expect(logged.filter((entry) => entry.startsWith("write "))).toHaveLength(2);
    expect(logged.join("\n")).not.toContain(KEY);
    core.abortAll();
  }, 40_000);

  test("on a team board answers the board's refusal word for word, and the request stays pending", async () => {
    ready(2);
    const { core } = inProcessCore();
    await core.handle(setBoards(1));
    writesMeant++;
    expect(await core.handle(write(2, "REQ-1"))).toEqual({
      id: 2,
      result: { board: "pow/cc-app", action: "access.decide", status: "refused", http: 403, message: notSolo(2) },
    });
    expect(facts.requests[0]?.state).toBe("pending");
    ready();
  });

  test("never carries a method, a path or another action: such params are refused, and nothing is sent", async () => {
    ready();
    const { core } = inProcessCore();
    await core.handle(setBoards(1));
    const from = stub.requests.length;
    for (const params of [
      { board: "pow/cc-app", action: "access.decide", fields: { request: "REQ-1", decision: "approved" }, method: "DELETE" },
      { board: "pow/cc-app", action: "access.decide", fields: { request: "REQ-1", decision: "approved", path: "mcp" } },
      { board: "pow/cc-app", action: "access.decide", fields: { request: "../../mcp", decision: "approved" } },
      { board: "pow/cc-app", action: "access.decide", fields: { request: "REQ-1", decision: "yes" } },
      { board: "pow/cc-app", action: "task.close", fields: { task: "CC-3" } },
      { board: "pow/cc-app", action: "access.decide" },
    ]) {
      expect(await core.handle(line({ id: 2, method: "board.write", params }))).toMatchObject({ error: { code: "invalid_params" } });
    }
    expect(await core.handle(write(3, "REQ-1", "approved", "pow/other"))).toEqual({
      id: 3,
      error: { code: "unknown_board", message: "This core holds no key for pow/other." },
    });
    expect(stub.requests.length).toBe(from);
  });

  test("sends one write at a time: one that comes while another is on its way is not sent", async () => {
    ready();
    // The write's own 10 s, whole: the first is on its way while the second comes.
    const { core } = inProcessCore("whole");
    await core.handle(setBoards(1));
    stub.next("/v1/pow/cc-app/access-requests/REQ-1/resolve", { delayMs: 300, body: { ok: true, request: { decided_by: "owner@example.com" } } });
    const from = writes().length;
    writesMeant++;
    const first = core.handle(write(2, "REQ-1"));
    await Bun.sleep(50);
    expect(await core.handle(write(3, "REQ-2"))).toEqual({
      id: 3,
      result: {
        board: "pow/cc-app",
        action: "access.decide",
        status: "failed",
        sent: false,
        message: "Another decision is on its way to a board, so nothing was sent.",
      },
    });
    expect(await first).toMatchObject({ id: 2, result: { status: "done" } });
    expect(writes().slice(from)).toHaveLength(1);
  });
});

// The real core, as the app runs it: the compiled executable when CC_CORE_BIN names
// one, or the source with bun.
const COMPILED = process.env.CC_CORE_BIN;
const CORE_COMMAND = COMPILED ? [COMPILED] : [process.execPath, "run", join(CORE_DIR, "src/main.ts")];

// Its stdin is closed after `closeAfter`: a number of milliseconds, or once what the core has
// written on stdout so far passes the check, waited for under a deadline.
async function runCore(input: string, closeAfter: number | ((stdout: string) => boolean) = 0) {
  const proc = Bun.spawn(CORE_COMMAND, {
    cwd: CORE_DIR,
    stdin: "pipe",
    stdout: "pipe",
    stderr: "pipe",
    env: { PATH: process.env.PATH ?? "/usr/bin:/bin" },
  });
  let stdout = "";
  const decoder = new TextDecoder();
  const read = (async () => {
    for await (const chunk of proc.stdout) stdout += decoder.decode(chunk, { stream: true });
    stdout += decoder.decode();
  })();
  const stderr = new Response(proc.stderr).text();
  proc.stdin.write(input);
  await proc.stdin.flush();
  if (typeof closeAfter === "number") {
    if (closeAfter > 0) await Bun.sleep(closeAfter);
  } else {
    const deadline = performance.now() + 20_000;
    while (!closeAfter(stdout)) {
      if (performance.now() > deadline) throw new Error(`the core never wrote what was waited for: ${stdout}`);
      await Bun.sleep(10);
    }
  }
  const closedAt = performance.now();
  await proc.stdin.end();
  await read;
  await proc.exited;
  return { stdout, stderr: await stderr, status: proc.exitCode, msToExit: performance.now() - closedAt };
}

describe(COMPILED ? `the compiled core (${COMPILED})` : "the core run from source", () => {
  test("writes nothing on stdout that answers no request, and never a key, on stdout or stderr", async () => {
    // To the first key only: the core reads both checks at once, and either may reach the stub first.
    stub.next("/v1/pow/cc-app/mode", { status: 429, body: { ok: false }, headers: { "cc-rate": "limited" } }, KEY);
    const requests = [
      line({ id: 1, method: "hello", params: { protocol: 1 } }),
      setBoards(2),
      line({ id: 3, method: "board.check", params: { board: "pow/cc-app" } }),
      line({ id: 4, method: "boards.status" }),
      line({ id: 5, method: "service.health", params: { base: stub.base } }),
      "this is not json",
      line({ method: "hello" }),
      line({ id: 6, method: "nope" }),
      setBoards(7, "ccm_ffffffffffffffffffffffffffffffff"),
      line({ id: 8, method: "board.check", params: { board: "pow/cc-app" } }),
    ];
    // Closed once every request with an id is answered: one still under way as stdin
    // closes is never answered.
    const { stdout, stderr, status } = await runCore(
      `${requests.join("\n")}\n`,
      (written) => written.split("\n").filter((l) => l.trim() !== "").length >= 8,
    );
    const answers = stdout.trim().split("\n").map((l) => JSON.parse(l));
    expect(answers.map((a) => a.id).sort()).toEqual([1, 2, 3, 4, 5, 6, 7, 8]);
    expect(answers.find((a) => a.id === 3)?.result.status).toBe("paused");
    expect(status).toBe(0);
    for (const output of [stdout, stderr]) {
      expect(output).not.toMatch(/(ccm|pair)_[0-9a-f]{8,}/);
      expect(output).not.toContain(KEY);
    }
    expect(stderr).toContain("a line that is not JSON went unanswered");
  }, 30_000);

  test("sends a board.write once, and answers how it ended", async () => {
    const facts = stub.facts();
    facts.members = 1;
    facts.requests.push(stubRequest({ id: "REQ-31", task_id: "CC-3", zone_id: "core", reason: "It reads the board." }));
    const from = stub.requests.filter((request) => request.method !== "GET").length;
    writesMeant++;
    const requests = [
      setBoards(1),
      line({ id: 2, method: "hello", params: { protocol: 1 } }),
      line({
        id: 3,
        method: "board.write",
        params: { board: "pow/cc-app", action: "access.decide", fields: { request: "REQ-31", decision: "approved" } },
        timeout_ms: 20_000,
      }),
    ];
    const { stdout, stderr, status } = await runCore(`${requests.join("\n")}\n`, (written) => written.includes('"id":3'));
    const answer = stdout.trim().split("\n").map((l) => JSON.parse(l)).find((a) => a.id === 3);
    expect(answer).toEqual({
      id: 3,
      result: { board: "pow/cc-app", action: "access.decide", status: "done", recorded_by: "owner@example.com" },
    });
    expect(status).toBe(0);
    expect(stub.requests.filter((request) => request.method !== "GET")).toHaveLength(from + 1);
    expect(stderr).toMatch(/write pow\/cc-app: access\.decide, done, \d+ ms/);
    for (const output of [stdout, stderr]) expect(output).not.toContain(KEY);
  });

  test("exits within a second after stdin closes while a request still reads the board", async () => {
    stub.next("/v1/pow/cc-app/mode", { delayMs: 10_000, body: { mode: "memory" } });
    const requests = [setBoards(1), line({ id: 2, method: "board.check", params: { board: "pow/cc-app" } })];
    const { stdout, msToExit, status } = await runCore(`${requests.join("\n")}\n`, 300);
    expect(msToExit).toBeLessThan(1_000);
    expect(status).toBe(0);
    // boards.set was answered; the check still waiting on the board was aborted, unanswered.
    expect(stdout.trim().split("\n").map((l) => JSON.parse(l).id)).toEqual([1]);
  });
});

describe("after every test above", () => {
  test("the core sent the board only GETs and the listed writes, each once for one board.write, and nothing to /v1/mcp", () => {
    expect(stub.requests.length).toBeGreaterThan(10);
    const writes = stub.requests.filter((request) => request.method !== "GET");
    expect(writesMeant).toBeGreaterThan(0);
    expect(writes).toHaveLength(writesMeant);
    for (const request of stub.requests) {
      expect(request.path === "/v1/mcp" || request.path.startsWith("/v1/mcp/")).toBe(false);
    }
    for (const request of writes) {
      // The action table's one request: access.decide.
      expect(request.method).toBe("POST");
      expect(request.path).toMatch(/^\/v1\/pow\/cc-app\/access-requests\/REQ-[0-9]+\/resolve$/);
      const body = JSON.parse(request.body ?? "");
      expect(Object.keys(body).sort()).toEqual(["channel", "state", "ttl_hours"]);
      expect(body.channel).toBe("mac");
      expect(["approved", "denied"]).toContain(body.state);
    }
  });
});
