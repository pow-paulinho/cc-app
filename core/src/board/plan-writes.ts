// The writes of plans (CC-39): what the app sends a board's plans once a person confirmed it,
// behind Touch ID or the Mac's password, one at a time, as every write (writes.ts). Each is a
// row of the one table, WRITES, which spreads PLAN_WRITES at its end: an action's typed fields
// mapped to exactly one request under /v1/<tenant>/<repo>/ (pow/commitcycle
// apps/api/src/routes/plans.ts):
//
//   plan.create          POST plans                      {"markdown", "title"?, "state": "draft"}
//   plan.change          PUT plans/<plan>                {"base_rev", "title", "body", "note"?}
//   plan.propose         POST plans/<plan>/proposals     {"text"}
//   plan.link            PUT tasks/<task>/plan           {"plan": "P-n#item" | "P-n"}
//   plan.unlink          PUT tasks/<task>/plan           {"plan": null}
//
// which the board takes from a machine key: a new plan made by one is a draft until a person
// activates it, and the body says so too; a change of a draft (an active plan's is a person's,
// 403); a proposal; a task linked, moved or taken out, unless it is held or its work is
// finished (a person's call, 403). The board records whoever paired the key. And a person's,
// with the session of the person signed in on this Mac (CC-37), never the machine key:
//
//   plan.change.person   PUT plans/<plan>                {"base_rev", "title", "body", "note"?, "decisions"?}
//   plan.activate        POST plans/<plan>/activate      {"base_rev"}
//   plan.close           POST plans/<plan>/close         {"outcome", "summary"?}
//   plan.exit            PUT plans/<plan>/exit/<phase>/<hash> {"checked"}
//   plan.decide          PUT plans/<plan>/proposals/<n>  {"decision", "reason"?}
//   plan.confirm         PUT tasks/<task>/plan           {"confirm": true}
//   plan.link.person     PUT tasks/<task>/plan           {"plan": "P-n#item" | "P-n"}
//   plan.unlink.person   PUT tasks/<task>/plan           {"plan": null}
//
// A change is previewed first: PREVIEWS holds the same request with `"preview": true`, which
// the board answers with what the change does to the plan and to each task, and writes
// nothing (routes/plans.ts:316-351). Until this core holds a person's session, a person's
// write is not sent (writes.ts).
//
// The app writes no plan text: every text here is what the person wrote, sent as it is,
// within the board's own limits (PLAN_LIMITS), never cut.

import { PLAN_CONSEQUENCES, PLAN_LIMITS, PLAN_OUTCOMES, PREVIEW_ACTIONS, PREVIEW_ROWS, PREVIEW_TEXT, PROPOSAL_DECISIONS, STAGE_GATES, VIEW_TEXT, WRITE_FAILED_ROWS } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { redact } from "../runtime/index.ts";
import { plainId } from "./page-view.ts";
import { line } from "./view.ts";
import type { WriteAction, WriteOutcome, WriteRequest } from "./writes.ts";

export type PlanWriteAction = Extract<WriteAction, `plan.${string}`>;
export type PreviewAction = (typeof PREVIEW_ACTIONS)[number];
type Consequence = (typeof PLAN_CONSEQUENCES)[number];

/** A plan's body as the board takes a change (plans.ts, normalizeBody): a phase or an item without a key is new. */
export type PlanBodyFields = {
  goal?: string;
  stage_gate: (typeof STAGE_GATES)[number];
  not_yet: string[];
  phases: {
    key?: string;
    title: string;
    goal?: string;
    exit: string[];
    not_yet: string[];
    items: { key?: string; text: string; consumer?: string }[];
  }[];
};
type ChangeFields = { plan: string; base_rev: number; title: string; body: PlanBodyFields; note?: string };
type Decision = { task: string; do: Consequence; to?: string };
type LinkFields = { task: string; plan: string; item?: string };

/** The board's reference to a plan, or to one of its items: `P-3`, `P-3#5`. */
const ref = (fields: LinkFields) => (fields.item === undefined ? fields.plan : `${fields.plan}#${fields.item}`);

