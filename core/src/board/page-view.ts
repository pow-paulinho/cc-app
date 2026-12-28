// A page's facts: what one of the app's read-only pages shows, cut down from the board's
// answers as they arrive (PROTOCOL.md, "A page"). As with a board's view, every text is
// cleaned and cut to its length with an ellipsis, keys are redacted, every time is in
// ISO 8601, and every list is sorted, capped and says how many rows it left out, so that
// a page encodes to well under PAGE_MAX_BYTES whatever the board holds.

import type { Readiness } from "./readiness.ts";
import type { GithubPage } from "./github-view.ts";
import {
  ACCESS_MODES,
  AUDIT_KINDS,
  DRAFT_ROWS,
  DRAFT_TEXT,
  FAILURE_POLICIES,
  FILE_LABELS,
  HISTORY_ROWS,
  HISTORY_TEXT,
  ITEM_STATES,
  NOTE_PARTS,
  OVERLAP_HOW,
  OVERLAP_PATHS,
  OWNER_RESOLUTIONS,
  PACKET_ROWS,
  PACKET_TEXT,
  PAGE_ROWS as ROWS,
  PAGE_TEXT as TEXT,
  PLAN_CONSEQUENCES,
  PLAN_COUNTS,
  PLAN_PAGE_ROWS as PLAN_ROWS,
  PLAN_PAGE_TEXT as PLAN_TEXT,
  VIEW_TEXT,
  PLAN_STATES,
  POLICIES,
  PR_STATES,
  RELATED_READ,
  PRIORITIES,
  PROPOSAL_KINDS,
  RELATED_VIA,
  REPO_MODES,
  REQUEST_STATES,
  RISKS,
  SCOPE_FIELDS,
  STAGE_GATES,
  TASK_MENTIONS,
  TASK_MODES,
  TASK_PAGE_ROWS,
  TASK_PAGE_TEXT,
  VERDICTS,
} from "../protocol/messages.ts";
import { redact } from "../runtime/index.ts";
import {
  type GrantFacts,
  type GrantView,
  grantView,
  line,
  naturalCompare,
  openOf,
  type Page,
  pageOf,
  paragraph,
  type RequestFacts,
  reviewOf,
  type Rows,
  type Signal,
  signalsOf,
  type TaskFacts,
  timeOf,
  type ZoneFacts,
} from "./view.ts";

type Mode = (typeof ACCESS_MODES)[number];

export type TaskPage = TaskSpec & TaskReview & {
  id: string;
  title: string;
  state: string;
  priority: (typeof PRIORITIES)[number];
  topics: Rows<string>;
  goal?: string;
  non_goals?: string;
  quality_gate?: string;
  branch?: string;
  owner?: string;
  requested_by?: string;
  plan_id?: string;
  plan_item?: string;
  created_at?: string;
  updated_at?: string;
  criteria: Rows<{ text: string; checked_by?: string; checked_at?: string; evidence?: string; proof?: CriterionProof; n?: number }>;
  zones: Rows<{ id: string; mode: Mode }>;
  grant: GrantView;
  /** CC-73: a page of them, of every file the core holds (Pages). */
  files: Window<{ path: string; status: string }>;
  note?: {
    kind: "hand_in" | "reply";
    at?: string;
    author?: string;
    parts: { part: (typeof NOTE_PARTS)[number]; items: Rows<string> }[];
    /** The note whole, beside its parts when the board read it by its headings (CC-51). */
    text?: string;
  };
  /** CC-73: `linked`, its address is that number's pull request of the board's repository, on github.com (Pages). */
  prs: Rows<{ number: number; title: string; state: (typeof PR_STATES)[number]; verified?: boolean; linked?: true }>;
  /** CC-73: `newer`, events newer than these are not listed: the page shows older ones (Pages). */
  history: { rows: HistoryLine[]; more: boolean; newer?: true; reading?: true };
  /** A task Done: the records its close wrote, newest first, once page.more read them (CC-33). */
  audits?: Rows<AuditRecord>;
  /** Those records are being read (CC-33). */
  audits_reading?: true;
  /**
   * The page was cut to fit PAGE_MAX_BYTES: its oldest history, then its oldest records (CC-33),
   * the note's whole text where its parts show it (CC-51), how near it is to the gate (CC-85),
   * what the board saw (CC-51), and last its oldest mentions (CC-42).
   */
  cut?: true;
  /** CC-38: in Triage and Todo only, what the scoping form needs (scopeFrom). */
  scope?: TaskScope;
  /** CC-42: the mentions addressed to the task that no acknowledgement discharged, read after the page (Pages). */
  mentions?: Mentions;
  /** CC-73: the board's repository on GitHub, `owner/name`, beside a pull request it links (Pages). */
  repo?: string;
  /** CC-73: the open tasks that expect or touched the files the task expects, read after the page (Pages). */
  overlaps?: Overlaps;
  /** CC-85: in Triage and Todo only, how near the task is to the gate, by the board's own rules (readiness.ts). */
  readiness?: Readiness;
};

/** A draft of the four answers (PROTOCOL.md, "Writes"): the interview's or auto-triage's. */
export type SpecDraft = {
  refusal?: string;
  goal?: string;
  non_goals?: string;
  acceptance_criteria: string[];
  affected_zones: { id: string; mode: Mode; why?: string }[];
  quality_gate?: string;
  topics: string[];
  priority?: (typeof PRIORITIES)[number];
  unknowns: string[];
  notice?: string;
};

export type TaskScope = {
  mode: (typeof TASK_MODES)[number];
  cut: (typeof SCOPE_FIELDS)[number][];
  draft?: SpecDraft;
};

/** One line of a task's history, as the console's drawer words it. */
export type HistoryLine = { at?: string; head: string; note?: string; by?: string };

export type RequestPageRow = {
  id: string;
  task_id: string;
  task_title?: string;
  zone_id: string;
  zone_name?: string;
  mode: Mode;
  reason: string;
  alternative: string;
  requested_by: string;
  state: (typeof REQUEST_STATES)[number];
  decided_by?: string;
  decided_at?: string;
  created_at?: string;
  /** The zone's owner, as the zone map the reader holds names it (CC-37). */
  zone_owner?: string;
};

export type ZonePageRow = {
  id: string;
  name: string;
  risk: (typeof RISKS)[number];
  owner: string;
  default_policy: (typeof POLICIES)[number];
  paths: Rows<string>;
};

type PlanCounts = Record<(typeof PLAN_COUNTS)[number], number>;

export type PlanPageRow = {
  id: string;
  title: string;
  state: (typeof PLAN_STATES)[number];
  outcome?: "achieved" | "abandoned";
  counts: PlanCounts;
  current_phase?: string;
  updated_at?: string;
};

/** A task on an item: `current` when bound to the item's text as it reads now, `unbound` when no person confirmed it there. */
type ItemTask = { task_id: string; title: string; state: string; current: boolean; unbound: boolean };

/** An exit criterion of a phase, and the person who checked it, when. */
export type ExitCriterion = { text: string; checked_by?: string; checked_at?: string; hash?: string };
/** A proposal a hand-in (or a note) opened, waiting for a person: its task, and the item that task is on. */
export type OpenProposal = { n: number; kind: (typeof PROPOSAL_KINDS)[number]; task_id?: string; item_ref?: string; text: string; author?: string };
/** A proposal a person decided, why, and the revision it became. */
export type DecidedProposal = { n: number; state: "accepted" | "rejected"; decided_by?: string; reason?: string; rev?: number };
/** A revision of the plan, and what it did to each task it touched. */
export type PlanRevision = {
  rev: number;
  author?: string;
  at?: string;
  note?: string;
  impact: Rows<{ task_id: string; consequence: (typeof PLAN_CONSEQUENCES)[number]; why: "removed" | "changed"; move_to?: string; follow_up?: string }>;
};

export type PlanPage = {
  id: string;
  title: string;
  state: (typeof PLAN_STATES)[number];
  outcome?: "achieved" | "abandoned";
  rev?: number;
  stage_gate: (typeof STAGE_GATES)[number];
  goal?: string;
  owner?: string;
  current_phase?: string;
  /** What the person wrote as they closed the plan. */
  summary?: string;
  counts: PlanCounts;
  /** What the whole plan leaves for later. */
  not_yet: Rows<string>;
  phases: Rows<{
    key: string;
    heading: string;
    goal?: string;
    complete: boolean;
    exit: Rows<ExitCriterion>;
    not_yet: Rows<string>;
    /** CC-72: `from`, how many of the phase's items are on the pages before. */
    items: Page<PlanItem>;
  }>;
  unplanned: Rows<{ task_id: string; title: string; state: string }>;
  holds: Rows<{ task_id: string; title: string; state: string; hold: string }>;
  proposals: Rows<OpenProposal>;
  decided: Rows<DecidedProposal>;
  revisions: Rows<PlanRevision>;
  /**
   * CC-72: the page of the plan's phases and items shown, of how many, where its first item is
   * among the plan's items, from 0, and how many items the plan lists. Left out while one page
   * holds them all.
   */
  item_pages?: { at: number; of: number; from: number; items: number };
};

/** An item of a plan's phase, with its tasks. */
type PlanItem = { key: string; ref?: string; text: string; state: (typeof ITEM_STATES)[number]; why?: string; tasks: Rows<ItemTask> };

/** A phase as a plan's page holds it (CC-72): every item, exit criterion and line of not yet, which each page cuts as it shows them. */
type HeldPhase = Omit<PlanPage["phases"]["rows"][number], "exit" | "not_yet" | "items"> & {
  exit: ExitCriterion[];
  not_yet: string[];
  items: PlanItem[];
};

/** A plan as its page holds it (CC-72): every phase whole, and the rest as each page shows it (planPageAt). */
export type HeldPlan = Omit<PlanPage, "phases" | "item_pages"> & { phases: HeldPhase[] };

/**
 * One page's facts, by what it is of. The zone map and its owners' page keep the map their
 * two reads brought, and the settings page what its four did: each is shown with what the
 * reader holds now (zonesPageWith, ownersPageWith, settingsPageWith).
 */
export type PageFacts =
  | { task: TaskPage }
  | { requests: Rows<RequestPageRow> }
  | { map: ZoneMap }
  | { plans: Rows<PlanPageRow> }
  | { plan: HeldPlan }
  | { audit: AuditPage }
  | { recent_files: RecentFilesPage }
  | { file: FilePage }
  | { settings: SettingsRead }
  | { github: GithubPage };

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const oneOf = <T extends string>(values: readonly T[], value: unknown): value is T =>
  typeof value === "string" && (values as readonly string[]).includes(value);
const iso = (value: unknown) => {
  const ms = timeOf(value);
  return ms === undefined ? undefined : new Date(ms).toISOString();
};
const listOf = (value: unknown): unknown[] => (Array.isArray(value) ? value : []);
const capped = <T>(list: readonly T[], max: number): Rows<T> => ({ rows: list.slice(0, max), left_out: Math.max(list.length - max, 0) });
/** Text cut to a line, or undefined when it is empty. */
const some = (value: unknown, max: number) => line(value, max) || undefined;
const somePara = (value: unknown, max: number) => paragraph(value, max) || undefined;

/** Later times first; no time last; then by id, so that a list is built one way only. */
function newestFirst(a: { at?: string; id: string }, b: { at?: string; id: string }): number {
  if (a.at !== b.at) {
    if (a.at === undefined) return 1;
    if (b.at === undefined) return -1;
    return a.at > b.at ? -1 : 1;
  }
  return naturalCompare(b.id, a.id);
}

// --- A task ----------------------------------------------------------------------------

