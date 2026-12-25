// Every message the app and the core exchange, as schemas. PROTOCOL.md describes
// them in words, and core/protocol/fixtures/ holds one example of each: the tests on
// both sides decode every fixture with these definitions and fail on a field they
// do not know.

import { anyOf, array, bool, int, literal, object, str, type Schema } from "./schema.ts";

/** Bumped when a message changes shape. The app sends its own at hello. */
export const PROTOCOL = 1;

/** The most boards one Mac holds keys for. */
export const MAX_BOARDS = 20;

export const DEFAULT_TIMEOUT_MS = 10_000;
export const MIN_TIMEOUT_MS = 100;
export const MAX_TIMEOUT_MS = 60_000;

// A number id is a whole number both sides hold exactly: up to 2^53 - 1, past which
// JavaScript would echo a different number.
const requestId = anyOf(int({ min: 1, max: Number.MAX_SAFE_INTEGER }), str({ max: 100, pattern: /^\S+$/ }));
const isoTime = str({ max: 40, pattern: /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z$/ });
const boardId = str({ max: 127, pattern: /^[a-z0-9][a-z0-9._-]{0,62}\/[a-z0-9][a-z0-9._-]{0,62}$/ });
const baseUrl = str({ max: 200, pattern: /^https?:\/\/[^\s/?#]+\/?$/ });
const message = str({ max: 500 });

export const BOARD_STATUSES = [
  "unchecked",
  "ok",
  "not_paired",
  "wrong_board",
  "rejected",
  "too_old",
  "paused",
  "outside_perimeter",
  "unreachable",
] as const;
export type BoardStatus = (typeof BOARD_STATUSES)[number];

/** A board's status in its view: the statuses above, and updating while a full read is under way. */
export const VIEW_STATUSES = [...BOARD_STATUSES, "updating"] as const;
export type ViewStatus = (typeof VIEW_STATUSES)[number];

/** The most rows each list of a board's view holds; each list says how many it left out. */
export const VIEW_ROWS = {
  in_progress: 30,
  in_review: 30,
  todo: 30,
  requests: 20,
  zones: 30,
  plans: 20,
  /** The zones of one task's grant. */
  grant_zones: 4,
  /**
   * What happened on the board, from its own events the reader read in its feed (CC-32):
   * the newest 15, so that the largest view stays under VIEW_MAX_BYTES.
   */
  events: 15,
} as const;

/**
 * The most ids of rows it left out that each of the lists notifications read carries, in
 * the list's order: the tasks In Progress, the tasks In Review and the access requests
 * (CC-7). The app then tells an item new, or gone, beyond the rows, up to this many.
 */
export const VIEW_LEFT_OUT_IDS = 100;

/** The most UTF-16 code units each text of a view holds, its ellipsis included. */
export const VIEW_TEXT = {
  /** Ids of tasks, requests, zones and plans, and a plan's item. */
  id: 40,
  /** A task's or a plan's title, and a plan's current phase. */
  title: 120,
  /** A task's non-goals, and a request's reason and alternative. */
  long: 300,
  /** Who asked for access, and a zone's owner. */
  person: 100,
  /** A zone's name. */
  name: 60,
} as const;

/** The most bytes one board's view may encode to: a quarter of the app's 1 MiB line. */
export const VIEW_MAX_BYTES = 256 * 1024;

/**
 * The most rows the room may ask a view's lists of tasks In Progress and In Review for,
 * 30 at a time ('Show 30 more'), with board.view's `rows`.
 */
export const VIEW_ROWS_MOST = 150;

/**
 * The most bytes a view asked for more rows may encode to: half of the app's 1 MiB line.
 * At its first 30 rows a view stays under VIEW_MAX_BYTES.
 */
export const VIEW_MOST_MAX_BYTES = 512 * 1024;

/** What a page is of: a task, the board's access requests, its zones, its plans, or a plan. */
export const PAGE_KINDS = ["task", "requests", "zones", "plans", "plan"] as const;
/**
 * A page's state: loading until its first read ends; content; not_found, the board has no
 * such task or plan; unreachable, the last read met no answer, with the facts of the last
 * good read if there was one; not_paired, the board stopped taking this Mac's key, or the
 * core holds none for it any more; refused, the board answered the read with a refusal, or
 * in a shape this app cannot read.
 */
export const PAGE_STATES = ["loading", "content", "not_found", "unreachable", "not_paired", "refused"] as const;
/** The parts of a hand-in note, by its headings (pow/commitcycle apps/api/src/handin.ts). */
export const NOTE_PARTS = ["done", "beyond", "different", "verification", "review", "danger"] as const;
/** A plan item's state (pow/commitcycle apps/api/src/plans.ts, ItemState). */
export const ITEM_STATES = ["unfiled", "open", "in_progress", "in_review", "stale", "declared", "proved"] as const;
export const REQUEST_STATES = ["pending", "approved", "denied"] as const;
export const PR_STATES = ["open", "draft", "merged", "closed"] as const;

/** The most rows each list of a page holds; each list says how many it left out. */
export const PAGE_ROWS = {
  topics: 12,
  criteria: 40,
  task_zones: 30,
  files: 100,
  prs: 10,
  /** The items of one part of a hand-in note. */
  note_items: 12,
  /** One page of a task's history, the newest: the board's own page of 25. */
  history: 25,
  requests: 60,
  zones: 60,
  /** The paths of one zone. */
  zone_paths: 12,
  plans: 50,
  phases: 12,
  /** The items of a whole plan, in its phases' order; each phase says how many of its own it left out. */
  items: 60,
  /** The tasks of one item. */
  item_tasks: 3,
  unplanned: 30,
} as const;

/** The most UTF-16 code units each text of a page holds, its ellipsis included. */
export const PAGE_TEXT = {
  /** A task's or a plan's title, a phase's heading, an item's text. */
  title: 300,
  /** A task's goal and non-goals, a plan's goal. */
  long: 3_000,
  /**
   * A criterion and its evidence, an item of a hand-in note, a request's reason and
   * alternative, a line of history, a phase's goal, why an item is in its state.
   */
  line: 500,
  /** A hand-in note the board could not read by its headings, whole. */
  note: 8_000,
  /** A file's path. */
  path: 300,
  /** One of a zone's paths. */
  glob: 120,
  /** A person or an agent, a zone's owner. */
  person: 100,
  /** A zone's name, a topic, a branch's quality gate, a task's state. */
  name: 100,
} as const;

/** The most bytes one page may encode to: half of the app's 1 MiB line. */
export const PAGE_MAX_BYTES = 512 * 1024;

export const PRIORITIES = ["urgent", "high", "medium", "low", "none"] as const;
export const RISKS = ["high", "medium", "low"] as const;
export const POLICIES = ["deny", "read-only", "open"] as const;
export const PLAN_STATES = ["active", "draft", "closed"] as const;
export const ACCESS_MODES = ["read", "write"] as const;
/**
 * What happened, as the board's own events in its feed say it, that the app's notifications
 * announce (CC-32): an access request approved or denied, and a task closed, sent back,
 * paused or canceled.
 */
export const EVENT_KINDS = ["approved", "denied", "closed", "sent_back", "paused", "canceled"] as const;
/** A view's counts of tasks, one for each of the board's states. */
export const STATE_COUNTS = ["triage", "todo", "in_progress", "in_review", "done", "canceled"] as const;
/** The counts of a plan's summary, as the board gives them. */
export const PLAN_COUNTS = [
  "unfiled",
  "open",
  "in_progress",
  "in_review",
  "stale",
  "declared",
  "proved",
  "items",
  "unplanned",
  "holds",
  "proposals",
] as const;

// --- A plan's page, complete (CC-30) ----------------------------------------------------

/** Whether a plan's phases advise or enforce their order (pow/commitcycle apps/api/src/plans.ts, StageGate). */
export const STAGE_GATES = ["advise", "enforce"] as const;
/** Where a proposal came from: a hand-in's "Different from the ask" or "Beyond the ask", or a note (plans.ts, ProposalKind). */
export const PROPOSAL_KINDS = ["different", "beyond", "note"] as const;
/** What a change to a plan did to one task (plans.ts, Consequence). */
export const PLAN_CONSEQUENCES = ["cancel", "unplanned", "move", "rebind", "stale", "confirm", "follow_up", "defer"] as const;

/**
 * The most rows each list of a plan's page holds beyond its phases and items (CC-30); each
 * list says how many it left out. Sized so that the largest plan page, every list full and
 * every text at its length, stays under PAGE_MAX_BYTES beside the 60 items.
 */
export const PLAN_PAGE_ROWS = {
  /** What the whole plan leaves for later. */
  not_yet: 10,
  /** The exit criteria of the whole plan, in its phases' order; each phase says how many of its own it left out. */
  exit: 20,
  /** What the phases leave for later, in their order, as the exit criteria are. */
  phase_not_yet: 12,
  /** The tasks on hold. */
  holds: 12,
  /** The open proposals, newest first. */
  proposals: 10,
  /** The decided proposals, newest first: the ten the console lists. */
  decided: 10,
  /** The revisions, newest first. */
  revisions: 8,
  /** The tasks one revision touched. */
  impact: 3,
} as const;

/** The most UTF-16 code units each of those texts holds, its ellipsis included. */
export const PLAN_PAGE_TEXT = {
  /**
   * An exit criterion, a line of not yet, why a task is on hold, a proposal (its line
   * breaks kept), why a proposal was decided, a revision's note.
   */
  line: 300,
  /** A closed plan's summary, its line breaks kept: the board keeps 2,000. */
  summary: 2_000,
} as const;

// --- Plans from the Mac (CC-39) ----------------------------------------------------------

/**
 * The sizes a plan may have, as the board holds it (pow/commitcycle apps/api/src/plans.ts,
 * PLAN_LIMITS, and routes/plans.ts, PLAN_MARKDOWN_MAX): what plan.body answers whole and
 * what a change carries, never cut, since a cut text sent back would change the plan.
 */
export const PLAN_LIMITS = {
  title: 200,
  goal: 4_000,
  /** An item, an exit criterion, a line of not yet, an item's consumer. */
  text: 600,
  phases: 30,
  items_per_phase: 100,
  items: 300,
  exit_per_phase: 30,
  not_yet_per_phase: 30,
  /** A change's note, a proposal, a closing summary, why a proposal was rejected. */
  note: 2_000,
  /** The Markdown a plan is made from. */
  markdown: 200_000,
} as const;
/** How a plan ends (plans.ts, PlanOutcome). */
export const PLAN_OUTCOMES = ["achieved", "abandoned"] as const;
/** What a person answers a proposal (routes/plans.ts:487). */
export const PROPOSAL_DECISIONS = ["accept", "reject"] as const;
/** The writes the board previews before they are sent: a change to a plan, as each credential sends it. */
export const PREVIEW_ACTIONS = ["plan.change", "plan.change.person"] as const;
/**
 * What a change does to a plan, a line each, as the board's preview says it (plans.ts,
 * PlanDiff): its title, goal or stage gate; an item added, removed, reworded or moved to
 * another phase; a phase added, removed or renamed; an exit criterion or a line of not yet
 * added or removed, a phase's or the whole plan's.
 */
export const PLAN_CHANGE_KINDS = [
  "title",
  "goal",
  "stage_gate",
  "item_added",
  "item_removed",
  "item_changed",
  "item_moved",
  "phase_added",
  "phase_removed",
  "phase_renamed",
  "exit_added",
  "exit_removed",
  "not_yet_added",
  "not_yet_removed",
  "plan_not_yet_added",
  "plan_not_yet_removed",
] as const;
/** The most rows each list of a preview holds; each says how many it left out. */
export const PREVIEW_ROWS = {
  /** What the change does to the plan. */
  changes: 60,
  /** The tasks it touches, each with its choices: one left out takes the board's default. */
  impact: 60,
} as const;
/** The most UTF-16 code units each text of a preview holds, its ellipsis included. */
export const PREVIEW_TEXT = { line: 300 } as const;
/** The most tasks a done change names whose consequence could not land. */
export const WRITE_FAILED_ROWS = 10;
/** The most bytes plan.body may encode to: half of the app's 1 MiB line. */
export const PLAN_BODY_MAX_BYTES = 512 * 1024;

/** What board.refresh did. */
export const REFRESH_OUTCOMES = ["reading", "too_soon", "paused", "not_paired", "hidden"] as const;

/**
 * What find finds (CC-24): a task, a zone or a plan; and, in the list an empty query gives,
 * a pending access request.
 */
export const FIND_KINDS = ["task", "zone", "plan", "request"] as const;
/** The most matches one find answers, over every board, and how many it answers unless asked for fewer. */
export const FIND_ROWS = 50;
/** The longest query find takes, in UTF-16 code units. */
export const FIND_QUERY_MAX = 200;

// --- The board's lists (CC-31) ----------------------------------------------------------

/**
 * The board's task states (pow/commitcycle packages/contracts/src/states.ts), in the order
 * the board's lists draw their columns: the console's five, and Canceled, which the console
 * counts and draws no column for.
 */
export const BOARD_LIST_STATES = ["Triage", "Todo", "In Progress", "In Review", "Done", "Canceled"] as const;
/** The spec's four answers, in the gate's order (pow/commitcycle apps/api/src/rules.ts, validateSpec). */
export const SPEC_FIELDS = ["goal", "non_goals", "acceptance_criteria", "affected_zones"] as const;
/**
 * Why a task is stuck, as the console's Stuck filter has it: a Todo the gate would refuse,
 * for its spec, a zone the zone map does not hold, or a high-risk zone whose access request
 * waits on its owner; or a task In Progress with no grant behind it.
 */
export const STUCK_REASONS = ["spec", "zone", "approval", "grant"] as const;
/** The most rows each list of the board's lists holds; each list says how many it left out. */
export const BOARD_LIST_ROWS = {
  /** The rows of one column. */
  column: 30,
  /** The zones one row names, and its topics. */
  row_zones: 3,
  row_topics: 2,
  /** The filters' choices: zones, owners, topics and plans. */
  zones: 60,
  owners: 60,
  topics: 30,
  plans: 50,
} as const;
/** The most bytes one board's lists may encode to: half of the app's 1 MiB line. */
export const BOARD_LIST_MAX_BYTES = 512 * 1024;
/**
 * The writes the core can send a board (CC-29): a closed list, each with its typed fields,
 * which board.write names by action. Never a method or a path: the core maps each action to
 * its one request itself (board/writes.ts, WRITES).
 */
export const WRITE_ACTIONS = [
  "access.decide",
  // CC-39: plans. A machine key's first, then a person's session's (board/plan-writes.ts).
  "plan.create",
  "plan.change",
  "plan.propose",
  "plan.link",
  "plan.unlink",
  "plan.change.person",
  "plan.activate",
  "plan.close",
  "plan.exit",
  "plan.decide",
  "plan.confirm",
  "plan.link.person",
  "plan.unlink.person",
] as const;
/** What a decision on an access request says, as the board spells it (routes/access.ts:61). */
export const DECISIONS = ["approved", "denied"] as const;
/** How a write ended: the board did it, refused it in its own words, or no usable answer came. */
export const WRITE_STATUSES = ["done", "refused", "failed"] as const;
/** The most UTF-16 code units of the board's own words a refused write carries: whole, as the board wrote them. */
export const WRITE_REFUSAL_MAX = 2_000;

export const ERROR_CODES = [
  "malformed",
  "unknown_method",
  "invalid_params",
  "protocol_mismatch",
  "unknown_board",
  "unknown_pairing",
  "unknown_page",
  "over_budget",
  "timeout",
  "internal",
] as const;
export type ErrorCode = (typeof ERROR_CODES)[number];

/** What the core knows of one board. Never its key. */
const boardState = object(
  {
    board: boardId,
    base: baseUrl,
    status: str({ values: BOARD_STATUSES }),
    message,
    until: isoTime,
    checked_at: isoTime,
    last_ok_at: isoTime,
  },
  ["message", "until", "checked_at", "last_ok_at"],
);

const count = int({ min: 0, max: Number.MAX_SAFE_INTEGER });
const revision = str({ max: 16, pattern: /^[0-9a-f]{16}$/ });
const viewText = (max: number) => str({ max });
const rows = (row: Schema, max: number): Schema => object({ rows: array(row, max), left_out: count });
/** A list that carries the ids of the rows it left out, up to VIEW_LEFT_OUT_IDS (CC-7). */
const rowsWithIds = (row: Schema, max: number): Schema =>
  object(
    { rows: array(row, max), left_out: count, left_out_ids: array(viewText(VIEW_TEXT.id), VIEW_LEFT_OUT_IDS) },
    ["left_out_ids"],
  );
const counts = (keys: readonly string[]): Schema => object(Object.fromEntries(keys.map((key) => [key, count])));
const mode = str({ values: ACCESS_MODES });

/** What one board's view holds: PROTOCOL.md, "A board's view". */
const boardView = object(
  {
    board: boardId,
    status: str({ values: VIEW_STATUSES }),
    message,
    until: isoTime,
    last_ok_at: isoTime,
    counts: counts(STATE_COUNTS),
    in_progress: rowsWithIds(
      object(
        {
          id: viewText(VIEW_TEXT.id),
          title: viewText(VIEW_TEXT.title),
          plan_id: viewText(VIEW_TEXT.id),
          plan_item: viewText(VIEW_TEXT.id),
          grant: anyOf(
            object({ state: literal("unread") }),
            object({ state: literal("none") }),
            object(
              {
                state: literal("granted"),
                expires: isoTime,
                zones: rows(
                  object({ id: viewText(VIEW_TEXT.id), mode, expires: isoTime }, ["expires"]),
                  VIEW_ROWS.grant_zones,
                ),
              },
              ["expires"],
            ),
          ),
        },
        ["plan_id", "plan_item"],
      ),
      VIEW_ROWS_MOST,
    ),
    in_review: rowsWithIds(
      object({ id: viewText(VIEW_TEXT.id), title: viewText(VIEW_TEXT.title), updated_at: isoTime }, ["updated_at"]),
      VIEW_ROWS_MOST,
    ),
    todo: rows(
      object(
        {
          id: viewText(VIEW_TEXT.id),
          title: viewText(VIEW_TEXT.title),
          priority: str({ values: PRIORITIES }),
          created_at: isoTime,
        },
        ["created_at"],
      ),
      VIEW_ROWS.todo,
    ),
    requests: rowsWithIds(
      object(
        {
          id: viewText(VIEW_TEXT.id),
          task_id: viewText(VIEW_TEXT.id),
          task_title: viewText(VIEW_TEXT.title),
          task_non_goals: viewText(VIEW_TEXT.long),
          zone_id: viewText(VIEW_TEXT.id),
          zone_name: viewText(VIEW_TEXT.name),
          mode,
          reason: viewText(VIEW_TEXT.long),
          alternative: viewText(VIEW_TEXT.long),
          requested_by: viewText(VIEW_TEXT.person),
          created_at: isoTime,
        },
        ["task_title", "task_non_goals", "zone_name", "created_at"],
      ),
      VIEW_ROWS.requests,
    ),
    zones: rows(
      object({
        id: viewText(VIEW_TEXT.id),
        name: viewText(VIEW_TEXT.name),
        risk: str({ values: RISKS }),
        owner: viewText(VIEW_TEXT.person),
        default_policy: str({ values: POLICIES }),
        path_count: count,
      }),
      VIEW_ROWS.zones,
    ),
    plans: rows(
      object(
        {
          id: viewText(VIEW_TEXT.id),
          title: viewText(VIEW_TEXT.title),
          state: str({ values: PLAN_STATES }),
          counts: counts(PLAN_COUNTS),
          current_phase: viewText(VIEW_TEXT.title),
        },
        ["current_phase"],
      ),
      VIEW_ROWS.plans,
    ),
    // What happened, from the board's own events in its feed (CC-32).
    events: rows(
      object(
        {
          t: isoTime,
          kind: str({ values: EVENT_KINDS }),
          task_id: viewText(VIEW_TEXT.id),
          task_title: viewText(VIEW_TEXT.title),
          zone_name: viewText(VIEW_TEXT.name),
          mode,
        },
        ["task_title", "zone_name", "mode"],
      ),
      VIEW_ROWS.events,
    ),
  },
  ["message", "until", "last_ok_at", "counts", "in_progress", "in_review", "todo", "requests", "zones", "plans", "events"],
);

const pageText = (max: number) => str({ max });
/** An id the core can put in a path under the board: a task's or a plan's. */
const plainId = str({ max: 40, pattern: /^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$/ });
/** A page's place: what it is of. */
const place = anyOf(
  object({ kind: literal("task"), id: plainId }),
  object({ kind: literal("plan"), id: plainId }),
  object({ kind: str({ values: ["requests", "zones", "plans"] }) }),
);
/** The core's own name for an open page. */
const pageId = str({ max: 40, pattern: /^page-[0-9]{1,15}$/ });
const grantView = anyOf(
  object({ state: literal("unread") }),
  object({ state: literal("none") }),
  object(
    {
      state: literal("granted"),
      expires: isoTime,
      zones: rows(object({ id: viewText(VIEW_TEXT.id), mode, expires: isoTime }, ["expires"]), VIEW_ROWS.grant_zones),
    },
    ["expires"],
  ),
);
const planCounts = counts(PLAN_COUNTS);

/** A task's page: PROTOCOL.md, "A page". */
const taskPage = object(
  {
    id: plainId,
    title: pageText(PAGE_TEXT.title),
    state: pageText(PAGE_TEXT.name),
    priority: str({ values: PRIORITIES }),
    topics: rows(pageText(PAGE_TEXT.name), PAGE_ROWS.topics),
    goal: pageText(PAGE_TEXT.long),
    non_goals: pageText(PAGE_TEXT.long),
    quality_gate: pageText(PAGE_TEXT.name),
    branch: pageText(PAGE_TEXT.path),
    owner: pageText(PAGE_TEXT.person),
    requested_by: pageText(PAGE_TEXT.person),
    plan_id: viewText(VIEW_TEXT.id),
    plan_item: viewText(VIEW_TEXT.id),
    created_at: isoTime,
    updated_at: isoTime,
    criteria: rows(
      object(
        { text: pageText(PAGE_TEXT.line), checked_by: pageText(PAGE_TEXT.person), checked_at: isoTime, evidence: pageText(PAGE_TEXT.line) },
        ["checked_by", "checked_at", "evidence"],
      ),
      PAGE_ROWS.criteria,
    ),
    zones: rows(object({ id: viewText(VIEW_TEXT.id), mode }), PAGE_ROWS.task_zones),
    grant: grantView,
    files: rows(object({ path: pageText(PAGE_TEXT.path), status: viewText(VIEW_TEXT.id) }), PAGE_ROWS.files),
    note: object(
      {
        kind: str({ values: ["hand_in", "reply"] }),
        at: isoTime,
        author: pageText(PAGE_TEXT.person),
        parts: array(
          object({ part: str({ values: NOTE_PARTS }), items: rows(pageText(PAGE_TEXT.line), PAGE_ROWS.note_items) }),
          NOTE_PARTS.length,
        ),
        text: pageText(PAGE_TEXT.note),
      },
      ["at", "author", "text"],
    ),
    prs: rows(
      object({ number: int({ min: 0, max: Number.MAX_SAFE_INTEGER }), title: pageText(PAGE_TEXT.title), state: str({ values: PR_STATES }) }),
      PAGE_ROWS.prs,
    ),
    history: object({
      rows: array(
        object(
          { at: isoTime, head: pageText(PAGE_TEXT.line), note: pageText(PAGE_TEXT.line), by: pageText(PAGE_TEXT.person) },
          ["at", "note", "by"],
        ),
        PAGE_ROWS.history,
      ),
      more: bool(),
    }),
  },
  [
    "goal",
    "non_goals",
    "quality_gate",
    "branch",
    "owner",
    "requested_by",
    "plan_id",
    "plan_item",
    "created_at",
    "updated_at",
    "note",
  ],
);

const requestPageRow = object(
  {
    id: viewText(VIEW_TEXT.id),
    task_id: viewText(VIEW_TEXT.id),
    task_title: pageText(PAGE_TEXT.title),
    zone_id: viewText(VIEW_TEXT.id),
    zone_name: pageText(PAGE_TEXT.name),
    mode,
    reason: pageText(PAGE_TEXT.line),
    alternative: pageText(PAGE_TEXT.line),
    requested_by: pageText(PAGE_TEXT.person),
    state: str({ values: REQUEST_STATES }),
    decided_by: pageText(PAGE_TEXT.person),
    decided_at: isoTime,
    created_at: isoTime,
  },
  ["task_title", "zone_name", "decided_by", "decided_at", "created_at"],
);

const zonePageRow = object({
  id: viewText(VIEW_TEXT.id),
  name: pageText(PAGE_TEXT.name),
  risk: str({ values: RISKS }),
  owner: pageText(PAGE_TEXT.person),
  default_policy: str({ values: POLICIES }),
  paths: rows(pageText(PAGE_TEXT.glob), PAGE_ROWS.zone_paths),
});

const planPageRow = object(
  {
    id: viewText(VIEW_TEXT.id),
    title: pageText(PAGE_TEXT.title),
    state: str({ values: PLAN_STATES }),
    outcome: str({ values: ["achieved", "abandoned"] }),
    counts: planCounts,
    current_phase: pageText(PAGE_TEXT.title),
    updated_at: isoTime,
  },
  ["outcome", "current_phase", "updated_at"],
);

const itemTask = object({
  task_id: viewText(VIEW_TEXT.id),
  title: viewText(VIEW_TEXT.title),
  state: pageText(PAGE_TEXT.name),
  current: bool(),
  unbound: bool(),
});

const planLine = pageText(PLAN_PAGE_TEXT.line);
const planTask = { task_id: viewText(VIEW_TEXT.id), title: viewText(VIEW_TEXT.title), state: pageText(PAGE_TEXT.name) };
/** CC-39: `hash`, the board's for the criterion's text, which a check names it by (plans.ts, ExitView). */
const exitHash = str({ max: 32, pattern: /^[0-9a-f]{32}$/ });
const exitCriterion = object(
  { text: planLine, checked_by: pageText(PAGE_TEXT.person), checked_at: isoTime, hash: exitHash },
  ["checked_by", "checked_at", "hash"],
);
const openProposal = object(
  {
    n: count,
    kind: str({ values: PROPOSAL_KINDS }),
    task_id: viewText(VIEW_TEXT.id),
    item_ref: viewText(VIEW_TEXT.id),
    text: planLine,
    author: pageText(PAGE_TEXT.person),
  },
  ["task_id", "item_ref", "author"],
);
const decidedProposal = object(
  {
    n: count,
    state: str({ values: ["accepted", "rejected"] }),
    decided_by: pageText(PAGE_TEXT.person),
    reason: planLine,
    rev: count,
  },
  ["decided_by", "reason", "rev"],
);
const planRevision = object(
  {
    rev: count,
    author: pageText(PAGE_TEXT.person),
    at: isoTime,
    note: planLine,
    impact: rows(
      object(
        {
          task_id: viewText(VIEW_TEXT.id),
          consequence: str({ values: PLAN_CONSEQUENCES }),
          why: str({ values: ["removed", "changed"] }),
          move_to: viewText(VIEW_TEXT.id),
          follow_up: viewText(VIEW_TEXT.id),
        },
        ["move_to", "follow_up"],
      ),
      PLAN_PAGE_ROWS.impact,
    ),
  },
  ["author", "at", "note"],
);

const planPage = object(
  {
    id: viewText(VIEW_TEXT.id),
    title: pageText(PAGE_TEXT.title),
    state: str({ values: PLAN_STATES }),
    outcome: str({ values: ["achieved", "abandoned"] }),
    rev: count,
    stage_gate: str({ values: STAGE_GATES }),
    goal: pageText(PAGE_TEXT.long),
    owner: pageText(PAGE_TEXT.person),
    current_phase: pageText(PAGE_TEXT.title),
    summary: pageText(PLAN_PAGE_TEXT.summary),
    counts: planCounts,
    not_yet: rows(planLine, PLAN_PAGE_ROWS.not_yet),
    phases: rows(
      object(
        {
          key: viewText(VIEW_TEXT.id),
          heading: pageText(PAGE_TEXT.title),
          goal: pageText(PAGE_TEXT.line),
          complete: bool(),
          exit: rows(exitCriterion, PLAN_PAGE_ROWS.exit),
          not_yet: rows(planLine, PLAN_PAGE_ROWS.phase_not_yet),
          items: rows(
            object(
              {
                key: viewText(VIEW_TEXT.id),
                ref: viewText(VIEW_TEXT.id),
                text: pageText(PAGE_TEXT.title),
                state: str({ values: ITEM_STATES }),
                why: pageText(PAGE_TEXT.line),
                tasks: rows(itemTask, PAGE_ROWS.item_tasks),
              },
              ["ref", "why"],
            ),
            PAGE_ROWS.items,
          ),
        },
        ["goal"],
      ),
      PAGE_ROWS.phases,
    ),
    unplanned: rows(object({ task_id: viewText(VIEW_TEXT.id), title: viewText(VIEW_TEXT.title), state: pageText(PAGE_TEXT.name) }), PAGE_ROWS.unplanned),
    holds: rows(object({ ...planTask, hold: planLine }), PLAN_PAGE_ROWS.holds),
    proposals: rows(openProposal, PLAN_PAGE_ROWS.proposals),
    decided: rows(decidedProposal, PLAN_PAGE_ROWS.decided),
    revisions: rows(planRevision, PLAN_PAGE_ROWS.revisions),
  },
  ["outcome", "rev", "goal", "owner", "current_phase", "summary"],
);

// --- Plans from the Mac (CC-39) ----------------------------------------------------------

/** A plan's id, as the board makes them: `P-` and a number. */
const planId = str({ max: 40, pattern: /^P-[0-9]{1,15}$/ });
/** A phase's or an item's key, as the board hands them out and keeps them. */
const planKey = str({ max: 40, pattern: /^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$/ });
const planText = str({ max: PLAN_LIMITS.text });
const planNote = str({ max: PLAN_LIMITS.note });
/**
 * A plan's body as the board takes a change and as plan.body gives it, whole: its goal,
 * whether its phases advise or enforce their order, what the whole plan leaves for later,
 * and its phases, each with its key, title, goal, exit criteria, lines of not yet and items.
 * In a change, a phase or an item without a key is new; with `keyed`, as plan.body gives
 * them, each has its key.
 */
const planBody = (keyed: boolean): Schema =>
  object(
    {
      goal: str({ max: PLAN_LIMITS.goal }),
      stage_gate: str({ values: STAGE_GATES }),
      not_yet: array(planText, PLAN_LIMITS.not_yet_per_phase),
      phases: array(
        object(
          {
            key: planKey,
            title: str({ max: PLAN_LIMITS.title }),
            goal: str({ max: PLAN_LIMITS.goal }),
            exit: array(planText, PLAN_LIMITS.exit_per_phase),
            not_yet: array(planText, PLAN_LIMITS.not_yet_per_phase),
            items: array(object({ key: planKey, text: planText, consumer: planText }, keyed ? ["consumer"] : ["key", "consumer"]), PLAN_LIMITS.items_per_phase),
          },
          keyed ? ["goal"] : ["key", "goal"],
        ),
        PLAN_LIMITS.phases,
      ),
    },
    ["goal"],
  );
/** A change to a plan, as plan.change and its preview carry it: the revision it was made against, the title and the body. */
const planChange = { plan: planId, base_rev: int({ min: 1, max: Number.MAX_SAFE_INTEGER }), title: str({ max: PLAN_LIMITS.title }), body: planBody(false) };
/** What a person chose for each task a change touches; a task not named takes the board's default. */
const planDecisions = array(
  object({ task: plainId, do: str({ values: PLAN_CONSEQUENCES }), to: planKey }, ["to"]),
  PLAN_LIMITS.items,
);
/** The writes of plans, each with its fields (board/plan-writes.ts, PLAN_WRITES). */
const planWrites: Schema[] = ([
  { action: "plan.create", fields: object({ markdown: str({ max: PLAN_LIMITS.markdown }), title: str({ max: PLAN_LIMITS.title }) }, ["title"]) },
  { action: "plan.change", fields: object({ ...planChange, note: planNote }, ["note"]) },
  { action: "plan.propose", fields: object({ plan: planId, text: planNote }) },
  { action: "plan.link", fields: object({ task: plainId, plan: planId, item: planKey }, ["item"]) },
  { action: "plan.unlink", fields: object({ task: plainId }) },
  { action: "plan.change.person", fields: object({ ...planChange, note: planNote, decisions: planDecisions }, ["note", "decisions"]) },
  { action: "plan.activate", fields: object({ plan: planId, base_rev: int({ min: 1, max: Number.MAX_SAFE_INTEGER }) }) },
  { action: "plan.close", fields: object({ plan: planId, outcome: str({ values: PLAN_OUTCOMES }), summary: planNote }, ["summary"]) },
  { action: "plan.exit", fields: object({ plan: planId, phase: planKey, hash: exitHash, checked: bool() }) },
  {
    action: "plan.decide",
    fields: object({ plan: planId, proposal: int({ min: 1, max: Number.MAX_SAFE_INTEGER }), decision: str({ values: PROPOSAL_DECISIONS }), reason: planNote }, ["reason"]),
  },
  { action: "plan.confirm", fields: object({ task: plainId }) },
  { action: "plan.link.person", fields: object({ task: plainId, plan: planId, item: planKey }, ["item"]) },
  { action: "plan.unlink.person", fields: object({ task: plainId }) },
] as { action: string; fields: Schema }[]).map(({ action, fields }) => object({ board: boardId, action: literal(action), fields }));
const previewText = pageText(PREVIEW_TEXT.line);
/** One line of what a change does to the plan: its kind, and what it names. */
const planChangeLine = object(
  {
    what: str({ values: PLAN_CHANGE_KINDS }),
    key: planKey,
    phase: previewText,
    text: previewText,
    before: previewText,
    after: previewText,
  },
  ["key", "phase", "text", "before", "after"],
);
/** A task a change touches: what it is, the item, why, and the choices the board offers, with its default. */
const planImpact = object(
  {
    task_id: viewText(VIEW_TEXT.id),
    title: viewText(VIEW_TEXT.title),
    state: pageText(PAGE_TEXT.name),
    item: planKey,
    why: str({ values: ["removed", "changed"] }),
    before: previewText,
    after: previewText,
    options: array(str({ values: PLAN_CONSEQUENCES }), PLAN_CONSEQUENCES.length),
    default: str({ values: PLAN_CONSEQUENCES }),
  },
  ["after"],
);
const previewAction = str({ values: PREVIEW_ACTIONS });

/** What one page holds: PROTOCOL.md, "A page". */
const pageView = object(
  {
    page: pageId,
    board: boardId,
    place,
    state: str({ values: PAGE_STATES }),
    updating: bool(),
    message,
    last_ok_at: isoTime,
    task: taskPage,
    requests: rows(requestPageRow, PAGE_ROWS.requests),
    zones: rows(zonePageRow, PAGE_ROWS.zones),
    plans: rows(planPageRow, PAGE_ROWS.plans),
    plan: planPage,
  },
  ["message", "last_ok_at", "task", "requests", "zones", "plans", "plan"],
);

/**
 * What the board's lists narrow to (CC-31): every field a filter, and every filter given
 * narrows with the others. PROTOCOL.md, "The board's lists".
 */
const boardListFilters = object(
  {
    query: str({ max: FIND_QUERY_MAX }),
    zone: viewText(VIEW_TEXT.id),
    no_zone: bool(),
    owner: viewText(VIEW_TEXT.person),
    topic: viewText(VIEW_TEXT.id),
    plan: viewText(VIEW_TEXT.id),
    stuck: bool(),
    state: str({ values: BOARD_LIST_STATES }),
  },
  ["query", "zone", "no_zone", "owner", "topic", "plan", "stuck", "state"],
);

/** One task in a column of the board's lists. */
const boardListRow = object(
  {
    id: viewText(VIEW_TEXT.id),
    title: viewText(VIEW_TEXT.title),
    priority: str({ values: PRIORITIES }),
    owner: viewText(VIEW_TEXT.person),
    plan_id: viewText(VIEW_TEXT.id),
    plan_item: viewText(VIEW_TEXT.id),
    zones: rows(viewText(VIEW_TEXT.id), BOARD_LIST_ROWS.row_zones),
    topics: rows(viewText(VIEW_TEXT.id), BOARD_LIST_ROWS.row_topics),
    updated_at: isoTime,
    stuck: object(
      {
        why: str({ values: STUCK_REASONS }),
        zone: viewText(VIEW_TEXT.id),
        missing: array(str({ values: SPEC_FIELDS }), SPEC_FIELDS.length),
      },
      ["zone", "missing"],
    ),
    grant: object({ state: str({ values: ["unread", "none", "granted"] }), expires: isoTime }, ["expires"]),
  },
  ["plan_id", "plan_item", "updated_at", "stuck", "grant"],
);

/** One board's lists: PROTOCOL.md, "The board's lists". */
const boardList = object(
  {
    board: boardId,
    status: str({ values: VIEW_STATUSES }),
    last_ok_at: isoTime,
    filters: boardListFilters,
    total: count,
    shown: count,
    stats: counts(["open", "in_review", "in_progress", "todo", "triage"]),
    columns: object(Object.fromEntries(STATE_COUNTS.map((key) => [key, rows(boardListRow, BOARD_LIST_ROWS.column)]))),
    options: object({
      zones: rows(object({ id: viewText(VIEW_TEXT.id), name: viewText(VIEW_TEXT.name) }, ["name"]), BOARD_LIST_ROWS.zones),
      owners: rows(viewText(VIEW_TEXT.person), BOARD_LIST_ROWS.owners),
      topics: rows(viewText(VIEW_TEXT.id), BOARD_LIST_ROWS.topics),
      plans: rows(object({ id: viewText(VIEW_TEXT.id), title: viewText(VIEW_TEXT.title) }, ["title"]), BOARD_LIST_ROWS.plans),
    }),
  },
  ["last_ok_at", "total", "shown", "stats", "columns", "options"],
);

/** A machine key, as the board writes it: `ccm_` and 32 hex digits. */
const machineKey = str({ max: 200, pattern: /^ccm_[A-Za-z0-9_-]{8,}$/ });
/** The core's own name for a pairing: never the poll token, which stays in the core. */
const pairingId = str({ max: 64, pattern: /^[a-z0-9-]{1,64}$/ });
/** A tenant or repository name, as the board writes them. */
const boardName = str({ max: 63, pattern: /^[a-z0-9][a-z0-9._-]{0,62}$/ });

/** A request's envelope around its method's params, which hello and boards.status may leave out. */
const request = (method: string, params: Schema, paramsOptional: boolean): Schema =>
  object(
    { id: requestId, method: literal(method), params, timeout_ms: int({ min: MIN_TIMEOUT_MS, max: MAX_TIMEOUT_MS }) },
    paramsOptional ? ["params", "timeout_ms"] : ["timeout_ms"],
  );
const result = (schema: Schema): Schema => object({ id: requestId, result: schema });

export const params = {
  hello: object({ protocol: int({ min: 0 }) }, ["protocol"]),
  "boards.set": object({
    boards: array(
      object({
        tenant: str({ max: 63 }),
        repo: str({ max: 63 }),
        base: baseUrl,
        key: machineKey,
      }),
      MAX_BOARDS,
    ),
  }),
  "boards.status": object({}),
  "board.check": object({ board: boardId }),
  "service.health": object({ base: baseUrl }),
  "reader.visible": object({ visible: bool(), forward: bool() }, ["forward"]),
  "reader.follow": object({ follow: bool() }),
  "board.view": object(
    {
      board: boardId,
      revision,
      in_progress_rows: int({ min: VIEW_ROWS.in_progress, max: VIEW_ROWS_MOST }),
      in_review_rows: int({ min: VIEW_ROWS.in_review, max: VIEW_ROWS_MOST }),
    },
    ["revision", "in_progress_rows", "in_review_rows"],
  ),
  "board.refresh": object({ board: boardId }),
  "page.open": object({ board: boardId, place }),
  "page.view": object({ page: pageId, revision }, ["revision"]),
  "page.close": object({ page: pageId }),
  "pair.start": object({ base: baseUrl, label: str({ max: 80 }) }),
  "pair.wait": object({ pairing: pairingId }),
  "pair.cancel": object({ pairing: pairingId }),
  "pair.revoke": object({ base: baseUrl, key: machineKey }),
  find: object({ query: str({ max: FIND_QUERY_MAX }), limit: int({ min: 1, max: FIND_ROWS }) }, ["limit"]),
  "board.list": object({ board: boardId, revision, filters: boardListFilters }, ["revision", "filters"]),
  // One option for each action of WRITE_ACTIONS, with its fields: a later action adds its own.
  "board.write": anyOf(
    object({
      board: boardId,
      action: literal("access.decide"),
      fields: object({ request: plainId, decision: str({ values: DECISIONS }) }),
    }),
    // CC-39: plans.
    ...planWrites,
  ),
  // CC-39: what a change to a plan would do, which the board answers and writes nothing for;
  // and a plan's body whole, for a person to change.
  "board.preview": anyOf(
    ...PREVIEW_ACTIONS.map((action) => object({ board: boardId, action: literal(action), fields: object(planChange) })),
  ),
  "plan.body": object({ board: boardId, plan: planId }),
} satisfies Record<string, Schema>;

export type Method = keyof typeof params;
/** Methods whose request may leave params out. */
export const PARAMS_OPTIONAL = new Set<string>(["hello", "boards.status"]);
/** The envelope's fields. A request with any other is malformed. */
export const ENVELOPE_FIELDS = new Set(["id", "method", "params", "timeout_ms"]);
export const REQUEST_ID = requestId;
export const METHODS = Object.keys(params) as Method[];

export const results = {
  hello: object({ name: str({ max: 50 }), version: str({ max: 50 }), protocol: int({ min: 0 }) }),
  "boards.set": object({ boards: array(boardState, MAX_BOARDS) }),
  "boards.status": object({ boards: array(boardState, MAX_BOARDS) }),
  "board.check": boardState,
  "service.health": object(
    {
      base: baseUrl,
      status: str({ values: ["ok", "too_old", "outside_perimeter", "unreachable"] }),
      message,
      protocol: int({ min: 0 }),
      min_protocol: int({ min: 0 }),
      latest: str({ max: 50 }),
      ref: str({ max: 100 }),
      commit: str({ max: 64 }),
      started_at: str({ max: 40 }),
    },
    ["message", "protocol", "min_protocol", "latest", "ref", "commit", "started_at"],
  ),
  "reader.visible": object({ visible: bool() }),
  "reader.follow": object({ follow: bool() }),
  "board.view": anyOf(
    object({ board: boardId, revision, view: boardView }),
    object({ board: boardId, revision, unchanged: literal(true) }),
  ),
  "board.refresh": object({ board: boardId, outcome: str({ values: REFRESH_OUTCOMES }) }),
  "page.open": object({ page: pageId }),
  "page.view": anyOf(
    object({ page: pageId, revision, view: pageView }),
    object({ page: pageId, revision, unchanged: literal(true) }),
  ),
  "page.close": object({ page: pageId, closed: bool() }),
  "pair.start": anyOf(
    object({
      status: literal("waiting"),
      pairing: pairingId,
      code: str({ max: 9, pattern: /^[A-Z2-9]{4}-[A-Z2-9]{4}$/ }),
      expires_at: isoTime,
    }),
    object({ status: literal("failed"), message }),
  ),
  "pair.wait": anyOf(
    object({ pairing: pairingId, status: literal("paired"), tenant: boardName, repo: boardName, key: machineKey }),
    object({ pairing: pairingId, status: str({ values: ["gone", "failed"] }), message }),
    object({ pairing: pairingId, status: literal("lost"), message, unconfirmed: literal(true) }, ["unconfirmed"]),
    object({ pairing: pairingId, status: literal("canceled") }),
  ),
  "pair.cancel": object({ pairing: pairingId, canceled: bool() }),
  "pair.revoke": anyOf(
    object({ status: literal("revoked"), tenant: boardName, repo: boardName }, ["tenant", "repo"]),
    object({ status: str({ values: ["not_held", "failed"] }), message }),
  ),
  find: object({
    matches: array(
      object(
        {
          board: boardId,
          kind: str({ values: FIND_KINDS }),
          id: viewText(VIEW_TEXT.id),
          title: viewText(VIEW_TEXT.title),
          state: pageText(PAGE_TEXT.name),
          task_id: viewText(VIEW_TEXT.id),
        },
        ["state", "task_id"],
      ),
      FIND_ROWS,
    ),
    left_out: count,
    paired: array(boardId, MAX_BOARDS),
    unread: array(object({ board: boardId, status: str({ values: BOARD_STATUSES }) }), MAX_BOARDS),
    stale: array(object({ board: boardId, status: str({ values: BOARD_STATUSES }) }), MAX_BOARDS),
  }),
  "board.list": anyOf(
    object({ board: boardId, revision, list: boardList }),
    object({ board: boardId, revision, unchanged: literal(true) }),
  ),
  "board.write": anyOf(
    object(
      {
        board: boardId,
        action: str({ values: WRITE_ACTIONS }),
        status: literal("done"),
        recorded_by: pageText(PAGE_TEXT.person),
        // CC-39: the plan a plan write made or changed, its revision now, the proposal it
        // made or decided, the task it linked, and the tasks whose consequence could not land.
        plan: planId,
        rev: count,
        proposal: count,
        task: viewText(VIEW_TEXT.id),
        failed: array(object({ task_id: viewText(VIEW_TEXT.id), message: pageText(PAGE_TEXT.line) }), WRITE_FAILED_ROWS),
      },
      ["recorded_by", "plan", "rev", "proposal", "task", "failed"],
    ),
    object({
      board: boardId,
      action: str({ values: WRITE_ACTIONS }),
      status: literal("refused"),
      http: int({ min: 400, max: 499 }),
      message: str({ max: WRITE_REFUSAL_MAX }),
    }),
    object({ board: boardId, action: str({ values: WRITE_ACTIONS }), status: literal("failed"), sent: bool(), message }),
  ),
  // CC-39.
  "board.preview": anyOf(
    object({
      board: boardId,
      action: previewAction,
      status: literal("preview"),
      rev: count,
      changes: rows(planChangeLine, PREVIEW_ROWS.changes),
      impact: rows(planImpact, PREVIEW_ROWS.impact),
    }),
    object({ board: boardId, action: previewAction, status: literal("unchanged") }),
    object({
      board: boardId,
      action: previewAction,
      status: literal("refused"),
      http: int({ min: 400, max: 499 }),
      message: str({ max: WRITE_REFUSAL_MAX }),
    }),
    object({ board: boardId, action: previewAction, status: literal("failed"), sent: bool(), message }),
  ),
  "plan.body": anyOf(
    object({
      board: boardId,
      plan: planId,
      status: literal("content"),
      rev: count,
      state: str({ values: PLAN_STATES }),
      title: str({ max: PLAN_LIMITS.title }),
      body: planBody(true),
    }),
    object({ board: boardId, plan: planId, status: str({ values: ["not_found", "unreachable", "not_paired", "refused"] }), message }),
  ),
} satisfies Record<Method, Schema>;

/**
 * Messages that carry a key or a poll token, in the order of PROTOCOL.md's table. Never
 * logged, by either side. No message carries a poll token: it never leaves the core.
 */
export const SECRET_TYPES = new Set(["boards.set.request", "pair.wait.result", "pair.revoke.request"]);

/**
 * Every message type, by the name its fixture and its row in PROTOCOL.md use:
 * `<method>.request` and `<method>.result` for each method, and `error`.
 */
export const MESSAGE_TYPES: Record<string, Schema> = {
  ...Object.fromEntries(
    METHODS.flatMap((method) => [
      [`${method}.request`, request(method, params[method], PARAMS_OPTIONAL.has(method))],
      [`${method}.result`, result(results[method])],
    ]),
  ),
  error: object({
    id: requestId,
    error: object({ code: str({ values: ERROR_CODES }), message }),
  }),
};

export type BoardStateMessage = {
  board: string;
  base: string;
  status: BoardStatus;
  message?: string;
  until?: string;
  checked_at?: string;
  last_ok_at?: string;
};
