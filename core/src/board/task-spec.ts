// A task's spec whole, as the board holds it, for a person to change (CC-74): the scope form
// before the gate, and the ask amended after it. A task's page cuts what it shows to its
// budget (page-view.ts: 3,000 of a goal, 40 criteria, 12 expected files), and a form that sent
// back what a page showed would cut what the board holds. task.spec answers each field whole,
// from one GET tasks/<id> within the pages' budget, and holds nothing of it once answered.
//
// A field it cannot answer whole is left out and named in `cut`, and the app leaves it as the
// board holds it: one past SPEC_WHOLE_TEXT or SPEC_WHOLE_ROWS, one holding a text shaped like a
// key, which the core never shows, and one the app's fields could not give back as it is (a
// criterion that is blank or runs over a line, an expected file over a line).
//
// It also says whether the task declares its zones at all (CC-87): a task the board holds with
// no zone list answers an empty one, as a text held as null answers empty, and the gate refuses
// it until it declares a list, even an empty one, where it takes an empty list. The scope form
// then declares none when the person sends it with no zone chosen, as the console's does.

import {
  ACCESS_MODES,
  BOARD_LIST_STATES,
  PRIORITIES,
  SPEC_WHOLE_FIELDS,
  SPEC_WHOLE_ROWS,
  SPEC_WHOLE_TEXT,
  TASK_MODES,
  TASK_SPEC_MAX_BYTES,
} from "../protocol/messages.ts";
import { redact } from "../runtime/index.ts";
import { plainId } from "./page-view.ts";

type SpecField = (typeof SPEC_WHOLE_FIELDS)[number];

/** task.spec's content, without the board, the task and the status. */
export type TaskSpec = {
  state: (typeof BOARD_LIST_STATES)[number];
  title?: string;
  goal?: string;
  non_goals?: string;
  acceptance_criteria?: string[];
  affected_zones?: { id: string; mode: (typeof ACCESS_MODES)[number] }[];
  quality_gate?: string;
  mode: (typeof TASK_MODES)[number];
  topics?: string[];
  priority: (typeof PRIORITIES)[number];
  expected_files?: string[];
  /**
   * Whether the board's task holds a list of zones, even an empty one: the copy of the gate asks
   * Array.isArray of it (rules.ts, validateSpec). False when it holds none, which `affected_zones`
   * answers as an empty list.
   */
  zones_declared: boolean;
  cut: SpecField[];
};

const isObject = (value: unknown): value is Record<string, unknown> => typeof value === "object" && value !== null && !Array.isArray(value);
const oneOf = <T extends string>(values: readonly T[], value: unknown): value is T =>
  typeof value === "string" && (values as readonly string[]).includes(value);
/** The board's own text, whole: within `max`, and nothing in it the core would redact. */
const whole = (value: unknown, max: number): value is string => typeof value === "string" && value.length <= max && redact(value) === value;
/** One line of it: no line break, so that a field of lines gives it back as it is. */
const oneLine = (value: unknown, max: number): value is string => whole(value, max) && !/[\r\n]/.test(value);

/**
 * The spec of `task` from the board's answer to GET tasks/<task>, every field whole or named in
 * `cut`; null when the answer is not one task named `task` in a state the board has. A text
 * the board holds as null, or not at all, is answered empty.
 */
export function taskSpecOf(body: unknown, task: string): TaskSpec | null {
  if (!isObject(body) || !isObject(body.task) || body.task.id !== task) return null;
  const held = body.task;
  if (!oneOf(BOARD_LIST_STATES, held.state)) return null;
  const spec: TaskSpec = {
    state: held.state,
    mode: oneOf(TASK_MODES, held.mode) ? held.mode : "standard",
    priority: oneOf(PRIORITIES, held.priority) ? held.priority : "none",
    zones_declared: Array.isArray(held.affected_zones),
    cut: [],
  };
  const text = (value: unknown) => (value === null || value === undefined ? "" : value);
  const list = (value: unknown) => (value === null || value === undefined ? [] : value);

  const title = text(held.title);
  if (oneLine(title, SPEC_WHOLE_TEXT.title)) spec.title = title;
  else spec.cut.push("title");
  const goal = text(held.goal);
  if (whole(goal, SPEC_WHOLE_TEXT.long)) spec.goal = goal;
  else spec.cut.push("goal");
  const nonGoals = text(held.non_goals);
  if (whole(nonGoals, SPEC_WHOLE_TEXT.long)) spec.non_goals = nonGoals;
  else spec.cut.push("non_goals");

  // One criterion a line: a blank one, or one over a line, would not come back as it is.
  const criteria = list(held.acceptance_criteria);
  if (
    Array.isArray(criteria) &&
    criteria.length <= SPEC_WHOLE_ROWS.criteria &&
    criteria.every((criterion) => oneLine(criterion, SPEC_WHOLE_TEXT.line) && criterion.trim() !== "")
  ) {
    spec.acceptance_criteria = criteria as string[];
  } else {
    spec.cut.push("acceptance_criteria");
  }

  const zones = list(held.affected_zones);
  const zoneOf = (zone: unknown) => isObject(zone) && typeof zone.id === "string" && plainId(zone.id) && oneOf(ACCESS_MODES, zone.mode);
  if (Array.isArray(zones) && zones.length <= SPEC_WHOLE_ROWS.zones && zones.every(zoneOf)) {
    spec.affected_zones = zones.map((zone) => ({ id: zone.id as string, mode: zone.mode as (typeof ACCESS_MODES)[number] }));
  } else {
    spec.cut.push("affected_zones");
  }

  const gate = text(held.quality_gate);
  if (oneLine(gate, SPEC_WHOLE_TEXT.name)) spec.quality_gate = gate;
  else spec.cut.push("quality_gate");

  const topics = list(held.topics);
  if (Array.isArray(topics) && topics.length <= SPEC_WHOLE_ROWS.topics && topics.every((topic) => oneLine(topic, SPEC_WHOLE_TEXT.name))) {
    spec.topics = topics as string[];
  } else {
    spec.cut.push("topics");
  }

  const expected = list(held.expected_files);
  if (
    Array.isArray(expected) &&
    expected.length <= SPEC_WHOLE_ROWS.expected_files &&
    expected.every((path) => oneLine(path, SPEC_WHOLE_TEXT.path))
  ) {
    spec.expected_files = expected as string[];
  } else {
    spec.cut.push("expected_files");
  }
  return fitted(spec, task);
}

/**
 * The spec within TASK_SPEC_MAX_BYTES once encoded with its board and task: past it, its
 * largest fields are left out, one at a time, and named in `cut`.
 */
function fitted(spec: TaskSpec, task: string): TaskSpec {
  const size = (value: unknown) => new TextEncoder().encode(JSON.stringify(value)).length;
  // Room for the board's id, the task's and the status around it.
  const budget = TASK_SPEC_MAX_BYTES - 200 - task.length;
  while (size(spec) > budget) {
    const largest = SPEC_WHOLE_FIELDS.filter((field) => spec[field] !== undefined).sort((a, b) => size(spec[b]) - size(spec[a]))[0];
    if (largest === undefined) break;
    delete spec[largest];
    spec.cut.push(largest);
  }
  spec.cut = SPEC_WHOLE_FIELDS.filter((field) => spec.cut.includes(field));
  return spec;
}
