// The moves of a task the core can send a board (CC-40): rows of their own at the end of
// writes.ts's WRITES, sent as the decision is, once, with the board's machine key, and never
// again. Each maps its typed fields to exactly one request under /v1/<tenant>/<repo>/:
//
//   task.start      POST tasks/<task>/transition  {"to": "In Progress", "branch"?, "holder_path"?}
//   task.pause      POST tasks/<task>/transition  {"to": "Todo", "reason"}
//   task.cancel     POST tasks/<task>/transition  {"to": "Canceled", "reason"}
//   task.hand_in    POST tasks/<task>/transition  {"to": "In Review", "note"}
//   task.renew      POST tasks/<task>/grant/renew {}
//   task.send_back  POST tasks/<task>/transition  {"to": "In Progress", "reason"}
//
// (pow/commitcycle apps/api/src/routes/tasks.ts:376-483 and 506-546, gate.ts:528-760 and
// 963-1072). The board takes each from a machine key and records it in the name of whoever
// paired the key. And a reviewer's two, which the board refuses to a machine key, so they
// carry the session of the person signed in on this Mac (CC-37) and are not sent without one:
//
//   task.check      PUT tasks/<task>/criteria/<n>  {"checked"}
//   task.close      POST tasks/<task>/close        {"evidence": [links], "override"?: {"reason"}}
//
// (routes/tasks.ts:663-690 and 124-260): a criterion checked or unchecked, by its place from
// 1, in the person's name; the close through the closing gate, against the hand-in's recorded
// diff, with the reviewer's evidence and, when the gate asks for one, an override the board
// signs with the person's address. Which moves a state allows, which need a reason, and what a start's branch
// may be are the gate's rules, not these: a move the gate refuses, an illegal one included,
// is answered in its words. A start names the branch the session will use, or none, and the
// gate derives it from the task; and the folder the session works in, when the person gives
// it, which the gate stamps into the grant as its holder. Nothing here starts a session.
//
// A move carries no `actor`: the board names who moved it from the key.

import { CLOSE_EVIDENCE_MAX, CRITERIA_MAX, MOVE_ACTIONS, MOVE_TEXT } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { redact } from "../runtime/index.ts";
import { plainId } from "./page-view.ts";
import type { WriteRequest } from "./writes.ts";

export type MoveAction = (typeof MOVE_ACTIONS)[number];

type TaskFields = { task: string };
type StartFields = TaskFields & { branch?: string; checkout?: string };
type BecauseFields = TaskFields & { reason: string };
type HandInFields = TaskFields & { note: string };
type CheckFields = TaskFields & { criterion: number; checked: boolean };
type CloseFields = TaskFields & { evidence: string[]; override?: string };

const transition = (task: string, body: Record<string, unknown>): WriteRequest => ({
  method: "POST",
  path: `tasks/${task}/transition`,
  body,
  credential: "machine",
});

/**
 * The moves, by action: writes.ts spreads them after CC-37's row in WRITES, before CC-39's
 * plans and CC-41's rows, and its test pins the table whole.
 */
export const MOVE_WRITES = {
  /** Todo to In Progress, through the gate: the branch named, or the gate's own. */
  "task.start": (fields: StartFields): WriteRequest =>
    transition(fields.task, {
      to: "In Progress",
      ...(fields.branch === undefined ? {} : { branch: fields.branch }),
      ...(fields.checkout === undefined ? {} : { holder_path: fields.checkout }),
    }),
  /** In Progress to Todo: the grant goes back. */
  "task.pause": (fields: BecauseFields): WriteRequest => transition(fields.task, { to: "Todo", reason: fields.reason }),
  /** Any open state to Canceled. */
  "task.cancel": (fields: BecauseFields): WriteRequest => transition(fields.task, { to: "Canceled", reason: fields.reason }),
  /** In Progress to In Review, with the note the board keeps on the ticket. */
  "task.hand_in": (fields: HandInFields): WriteRequest => transition(fields.task, { to: "In Review", note: fields.note }),
  /** The same grant for its time again, on a board with one member. */
  "task.renew": (fields: TaskFields): WriteRequest => ({
    method: "POST",
    path: `tasks/${fields.task}/grant/renew`,
    body: {},
    credential: "machine",
  }),
  /** In Review back to In Progress, through the gate again, with what has to change. */
  "task.send_back": (fields: BecauseFields): WriteRequest => transition(fields.task, { to: "In Progress", reason: fields.reason }),
  /** A criterion checked, or checked no more, by its place from 1: a reviewer's act. */
  "task.check": (fields: CheckFields): WriteRequest => ({
    method: "PUT",
    path: `tasks/${fields.task}/criteria/${fields.criterion}`,
    body: { checked: fields.checked },
    credential: "person",
  }),
  /** In Review to Done through the closing gate, with the reviewer's evidence: a reviewer's act. */
  "task.close": (fields: CloseFields): WriteRequest => ({
    method: "POST",
    path: `tasks/${fields.task}/close`,
    body: { evidence: fields.evidence, ...(fields.override === undefined ? {} : { override: { reason: fields.override } }) },
    credential: "person",
  }),
} as const satisfies Record<MoveAction, (fields: never) => WriteRequest>;

