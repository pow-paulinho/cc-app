// The stub board's plan writes (CC-39): the routes of pow/commitcycle
// apps/api/src/routes/plans.ts a paired machine reaches, with the board's own words for each
// refusal, enough of plan-import.ts to read a plan from Markdown, and plans.ts's diff for a
// preview. A plan the stub holds keeps its body here, beside the board's facts; after each
// write its computed view (planViews) and its summary (plans) are written again from it, as
// the board's next GET would read them.
//
// The stub holds only machine keys, so every person's route answers as the board answers a
// machine: 403, in its words. A draft has no work to protect, so a change's impact is always
// empty here, as the board's is for a draft; an active plan's change is a person's.

import { createHash } from "node:crypto";
import type { BoardFacts, Queued, StubPlan, StubTask } from "./stub-board.ts";

type Item = { key: string; text: string; consumer: string | null };
type Phase = { key: string; title: string; goal: string | null; exit: string[]; not_yet: string[]; items: Item[] };
type Body = { goal: string | null; stage_gate: "advise" | "enforce"; phases: Phase[]; not_yet: string[]; next_key: number; next_phase: number };
type Proposal = {
  n: number;
  plan_id: string;
  task_id: string | null;
  item_key: string | null;
  kind: "note";
  text: string;
  author: string;
  at: string;
  state: "open" | "accepted" | "rejected";
  decided_by: string | null;
  decided_at: string | null;
  reason: string | null;
  rev: number | null;
};
type Held = { id: string; title: string; rev: number; state: "draft" | "active" | "closed"; body: Body; created_by: string; revisions: { rev: number; title: string; body: Body }[] };
type Plans = { plans: Map<string, Held>; proposals: Proposal[] };

/** routes/plans.ts:33, word for word. */
export const PERSON_ONLY =
  "Changing a plan is a person’s act — sign in to do it. An agent can propose a change to an active plan or a draft (POST plans/:id/proposals).";
const PLAN_LIMITS = { title: 200, goal: 4000, text: 600, phases: 30, itemsPerPhase: 100, items: 300, exitPerPhase: 30, notYetPerPhase: 30, note: 2000 };
const PLAN_MARKDOWN_MAX = 200_000;

const held = new WeakMap<BoardFacts, Plans>();
const squash = (s: string) => s.replace(/\s+/g, " ").trim();
const str = (v: unknown) => (typeof v === "string" ? squash(v) : "");
const optStr = (v: unknown) => (typeof v === "string" && squash(v) ? v.trim() : null);
const strList = (v: unknown, max: number) =>
  (Array.isArray(v) ? v : [])
    .map(str)
    .filter(Boolean)
    .filter((s, i, a) => a.indexOf(s) === i)
    .slice(0, max);
/** plans.ts:147, `textHash`. */
export const textHash = (text: string) => createHash("sha256").update(squash(text)).digest("hex").slice(0, 32);
const bad = (error: string, status = 400): Queued => ({ status, body: { error } });

/** The plans the stub holds for a board: those the facts name, their bodies read from each view the first time. */
function plansOf(facts: BoardFacts): Plans {
  let plans = held.get(facts);
  if (!plans) {
    plans = { plans: new Map(), proposals: [] };
    held.set(facts, plans);
  }
  for (const [id, view] of facts.planViews) {
    if (plans.plans.has(id)) continue;
    const summary = facts.plans.find((plan) => plan.id === id);
    const phases = (Array.isArray(view.phases) ? view.phases : []).map((raw, i): Phase => {
      const phase = raw as Record<string, unknown>;
      return {
        key: typeof phase.key === "string" ? phase.key : `f${i + 1}`,
        title: str(phase.title) || str(phase.heading) || `Phase ${i + 1}`,
        goal: optStr(phase.goal),
        exit: (Array.isArray(phase.exit) ? phase.exit : []).map((exit) => str((exit as { text?: unknown }).text)).filter(Boolean),
        not_yet: strList(phase.not_yet, PLAN_LIMITS.notYetPerPhase),
        items: (Array.isArray(phase.items) ? phase.items : []).map((item) => {
          const it = item as Record<string, unknown>;
          return { key: String(it.key), text: str(it.text), consumer: optStr(it.consumer) };
        }),
      };
    });
    const numbers = phases.flatMap((phase) => phase.items.map((item) => Number(item.key))).filter(Number.isInteger);
    const body: Body = {
      goal: optStr(view.goal),
      stage_gate: view.stage_gate === "enforce" ? "enforce" : "advise",
      phases,
      not_yet: strList(view.not_yet, PLAN_LIMITS.notYetPerPhase),
      next_key: Math.max(0, ...numbers) + 1,
      next_phase: phases.length + 1,
    };
    const rev = typeof view.rev === "number" ? view.rev : (summary?.rev ?? 1);
    const title = str(view.title) || summary?.title || id;
    plans.plans.set(id, {
      id,
      title,
      rev,
      state: (view.state as Held["state"]) ?? summary?.state ?? "active",
      body,
      created_by: typeof view.created_by === "string" ? view.created_by : "owner@example.com",
      revisions: [{ rev, title, body }],
    });
  }
  return plans;
}

