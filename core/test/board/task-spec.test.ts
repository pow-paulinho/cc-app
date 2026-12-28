// A task's spec whole (CC-74): every field as the board holds it, or left out and named in the
// cut when the app could not give it back as it is, and the whole within the line's budget.

import { describe, expect, test } from "bun:test";
import { taskSpecOf } from "../../src/board/task-spec.ts";
import { SPEC_WHOLE_FIELDS, TASK_SPEC_MAX_BYTES } from "../../src/protocol/messages.ts";

const held = (task: Record<string, unknown>) => ({ task: { id: "CC-2", title: "The core", state: "In Progress", ...task } });

describe("taskSpecOf", () => {
  test("answers every field whole, a text the board holds as null empty, and a mode or priority it does not know as the default", () => {
    expect(
      taskSpecOf(
        held({
          goal: "A core.\n\nThat reads the board.",
          non_goals: null,
          acceptance_criteria: ["It reads the board."],
          affected_zones: [{ id: "core", mode: "write" }],
          quality_gate: null,
          mode: "experiment",
          topics: ["backend"],
          priority: "now",
          expected_files: ["core/src/"],
        }),
        "CC-2",
      ),
    ).toEqual({
      state: "In Progress",
      title: "The core",
      goal: "A core.\n\nThat reads the board.",
      non_goals: "",
      acceptance_criteria: ["It reads the board."],
      affected_zones: [{ id: "core", mode: "write" }],
      quality_gate: "",
      mode: "standard",
      topics: ["backend"],
      priority: "none",
      expected_files: ["core/src/"],
      zones_declared: true,
      cut: [],
    });
  });

  // CC-87: the gate refuses a task that declares no list of zones, and takes an empty one.
  test("says whether the task declares its zones at all: a list, even an empty one, or none, which it answers as an empty list", () => {
    const none = taskSpecOf(held({ affected_zones: null }), "CC-2");
    expect(none?.affected_zones).toEqual([]);
    expect(none?.zones_declared).toBe(false);
    expect(none?.cut).toEqual([]);
    const unsaid = taskSpecOf(held({}), "CC-2");
    expect(unsaid?.affected_zones).toEqual([]);
    expect(unsaid?.zones_declared).toBe(false);
    const empty = taskSpecOf(held({ affected_zones: [] }), "CC-2");
    expect(empty?.affected_zones).toEqual([]);
    expect(empty?.zones_declared).toBe(true);
    // A list the app could not give back as it is is still a list: it is left as the board holds it.
    const cut = taskSpecOf(held({ affected_zones: [{ id: "../core", mode: "write" }] }), "CC-2");
    expect(cut?.cut).toEqual(["affected_zones"]);
    expect(cut?.zones_declared).toBe(true);
    // Something that is not a list is not one the gate takes: it is cut, and declares nothing.
    const text = taskSpecOf(held({ affected_zones: "core" }), "CC-2");
    expect(text?.cut).toEqual(["affected_zones"]);
    expect(text?.zones_declared).toBe(false);
  });

  test("leaves out what the app could not give back as it is, and names it in the cut, in the fields' order", () => {
    const spec = taskSpecOf(
      held({
        title: "A title\nover two lines",
        goal: "x".repeat(20_001),
        non_goals: "y".repeat(20_000),
        acceptance_criteria: ["One.", "Two\nlines."],
        affected_zones: [{ id: "../core", mode: "write" }],
        quality_gate: "ccm_0123456789abcdef0123",
        topics: Array.from({ length: 13 }, (_, i) => `t${i}`),
        expected_files: ["core/", 7],
      }),
      "CC-2",
    );
    expect(spec?.cut).toEqual(["title", "goal", "acceptance_criteria", "affected_zones", "quality_gate", "topics", "expected_files"]);
    expect(spec?.non_goals).toHaveLength(20_000);
    for (const field of spec?.cut ?? []) expect(spec?.[field]).toBeUndefined();
    expect(taskSpecOf(held({ acceptance_criteria: Array.from({ length: 101 }, () => "One.") }), "CC-2")?.cut).toEqual(["acceptance_criteria"]);
    expect(taskSpecOf(held({ acceptance_criteria: ["  "] }), "CC-2")?.cut).toEqual(["acceptance_criteria"]);
    expect(taskSpecOf(held({ expected_files: Array.from({ length: 201 }, (_, i) => `f${i}`) }), "CC-2")?.cut).toEqual(["expected_files"]);
  });

  test("is null for an answer that is not the one task, in a state the board has", () => {
    expect(taskSpecOf({ task: { id: "CC-3", title: "Another", state: "Todo" } }, "CC-2")).toBeNull();
    expect(taskSpecOf(held({ state: "Paused" }), "CC-2")).toBeNull();
    expect(taskSpecOf({ tasks: [] }, "CC-2")).toBeNull();
    expect(taskSpecOf(null, "CC-2")).toBeNull();
  });

  test("past the line's budget, its largest fields are left out one at a time until it fits", () => {
    // Texts the core takes whole, three bytes a unit once encoded: past half a MiB together.
    const wide = "漢".repeat(19_000);
    const spec = taskSpecOf(
      held({ goal: wide, non_goals: wide, acceptance_criteria: Array.from({ length: 100 }, () => "語".repeat(1_900)) }),
      "CC-2",
    );
    expect(spec).not.toBeNull();
    expect(new TextEncoder().encode(JSON.stringify({ board: "pow/cc-app", task: "CC-2", status: "content", ...spec })).length).toBeLessThanOrEqual(
      TASK_SPEC_MAX_BYTES,
    );
    expect(spec?.cut).toEqual(["acceptance_criteria"]);
    expect(spec?.goal).toBe(wide);
    expect([...SPEC_WHOLE_FIELDS].filter((field) => spec?.[field] === undefined)).toEqual(spec?.cut ?? []);
  });
});