/** What a hand-in note's summary calls each part (pow/commitcycle apps/api/src/handin.ts). */
const SUMMARY_FIELDS: Record<(typeof NOTE_PARTS)[number], string> = {
  done: "done",
  beyond: "extra",
  different: "different",
  verification: "verification",
  review: "review",
  danger: "danger",
};

/** The note a task's dossier carries: its hand-in note, else the agent's last reply. */
function noteFrom(dossier: Record<string, unknown>, state: string): TaskPage["note"] | undefined {
  const handIn = isObject(dossier.hand_in) ? dossier.hand_in : null;
  // The console shows the last reply only while the task is under way or handed in.
  const reply =
    isObject(dossier.reply) && ["In Progress", "In Review", "Done"].includes(state) ? dossier.reply : null;
  const note = handIn ?? reply;
  if (!note) return undefined;
  const summary = isObject(note.summary) ? note.summary : null;
  const parts: NonNullable<TaskPage["note"]>["parts"] = [];
  if (summary) {
    for (const part of NOTE_PARTS) {
      const items = listOf(summary[SUMMARY_FIELDS[part]])
        .map((item) => line(item, TEXT.line))
        .filter((item): item is string => !!item);
      if (items.length > 0) parts.push({ part, items: capped(items, ROWS.note_items) });
    }
  }
  return {
    kind: handIn ? "hand_in" : "reply",
    at: iso(note.at),
    author: some(note.author, TEXT.person),
    parts,
    // The note whole: what a note the board could not read by its headings shows, and what the
    // console's "See the full note" opens beside the parts of one it could (CC-51).
    text: somePara(note.body, TEXT.note),
  };
}

/** One line of a task's history, as the console's drawer words it (task-panel.ts, timelineOf). */
function historyLine(event: Record<string, unknown>): HistoryLine {
  const reason = typeof event.reason === "string" ? event.reason : "";
  const type = typeof event.type === "string" ? event.type : "";
  const cut = reason.indexOf(" — ");
  let head = cut >= 0 ? reason.slice(0, cut) : reason;
  let note = cut >= 0 ? reason.slice(cut + 3) : "";
  if (type === "gate_passed") {
    const expires = /expires (\S+?Z)/.exec(reason)?.[1];
    const zones = /zones=(\S+)/.exec(reason)?.[1];
    head = "Gate passed, grant issued";
    note = [expires && iso(expires) ? `expires ${iso(expires)}` : "", zones ? `zones: ${zones}` : ""].filter(Boolean).join(" · ");
  } else if (!head) {
    const tool = typeof event.tool === "string" ? event.tool : "";
    head = [type.replace(/_/g, " ") || "event", tool].filter(Boolean).join(" · ");
    if (!note && typeof event.path === "string") note = event.path;
  }
  return {
    at: iso(event.t),
    head: line(head, TEXT.line) || "event",
    note: some(note, TEXT.line),
    by: some(event.actor, TEXT.person),
  };
}

/**
 * What a task's page shows of the task itself and of its files, from GET tasks/<id> and GET
 * tasks/<id>/files, cut down as the page is: the page keeps this, and nothing more of those
 * two answers, to show again with a read of its parts alone (taskPageWith). Each criterion
 * keeps its place among the task's, which the dossier's checks and hand-in name.
 */
export type TaskBase = Omit<TaskPage, "criteria" | "grant" | "note" | "prs" | "history" | keyof TaskReview> & {
  criteria: Rows<{ index: number; text: string }>;
};

/**
 * A task's base from its two answers. Null when the task's answer is not one task named `id`.
 * `filesMost`: how many of its files it keeps, a page of them unless the caller holds them all,
 * as a task's page does to show each page of them (CC-73).
 */
export function taskBaseFrom(id: string, answers: { task: unknown; files: unknown }, filesMost: number = ROWS.files): TaskBase | null {
  const body = answers.task;
  if (!isObject(body) || !isObject(body.task) || body.task.id !== id) return null;
  const task = body.task;

  const criteria = listOf(task.acceptance_criteria)
    .map((text, index) => ({ index, text: line(text, TEXT.line) ?? "" }))
    .filter((criterion) => criterion.text !== "");

  const zones = listOf(task.affected_zones)
    .filter((zone): zone is Record<string, unknown> => isObject(zone) && typeof zone.id === "string" && oneOf(ACCESS_MODES, zone.mode))
    .map((zone) => ({ id: line(zone.id, 40) ?? "", mode: zone.mode as Mode }));

  const files = listOf(isObject(answers.files) ? answers.files.files : undefined)
    .filter((file): file is Record<string, unknown> => isObject(file) && typeof file.path === "string")
    .map((file) => ({ path: line(file.path, TEXT.path) ?? "", status: line(file.status, VIEW_TEXT.id) || "touched" }))
    .sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));

  const topics = listOf(task.topics)
    .map((topic) => line(topic, TEXT.name))
    .filter((topic): topic is string => !!topic);

  const state = line(task.state, TEXT.name) ?? "";
  return {
    id,
    title: line(task.title, TEXT.title) ?? "",
    state,
    priority: oneOf(PRIORITIES, task.priority) ? task.priority : "none",
    topics: capped(topics, ROWS.topics),
    goal: somePara(task.goal, TEXT.long),
    non_goals: somePara(task.non_goals, TEXT.long),
    quality_gate: some(task.quality_gate, TEXT.name),
    branch: some(task.branch, TEXT.path),
    owner: some(task.owner, TEXT.person),
    requested_by: some(task.requested_by, TEXT.person),
    plan_id: some(task.plan_id, 40),
    plan_item: some(task.plan_item, 40),
    created_at: iso(task.created_at),
    updated_at: iso(task.updated_at),
    criteria: capped(criteria, ROWS.criteria),
    zones: capped(zones, ROWS.task_zones),
    files: capped(files, filesMost),
    ...taskSpecFrom(body),
    scope: state === "Triage" || state === "Todo" ? scopeFrom(task) : undefined,
  };
}

/**
 * A task's page from its four answers: GET tasks/<id>, its dossier, its files and the newest
 * page of its events, with its grant as the reader last read it. Null when the task's answer
 * is not one task named `id`.
 */
export function taskPageFrom(
  id: string,
  answers: { task: unknown; dossier: unknown; files: unknown; events: unknown },
  grant: GrantFacts | null | undefined,
): TaskPage | null {
  const base = taskBaseFrom(id, answers);
  return base && taskPageWith(base, answers, grant);
}

/**
 * A task's page from what it keeps of the task and its files (taskBaseFrom), and its parts:
 * its dossier and the newest page of its events, with its grant as the reader last read it.
 */
export function taskPageWith(base: TaskBase, answers: { dossier: unknown; events: unknown }, grant: GrantFacts | null | undefined): TaskPage {
  const state = base.state;
  const dossier = isObject(answers.dossier) ? answers.dossier : {};

  const checks = new Map<number, Record<string, unknown>>();
  for (const check of listOf(dossier.checks)) {
    if (isObject(check) && typeof check.idx === "number" && !checks.has(check.idx)) checks.set(check.idx, check);
  }
  const handIn = isObject(dossier.hand_in) ? dossier.hand_in : null;
  const evidence = isObject(handIn?.criteria) ? handIn.criteria : {};
  const proof = isObject(dossier.proof) ? dossier.proof : null;
  const criteria = {
    rows: base.criteria.rows.map(({ index, text }, row) => {
      const check = checks.get(index);
      return {
        text,
        checked_by: check ? some(check.checked_by, TEXT.person) : undefined,
        checked_at: check ? iso(check.checked_at) : undefined,
        evidence: some(evidence[String(index)], TEXT.line),
        proof: criterionProof(proof, index),
        // CC-40: its place on the board, which a check names, when a blank one before it left the list.
        n: index === row ? undefined : index + 1,
      };
    }),
    left_out: base.criteria.left_out,
  };

  const prs = listOf(dossier.prs)
    .filter((pr): pr is Record<string, unknown> => isObject(pr) && typeof pr.number === "number" && Number.isSafeInteger(pr.number))
    .map((pr) => {
      const state = typeof pr.state === "string" ? pr.state.toLowerCase() : "";
      return {
        number: pr.number as number,
        title: line(pr.title, TEXT.title) ?? "",
        state: oneOf(PR_STATES, state) ? state : "open",
        // Only GitHub's word: a client's row is never verified (CC-35).
        verified: pr.verified === true,
      };
    })
    .sort((a, b) => b.number - a.number);

  const eventsBody = isObject(answers.events) ? answers.events : {};
  const events = listOf(eventsBody.events).filter(isObject);
  // The newest first, as the board's page has them; sorted again, whatever order came.
  const history = events
    .map(historyLine)
    .sort((a, b) => (a.at === b.at ? 0 : a.at === undefined ? 1 : b.at === undefined ? -1 : a.at > b.at ? -1 : 1))
    .slice(0, ROWS.history);
  const more = (typeof eventsBody.next === "string" && eventsBody.next !== "") || events.length > ROWS.history;

  return {
    id: base.id,
    title: base.title,
    state,
    priority: base.priority,
    topics: base.topics,
    goal: base.goal,
    non_goals: base.non_goals,
    quality_gate: base.quality_gate,
    branch: base.branch,
    owner: base.owner,
    requested_by: base.requested_by,
    plan_id: base.plan_id,
    plan_item: base.plan_item,
    created_at: base.created_at,
    updated_at: base.updated_at,
    criteria,
    zones: base.zones,
    // A grant is live only while the task is In Progress: the reader reads those.
    grant: state === "In Progress" ? grantView(grant) : { state: "none" },
    files: base.files,
    note: noteFrom(dossier, state),
    prs: capped(prs, ROWS.prs),
    history: { rows: history, more },
    ...specOf(base),
    ...taskReviewFrom(base, dossier, state === "In Progress" ? grant : undefined),
    scope: base.scope,
  };
}

// --- A task's page, complete (CC-35) -----------------------------------------------------

type Verdict = (typeof VERDICTS)[number];
type CriterionProof = { verdict: Verdict; note?: string; captures: number };

/**
 * What a task's page adds from GET tasks/<id>: the task's kind and its time box, the files
 * it expected to touch, auto-triage's suggestion while it is in Triage, and the plan it
 * serves with its hold (the answer's plan_context; pow/commitcycle agents-block.ts).
 */
export type TaskSpec = {
  mode: (typeof TASK_MODES)[number];
  time_box?: string;
  expected_files: Rows<string>;
  triage_draft: boolean;
  suggestion?: { goal?: string; non_goals?: string; criteria: Rows<string> };
  plan?: {
    id: string;
    title?: string;
    state?: string;
    rev?: number;
    phase?: string;
    item?: { ref: string; text: string };
    changed: boolean;
    hold?: string;
  };
};

export type RelatedRow = { task_id: string; title: string; state: string; why?: string; shared: string[]; via: (typeof RELATED_VIA)[number][] };

/** The tasks GET related found for a task's page, asked once when it opens (pages.ts); CC-73: a page of them. */
export type Related = { state: "unread" } | { state: "read"; rows: Window<RelatedRow> } | { state: "failed"; message: string };

/**
 * What a task's page adds from its dossier, its grant and GET related: the verifier's
 * proof, why the closing gate refused a merge, the review signals, the grant's branch,
 * holder and issuer, and the related tasks.
 */
export type TaskReview = {
  proof?: { verdict: Verdict; verifier?: string; by?: string; at?: string; summary?: string; captures: number };
  attention?: string;
  signals: Signal[];
  /** CC-72: how many of its pull requests are open or a draft, left out at 0. */
  open_prs?: number;
  grant_details?: { branch?: string; holder?: { path: string; branch?: string }; issued_by?: string; issued_at?: string };
  related: Related;
  /** CC-51: the commit the task's branch left main at (the dossier's meta). */
  base_sha?: string;
  /** CC-51: the state the task's .md record says, which the app shows when it is not the board's. */
  record_state?: string;
  /** CC-51: what the board saw, when the dossier carries the review packet (packetFrom). */
  packet?: ReviewPacket;
};