/** plans.ts:176, `normalizeBody`, with its words. */
function normalizeBody(input: unknown, prev: Body | null): { ok: true; body: Body } | { ok: false; error: string } {
  if (!input || typeof input !== "object" || Array.isArray(input)) return { ok: false, error: '"body" must be an object with "phases"' };
  const raw = input as Record<string, unknown>;
  const phasesIn = Array.isArray(raw.phases) ? raw.phases : null;
  if (!phasesIn) return { ok: false, error: '"phases" must be a list' };
  if (phasesIn.length > PLAN_LIMITS.phases) return { ok: false, error: `a plan has at most ${PLAN_LIMITS.phases} phases` };
  const known = new Set<string>();
  for (const p of prev?.phases ?? []) {
    known.add(p.key);
    for (const i of p.items) known.add(i.key);
  }
  let nextItem = Math.max(prev?.next_key ?? 1, 1);
  let nextPhase = Math.max(prev?.next_phase ?? 1, 1);
  const seen = new Set<string>();
  const keyFor = (v: unknown, kind: "phase" | "item"): string | { error: string } => {
    if (v === undefined || v === null || v === "") return kind === "phase" ? `f${nextPhase++}` : String(nextItem++);
    const k = String(v);
    if (!known.has(k)) return { error: `key "${k}" is not in this plan — leave the key out to add something new` };
    if (seen.has(k)) return { error: `key "${k}" appears twice` };
    return k;
  };
  const phases: Phase[] = [];
  let total = 0;
  for (const [pi, praw] of phasesIn.entries()) {
    if (!praw || typeof praw !== "object") return { ok: false, error: `phase ${pi + 1} must be an object` };
    const p = praw as Record<string, unknown>;
    const title = str(p.title);
    if (!title) return { ok: false, error: `phase ${pi + 1} needs a title` };
    if (title.length > PLAN_LIMITS.title) return { ok: false, error: `phase ${pi + 1}'s title is longer than ${PLAN_LIMITS.title} characters` };
    const pk = keyFor(p.key, "phase");
    if (typeof pk !== "string") return { ok: false, error: pk.error };
    seen.add(pk);
    const itemsIn = Array.isArray(p.items) ? p.items : [];
    if (itemsIn.length > PLAN_LIMITS.itemsPerPhase) return { ok: false, error: `phase "${title}" has more than ${PLAN_LIMITS.itemsPerPhase} items` };
    const items: Item[] = [];
    for (const [ii, iraw] of itemsIn.entries()) {
      const i = (typeof iraw === "string" ? { text: iraw } : iraw) as Record<string, unknown> | null;
      const text = str(i?.text);
      if (!text) return { ok: false, error: `item ${ii + 1} of "${title}" has no text` };
      if (text.length > PLAN_LIMITS.text) return { ok: false, error: `item ${ii + 1} of "${title}" is longer than ${PLAN_LIMITS.text} characters` };
      const ik = keyFor(i?.key, "item");
      if (typeof ik !== "string") return { ok: false, error: ik.error };
      seen.add(ik);
      const consumer = optStr(i?.consumer);
      items.push({ key: ik, text, consumer: consumer ? squash(consumer).slice(0, PLAN_LIMITS.text) : null });
    }
    total += items.length;
    if (total > PLAN_LIMITS.items) return { ok: false, error: `a plan has at most ${PLAN_LIMITS.items} items` };
    const goal = optStr(p.goal);
    phases.push({
      key: pk,
      title,
      goal: goal ? goal.slice(0, PLAN_LIMITS.goal) : null,
      exit: strList(p.exit, PLAN_LIMITS.exitPerPhase),
      not_yet: strList(p.not_yet, PLAN_LIMITS.notYetPerPhase),
      items,
    });
  }
  const goal = optStr(raw.goal);
  if (raw.not_yet !== undefined && !Array.isArray(raw.not_yet)) return { ok: false, error: '"not_yet" must be a list of lines' };
  const notYet = raw.not_yet === undefined ? [...(prev?.not_yet ?? [])] : strList(raw.not_yet, PLAN_LIMITS.notYetPerPhase);
  return {
    ok: true,
    body: { goal: goal ? goal.slice(0, PLAN_LIMITS.goal) : null, stage_gate: raw.stage_gate === "enforce" ? "enforce" : "advise", phases, not_yet: notYet, next_key: nextItem, next_phase: nextPhase },
  };
}