/** A change as the board takes it: the revision it was made against, the title, the body, and why. */
function changeBody(fields: ChangeFields): Record<string, unknown> {
  const body: Record<string, unknown> = { base_rev: fields.base_rev, title: fields.title, body: fields.body };
  if (fields.note !== undefined) body.note = fields.note;
  return body;
}

/**
 * Every write of plans, by action: WRITES spreads it, and a test pins it whole. Each names
 * the credential its request carries.
 */
export const PLAN_WRITES = {
  /** A new plan from the Markdown the person wrote, a draft until a person activates it. */
  "plan.create": (fields: { markdown: string; title?: string }): WriteRequest => ({
    method: "POST",
    path: "plans",
    body: fields.title === undefined ? { markdown: fields.markdown, state: "draft" } : { markdown: fields.markdown, title: fields.title, state: "draft" },
    credential: "machine",
  }),
  /** A change to a draft, against the revision the person read. */
  "plan.change": (fields: ChangeFields): WriteRequest => ({
    method: "PUT",
    path: `plans/${fields.plan}`,
    body: changeBody(fields),
    credential: "machine",
  }),
  /** A proposal to change the plan, in the person's words. */
  "plan.propose": (fields: { plan: string; text: string }): WriteRequest => ({
    method: "POST",
    path: `plans/${fields.plan}/proposals`,
    body: { text: fields.text },
    credential: "machine",
  }),
  /** A task put on a plan's item, or on the plan as unplanned work. */
  "plan.link": (fields: LinkFields): WriteRequest => ({
    method: "PUT",
    path: `tasks/${fields.task}/plan`,
    body: { plan: ref(fields) },
    credential: "machine",
  }),
  /** A task taken out of its plan. */
  "plan.unlink": (fields: { task: string }): WriteRequest => ({
    method: "PUT",
    path: `tasks/${fields.task}/plan`,
    body: { plan: null },
    credential: "machine",
  }),
  /** A change to an active plan or a draft, with what the person chose for each task it touches. */
  "plan.change.person": (fields: ChangeFields & { decisions?: Decision[] }): WriteRequest => {
    const body = changeBody(fields);
    if (fields.decisions !== undefined && fields.decisions.length > 0) {
      body.decisions = Object.fromEntries(
        fields.decisions.map((decision) => [decision.task, decision.do === "move" ? { do: "move", to: decision.to } : decision.do]),
      );
    }
    return { method: "PUT", path: `plans/${fields.plan}`, body, credential: "person" };
  },
  /** A draft made the plan, as the revision the person read. */
  "plan.activate": (fields: { plan: string; base_rev: number }): WriteRequest => ({
    method: "POST",
    path: `plans/${fields.plan}/activate`,
    body: { base_rev: fields.base_rev },
    credential: "person",
  }),
  /** The plan closed, achieved or abandoned, with what the person wrote of it. */
  "plan.close": (fields: { plan: string; outcome: (typeof PLAN_OUTCOMES)[number]; summary?: string }): WriteRequest => ({
    method: "POST",
    path: `plans/${fields.plan}/close`,
    body: fields.summary === undefined ? { outcome: fields.outcome } : { outcome: fields.outcome, summary: fields.summary },
    credential: "person",
  }),
  /** An exit criterion of a phase checked, or checked no more. */
  "plan.exit": (fields: { plan: string; phase: string; hash: string; checked: boolean }): WriteRequest => ({
    method: "PUT",
    path: `plans/${fields.plan}/exit/${fields.phase}/${fields.hash}`,
    body: { checked: fields.checked },
    credential: "person",
  }),
  /** A proposal accepted, or rejected with why. */
  "plan.decide": (fields: { plan: string; proposal: number; decision: (typeof PROPOSAL_DECISIONS)[number]; reason?: string }): WriteRequest => ({
    method: "PUT",
    path: `plans/${fields.plan}/proposals/${fields.proposal}`,
    body: fields.reason === undefined ? { decision: fields.decision } : { decision: fields.decision, reason: fields.reason },
    credential: "person",
  }),
  /** Finished work said to satisfy its item as it reads now. */
  "plan.confirm": (fields: { task: string }): WriteRequest => ({
    method: "PUT",
    path: `tasks/${fields.task}/plan`,
    body: { confirm: true },
    credential: "person",
  }),
  /** A task put on an item or on the plan by a person: a hold settled, finished work placed. */
  "plan.link.person": (fields: LinkFields): WriteRequest => ({
    method: "PUT",
    path: `tasks/${fields.task}/plan`,
    body: { plan: ref(fields) },
    credential: "person",
  }),
  /** A task taken out of its plan by a person: a hold settled that way. */
  "plan.unlink.person": (fields: { task: string }): WriteRequest => ({
    method: "PUT",
    path: `tasks/${fields.task}/plan`,
    body: { plan: null },
    credential: "person",
  }),
} as const satisfies Record<PlanWriteAction, (fields: never) => WriteRequest>;

