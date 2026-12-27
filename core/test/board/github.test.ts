// The board's GitHub page and its proof queue (CC-36), on a clock the tests move: what the
// page reads and when, what it holds from the board's recorded answers, what it says when
// the board answers anything else, that no address the board wrote reaches the app, and
// that the largest page stays under 512 KiB.

import { afterEach, describe, expect, test } from "bun:test";
import { BoardClient } from "../../src/board/client.ts";
import { GITHUB_READS, githubPageFrom, isPullRequestOf, refusalOf } from "../../src/board/github-view.ts";
import { PAGES, Pages } from "../../src/board/pages.ts";
import { Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { GITHUB_ROWS, MESSAGE_TYPES, PAGE_MAX_BYTES, PAGE_TEXT } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, startStubBoard, stubGithubItem, stubQueuedProof } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_github0123456789abcdef";
const PREFIX = `/v1/${BOARD}/`;
const MINUTE = 60_000;

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

function setup() {
  const stub = startStubBoard({ [BOARD]: KEY });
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
  const pair = () => call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] });
  const open = async (): Promise<string> => {
    const answer = await call("page.open", { board: BOARD, place: { kind: "github" } });
    expect(answer.error).toBeUndefined();
    return answer.result.page;
  };
  const page = async (id: string): Promise<Record<string, any>> => {
    const answer = await call("page.view", { page: id });
    expect(answer.error).toBeUndefined();
    return answer.result.view;
  };
  const reads = () => sent.filter((request) => request.path.startsWith(PREFIX)).map((request) => request.path.slice(PREFIX.length));
  const at = (offsetMs: number) => new Date(clock.now + offsetMs).toISOString();
  return { stub, facts: stub.facts(), clock, logged, call, pair, open, page, reads, at };
}

type Setup = ReturnType<typeof setup>;

/** The board's answers as pow/commitcycle@21aeb12 writes them, for a board wired to GitHub. */
function wired(t: Setup) {
  const { facts, at } = t;
  facts.github = {
    repo: "pow/cc-app",
    app: {
      configured: true,
      slug: "commitcycle",
      install_url: "https://github.com/apps/commitcycle/installations/new",
      installed: true,
      installation_id: 4242,
      account: "pow",
      manage_url: "https://github.com/settings/installations/4242",
    },
    webhook: { last_received_at: at(-90_000) },
    counts: { needs_you: 2, closed_on_merge: 14, paused: 1, waiting_pr: 0, unverified: 1 },
  };
  facts.githubItems.push(
    stubGithubItem({
      task_id: "CC-31",
      title: "Notifications",
      state: "In Review",
      at: at(-60_000),
      reason: 'merged, and the closing gate refused it: the quality gate is "tests" and nothing has been attached as evidence.',
      pr_number: 52,
      pr_url: "https://github.com/pow/cc-app/pull/52",
      pr_verified: true,
    }),
    stubGithubItem({
      task_id: "CC-30",
      title: "The plan page",
      state: "In Review",
      at: at(-120_000),
      reason: 'merged, and the closing gate refused it: it edits app/Sources/X.swift in "core", which this task never declared.',
      pr_number: 51,
      // Not the board's repository: the app is not handed a way to open it.
      pr_url: "https://github.com/someone-else/cc-app/pull/51",
      pr_verified: false,
    }),
    stubGithubItem({ task_id: "CC-29", title: "Links", status: "closed_on_merge", state: "Done", pr_number: 50, pr_url: "https://github.com/pow/cc-app/pull/50" }),
  );
  facts.proofQueue.push(
    stubQueuedProof({
      id: "CC-27",
      title: "The import guard",
      acceptance_criteria: ["It reads every file.", "It names the type."],
      quality_gate: "manual",
      who: "person",
      prs: [
        { number: 48, url: "https://github.com/pow/cc-app/pull/48", head_sha: "A1B2C3D4E5F60718293A4B5C6D7E8F9012345678", merged_at: at(-3_600_000) },
        { number: 49, url: "https://github.com/pow/cc-app/pull/49?tab=files", head_sha: "b".repeat(40), merged_at: null },
      ],
      last_proof: { verdict: "unclear", at: at(-1_800_000), by: "owner@example.com", verifier: null },
    }),
    stubQueuedProof({ id: "CC-26", title: "The Island", quality_gate: "screenshots", who: "verifier" }),
  );
}