/**
 * Enough of plan-import.ts to read the Markdown a test sends: the first "# " heading is the
 * title, the lines under it the goal; each "## " heading a phase, its "- " bullets items, and
 * those under "### Exit" or "### Not yet" its exit criteria or what it does not do yet.
 */
function importPlan(markdown: string): { title: string; goal: string | null; phases: { title: string; items: string[]; exit: string[]; not_yet: string[] }[] } {
  let title = "";
  const goal: string[] = [];
  const phases: { title: string; items: string[]; exit: string[]; not_yet: string[] }[] = [];
  let section: "items" | "exit" | "not_yet" = "items";
  for (const raw of markdown.split("\n")) {
    const line = raw.trim();
    if (line.startsWith("# ") && !title) title = line.slice(2).trim();
    else if (line.startsWith("## ")) {
      phases.push({ title: line.slice(3).trim(), items: [], exit: [], not_yet: [] });
      section = "items";
    } else if (line.startsWith("### ")) {
      const heading = line.slice(4).trim().toLowerCase();
      section = heading === "exit" ? "exit" : heading === "not yet" ? "not_yet" : "items";
    } else if (/^[-*] /.test(line)) phases.at(-1)?.[section].push(line.slice(2).trim());
    else if (line && phases.length === 0 && title) goal.push(line);
  }
  return { title, goal: goal.length ? goal.join(" ") : null, phases };
}

