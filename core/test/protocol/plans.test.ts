// The protocol's plans (CC-39): board.write's plan actions, board.preview and plan.body, as
// the core answers them in process and as a real process on a pipe, and the fixtures that
// say so.

import { afterAll, describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Writes } from "../../src/board/writes.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, WRITE_ACTIONS } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { startStubBoard, stubTask } from "../stub-board.ts";

const CORE_DIR = join(import.meta.dir, "..", "..");
const FIXTURES = join(CORE_DIR, "protocol", "fixtures");
const KEY = "ccm_0123456789abcdef0123456789abcdee";
const BOARD = "pow/cc-app";
const stub = startStubBoard({ [BOARD]: KEY });
afterAll(() => stub.stop());
const PREFIX = "/v1/pow/cc-app/";
let writesMeant = 0;

const json = (path: string) => JSON.parse(readFileSync(join(FIXTURES, path), "utf8"));
const line = (value: unknown) => JSON.stringify(value);
const setBoards = (id: number) => line({ id, method: "boards.set", params: { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] } });
const writes = () => stub.requests.filter((request) => request.method !== "GET");

const MARKDOWN = "# Plans on the Mac\n\nPlans made and run from the Mac.\n\n## From the machine key\n- A new plan from Markdown\n- A change, with its impact first\n\n### Exit\n- A draft made from Markdown reads as the console's\n\n## The person's steps\n- Activate and close\n";

function inProcessCore() {
  const logged: string[] = [];
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms, signal) => sleep(Math.min(ms, 5), signal),
    log: (message) => logged.push(message),
  };
  // A read keeps its own 10 s as a write does, a plan's body and a preview's base: cut to
  // 5 ms, an answer a busy machine gives later is tried again, and can fail as no answer (CC-58).
  const client = new BoardClient({ ...runtime, sleep });
  const registry = new Registry(client, runtime);
  const writes = new Writes({ ...runtime, sleep }, client);
  return { core: new Core(runtime, client, registry, undefined, undefined, undefined, writes), logged };
}

describe("the fixtures", () => {
  test("each plan action has a request in board.write/plan.requests.json, and each decodes and encodes again", () => {
    const requests = json("board.write/plan.requests.json") as { params: { action: string } }[];
    expect([...new Set(requests.map((request) => request.params.action))]).toEqual([...WRITE_ACTIONS].filter((action) => action.startsWith("plan.")));
    for (const request of requests) {
      expect(problems(MESSAGE_TYPES["board.write.request"]!, request)).toEqual([]);
      expect(rebuild(MESSAGE_TYPES["board.write.request"]!, request)).toEqual(request);
    }
  });

  test("each answer in board.write/plan.results.json and board.preview/ decodes and encodes again", () => {
    for (const answer of json("board.write/plan.results.json")) {
      expect(problems(MESSAGE_TYPES["board.write.result"]!, answer)).toEqual([]);
      expect(rebuild(MESSAGE_TYPES["board.write.result"]!, answer)).toEqual(answer);
    }
    for (const file of readdirSync(join(FIXTURES, "board.preview"))) {
      const answer = json(`board.preview/${file}`);
      expect(problems(MESSAGE_TYPES["board.preview.result"]!, answer)).toEqual([]);
      expect(rebuild(MESSAGE_TYPES["board.preview.result"]!, answer)).toEqual(answer);
    }
  });

  test("a field the protocol does not know fails, in a plan's body and in a preview's rows", () => {
    const change = json("board.preview.request.json");
    change.params.fields.body.phases[0].items[0].extra = 1;
    expect(problems(MESSAGE_TYPES["board.preview.request"]!, change).some((p) => p.endsWith("extra is not a field this protocol knows"))).toBe(true);
    const preview = json("board.preview/impact.result.json");
    preview.result.impact.rows[0].extra = 1;
    expect(problems(MESSAGE_TYPES["board.preview.result"]!, preview).length).toBeGreaterThan(0);
    // A method or a path is never a write's field.
    const write = json("board.write/plan.requests.json")[0];
    write.params.fields.path = "mcp";
    expect(problems(MESSAGE_TYPES["board.write.request"]!, write).length).toBeGreaterThan(0);
  });
});