/** The spec's part of a task's answer, cut down as the page is. */
function taskSpecFrom(body: Record<string, unknown>): TaskSpec {
  const task = isObject(body.task) ? body.task : {};
  const expected = listOf(task.expected_files)
    .map((path) => some(path, TEXT.glob))
    .filter((path): path is string => path !== undefined);
  const draft = typeof task.triage_draft === "string" && task.triage_draft.trim() !== "" ? task.triage_draft : undefined;
  return {
    mode: oneOf(TASK_MODES, task.mode) ? task.mode : "standard",
    time_box: iso(task.time_box) ?? some(task.time_box, TASK_PAGE_TEXT.time_box),
    expected_files: capped(expected, TASK_PAGE_ROWS.expected_files),
    triage_draft: draft !== undefined,
    // The console offers the draft only while the task is in Triage (TaskDetail.vue).
    suggestion: draft !== undefined && task.state === "Triage" ? suggestionFrom(draft) : undefined,
    plan: planContextFrom(task, body.plan_context),
  };
}

/** A base's spec, as the page shows it again with every read of its parts. */
function specOf(base: TaskBase): TaskSpec {
  const { mode, time_box, expected_files, triage_draft, suggestion, plan } = base;
  return { mode, time_box, expected_files, triage_draft, suggestion, plan };
}

/** Auto-triage's draft (pow/commitcycle triage.ts, TriageDraft), stored as JSON text: its goal, non-goals and criteria. */
function suggestionFrom(draft: string): TaskSpec["suggestion"] {
  let parsed: unknown;
  try {
    parsed = JSON.parse(draft);
  } catch {
    return undefined;
  }
  if (!isObject(parsed)) return undefined;
  const criteria = listOf(parsed.acceptance_criteria)
    .map((text) => some(text, TASK_PAGE_TEXT.suggestion))
    .filter((text): text is string => text !== undefined);
  const goal = somePara(parsed.goal, TASK_PAGE_TEXT.suggestion);
  const nonGoals = somePara(parsed.non_goals, TASK_PAGE_TEXT.suggestion);
  if (!goal && !nonGoals && criteria.length === 0) return undefined;
  return { goal, non_goals: nonGoals, criteria: capped(criteria, TASK_PAGE_ROWS.suggestion_criteria) };
}

/**
 * The plan a task serves: GET tasks/<id>'s plan_context, which the board sends for a task
 * in a plan, else what the task itself says of its plan and its hold.
 */
function planContextFrom(task: Record<string, unknown>, context: unknown): TaskSpec["plan"] {
  const id = some(task.plan_id, VIEW_TEXT.id);
  if (!id) return undefined;
  const ctx = isObject(context) ? context : {};
  const plan = isObject(ctx.plan) ? ctx.plan : {};
  const phase = isObject(ctx.phase) ? ctx.phase : null;
  const item = isObject(ctx.item) ? ctx.item : null;
  const ref = item ? some(item.ref, VIEW_TEXT.id) : undefined;
  const rev = typeof plan.rev === "number" && Number.isSafeInteger(plan.rev) && plan.rev >= 0 ? plan.rev : undefined;
  return {
    id,
    title: some(plan.title, TASK_PAGE_TEXT.plan),
    state: some(plan.state, TEXT.name),
    rev,
    phase: phase ? some(phase.heading, TASK_PAGE_TEXT.plan) ?? some(phase.title, TASK_PAGE_TEXT.plan) : undefined,
    item: item && ref ? { ref, text: some(item.text, TASK_PAGE_TEXT.item) ?? "" } : undefined,
    changed: ctx.bound_text_changed === true,
    hold: some(ctx.hold, TASK_PAGE_TEXT.item) ?? some(task.plan_hold, TASK_PAGE_TEXT.item),
  };
}

/** The verifier's verdict on one criterion, by its place among the task's (the proof's `n` counts from 1). */
function criterionProof(proof: Record<string, unknown> | null, index: number): CriterionProof | undefined {
  const verdict = listOf(proof?.criteria).find((entry) => isObject(entry) && entry.n === index + 1);
  if (!isObject(verdict) || !oneOf(VERDICTS, verdict.verdict)) return undefined;
  return { verdict: verdict.verdict, note: some(verdict.note, TASK_PAGE_TEXT.proof_note), captures: listOf(verdict.evidence).length };
}

/** The dossier's proof, meta and review packet, and the grant's details, with the related tasks not asked yet. */
function taskReviewFrom(base: TaskBase, dossier: Record<string, unknown>, grant: GrantFacts | null | undefined): TaskReview {
  const proof = isObject(dossier.proof) && oneOf(VERDICTS, dossier.proof.verdict) ? dossier.proof : null;
  const meta = isObject(dossier.meta) ? dossier.meta : null;
  const review = reviewOf(listOf(dossier.prs), meta ? [meta] : []);
  return {
    proof: proof
      ? {
          verdict: proof.verdict as Verdict,
          verifier: some(proof.verifier, TEXT.person),
          by: some(proof.by, TEXT.person),
          at: iso(proof.at),
          summary: some(proof.summary, TASK_PAGE_TEXT.summary),
          captures: listOf(proof.evidence).length,
        }
      : undefined,
    attention: meta ? some(meta.attention, TASK_PAGE_TEXT.summary) : undefined,
    // The console's flags, each in the states it gives it (use-board.ts, flagsFor; CC-72).
    signals: signalsOf(review, base.state),
    open_prs: openOf(review),
    grant_details: grantDetails(grant),
    related: { state: "unread" },
    base_sha: meta ? some(meta.base_sha, PACKET_TEXT.base_sha) : undefined,
    record_state: meta ? some(meta.record_state, TEXT.name) : undefined,
    packet: packetFrom(dossier),
  };
}

/** What a task's page shows of its grant besides its time and its zones; undefined when the board said none of it. */
export function grantDetails(grant: GrantFacts | null | undefined): TaskReview["grant_details"] {
  const details = grant?.details;
  if (!details) return undefined;
  const shown = {
    branch: details.branch || undefined,
    holder: details.holder ? { path: details.holder.path, branch: details.holder.branch || undefined } : undefined,
    issued_by: details.issuedBy || undefined,
    issued_at: details.issued === undefined ? undefined : new Date(details.issued).toISOString(),
  };
  return Object.values(shown).some((value) => value !== undefined) ? shown : undefined;
}

/**
 * GET related's path for a task's page: the task's title and the files it expected to touch,
 * the task itself left out, five at most. Undefined when the task has neither, which the
 * board would refuse.
 */
export function relatedPath(base: TaskBase): string | undefined {
  const paths = base.expected_files.rows.slice(0, 10);
  if (!base.title && paths.length === 0) return undefined;
  // CC-73: the most the board answers, a page of which the task's page shows at a time.
  const query = [`task=${encodeQuery(base.id)}`, `limit=${RELATED_READ}`];
  if (base.title) query.unshift(`q=${encodeQuery(base.title)}`);
  if (paths.length > 0) query.push(`paths=${encodeQuery(paths.join(","))}`);
  return `related?${query.join("&")}`;
}

/** Every character but a letter, a digit, '.', '_' and '-' as its UTF-8 bytes, each %XX: what a board path's query may hold (client.ts). */
export function encodeQuery(text: string): string {
  let out = "";
  for (const byte of new TextEncoder().encode(text)) {
    const char = String.fromCharCode(byte);
    out += /[A-Za-z0-9._-]/.test(char) ? char : `%${byte.toString(16).toUpperCase().padStart(2, "0")}`;
  }
  return out;
}

/**
 * GET related's answer (pow/commitcycle apps/api/src/routes/board-reads.ts, search.ts):
 * `{related: [...], meaning}`, best first. The task itself is left out, as the board was
 * asked to. Null when the answer is not that. `most`: how many it keeps, a page of them unless
 * the caller holds them all, as a task's page does (CC-73).
 */
export function relatedFrom(body: unknown, id: string, most: number = TASK_PAGE_ROWS.related): Related | null {
  if (!isObject(body) || !Array.isArray(body.related)) return null;
  const rows: RelatedRow[] = [];
  for (const entry of body.related) {
    if (!isObject(entry)) continue;
    const taskId = some(entry.task_id, VIEW_TEXT.id);
    if (!taskId || taskId === id || rows.some((row) => row.task_id === taskId)) continue;
    rows.push({
      task_id: taskId,
      title: line(entry.title, TASK_PAGE_TEXT.related) ?? "",
      state: line(entry.state, TASK_PAGE_TEXT.state) ?? "",
      why: some(entry.why, TASK_PAGE_TEXT.related),
      shared: listOf(entry.shared)
        .map((path) => some(path, TASK_PAGE_TEXT.related))
        .filter((path): path is string => path !== undefined)
        .slice(0, TASK_PAGE_ROWS.related_shared),
      via: RELATED_VIA.filter((via) => listOf(entry.via).includes(via)),
    });
  }
  return { state: "read", rows: capped(rows, most) };
}

// --- A task's mentions (CC-42) -------------------------------------------------------------

/**
 * A mention addressed to a task, as its page shows it: when the board wrote it, the task that
 * sent it, the rest of the board's sentence (the fact, its zone, and the checkout the sender
 * claims, which the board marks "claims" itself), and who the board stamped it as, a person's
 * address or `machine:<label>`. Never an acknowledgement: the app sends none.
 */
export type MentionRow = { at?: string; from_task?: string; words: string; by?: string };

/** A task's mentions as its page holds them: not read yet, read, or why the board's answer could not be. */
export type Mentions = { state: "unread" } | { state: "read"; rows: Rows<MentionRow> } | { state: "failed"; message: string };

/** The board's sentence: "<from> → <to>: <fact>", then " · zone <zone>" and " · claims checkout <path>" (mention.ts, renderMention). */
const MENTION_SENTENCE = /^(\S+) → (\S+): ([\s\S]+)$/;

/**
 * GET tasks/<id>/mentions's answer (pow/commitcycle apps/api/src/routes/tasks.ts:830-834,
 * mention.ts `unacknowledged`): `{mentions: [{t, to_task, zone, actor, reason}]}`, the open
 * ones in the order the board wrote them, shown newest first. `reason` is the board's rendered
 * sentence, whose head names the sending task: the page keeps that task, to open its page,
 * and the rest of the sentence word for word, as `cycle status` prints it. A row with no
 * sentence is left out and counted. An answer in another shape says so in place of the rows.
 */
export function mentionsFrom(body: unknown, id: string, board: string): Mentions {
  if (!isObject(body) || !Array.isArray(body.mentions)) {
    return { state: "failed", message: `${board} answered the mentions in a shape this app cannot read.` };
  }
  const rows: MentionRow[] = [];
  let unreadable = 0;
  for (const entry of body.mentions) {
    const sentence = isObject(entry) ? line(entry.reason, Number.MAX_SAFE_INTEGER) : undefined;
    if (!isObject(entry) || !sentence) {
      unreadable += 1;
      continue;
    }
    const head = MENTION_SENTENCE.exec(sentence);
    const from = head && head[2] === id && plainId(head[1] ?? "") ? head[1] : undefined;
    rows.push({
      at: iso(entry.t),
      from_task: from,
      words: line(from ? head?.[3] : sentence, TASK_MENTIONS.words) ?? "",
      by: some(entry.actor, TEXT.person),
    });
  }
  // Newest first; a row with no time last, each in the board's order among equals.
  const order = rows.map((row, index) => ({ row, index }));
  order.sort((a, b) => {
    if (a.row.at === b.row.at) return b.index - a.index;
    if (a.row.at === undefined) return 1;
    if (b.row.at === undefined) return -1;
    return a.row.at > b.row.at ? -1 : 1;
  });
  const shown = capped(
    order.map(({ row }) => row),
    TASK_MENTIONS.rows,
  );
  return { state: "read", rows: { rows: shown.rows, left_out: shown.left_out + unreadable } };
}

