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

import { PAGE_ROWS, READINESS_TEXT, VIEW_TEXT } from "../protocol/messages.ts";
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
  /** The spec is complete, and the core has not read what its zones need: the zone map, or the access requests. */
  unread?: "zones" | "requests";
  ready: boolean;
};

/** A message of the copy's, as the core passes on any text it did not write: cleaned and cut. */
const said = (message: string) => line(message, READINESS_TEXT.message) ?? "";

/**
 * What the copy says of the task `task` on `board`, `tenant/repo`, with `answers`: with the
 * zones the reader holds (undefined: not read yet) and the task's access requests, every state
 * (undefined: not read), at `now`. With the zone map and no requests, a zone the copy refuses
 * for want of an approval is not listed and `unread` says why: an approval the core has not read
 * may exist. A zone the map does not hold needs no request to tell.
 */
export function readinessOf(input: {
  board: string;
  task: string;
  answers: Answers;
  zones: readonly ZoneFacts[] | undefined;
  requests: readonly AccessRequest[] | undefined;
  now: Date;
}): Readiness {
  const task = taskOf(input.board, input.task, input.answers);
  const { failures, score } = specOf(task);
  const spec = failures.map((failure) => ({ field: failure.field, message: said(failure.message) }));
  if (failures.length > 0) return { score, spec, ready: false };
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