describe("the GitHub page", () => {
  test("reads the wiring, the rows that need a person and the proof queue, three GETs, and holds what the console shows", async () => {
    const t = setup();
    wired(t);
    await t.pair();
    const id = await t.open();
    await t.clock.advance(0);
    expect(t.reads()).toEqual([...GITHUB_READS]);
    expect(GITHUB_READS).toEqual(["github", "github/items?status=needs_you&limit=50", "proofs?limit=20"]);
    const view = await t.page(id);
    expect(view.state).toBe("content");
    expect(view.place).toEqual({ kind: "github" });
    expect(view.github).toEqual({
      repo: "pow/cc-app",
      app: { configured: true, installed: true, account: "pow" },
      last_delivery_at: t.at(-90_000),
      // GET github's counts, as the console's status line and filter show them.
      counts: { needs_you: 2, closed_on_merge: 14, paused: 1, waiting_pr: 0, unverified: 1 },
      needs_you: {
        rows: [
          {
            task_id: "CC-31",
            title: "Notifications",
            state: "In Review",
            at: t.at(-60_000),
            reason: "evidence missing: tests",
            refusal: 'the quality gate is "tests" and nothing has been attached as evidence.',
            pr: { number: 52, verified: true, linked: true },
          },
          {
            task_id: "CC-30",
            title: "The plan page",
            state: "In Review",
            at: t.at(-120_000),
            reason: "undeclared zone: core",
            refusal: 'it edits app/Sources/X.swift in "core", which this task never declared.',
            pr: { number: 51, verified: false, linked: false },
          },
        ],
        more: false,
      },
      proofs: {
        rows: [
          {
            task_id: "CC-27",
            title: "The import guard",
            quality_gate: "manual",
            who: "person",
            criteria: 2,
            prs: {
              rows: [
                { number: 48, linked: true, sha: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", merged_at: t.at(-3_600_000) },
                { number: 49, linked: false },
              ],
              left_out: 0,
            },
            last_proof: { verdict: "unclear", at: t.at(-1_800_000), by: "owner@example.com" },
          },
          { task_id: "CC-26", title: "The Island", quality_gate: "screenshots", who: "verifier", criteria: 0, prs: { rows: [], left_out: 0 } },
        ],
        more: false,
      },
    });
    // No address the board wrote reaches the app: not the App's, not a pull request's.
    expect(JSON.stringify(view)).not.toContain("https://");
    expect(t.logged).toContain(`page ${BOARD} github: ok, 3 of 3 reads, 0 ms`);
  });

  test("a board with no repository connected, and an App GitHub could not say of, holds no repo and no installed", async () => {
    const t = setup();
    t.facts.github.app.configured = true;
    t.facts.github.app.installed = null;
    t.facts.githubItems.push(stubGithubItem({ task_id: "CC-1", title: "One", reason: null, pr_url: "https://github.com/pow/cc-app/pull/1", pr_number: 1 }));
    await t.pair();
    const id = await t.open();
    await t.clock.advance(0);
    const github = (await t.page(id)).github;
    expect(github.repo).toBeUndefined();
    expect(github.app).toEqual({ configured: true });
    expect(github.last_delivery_at).toBeUndefined();
    // With no repository, no pull request is the board's: none opens.
    expect(github.needs_you.rows[0]).toEqual({ task_id: "CC-1", title: "One", state: "In Review", at: "2026-12-11T09:00:00.000Z", reason: "refused at close", pr: { number: 1, linked: false } });
  });

  test("more rows than one page says so, as the console's paging would", async () => {
    const t = setup();
    wired(t);
    for (let i = 0; i < 60; i++) t.facts.githubItems.unshift(stubGithubItem({ task_id: `CC-${100 + i}`, title: `Task ${i}` }));
    for (let i = 0; i < 25; i++) t.facts.proofQueue.push(stubQueuedProof({ id: `CC-${200 + i}`, title: `Proof ${i}` }));
    await t.pair();
    const id = await t.open();
    await t.clock.advance(0);
    const github = (await t.page(id)).github;
    expect(github.needs_you.rows).toHaveLength(GITHUB_ROWS.needs_you);
    expect(github.needs_you.more).toBe(true);
    expect(github.proofs.rows).toHaveLength(GITHUB_ROWS.proofs);
    expect(github.proofs.more).toBe(true);
  });

  test("on screen, it is read again once its last read is a minute old; under another page, or with no page.view, never", async () => {
    const t = setup();
    wired(t);
    await t.pair();
    const id = await t.open();
    await t.clock.advance(0);
    const readsOf = () => t.reads().filter((path) => path === "github").length;
    expect(readsOf()).toBe(1);
    // A merge GitHub confirms moves no task the reader reads.
    t.facts.githubItems.unshift(stubGithubItem({ task_id: "CC-32", title: "Audit", at: t.at(1_000), reason: "merged, and the closing gate refused it: CI failed." }));
    let shown = -1;
    for (let second = 0; second <= 130; second += 2) {
      const view = await t.page(id);
      if (shown < 0 && view.github.needs_you.rows[0].task_id === "CC-32") shown = second;
      await t.clock.advance(2_000);
    }
    expect(shown).toBeGreaterThan(0);
    expect(shown).toBeLessThanOrEqual(PAGES.partsEveryMs / 1000 + 2);
    // Two minutes on screen: three reads, each its three GETs.
    expect(readsOf()).toBe(3);
    expect(t.reads()).toHaveLength(9);
    // Nobody reads it: no more reads, however long.
    await t.clock.advance(10 * MINUTE);
    expect(readsOf()).toBe(3);
  });

  test("a board that predates the GitHub page, or the proof queue, refuses the page, and an answer of another shape says so", async () => {
    for (const [path, message] of [
      ["github", "pow/cc-app has no github to read."],
      ["proofs", "pow/cc-app has no proofs to read."],
    ] as const) {
      const t = setup();
      wired(t);
      t.stub.next(`${PREFIX}${path}`, { status: 404, body: { error: "not found" } });
      await t.pair();
      const id = await t.open();
      await t.clock.advance(0);
      const view = await t.page(id);
      expect({ state: view.state, message: view.message }).toEqual({ state: "refused", message });
    }
    const t = setup();
    t.stub.next(`${PREFIX}github/items`, { body: { rows: [] } });
    await t.pair();
    const id = await t.open();
    await t.clock.advance(0);
    const view = await t.page(id);
    expect({ state: view.state, message: view.message }).toEqual({ state: "refused", message: "pow/cc-app answered in a shape this app cannot read." });
  });
});

describe("what may open on github.com", () => {
  test.each([
    ["https://github.com/pow/cc-app/pull/52", true],
    ["https://github.com/POW/CC-App/pull/52", true],
    ["https://github.com/pow/cc-app/pull/53", false],
    ["https://github.com/pow/cc-app/pull/52/files", false],
    ["https://github.com/pow/cc-app/pull/52?x=1", false],
    ["https://github.com/pow/cc-app/pull/52#top", false],
    ["http://github.com/pow/cc-app/pull/52", false],
    ["https://github.com:443/pow/cc-app/pull/52", true],
    ["https://github.com:8443/pow/cc-app/pull/52", false],
    ["https://user@github.com/pow/cc-app/pull/52", false],
    ["https://gist.github.com/pow/cc-app/pull/52", false],
    ["https://github.com.evil.example/pow/cc-app/pull/52", false],
    ["https://github.com/pow/other/pull/52", false],
    ["https://github.com/pow/cc-app/issues/52", false],
    ["javascript:alert(1)", false],
    ["not a url", false],
  ])("%s is pull request 52 of pow/cc-app: %p", (url, expected) => {
    expect(isPullRequestOf(url, "pow/cc-app", 52)).toBe(expected);
  });

  test("a repository the board names that GitHub could not have opens nothing", () => {
    for (const repo of ["pow", "pow/cc-app/x", "-pow/cc-app", "pow/..", "pow/.", "pow/cc app", `${"a".repeat(40)}/x`]) {
      const page = githubPageFrom({
        github: { repo, app: { configured: false }, counts: {} },
        items: { items: [{ status: "needs_you", task_id: "CC-1", title: "t", pr_number: 1, pr_url: `https://github.com/${repo}/pull/1` }] },
        proofs: { items: [] },
      })!;
      expect({ repo, held: page.repo, linked: page.needs_you.rows[0]?.pr?.linked }).toEqual({ repo, held: undefined, linked: false });
    }
  });

  test("the gate's refusal is worded as the console's table words it", () => {
    expect(refusalOf('merged, and the closing gate refused it: quality gate is "tests" and nothing has been attached').label).toBe("evidence missing: tests");
    expect(refusalOf('edits x in "brand", which this task never declared').label).toBe("undeclared zone: brand");
    expect(refusalOf("3 edits have no mutation event.").label).toBe("edits the hook did not see");
    expect(refusalOf("CI failed. See the run.").label).toBe("CI failed.");
    expect(refusalOf(`${"word ".repeat(30)}end.`).label).toHaveLength(80);
    expect(refusalOf("merged, and the closing gate refused it: ").label).toBe("refused at close");
  });
});

describe("size", () => {
  test("the largest GitHub page this core can build, every text at its length in three-byte characters, stays under 512 KiB", () => {
    const wide = (max: number) => "€".repeat(max);
    const at = "2026-12-11T18:00:00.123Z";
    const many = (n: number, make: (i: number) => unknown) => Array.from({ length: n }, (_, i) => make(i));
    const repo = `${"a".repeat(39)}/${"b".repeat(100)}`;
    const github = githubPageFrom({
      github: {
        repo,
        app: { configured: true, installed: true, account: wide(PAGE_TEXT.person + 5) },
        webhook: { last_received_at: at },
        counts: { needs_you: 1000, closed_on_merge: 1000, paused: 1000, waiting_pr: 1000, unverified: 1000 },
      },
      items: {
        items: many(GITHUB_ROWS.needs_you + 5, (i) => ({
          status: "needs_you",
          task_id: wide(45),
          title: wide(PAGE_TEXT.title + 5),
          state: wide(PAGE_TEXT.name + 5),
          at,
          reason: wide(PAGE_TEXT.line * 3),
          pr_number: Number.MAX_SAFE_INTEGER - i,
          pr_url: `https://github.com/${repo}/pull/${Number.MAX_SAFE_INTEGER - i}`,
          pr_verified: true,
        })),
        next: "more",
      },
      proofs: {
        items: many(GITHUB_ROWS.proofs + 5, () => ({
          id: wide(45),
          title: wide(PAGE_TEXT.title + 5),
          quality_gate: wide(PAGE_TEXT.name + 5),
          who: "verifier",
          acceptance_criteria: many(100, () => "x"),
          prs: many(GITHUB_ROWS.proof_prs + 5, (i) => ({
            number: Number.MAX_SAFE_INTEGER - i,
            url: `https://github.com/${repo}/pull/${Number.MAX_SAFE_INTEGER - i}`,
            head_sha: "f".repeat(40),
            merged_at: at,
          })),
          last_proof: { verdict: "unclear", at, by: wide(PAGE_TEXT.person + 5), verifier: wide(PAGE_TEXT.person + 5) },
        })),
        next: "more",
      },
    })!;
    const view = {
      page: "page-999999999999999",
      board: `${"a".repeat(63)}/${"b".repeat(63)}`,
      place: { kind: "github" },
      state: "unreachable",
      updating: true,
      message: wide(500),
      last_ok_at: at,
      github,
    };
    const answer = { id: Number.MAX_SAFE_INTEGER, result: { page: view.page, revision: "0123456789abcdef", view } };
    expect(problems(MESSAGE_TYPES["page.view.result"]!, answer)).toEqual([]);
    const bytes = new TextEncoder().encode(JSON.stringify(answer)).length;
    expect(bytes).toBeLessThan(PAGE_MAX_BYTES);
    // PROTOCOL.md states this figure; it moves only when the caps do.
    expect(bytes).toBe(LARGEST_GITHUB_PAGE_BYTES);
  });
});

/** The largest page.view answer of the GitHub page, in bytes, as PROTOCOL.md states it. */
const LARGEST_GITHUB_PAGE_BYTES = 218_769;
