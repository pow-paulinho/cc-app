// The core's door to the board's rules (CC-85). core/vendor/commitcycle/ holds the board's
// apps/api/src/rules.ts whole, and the console's count of a spec, copied at the commit its
// PROVENANCE.json names; this file is all the core puts between them and what it reads. It hands
// the copy what the board would hand it, in the copy's own types, and takes back what the copy
// says: no rule of the core's own decides anything here, and readiness.ts and the board's lists
// (list.ts) and the reader's facts (view.ts) ask the copy only through it.

import { checkZoneApprovals, type GateFailure, pendingRequest, validateSpec } from "../../vendor/commitcycle/apps/api/src/rules.ts";
import type { AccessRequest, Task, ZoneRecord } from "../../vendor/commitcycle/apps/api/src/store.ts";
import { specScoreOf } from "../../vendor/commitcycle/apps/dashboard/src/lib/task-panel.ts";
import { ACCESS_MODES, READINESS_FIELDS, SPEC_FIELDS } from "../protocol/messages.ts";
import type { RequestFacts, SpecField, TaskFacts, ZoneFacts } from "./view.ts";

export type { AccessRequest, GateFailure, ZoneRecord };
export { pendingRequest };

/**
 * The answers the gate reads of a task, as the board's task names them: its spec's four, and the
 * quality gate the console counts. A list the board did not send as a list stays what it sent,
 * which the copy's validateSpec asks Array.isArray of, as the board's own does.
 */
export type Answers = Pick<Task, "goal" | "non_goals" | "acceptance_criteria" | "affected_zones" | "quality_gate">;

/** A zone a task declares, as the copy reads one. */
export type Declared = Task["affected_zones"][number];

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const isMode = (value: unknown): value is Declared["mode"] => ACCESS_MODES.some((mode) => mode === value);
const isSpecField = (value: string): value is SpecField => SPEC_FIELDS.some((field) => field === value);

/**
 * The answers of a task as the board writes it (GET tasks, GET tasks/<id>), or of a form, which
 * names them the same. Text that is not text is no answer, and no quality gate; a declared zone
 * that is not an id and a mode is left out, as the board stores none.
 */
export function answersFrom(item: Record<string, unknown>): Answers {
  const text = (value: unknown) => (typeof value === "string" ? value : null);
  const criteria = item.acceptance_criteria;
  const zones = item.affected_zones;
  return {
    goal: text(item.goal),
    non_goals: text(item.non_goals),
    acceptance_criteria: Array.isArray(criteria) ? criteria : (criteria as Answers["acceptance_criteria"]),
    affected_zones: Array.isArray(zones)
      ? zones
          .filter((zone): zone is Record<string, unknown> => isObject(zone) && typeof zone.id === "string" && isMode(zone.mode))
          .map((zone) => ({ id: zone.id as string, mode: zone.mode as Declared["mode"] }))
      : (zones as Answers["affected_zones"]),
    quality_gate: text(item.quality_gate) ?? "",
  };
}

/**
 * The answers of the task an answer of GET tasks/<id>, `{task}`, holds, as answersFrom reads them:
 * the board's own, before the core cleans or cuts any text, as the gate reads them. Undefined when
 * the answer holds no task.
 */
export function taskAnswersFrom(body: unknown): Answers | undefined {
  return isObject(body) && isObject(body.task) ? answersFrom(body.task) : undefined;
}

/**
 * The answers given in `item`, a form's (gate.readiness), each as answersFrom reads it: an answer
 * the form leaves out is not among them, as it stays as the board holds it.
 */
export function givenAnswers(item: Record<string, unknown>): Partial<Answers> {
  const all = answersFrom(item);
  const given: Partial<Answers> = {};
  for (const field of READINESS_FIELDS) {
    if (item[field] !== undefined) Object.assign(given, { [field]: all[field] });
  }
  return given;
}

/**
 * What the board's own answers of a task were at the reader's last read, as the reader holds
 * them (view.ts, TaskFacts): whether each of the spec's texts and its criteria is answered, as
 * the copy's validateSpec found them then (`missing`); the zones it declares, as the reader holds
 * them, or none at all; and its quality gate. The copy reads of a text only whether it holds
 * more than spaces, and of the criteria only how many there are: an answered one stands here as
 * ANSWERED.
 */
export function heldAnswers(facts: TaskFacts): Answers {
  const missing = new Set<string>(facts.missing ?? []);
  const zones: Answers["affected_zones"] = (facts.zones ?? []).map((zone) => ({ id: zone.id, mode: zone.write ? "write" : "read" }));
  return {
    goal: missing.has("goal") ? null : ANSWERED,
    non_goals: missing.has("non_goals") ? null : ANSWERED,
    acceptance_criteria: missing.has("acceptance_criteria") ? [] : [ANSWERED],
    // The board's own, when it holds no list: the copy asks Array.isArray of it.
    affected_zones: missing.has("affected_zones") ? (null as unknown as Answers["affected_zones"]) : zones,
    quality_gate: facts.gate ?? "",
  };
}