/**
 * The last thing a task's page gives up to fit its line (CC-42): its oldest mentions, one at a
 * time, each counted in `left_out`, and the page marked cut, so the app says there are more
 * than it shows. They go after its history, its records and its scope's draft: a mention is
 * what another task told this one, which nothing else on the page shows. True when it cut one.
 */
export function cutMentionsToFit(view: Record<string, unknown>, most: number): boolean {
  const task = view.task as { mentions?: Mentions; cut?: true } | undefined;
  const mentions = task?.mentions;
  if (!task || mentions?.state !== "read") return false;
  let cut = false;
  while (mentions.rows.rows.length > 0 && Buffer.byteLength(JSON.stringify(view), "utf8") > most) {
    mentions.rows = { rows: mentions.rows.rows.slice(0, -1), left_out: mentions.rows.left_out + 1 };
    task.cut = true;
    cut = true;
  }
  return cut;
}

// --- What the board saw (CC-51) ----------------------------------------------------------

/**
 * One file of the hand-in's diff, as the console's "What the board saw" shows it: its status,
 * the zone it landed in, the mode the task declared that zone in when it did, how the board
 * knows it, and how many of the task's own events stand behind it.
 */
export type PacketFile = {
  path: string;
  status: string;
  zone?: string;
  declared?: Mode;
  label: (typeof FILE_LABELS)[number];
  events: number;
};

/**
 * What a task's page shows of the review packet (pow/commitcycle apps/api/src/packet.ts, D-69):
 * what the console's "What the board saw" draws that the rest of the page does not
 * (TaskReview.vue). The criteria's labels are the criteria's own checks and evidence, and the
 * packet's plan is the page's `plan`, which the board builds with the same function
 * (plan-read.ts, `planContextFor`), so neither is carried twice.
 */
export type ReviewPacket = {
  /** Whether the hook watched the task at all (D-40): no file reads observed from its own events if not. */
  watched: boolean;
  /** False in memory mode, where zones are placed, not judged. */
  zones_judged: boolean;
  /** Its asserted and undeclared files first, each group in the board's order. */
  files: Rows<PacketFile>;
  /** The diff's files labelled asserted, shown or not. */
  asserted: number;
  unwitnessed: number;
  unwatched: number;
  orphan_claims: Rows<{ n: number; claim: string }>;
  /** The newest amendments, in the order the board wrote them. */
  amended: Rows<{ at?: string; by?: string; reason: string }>;
  decisions: Rows<string>;
};

/** A file the console flags: asserted, or in a zone the task did not declare while zones are judged. */
const flagged = (file: PacketFile, judged: boolean) => file.label === "asserted" || (judged && file.zone !== undefined && file.declared === undefined);

/**
 * The review packet the board spreads into a task's dossier beside its hand-in (packet.ts,
 * `taskDossier`): `ask`, `files`, `labels`, `counts`, `plan` and `decisions`. Undefined unless
 * the dossier holds the four the console needs, as a board older than the packet's does not
 * (lib/task-panel.ts, `packetOf`): its page then reads as it did. A file with no label of its
 * own reads asserted, as the console reads it.
 */
export function packetFrom(dossier: Record<string, unknown>): ReviewPacket | undefined {
  const { ask, files, labels, counts } = dossier;
  if (!isObject(ask) || !isObject(files) || !isObject(labels) || !isObject(counts)) return undefined;
  const labelOf = new Map<string, (typeof FILE_LABELS)[number]>();
  for (const entry of listOf(labels.files)) {
    if (isObject(entry) && typeof entry.path === "string" && oneOf(FILE_LABELS, entry.label) && !labelOf.has(entry.path)) {
      labelOf.set(entry.path, entry.label);
    }
  }
  const judged = files.zones_judged === true;
  const diff = listOf(files.rows)
    .filter((row): row is Record<string, unknown> => isObject(row) && typeof row.path === "string" && row.path.trim() !== "")
    .map(
      (row): PacketFile => ({
        path: line(row.path, TEXT.path) ?? "",
        status: line(row.status, VIEW_TEXT.id) || "touched",
        zone: some(row.zone, VIEW_TEXT.id),
        declared: oneOf(ACCESS_MODES, row.declared) ? row.declared : undefined,
        label: labelOf.get(row.path as string) ?? "asserted",
        events: listOf(row.events).length,
      }),
    );
  const claims = listOf(ask.orphan_claims)
    .filter(isObject)
    .map((claim) => ({ n: claim.n, claim: line(claim.claim, PACKET_TEXT.claim) }))
    .filter((claim): claim is { n: number; claim: string } => typeof claim.n === "number" && Number.isSafeInteger(claim.n) && claim.n >= 1 && !!claim.claim);
  const amended = listOf(ask.amended)
    .filter(isObject)
    .map((entry) => ({ at: iso(entry.t), by: some(entry.actor, TEXT.person), reason: line(entry.reason, PACKET_TEXT.amended) }))
    .filter((entry): entry is { at: string | undefined; by: string | undefined; reason: string } => !!entry.reason);
  const decisions = listOf(dossier.decisions)
    .map((id) => line(id, PACKET_TEXT.decision))
    .filter((id): id is string => !!id);
  // The newest amendments, which the board writes oldest first.
  const older = Math.max(amended.length - PACKET_ROWS.amended, 0);
  return {
    watched: files.watched === true,
    zones_judged: judged,
    files: capped([...diff.filter((file) => flagged(file, judged)), ...diff.filter((file) => !flagged(file, judged))], PACKET_ROWS.files),
    asserted: diff.filter((file) => file.label === "asserted").length,
    unwitnessed: countOf(counts.unwitnessed),
    unwatched: countOf(counts.unwatched),
    orphan_claims: capped(claims, PACKET_ROWS.orphan_claims),
    amended: { rows: amended.slice(older), left_out: older },
    decisions: capped(decisions, PACKET_ROWS.decisions),
  };
}

/** The bytes a row takes in its list: its JSON, and the comma before the next. */
const rowBytes = (row: unknown) => Buffer.byteLength(JSON.stringify(row), "utf8") + 1;

/**
 * What a task's page gives up to fit its line after its scope's draft (CC-51, Pages.fit): the
 * note's whole text, where its parts show the note by its headings; a note the board could not
 * read by them keeps it, for it is all the note shows. The page is marked cut. True when it
 * dropped it.
 */
export function dropNoteTextToFit(view: Record<string, unknown>, most: number): boolean {
  const task = view.task as { note?: { parts: unknown[]; text?: string }; cut?: true } | undefined;
  const note = task?.note;
  if (!task || !note || note.text === undefined || note.parts.length === 0) return false;
  if (Buffer.byteLength(JSON.stringify(view), "utf8") <= most) return false;
  delete note.text;
  task.cut = true;
  return true;
}

/**
 * Then what the board saw (CC-51, Pages.fit), before only the oldest mentions (CC-42), least
 * telling first: its clean files, from the last; its oldest amendments; its decisions cited and
 * its claims for criteria the task does not have, from the last; and last the files the console
 * flags, from the last. Each row goes into its list's `left_out`, and the page is marked cut.
 * What the packet counts, and whether the hook watched, stay. True when it cut a row.
 */
export function cutPacketToFit(view: Record<string, unknown>, most: number): boolean {
  const task = view.task as { packet?: ReviewPacket; cut?: true } | undefined;
  const packet = task?.packet;
  if (!task || !packet) return false;
  const bytes = () => Buffer.byteLength(JSON.stringify(view), "utf8");
  let over = bytes() - most;
  if (over <= 0) return false;
  const clean = (row: unknown) => !flagged(row as PacketFile, packet.zones_judged);
  // Each step, the list it takes rows from, at which end, and while its rows are of a kind.
  const steps: { list: Rows<unknown>; oldestFirst?: true; only?: (row: unknown) => boolean }[] = [
    { list: packet.files, only: clean },
    { list: packet.amended, oldestFirst: true },
    { list: packet.decisions },
    { list: packet.orphan_claims },
    { list: packet.files },
  ];
  let cut = false;
  for (const { list, oldestFirst, only } of steps) {
    const next = () => (oldestFirst ? list.rows[0] : list.rows.at(-1));
    const more = () => list.rows.length > 0 && (!only || only(next()));
    // A row's bytes are counted as it goes, and the whole is measured again once the rows that
    // add up to what was over went: a count in left_out can take a digit more.
    while (over > 0 && more()) {
      while (over > 0 && more()) {
        const row = oldestFirst ? list.rows.shift() : list.rows.pop();
        list.left_out += 1;
        over -= rowBytes(row);
        cut = true;
      }
      over = bytes() - most;
    }
  }
  if (cut) task.cut = true;
  return cut;
}

// --- New task, scoping and asking for access (CC-38) -------------------------------------

/**
 * What a task's page gives up to fit its line once its history and its records went (CC-38,
 * Pages.fit, CC-33): its scope's draft, which the scoping form offers as choices and does
 * without. Only its oldest mentions go after it (CC-42). The page is not marked cut: nothing
 * of the task's own is missing, and `triage_draft` still says the board holds a draft. True
 * when it dropped one.
 */
export function dropDraftToFit(view: Record<string, unknown>, most: number): boolean {
  const task = view.task as { scope?: { draft?: unknown } } | undefined;
  if (task?.scope?.draft === undefined || Buffer.byteLength(JSON.stringify(view), "utf8") <= most) return false;
  delete task.scope.draft;
  return true;
}

/** Whether a page shows a text whole: not cut to `max`, and not redacted. */
const shownWhole = (value: unknown, max: number) => typeof value !== "string" || (value.trim().length <= max && redact(value) === value);

/**
 * What a task's page in Triage or Todo adds for the scoping form: its mode, the fields the
 * page could not show whole, which the form leaves as they are, and the board's auto-triage
 * draft, a JSON string on the task (routes/tasks.ts, `triage_draft`), when it holds one.
 */
function scopeFrom(task: Record<string, unknown>): TaskScope {
  const criteria = listOf(task.acceptance_criteria);
  const zones = listOf(task.affected_zones);
  const topics = listOf(task.topics);
  const cut: TaskScope["cut"] = [];
  if (!shownWhole(task.goal, TEXT.long)) cut.push("goal");
  if (!shownWhole(task.non_goals, TEXT.long)) cut.push("non_goals");
  if (criteria.length > ROWS.criteria || criteria.some((text) => typeof text !== "string" || !shownWhole(text, TEXT.line))) {
    cut.push("acceptance_criteria");
  }
  const shownZone = (zone: unknown) =>
    isObject(zone) && typeof zone.id === "string" && plainId(zone.id) && oneOf(ACCESS_MODES, zone.mode);
  if (zones.length > ROWS.task_zones || !zones.every(shownZone)) cut.push("affected_zones");
  if (topics.length > ROWS.topics || topics.some((topic) => typeof topic !== "string" || !shownWhole(topic, TEXT.name))) cut.push("topics");
  if (!shownWhole(task.quality_gate, TEXT.name)) cut.push("quality_gate");
  let draft: SpecDraft | undefined;
  if (typeof task.triage_draft === "string" && task.triage_draft.length <= 200_000) {
    try {
      draft = draftFrom(JSON.parse(task.triage_draft));
    } catch {
      draft = undefined;
    }
  }
  return { mode: oneOf(TASK_MODES, task.mode) ? task.mode : "standard", cut, draft };
}

