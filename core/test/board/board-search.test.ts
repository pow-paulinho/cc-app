// ⌘K's search of the boards (CC-73): the person's words go to GET related?q= on each board
// they chose, once, when they chose the line that says so, and to no board otherwise; each
// board's tasks, or why it found none, in the board's words; nothing kept, nothing logged of
// the words.

import { afterEach, describe, expect, test } from "bun:test";
import { searchable, searchPath } from "../../src/board/board-search.ts";
import { BoardClient } from "../../src/board/client.ts";
import { Pages } from "../../src/board/pages.ts";
import { Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, RELATED_READ } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, type StubRelated, startStubBoard, stubTask } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const KEYS = { "pow/cc-app": "ccm_searchapp0123456789abcdef", "pow/website": "ccm_searchweb0123456789abcdef" };

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

function setup() {
  const stub = startStubBoard(KEYS);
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
  const pair = () =>
    call("boards.set", {
      boards: Object.entries(KEYS).map(([board, key]) => ({ tenant: board.split("/")[0], repo: board.split("/")[1], base: stub.base, key })),
    });
  /** Every request to a board's search for words alone, by board and path: a task page's related tasks name their task. */
  const searches = () => sent.filter((request) => /^\/v1\/[^/]+\/[^/]+\/related\?q=[^&]*&limit=\d+$/.test(request.path)).map((request) => request.path.slice(4));
  return { stub, clock, sent, logged, call, pair, searches };
}

const row = (id: string, title: string, why: string | null = null): StubRelated => ({ task_id: id, title, state: "Done", score: 1, shared: ["core/src/board/reader.ts"], why, via: ["meaning", "words"] });

describe("find.board", () => {
  test("sends the words to each board named, once, and answers what each found, best first, at most ten", async () => {
    const t = setup();
    await t.pair();
    t.stub.facts("pow/cc-app").related.set("the reader's budget", [row("CC-2", "The core", "Matched: reader"), ...Array.from({ length: 12 }, (_, i) => row(`CC-${10 + i}`, `T${i}`))]);
    t.stub.facts("pow/website").tasks.push(stubTask("pow/website", { id: "W-1", title: "A page", state: "Todo" }));
    // Nothing goes before the person chooses the line: ⌘K's own find reads no board.
    await t.call("find", { query: "the reader's budget" });
    expect(t.searches()).toEqual([]);
    const promise = t.call("find.board", { query: "  the reader's budget ", boards: ["pow/cc-app", "pow/website", "pow/cc-app"] });
    await t.clock.advance(0);
    const answer = await promise;
    expect(t.searches()).toEqual([
      `pow/cc-app/related?q=the%20reader%27s%20budget&limit=${RELATED_READ}`,
      `pow/website/related?q=the%20reader%27s%20budget&limit=${RELATED_READ}`,
    ]);
    const [app, website] = answer.result.results;
    expect(app).toMatchObject({ board: "pow/cc-app", status: "found", meaning: "on" });
    expect(app.rows).toHaveLength(RELATED_READ);
    expect(app.rows[0]).toEqual({ task_id: "CC-2", title: "The core", state: "Done", why: "Matched: reader", shared: ["core/src/board/reader.ts"], via: ["meaning", "words"] });
    // A board whose search found nothing says so, and that it searched without meaning.
    expect(website).toEqual({ board: "pow/website", status: "found", rows: [], meaning: "off" });
    // The log has how many boards answered, never the words.
    expect(t.logged.some((line) => /^find board: 2 of 2 boards answered, \d+ ms$/.test(line))).toBe(true);
    for (const line of t.logged) expect(line).not.toContain("budget");
  });

  test("each board's failure in its own words, beside the others' results", async () => {
    const t = setup();
    await t.pair();
    t.stub.facts("pow/cc-app").related.set("cards", [row("CC-60", "Cards")]);
    t.stub.next("/v1/pow/website/related", { status: 400, body: { error: '"q" (the request, in a sentence) or "paths" (comma-separated) is required' } });
    const promise = t.call("find.board", { query: "cards", boards: ["pow/cc-app", "pow/website", "pow/unknown"] });
    await t.clock.advance(0);
    const answer = await promise;
    expect(answer.result.results).toEqual([
      { board: "pow/cc-app", status: "found", rows: [{ task_id: "CC-60", title: "Cards", state: "Done", shared: ["core/src/board/reader.ts"], via: ["meaning", "words"] }], meaning: "on" },
      { board: "pow/website", status: "failed", message: '"q" (the request, in a sentence) or "paths" (comma-separated) is required' },
      { board: "pow/unknown", status: "failed", message: "This core holds no key it can use for pow/unknown now." },
    ]);
    // A board rate limited, and one that answers in another shape.
    t.stub.next("/v1/pow/cc-app/related", { status: 429, body: { error: "slow down" } });
    t.stub.next("/v1/pow/website/related", { body: { related: "none" } });
    const again = t.call("find.board", { query: "cards", boards: ["pow/cc-app", "pow/website"] });
    await t.clock.advance(0);
    const later = await again;
    expect(later.result.results[0]).toMatchObject({ board: "pow/cc-app", status: "failed" });
    expect(later.result.results[0].message).toMatch(/^pow\/cc-app is rate limited; reading it again in \d+ s\.$/);
    expect(later.result.results[1]).toEqual({ board: "pow/website", status: "failed", message: "pow/website answered its search in a shape this app cannot read." });
  });

  test("words that hold a control character or look like a key go to no board", async () => {
    const t = setup();
    await t.pair();
    for (const query of ["one\ntwo", "ccm_0123456789abcdef0123456789abcdef", "   "]) {
      const answer = await t.call("find.board", { query, boards: ["pow/cc-app"] });
      expect(answer.error?.code).toBe("invalid_params");
    }
    expect((await t.call("find.board", { query: "", boards: ["pow/cc-app"] })).error?.code).toBe("invalid_params");
    expect(t.searches()).toEqual([]);
    expect(searchable("the reader")).toBe(true);
    expect(searchPath(" Ça & 100% ")).toBe(`related?q=%C3%87a%20%26%20100%25&limit=${RELATED_READ}`);
  });

  test("under the pages' budget: a board whose minute is spent waits for room", async () => {
    const t = setup();
    await t.pair();
    // Every page request of the minute already went.
    for (let i = 0; i < 15; i++) t.stub.facts("pow/cc-app").tasks.push(stubTask("pow/cc-app", { id: `CC-${i + 1}`, title: `T${i}`, state: "Todo" }));
    const opened: string[] = [];
    for (let i = 0; i < 4; i++) opened.push((await t.call("page.open", { board: "pow/cc-app", place: { kind: "task", id: `CC-${i + 1}` } })).result.page);
    await t.clock.advance(0);
    const promise = t.call("find.board", { query: "cards", boards: ["pow/cc-app"] });
    await t.clock.advance(0);
    // It waits for room, which the minute's end brings.
    expect(t.searches()).toEqual([]);
    await t.clock.advance(60_000);
    const answer = await promise;
    expect(answer.result.results[0]).toMatchObject({ board: "pow/cc-app", status: "found" });
    expect(t.searches()).toHaveLength(1);
  });
});
