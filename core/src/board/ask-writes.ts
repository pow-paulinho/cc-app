// A task's writes as the person signed in on this Mac (CC-74): rows of their own in writes.ts's
// WRITES, after CC-39's plans and before CC-41's administration, each with the session of the
// person signed in at the board's service, never the board's machine key, and not sent without
// one, as CC-37's decision is. Each maps its typed fields to exactly one request under
// /v1/<tenant>/<repo>/:
//
//   task.amend          PUT tasks/<task>              the ask's fields a person changed:
//                                                     {"goal"?, "non_goals"?, "acceptance_criteria"?}
//   task.cancel.person  POST tasks/<task>/transition  {"to": "Canceled", "reason"}
//
// (pow/commitcycle apps/api/src/routes/tasks.ts:318-373 and 376-483, store.ts:157-222,
// gate.ts:543-548, plans.ts:803-812). The ask, the goal, the non-goals and the acceptance
// criteria, is what a task was started to do: from its first start on, the board refuses a
// change to it from a machine's key (422, in its words, about the first field it names), and
// takes it from a person, writing the event `ask_amended` with the text each changed field
// replaced. The console offers it on a task In Progress or In Review ("Amend the ask",
// TaskDetail.vue:478).
//
// A cancel goes with the machine key (move-writes.ts, task.cancel), unless the board needs a
// person: a task on a plan's item that the rest of the item would stand for without it, which
// the board refuses to a machine key with 403 about the field `plan`, before anything changes.
// The app learns that from the refusal, and only then offers task.cancel.person, behind a
// confirmation of its own: the core sends nothing on its own after a refusal, and never sends a
// write again.

import { ASK_ACTIONS, MOVE_TEXT, SPEC_WHOLE_ROWS, SPEC_WHOLE_TEXT } from "../protocol/messages.ts";
import { plainId } from "./page-view.ts";
import type { WriteOutcome, WriteRequest } from "./writes.ts";

export type AskAction = (typeof ASK_ACTIONS)[number];

/** The ask's fields task.amend may send: only those a person changed, at least one. */
type AmendFields = { task: string } & Partial<{ goal: string; non_goals: string; acceptance_criteria: string[] }>;
/** The ask's fields, in the order the board's PUT lists them (store.ts, PATCHABLE_TASK_FIELDS). */
const AMEND_KEYS = ["goal", "non_goals", "acceptance_criteria"] as const;

/**
 * CC-74's rows, by action: writes.ts spreads them after CC-39's plans in WRITES, before CC-41's
 * rows, and its test pins the table whole.
 */
export const ASK_WRITES = {
  /** The ask amended after the gate, as the person: only the fields sent change, on the record. */
  "task.amend": (fields: AmendFields): WriteRequest => ({
    method: "PUT",
    path: `tasks/${fields.task}`,
    body: Object.fromEntries(AMEND_KEYS.filter((key) => fields[key] !== undefined).map((key) => [key, fields[key]])),
    credential: "person",
  }),
  /** Canceled, as the person: a cancel the board takes only from a person. */
  "task.cancel.person": (fields: { task: string; reason: string }): WriteRequest => ({
    method: "POST",
    path: `tasks/${fields.task}/transition`,
    body: { to: "Canceled", reason: fields.reason },
    credential: "person",
  }),
} as const satisfies Record<AskAction, (fields: never) => WriteRequest>;

export function isAskWrite(action: string): action is AskAction {
  return (ASK_ACTIONS as readonly string[]).includes(action);
}

const said = (value: unknown, max: number): value is string => typeof value === "string" && value.trim() !== "" && value.length <= max;

/**
 * One of CC-74's writes' fields, checked again here: the path is built from the task's id, and
 * the body is the fields. Null when they are not the action's, or say nothing to change.
 */
export function askRequest(action: AskAction, fields: Record<string, unknown>): WriteRequest | null {
  const task = fields.task;
  if (typeof task !== "string" || !plainId(task)) return null;
  switch (action) {
    case "task.amend": {
      const amend: AmendFields = { task };
      const { goal, non_goals: nonGoals, acceptance_criteria: criteria } = fields;
      if (goal !== undefined) {
        if (!said(goal, SPEC_WHOLE_TEXT.long)) return null;
        amend.goal = goal;
      }
      if (nonGoals !== undefined) {
        if (typeof nonGoals !== "string" || nonGoals.length > SPEC_WHOLE_TEXT.long) return null;
        amend.non_goals = nonGoals;
      }
      if (criteria !== undefined) {
        if (!Array.isArray(criteria) || criteria.length > SPEC_WHOLE_ROWS.criteria) return null;
        if (!criteria.every((criterion) => said(criterion, SPEC_WHOLE_TEXT.line))) return null;
        amend.acceptance_criteria = criteria as string[];
      }
      // Nothing changed is nothing to send.
      if (!AMEND_KEYS.some((key) => amend[key] !== undefined)) return null;
      return ASK_WRITES["task.amend"](amend);
    }
    case "task.cancel.person": {
      const reason = typeof fields.reason === "string" ? fields.reason.trim() : "";
      if (reason === "" || reason.length > MOVE_TEXT.reason) return null;
      return ASK_WRITES["task.cancel.person"]({ task, reason });
    }
  }
}

const isObject = (value: unknown): value is Record<string, unknown> => typeof value === "object" && value !== null && !Array.isArray(value);

/**
 * One of CC-74's writes the board did, from its answer: an amendment's `{task, overlaps, …}`,
 * as task.scope's; a cancel's `{ok: true, task, …}`, as a move's. The task it concerns, or
 * null for a shape this app cannot read.
 */
export function askDone(action: AskAction, answer: Record<string, unknown>): WriteOutcome | null {
  if (action === "task.cancel.person" && answer.ok !== true) return null;
  const task = isObject(answer.task) ? answer.task.id : undefined;
  return typeof task === "string" && plainId(task) ? { status: "done", task } : null;
}