/**
 * A draft of the four answers, cleaned and cut to DRAFT_TEXT and DRAFT_ROWS: the interview's
 * answer (POST interview) or auto-triage's. Undefined when it is not a draft's object, or
 * holds nothing to choose from.
 */
export function draftFrom(value: unknown): SpecDraft | undefined {
  if (!isObject(value)) return undefined;
  const texts = (list: unknown, max: number, rows: number) =>
    listOf(list)
      .map((text) => line(text, max))
      .filter((text): text is string => !!text)
      .slice(0, rows);
  const zones = listOf(value.affected_zones)
    .filter((zone): zone is Record<string, unknown> => isObject(zone) && typeof zone.id === "string" && plainId(zone.id) && oneOf(ACCESS_MODES, zone.mode))
    .slice(0, DRAFT_ROWS.zones)
    .map((zone) => ({ id: zone.id as string, mode: zone.mode as Mode, why: some(zone.why, DRAFT_TEXT.line) }));
  const draft: SpecDraft = {
    refusal: some(value.refusal, DRAFT_TEXT.line),
    goal: somePara(value.goal, DRAFT_TEXT.long),
    non_goals: somePara(value.non_goals, DRAFT_TEXT.long),
    acceptance_criteria: texts(value.acceptance_criteria, DRAFT_TEXT.line, DRAFT_ROWS.criteria),
    affected_zones: zones,
    quality_gate: some(value.quality_gate, TEXT.name),
    topics: texts(value.topics, TEXT.name, DRAFT_ROWS.topics),
    priority: oneOf(PRIORITIES, value.priority) ? value.priority : undefined,
    unknowns: texts(value.unknowns, DRAFT_TEXT.line, DRAFT_ROWS.unknowns),
    notice: some(value.notice, DRAFT_TEXT.notice),
  };
  const empty =
    !draft.refusal && !draft.goal && !draft.non_goals && !draft.quality_gate && !draft.priority &&
    draft.acceptance_criteria.length + draft.affected_zones.length + draft.topics.length + draft.unknowns.length === 0;
  return empty ? undefined : draft;
}

// --- The board's lists -------------------------------------------------------------------

/**
 * GET access-requests: every request the board keeps, pending first, then the decided ones,
 * each newest first, all of them: the page shows them a page at a time (requestsPageAt,
 * CC-72). Their tasks' titles and zones' names come from what the reader holds. Null when the
 * answer is not a list of requests.
 */
export function requestsPageFrom(
  body: unknown,
  held: { tasks?: readonly TaskFacts[]; zones?: readonly ZoneFacts[] } | undefined,
): Rows<RequestPageRow> | null {
  if (!isObject(body) || !Array.isArray(body.requests)) return null;
  const tasks = new Map((held?.tasks ?? []).map((task) => [task.id, task.title]));
  const zones = new Map((held?.zones ?? []).map((zone) => [zone.id, zone.name]));
  // Whose decision the board takes on a request as a person: the zone's owner (CC-37).
  const owners = new Map((held?.zones ?? []).map((zone) => [zone.id, zone.owner]));
  const rows: (RequestPageRow & { at?: string })[] = [];
  for (const item of body.requests) {
    if (!isObject(item) || !oneOf(ACCESS_MODES, item.mode) || !oneOf(REQUEST_STATES, item.state)) continue;
    if (typeof item.id !== "string" || typeof item.task_id !== "string" || typeof item.zone_id !== "string") continue;
    const taskId = line(item.task_id, 40) ?? "";
    const zoneId = line(item.zone_id, 40) ?? "";
    const created = iso(item.created_at);
    const decided = item.state === "pending" ? undefined : iso(item.decided_at);
    rows.push({
      id: line(item.id, 40) ?? "",
      task_id: taskId,
      task_title: tasks.get(taskId) || undefined,
      zone_id: zoneId,
      zone_name: zones.get(zoneId) || undefined,
      mode: item.mode,
      reason: paragraph(item.reason, TEXT.line) ?? "",
      alternative: paragraph(item.alternative, TEXT.line) ?? "",
      requested_by: line(item.requested_by, TEXT.person) ?? "",
      state: item.state,
      decided_by: item.state === "pending" ? undefined : some(item.decided_by, TEXT.person),
      decided_at: decided,
      created_at: created,
      zone_owner: owners.get(zoneId) || undefined,
      at: decided ?? created,
    });
  }
  const pending = rows.filter((row) => row.state === "pending").sort(newestFirst);
  const decided = rows.filter((row) => row.state !== "pending").sort(newestFirst);
  return { rows: [...pending, ...decided].map(({ at: _at, ...row }) => row), left_out: 0 };
}

/**
 * GET zones: the map, each zone with its owner, its default policy and its paths, by id. All
 * of it, up to MAP_MOST: what is live, and each owner's share, count the whole map (CC-34).
 */
function zoneRowsFrom(body: unknown): ZonePageRow[] | null {
  if (!isObject(body) || !Array.isArray(body.zones)) return null;
  const zones: ZonePageRow[] = [];
  for (const item of body.zones.slice(0, MAP_MOST)) {
    if (!isObject(item) || typeof item.zone_id !== "string") continue;
    const paths = listOf(item.paths)
      .map((path) => line(path, TEXT.glob))
      .filter((path): path is string => !!path);
    zones.push({
      id: line(item.zone_id, 40) ?? "",
      name: line(item.name, TEXT.name) ?? "",
      // As the board's own store reads a risk or a policy it does not know: the strictest.
      risk: oneOf(RISKS, item.risk) ? item.risk : "high",
      owner: line(item.owner, TEXT.person) ?? "",
      default_policy: oneOf(POLICIES, item.default_policy) ? item.default_policy : "deny",
      paths: capped(paths, ROWS.zone_paths),
    });
  }
  return zones.sort((a, b) => naturalCompare(a.id, b.id));
}

function planCounts(value: unknown): PlanCounts {
  const given = isObject(value) ? value : {};
  return Object.fromEntries(
    PLAN_COUNTS.map((key) => {
      const n = given[key];
      return [key, typeof n === "number" && Number.isSafeInteger(n) && n >= 0 ? n : 0];
    }),
  ) as PlanCounts;
}

const PLAN_RANK: Record<(typeof PLAN_STATES)[number], number> = { active: 0, draft: 1, closed: 2 };
const outcomeOf = (value: unknown) => (value === "achieved" || value === "abandoned" ? value : undefined);

/** GET plans: every plan, the active ones first, with its counts and where its work is, all of them: the page shows them a page at a time (CC-72). */
export function plansPageFrom(body: unknown): Rows<PlanPageRow> | null {
  if (!isObject(body) || !Array.isArray(body.plans)) return null;
  const plans: PlanPageRow[] = [];
  for (const item of body.plans) {
    if (!isObject(item) || typeof item.id !== "string" || !oneOf(PLAN_STATES, item.state)) continue;
    plans.push({
      id: line(item.id, 40) ?? "",
      title: line(item.title, TEXT.title) ?? "",
      state: item.state,
      outcome: outcomeOf(item.outcome),
      counts: planCounts(item.counts),
      current_phase: some(item.current_phase, TEXT.title),
      updated_at: iso(item.updated_at),
    });
  }
  plans.sort((a, b) => PLAN_RANK[a.state] - PLAN_RANK[b.state] || naturalCompare(a.id, b.id));
  return { rows: plans, left_out: 0 };
}

/** A whole number the board counts with, or undefined. */
const whole = (value: unknown) => (typeof value === "number" && Number.isSafeInteger(value) && value >= 0 ? value : undefined);
/** Each of a list's lines that holds text, cut to a line. */
const lines = (value: unknown, max: number) => listOf(value).map((text) => line(text, max)).filter((text): text is string => !!text);
/** Newest first by a number, as the console lists proposals and revisions. */
const byNewest = <T extends { n: number }>(a: T, b: T) => b.n - a.n;

/**
 * Takes from a list of the whole plan, phase by phase in the plan's order, as long as the
 * room lasts: each phase keeps what it took, and says how many of its own it left out.
 */
function room(max: number) {
  let left = max;
  return <T>(all: T[]): Rows<T> => {
    const taken = all.slice(0, Math.max(left, 0));
    left -= taken.length;
    return { rows: taken, left_out: all.length - taken.length };
  };
}

/** GET plans/<id> as the plan's first page shows it: planPageAt of heldPlanFrom. */
export function planPageFrom(body: unknown, id: string): PlanPage | null {
  const plan = heldPlanFrom(body, id);
  return plan && planPageAt(plan);
}

/**
 * GET plans/<id>: the plan's computed view and its revisions (pow/commitcycle apps/api/src/
 * plans.ts, planView, and routes/plans.ts:322-323), as the console's Plans page shows them:
 * its phases in order, each item with its tasks, each phase's exit criteria with who checked
 * them and what it leaves for later; what the plan leaves for later; the tasks on hold; the
 * open proposals and the decided ones; the revisions, newest first, and what each did to the
 * work; the stage gate; and a closed plan's summary. Every phase is held whole, each page of
 * the plan showing its own (planPageAt, CC-72).
 */