/** A change previewed: the same request as the change, with `preview: true`, which the board writes nothing for. */
export const PREVIEWS = {
  "plan.change": (fields: ChangeFields): WriteRequest => ({
    ...PLAN_WRITES["plan.change"](fields),
    body: { base_rev: fields.base_rev, title: fields.title, body: fields.body, preview: true },
  }),
  "plan.change.person": (fields: ChangeFields): WriteRequest => ({
    ...PLAN_WRITES["plan.change.person"](fields),
    body: { base_rev: fields.base_rev, title: fields.title, body: fields.body, preview: true },
  }),
} as const satisfies Record<PreviewAction, (fields: never) => WriteRequest>;

export function isPlanWrite(action: WriteAction): action is PlanWriteAction {
  return action.startsWith("plan.");
}

export function isPreviewAction(action: unknown): action is PreviewAction {
  return typeof action === "string" && (PREVIEW_ACTIONS as readonly string[]).includes(action);
}

// --- The fields, checked again: the path is built from them, and the body is them --------

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const id = (value: unknown): value is string => typeof value === "string" && plainId(value);
const planId = (value: unknown): value is string => typeof value === "string" && /^P-[0-9]{1,15}$/.test(value);
const key = (value: unknown): value is string => typeof value === "string" && /^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$/.test(value);
const revision = (value: unknown): value is number => typeof value === "number" && Number.isSafeInteger(value) && value >= 1;
/** Text a person wrote, something in it, within the board's limit. */
const said = (value: unknown, max: number): value is string => typeof value === "string" && value.trim() !== "" && value.length <= max;
/** Text that may be empty, within the limit. */
const text = (value: unknown, max: number): value is string => typeof value === "string" && value.length <= max;
const texts = (value: unknown, max: number, rows: number): value is string[] =>
  Array.isArray(value) && value.length <= rows && value.every((entry) => said(entry, max));