/** plans.ts:282, `diffPlans`. */
function diffPlans(before: { title: string; body: Body }, after: { title: string; body: Body }) {
  const items = (b: Body) => {
    const m = new Map<string, { text: string; phase: string; phaseKey: string }>();
    for (const p of b.phases) for (const i of p.items) m.set(i.key, { text: i.text, phase: p.title, phaseKey: p.key });
    return m;
  };
  const delta = (was: string[], now: string[]) => {
    const w = new Set(was.map(squash));
    const n = new Set(now.map(squash));
    return { added: now.filter((t) => !w.has(squash(t))), removed: was.filter((t) => !n.has(squash(t))) };
  };
  const a = items(before.body);
  const z = items(after.body);
  const diff = {
    title: before.title !== after.title ? { before: before.title, after: after.title } : null,
    goal: (before.body.goal ?? null) !== (after.body.goal ?? null) ? { before: before.body.goal, after: after.body.goal } : null,
    stage_gate: before.body.stage_gate !== after.body.stage_gate ? { before: before.body.stage_gate, after: after.body.stage_gate } : null,
    added: [] as { key: string; text: string; phase: string }[],
    removed: [] as { key: string; text: string; phase: string }[],
    changed: [] as { key: string; before: string; after: string; phase: string }[],
    moved: [] as { key: string; text: string; from: string; to: string }[],
    phases: { added: [] as string[], removed: [] as string[], renamed: [] as { key: string; before: string; after: string }[] },
    exit: { added: [] as { phase: string; text: string }[], removed: [] as { phase: string; text: string }[] },
    not_yet: { added: [] as { phase: string; text: string }[], removed: [] as { phase: string; text: string }[] },
    plan_not_yet: { added: [] as string[], removed: [] as string[] },
  };
  for (const [key, was] of a) {
    const now = z.get(key);
    if (!now) {
      diff.removed.push({ key, text: was.text, phase: was.phase });
      continue;
    }
    if (squash(now.text) !== squash(was.text)) diff.changed.push({ key, before: was.text, after: now.text, phase: now.phase });
    if (now.phaseKey !== was.phaseKey) diff.moved.push({ key, text: now.text, from: was.phase, to: now.phase });
  }
  for (const [key, now] of z) if (!a.has(key)) diff.added.push({ key, text: now.text, phase: now.phase });
  const phasesA = new Map(before.body.phases.map((p) => [p.key, p]));
  const phasesZ = new Map(after.body.phases.map((p) => [p.key, p]));
  for (const [key, p] of phasesA) {
    const q = phasesZ.get(key);
    if (!q) diff.phases.removed.push(p.title);
    else if (q.title !== p.title) diff.phases.renamed.push({ key, before: p.title, after: q.title });
  }
  for (const [key, q] of phasesZ) if (!phasesA.has(key)) diff.phases.added.push(q.title);
  for (const field of ["exit", "not_yet"] as const) {
    for (const [key, q] of phasesZ) {
      const d = delta(phasesA.get(key)?.[field] ?? [], q[field]);
      for (const t of d.added) diff[field].added.push({ phase: q.title, text: t });
      for (const t of d.removed) diff[field].removed.push({ phase: q.title, text: t });
    }
    for (const [key, p] of phasesA) if (!phasesZ.has(key)) for (const t of p[field]) diff[field].removed.push({ phase: p.title, text: t });
  }
  diff.plan_not_yet = delta(before.body.not_yet, after.body.not_yet);
  return diff;
}

const blank = (v: unknown): boolean => v === null || (Array.isArray(v) ? !v.length : typeof v === "object" && Object.values(v as object).every(blank));

/** A plan's view as GET plans/<id> gives it, from its body and the tasks on it: enough of plans.ts's viewOf for the core's pages. */
function viewOf(facts: BoardFacts, plan: Held, plans: Plans): Record<string, unknown> {
  const tasks = facts.tasks.filter((task) => task.plan_id === plan.id);
  const keys = new Set(plan.body.phases.flatMap((phase) => phase.items.map((item) => item.key)));
  const itemState = (on: StubTask[]) =>
    on.length === 0 ? "unfiled" : on.some((t) => t.state === "Done") ? "declared" : on.some((t) => t.state === "In Review") ? "in_review" : on.some((t) => t.state === "In Progress") ? "in_progress" : "open";
  const phases = plan.body.phases.map((phase, i) => ({
    key: phase.key,
    title: phase.title,
    heading: `Phase ${i + 1} — ${phase.title}`,
    goal: phase.goal,
    items: phase.items.map((item) => {
      const on = tasks.filter((task) => task.plan_item === item.key);
      const hash = textHash(item.text);
      return {
        key: item.key,
        ref: `${plan.id}#${item.key}`,
        text: item.text,
        consumer: item.consumer,
        state: itemState(on),
        why: "",
        tasks: on.map((task) => ({
          task_id: task.id,
          title: task.title,
          state: task.state,
          current: task.plan_item_hash === hash,
          unbound: !task.plan_item_hash,
          hold: task.plan_hold ?? null,
          proof: null,
        })),
      };
    }),
    exit: phase.exit.map((text) => ({ text, hash: textHash(text), checked_by: null, checked_at: null })),
    not_yet: phase.not_yet,
    complete: false,
    counts: {},
  }));
  const open = plans.proposals.filter((proposal) => proposal.plan_id === plan.id && proposal.state === "open");
  return {
    id: plan.id,
    title: plan.title,
    state: plan.state,
    outcome: null,
    rev: plan.rev,
    goal: plan.body.goal,
    stage_gate: plan.body.stage_gate,
    owner: null,
    created_by: plan.created_by,
    current_phase: plan.body.phases[0]?.key ?? null,
    counts: summaryOf(facts, plan, plans).counts,
    not_yet: plan.body.not_yet,
    phases,
    unplanned: tasks.filter((task) => !task.plan_item || !keys.has(task.plan_item)).map((task) => ({ task_id: task.id, title: task.title, state: task.state, hold: task.plan_hold ?? null })),
    holds: tasks.filter((task) => task.plan_hold).map((task) => ({ task_id: task.id, title: task.title, state: task.state, item: task.plan_item ?? null, reason: task.plan_hold })),
    proposals: open.map((proposal) => ({
      n: proposal.n,
      kind: proposal.kind,
      task_id: proposal.task_id,
      item_ref: proposal.item_key ? `${plan.id}#${proposal.item_key}` : null,
      text: proposal.text,
      author: proposal.author,
      at: proposal.at,
      state: proposal.state,
    })),
  };
}