export function heldPlanFrom(body: unknown, id: string): HeldPlan | null {
  if (!isObject(body) || !isObject(body.plan) || body.plan.id !== id) return null;
  const plan = body.plan;
  if (!oneOf(PLAN_STATES, plan.state)) return null;
  const card = (task: Record<string, unknown>) => ({
    task_id: line(task.task_id, VIEW_TEXT.id) ?? "",
    title: line(task.title, VIEW_TEXT.title) ?? "",
    state: line(task.state, TEXT.name) ?? "",
  });
  const tasksIn = (value: unknown) => listOf(value).filter((task): task is Record<string, unknown> => isObject(task) && typeof task.task_id === "string");
  const allPhases = listOf(plan.phases).filter(isObject);
  // Each item's reference, by its key, from every phase: a proposal names its item by key.
  const refs = new Map<string, string>();
  for (const phase of allPhases) {
    for (const item of listOf(phase.items).filter(isObject)) {
      const ref = some(item.ref, VIEW_TEXT.id);
      if (typeof item.key === "string" && ref) refs.set(item.key, ref);
    }
  }
  // Every phase whole: each page caps what it shows of the items, the exit criteria and the not-yet (planPageAt, CC-72).
  const phases = allPhases.map((phase): HeldPhase => ({
    key: line(phase.key, VIEW_TEXT.id) ?? "",
    heading: line(phase.heading, TEXT.title) || line(phase.title, TEXT.title) || "",
    goal: somePara(phase.goal, TEXT.line),
    complete: phase.complete === true,
    exit: (
      listOf(phase.exit)
        .filter((exit): exit is Record<string, unknown> => isObject(exit) && !!line(exit.text, PLAN_TEXT.line))
        .map((exit) => {
          // Checked is a person and a time together, as the board writes a check.
          const by = some(exit.checked_by, TEXT.person);
          // CC-39: the hash of the criterion's whole text names it when a person checks it (plan.exit).
          const hash = typeof exit.hash === "string" && /^[0-9a-f]{32}$/.test(exit.hash) ? exit.hash : undefined;
          return { text: line(exit.text, PLAN_TEXT.line) ?? "", checked_by: by, checked_at: by ? iso(exit.checked_at) : undefined, hash };
        })
    ),
    not_yet: lines(phase.not_yet, PLAN_TEXT.line),
    items: (
      listOf(phase.items)
        .filter(isObject)
        .map((item) => ({
          key: line(item.key, 40) ?? "",
          ref: some(item.ref, 40),
          text: line(item.text, TEXT.title) ?? "",
          state: oneOf(ITEM_STATES, item.state) ? item.state : ("open" as const),
          why: some(item.why, TEXT.line),
          tasks: capped(
            // A canceled task stands for no item, and the console lists none of them.
            tasksIn(item.tasks)
              .filter((task) => task.state !== "Canceled")
              .map((task) => ({ ...card(task), current: task.current === true, unbound: task.unbound === true })),
            ROWS.item_tasks,
          ),
        }))
    ),
  }));
  const unplanned = tasksIn(plan.unplanned).map(card);
  const holds = tasksIn(plan.holds)
    .map((task) => ({ ...card(task), hold: line(task.hold, PLAN_TEXT.line) ?? "" }))
    .filter((task) => task.hold !== "");

  const proposals: OpenProposal[] = [];
  const decided: DecidedProposal[] = [];
  for (const item of listOf(plan.proposals)) {
    const n = isObject(item) ? whole(item.n) : undefined;
    if (!isObject(item) || n === undefined) continue;
    if (item.state === "open" && oneOf(PROPOSAL_KINDS, item.kind)) {
      const text = paragraph(item.text, PLAN_TEXT.line);
      if (!text) continue;
      const taskId = some(item.task_id, VIEW_TEXT.id);
      proposals.push({
        n,
        kind: item.kind,
        task_id: taskId,
        item_ref: typeof item.item_key === "string" ? refs.get(item.item_key) : undefined,
        text,
        author: some(item.author, TEXT.person),
      });
    } else if (item.state === "accepted" || item.state === "rejected") {
      decided.push({ n, state: item.state, decided_by: some(item.decided_by, TEXT.person), reason: some(item.reason, PLAN_TEXT.line), rev: whole(item.rev) });
    }
  }

  const revisions = listOf(body.revisions)
    .filter(isObject)
    .flatMap((revision) => {
      const rev = whole(revision.rev);
      if (rev === undefined) return [];
      const impact = listOf(revision.impact)
        .filter((entry): entry is Record<string, unknown> => isObject(entry) && typeof entry.task_id === "string")
        .flatMap((entry) => {
          // What the person chose, or the default the change took.
          const consequence = entry.chosen ?? entry.default;
          if (!oneOf(PLAN_CONSEQUENCES, consequence)) return [];
          return [
            {
              task_id: line(entry.task_id, VIEW_TEXT.id) ?? "",
              consequence,
              why: entry.why === "removed" ? ("removed" as const) : ("changed" as const),
              move_to: some(entry.move_to, VIEW_TEXT.id),
              follow_up: some(entry.follow_up, VIEW_TEXT.id),
            },
          ];
        })
        .sort((a, b) => naturalCompare(a.task_id, b.task_id));
      return [{ n: rev, rev, author: some(revision.author, TEXT.person), at: iso(revision.at), note: some(revision.note, PLAN_TEXT.line), impact: capped(impact, PLAN_ROWS.impact) }];
    })
    .sort(byNewest)
    .map(({ n: _n, ...revision }) => revision);

  return {
    id,
    title: line(plan.title, TEXT.title) ?? "",
    state: plan.state,
    outcome: outcomeOf(plan.outcome),
    rev: whole(plan.rev),
    // As the board reads a stage gate it does not know: advice (plans.ts, normalizeBody).
    stage_gate: plan.stage_gate === "enforce" ? "enforce" : "advise",
    goal: somePara(plan.goal, TEXT.long),
    owner: some(plan.owner, TEXT.person),
    current_phase: some(plan.current_phase, TEXT.title),
    summary: plan.state === "closed" ? somePara(plan.summary, PLAN_TEXT.summary) : undefined,
    counts: planCounts(plan.counts),
    not_yet: capped(lines(plan.not_yet, PLAN_TEXT.line), PLAN_ROWS.not_yet),
    phases,
    unplanned: capped(unplanned, ROWS.unplanned),
    holds: capped(holds, PLAN_ROWS.holds),
    proposals: capped(proposals.sort(byNewest), PLAN_ROWS.proposals),
    decided: capped(decided.sort(byNewest), PLAN_ROWS.decided),
    revisions: capped(revisions, PLAN_ROWS.revisions),
  };
}

// --- A list a page at a time (CC-72) ------------------------------------------------------

/** The page of the requests the requests' page shows, and how many of every request wait on a decision. */
export function requestsPageAt(requests: Rows<RequestPageRow>, page?: number): Page<RequestPageRow> & { pending: number } {
  return { ...pageOf(requests.rows, ROWS.requests, page), pending: requests.rows.filter((row) => row.state === "pending").length };
}

/** The page of the plans the plans' page shows. */
export function plansPageAt(plans: Rows<PlanPageRow>, page?: number): Page<PlanPageRow> {
  return pageOf(plans.rows, ROWS.plans, page);
}

/** One phase on one page of a plan: the phase, and the run of its items the page shows. */
type PhaseOnPage = { phase: HeldPhase; from: number; count: number };

/**
 * A plan's pages (CC-72): each a run of its phases in order, at most PAGE_ROWS.phases of
 * them and PAGE_ROWS.items items, with the place of its first item among the plan's. A phase
 * whose items do not all fit goes on from the next page, where it stopped; a phase with no
 * item takes no room but its place. A plan with no phase has one page, empty.
 */
export function planPages(phases: readonly HeldPhase[]): { from: number; phases: PhaseOnPage[] }[] {
  const pages: { from: number; phases: PhaseOnPage[] }[] = [];
  let current: { from: number; phases: PhaseOnPage[] } = { from: 0, phases: [] };
  let taken = 0;
  let seen = 0;
  for (const phase of phases) {
    let start = 0;
    do {
      if (current.phases.length === ROWS.phases || (taken === ROWS.items && start < phase.items.length)) {
        pages.push(current);
        current = { from: seen, phases: [] };
        taken = 0;
      }
      const count = Math.min(ROWS.items - taken, phase.items.length - start);
      current.phases.push({ phase, from: start, count });
      taken += count;
      start += count;
      seen += count;
    } while (start < phase.items.length);
  }
  pages.push(current);
  return pages;
}

/**
 * The page `page` of a plan, from 0, as page.view shows it (CC-72): its run of phases, each
 * with the items the page holds of it, how many of its own are on other pages, and its exit
 * criteria and not-yet, capped across the page's phases in their order; and the rest of the
 * plan, as every page shows it. A page past the plan's last is its last. `item_pages` says
 * which page it is of how many, while there is more than one.
 */
export function planPageAt(plan: HeldPlan, page = 0): PlanPage {
  const pages = planPages(plan.phases);
  const at = Math.min(Math.max(page, 0), pages.length - 1);
  const shown = pages[at]!;
  const exits = room(PLAN_ROWS.exit);
  const notYets = room(PLAN_ROWS.phase_not_yet);
  const phases = shown.phases.map(({ phase, from, count }) => {
    const items = phase.items.slice(from, from + count);
    return {
      key: phase.key,
      heading: phase.heading,
      goal: phase.goal,
      complete: phase.complete,
      exit: exits(phase.exit),
      not_yet: notYets(phase.not_yet),
      items: { rows: items, left_out: phase.items.length - items.length, from: from > 0 ? from : undefined },
    };
  });
  const items = plan.phases.reduce((sum, phase) => sum + phase.items.length, 0);
  const { phases: _all, unplanned, holds, proposals, decided, revisions, ...head } = plan;
  return {
    ...head,
    phases: { rows: phases, left_out: plan.phases.length - phases.length },
    unplanned,
    holds,
    proposals,
    decided,
    revisions,
    item_pages: pages.length > 1 ? { at, of: pages.length, from: shown.from, items } : undefined,
  };
}

/** Whether an id can be a path segment under the board: plain, and not shaped like a key. */
export function plainId(id: string): boolean {
  return /^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$/.test(id) && redact(id) === id;
}

// --- The audit trail and the files' history (CC-33) --------------------------------------

type AuditKind = (typeof AUDIT_KINDS)[number];

/** The audit trail's page: the board's totals, how many tasks match, and one page of them. */
export type AuditPage = {
  totals: Record<AuditKind, number>;
  count: number;
  rows: Rows<{ id: string; title: string; total: number; notable: number; last_at?: string }>;
  next?: string;
};

/** A page of the files changed most recently, each with the task that changed it last. */
export type RecentFilesPage = {
  rows: Rows<{ path: string; task_id: string; title: string; state: string; recorded_at?: string; tasks: number }>;
  next?: string;
};

/** One file's or folder's history: the tasks that changed it, newest first; CC-73: a page of them. */
export type FilePage = {
  path: string;
  folder: boolean;
  tasks: Window<{
    task_id: string;
    title?: string;
    state?: string;
    goal?: string;
    status: string;
    source: "git" | "reported";
    recorded_at?: string;
    files: Rows<string>;
  }>;
};

/** One of a task's audit records: when its close was, who closed it, and the record whole. */
export type AuditRecord = { closed_at?: string; closed_by: string; text: string };

const countOf = (value: unknown) => (typeof value === "number" && Number.isSafeInteger(value) && value >= 0 ? value : 0);

/** A cursor the board issued, as the core hands it back: undefined when it is none, or not one it can send. */
export function boardCursor(value: unknown): string | undefined {
  return typeof value === "string" && value.length <= HISTORY_TEXT.cursor && /^[A-Za-z0-9+/=_-]+$/.test(value) && redact(value) === value
    ? value
    : undefined;
}

/**
 * GET audit: the board's totals by kind, how many tasks match (the board stops counting at
 * 10,000), and one page of them in the order the board sorted them, with the cursor of the
 * next. Null when the answer is not that.
 */
export function auditPageFrom(body: unknown): AuditPage | null {
  if (!isObject(body) || !Array.isArray(body.rows) || !isObject(body.totals)) return null;
  const totals = body.totals;
  const rows = body.rows
    .filter((row): row is Record<string, unknown> => isObject(row) && typeof row.id === "string")
    .map((row) => ({
      id: line(row.id, VIEW_TEXT.id) ?? "",
      title: line(row.title, TEXT.title) ?? "",
      total: countOf(row.total),
      notable: countOf(row.notable),
      last_at: iso(row.last_at),
    }))
    .filter((row) => row.id !== "");
  return {
    totals: Object.fromEntries(AUDIT_KINDS.map((kind) => [kind, countOf(totals[kind])])) as Record<AuditKind, number>,
    count: typeof body.count === "number" ? countOf(body.count) : rows.length,
    rows: capped(rows, HISTORY_ROWS.audit),
    next: boardCursor(body.next_cursor),
  };
}

/** GET files/recent: the files changed most recently, newest first, with the cursor of the next page. */
export function recentFilesPageFrom(body: unknown): RecentFilesPage | null {
  if (!isObject(body) || !Array.isArray(body.files)) return null;
  const rows = body.files
    .filter((file): file is Record<string, unknown> => isObject(file) && typeof file.path === "string" && typeof file.task_id === "string")
    .map((file) => ({
      path: line(file.path, TEXT.path) ?? "",
      task_id: line(file.task_id, VIEW_TEXT.id) ?? "",
      title: line(file.title, TEXT.title) ?? "",
      state: line(file.state, TEXT.name) ?? "",
      recorded_at: iso(file.recorded_at),
      tasks: Math.max(countOf(file.tasks), 1),
    }))
    .filter((file) => file.path !== "" && file.task_id !== "");
  return { rows: capped(rows, HISTORY_ROWS.recent_files), next: boardCursor(body.next) };
}