/** A body as a change carries it, checked whole against the board's limits; null for anything else. */
function bodyOf(value: unknown): PlanBodyFields | null {
  if (!isObject(value)) return null;
  const { goal, stage_gate: gate, not_yet: notYet, phases } = value;
  if (goal !== undefined && !text(goal, PLAN_LIMITS.goal)) return null;
  if (gate !== "advise" && gate !== "enforce") return null;
  if (!texts(notYet, PLAN_LIMITS.text, PLAN_LIMITS.not_yet_per_phase)) return null;
  if (!Array.isArray(phases) || phases.length > PLAN_LIMITS.phases) return null;
  const body: PlanBodyFields = { stage_gate: gate, not_yet: notYet, phases: [] };
  if (goal !== undefined) body.goal = goal;
  let items = 0;
  for (const phase of phases) {
    if (!isObject(phase)) return null;
    if (phase.key !== undefined && !key(phase.key)) return null;
    if (!said(phase.title, PLAN_LIMITS.title)) return null;
    if (phase.goal !== undefined && !text(phase.goal, PLAN_LIMITS.goal)) return null;
    if (!texts(phase.exit, PLAN_LIMITS.text, PLAN_LIMITS.exit_per_phase)) return null;
    if (!texts(phase.not_yet, PLAN_LIMITS.text, PLAN_LIMITS.not_yet_per_phase)) return null;
    if (!Array.isArray(phase.items) || phase.items.length > PLAN_LIMITS.items_per_phase) return null;
    items += phase.items.length;
    if (items > PLAN_LIMITS.items) return null;
    const kept: PlanBodyFields["phases"][number] = { title: phase.title, exit: phase.exit, not_yet: phase.not_yet, items: [] };
    if (phase.key !== undefined) kept.key = phase.key;
    if (phase.goal !== undefined) kept.goal = phase.goal;
    for (const item of phase.items) {
      if (!isObject(item)) return null;
      if (item.key !== undefined && !key(item.key)) return null;
      if (!said(item.text, PLAN_LIMITS.text)) return null;
      if (item.consumer !== undefined && !said(item.consumer, PLAN_LIMITS.text)) return null;
      const one: PlanBodyFields["phases"][number]["items"][number] = { text: item.text };
      if (item.key !== undefined) one.key = item.key;
      if (item.consumer !== undefined) one.consumer = item.consumer;
      kept.items.push(one);
    }
    body.phases.push(kept);
  }
  return body;
}

/** A change's fields, checked: the plan, the revision it was made against, the title and the body. */
function changeOf(fields: Record<string, unknown>): ChangeFields | null {
  const { plan, base_rev: base, title, body, note } = fields;
  if (!planId(plan) || !revision(base) || !said(title, PLAN_LIMITS.title)) return null;
  if (note !== undefined && !text(note, PLAN_LIMITS.note)) return null;
  const checked = bodyOf(body);
  if (!checked) return null;
  return note === undefined ? { plan, base_rev: base, title, body: checked } : { plan, base_rev: base, title, body: checked, note };
}

function linkOf(fields: Record<string, unknown>): LinkFields | null {
  const { task, plan, item } = fields;
  if (!id(task) || !planId(plan) || (item !== undefined && !key(item))) return null;
  return item === undefined ? { task, plan } : { task, plan, item };
}

