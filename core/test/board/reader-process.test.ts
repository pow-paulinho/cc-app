// The reader in the real core, as the app runs it: the compiled executable when
// CC_CORE_BIN names one, or the source with bun. It reads the stub board over the
// loopback with HOME, TMPDIR and its working directory new and empty, and leaves all
// three empty: nothing it reads is written to disk, and none of it reaches stderr. The
// app's pages (CC-21) the same: a task, with what the board saw of it (CC-51), the access
// requests, the zones and a plan.
// And find (CC-24), which answers from what it read and logs no query.

import { afterAll, expect, test } from "bun:test";
import { mkdtempSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  startStubBoard,
  stubEvent,
  stubGrant,
  stubNote,
  stubPacket,
  stubPlan,
  stubPr,
  stubRequest,
  stubTask,
  stubZone,
} from "../stub-board.ts";

const CORE_DIR = join(import.meta.dir, "..", "..");
const COMPILED = process.env.CC_CORE_BIN;
const CORE_COMMAND = COMPILED ? [COMPILED] : [process.execPath, "run", join(CORE_DIR, "src/main.ts")];
const BOARD = "pow/cc-app";
const KEY = "ccm_process0123456789abcdef";

const stub = startStubBoard({ [BOARD]: KEY });
const dirs = ["home", "tmp", "work"].map((name) => mkdtempSync(join(tmpdir(), `cc-reader-${name}-`)));
afterAll(() => {
  stub.stop();
  for (const dir of dirs) rmSync(dir, { recursive: true, force: true });
});

/** Strings planted in what the board holds, which must never reach stderr. */
const MARKERS = {
  title: "MARKER-TITLE-5c1e9a",
  nonGoals: "MARKER-NONGOALS-80d2f7",
  reason: "MARKER-REASON-3b6a41",
  alternative: "MARKER-ALTERNATIVE-e94c05",
  zone: "MARKER-ZONE-71f3d8",
  plan: "MARKER-PLAN-2a9b6c",
  goal: "MARKER-GOAL-6d0e2b",
  criterion: "MARKER-CRITERION-9f4a17",
  note: "MARKER-NOTE-c27b58",
  file: "MARKER-FILE-41e8d0",
  event: "MARKER-EVENT-b5c3f9",
  pr: "MARKER-PR-0a7d62",
  phase: "MARKER-PHASE-e81c4a",
  // What the board saw (CC-51).
  claim: "MARKER-CLAIM-4d9e16",
  amended: "MARKER-AMENDED-c05b73",
  baseSha: "MARKER-BASESHA-91fa2e",
  /** What find is asked: in no title, and never in its log line. */
  query: "MARKER-QUERY-7e3d50",
};

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