/**
 * GET files?path=: the tasks that changed a file, or anything under a folder, newest first,
 * each with why (its goal), where it stands, and for a folder the files under it the task
 * changed. Null when the answer is not that. `most`: how many tasks it keeps, a page of them
 * unless the caller holds them all, as a file's page does (CC-73).
 */
export function filePageFrom(body: unknown, path: string, most: number = HISTORY_ROWS.file_tasks): FilePage | null {
  if (!isObject(body) || !Array.isArray(body.touched_by)) return null;
  const folder = typeof body.folder === "boolean" ? body.folder : path.endsWith("/");
  const tasks = body.touched_by
    .filter((task): task is Record<string, unknown> => isObject(task) && typeof task.task_id === "string")
    .map((task) => {
      const files = listOf(task.files)
        .map((file) => line(file, TEXT.path))
        .filter((file): file is string => !!file)
        .sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
      return {
        task_id: line(task.task_id, VIEW_TEXT.id) ?? "",
        title: some(task.title, TEXT.title),
        state: some(task.state, TEXT.name),
        goal: somePara(task.goal, HISTORY_TEXT.goal),
        status: line(task.status, VIEW_TEXT.id) || "touched",
        source: task.source === "reported" ? ("reported" as const) : ("git" as const),
        recorded_at: iso(task.recorded_at),
        // A file's own row names only itself: the files are listed for a folder alone.
        files: folder ? capped(files, HISTORY_ROWS.file_paths) : { rows: [], left_out: 0 },
      };
    })
    .filter((task) => task.task_id !== "");
  return { path: line(typeof body.path === "string" ? body.path : path, TEXT.path) ?? "", folder, tasks: capped(tasks, most) };
}

/**
 * GET tasks/<id>/events with a cursor: one older page of a task's history, worded as its
 * newest page is, newest first, and the cursor of the page after it. Null when the answer
 * is not that.
 */
export function historyPageFrom(body: unknown): { rows: HistoryLine[]; next?: string } | null {
  if (!isObject(body) || !Array.isArray(body.events)) return null;
  const rows = body.events
    .filter(isObject)
    .map(historyLine)
    .sort((a, b) => (a.at === b.at ? 0 : a.at === undefined ? 1 : b.at === undefined ? -1 : a.at > b.at ? -1 : 1));
  return { rows, next: boardCursor(body.next) };
}

/** The cursor of the page after the newest page of a task's events, which page.more reads. */
export function historyNext(body: unknown): string | undefined {
  return isObject(body) ? boardCursor(body.next) : undefined;
}

/**
 * GET tasks/<id>/audit: the records the task's close wrote, newest first, each whole, as the
 * board's export prints them, cut to HISTORY_TEXT.record. A task closes once: three is more
 * than one ever holds.
 */
export function auditRecordsFrom(body: unknown): Rows<AuditRecord> {
  const records = listOf(isObject(body) ? body.audits : undefined)
    .filter((record): record is Record<string, unknown> => isObject(record) && typeof record.body === "string")
    .map((record) => ({
      closed_at: iso(record.closed_at),
      closed_by: line(record.closed_by, TEXT.person) || "the board",
      text: paragraph(record.body, HISTORY_TEXT.record) ?? "",
    }))
    .filter((record) => record.text !== "")
    .reverse();
  return capped(records, HISTORY_ROWS.audits);
}

// --- The zones' owners and the board's settings (CC-34) ---------------------------------

/**
 * A read of a page that the board refused, where the page shows the rest without it: GET
 * zone-owners beside the zone map, and each of the settings' four reads. `missing` when the
 * board has no such route (a 404), as a board older than the route answers.
 */
export class Refused {
  constructor(
    readonly message: string,
    readonly missing: boolean,
  ) {}
}

type Resolution = (typeof OWNER_RESOLUTIONS)[number];

/** Whether the zones' owners are members, and the seats, as the pages show it. */
export type ZoneOwnersView = { determined: boolean; reason?: string; seats?: number };

/**
 * What the zone map and its owners' page keep of their two reads: every zone, by id, with
 * what GET zone-owners said of its owner.
 */
export type ZoneMap = {
  zones: (ZonePageRow & { resolution: Resolution })[];
  owners: ZoneOwnersView;
};

/** A task that declared a zone, and whether it holds write access there now or waits on the owner. */
export type DeclaredTask = { task_id: string; title: string; state: string; mode: Mode; granted: boolean; waiting: boolean };

export type ZoneMapRow = ZonePageRow & {
  resolution: Resolution;
  /** Tasks with write access open on it now: a grant the reader holds names it. */
  open: number;
  /** Its requests waiting on the owner. */
  waiting: number;
  /** The zones of the map its owner answers for, and the requests waiting across them. */
  owner_zones: number;
  owner_waiting: number;
  declared: Rows<DeclaredTask>;
};

export type OwnerPageRow = {
  /** The zone map's address, or "" for the zones that name no owner. */
  owner: string;
  resolution: Resolution;
  high_risk: number;
  zones: Rows<{ id: string; name: string; risk: (typeof RISKS)[number]; default_policy: (typeof POLICIES)[number]; declared: number; waiting: number }>;
  waiting: Rows<{ id: string; task_id: string; task_title?: string; zone_id: string; zone_name?: string; mode: Mode; created_at?: string }>;
};

/** What the reader holds of a board that the zone map and its owners' page show with it. */
export type Live = {
  tasks?: readonly TaskFacts[];
  requests?: readonly RequestFacts[];
  /** A task's grant as the reader last read it. */
  grant: (task: string) => GrantFacts | null | undefined;
};

/** The most zones a map keeps: a board's map is its configuration, a few dozen at most. */
const MAP_MOST = 1_000;

/** What the console says when the board does not say whether the owners are members (apps/dashboard/src/lib/board.ts). */
const OWNERS_UNANSWERED = "This board did not answer whether its zone owners are members, so they are shown unchecked.";

/**
 * GET zones and GET zone-owners: the map, and what the board says of each owner. Null when
 * the zones' answer is not a list of zones. An owners' answer of another shape, or a refusal,
 * leaves every owner unchecked, with the console's sentence for it: it annotates the map and
 * never holds it up (apps/dashboard/src/lib/board.ts, `loadZoneOwners`).
 */
export function zoneMapFrom(zonesBody: unknown, ownersBody: unknown): ZoneMap | null {
  const rows = zoneRowsFrom(zonesBody);
  if (!rows) return null;
  const owners = zoneOwnersFrom(ownersBody);
  // The console's rule: unknown, unless the board could say (zone-owners.ts, resolutionOf).
  const zones = rows.map((zone) => ({
    ...zone,
    resolution: owners.determined ? (owners.byZone.get(zone.id) ?? "unknown") : ("unknown" as Resolution),
  }));
  const view: ZoneOwnersView = { determined: owners.determined };
  if (owners.reason) view.reason = owners.reason;
  if (owners.seats !== undefined) view.seats = owners.seats;
  return { zones, owners: view };
}

/** GET zone-owners, read as the console reads it (apps/dashboard/src/lib/zone-owners.ts, `readZoneOwners`). */
function zoneOwnersFrom(body: unknown): { determined: boolean; reason?: string; seats?: number; byZone: Map<string, Resolution> } {
  if (body instanceof Refused) {
    const reason = body.missing ? OWNERS_UNANSWERED : `Whether these owners are members could not be established: ${body.message}`;
    return { determined: false, reason: line(reason, 500), byZone: new Map() };
  }
  const rows = isObject(body) && typeof body.determined === "boolean" && Array.isArray(body.zones) ? body.zones : null;
  const byZone = new Map<string, Resolution>();
  for (const row of rows ?? []) {
    if (!isObject(row) || typeof row.zone_id !== "string" || !oneOf(OWNER_RESOLUTIONS, row.resolution)) {
      return { determined: false, reason: OWNERS_UNANSWERED, byZone: new Map() };
    }
    byZone.set(line(row.zone_id, 40) ?? "", row.resolution);
  }
  if (!rows || !isObject(body)) return { determined: false, reason: OWNERS_UNANSWERED, byZone };
  if (body.determined !== true) {
    return { determined: false, reason: some(body.reason, 500) ?? OWNERS_UNANSWERED, byZone: new Map() };
  }
  const seats = typeof body.seats === "number" && Number.isSafeInteger(body.seats) && body.seats >= 0 ? body.seats : undefined;
  return { determined: true, seats, byZone };
}

/** The pending requests by zone, and the tasks that hold a grant naming each zone. */
function liveIndex(live: Live) {
  const requests = live.requests ?? [];
  const waitingOn = new Map<string, RequestFacts[]>();
  for (const request of requests) waitingOn.set(request.zoneId, [...(waitingOn.get(request.zoneId) ?? []), request]);
  const granted = new Map<string, Set<string>>();
  for (const task of live.tasks ?? []) {
    if (task.state !== "In Progress") continue;
    const grant = live.grant(task.id);
    if (!grant) continue;
    for (const zone of grant.named ?? grant.zones.map((held) => held.id)) {
      const holders = granted.get(zone) ?? new Set<string>();
      holders.add(task.id);
      granted.set(zone, holders);
    }
  }
  const declaring = new Map<string, TaskFacts[]>();
  for (const task of live.tasks ?? []) {
    for (const zone of task.zones ?? []) declaring.set(zone.id, [...(declaring.get(zone.id) ?? []), task]);
  }
  return { waitingOn, granted, declaring, read: live.tasks !== undefined && live.requests !== undefined };
}

/** The riskiest zone first, then by name, numbers as numbers: the order of the zones' page (CC-72). */
function byRisk(a: { risk: string; name: string }, b: { risk: string; name: string }): number {
  const rank = (risk: string) => RISKS.length - RISKS.indexOf(risk as (typeof RISKS)[number]);
  return rank(b.risk) - rank(a.risk) || a.name.localeCompare(b.name, "en", { numeric: true, sensitivity: "base" });
}

/**
 * The zone map as the console's shows it (apps/dashboard/src/views/Zones.vue): each zone with
 * how many tasks hold write access on it now, the requests waiting on its owner, how much of
 * the map that owner answers for and their whole queue, and the tasks that declared it, the
 * live ones first: those with access open, then those waiting, each in the board's order.
 * `tasks_read` says whether the reader holds the board's tasks and pending requests: until it
 * does, what is live is not known. `page`, from 0, is the page of the map shown, PAGE_ROWS.zones
 * zones a page, the riskiest first, then by name (CC-72).
 */
export function zonesPageWith(
  map: ZoneMap,
  live: Live,
  page?: number,
): { zones: Page<ZoneMapRow>; zone_owners: ZoneOwnersView; tasks_read: boolean } {
  const index = liveIndex(live);
  const ownerOf = new Map(map.zones.map((zone) => [zone.id, zone.owner]));
  const zonesOf = new Map<string, number>();
  for (const zone of map.zones) zonesOf.set(zone.owner, (zonesOf.get(zone.owner) ?? 0) + 1);
  const queueOf = new Map<string, number>();
  for (const request of live.requests ?? []) {
    const owner = ownerOf.get(request.zoneId);
    if (owner !== undefined) queueOf.set(owner, (queueOf.get(owner) ?? 0) + 1);
  }
  // CC-72: the page of the map asked for, every zone on some page: the riskiest first, then by
  // name, as the zones' page orders them, so that each page goes on from the one before.
  const shown = pageOf([...map.zones].sort(byRisk), ROWS.zones, page);
  const rows = shown.rows.map((zone): ZoneMapRow => {
    const holders = index.granted.get(zone.id) ?? new Set<string>();
    const waiting = index.waitingOn.get(zone.id) ?? [];
    const asking = new Set(waiting.map((request) => request.taskId));
    const declared = (index.declaring.get(zone.id) ?? [])
      .map((task) => ({
        task,
        row: {
          task_id: task.id,
          title: task.title,
          state: line(task.state, TEXT.name) ?? "",
          mode: (task.zones?.find((held) => held.id === zone.id)?.write ? "write" : "read") as Mode,
          granted: holders.has(task.id),
          waiting: asking.has(task.id),
        },
      }))
      // Stable, so in the board's order within each.
      .sort((a, b) => Number(b.row.granted) - Number(a.row.granted) || Number(b.row.waiting) - Number(a.row.waiting))
      .map(({ row }) => row);
    return {
      ...zone,
      open: holders.size,
      waiting: waiting.length,
      owner_zones: zonesOf.get(zone.owner) ?? 0,
      owner_waiting: queueOf.get(zone.owner) ?? 0,
      declared: capped(declared, ROWS.zone_tasks),
    };
  });
  return { zones: { rows, left_out: shown.left_out, from: shown.from }, zone_owners: map.owners, tasks_read: index.read };
}