/** A plan write's fields, checked again here; null for fields the table does not take. */
export function planRequest(action: PlanWriteAction, fields: Record<string, unknown>): WriteRequest | null {
  switch (action) {
    case "plan.create": {
      const { markdown, title } = fields;
      if (!said(markdown, PLAN_LIMITS.markdown) || (title !== undefined && !said(title, PLAN_LIMITS.title))) return null;
      return PLAN_WRITES["plan.create"](title === undefined ? { markdown } : { markdown, title });
    }
    case "plan.change": {
      const change = changeOf(fields);
      return change && PLAN_WRITES["plan.change"](change);
    }
    case "plan.propose": {
      const { plan, text: proposal } = fields;
      return planId(plan) && said(proposal, PLAN_LIMITS.note) ? PLAN_WRITES["plan.propose"]({ plan, text: proposal }) : null;
    }
    case "plan.link":
    case "plan.link.person": {
      const link = linkOf(fields);
      return link && PLAN_WRITES[action](link);
    }
    case "plan.unlink":
    case "plan.unlink.person":
    case "plan.confirm": {
      const { task } = fields;
      return id(task) ? PLAN_WRITES[action]({ task }) : null;
    }
    case "plan.change.person": {
      const change = changeOf(fields);
      if (!change) return null;
      const { decisions } = fields;
      if (decisions === undefined) return PLAN_WRITES["plan.change.person"](change);
      if (!Array.isArray(decisions) || decisions.length > PLAN_LIMITS.items) return null;
      const chosen: Decision[] = [];
      for (const decision of decisions) {
        if (!isObject(decision) || !id(decision.task)) return null;
        const what = decision.do;
        if (typeof what !== "string" || !(PLAN_CONSEQUENCES as readonly string[]).includes(what)) return null;
        // A move names the item it moves to, and only a move does.
        if ((what === "move") !== (decision.to !== undefined) || (decision.to !== undefined && !key(decision.to))) return null;
        if (chosen.some((other) => other.task === decision.task)) return null;
        chosen.push(what === "move" ? { task: decision.task, do: "move", to: decision.to as string } : { task: decision.task, do: what as Consequence });
      }
      return PLAN_WRITES["plan.change.person"]({ ...change, decisions: chosen });
    }
    case "plan.activate": {
      const { plan, base_rev: base } = fields;
      return planId(plan) && revision(base) ? PLAN_WRITES["plan.activate"]({ plan, base_rev: base }) : null;
    }
    case "plan.close": {
      const { plan, outcome, summary } = fields;
      if (!planId(plan) || (outcome !== "achieved" && outcome !== "abandoned")) return null;
      if (summary !== undefined && !said(summary, PLAN_LIMITS.note)) return null;
      return PLAN_WRITES["plan.close"](summary === undefined ? { plan, outcome } : { plan, outcome, summary });
    }
    case "plan.exit": {
      const { plan, phase, hash, checked } = fields;
      if (!planId(plan) || !key(phase) || typeof hash !== "string" || !/^[0-9a-f]{32}$/.test(hash) || typeof checked !== "boolean") return null;
      return PLAN_WRITES["plan.exit"]({ plan, phase, hash, checked });
    }
    case "plan.decide": {
      const { plan, proposal, decision, reason } = fields;
      if (!planId(plan) || !revision(proposal) || (decision !== "accept" && decision !== "reject")) return null;
      if (reason !== undefined && !said(reason, PLAN_LIMITS.note)) return null;
      return PLAN_WRITES["plan.decide"](reason === undefined ? { plan, proposal, decision } : { plan, proposal, decision, reason });
    }
  }
}

/** A preview's fields, checked as the change's are. */
export function previewRequest(action: PreviewAction, fields: unknown): WriteRequest | null {
  if (!isObject(fields)) return null;
  const change = changeOf(fields);
  // A preview carries no note and no decisions: the board previews the body alone.
  if (!change || change.note !== undefined || fields.decisions !== undefined) return null;
  return PREVIEWS[action](change);
}

// --- What the board answers ---------------------------------------------------------------

/** The plan an answer carries, `{"plan": {"id": "P-3", "rev": 2, …}}`, when its id is a plan's. */
function planOf(answer: Record<string, unknown>): { id: string; rev?: number; created_by?: unknown } | null {
  const plan = answer.plan;
  if (!isObject(plan) || !planId(plan.id)) return null;
  return { id: plan.id, rev: revision(plan.rev) ? plan.rev : undefined, created_by: plan.created_by };
}

const person = (value: unknown) => (typeof value === "string" && value.trim() !== "" ? cut(redact(value.trim()), 100) : undefined);

type Done = Extract<WriteOutcome, { status: "done" }>;

/** The task an answer carries, `{"task": {"id": …}}`. */
function taskOf(answer: Record<string, unknown>): string | null {
  const task = answer.task;
  return isObject(task) && id(task.id) ? task.id : null;
}

/** The proposal an answer carries, `{"proposal": {"n": …}}`, and the name the board recorded on it. */
function proposalOf(answer: Record<string, unknown>, recorded: "author" | "decided_by"): Done | null {
  const proposal = answer.proposal;
  if (!isObject(proposal) || !revision(proposal.n)) return null;
  const done: Done = { status: "done", proposal: proposal.n };
  const by = person(proposal[recorded]);
  if (by !== undefined) done.recorded_by = by;
  return done;
}

