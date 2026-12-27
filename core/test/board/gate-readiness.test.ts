// gate.readiness (CC-85): how near a task is to the gate with the answers a person is typing in
// its scope form, through the core on a clock the tests move. It answers from what the core
// already holds, by the board's own rules (readiness.test.ts holds those to the board's cases),
// sends no request to the board however often it is asked, and logs nothing of the answers.

import { afterEach, describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Reader } from "../../src/board/reader.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, SPEC_WHOLE_TEXT } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import { type StubBoard, startStubBoard, stubTask, stubZone } from "../stub-board.ts";
import { TestClock, testRuntime } from "../test-clock.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_0123456789abcdef0123456789abcdef";
const NOW = Date.parse("2026-12-27T12:00:00.000Z");

const stubs: StubBoard[] = [];
afterEach(() => {
  for (const stub of stubs.splice(0)) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A core on a test clock, with one board paired on a stub board in this process. */
function setup() {
  const stub = startStubBoard({ [BOARD]: KEY });
  stubs.push(stub);
  const clock = new TestClock(NOW);
  const { runtime, sent, logged } = testRuntime(clock, stub);
  const client = new BoardClient(runtime);
  const registry = new Registry(client, runtime);
  const core = new Core(runtime, client, registry, new Reader(runtime, client, registry));
  let next = 0;
  const call = async (method: string, params?: unknown): Promise<Answer> => {
    const answer = await core.handle(JSON.stringify({ id: ++next, method, params }));
    if (answer === null) throw new Error(`${method} went unanswered`);
    return answer as Answer;
  };
  const pair = () => call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] });
  const facts = stub.facts(BOARD);
  facts.zones.push(
    stubZone({ zone_id: "keys", name: "Keys and sessions", risk: "high", owner: "owner@example.com" }),
    stubZone({ zone_id: "docs", name: "Docs", risk: "low", owner: "owner@example.com" }),
  );
  facts.tasks.push(stubTask(BOARD, { id: "CC-7", title: "The scope form, live", state: "Todo" }));
  return { stub, clock, sent, logged, call, pair };
}

/** The scope form's answers as a person has typed them so far. */
const typed = (answers: Record<string, unknown> = {}) => ({
  goal: "",
  non_goals: "",
  acceptance_criteria: [],
  affected_zones: [],
  quality_gate: "none",
  ...answers,
});