/**
 * The owners' page, the zone map pivoted by the person who answers for it, as the console's
 * (apps/dashboard/src/views/Owners.vue): one row per owner, and one for the zones that name
 * none, with their zones, how many tasks declared each and how many requests wait on it, and
 * the requests waiting on them, newest first. The most waiting first, then the most zones,
 * then by address. An owner's verdict is the board's for their first zone: every zone of the
 * row carries the same address. The zones and the requests are capped across the whole page,
 * in the owners' order.
 */
export function ownersPageWith(map: ZoneMap, live: Live): { owners: Rows<OwnerPageRow>; zone_owners: ZoneOwnersView; tasks_read: boolean } {
  const index = liveIndex(live);
  const names = new Map(map.zones.map((zone) => [zone.id, zone.name]));
  const titles = new Map((live.tasks ?? []).map((task) => [task.id, task.title]));
  const groups = new Map<string, ZoneMap["zones"]>();
  for (const zone of map.zones) groups.set(zone.owner, [...(groups.get(zone.owner) ?? []), zone]);
  const owners = [...groups.entries()]
    .map(([owner, zones]) => {
      const waiting = zones
        .flatMap((zone) => index.waitingOn.get(zone.id) ?? [])
        .sort((a, b) => (b.created ?? 0) - (a.created ?? 0) || naturalCompare(b.id, a.id));
      return { owner, zones, waiting };
    })
    .sort(
      (a, b) =>
        b.waiting.length - a.waiting.length || b.zones.length - a.zones.length || (a.owner === "" ? 1 : b.owner === "" ? -1 : naturalCompare(a.owner, b.owner)),
    );
  let zoneRoom: number = ROWS.owner_zones;
  let waitingRoom: number = ROWS.owner_waiting;
  const rows = owners.slice(0, ROWS.owners).map(({ owner, zones, waiting }): OwnerPageRow => {
    const zoneRows = zones.slice(0, Math.max(zoneRoom, 0)).map((zone) => ({
      id: zone.id,
      name: zone.name,
      risk: zone.risk,
      default_policy: zone.default_policy,
      declared: index.declaring.get(zone.id)?.length ?? 0,
      waiting: index.waitingOn.get(zone.id)?.length ?? 0,
    }));
    zoneRoom -= zoneRows.length;
    const waitingRows = waiting.slice(0, Math.max(waitingRoom, 0)).map((request) => ({
      id: request.id,
      task_id: request.taskId,
      task_title: titles.get(request.taskId) || undefined,
      zone_id: request.zoneId,
      zone_name: names.get(request.zoneId) || undefined,
      mode: request.mode,
      created_at: request.created === undefined ? undefined : new Date(request.created).toISOString(),
    }));
    waitingRoom -= waitingRows.length;
    return {
      owner,
      resolution: zones[0]?.resolution ?? "unknown",
      high_risk: zones.filter((zone) => zone.risk === "high").length,
      zones: { rows: zoneRows, left_out: zones.length - zoneRows.length },
      waiting: { rows: waitingRows, left_out: waiting.length - waitingRows.length },
    };
  });
  return { owners: { rows, left_out: Math.max(owners.length - ROWS.owners, 0) }, zone_owners: map.owners, tasks_read: index.read };
}

/** One part of the board's settings: what the board answered, or why it could not be read. */
export type SettingsPart<T> = ({ state: "read" } & T) | { state: "unread"; message: string };

/** What the settings page keeps of its four reads. */
export type SettingsRead = {
  mode: SettingsPart<{ mode: (typeof REPO_MODES)[number]; chosen: boolean }>;
  failure_policy: SettingsPart<{ policy: (typeof FAILURE_POLICIES)[number] }>;
  pr_policy: SettingsPart<{ pr_open: boolean; github_repo?: string; credential?: string; never: Rows<string> }>;
  proof: SettingsPart<{ url_labels: Rows<string>; notes?: string; ci_required: Rows<string> }>;
};

export type SettingsPage = SettingsRead & { gates: SettingsPart<{ tasks: number; counts: Rows<{ gate: string; tasks: number }> }> };

/**
 * GET mode, GET failure-policy, GET pr-policy and GET proof-config, in that order: each part
 * as the board answered it (apps/api/src/routes/board-config.ts), or, for one it refused or
 * answered in another shape, the board's sentence. Where a verifier looks is kept by its
 * labels alone: the app shows no address (apps/api/src/proofs.ts, `ProofConfig`).
 */
export function settingsFrom(bodies: readonly unknown[], board: string): SettingsRead {
  const shape = `${board} answered in a shape this app cannot read.`;
  const part = <T>(body: unknown, read: (body: Record<string, unknown>) => T | null): SettingsPart<T> => {
    if (body instanceof Refused) return { state: "unread", message: line(body.message, 500) ?? shape };
    const value = isObject(body) ? read(body) : null;
    return value ? { state: "read", ...value } : { state: "unread", message: shape };
  };
  const names = (value: unknown, max: number) =>
    capped(
      listOf(value)
        .map((item) => line(item, TEXT.name))
        .filter((item): item is string => !!item),
      max,
    );
  return {
    mode: part(bodies[0], (body) =>
      oneOf(REPO_MODES, body.mode) && typeof body.chosen === "boolean" ? { mode: body.mode, chosen: body.chosen } : null,
    ),
    failure_policy: part(bodies[1], (body) => (oneOf(FAILURE_POLICIES, body.policy) ? { policy: body.policy } : null)),
    pr_policy: part(bodies[2], (body) =>
      typeof body.pr_open === "boolean"
        ? {
            pr_open: body.pr_open,
            github_repo: some(body.github_repo, TEXT.name),
            credential: some(body.credential, TEXT.name),
            never: names(body.never, ROWS.never),
          }
        : null,
    ),
    proof: part(bodies[3], (body) =>
      Array.isArray(body.urls)
        ? {
            url_labels: names(
              body.urls.map((url) => (isObject(url) ? url.label : undefined)),
              ROWS.proof_urls,
            ),
            notes: somePara(body.notes, TEXT.long),
            ci_required: names(body.ci_required, ROWS.ci_required),
          }
        : null,
    ),
  };
}

/**
 * The settings page with the quality gates in use, from the tasks the reader holds, as the
 * console's Settings › Quality gates counts them over the board's task list: how many tasks
 * carry each gate, the most carried first, and how many tasks there are.
 */
export function settingsPageWith(read: SettingsRead, tasks: readonly TaskFacts[] | undefined): SettingsPage {
  if (!tasks) {
    return { ...read, gates: { state: "unread", message: "The board's tasks have not been read yet, so how many carry each gate is unknown rather than zero." } };
  }
  const counts = new Map<string, number>();
  for (const task of tasks) if (task.gate) counts.set(task.gate, (counts.get(task.gate) ?? 0) + 1);
  const rows = [...counts.entries()]
    .map(([gate, n]) => ({ gate, tasks: n }))
    .sort((a, b) => b.tasks - a.tasks || naturalCompare(a.gate, b.gate));
  return { ...read, gates: { state: "read", tasks: tasks.length, counts: capped(rows, ROWS.gates) } };
}

// --- The task page complete (CC-73) ----------------------------------------------------

/**
 * A page of a list the core holds whole: its rows, how many it leaves out before and after
 * them, and `from`, where they start, from 0, when not at the first.
 */
export type Window<Row> = Rows<Row> & { from?: number };

/**
 * The page of `list` that holds row `from`: pages of `size` rows from the first, the last
 * page when `from` is past the end. A list of one page or less is shown whole.
 */
export function windowOf<Row>(list: Rows<Row>, from: number, size: number): Window<Row> {
  const total = list.rows.length + list.left_out;
  const start = windowStart(list.rows.length, from, size);
  const rows = list.rows.slice(start, start + size);
  return start > 0 ? { rows, left_out: total - rows.length, from: start } : { rows, left_out: total - rows.length };
}

/** Where the page that holds row `from` starts, among `held` rows in pages of `size`. */
export function windowStart(held: number, from: number, size: number): number {
  if (held <= size || from <= 0) return 0;
  const last = Math.floor((held - 1) / size) * size;
  return Math.min(Math.floor(from / size) * size, last);
}

/** An open task that expects or touched the same files as the task: overlap.ts, `Overlap`. */
export type OverlapRow = { task_id: string; title: string; state: string; paths: Rows<string>; how: (typeof OVERLAP_HOW)[number] };

/** A task's overlaps as its page holds them: not read yet, read, or why the board's answer could not be. */
export type Overlaps = { state: "unread" } | { state: "read"; rows: Window<OverlapRow> } | { state: "failed"; message: string };

/**
 * The board's overlaps (pow/commitcycle apps/api/src/overlap.ts, overlapsFor): every open task
 * but `id` that expects the same files, or touched them, in the board's order, each once.
 * Null when the list is not that.
 */
export function overlapRowsFrom(value: unknown, id: string): OverlapRow[] | null {
  if (!Array.isArray(value)) return null;
  const rows: OverlapRow[] = [];
  for (const entry of value) {
    if (!isObject(entry)) continue;
    const taskId = some(entry.task_id, VIEW_TEXT.id);
    if (!taskId || taskId === id || rows.some((row) => row.task_id === taskId)) continue;
    const paths = listOf(entry.paths)
      .map((path) => some(path, TASK_PAGE_TEXT.related))
      .filter((path): path is string => path !== undefined);
    rows.push({
      task_id: taskId,
      title: line(entry.title, TASK_PAGE_TEXT.related) ?? "",
      state: line(entry.state, TASK_PAGE_TEXT.state) ?? "",
      paths: capped(paths, OVERLAP_PATHS),
      how: entry.how === "touched" ? "touched" : "expected",
    });
  }
  return rows;
}

/** GET tasks/<id>/overlaps's answer, `{overlaps: [...]}`, every row held. Null when the answer is not that. */
export function overlapsFrom(body: unknown, id: string): Extract<Overlaps, { state: "read" }> | null {
  const rows = isObject(body) ? overlapRowsFrom(body.overlaps, id) : null;
  return rows && { state: "read", rows: { rows, left_out: 0 } };
}

/**
 * The address of each of a task's pull requests, by number, from its dossier: kept by the
 * core to link the pull request on the page, and never shown or sent.
 */
export function prUrlsFrom(dossier: unknown): Map<number, string> {
  const urls = new Map<number, string>();
  for (const pr of listOf(isObject(dossier) ? dossier.prs : undefined)) {
    if (!isObject(pr) || typeof pr.number !== "number" || !Number.isSafeInteger(pr.number) || typeof pr.url !== "string") continue;
    if (!urls.has(pr.number)) urls.set(pr.number, pr.url);
  }
  return urls;
}