describe("the core's answers", () => {
  test("a draft from Markdown, its body whole, a change previewed and sent, a proposal, a link: each once", async () => {
    const { core, logged } = inProcessCore();
    await core.handle(setBoards(1));
    const from = writes().length;
    writesMeant += 5;
    expect(await core.handle(line({ id: 2, method: "board.write", params: { board: BOARD, action: "plan.create", fields: { markdown: MARKDOWN } }, timeout_ms: 20_000 }))).toEqual({
      id: 2,
      result: { board: BOARD, action: "plan.create", status: "done", recorded_by: "owner@example.com", plan: "P-1", rev: 1 },
    });

    const body = (await core.handle(line({ id: 3, method: "plan.body", params: { board: BOARD, plan: "P-1" } }))) as { result: Record<string, any> };
    expect(problems(MESSAGE_TYPES["plan.body.result"]!, body)).toEqual([]);
    expect(body.result).toMatchObject({ board: BOARD, plan: "P-1", status: "content", rev: 1, state: "draft", title: "Plans on the Mac" });
    const changed = structuredClone(body.result.body);
    changed.phases[0].items[1].text = "A change, with what it does shown before it is sent";
    const fields = { plan: "P-1", base_rev: 1, title: "Plans on the Mac", body: changed };

    const preview = (await core.handle(line({ id: 4, method: "board.preview", params: { board: BOARD, action: "plan.change", fields } }))) as { result: unknown };
    expect(problems(MESSAGE_TYPES["board.preview.result"]!, preview)).toEqual([]);
    expect(preview.result).toEqual({
      board: BOARD,
      action: "plan.change",
      status: "preview",
      rev: 1,
      changes: { rows: [{ what: "item_changed", key: "2", phase: "From the machine key", before: "A change, with its impact first", after: "A change, with what it does shown before it is sent" }], left_out: 0 },
      impact: { rows: [], left_out: 0 },
    });
    expect(await core.handle(line({ id: 5, method: "board.write", params: { board: BOARD, action: "plan.change", fields: { ...fields, note: "Said plainly." } } }))).toEqual({
      id: 5,
      result: { board: BOARD, action: "plan.change", status: "done", plan: "P-1", rev: 2 },
    });
    expect(await core.handle(line({ id: 6, method: "board.write", params: { board: BOARD, action: "plan.propose", fields: { plan: "P-1", text: "Link from the task's page too." } } }))).toEqual({
      id: 6,
      result: { board: BOARD, action: "plan.propose", status: "done", recorded_by: "owner@example.com", proposal: 1 },
    });
    stub.facts().tasks.push(stubTask(BOARD, { id: "CC-39", title: "Plans on the Mac", state: "In Progress" }));
    expect(await core.handle(line({ id: 7, method: "board.write", params: { board: BOARD, action: "plan.link", fields: { task: "CC-39", plan: "P-1", item: "1" } } }))).toEqual({
      id: 7,
      result: { board: BOARD, action: "plan.link", status: "done", task: "CC-39" },
    });
    expect(writes().slice(from).map((request) => [request.method, request.path.slice(PREFIX.length)])).toEqual([
      ["POST", "plans"],
      ["PUT", "plans/P-1"],
      ["PUT", "plans/P-1"],
      ["POST", "plans/P-1/proposals"],
      ["PUT", "tasks/CC-39/plan"],
    ]);
    expect(logged.filter((entry) => /^(write|preview|plan body) /.test(entry)).map((entry) => entry.replace(/\d+ ms$/, "ms"))).toEqual([
      "write pow/cc-app: plan.create, done, ms",
      "plan body pow/cc-app: content, ms",
      "preview pow/cc-app: plan.change, preview, ms",
      "write pow/cc-app: plan.change, done, ms",
      "write pow/cc-app: plan.propose, done, ms",
      "write pow/cc-app: plan.link, done, ms",
    ]);
    expect(logged.join("\n")).not.toContain(KEY);
    expect(logged.join("\n")).not.toContain("Plans on the Mac");
    core.abortAll();
  });

  test("a person's step is not sent without a person's session, and fields past the table are invalid_params", async () => {
    const { core } = inProcessCore();
    await core.handle(setBoards(1));
    const from = stub.requests.length;
    const host = new URL(stub.base).host;
    expect(await core.handle(line({ id: 2, method: "board.write", params: { board: BOARD, action: "plan.activate", fields: { plan: "P-1", base_rev: 2 } } }))).toEqual({
      id: 2,
      result: { board: BOARD, action: "plan.activate", status: "failed", sent: false, message: `This Mac is not signed in at ${host}, so nothing was sent.` },
    });
    const body = { stage_gate: "advise", not_yet: [], phases: [{ key: "f1", title: "One", exit: [], not_yet: [], items: [{ key: "1", text: "An item" }] }] };
    expect(
      await core.handle(line({ id: 3, method: "board.preview", params: { board: BOARD, action: "plan.change.person", fields: { plan: "P-1", base_rev: 2, title: "Plans", body } } })),
    ).toEqual({
      id: 3,
      result: { board: BOARD, action: "plan.change.person", status: "failed", sent: false, message: `This Mac is not signed in at ${host}, so nothing was sent.` },
    });
    for (const [id, method, params] of [
      [4, "board.write", { board: BOARD, action: "plan.change", fields: { plan: "P-1", base_rev: 2, title: "   ", body } }],
      [5, "board.write", { board: BOARD, action: "plan.change.person", fields: { plan: "P-1", base_rev: 2, title: "Plans", body, decisions: [{ task: "CC-7", do: "move" }] } }],
      [6, "board.write", { board: BOARD, action: "plan.create", fields: { markdown: "# A", method: "DELETE" } }],
      [7, "board.preview", { board: BOARD, action: "plan.create", fields: { markdown: "# A" } }],
      [8, "board.preview", { board: BOARD, action: "plan.change", fields: { plan: "P-1", base_rev: 2, title: "Plans", body, note: "Why" } }],
      [9, "plan.body", { board: BOARD, plan: "P-1/../../mcp" }],
    ] as const) {
      expect(await core.handle(line({ id, method, params }))).toMatchObject({ id, error: { code: "invalid_params" } });
    }
    expect(await core.handle(line({ id: 10, method: "plan.body", params: { board: "pow/other", plan: "P-1" } }))).toMatchObject({ error: { code: "unknown_board" } });
    expect(stub.requests.length).toBe(from);
  });

  test("plan.body: a plan the board has not is not_found, and one with a key-shaped text is refused", async () => {
    const { core } = inProcessCore();
    await core.handle(setBoards(1));
    expect(await core.handle(line({ id: 2, method: "plan.body", params: { board: BOARD, plan: "P-404" } }))).toEqual({
      id: 2,
      result: { board: BOARD, plan: "P-404", status: "not_found", message: "pow/cc-app has no plan P-404." },
    });
    stub.next(`${PREFIX}plans/P-1`, {
      body: { plan: { id: "P-1", title: "Plans", state: "draft", rev: 2, stage_gate: "advise", not_yet: [], phases: [{ key: "f1", title: "One", exit: [], not_yet: [], items: [{ key: "1", text: "ccm_0123456789abcdef0123456789abcdef" }] }] }, revisions: [] },
    }, undefined, "GET");
    expect(await core.handle(line({ id: 3, method: "plan.body", params: { board: BOARD, plan: "P-1" } }))).toEqual({
      id: 3,
      result: { board: BOARD, plan: "P-1", status: "refused", message: "P-1 holds text this app cannot change as it is. Change it in the console." },
    });
  });
});