/** A plan write's done answer, from the shape its route gives (routes/plans.ts); null: a shape this app cannot read. */
export function planDone(action: PlanWriteAction, answer: Record<string, unknown>): WriteOutcome | null {
  switch (action) {
    // 201 {plan, linked, skipped, asides}: the board records whoever paired the key as who made it.
    case "plan.create": {
      const plan = planOf(answer);
      if (!plan) return null;
      const done: Done = { status: "done", plan: plan.id };
      if (plan.rev !== undefined) done.rev = plan.rev;
      const by = person(plan.created_by);
      if (by !== undefined) done.recorded_by = by;
      return done;
    }
    // 200 {plan, diff, impact, applied}, or {plan, unchanged: true}.
    case "plan.change":
    case "plan.change.person": {
      const plan = planOf(answer);
      if (!plan) return null;
      const done: Done = { status: "done", plan: plan.id };
      if (plan.rev !== undefined) done.rev = plan.rev;
      const failed = (Array.isArray(answer.applied) ? answer.applied : [])
        .filter((entry): entry is Record<string, unknown> => isObject(entry) && id(entry.task_id) && typeof entry.failed === "string" && entry.failed !== "")
        .slice(0, WRITE_FAILED_ROWS)
        .map((entry) => ({ task_id: entry.task_id as string, message: line(entry.failed, 500) ?? "" }));
      if (failed.length > 0) done.failed = failed;
      return done;
    }
    // 201 {proposal}: whoever paired the key, as its author.
    case "plan.propose":
      return proposalOf(answer, "author");
    // 200 {proposal}: the person who decided it.
    case "plan.decide":
      return proposalOf(answer, "decided_by");
    // 200 {task}.
    case "plan.link":
    case "plan.unlink":
    case "plan.confirm":
    case "plan.link.person":
    case "plan.unlink.person": {
      const task = taskOf(answer);
      return task === null ? null : { status: "done", task };
    }
    // 200 {plan, bound}, {plan, released} and {plan}.
    case "plan.activate":
    case "plan.close":
    case "plan.exit": {
      const plan = planOf(answer);
      if (!plan) return null;
      const done: Done = { status: "done", plan: plan.id };
      if (plan.rev !== undefined) done.rev = plan.rev;
      return done;
    }
  }
}

/** One line of what a change does to the plan, as the preview answers it. */
export type ChangeLine = {
  what: string;
  key?: string;
  phase?: string;
  text?: string;
  before?: string;
  after?: string;
};

/** A task a change touches, and the board's choices for it. */
export type ImpactRow = {
  task_id: string;
  title: string;
  state: string;
  item: string;
  why: "removed" | "changed";
  before: string;
  after?: string;
  options: Consequence[];
  default: Consequence;
};

/** What a previewed change does, or that it changes nothing. */
export type PreviewAnswer =
  | { status: "preview"; rev: number; changes: { rows: ChangeLine[]; left_out: number }; impact: { rows: ImpactRow[]; left_out: number } }
  | { status: "unchanged" };

const previewLine = (value: unknown) => line(value, PREVIEW_TEXT.line) || undefined;
const capped = <T>(list: T[], max: number) => ({ rows: list.slice(0, max), left_out: Math.max(list.length - max, 0) });

/**
 * What the board's preview says (routes/plans.ts:349-351): its diff (plans.ts, PlanDiff) as a
 * line for each change, in the order the console reads them, and each task it touches with
 * its choices; or, for a body the plan already has, that nothing changes. Null: a shape this
 * app cannot read.
 */
