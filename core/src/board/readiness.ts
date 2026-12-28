// How near a task is to the gate (CC-85), as the app shows it: on the page of a task in Triage
// or Todo, in the scope form as a person types (gate.readiness), each from the board's own rules
// through gate-rules.ts. PROTOCOL.md, "How near a task is to the gate".
//
// The gate (apps/api/src/gate.ts, transition into In Progress) runs validateSpec, and
// checkApprovals with the board's zone map and every access request it holds. The console's
// readiness (apps/dashboard/src/lib/board.ts) asks of the zones only once the spec is complete,
// as listing an approval under three unanswered questions "buries the thing you can act on
// first", and so does this. The gate refuses for more than the copy holds, a plan's hold or its
// stage and zone ids stored before the board checked them: so `ready` says only that nothing the
// copy's rules ask is missing, and the board decides.

import { PAGE_ROWS, READINESS_FIELDS, READINESS_TEXT, VIEW_TEXT } from "../protocol/messages.ts";
import { type AccessRequest, type Answers, pendingRequest, specOf, taskOf, zoneRecordsOf, zoneRefusal } from "./gate-rules.ts";
import { line, type SpecField, type ZoneFacts } from "./view.ts";

/** A zone the gate would refuse the task for, once its spec is complete, in the gate's words. */
export type ZoneCheck = {
  /** The zone as the task declares it. */
  zone: string;
  /** `zone`: the zone map does not hold it. `approval`: its owner has not approved write access. */
  why: "zone" | "approval";
  /** The access request that already asks for it and waits on its owner, when one does. */
  request?: string;
  message: string;
};

/**
 * What the copy says of a task: its spec counted as the console counts it, n of 5; each answer
 * the spec lacks, in the gate's order and words; once the spec is complete, each zone it declares
 * that the gate would refuse it for, at most PAGE_ROWS.task_zones, and what the core has not read
 * to tell; and whether nothing the copy's rules ask is missing.
 */
export type Readiness = {
  score: number;
  spec: { field: SpecField; message: string }[];
  zones?: ZoneCheck[];
  /**
   * What the core has not read to tell: the zone map or the access requests, which a complete
   * spec's zones need; or the task's own answers, for one it was asked to leave as the board holds it.
   */
  unread?: "zones" | "requests" | "task";
  ready: boolean;
};

/**
 * The states a task's page says how near it is to the gate in: before it, which moves a task into
 * In Progress. The console says it of a task in Todo, with what it lacks, and of one in Triage,
 * with its count (task-panel.ts, `nextStepFor`).
 */
export const BEFORE_THE_GATE: readonly string[] = ["Triage", "Todo"];

/** A message of the copy's, as the core passes on any text it did not write: cleaned and cut. */
const said = (message: string) => line(message, READINESS_TEXT.message) ?? "";

/** What a task holds for an answer the core holds nothing of: as the board holds a task with none. */
const NONE: Answers = { goal: null, non_goals: null, acceptance_criteria: [], affected_zones: null as unknown as Answers["affected_zones"], quality_gate: "" };

/**
 * What the copy says of the task `task` on `board`, `tenant/repo`, with `answers`: each answer
 * given, and each one left out as the board holds it, from `held` (gate-rules.ts, heldAnswers;
 * undefined: the core holds nothing of the task); with the zones the reader holds (undefined:
 * not read yet) and the task's access requests, every state (undefined: not read), at `now`.
 *
 * An answer left out that the core holds nothing of is not listed as missing, and counts as the
 * copy counts one the board does not hold; `unread` says the task is unread, and the zones are
 * not asked. With the zone map and no requests, a zone the copy refuses for want of an approval
 * is not listed and `unread` says why: an approval the core has not read may exist. A zone the
 * map does not hold needs no request to tell.
 */