// The real core, as the app runs it: the compiled executable when CC_CORE_BIN names one, or the source with bun.
const COMPILED = process.env.CC_CORE_BIN;
const CORE_COMMAND = COMPILED ? [COMPILED] : [process.execPath, "run", join(CORE_DIR, "src/main.ts")];

describe(COMPILED ? `the compiled core (${COMPILED})` : "the core run from source", () => {
  test("a draft from Markdown, once, and its body read whole", async () => {
    const from = writes().length;
    writesMeant++;
    const proc = Bun.spawn(CORE_COMMAND, { cwd: CORE_DIR, stdin: "pipe", stdout: "pipe", stderr: "pipe", env: { PATH: process.env.PATH ?? "/usr/bin:/bin" } });
    let stdout = "";
    const decoder = new TextDecoder();
    const read = (async () => {
      for await (const chunk of proc.stdout) stdout += decoder.decode(chunk, { stream: true });
    })();
    const stderr = new Response(proc.stderr).text();
    proc.stdin.write(`${setBoards(1)}\n${line({ id: 2, method: "board.write", params: { board: BOARD, action: "plan.create", fields: { markdown: MARKDOWN, title: "From the pipe" } }, timeout_ms: 20_000 })}\n`);
    await proc.stdin.flush();
    const deadline = performance.now() + 20_000;
    while (!stdout.includes('"id":2')) {
      if (performance.now() > deadline) throw new Error(stdout);
      await Bun.sleep(10);
    }
    const created = stdout.trim().split("\n").map((l) => JSON.parse(l)).find((a) => a.id === 2);
    expect(created).toMatchObject({ id: 2, result: { action: "plan.create", status: "done", rev: 1 } });
    const plan = created.result.plan as string;
    proc.stdin.write(`${line({ id: 3, method: "plan.body", params: { board: BOARD, plan } })}\n`);
    await proc.stdin.flush();
    while (!stdout.includes('"id":3')) {
      if (performance.now() > deadline) throw new Error(stdout);
      await Bun.sleep(10);
    }
    await proc.stdin.end();
    await read;
    await proc.exited;
    const answer = stdout.trim().split("\n").map((l) => JSON.parse(l)).find((a) => a.id === 3);
    expect(answer).toMatchObject({ id: 3, result: { plan, status: "content", state: "draft", title: "From the pipe" } });
    expect(writes().slice(from)).toHaveLength(1);
    const err = await stderr;
    expect(err).toMatch(/write pow\/cc-app: plan\.create, done, \d+ ms/);
    for (const output of [stdout, err]) expect(output).not.toContain(KEY);
  }, 30_000);
});

describe("after every test above", () => {
  test("the core sent the board only the plan writes meant, each once, and nothing to /v1/mcp", () => {
    // A preview is a PUT on the wire too, and counted as one.
    expect(writes()).toHaveLength(writesMeant);
    for (const request of stub.requests) expect(request.path === "/v1/mcp" || request.path.startsWith("/v1/mcp/")).toBe(false);
  });
});