/** A text the board holds and the reader does not: the copy reads only that it holds more than spaces. */
const ANSWERED = "answered";

/**
 * The copy's Task for `answers`: the task `id` on `board`, `tenant/repo`. The copy reads its id,
 * its board and its answers; the rest of a Task is read by none of the functions the core runs,
 * and is here, empty, because the copy's type has it.
 */
export function taskOf(board: string, id: string, answers: Answers): Task {
  const slash = board.indexOf("/");
  return {
    ...answers,
    id,
    tenant_id: board.slice(0, Math.max(slash, 0)),
    repo_id: board.slice(slash + 1),
    title: "",
    state: "Todo",
    mode: "standard",
    topics: [],
    priority: "none",
    triage_draft: null,
    branch: null,
    requested_by: null,
    owner: null,
    time_box: null,
    created_at: "",
    updated_at: "",
  };
}

/**
 * The copy's validateSpec of a task: the answers it lacks, each in the gate's words, in its
 * order; and the spec counted as the console counts it, n of 5 (specScoreOf).
 */
export function specOf(task: Task): { failures: { field: SpecField; message: string }[]; score: number } {
  const failures = validateSpec(task);
  const score = specScoreOf(task, new Set(failures.map((failure) => failure.field)));
  return {
    failures: failures.flatMap((failure) => (isSpecField(failure.field) ? [{ field: failure.field, message: failure.message }] : [])),
    score,
  };
}

/** The answers a task as the board writes it lacks, as the copy's validateSpec names them, in its order. */
export function missingOf(item: Record<string, unknown>): SpecField[] {
  return specOf(taskOf("", "", answersFrom(item))).failures.map((failure) => failure.field);
}

/**
 * What the copy refuses one zone the task `task` declares for, on `board`, with the board's zone
 * map and the access requests given, at `now`: undefined when it does not. checkApprovals is
 * checkZoneApprovals over the task's declaration, one zone after another, each on its own; asked
 * of one zone at a time, the copy says which zone each refusal is of.
 */
export function zoneRefusal(
  board: string,
  task: string,
  declared: Declared,
  zones: ZoneRecord[],
  requests: AccessRequest[],
  now: Date,
): GateFailure | undefined {
  return checkZoneApprovals(task, [declared], zones, requests, now, board)[0];
}

/**
 * The copy's ZoneRecords for the zones the reader holds. The reader holds how many paths a zone
 * has, not which, and not whether it holds secrets: the copy's rules read neither.
 */
export function zoneRecordsOf(zones: readonly ZoneFacts[]): ZoneRecord[] {
  return zones.map((zone) => ({
    zone_id: zone.id,
    name: zone.name,
    risk: zone.risk,
    owner: zone.owner,
    paths: [],
    default_policy: zone.policy,
    secrets: false,
  }));
}

/** The copy's AccessRequests for the pending requests the reader holds: pending, so never decided. */
export function pendingRecordsOf(requests: readonly RequestFacts[]): AccessRequest[] {
  return requests.map((request) => ({
    id: request.id,
    task_id: request.taskId,
    zone_id: request.zoneId,
    mode: request.mode,
    reason: request.reason,
    alternative: request.alternative,
    requested_by: request.requestedBy,
    state: "pending",
    decided_by: null,
    decided_at: null,
    ttl_hours: null,
    created_at: request.createdRaw ?? "",
  }));
}

/**
 * The access requests of `task` in an answer of GET access-requests, `{requests: AccessRequest[]}`,
 * as the copy reads them: each one's id, zone, mode and state, and when it was decided and for how
 * many hours. A request of another task is left out, as the copy counts only the task's own; one
 * the board could not have stored, with a state or a mode it does not know, too. Null when the
 * answer is not that.
 */
export function requestRecordsFrom(body: unknown, task: string): AccessRequest[] | null {
  const list = isObject(body) ? body.requests : undefined;
  if (!Array.isArray(list)) return null;
  const states = ["pending", "approved", "denied"] as const;
  const records: AccessRequest[] = [];
  for (const item of list) {
    if (!isObject(item) || item.task_id !== task || typeof item.id !== "string" || typeof item.zone_id !== "string") continue;
    const state = states.find((one) => one === item.state);
    if (!state || !isMode(item.mode)) continue;
    records.push({
      id: item.id,
      task_id: task,
      zone_id: item.zone_id,
      mode: item.mode,
      reason: "",
      alternative: "",
      requested_by: "",
      state,
      decided_by: null,
      decided_at: typeof item.decided_at === "string" ? item.decided_at : null,
      ttl_hours: typeof item.ttl_hours === "number" ? item.ttl_hours : null,
      created_at: "",
    });
  }
  return records;
}