export function isMoveWrite(action: string): action is MoveAction {
  return (MOVE_ACTIONS as readonly string[]).includes(action);
}

/** Trimmed, not empty and within `max`; else null. */
function said(value: unknown, max: number): string | null {
  if (typeof value !== "string") return null;
  const text = value.trim();
  return text !== "" && text.length <= max ? text : null;
}

/**
 * A move's fields, checked again here: the request's path is built from the task's id. A
 * reason and a note go trimmed. Null when they are not a move's.
 */
export function moveRequest(action: MoveAction, fields: Record<string, unknown>): WriteRequest | null {
  const task = fields.task;
  if (typeof task !== "string" || !plainId(task)) return null;
  switch (action) {
    case "task.start": {
      const { branch, checkout } = fields;
      if (branch !== undefined && (typeof branch !== "string" || branch.length > MOVE_TEXT.branch || !/^[^\s\x00-\x1f\x7f]+$/.test(branch))) {
        return null;
      }
      if (checkout !== undefined && (typeof checkout !== "string" || checkout.length > MOVE_TEXT.checkout || !/^\/[^\x00-\x1f\x7f]*$/.test(checkout))) {
        return null;
      }
      return MOVE_WRITES["task.start"]({ task, branch: branch as string | undefined, checkout: checkout as string | undefined });
    }
    case "task.pause":
    case "task.cancel":
    case "task.send_back": {
      const reason = said(fields.reason, MOVE_TEXT.reason);
      return reason === null ? null : MOVE_WRITES[action]({ task, reason });
    }
    case "task.hand_in": {
      const note = said(fields.note, MOVE_TEXT.note);
      return note === null ? null : MOVE_WRITES["task.hand_in"]({ task, note });
    }
    case "task.renew":
      return MOVE_WRITES["task.renew"]({ task });
    case "task.check": {
      const { criterion, checked } = fields;
      if (typeof criterion !== "number" || !Number.isInteger(criterion) || criterion < 1 || criterion > CRITERIA_MAX) return null;
      if (typeof checked !== "boolean") return null;
      return MOVE_WRITES["task.check"]({ task, criterion, checked });
    }
    case "task.close": {
      const { evidence } = fields;
      if (!Array.isArray(evidence) || evidence.length > CLOSE_EVIDENCE_MAX) return null;
      const links = evidence.map((link) => (typeof link === "string" ? link.trim() : ""));
      if (links.some((link) => link.length > MOVE_TEXT.evidence || !/^https?:\/\/\S+$/.test(link))) return null;
      if (fields.override === undefined) return MOVE_WRITES["task.close"]({ task, evidence: links });
      const override = said(fields.override, MOVE_TEXT.override);
      return override === null ? null : MOVE_WRITES["task.close"]({ task, evidence: links, override });
    }
  }
}

/** What a move's answer says, as board.write's done result carries it. */
export type MoveMade = { recorded_by?: string; task?: string; branch?: string; expires?: string; note_kept?: boolean };

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const ISO = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z$/;

/**
 * A move the board did, from its answer (`{ok: true, task, grant?, note_kept?}`; a renewal's
 * `{ok: true, task, grant, previous}`): the task's id; the branch the grant binds and when it
 * ends; who the board recorded as issuing a new grant, which a renewal leaves as it was; and
 * whether a hand-in's note was kept. What it does not say is left out.
 */
export function moveDone(action: MoveAction, answer: Record<string, unknown>): MoveMade {
  const made: MoveMade = {};
  const task = isObject(answer.task) ? answer.task : null;
  if (task && typeof task.id === "string" && plainId(task.id)) made.task = task.id;
  const grant = isObject(answer.grant) ? answer.grant : null;
  if (grant) {
    const { branch, expires, issued_by: by } = grant;
    if (typeof branch === "string" && branch.trim() !== "") made.branch = cut(redact(branch), MOVE_TEXT.branch);
    if (typeof expires === "string" && ISO.test(expires)) made.expires = expires;
    // A renewal is the same grant given more time: `issued_by` still names the issuance.
    if (action !== "task.renew" && typeof by === "string" && by.trim() !== "") made.recorded_by = cut(redact(by), 100);
  }
  if (action === "task.hand_in" && typeof answer.note_kept === "boolean") made.note_kept = answer.note_kept;
  return made;
}
