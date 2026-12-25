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

// --- A task's page, complete (CC-35) ---------------------------------------------------

/**
 * The review signals the console's board takes from GET task-facts, in its order
 * (pow/commitcycle apps/dashboard/src/lib/use-board.ts, flagsFor): every pull request merged
 * as GitHub said it, a merge the closing gate refused, and no pull request 14 days into review.
 */
export const SIGNALS = ["merged", "attention", "no_pr"] as const;
/** A task's kind: ordinary work, or a spike with its time box (pow/commitcycle store.ts, Task). */
export const TASK_MODES = ["standard", "spike"] as const;
/** A proof's verdict, as a whole and per criterion (pow/commitcycle store.ts, TaskProof). */
export const VERDICTS = ["pass", "fail", "unclear"] as const;
/** How the board's search found a related task (pow/commitcycle apps/api/src/search.ts). */
export const RELATED_VIA = ["meaning", "files", "words"] as const;

/** The most rows each of the lists a task's page adds holds (CC-35). */
export const TASK_PAGE_ROWS = {
  /** The files the task expected to touch, named at intake. */
  expected_files: 12,
  /** The criteria auto-triage suggested. */
  suggestion_criteria: 6,
  /** The tasks GET related found, best first. */
  related: 5,
  /** The paths one related task shares with this one. */
  related_shared: 2,
} as const;

/** The most UTF-16 code units each text a task's page adds holds, its ellipsis included (CC-35). */
export const TASK_PAGE_TEXT = {
  /** A time box the board wrote as text rather than a time. */
  time_box: 40,
  /** Each answer auto-triage suggested: the goal, the non-goals, a criterion. */
  suggestion: 200,
  /** The plan's title and its phase's heading, as a view's titles. */
  plan: 120,
  /** The plan item's text, and a hold. */
  item: 300,
  /** A proof's summary, and why the closing gate refused a merge. */
  summary: 300,
  /** A verifier's note on one criterion. */
  proof_note: 80,
  /** A related task's title, why it was opened, and a path it shares. */
  related: 120,
  /** A related task's state. */
  state: 40,
} as const;

export const PRIORITIES = ["urgent", "high", "medium", "low", "none"] as const;
export const RISKS = ["high", "medium", "low"] as const;
export const POLICIES = ["deny", "read-only", "open"] as const;
export const PLAN_STATES = ["active", "draft", "closed"] as const;
export const ACCESS_MODES = ["read", "write"] as const;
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
      object(
        {
          id: viewText(VIEW_TEXT.id),
          title: viewText(VIEW_TEXT.title),
          updated_at: isoTime,
          // The review signals of GET task-facts (CC-35), when it has any.
          signals: array(str({ values: SIGNALS }), SIGNALS.length),
        },
        ["updated_at", "signals"],
      ),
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
  },
  ["message", "until", "last_ok_at", "counts", "in_progress", "in_review", "todo", "requests", "zones", "plans"],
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
// --- A task's page, complete (CC-35) ---------------------------------------------------

const verdict = str({ values: VERDICTS });
/** The verifier's verdict on one criterion, its note, and how many captures it gave. */
const criterionProof = object({ verdict, note: pageText(TASK_PAGE_TEXT.proof_note), captures: count }, ["note"]);
/** A task the board's search found related, best first. */
const relatedRow = object(
  {
    task_id: viewText(VIEW_TEXT.id),
    title: pageText(TASK_PAGE_TEXT.related),
    state: pageText(TASK_PAGE_TEXT.state),
    why: pageText(TASK_PAGE_TEXT.related),
    shared: array(pageText(TASK_PAGE_TEXT.related), TASK_PAGE_ROWS.related_shared),
    via: array(str({ values: RELATED_VIA }), RELATED_VIA.length),
  },
  ["why"],
);
/** What a task's page adds to the console's drawer of CC-21: each part the board returns (CC-35). */
const taskPageComplete = {
  mode: str({ values: TASK_MODES }),
  time_box: pageText(TASK_PAGE_TEXT.time_box),
  expected_files: rows(pageText(PAGE_TEXT.glob), TASK_PAGE_ROWS.expected_files),
  triage_draft: bool(),
  suggestion: object(
    {
      goal: pageText(TASK_PAGE_TEXT.suggestion),
      non_goals: pageText(TASK_PAGE_TEXT.suggestion),
      criteria: rows(pageText(TASK_PAGE_TEXT.suggestion), TASK_PAGE_ROWS.suggestion_criteria),
    },
    ["goal", "non_goals"],
  ),
  plan: object(
    {
      id: viewText(VIEW_TEXT.id),
      title: pageText(TASK_PAGE_TEXT.plan),
      state: pageText(PAGE_TEXT.name),
      rev: count,
      phase: pageText(TASK_PAGE_TEXT.plan),
      item: object({ ref: viewText(VIEW_TEXT.id), text: pageText(TASK_PAGE_TEXT.item) }),
      changed: bool(),
      hold: pageText(TASK_PAGE_TEXT.item),
    },
    ["title", "state", "rev", "phase", "item", "hold"],
  ),
  proof: object(
    {
      verdict,
      verifier: pageText(PAGE_TEXT.person),
      by: pageText(PAGE_TEXT.person),
      at: isoTime,
      summary: pageText(TASK_PAGE_TEXT.summary),
      captures: count,
    },
    ["verifier", "by", "at", "summary"],
  ),
  attention: pageText(TASK_PAGE_TEXT.summary),
  signals: array(str({ values: SIGNALS }), SIGNALS.length),
  grant_details: object(
    {
      branch: pageText(PAGE_TEXT.path),
      holder: object({ path: pageText(PAGE_TEXT.path), branch: pageText(PAGE_TEXT.path) }, ["branch"]),
      issued_by: pageText(PAGE_TEXT.person),
      issued_at: isoTime,
    },
    ["branch", "holder", "issued_by", "issued_at"],
  ),
  related: anyOf(
    object({ state: literal("unread") }),
    object({ state: literal("read"), rows: rows(relatedRow, TASK_PAGE_ROWS.related) }),
    object({ state: literal("failed"), message }),
  ),
};
const TASK_PAGE_OPTIONAL = ["time_box", "suggestion", "plan", "proof", "attention", "grant_details"];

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
        {
          text: pageText(PAGE_TEXT.line),
          checked_by: pageText(PAGE_TEXT.person),
          checked_at: isoTime,
          evidence: pageText(PAGE_TEXT.line),
          proof: criterionProof,
        },
        ["checked_by", "checked_at", "evidence", "proof"],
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
      object(
        { number: int({ min: 0, max: Number.MAX_SAFE_INTEGER }), title: pageText(PAGE_TEXT.title), state: str({ values: PR_STATES }), verified: bool() },
        ["verified"],
      ),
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
    ...taskPageComplete,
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
    ...TASK_PAGE_OPTIONAL,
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
});

const planPage = object(
  {
    id: viewText(VIEW_TEXT.id),
    title: pageText(PAGE_TEXT.title),
    state: str({ values: PLAN_STATES }),
    outcome: str({ values: ["achieved", "abandoned"] }),
    goal: pageText(PAGE_TEXT.long),
    owner: pageText(PAGE_TEXT.person),
    current_phase: pageText(PAGE_TEXT.title),
    counts: planCounts,
    phases: rows(
      object(
        {
          key: viewText(VIEW_TEXT.id),
          heading: pageText(PAGE_TEXT.title),
          goal: pageText(PAGE_TEXT.line),
          complete: bool(),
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
  },
  ["outcome", "goal", "owner", "current_phase"],
);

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
