// The board's export (CC-36): export.start reads GET export once, under the board's
// budget, and export.part hands it over in parts, each within the app's 1 MiB line,
// whatever the text; export.close lets it go. On the stub board's recorded answers, in
// this process on a clock the test moves.

import { afterEach, describe, expect, test } from "bun:test";
import { BoardClient } from "../../src/board/client.ts";
import { exportFilename, partBounds } from "../../src/board/export.ts";
import { READER } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { EXPORT, MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, startStubBoard } from "../stub-board.ts";
import { fetchError, TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_export0123456789abcdef";
const PREFIX = `/v1/${BOARD}/`;
/** The app's line limit: CoreLink's LineFramer. */
const LINE_MAX_BYTES = 1024 * 1024;

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

function setup() {
  const stub = startStubBoard({ [BOARD]: KEY });
  stubs.push(stub);
  const clock = new TestClock();
  const { runtime, sent, logged, hold, fail } = testRuntime(clock, stub);
  const client = new BoardClient(runtime);
  const registry = new Registry(client, runtime);
  const core = new Core(runtime, client, registry);
  let next = 0;
  const lines: string[] = [];
  const call = async (method: string, params?: unknown, timeout_ms = 60_000): Promise<Answer> => {
    const answer = (await core.handle(JSON.stringify({ id: ++next, method, params, timeout_ms }))) as Answer | null;
    if (answer === null) throw new Error(`${method} went unanswered`);
    expect(problems(MESSAGE_TYPES[answer.error ? "error" : `${method}.result`]!, answer)).toEqual([]);
    lines.push(JSON.stringify(answer));
    return answer;
  };
  const pair = () => call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] });
  /** Every part of an export, in order, joined. */
  const whole = async (id: string, parts: number) => {
    let text = "";
    for (let part = 0; part < parts; part++) {
      const answer = await call("export.part", { export: id, part });
      expect(answer.error).toBeUndefined();
      text += answer.result.text;
    }
    return text;
  };
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX)).map((request) => request.path.slice(PREFIX.length));
  return { stub, facts: stub.facts(), clock, client, logged, hold, fail, call, pair, whole, reads, lines };
}

const SAMPLE = "# pow/cc-app\n\nExported 2026-12-11T18:00:00.000Z.\n\n## CC-1 · The zones\n\nDone · Café ✓ 🚀\n";