function summaryOf(facts: BoardFacts, plan: Held, plans: Plans): StubPlan {
  const tasks = facts.tasks.filter((task) => task.plan_id === plan.id);
  const keys = new Set(plan.body.phases.flatMap((phase) => phase.items.map((item) => item.key)));
  const was = facts.plans.find((summary) => summary.id === plan.id);
  return {
    id: plan.id,
    title: plan.title,
    state: plan.state,
    outcome: was?.outcome ?? null,
    rev: plan.rev,
    counts: {
      ...(was?.counts ?? { unfiled: 0, open: 0, in_progress: 0, in_review: 0, stale: 0, declared: 0, proved: 0, items: 0, unplanned: 0, holds: 0, proposals: 0 }),
      items: keys.size,
      unplanned: tasks.filter((task) => !task.plan_item || !keys.has(task.plan_item)).length,
      holds: tasks.filter((task) => task.plan_hold).length,
      proposals: plans.proposals.filter((proposal) => proposal.plan_id === plan.id && proposal.state === "open").length,
    },
    current_phase: plan.body.phases[0]?.title ?? null,
    updated_at: was?.updated_at ?? new Date(0).toISOString(),
  };
}

/** The plan's view and summary written again, as the board's next read would have them. */
function rewrite(facts: BoardFacts, plan: Held, plans: Plans, at: string): void {
  const summary = { ...summaryOf(facts, plan, plans), updated_at: at };
  const index = facts.plans.findIndex((candidate) => candidate.id === plan.id);
  if (index === -1) facts.plans.push(summary);
  else facts.plans[index] = summary;
  facts.planViews.set(plan.id, viewOf(facts, plan, plans));
}

/**
 * A write to a board's plans from a paired machine, or null for a route that is not one of
 * them. `actor`: whoever paired the key, whom the board records.
 */