describe("gate.readiness through the core", () => {
  test("answers as the person types, from what the reader holds, sends no request, and logs nothing of the answers", async () => {
    const t = setup();
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    const requests = t.sent.length;
    expect(t.sent.some((request) => request.path.endsWith("/zones"))).toBe(true);

    // Nothing typed yet: the spec as intake leaves it, 2 of 5.
    const empty = await t.call("gate.readiness", { board: BOARD, task: "CC-7", answers: typed() });
    expect(problems(MESSAGE_TYPES["gate.readiness.result"]!, empty)).toEqual([]);
    expect(empty.result).toEqual({
      board: BOARD,
      task: "CC-7",
      readiness: {
        score: 2,
        spec: [
          { field: "goal", message: "Say what this should do. One sentence is enough." },
          {
            field: "non_goals",
            message:
              "Say what this must NOT do. This is the field that prevents most accidents — name the tempting adjacent change that is out of scope.",
          },
          { field: "acceptance_criteria", message: "Say how anyone would know this worked. It becomes the checklist at review." },
        ],
        ready: false,
      },
    });

    // Each keystroke asks again, and each answer is the copy's for what is typed.
    const steps = [
      typed({ goal: "Show the quokka's readiness" }),
      typed({ goal: "Show the quokka's readiness", non_goals: "No quokka is sent to the board" }),
      typed({ goal: "Show the quokka's readiness", non_goals: "No quokka is sent to the board", acceptance_criteria: ["It shows"] }),
    ];
    const scores: number[] = [];
    for (const answers of steps) scores.push((await t.call("gate.readiness", { board: BOARD, task: "CC-7", answers })).result.readiness.score);
    expect(scores).toEqual([3, 4, 5]);

    // Complete, writing a low-risk zone: nothing the copy asks is missing.
    const done = typed({ ...steps[2], affected_zones: [{ id: "docs", mode: "write" }] });
    expect((await t.call("gate.readiness", { board: BOARD, task: "CC-7", answers: done })).result.readiness).toEqual({
      score: 5,
      spec: [],
      zones: [],
      ready: true,
    });

    // A zone off the map is the gate's refusal, in its words.
    const ghost = typed({ ...steps[2], affected_zones: [{ id: "ghost", mode: "read" }] });
    expect((await t.call("gate.readiness", { board: BOARD, task: "CC-7", answers: ghost })).result.readiness.zones).toEqual([
      {
        zone: "ghost",
        why: "zone",
        message: '"ghost" is not a zone in this repository. Run `cycle sync` if the zone map changed.',
      },
    ]);

    await t.clock.settle();
    // No request to the board, however often the person typed.
    expect(t.sent.length).toBe(requests);
    expect(t.logged.some((line) => /quokka/i.test(line))).toBe(false);
  });

  test("an answer left out is as the board holds it, as the reader last read the task", async () => {
    const t = setup();
    const facts = t.stub.facts(BOARD);
    // As intake leaves a task: no list of zones at all, which the gate refuses until it declares some, or none.
    facts.tasks.push(
      stubTask(BOARD, { id: "CC-8", title: "Fresh from intake", state: "Triage", affected_zones: null as never }),
      stubTask(BOARD, {
        id: "CC-9",
        title: "Writes the keys",
        state: "Todo",
        goal: "Keep the keys.",
        non_goals: "No new key.",
        acceptance_criteria: ["It keeps them."],
        affected_zones: [{ id: "keys", mode: "write" }],
      }),
    );
    await t.pair();
    await t.call("reader.visible", { visible: true });
    await t.clock.advance(0);
    await t.clock.settle();
    const requests = t.sent.length;
    const ask = async (task: string, answers: Record<string, unknown>) =>
      (await t.call("gate.readiness", { board: BOARD, task, answers })).result.readiness;
    const texts = { goal: "A goal.", non_goals: "A non-goal.", acceptance_criteria: ["It works."], quality_gate: "none" };

    // The form leaves the zones as read: the board holds no list, and the gate says so.
    expect(await ask("CC-8", texts)).toEqual({
      score: 5,
      spec: [{ field: "affected_zones", message: "Declare which risky areas this touches, or declare none." }],
      ready: false,
    });
    // Declaring none is an answer.
    expect(await ask("CC-8", { ...texts, affected_zones: [] })).toEqual({ score: 5, spec: [], zones: [], ready: true });

    // CC-9's zones as the board holds them: a high-risk zone for writing, whose approval the core has not read.
    expect(await ask("CC-9", texts)).toEqual({ score: 5, spec: [], zones: [], unread: "requests", ready: false });
    // Every answer left out: the task as the board holds it.
    expect(await ask("CC-9", {})).toEqual({ score: 5, spec: [], zones: [], unread: "requests", ready: false });
    expect(await ask("CC-8", {})).toEqual(await ask("CC-8", { goal: "", non_goals: "", acceptance_criteria: [], quality_gate: "none" }));

    // A task the reader holds nothing of: what is left out is not listed, nor counted for it, and it is never ready.
    expect(await ask("CC-404", texts)).toEqual({ score: 5, spec: [], unread: "task", ready: false });
    const { goal: _goal, ...noGoal } = texts;
    expect(await ask("CC-404", { ...noGoal, non_goals: "" })).toEqual({
      score: 3,
      spec: [
        {
          field: "non_goals",
          message:
            "Say what this must NOT do. This is the field that prevents most accidents — name the tempting adjacent change that is out of scope.",
        },
      ],
      unread: "task",
      ready: false,
    });
    await t.clock.settle();
    expect(t.sent.length).toBe(requests);
  });

  test("before the zone map is read, a complete spec says the zones are unread, and is not ready", async () => {
    const t = setup();
    await t.pair();
    await t.clock.settle();
    const requests = t.sent.length;
    const answers = typed({ goal: "A goal.", non_goals: "A non-goal.", acceptance_criteria: ["It works."] });
    const answer = await t.call("gate.readiness", { board: BOARD, task: "CC-7", answers });
    expect(answer.result.readiness).toEqual({ score: 5, spec: [], unread: "zones", ready: false });
    await t.clock.settle();
    expect(t.sent.length).toBe(requests);
  });

  test("a board the core holds no key for is unknown_board, and answers that break the protocol are invalid_params", async () => {
    const t = setup();
    await t.pair();
    await t.clock.settle();
    const requests = t.sent.length;
    const unknown = await t.call("gate.readiness", { board: "pow/other", task: "CC-7", answers: typed() });
    expect(unknown.error).toEqual({ code: "unknown_board", message: "This core holds no key for pow/other." });
    for (const answers of [
      typed({ acceptance_criteria: ["  "] }),
      typed({ extra: 1 }),
      typed({ affected_zones: [{ id: "keys", mode: "admin" }] }),
      typed({ goal: "x".repeat(SPEC_WHOLE_TEXT.long + 1) }),
    ]) {
      const refused = await t.call("gate.readiness", { board: BOARD, task: "CC-7", answers });
      expect(refused.error?.code).toBe("invalid_params");
    }
    // What the scope form can send, it can preview: a goal as long as task.scope sends one.
    const long = await t.call("gate.readiness", { board: BOARD, task: "CC-7", answers: typed({ goal: "x".repeat(SPEC_WHOLE_TEXT.long) }) });
    expect(long.result.readiness.score).toBe(3);
    await t.clock.settle();
    expect(t.sent.length).toBe(requests);
  });

  test("every example in core/protocol/fixtures/gate.readiness/ is one the protocol takes whole", () => {
    const dir = join(import.meta.dir, "../../protocol/fixtures/gate.readiness");
    const files = readdirSync(dir).sort();
    expect(files).toEqual([
      "declare.result.json",
      "file.result.json",
      "left-out.request.json",
      "ready.result.json",
      "spec.result.json",
      "task.result.json",
      "unread.result.json",
      "zones.result.json",
    ]);
    for (const file of files) {
      const type = MESSAGE_TYPES[file.endsWith(".request.json") ? "gate.readiness.request" : "gate.readiness.result"]!;
      const value = JSON.parse(readFileSync(join(dir, file), "utf8"));
      expect(problems(type, value)).toEqual([]);
      expect(rebuild(type, value)).toEqual(value);
    }
  });
});