test(
  `${COMPILED ? "the compiled core" : "the core run from source"} reads, refreshes and stops, and writes nothing it read`,
  async () => {
    const facts = stub.facts();
    const now = Date.now();
    const at = (offset: number) => new Date(now + offset).toISOString();
    for (let i = 1; i <= 12; i++) {
      facts.tasks.push(
        stubTask(BOARD, {
          id: `CC-${i}`,
          title: `${MARKERS.title} ${i}`,
          non_goals: `${MARKERS.nonGoals} ${i}`,
          state: ["In Progress", "In Review", "Todo", "Done"][i % 4]!,
          created_at: at(-i * 60_000),
          updated_at: at(-i * 1_000),
        }),
      );
      facts.grants.set(`CC-${i}`, stubGrant(BOARD, { task_id: `CC-${i}`, expires: at(3_600_000) }));
    }
    facts.requests.push(
      stubRequest({ id: "REQ-1", task_id: "CC-1", zone_id: "core", reason: MARKERS.reason, alternative: MARKERS.alternative }),
    );
    facts.zones.push(stubZone({ zone_id: "core", name: MARKERS.zone }));
    facts.plans.push(stubPlan({ id: "P-1", title: MARKERS.plan }));
    // What a task's page reads of CC-1, and the plan's page of P-1.
    Object.assign(facts.tasks[0]!, { goal: MARKERS.goal, acceptance_criteria: [MARKERS.criterion] });
    facts.notes.push(
      stubNote({
        task_id: "CC-1",
        body: `## Done\n- ${MARKERS.note}`,
        summary: { done: [MARKERS.note], extra: [], different: [], verification: [] },
        criteria: { 0: MARKERS.note },
      }),
    );
    facts.files.push({ task_id: "CC-1", path: `core/${MARKERS.file}.ts`, status: "added", source: "diff", recorded_at: at(0) });
    facts.events.push(stubEvent({ task_id: "CC-1", t: at(-5_000), type: "transition", reason: `Todo → In Progress — ${MARKERS.event}` }));
    facts.prs.push(stubPr({ task_id: "CC-1", number: 7, title: MARKERS.pr }));
    // CC-51: its meta and what the board saw, which ride in the dossier the page reads.
    facts.metas.push({ task_id: "CC-1", base_sha: MARKERS.baseSha, record_state: "Done", record_owner: null, record_seen_at: null });
    facts.packets.set(
      "CC-1",
      stubPacket({
        ask: { orphan_claims: [{ n: 2, claim: MARKERS.claim }], amended: [{ t: at(-9_000), actor: "owner@example.com", reason: MARKERS.amended }] },
        files: {
          rows: [{ path: `core/${MARKERS.file}.ts`, status: "A", zone: "core", declared: null, events: [{ t: at(-6_000), tool: "Write" }], on_board: true }],
        },
        labels: { files: [{ path: `core/${MARKERS.file}.ts`, label: "observed" }] },
        counts: { unwitnessed: 0, unwatched: 3 },
      }),
    );
    facts.planViews.set("P-1", {
      id: "P-1",
      title: MARKERS.plan,
      state: "active",
      counts: {},
      phases: [{ key: "one", heading: MARKERS.phase, items: [{ key: "a", text: MARKERS.phase, state: "open", tasks: [] }], complete: false }],
      unplanned: [],
    });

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
        // bun running the source keeps a cache of what it transpiled under HOME; the
        // compiled core has nothing to transpile.
        ...(COMPILED ? {} : { BUN_RUNTIME_TRANSPILER_CACHE_PATH: "0" }),
      },
    });
    const stderr = new Response(proc.stderr).text();

    // Every line the core writes answers a request this test sent.
    const waiting = new Map<number, (answer: Answer) => void>();
    const stray: string[] = [];
    const reading = (async () => {
      const decoder = new TextDecoder();
      let buffer = "";
      for await (const chunk of proc.stdout) {
        buffer += decoder.decode(chunk, { stream: true });
        for (let end = buffer.indexOf("\n"); end !== -1; end = buffer.indexOf("\n")) {
          const line = buffer.slice(0, end);
          buffer = buffer.slice(end + 1);
          const answer = JSON.parse(line) as Answer;
          const resolve = waiting.get(answer.id);
          waiting.delete(answer.id);
          if (resolve) resolve(answer);
          else stray.push(line);
        }
      }
      if (buffer !== "") stray.push(buffer);
    })();
    let next = 0;
    const call = (method: string, params?: unknown) =>
      new Promise<Answer>((resolve) => {
        const id = ++next;
        waiting.set(id, resolve);
        proc.stdin.write(`${JSON.stringify({ id, method, params })}\n`);
        void proc.stdin.flush();
      });
    /** Asks for the view every 100 ms until `done` holds, for at most `ms`. */
    // 20 s a step: alone a step takes well under a second, and a machine busy with builds
    // stretches it to a few. A page left waiting for the budget's room waits up to a minute,
    // which no deadline here covers: the order the pages open in below keeps them all within it.
    const until = async (done: (view: any) => boolean, ms = 20_000) => {
      const deadline = performance.now() + ms;
      for (;;) {
        const answer = await call("board.view", { board: BOARD });
        if (done(answer.result.view)) return answer.result.view;
        if (performance.now() > deadline) throw new Error(`the view never got there: ${JSON.stringify(answer)}`);
        await Bun.sleep(100);
      }
    };

    expect(await call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] })).toMatchObject({
      result: { boards: [{ board: BOARD }] },
    });
    expect(await call("hello", { protocol: 1 })).toMatchObject({ result: { name: "cc-core" } });
    const opened = performance.now();
    expect(await call("reader.visible", { visible: true })).toMatchObject({ result: { visible: true } });

    // A full read, and the grants of the tasks In Progress after it.
    const first = await until(
      (view) => view.status === "ok" && view.in_progress?.rows.every((row: any) => row.grant.state === "granted"),
    );
    expect(first.in_progress.rows[0].title).toContain(MARKERS.title);
    expect(first.requests.rows[0]).toMatchObject({ reason: MARKERS.reason, zone_name: MARKERS.zone });
    expect(first.requests.rows[0].task_non_goals).toContain(MARKERS.nonGoals);
    expect(first.plans.rows[0].title).toBe(MARKERS.plan);
    expect((await call("board.refresh", { board: BOARD })).result.outcome).toBe("too_soon");

    // Find, in what the first read holds: no request goes for it.
    const sentBefore = stub.requests.length;
    const found = await call("find", { query: `${MARKERS.title} 1`, limit: 5 });
    expect(found.result.matches.map((match: any) => match.id)).toEqual(["CC-1", "CC-10", "CC-11", "CC-12"]);
    expect(found.result).toMatchObject({ left_out: 0, paired: [BOARD], unread: [], stale: [] });
    expect((await call("find", { query: MARKERS.query })).result).toEqual({ matches: [], left_out: 0, paired: [BOARD], unread: [], stale: [] });
    expect((await call("find", { query: MARKERS.zone.toLowerCase() })).result.matches).toEqual([
      { board: BOARD, kind: "zone", id: "core", title: MARKERS.zone },
    ]);
    expect(stub.requests.length).toBe(sentBefore);

    // Pages: each reads what it shows, and holds it in memory only. The first read and its
    // grants took 7 requests; the pages' 8, the zone map's two among them (CC-34), fit under
    // the pages' 15. The plans' list, which the board's view holds too, is left out for it.
    // The task's page opens last. Once it has read, it asks for its related tasks (CC-35) and
    // its mentions (CC-42) in that room too, but only while no page is owed a read: opened
    // first, they could go in a gap between two of the opens below, and the last page then
    // waits for room until the first read's requests are a minute old (CC-58).
    const pages: Record<string, string> = {};
    for (const place of [
      { kind: "requests" },
      { kind: "zones" },
      { kind: "plan", id: "P-1" },
      { kind: "task", id: "CC-1" },
    ]) {
      const answer = await call("page.open", { board: BOARD, place });
      expect(answer.result.page).toMatch(/^page-\d+$/);
      pages[place.kind] = answer.result.page;
    }
    const page = async (kind: string, ms = 20_000) => {
      const deadline = performance.now() + ms;
      for (;;) {
        const answer = await call("page.view", { page: pages[kind] });
        if (answer.result?.view?.state === "content") return answer.result.view;
        if (performance.now() > deadline) throw new Error(`the ${kind} page never showed: ${JSON.stringify(answer)}`);
        await Bun.sleep(100);
      }
    };
    const task = await page("task");
    expect(task.task).toMatchObject({ goal: MARKERS.goal, criteria: { rows: [{ text: MARKERS.criterion, evidence: MARKERS.note }] } });
    expect(task.task.files.rows[0].path).toContain(MARKERS.file);
    expect(task.task.history.rows[0].note).toBe(MARKERS.event);
    expect(task.task.prs.rows[0].title).toBe(MARKERS.pr);
    expect(task.task).toMatchObject({ base_sha: MARKERS.baseSha, record_state: "Done" });
    expect(task.task.packet).toEqual({
      watched: true,
      zones_judged: true,
      files: { rows: [{ path: `core/${MARKERS.file}.ts`, status: "A", zone: "core", label: "observed", events: 1 }], left_out: 0 },
      asserted: 0,
      unwitnessed: 0,
      unwatched: 3,
      orphan_claims: { rows: [{ n: 2, claim: MARKERS.claim }], left_out: 0 },
      amended: { rows: [{ at: at(-9_000), by: "owner@example.com", reason: MARKERS.amended }], left_out: 0 },
      decisions: { rows: [], left_out: 0 },
    });
    expect((await page("requests")).requests.rows[0]).toMatchObject({ reason: MARKERS.reason, alternative: MARKERS.alternative });
    expect((await page("zones")).zones.rows[0].name).toBe(MARKERS.zone);
    expect((await page("plan")).plan.phases.rows[0].heading).toBe(MARKERS.phase);
    expect(await call("page.close", { page: pages.zones })).toMatchObject({ result: { closed: true } });

    // A refresh, once 20 seconds have passed since the first read started.
    await Bun.sleep(Math.max(0, 20_500 - (performance.now() - opened)));
    expect((await call("board.refresh", { board: BOARD })).result).toEqual({ board: BOARD, outcome: "reading" });
    await until((view) => view.status === "ok" && view.last_ok_at !== first.last_ok_at);

    // A stop: the window closes, which closes every page, then the app goes.
    expect(await call("reader.visible", { visible: false })).toMatchObject({ result: { visible: false } });
    expect(await call("page.view", { page: pages.task })).toMatchObject({ error: { code: "unknown_page" } });
    await proc.stdin.end();
    await reading;
    expect(await proc.exited).toBe(0);

    expect(stray).toEqual([]);
    expect(waiting.size).toBe(0);
    for (const dir of dirs) expect(readdirSync(dir)).toEqual([]);
    const log = await stderr;
    expect(log.match(/^cc-core: read pow\/cc-app: 12 tasks, \d+ bytes, \d+ ms$/gm)).toHaveLength(2);
    expect(log.match(/^cc-core: page pow\/cc-app (task: ok, 4 of 4|requests: ok, 1 of 1|zones: ok, 2 of 2|plan: ok, 1 of 1) reads, \d+ ms$/gm)).toHaveLength(4);
    expect(log.match(/^cc-core: find: \d+ of \d+ matches, 1 of 1 boards searched, 0 stale, \d+\.\d ms$/gm)).toHaveLength(3);
    for (const marker of Object.values(MARKERS)) expect(log).not.toContain(marker);
    expect(log).not.toContain(KEY);
    for (const request of stub.requests) expect(request.method).toBe("GET");
  },
  120_000,
);