export function previewOf(answer: Record<string, unknown>): PreviewAnswer | null {
  if (answer.unchanged === true) return { status: "unchanged" };
  const { diff, impact, rev } = answer;
  if (!isObject(diff) || !Array.isArray(impact) || !revision(rev)) return null;
  const changes: ChangeLine[] = [];
  const add = (what: string, fields: Omit<ChangeLine, "what">) => {
    const row: ChangeLine = { what };
    for (const [name, value] of Object.entries(fields)) {
      if (value !== undefined) (row as Record<string, unknown>)[name] = value;
    }
    changes.push(row);
  };
  const pair = (value: unknown) => (isObject(value) ? value : null);
  const title = pair(diff.title);
  if (title) add("title", { before: previewLine(title.before), after: previewLine(title.after) });
  const goal = pair(diff.goal);
  if (goal) add("goal", { before: previewLine(goal.before), after: previewLine(goal.after) });
  const gate = pair(diff.stage_gate);
  if (gate) add("stage_gate", { before: previewLine(gate.before), after: previewLine(gate.after) });
  const list = (value: unknown) => (Array.isArray(value) ? value.filter(isObject) : []);
  const itemKey = (value: unknown) => (key(value) ? value : undefined);
  for (const item of list(diff.added)) add("item_added", { key: itemKey(item.key), phase: previewLine(item.phase), text: previewLine(item.text) });
  for (const item of list(diff.removed)) add("item_removed", { key: itemKey(item.key), phase: previewLine(item.phase), text: previewLine(item.text) });
  for (const item of list(diff.changed)) {
    add("item_changed", { key: itemKey(item.key), phase: previewLine(item.phase), before: previewLine(item.before), after: previewLine(item.after) });
  }
  for (const item of list(diff.moved)) {
    add("item_moved", { key: itemKey(item.key), text: previewLine(item.text), before: previewLine(item.from), after: previewLine(item.to) });
  }
  const phases = pair(diff.phases);
  const names = (value: unknown) => (Array.isArray(value) ? value : []);
  for (const name of names(phases?.added)) add("phase_added", { text: previewLine(name) });
  for (const name of names(phases?.removed)) add("phase_removed", { text: previewLine(name) });
  for (const renamed of list(phases?.renamed)) add("phase_renamed", { key: itemKey(renamed.key), before: previewLine(renamed.before), after: previewLine(renamed.after) });
  for (const [field, what] of [
    ["exit", "exit"],
    ["not_yet", "not_yet"],
  ] as const) {
    const lists = pair(diff[field]);
    for (const entry of list(lists?.added)) add(`${what}_added`, { phase: previewLine(entry.phase), text: previewLine(entry.text) });
    for (const entry of list(lists?.removed)) add(`${what}_removed`, { phase: previewLine(entry.phase), text: previewLine(entry.text) });
  }
  const planNotYet = pair(diff.plan_not_yet);
  for (const entry of names(planNotYet?.added)) add("plan_not_yet_added", { text: previewLine(entry) });
  for (const entry of names(planNotYet?.removed)) add("plan_not_yet_removed", { text: previewLine(entry) });

  const consequence = (value: unknown): value is Consequence => typeof value === "string" && (PLAN_CONSEQUENCES as readonly string[]).includes(value);
  const rows: ImpactRow[] = [];
  for (const entry of impact) {
    if (!isObject(entry) || !id(entry.task_id) || !key(entry.item) || !consequence(entry.default)) continue;
    const options = (Array.isArray(entry.options) ? entry.options : []).filter(consequence);
    if (options.length === 0 || !options.includes(entry.default)) continue;
    const row: ImpactRow = {
      task_id: entry.task_id,
      title: line(entry.title, VIEW_TEXT.title) ?? "",
      state: line(entry.state, 100) ?? "",
      item: entry.item,
      why: entry.why === "removed" ? "removed" : "changed",
      before: previewLine(entry.before) ?? "",
      options: [...new Set(options)],
      default: entry.default,
    };
    const after = previewLine(entry.after);
    if (after !== undefined) row.after = after;
    rows.push(row);
  }
  return { status: "preview", rev, changes: capped(changes, PREVIEW_ROWS.changes), impact: capped(rows, PREVIEW_ROWS.impact) };
}

// --- A plan's body, whole, for a person to change (plan.body) ----------------------------

/** A plan as plan.body answers it: its revision, its state, its title, and its body with every key. */
export type PlanBodyAnswer = {
  rev: number;
  state: "draft" | "active" | "closed";
  title: string;
  body: Required<Pick<PlanBodyFields, "stage_gate" | "not_yet">> & {
    goal?: string;
    phases: { key: string; title: string; goal?: string; exit: string[]; not_yet: string[]; items: { key: string; text: string; consumer?: string }[] }[];
  };
};