export function readinessOf(input: {
  board: string;
  task: string;
  answers: Partial<Answers>;
  held?: Answers;
  zones: readonly ZoneFacts[] | undefined;
  requests: readonly AccessRequest[] | undefined;
  now: Date;
}): Readiness {
  const unknown = new Set<string>(input.held ? [] : READINESS_FIELDS.filter((field) => input.answers[field] === undefined));
  const task = taskOf(input.board, input.task, { ...NONE, ...input.held, ...input.answers });
  const { failures, score } = specOf(task);
  const spec = failures.filter((failure) => !unknown.has(failure.field)).map((failure) => ({ field: failure.field, message: said(failure.message) }));
  if (spec.length > 0) return unknown.size > 0 ? { score, spec, unread: "task", ready: false } : { score, spec, ready: false };
  if (unknown.size > 0) return { score, spec, unread: "task", ready: false };
  if (!input.zones) return { score, spec, unread: "zones", ready: false };

  // The reader holds each zone's id as it cuts ids (view.ts, VIEW_TEXT.id): the ids the task
  // declares, and its requests', are asked of the copy cut the same way, so that an id past the
  // cut is still the zone it names, and never said not to be one.
  const id = (value: string) => line(value, VIEW_TEXT.id) ?? "";
  const zones = zoneRecordsOf(input.zones);
  const held = new Set(zones.map((zone) => zone.zone_id));
  const requests = (input.requests ?? []).map((request) => ({ ...request, task_id: id(request.task_id), zone_id: id(request.zone_id) }));
  const checks: ZoneCheck[] = [];
  let unread = false;
  for (const { id: declaredId, mode } of task.affected_zones) {
    const zone = id(declaredId);
    const refused = zoneRefusal(input.board, id(task.id), { id: zone, mode }, zones, requests, input.now);
    if (!refused) continue;
    if (!held.has(zone)) {
      checks.push({ zone, why: "zone", message: said(refused.message) });
    } else if (!input.requests) {
      unread = true;
    } else {
      const waiting = pendingRequest(requests, id(task.id), zone);
      const request = waiting ? { request: line(waiting.id, VIEW_TEXT.id) ?? "" } : {};
      checks.push({ zone, why: "approval", ...request, message: said(refused.message) });
    }
  }
  const readiness: Readiness = { score, spec, zones: checks.slice(0, PAGE_ROWS.task_zones), ready: checks.length === 0 && !unread };
  if (unread) readiness.unread = "requests";
  return readiness;
}

/**
 * Whether the copy refuses a zone the task `task` declares for want of its owner's approval: a
 * zone the reader's zone map holds that the copy refuses with no access request at all, at `now`.
 * Then what its page says of how near it is to the gate waits on the requests the board approved,
 * which the page reads (pages.ts). The copy says which zones; the core asks it of each, with the
 * ids cut as readinessOf cuts them.
 */
export function needsApprovals(input: {
  board: string;
  task: string;
  declared: Answers["affected_zones"];
  zones: readonly ZoneFacts[] | undefined;
  now: Date;
}): boolean {
  if (!input.zones || !Array.isArray(input.declared)) return false;
  const id = (value: string) => line(value, VIEW_TEXT.id) ?? "";
  const zones = zoneRecordsOf(input.zones);
  const held = new Set(zones.map((zone) => zone.zone_id));
  return input.declared.some(({ id: declared, mode }) => {
    const zone = id(declared);
    return held.has(zone) && zoneRefusal(input.board, id(input.task), { id: zone, mode }, zones, [], input.now) !== undefined;
  });
}

/**
 * A task's page gives up how near it is to the gate (CC-85, Pages.fit) whole, after its scope's
 * draft and its note's whole text and before what the board saw, when it would still pass its
 * line: the page is marked cut. It is a few hundred bytes on any page a board would hold; past
 * that, its zones' words at their length would take the room of every other part. True when it
 * gave it up.
 */
export function dropReadinessToFit(view: Record<string, unknown>, most: number): boolean {
  const task = view.task as { readiness?: Readiness; cut?: true } | undefined;
  if (!task?.readiness || Buffer.byteLength(JSON.stringify(view), "utf8") <= most) return false;
  delete task.readiness;
  task.cut = true;
  return true;
}