export function planWrite(facts: BoardFacts, method: string, rest: string[], text: string | undefined, at: string, actor: string): Queued | null {
  const [first, second, third] = rest;
  const isPlans = first === "plans" && ((rest.length === 1 && method === "POST") || (!!second && rest.length >= 2));
  const isLink = first === "tasks" && !!second && third === "plan" && rest.length === 3 && method === "PUT";
  if (!isPlans && !isLink) return null;
  let body: Record<string, unknown> = {};
  if (text !== undefined && text.trim() !== "") {
    try {
      const parsed: unknown = JSON.parse(text);
      body = typeof parsed === "object" && parsed !== null && !Array.isArray(parsed) ? (parsed as Record<string, unknown>) : {};
    } catch {
      return bad("body must be JSON");
    }
  }
  const plans = plansOf(facts);

  // POST plans: routes/plans.ts:145-180, createPlanFrom. A machine's plan is a draft.
  if (first === "plans" && rest.length === 1) {
    const markdown = typeof body.markdown === "string" ? body.markdown : "";
    if (markdown.length > PLAN_MARKDOWN_MAX) return bad(`the Markdown is longer than ${PLAN_MARKDOWN_MAX} characters`);
    const given = str(body.title).slice(0, PLAN_LIMITS.title);
    const imported = markdown.trim() ? importPlan(markdown) : null;
    if (imported && !imported.phases.some((phase) => phase.items.length)) {
      return bad('no items found: a plan needs "## Phase" headings with "- item" bullets under them, or a docs/fases task table', 422);
    }
    const title = given || (imported ? str(imported.title).slice(0, PLAN_LIMITS.title) : "");
    if (!title) return bad("a plan needs a title");
    const normalized = normalizeBody(imported ?? body.body, null);
    if (!normalized.ok) return bad(normalized.error, 422);
    const n = Math.max(0, ...[...plans.plans.keys(), ...facts.plans.map((plan) => plan.id)].map((id) => Number(id.slice(2)))) + 1;
    const plan: Held = { id: `P-${n}`, title, rev: 1, state: "draft", body: normalized.body, created_by: actor, revisions: [] };
    plan.revisions.push({ rev: 1, title, body: plan.body });
    plans.plans.set(plan.id, plan);
    facts.planRevisions.set(plan.id, [{ rev: 1, author: actor, at, note: null, impact: [] }]);
    rewrite(facts, plan, plans, at);
    return { status: 201, body: { plan: facts.planViews.get(plan.id), linked: [], skipped: [], asides: [] } };
  }

  if (first === "plans") {
    const plan = plans.plans.get(second!);
    if (!plan) return bad(`no plan ${second} on this board`, 404);
    // PUT plans/<id>: routes/plans.ts:326-365.
    if (rest.length === 2 && method === "PUT") {
      if (plan.state === "closed") return bad(`${plan.id} is closed; a closed plan is history and does not change`, 409);
      if (plan.state === "active") return { status: 403, body: { error: PERSON_ONLY } };
      const base = Number(body.base_rev);
      if (!Number.isInteger(base)) return bad('"base_rev" is required: the revision this change was made against');
      const current = { title: plan.title, body: plan.body };
      if (base !== plan.rev) {
        const theirs = plan.revisions.find((revision) => revision.rev === base);
        return {
          status: 409,
          body: {
            error: `${plan.id} moved to r${plan.rev} since r${base}; your change is not applied. Here is what changed meanwhile — review it and send yours against r${plan.rev}.`,
            rev: plan.rev,
            diff: theirs ? diffPlans(theirs, current) : null,
          },
        };
      }
      const normalized = normalizeBody(body.body ?? body, plan.body);
      if (!normalized.ok) return bad(normalized.error, 422);
      const next = { title: str(body.title).slice(0, PLAN_LIMITS.title) || plan.title, body: normalized.body };
      const diff = diffPlans(current, next);
      if (blank(diff)) return { body: { plan: facts.planViews.get(plan.id), unchanged: true } };
      // A draft has no work to protect yet: it is edited, not amended.
      if (body.preview === true) return { body: { diff, impact: [], rev: plan.rev } };
      plan.title = next.title;
      plan.body = next.body;
      plan.rev += 1;
      plan.revisions.push({ rev: plan.rev, title: plan.title, body: plan.body });
      const note = str(body.note).slice(0, PLAN_LIMITS.note) || null;
      facts.planRevisions.set(plan.id, [...(facts.planRevisions.get(plan.id) ?? []), { rev: plan.rev, author: actor, at, note, impact: [] }]);
      // A task on an item the draft no longer has is unplanned work now (unplanRemoved).
      const keys = new Set(plan.body.phases.flatMap((phase) => phase.items.map((item) => item.key)));
      for (const task of facts.tasks) {
        if (task.plan_id === plan.id && task.plan_item && !keys.has(task.plan_item)) {
          task.plan_item = null;
          task.plan_item_hash = null;
        }
      }
      rewrite(facts, plan, plans, at);
      return { body: { plan: facts.planViews.get(plan.id), diff, impact: [], applied: [] } };
    }
    // POST plans/<id>/activate|close: routes/plans.ts:371-375, a person's.
    if (rest.length === 3 && method === "POST" && (third === "activate" || third === "close")) return { status: 403, body: { error: PERSON_ONLY } };
    // PUT plans/<id>/exit/<phase>/<hash>: a person's (routes/plans.ts:438).
    if (rest.length === 5 && method === "PUT" && third === "exit") {
      return { status: 403, body: { error: "Checking an exit criterion is a person’s act — sign in to do it." } };
    }
    // POST plans/<id>/proposals: routes/plans.ts:470-484.
    if (rest.length === 3 && method === "POST" && third === "proposals") {
      if (plan.state === "closed") return bad(`${plan.id} is closed; a closed plan is history and takes no proposal`, 409);
      const t = typeof body.text === "string" ? body.text.trim().slice(0, PLAN_LIMITS.note) : "";
      if (!t) return bad('a proposal needs "text"');
      const task = typeof body.task_id === "string" ? facts.tasks.find((candidate) => candidate.id === body.task_id) : undefined;
      const proposal: Proposal = {
        n: plans.proposals.filter((candidate) => candidate.plan_id === plan.id).length + 1,
        plan_id: plan.id,
        task_id: task?.id ?? null,
        item_key: task?.plan_id === plan.id ? (task.plan_item ?? null) : null,
        kind: "note",
        text: t,
        author: actor,
        at,
        state: "open",
        decided_by: null,
        decided_at: null,
        reason: null,
        rev: null,
      };
      plans.proposals.push(proposal);
      rewrite(facts, plan, plans, at);
      return { status: 201, body: { proposal } };
    }
    // PUT plans/<id>/proposals/<n>: routes/plans.ts:486, a person's.
    if (rest.length === 4 && method === "PUT" && third === "proposals") {
      return { status: 403, body: { error: "Deciding a proposal is a person’s act — sign in to do it. An agent can propose; it cannot decide." } };
    }
    return null;
  }

  // PUT tasks/<id>/plan: routes/plans.ts:229-295, linkToPlan, as a machine.
  const task = facts.tasks.find((candidate) => candidate.id === second);
  if (!task) return bad("no such task", 404);
  const from = task.plan_id ? plans.plans.get(task.plan_id) : undefined;
  if (from?.state === "closed") return bad(`${task.id} is on ${from.id}, which is closed; a closed plan is history and keeps its work`, 409);
  // The plan it left and the plan it is on, read again; the board answers the task.
  const done = (): Queued => {
    for (const plan of new Set([from, task.plan_id ? plans.plans.get(task.plan_id) : undefined])) if (plan) rewrite(facts, plan, plans, at);
    return { body: { task: { ...task } } };
  };
  if (body.plan === null) {
    if (task.plan_hold) return bad(`${task.id} is held by ${task.plan_id}; a person settles a hold`, 403);
    delete task.plan_id;
    delete task.plan_item;
    delete task.plan_item_hash;
    delete task.plan_hold;
    return done();
  }
  const match = typeof body.plan === "string" ? /^\s*(P-\d+)(?:#([A-Za-z0-9]+))?\s*$/.exec(body.plan) : null;
  if (body.confirm === true) return bad("Confirming that finished work satisfies the plan is a person’s act — sign in to do it.", 403);
  if (!match) return bad('"plan" is P-n or P-n#item, or null to unlink');
  const plan = plans.plans.get(match[1]!);
  if (!plan) return bad(`no plan ${match[1]} on this board`, 404);
  if (plan.state === "closed") return bad(`${plan.id} is closed`, 409);
  const item = match[2] ? plan.body.phases.flatMap((phase) => phase.items).find((candidate) => candidate.key === match[2]) : undefined;
  if (match[2] && !item) return bad(`no item ${match[2]} in ${plan.id}`, 404);
  if (task.plan_hold) return bad(`${task.id} is held by ${task.plan_id}: ${task.plan_hold}. A person settles it.`, 403);
  if ((task.state === "Done" || task.state === "In Review") && item) {
    const to = `${plan.id}#${item.key}`;
    const unplannedHere = task.plan_id === plan.id && !task.plan_item;
    const way = unplannedHere
      ? ` It is unplanned work in ${plan.id}: a person moves it onto ${to} from the plan's page.`
      : !task.plan_item
        ? ` Link it to ${plan.id} instead, as unplanned work, and a person moves it onto ${to} from the plan's page.`
        : "";
    return bad(`${task.id} is ${task.state}: putting it on ${to} says that work satisfies the item${task.state === "In Review" ? " once it closes" : ""}, and that is a person's call.${way}`, 403);
  }
  task.plan_id = plan.id;
  task.plan_item = item?.key ?? null;
  task.plan_item_hash = item ? textHash(item.text) : null;
  task.plan_hold = null;
  return done();
}