describe("export.start", () => {
  test("reads GET export once, and hands it over in one part with the board's file name and its bytes", async () => {
    const t = setup();
    t.facts.exportText = SAMPLE;
    await t.pair();
    const started = await t.call("export.start", { board: BOARD });
    const bytes = new TextEncoder().encode(SAMPLE).length;
    expect(started.result).toEqual({ export: "export-1", status: "ready", filename: "cc-app-board.md", bytes, parts: 1 });
    expect(t.reads()).toEqual(["export"]);
    expect(await t.whole("export-1", 1)).toBe(SAMPLE);
    expect(t.logged).toContain(`export ${BOARD}: ok, ${bytes} bytes in 1 parts, 0 ms`);
    // What it holds never reaches the log.
    for (const line of t.logged) expect(line).not.toContain("CC-1");
    expect((await t.call("export.close", { export: "export-1" })).result).toEqual({ export: "export-1", closed: true });
    expect((await t.call("export.part", { export: "export-1", part: 0 })).error?.code).toBe("unknown_export");
    expect((await t.call("export.close", { export: "export-1" })).result).toEqual({ export: "export-1", closed: false });
  });

  test("an empty export is one empty part", async () => {
    const t = setup();
    t.facts.exportText = "";
    await t.pair();
    expect((await t.call("export.start", { board: BOARD })).result).toMatchObject({ status: "ready", bytes: 0, parts: 1 });
    expect((await t.call("export.part", { export: "export-1", part: 0 })).result.text).toBe("");
    expect((await t.call("export.part", { export: "export-1", part: 1 })).error?.code).toBe("unknown_export");
  });

  test("the worst text, a control character in every code unit, comes in parts whose lines stay within 1 MiB, and joins to the whole", async () => {
    const t = setup();
    // JSON writes U+0001 as \u0001: six bytes for one code unit. And emoji at each part's edge.
    const text = `${"\u0001".repeat(EXPORT.partUnits - 1)}🚀${"\u0001".repeat(EXPORT.partUnits * 2)}"\\🚀`;
    t.facts.exportText = text;
    await t.pair();
    const started = (await t.call("export.start", { board: BOARD })).result;
    expect(started.parts).toBe(4);
    expect(await t.whole(started.export, started.parts)).toBe(text);
    const parts = t.lines.filter((line) => line.includes('"part":'));
    for (const line of parts) expect(new TextEncoder().encode(line).length).toBeLessThan(LINE_MAX_BYTES - 1024);
    // The pair 🚀 straddled the first edge: it went whole into the second part.
    expect(JSON.parse(parts[0]!).result.text).toHaveLength(EXPORT.partUnits - 1);
    expect(started.bytes).toBe(new TextEncoder().encode(text).length);
  });

  test("anything shaped like a key or a poll token is redacted, as everything the core passes on", async () => {
    const t = setup();
    t.facts.exportText = "A note pasted ccm_0123456789abcdef0123456789abcdef and pair_0123456789abcdef0123456789abcdef.\n";
    await t.pair();
    const started = (await t.call("export.start", { board: BOARD })).result;
    const text = await t.whole(started.export, started.parts);
    expect(text).toBe("A note pasted ccm_[redacted] and pair_[redacted].\n");
    expect(started.bytes).toBe(new TextEncoder().encode(text).length);
  });

  test("a newer export lets go of the one before; the core holds one at a time, and lets it go ten minutes on", async () => {
    const t = setup();
    t.facts.exportText = SAMPLE;
    await t.pair();
    await t.call("export.start", { board: BOARD });
    expect((await t.call("export.start", { board: BOARD })).result.export).toBe("export-2");
    expect((await t.call("export.part", { export: "export-1", part: 0 })).error).toEqual({
      code: "unknown_export",
      message: "This core holds no export export-1 with a part 0.",
    });
    expect((await t.call("export.part", { export: "export-2", part: 0 })).result.text).toBe(SAMPLE);
    await t.clock.advance(EXPORT.keepMs);
    expect((await t.call("export.part", { export: "export-2", part: 0 })).error?.code).toBe("unknown_export");
  });

  test.each([
    { name: "a board that predates the export", answer: { status: 404, body: { error: "not found" } }, message: "pow/cc-app predates the export. Update it." },
    { name: "a sign-in in front of the board", answer: { text: "<!doctype html><title>Sign in</title>", noProtocolHeader: true }, message: "answered with a web page" },
    { name: "a key the board no longer takes", answer: { status: 401, body: { error: "That session is not valid any more. Sign in again." } }, message: "That session is not valid any more. Sign in again." },
    { name: "JSON where the Markdown should be", answer: { body: { tasks: [] } }, message: "pow/cc-app answered its export without Markdown: it may predate the export. Update it." },
  ])("$name fails the export, with the reason, and holds nothing", async ({ answer, message }) => {
    const t = setup();
    t.facts.exportText = SAMPLE;
    t.stub.next(`${PREFIX}export`, answer);
    await t.pair();
    const started = await t.call("export.start", { board: BOARD });
    expect(started.result.status).toBe("failed");
    expect(started.result.message).toContain(message);
    expect((await t.call("export.part", { export: "export-1", part: 0 })).error?.code).toBe("unknown_export");
  });

  test("no answer is tried once more, and a try may take 25 seconds", async () => {
    const t = setup();
    t.facts.exportText = SAMPLE;
    await t.pair();
    t.fail(`${PREFIX}export`, "GET", fetchError("ECONNRESET"));
    const again = t.call("export.start", { board: BOARD });
    await t.clock.advance(1_000);
    expect((await again).result.status).toBe("ready");
    expect(t.reads()).toEqual(["export", "export"]);

    const late = setup();
    late.facts.exportText = SAMPLE;
    await late.pair();
    const release = late.hold(`${PREFIX}export`);
    const started = late.call("export.start", { board: BOARD });
    await late.clock.advance(EXPORT.tryTimeoutMs * EXPORT.tries + 1_000);
    const answer = (await started).result;
    expect(answer).toEqual({ status: "failed", message: `127.0.0.1:${new URL(late.stub.base).port} did not answer within 25 s.` });
    expect(late.reads()).toEqual(["export", "export"]);
    await release();
  });

  test("an export larger than 64 MiB is not read further", async () => {
    const t = setup();
    t.facts.exportText = "x".repeat(EXPORT.maxBytes + 1);
    await t.pair();
    const started = (await t.call("export.start", { board: BOARD })).result;
    expect(started).toEqual({ status: "failed", message: "pow/cc-app answered with more than 64 MiB, which this app does not read." });
  });

  test("goes only while the board has had fewer than 19 requests in the last minute", async () => {
    const t = setup();
    t.facts.exportText = SAMPLE;
    await t.pair();
    for (let i = 0; i < READER.perMinute; i++) await t.call("board.check", { board: BOARD });
    const started = (await t.call("export.start", { board: BOARD })).result;
    expect(started.status).toBe("failed");
    expect(started.message).toBe("This Mac already sent pow/cc-app 19 requests in the last minute. Export it again in a minute.");
    expect(t.reads().filter((path) => path === "export")).toHaveLength(0);
  });

  test("a board the core holds no key for is unknown_board", async () => {
    const t = setup();
    expect((await t.call("export.start", { board: BOARD })).error?.code).toBe("unknown_board");
  });
});

describe("parts", () => {
  test("never more than the units a part may hold, never a surrogate pair cut in two", () => {
    expect(partBounds("", 4)).toEqual([0, 0]);
    expect(partBounds("abcd", 4)).toEqual([0, 4]);
    expect(partBounds("abcde", 4)).toEqual([0, 4, 5]);
    expect(partBounds("abc🚀d", 4)).toEqual([0, 3, 6]);
    expect(partBounds("🚀🚀🚀", 3)).toEqual([0, 2, 4, 6]);
  });

  test("the file name is the board's, kept to a plain name", () => {
    expect(exportFilename("cc-app")).toBe("cc-app-board.md");
    expect(exportFilename("a.b_c")).toBe("a.b_c-board.md");
  });
});