/**
 * A plan's body as GET plans/<id> gives it in its computed view (plans.ts, planView), whole:
 * each text as the board holds it, within the board's own limits, so that the body the person
 * changes and sends back changes only what they changed. A text past those limits, or one
 * the core would redact, is never cut nor changed: the answer is "refused" (the string), and
 * the person changes that plan in the console. Null: a shape this app cannot read.
 */
export function planBodyOf(body: unknown, plan: string): PlanBodyAnswer | "refused" | null {
  if (!isObject(body) || !isObject(body.plan) || body.plan.id !== plan) return null;
  const view = body.plan;
  const state = view.state;
  if ((state !== "draft" && state !== "active" && state !== "closed") || !revision(view.rev)) return null;
  // The board's own text, as it is: a key-shaped text the core would redact, or one past the board's limits, is refused.
  const whole = (value: unknown, max: number): value is string => typeof value === "string" && value.length <= max && redact(value) === value;
  const optional = (value: unknown, max: number) => value === null || value === undefined || value === "" || whole(value, max);
  const lines = (value: unknown, max: number, rows: number): value is string[] =>
    Array.isArray(value) && value.length <= rows && value.every((entry) => whole(entry, max) && entry.trim() !== "");
  if (!whole(view.title, PLAN_LIMITS.title) || view.title.trim() === "") return "refused";
  if (!optional(view.goal, PLAN_LIMITS.goal)) return "refused";
  const notYet = view.not_yet ?? [];
  if (!lines(notYet, PLAN_LIMITS.text, PLAN_LIMITS.not_yet_per_phase)) return "refused";
  if (!Array.isArray(view.phases) || view.phases.length > PLAN_LIMITS.phases) return "refused";
  const answer: PlanBodyAnswer = {
    rev: view.rev,
    state,
    title: view.title,
    body: { stage_gate: view.stage_gate === "enforce" ? "enforce" : "advise", not_yet: notYet, phases: [] },
  };
  if (typeof view.goal === "string" && view.goal !== "") answer.body.goal = view.goal;
  let items = 0;
  for (const phase of view.phases) {
    if (!isObject(phase) || !key(phase.key) || !whole(phase.title, PLAN_LIMITS.title) || phase.title.trim() === "") return "refused";
    if (!optional(phase.goal, PLAN_LIMITS.goal)) return "refused";
    const exit = (Array.isArray(phase.exit) ? phase.exit : []).map((criterion) => (isObject(criterion) ? criterion.text : criterion));
    const phaseNotYet = phase.not_yet ?? [];
    if (!lines(exit, PLAN_LIMITS.text, PLAN_LIMITS.exit_per_phase) || !lines(phaseNotYet, PLAN_LIMITS.text, PLAN_LIMITS.not_yet_per_phase)) {
      return "refused";
    }
    if (!Array.isArray(phase.items) || phase.items.length > PLAN_LIMITS.items_per_phase) return "refused";
    items += phase.items.length;
    if (items > PLAN_LIMITS.items) return "refused";
    const kept: PlanBodyAnswer["body"]["phases"][number] = { key: phase.key, title: phase.title, exit, not_yet: phaseNotYet, items: [] };
    if (typeof phase.goal === "string" && phase.goal !== "") kept.goal = phase.goal;
    for (const item of phase.items) {
      if (!isObject(item) || !key(item.key) || !whole(item.text, PLAN_LIMITS.text) || item.text.trim() === "") return "refused";
      if (!optional(item.consumer, PLAN_LIMITS.text)) return "refused";
      const one: PlanBodyAnswer["body"]["phases"][number]["items"][number] = { key: item.key, text: item.text };
      if (typeof item.consumer === "string" && item.consumer !== "") one.consumer = item.consumer;
      kept.items.push(one);
    }
    answer.body.phases.push(kept);
  }
  return answer;
}
