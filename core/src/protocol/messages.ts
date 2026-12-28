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

/**
 * The most bytes one board's view may encode to: a quarter of the app's 1 MiB line, and the
 * 16 KiB the console's card flags took on its rows (CC-72).
 */
export const VIEW_MAX_BYTES = 272 * 1024;

/**
 * The most rows the room may ask a view's lists of tasks In Progress and In Review for,
 * 30 at a time ('Show 30 more'), with board.view's `rows`.
 */
export const VIEW_ROWS_MOST = 150;

/**
 * The most bytes a view asked for more rows may encode to: half of the app's 1 MiB line, and
 * the 32 KiB the console's card flags took on its rows (CC-72). At its first 30 rows a view
 * stays under VIEW_MAX_BYTES.
 */
export const VIEW_MOST_MAX_BYTES = 544 * 1024;

/**
 * What a page is of: a task, the board's access requests, its zones, its plans, or a plan;
 * the audit trail, the recently changed files, or one file's history (CC-33); the zones'
 * owners and the board's settings (CC-34); and its GitHub page (CC-36).
 */
export const PAGE_KINDS = ["task", "requests", "zones", "plans", "plan", "audit", "files", "file", "owners", "settings", "github"] as const;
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
  // CC-72: the requests, the zones and the plans are listed a page at a time, every row on
  // some page: these are a page's rows (page.view's `list_page`).
  requests: 60,
  zones: 60,
  /** The paths of one zone. */
  zone_paths: 12,
  plans: 50,
  /** The phases one page of a plan shows (CC-72: its pages show every phase). */
  phases: 12,
  /**
   * The items one page of a plan shows, in its phases' order; each phase says how many of its
   * own are on other pages (CC-72: its pages show every item).
   */
  items: 60,
  /** The tasks of one item. */
  item_tasks: 3,
  unplanned: 30,
  // The zones' owners and the board's settings (CC-34).
  /**
   * The tasks that declared one zone, on the zone map: the live ones first. Three, so that
   * 60 zones of 12 paths each stay under PAGE_MAX_BYTES.
   */
  zone_tasks: 3,
  /** The people who own zones: one row each, and one for the zones nobody owns. */
  owners: 60,
  /** The zones of every owner together, in the owners' order. */
  owner_zones: 60,
  /** The requests waiting on every owner together, in the owners' order. */
  owner_waiting: 60,
  /** The quality gates the board's tasks carry, the most carried first. */
  gates: 20,
  /** The labels of where a verifier looks: the board holds 5 at most (apps/api/src/proofs.ts). */
  proof_urls: 5,
  /** The checks a CI close requires: the board holds 10 at most (apps/api/src/proofs.ts). */
  ci_required: 10,
  /** What the PR policy says never turns on: the board names three. */
  never: 10,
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
  /** A hand-in note whole, whether the board read it by its headings or not (CC-51). */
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
 * as GitHub said it, a merge the closing gate refused, and no pull request 14 days into review;
 * and, in any state, the task's .md record saying another state than the board's (CC-72).
 */
export const SIGNALS = ["merged", "attention", "no_pr", "diverges"] as const;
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

// --- What the board saw, on a task's page (CC-51) ----------------------------------------

/**
 * How the board knows a file of the hand-in's diff (pow/commitcycle apps/api/src/packet.ts,
 * `labels.files`): observed, an event of the task's own, or of any task, stands behind it;
 * asserted, only the agent said so.
 */
export const FILE_LABELS = ["observed", "asserted"] as const;

/** The most rows each list of the review packet holds on a task's page (CC-51). */
export const PACKET_ROWS = {
  /** The hand-in's diff, its asserted and undeclared files first: as many as the task's own files. */
  files: 100,
  /** Claims for criteria the task does not have. */
  orphan_claims: 12,
  /** The ask's amendments, the newest. */
  amended: 12,
  /** The decisions cited. */
  decisions: 30,
} as const;

/** The most UTF-16 code units each text the review packet adds holds, its ellipsis included (CC-51). */
export const PACKET_TEXT = {
  /** A claim for a criterion the task does not have: as long as a criterion's evidence. */
  claim: 500,
  /** An amendment, which quotes what the ask said before it: as long as a goal. */
  amended: 3_000,
  /** A decision cited: D-69. */
  decision: 20,
  /** The commit the task's branch left main at (the dossier's meta): a SHA-256 commit's 64. */
  base_sha: 64,
} as const;

// --- The zones' owners and the board's settings (CC-34) ---------------------------------

/**
 * Whether a zone's owner is a member of the organization, as GET zone-owners says it
 * (pow/commitcycle apps/api/src/zone-owners.ts): `unknown` when the board could not say.
 */
export const OWNER_RESOLUTIONS = ["member", "stranger", "unowned", "unknown"] as const;
/** A repository's mode (apps/api/src/repo-mode.ts). */
export const REPO_MODES = ["memory", "governance"] as const;
/** What the hook does when its core cannot answer (apps/api/src/routes/board-config.ts, failure-policy). */
export const FAILURE_POLICIES = ["open", "closed", "reads", "journal"] as const;

// --- The audit trail and the files' history (CC-33) ---------------------------------------

/**
 * The six kinds of event the audit trail counts, in the order its totals show them
 * (pow/commitcycle apps/api/src/audit-page.ts, AUDIT_KINDS).
 */
export const AUDIT_KINDS = ["block", "reverted", "access_requested", "access_approved", "access_denied", "close"] as const;
/** How the audit trail orders its tasks: the most notable first, or the most recent. */
export const AUDIT_SORTS = ["notable", "recent"] as const;
/**
 * What page.more did: `reading`, the next page of the task's history is being read, or will
 * be; `none`, the board holds no older events, or the page has none read yet; `full`, a Done
 * task's records were read. CC-73: `shown`, the page shows another page of a list, or its
 * newest events again, with no read.
 */
export const MORE_OUTCOMES = ["reading", "none", "full", "shown"] as const;
/**
 * What page.more reads more of: a task's history, its next older page (the default); or a Done
 * task's audit records. CC-73: or what the page shows of what it holds, with no read: its
 * newest events again (`newest`), or a page of one of its lists, the task's files, its related
 * tasks and its overlaps, or the tasks that changed a file (`tasks`).
 */
export const MORE_PARTS = ["history", "audits", "newest", "files", "related", "overlaps", "tasks"] as const;
/** The most rows each list of the audit trail's and the files' pages holds. */
export const HISTORY_ROWS = {
  /** One page of the audit trail's tasks: the console's 25. */
  audit: 25,
  /** One page of the recently changed files: the console's 50. */
  recent_files: 50,
  /** The tasks that changed one file or folder, newest first. */
  file_tasks: 40,
  /** The files under a folder one task changed. */
  file_paths: 8,
  /** A task's audit records: one for each close, and a task closes once. */
  audits: 3,
  /**
   * The lines of a task's history a page holds: its newest page and the older pages read on
   * request. CC-73: past them, an older page read drops the newest the page holds.
   */
  history_most: 200,
} as const;
/** The most UTF-16 code units each text of those pages holds, its ellipsis included. */
export const HISTORY_TEXT = {
  /** The audit trail's search: the board reads its first 100 characters. */
  query: 100,
  /**
   * A cursor the board issued, which the core hands back as it came: the recent files'
   * carries a path, base64, so it runs to four thirds of a long path.
   */
  cursor: 1_000,
  /** One of a task's audit records, whole. */
  record: 12_000,
  /** Why a task changed a file: its goal, as File history shows it. */
  goal: 1_000,
} as const;

// --- The GitHub page and the proof queue (CC-36) --------------------------------------

/**
 * The statuses of the GitHub page's table, in the console's order (pow/commitcycle
 * apps/api/src/github-items.ts, STATUSES; apps/dashboard/src/views/Github.vue).
 */
export const GITHUB_STATUSES = ["needs_you", "closed_on_merge", "paused", "waiting_pr", "unverified"] as const;
/** Who can prove a task of the proof queue (pow/commitcycle apps/api/src/proofs.ts, ProofItem.who). */
export const PROOF_WHO = ["verifier", "person"] as const;
/** A proof's verdict (pow/commitcycle apps/api/src/store.ts, TaskProof). */
export const PROOF_VERDICTS = ["pass", "fail", "unclear"] as const;
/** The most rows each list of the GitHub page holds. */
export const GITHUB_ROWS = {
  /** The table's rows that need a person, as the console's first view of it: one page of 50. */
  needs_you: 50,
  /** The proof queue: the board's own page of 20. */
  proofs: 20,
  /** The merged pull requests of one task of the queue. */
  proof_prs: 5,
} as const;
/** The most UTF-16 code units each text of the GitHub page holds that the page's own lengths do not set. */
export const GITHUB_TEXT = {
  /** The board's repository on GitHub, `owner/name`: GitHub's 39 and 100, and the slash. */
  repo: 140,
} as const;
/**
 * A repository on GitHub, `owner/name`: an owner of 1 to 39 letters, digits and hyphens that
 * starts with a letter or digit, and a name of letters, digits, dots, hyphens and
 * underscores, never `.` or `..`.
 */
export const GITHUB_REPO = /^[A-Za-z0-9][A-Za-z0-9-]{0,38}\/(?!\.\.?$)[A-Za-z0-9._-]{1,100}$/;

// --- The board's export (CC-36) --------------------------------------------------------

export const EXPORT = {
  /** The largest export the core reads, in bytes of the board's answer: beyond it, it reads no more and says so. */
  maxBytes: 64 * 1024 * 1024,
  /**
   * The most UTF-16 code units one part holds. JSON writes no code unit in more than six
   * bytes (a control character as \u0000), so a part's answer stays under 768 KiB and its
   * envelope: within the app's 1 MiB line, whatever the text.
   */
  partUnits: 131_072,
  /** How long one try of the read may take, its body included. */
  tryTimeoutMs: 25_000,
  /** Tries at most: one retry, so that both fit in the 60 seconds a request may take. */
  tries: 2,
  /** How long the core keeps an export no export.close let go of, after its read ended. */
  keepMs: 10 * 60_000,
} as const;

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
/**
 * The writes of plans, a machine key's first, then a person's session's (board/plan-writes.ts):
 * in WRITE_ACTIONS after CC-40's moves, and before CC-41's administration.
 */
export const PLAN_WRITE_ACTIONS = [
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

// --- The task page complete, and the board's search from ⌘K (CC-73) ----------------------

/**
 * How an open task meets the files a task expects to touch (pow/commitcycle
 * apps/api/src/overlap.ts, `Overlap.how`): it expects them too, or it touched them.
 */
export const OVERLAP_HOW = ["expected", "touched"] as const;
/**
 * The paths of one overlap a page names, as many as a related task's shared paths: the largest
 * task page has room for no more (its test in core/test/board/pages.test.ts).
 */
export const OVERLAP_PATHS = 2;
/**
 * The most rows a page of each list shows at once, of every row the core holds of it: a
 * task's files, its related tasks and its overlaps, and the tasks that changed a file. page.more
 * shows another page of the list, with no read.
 */
export const WINDOW_ROWS = {
  files: PAGE_ROWS.files,
  related: TASK_PAGE_ROWS.related,
  overlaps: TASK_PAGE_ROWS.related,
  tasks: HISTORY_ROWS.file_tasks,
} as const;
/** The tasks GET related answers at most (routes/board-reads.ts:178): what a task's page asks for, and what ⌘K's search of a board shows. */
export const RELATED_READ = 10;
/** What GET related says of its search: by meaning, words and files, or by words and files alone. */
export const SEARCH_MEANINGS = ["on", "off"] as const;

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
/**
 * How near a task is to the gate (CC-85): the most UTF-16 code units of one of the gate's
 * messages, which may name a zone, its owner twice, a request, the task and the board.
 */
export const READINESS_TEXT = { message: 1_000 } as const;
/** Why the gate would refuse a zone a task declares (CC-85): not on the zone map, or not approved by its owner. */
export const READINESS_ZONE_REASONS = ["zone", "approval"] as const;
/**
 * What the core has not read to tell whether the gate would take a task (CC-85): the zone map
 * and the access requests, which a complete spec's zones need; and the task's own answers, for
 * the fields gate.readiness is asked to leave as the board holds them.
 */
export const READINESS_UNREAD = ["zones", "requests", "task"] as const;
/** The answers gate.readiness is asked with, as the board's task names them; each one left out is as the board holds it (CC-85). */
export const READINESS_FIELDS = ["goal", "non_goals", "acceptance_criteria", "affected_zones", "quality_gate"] as const;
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
// --- New task, scoping and asking for access (CC-38) -------------------------------------

/**
 * The writes of a task before the gate, and of asking for access (CC-38), at the end of
 * WRITE_ACTIONS: a new task, a task filed on a plan's item, the four answers and their
 * properties, Triage to Todo, the board's interview draft, and an access request.
 */
export const TASK_WRITE_ACTIONS = ["task.create", "task.file", "task.scope", "task.todo", "task.interview", "access.request"] as const;
/**
 * The most UTF-16 code units each text these writes send holds: what a page shows whole
 * (PAGE_TEXT), so that what the app sends back is never longer than what it showed.
 */
export const SPEC_TEXT = {
  /** A task's title: the most the board's plan route keeps (routes/plans.ts, `text(body.title, 300)`). */
  title: 300,
  /** A goal and non-goals. */
  long: 3_000,
  /** A criterion, a reason and an alternative. */
  line: 500,
  /** A quality gate and a topic. */
  name: 100,
  /** Who asks: an address. */
  person: 100,
  /** What the interview drafts from: the board's own most (routes/http.ts, `MODEL_LIMITS.request`). */
  request: 2_000,
} as const;
/** The most rows each list these writes send holds: what a task's page shows (PAGE_ROWS). */
export const SPEC_ROWS = { criteria: 40, zones: 30, topics: 12 } as const;
/**
 * A draft of the four answers, the board's interview's or its auto-triage's: the most
 * UTF-16 code units of each text, and the most rows of each list. Smaller than a page's:
 * a draft is a suggestion to choose from, and a task's page carries one.
 */
export const DRAFT_TEXT = { long: 1_000, line: 300, notice: 500 } as const;
export const DRAFT_ROWS = { criteria: 10, zones: 10, topics: 12, unknowns: 5 } as const;
/** The most failures, field by field, a refusal of a task's write carries. */
export const WRITE_FAILURES_MAX = 10;
/** A spec's fields a page names when it could not show them whole (a task page's `scope.cut`). */
export const SCOPE_FIELDS = ["goal", "non_goals", "acceptance_criteria", "affected_zones", "topics", "quality_gate"] as const;

// --- Moving a task (CC-40) ----------------------------------------------------------------

/**
 * The moves of a task the core can send (CC-40), after access.decide.person in WRITE_ACTIONS
 * and before CC-41's: with the board's machine key, start, pause, cancel, hand in, renew the
 * grant, and send back; and a reviewer's, with the session of the person signed in on this
 * Mac, check a criterion and close.
 */
export const MOVE_ACTIONS = [
  "task.start",
  "task.pause",
  "task.cancel",
  "task.hand_in",
  "task.renew",
  "task.send_back",
  "task.check",
  "task.close",
] as const;
/** The most UTF-16 code units of each text a move sends. */
export const MOVE_TEXT = {
  /** Why a task pauses, is canceled or is sent back: one line. */
  reason: 500,
  /** A hand-in's note: the most the board keeps (pow/commitcycle routes/tasks.ts, `NOTE_MAX`). */
  note: 20_000,
  /** The branch a start names. */
  branch: 200,
  /** The folder the session works in, which the grant names as its holder. */
  checkout: 1_000,
  /** A link a close gives as evidence: the most the board keeps of one (routes/tasks.ts, closeFromConsole). */
  evidence: 500,
  /** An override's reason: the most the board keeps. */
  override: 1_000,
} as const;
/** The most links a close gives as evidence: the most the board keeps. */
export const CLOSE_EVIDENCE_MAX = 20;
/** The most criteria a task's page shows, and so the highest one a check names (PAGE_ROWS.criteria). */
export const CRITERIA_MAX = PAGE_ROWS.criteria;

// --- The board's settings, members, machines and the pairing code (CC-41) -------------------

/**
 * The writes of an owner's administration, each with a person's session, never the Mac's key
 * (CC-41): the board's settings and its copy of the zone map, its organization's members, the
 * machines paired to it, and a pairing code confirmed. board.write sends them.
 */
export const ADMIN_ACTIONS = [
  "settings.mode",
  "settings.failure_policy",
  "settings.pr_policy",
  "settings.proof",
  "zones.edit",
  "member.add",
  "member.role",
  "member.remove",
  "machine.revoke",
  "pair.approve",
] as const;
/**
 * The writes that make a credential, with a person's session (CC-41): an invite ticket, a
 * pairing approved as it is made, and a connector. board.mint sends them, and its answer is
 * secret: it carries what they made.
 */
export const MINT_ACTIONS = ["pair.invite", "pair.connector"] as const;
/** A member's role in an organization, as the board spells it (routes/identity.ts:520). */
export const MEMBER_ROLES = ["owner", "member"] as const;
/** What a zone's risk and its default policy say, as the zone map holds them (board-config.ts:105-108). */
export const ZONE_RISKS = ["high", "medium", "low"] as const;
/**
 * The lists admin.read reads with a person's session (CC-41): the organization's members, the
 * board's machines; and the organization's plan, which the board refuses to a machine's key on
 * purpose (CC-42, "A task's mentions and the organization's plan").
 */
export const ADMIN_LISTS = ["members", "machines", "entitlement"] as const;
/** How admin.read ended: read, no person signed in, refused in the board's words, or no usable answer. */
export const ADMIN_READ_STATUSES = ["read", "signed_out", "refused", "failed"] as const;
/** The most rows each list admin.read answers holds; each says how many it left out. */
export const ADMIN_ROWS = { members: 200, machines: 200 } as const;
/** The most UTF-16 code units each text of admin.read's and the admin writes' fields holds. */
export const ADMIN_TEXT = {
  /** An email address: the board's own form takes any address a code can reach. */
  email: 254,
  /** A user's id, as the board writes it: a UUID. */
  user: 64,
  /** A machine's label: the board keeps 80 of a pairing's (identity.ts:208). */
  label: 80,
  /** A path of the zone map: a glob. */
  glob: 120,
  /** The proof settings' note: the board keeps 1,000 (proofs.ts:63). */
  notes: 1_000,
  /** A check a CI close requires: the board takes 100 (proofs.ts:65). */
  check: 100,
  /** A verifier's address: https, the board takes 300 (proofs.ts:57). */
  url: 300,
} as const;

// --- The ask after the gate, a person's cancel, and a task's spec whole (CC-74) ------------

/**
 * A task's writes as the person signed in on this Mac (CC-74), after CC-39's plans and before
 * CC-41's administration in WRITE_ACTIONS: the ask amended after the gate, which the board takes
 * only from a person; and a cancel of a task on a plan's item that the rest of the item would
 * stand for without it, which the board takes only from a person too.
 */
export const ASK_ACTIONS = ["task.amend", "task.cancel.person"] as const;
/** The ask: what a task was started to do, which only a person amends after the gate (store.ts, ASK_FIELDS). */
export const ASK_FIELDS = ["goal", "non_goals", "acceptance_criteria"] as const;
/**
 * The most UTF-16 code units of each text of a task's spec that task.spec answers whole, and
 * that task.scope and task.amend send (CC-74): what the app edits whole. The board keeps any
 * length; a text past these stays as the board holds it, and the app says so.
 */
export const SPEC_WHOLE_TEXT = {
  /** A title: as SPEC_TEXT's. */
  title: SPEC_TEXT.title,
  /** A goal and non-goals. */
  long: 20_000,
  /** A criterion. */
  line: 2_000,
  /** A quality gate and a topic: as SPEC_TEXT's. */
  name: SPEC_TEXT.name,
  /** An expected file: a path or a glob, as a page's paths. */
  path: PAGE_TEXT.path,
} as const;
/** The most rows of each list of a task's spec that task.spec answers whole, and that task.scope and task.amend send. */
export const SPEC_WHOLE_ROWS = {
  criteria: 100,
  zones: SPEC_ROWS.zones,
  topics: SPEC_ROWS.topics,
  /** The most the board keeps (overlap.ts, MAX_EXPECTED_FILES). */
  expected_files: 200,
} as const;
/** The fields of a task's spec that task.spec answers, each whole or named in its `cut`. */
export const SPEC_WHOLE_FIELDS = [
  "title",
  "goal",
  "non_goals",
  "acceptance_criteria",
  "affected_zones",
  "quality_gate",
  "topics",
  "expected_files",
] as const;
/** How task.spec ended: the spec, or why there is none. */
export const TASK_SPEC_STATUSES = ["content", "not_found", "unreachable", "not_paired", "refused"] as const;
/** The most bytes task.spec may encode to: half of the app's 1 MiB line, as plan.body's. */
export const TASK_SPEC_MAX_BYTES = 512 * 1024;
/**
 * An expected file as the board keeps it (overlap.ts, normalizeExpectedFiles): trimmed, without
 * a leading `./` or `/`, not empty, never above the repository, and without a control character.
 */
export const EXPECTED_FILE = /^(?!\.\.)(?!\.\/)(?!\/)[^\s\x00-\x1f\x7f](?:[^\x00-\x1f\x7f]*[^\s\x00-\x1f\x7f])?$/;

/**
 * The writes the core can send a board (CC-29): a closed list, each with its typed fields,
 * which board.write names by action. Never a method or a path: the core maps each action to
 * its one request itself (board/writes.ts, WRITES).
 */
// CC-37's decision as the person signed in after CC-38's tasks, CC-40's moves after it,
// CC-39's plans after them (PLAN_WRITE_ACTIONS, under "Plans from the Mac"), CC-74's writes
// of a task as the person after those, and CC-41's administration last.
export const WRITE_ACTIONS = [
  "access.decide",
  ...TASK_WRITE_ACTIONS,
  "access.decide.person",
  ...MOVE_ACTIONS,
  ...PLAN_WRITE_ACTIONS,
  ...ASK_ACTIONS,
  ...ADMIN_ACTIONS,
  ...MINT_ACTIONS,
] as const;
/** What a decision on an access request says, as the board spells it (routes/access.ts:61). */
export const DECISIONS = ["approved", "denied"] as const;
/** How a write ended: the board did it, refused it in its own words, or no usable answer came. */
export const WRITE_STATUSES = ["done", "refused", "failed"] as const;
/** The most UTF-16 code units of the board's own words a refused write carries: whole, as the board wrote them. */
export const WRITE_REFUSAL_MAX = 2_000;

// --- A task's mentions and the organization's plan (CC-42) --------------------------------

/**
 * What a task's page holds of the mentions addressed to it that no acknowledgement discharged
 * (pow/commitcycle apps/api/src/mention.ts, `unacknowledged`): ten, newest first, each the
 * board's own sentence after "<from> → <to>: ", the fact, its zone and the checkout the sender
 * claims. The board keeps a fact to 500 characters and a checkout to 300 (mention.ts:164-165).
 */
export const TASK_MENTIONS = { rows: 10, words: 1_000 } as const;
/** An organization's plan, in the board's words (pow/commitcycle apps/api/src/entitlement.ts, `Plan`). */
export const PLANS = ["solo", "team", "lapsed"] as const;
/** The most rows each list of the plan holds: the Team plan's capabilities, and what is free on every plan. */
export const ENTITLEMENT_ROWS = { team: 10, free: 12 } as const;
/** The most UTF-16 code units each text of the plan holds: a capability's or a free surface's name, and each line of the notice. */
export const ENTITLEMENT_TEXT = { name: 60, notice: 600 } as const;

// --- The guided setup (CC-82) ------------------------------------------------------------

/**
 * What setup.read answers of the files a setup wrote (pow/commitcycle
 * apps/api/src/routes/board-reads.ts:215-231, `setup-files.ts`): the board renders three,
 * `.zones/zones.yml`, `.zones/board.json` and the block in `AGENTS.md`, and five are kept, each
 * cut to its length. So the largest answer, every content at its length and every code unit
 * six bytes of JSON, stays within the app's 1 MiB line.
 */
export const SETUP_ROWS = { files: 5 } as const;
export const SETUP_TEXT = {
  /** A file's path in the repository. */
  path: 200,
  /** A file's content: beyond it, the content is cut, and `cut` says so. */
  content: 24_000,
} as const;
/** How setup.read ended, beside `read`: as plan.body's, the board has no such route, did not answer, has no key of this Mac's, or refused. */
export const SETUP_READ_STATUSES = ["not_found", "unreachable", "not_paired", "refused"] as const;

// --- Signing a person in (CC-37) ---------------------------------------------------------

/**
 * How long an approval made as a person opens the zone for: 1, 4 or 8 hours, or until the
 * task closes, as `ttl_hours` 1, 4, 8 or null (pow/commitcycle apps/api/src/escalation.ts:225).
 */
export const TIME_BOXES = ["1h", "4h", "8h", "close"] as const;
/** A member's role in an organization, as the board's verify answer gives it (identity.ts, Membership). */
export const ROLES = ["owner", "member"] as const;
/** The most services the core holds a person's session for at once. */
export const MAX_SESSIONS = 4;
/** The most of a person's sessions auth.sessions lists. */
export const SESSION_ROWS = 50;
/** The most organizations auth.verify's answer names. */
export const ORGANIZATION_ROWS = 50;

export const ERROR_CODES = [
  "malformed",
  "unknown_method",
  "invalid_params",
  "protocol_mismatch",
  "unknown_board",
  "unknown_pairing",
  "unknown_page",
  "over_budget",
  "unknown_export",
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
/**
 * CC-73: a page of a list the core holds whole: its rows, how many it leaves out before and
 * after them, and where they start, from 0, when not at the first.
 */
const windowRows = (row: Schema, max: number): Schema => object({ rows: array(row, max), left_out: count, from: count }, ["from"]);
/** A list that carries the ids of the rows it left out, up to VIEW_LEFT_OUT_IDS (CC-7). */
const rowsWithIds = (row: Schema, max: number): Schema =>
  object(
    { rows: array(row, max), left_out: count, left_out_ids: array(viewText(VIEW_TEXT.id), VIEW_LEFT_OUT_IDS) },
    ["left_out_ids"],
  );
const counts = (keys: readonly string[]): Schema => object(Object.fromEntries(keys.map((key) => [key, count])));
const mode = str({ values: ACCESS_MODES });

// CC-72: a list shown a page at a time, and the console's card flags.
/** A page of a list: its rows, how many rows of the list are not on it, and the place of its first row in the list, from 0, left out at 0. */
const pagedRows = (row: Schema, max: number, more: Record<string, Schema> = {}): Schema =>
  object({ rows: array(row, max), left_out: count, from: count, ...more }, ["from"]);
/** How many of a task's pull requests are open or a draft, as GET task-facts says: left out at 0. */
const openPrs = int({ min: 1, max: Number.MAX_SAFE_INTEGER });
/** The flags GET task-facts gives a task (CC-35, CC-72), when it has any. */
const signals = array(str({ values: SIGNALS }), SIGNALS.length);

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
          // CC-72: the card flags of GET task-facts a task In Progress can carry.
          signals,
          open_prs: openPrs,
        },
        ["plan_id", "plan_item", "signals", "open_prs"],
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
          signals,
          open_prs: openPrs,
        },
        ["updated_at", "signals", "open_prs"],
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
/** A cursor the board issued for its next page, handed back to it as it came (CC-33). */
const boardCursor = str({ max: HISTORY_TEXT.cursor, pattern: /^[A-Za-z0-9+/=_-]+$/ });
/**
 * The places of the audit trail and the files' history (CC-33): the audit trail with its
 * search, its kind of event, notable only, its order and its page; the recently changed
 * files, by page; and one file's or folder's history.
 */
const historyPlaces = [
  object(
    {
      kind: literal("audit"),
      q: str({ max: HISTORY_TEXT.query }),
      event_kind: str({ values: AUDIT_KINDS }),
      notable: bool(),
      sort: str({ values: AUDIT_SORTS }),
      cursor: boardCursor,
    },
    ["q", "event_kind", "notable", "sort", "cursor"],
  ),
  object({ kind: literal("files"), cursor: boardCursor }, ["cursor"]),
  object({ kind: literal("file"), path: str({ max: PAGE_TEXT.path }) }),
];
/** A page's place: what it is of. */
const place = anyOf(
  object({ kind: literal("task"), id: plainId }),
  object({ kind: literal("plan"), id: plainId }),
  object({ kind: str({ values: ["requests", "zones", "plans", "owners", "settings"] }) }),
  ...historyPlaces,
  // The board's GitHub page and its proof queue (CC-36).
  object({ kind: literal("github") }),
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

// --- New task, scoping and asking for access (CC-38) -------------------------------------

/**
 * A draft of the four answers and their properties: the board's interview's (task.interview)
 * or its auto-triage's (a task page's `scope.draft`). Every text cut to DRAFT_TEXT, every
 * list to DRAFT_ROWS. `refusal`: the drafter's sentence when it would not draft; `unknowns`:
 * what it could not answer; `notice`: the board's own line to show with it.
 */
const specDraft = object(
  {
    refusal: pageText(DRAFT_TEXT.line),
    goal: pageText(DRAFT_TEXT.long),
    non_goals: pageText(DRAFT_TEXT.long),
    acceptance_criteria: array(pageText(DRAFT_TEXT.line), DRAFT_ROWS.criteria),
    affected_zones: array(object({ id: plainId, mode, why: pageText(DRAFT_TEXT.line) }, ["why"]), DRAFT_ROWS.zones),
    quality_gate: pageText(PAGE_TEXT.name),
    topics: array(pageText(PAGE_TEXT.name), DRAFT_ROWS.topics),
    priority: str({ values: PRIORITIES }),
    unknowns: array(pageText(DRAFT_TEXT.line), DRAFT_ROWS.unknowns),
    notice: pageText(DRAFT_TEXT.notice),
  },
  ["refusal", "goal", "non_goals", "quality_gate", "priority", "notice"],
);
/**
 * What a task's page adds while it is in Triage or Todo, for the scoping form: its mode,
 * the fields it could not show whole (cut, redacted or past its rows), which the form does
 * not offer to change, and the board's auto-triage draft when it holds one.
 */
const taskScope = object(
  { mode: str({ values: TASK_MODES }), cut: array(str({ values: SCOPE_FIELDS }), SCOPE_FIELDS.length), draft: specDraft },
  ["draft"],
);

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
/**
 * A mention addressed to the task (CC-42): when the board wrote it, the task that sent it when
 * the board's sentence names one, the rest of that sentence, and who the board stamped it as.
 */
const mentionRow = object(
  { at: isoTime, from_task: viewText(VIEW_TEXT.id), words: pageText(TASK_MENTIONS.words), by: pageText(PAGE_TEXT.person) },
  ["at", "from_task", "by"],
);
/**
 * What the board saw (CC-51): the review packet the dossier carries beside the hand-in, as the
 * console's "What the board saw" shows it. Each file of the hand-in's diff, its asserted and
 * undeclared files first, with its zone, the mode the task declared that zone in, how the
 * board knows it and how many of the task's own events stand behind it; whether the hook
 * watched the task, and whether zones are judged (false: memory mode); the files labelled
 * asserted, the files nothing witnessed and the tool calls let through unwatched, counted;
 * claims for criteria the task does not have; the ask's amendments; the decisions cited.
 */
const reviewPacket = object({
  watched: bool(),
  zones_judged: bool(),
  files: rows(
    object(
      {
        path: pageText(PAGE_TEXT.path),
        status: viewText(VIEW_TEXT.id),
        zone: viewText(VIEW_TEXT.id),
        declared: mode,
        label: str({ values: FILE_LABELS }),
        events: count,
      },
      ["zone", "declared"],
    ),
    PACKET_ROWS.files,
  ),
  asserted: count,
  unwitnessed: count,
  unwatched: count,
  orphan_claims: rows(
    object({ n: int({ min: 1, max: Number.MAX_SAFE_INTEGER }), claim: pageText(PACKET_TEXT.claim) }),
    PACKET_ROWS.orphan_claims,
  ),
  amended: rows(
    object({ at: isoTime, by: pageText(PAGE_TEXT.person), reason: pageText(PACKET_TEXT.amended) }, ["at", "by"]),
    PACKET_ROWS.amended,
  ),
  decisions: rows(pageText(PACKET_TEXT.decision), PACKET_ROWS.decisions),
});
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
  // CC-72: how many of its pull requests are open or a draft, as its dossier says.
  open_prs: openPrs,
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
    // CC-73: a page of them, of the ten the core asks for.
    object({ state: literal("read"), rows: windowRows(relatedRow, WINDOW_ROWS.related) }),
    object({ state: literal("failed"), message }),
  ),
  // CC-42: the mentions addressed to it that no acknowledgement discharged, newest first.
  mentions: anyOf(
    object({ state: literal("unread") }),
    object({ state: literal("read"), rows: rows(mentionRow, TASK_MENTIONS.rows) }),
    object({ state: literal("failed"), message }),
  ),
  // CC-51: from the dossier's meta, the commit the branch left main at, and the state the
  // task's .md record says; and what the board saw, from a dossier that carries the packet.
  base_sha: pageText(PACKET_TEXT.base_sha),
  record_state: pageText(PAGE_TEXT.name),
  packet: reviewPacket,
};
const TASK_PAGE_OPTIONAL = ["time_box", "suggestion", "plan", "proof", "attention", "grant_details", "mentions", "base_sha", "record_state", "packet"];

// --- The task page complete (CC-73) ----------------------------------------------------

/**
 * An open task that expects or touched the same files as the task, as GET tasks/<id>/overlaps
 * and the intake's and scoping's answers give it: its id, title and state, the task's paths it
 * meets, and how.
 */
const overlapRow = object({
  task_id: viewText(VIEW_TEXT.id),
  title: pageText(TASK_PAGE_TEXT.related),
  state: pageText(TASK_PAGE_TEXT.state),
  paths: rows(pageText(TASK_PAGE_TEXT.related), OVERLAP_PATHS),
  how: str({ values: OVERLAP_HOW }),
});
/** What a task's page adds: the board's repository, beside a pull request it links, and the task's overlaps, a page of them. */
const taskPageLinks = {
  repo: str({ max: GITHUB_TEXT.repo, pattern: GITHUB_REPO }),
  overlaps: anyOf(
    object({ state: literal("unread") }),
    object({ state: literal("read"), rows: windowRows(overlapRow, WINDOW_ROWS.overlaps) }),
    object({ state: literal("failed"), message }),
  ),
};
const TASK_PAGE_LINKS_OPTIONAL = ["repo", "overlaps"];

/**
 * How near a task is to the gate, by the board's own rules (CC-85): PROTOCOL.md, "How near a
 * task is to the gate".
 */
const gateMessage = str({ max: READINESS_TEXT.message });
const readiness = object(
  {
    score: int({ min: 0, max: 5 }),
    spec: array(object({ field: str({ values: SPEC_FIELDS }), message: gateMessage }), SPEC_FIELDS.length),
    zones: array(
      object(
        { zone: viewText(VIEW_TEXT.id), why: str({ values: READINESS_ZONE_REASONS }), request: viewText(VIEW_TEXT.id), message: gateMessage },
        ["request"],
      ),
      PAGE_ROWS.task_zones,
    ),
    unread: str({ values: READINESS_UNREAD }),
    ready: bool(),
  },
  ["zones", "unread"],
);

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
          // CC-40: its place on the board, from 1, when it is not its place in the list.
          n: int({ min: 1 }),
        },
        ["checked_by", "checked_at", "evidence", "proof", "n"],
      ),
      PAGE_ROWS.criteria,
    ),
    zones: rows(object({ id: viewText(VIEW_TEXT.id), mode }), PAGE_ROWS.task_zones),
    grant: grantView,
    // CC-73: a page of them, of every file the core holds.
    files: windowRows(object({ path: pageText(PAGE_TEXT.path), status: viewText(VIEW_TEXT.id) }), WINDOW_ROWS.files),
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
        {
          number: int({ min: 0, max: Number.MAX_SAFE_INTEGER }),
          title: pageText(PAGE_TEXT.title),
          state: str({ values: PR_STATES }),
          verified: bool(),
          // CC-73: its address is that number's pull request of the board's repository, on github.com.
          linked: literal(true),
        },
        ["verified", "linked"],
      ),
      PAGE_ROWS.prs,
    ),
    history: object(
      {
        rows: array(
          object(
            { at: isoTime, head: pageText(PAGE_TEXT.line), note: pageText(PAGE_TEXT.line), by: pageText(PAGE_TEXT.person) },
            ["at", "note", "by"],
          ),
          HISTORY_ROWS.history_most,
        ),
        more: bool(),
        // CC-73: events newer than these are not listed: the page shows older ones.
        newer: literal(true),
        reading: literal(true),
      },
      ["newer", "reading"],
    ),
    audits: rows(
      object({ closed_at: isoTime, closed_by: pageText(PAGE_TEXT.person), text: pageText(HISTORY_TEXT.record) }, ["closed_at"]),
      HISTORY_ROWS.audits,
    ),
    audits_reading: literal(true),
    cut: literal(true),
    ...taskPageComplete,
    // CC-38: in Triage and Todo only.
    scope: taskScope,
    ...taskPageLinks,
    // CC-85: in Triage and Todo only.
    readiness,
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
    "audits",
    "audits_reading",
    "cut",
    ...TASK_PAGE_OPTIONAL,
    // CC-72
    "open_prs",
    "scope",
    ...TASK_PAGE_LINKS_OPTIONAL,
    "readiness",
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
    // The zone's owner as the zone map names it, which the app checks a person's decision against (CC-37).
    zone_owner: pageText(PAGE_TEXT.person),
  },
  ["task_title", "zone_name", "decided_by", "decided_at", "created_at", "zone_owner"],
);

const resolution = str({ values: OWNER_RESOLUTIONS });

/** A task that declared a zone, and whether it holds write access there now or waits on the owner (CC-34). */
const declaredTask = object({
  task_id: viewText(VIEW_TEXT.id),
  title: viewText(VIEW_TEXT.title),
  state: pageText(PAGE_TEXT.name),
  mode,
  granted: bool(),
  waiting: bool(),
});

const zonePageRow = object({
  id: viewText(VIEW_TEXT.id),
  name: pageText(PAGE_TEXT.name),
  risk: str({ values: RISKS }),
  owner: pageText(PAGE_TEXT.person),
  default_policy: str({ values: POLICIES }),
  paths: rows(pageText(PAGE_TEXT.glob), PAGE_ROWS.zone_paths),
  // What is live against it, and its owner (CC-34).
  resolution,
  open: count,
  waiting: count,
  owner_zones: count,
  owner_waiting: count,
  declared: rows(declaredTask, PAGE_ROWS.zone_tasks),
});

/** Whether the zones' owners are members, as GET zone-owners says it, and the seats (CC-34). */
const zoneOwners = object({ determined: bool(), reason: message, seats: count }, ["reason", "seats"]);

/** One person who owns zones, or the zones nobody owns: an owner `""` (CC-34). */
const ownerPageRow = object({
  owner: pageText(PAGE_TEXT.person),
  resolution,
  high_risk: count,
  zones: rows(
    object({
      id: viewText(VIEW_TEXT.id),
      name: pageText(PAGE_TEXT.name),
      risk: str({ values: RISKS }),
      default_policy: str({ values: POLICIES }),
      declared: count,
      waiting: count,
    }),
    PAGE_ROWS.owner_zones,
  ),
  waiting: rows(
    object(
      {
        id: viewText(VIEW_TEXT.id),
        task_id: viewText(VIEW_TEXT.id),
        task_title: viewText(VIEW_TEXT.title),
        zone_id: viewText(VIEW_TEXT.id),
        zone_name: pageText(PAGE_TEXT.name),
        mode,
        created_at: isoTime,
      },
      ["task_title", "zone_name", "created_at"],
    ),
    PAGE_ROWS.owner_waiting,
  ),
});

/** One part of the board's settings: what the board answered, or why it could not be read (CC-34). */
const settingsPart = (fields: Record<string, Schema>, optional: readonly string[] = []): Schema =>
  anyOf(object({ state: literal("read"), ...fields }, optional), object({ state: literal("unread"), message }));

/** The board's settings: PROTOCOL.md, "A page" (CC-34). */
const settingsPage = object({
  mode: settingsPart({ mode: str({ values: REPO_MODES }), chosen: bool() }),
  failure_policy: settingsPart({ policy: str({ values: FAILURE_POLICIES }) }),
  pr_policy: settingsPart(
    {
      pr_open: bool(),
      github_repo: pageText(PAGE_TEXT.name),
      credential: pageText(PAGE_TEXT.name),
      never: rows(pageText(PAGE_TEXT.name), PAGE_ROWS.never),
    },
    ["github_repo", "credential"],
  ),
  proof: settingsPart(
    {
      url_labels: rows(pageText(PAGE_TEXT.name), PAGE_ROWS.proof_urls),
      notes: pageText(PAGE_TEXT.long),
      ci_required: rows(pageText(PAGE_TEXT.name), PAGE_ROWS.ci_required),
    },
    ["notes"],
  ),
  gates: settingsPart({ tasks: count, counts: rows(object({ gate: pageText(PAGE_TEXT.name), tasks: count }), PAGE_ROWS.gates) }),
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
          // CC-72: `from`, how many of the phase's items are on the pages before.
          items: pagedRows(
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
    // CC-72: the page of the plan's phases and items shown, of how many, where its first item
    // is among the plan's items, from 0, and how many items the plan lists; left out while one
    // page holds them all.
    item_pages: object({ at: count, of: count, from: count, items: count }),
  },
  ["outcome", "rev", "goal", "owner", "current_phase", "summary", "item_pages"],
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
/**
 * board.write's done answer to a plan's write: the plan it made or changed, its revision now,
 * the proposal it made or decided, the task it linked, and the tasks whose consequence of a
 * change could not land. Its refusals and failures are CC-29's.
 */
const planWriteDone = object(
  {
    board: boardId,
    action: str({ values: PLAN_WRITE_ACTIONS }),
    status: literal("done"),
    recorded_by: pageText(PAGE_TEXT.person),
    plan: planId,
    rev: count,
    proposal: count,
    task: viewText(VIEW_TEXT.id),
    failed: array(object({ task_id: viewText(VIEW_TEXT.id), message: pageText(PAGE_TEXT.line) }), WRITE_FAILED_ROWS),
  },
  ["recorded_by", "plan", "rev", "proposal", "task", "failed"],
);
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
/** The audit trail's page of tasks with history (CC-33): PROTOCOL.md, "A page". */
const auditPage = object(
  {
    totals: object(Object.fromEntries(AUDIT_KINDS.map((kind) => [kind, count]))),
    count,
    rows: rows(
      object(
        { id: viewText(VIEW_TEXT.id), title: pageText(PAGE_TEXT.title), total: count, notable: count, last_at: isoTime },
        ["last_at"],
      ),
      HISTORY_ROWS.audit,
    ),
    next: boardCursor,
  },
  ["next"],
);

/** A page of the recently changed files (CC-33). */
const recentFilesPage = object(
  {
    rows: rows(
      object(
        {
          path: pageText(PAGE_TEXT.path),
          task_id: viewText(VIEW_TEXT.id),
          title: pageText(PAGE_TEXT.title),
          state: pageText(PAGE_TEXT.name),
          recorded_at: isoTime,
          tasks: count,
        },
        ["recorded_at"],
      ),
      HISTORY_ROWS.recent_files,
    ),
    next: boardCursor,
  },
  ["next"],
);

/** One file's or folder's history: the tasks that changed it, newest first (CC-33). */
const filePage = object({
  path: pageText(PAGE_TEXT.path),
  folder: bool(),
  tasks: windowRows(
    object(
      {
        task_id: viewText(VIEW_TEXT.id),
        title: pageText(PAGE_TEXT.title),
        state: pageText(PAGE_TEXT.name),
        goal: pageText(HISTORY_TEXT.goal),
        status: viewText(VIEW_TEXT.id),
        source: str({ values: ["git", "reported"] }),
        recorded_at: isoTime,
        files: rows(pageText(PAGE_TEXT.path), HISTORY_ROWS.file_paths),
      },
      ["title", "state", "goal", "recorded_at"],
    ),
    // CC-73: a page of them, of every task the core holds.
    WINDOW_ROWS.tasks,
  ),
});

// --- The GitHub page and the proof queue (CC-36) --------------------------------------

/** A pull request a row names: its number, whether GitHub confirmed its merge, and whether its URL is that number's on the board's repository. */
const githubPr = object({ number: int({ min: 1, max: Number.MAX_SAFE_INTEGER }), verified: bool(), linked: bool() }, ["verified"]);

/** The board's GitHub page: PROTOCOL.md, "The GitHub page". */
const githubPage = object(
  {
    repo: str({ max: GITHUB_TEXT.repo, pattern: GITHUB_REPO }),
    app: object({ configured: bool(), installed: bool(), account: pageText(PAGE_TEXT.person) }, ["installed", "account"]),
    last_delivery_at: isoTime,
    counts: counts(GITHUB_STATUSES),
    needs_you: object({
      rows: array(
        object(
          {
            task_id: viewText(VIEW_TEXT.id),
            title: pageText(PAGE_TEXT.title),
            state: pageText(PAGE_TEXT.name),
            at: isoTime,
            reason: pageText(PAGE_TEXT.line),
            refusal: pageText(PAGE_TEXT.line),
            pr: githubPr,
          },
          ["at", "refusal", "pr"],
        ),
        GITHUB_ROWS.needs_you,
      ),
      more: bool(),
    }),
    proofs: object({
      rows: array(
        object(
          {
            task_id: viewText(VIEW_TEXT.id),
            title: pageText(PAGE_TEXT.title),
            quality_gate: pageText(PAGE_TEXT.name),
            who: str({ values: PROOF_WHO }),
            criteria: count,
            prs: rows(
              object(
                {
                  number: int({ min: 1, max: Number.MAX_SAFE_INTEGER }),
                  linked: bool(),
                  sha: str({ max: 40, pattern: /^[0-9a-f]{7,40}$/ }),
                  merged_at: isoTime,
                },
                ["sha", "merged_at"],
              ),
              GITHUB_ROWS.proof_prs,
            ),
            last_proof: object(
              {
                verdict: str({ values: PROOF_VERDICTS }),
                at: isoTime,
                by: pageText(PAGE_TEXT.person),
                verifier: pageText(PAGE_TEXT.person),
              },
              ["at", "by", "verifier"],
            ),
          },
          ["last_proof"],
        ),
        GITHUB_ROWS.proofs,
      ),
      more: bool(),
    }),
  },
  ["repo", "last_delivery_at"],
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
    // CC-72: a page of each list at a time; the requests say how many of them are pending.
    requests: pagedRows(requestPageRow, PAGE_ROWS.requests, { pending: count }),
    zones: pagedRows(zonePageRow, PAGE_ROWS.zones),
    plans: pagedRows(planPageRow, PAGE_ROWS.plans),
    plan: planPage,
    audit: auditPage,
    recent_files: recentFilesPage,
    file: filePage,
    // The zones' owners and the board's settings (CC-34).
    zone_owners: zoneOwners,
    tasks_read: bool(),
    owners: rows(ownerPageRow, PAGE_ROWS.owners),
    settings: settingsPage,
    // The board's GitHub page and its proof queue (CC-36).
    github: githubPage,
  },
  [
    "message", "last_ok_at", "task", "requests", "zones", "plans", "plan", "audit", "recent_files", "file", "zone_owners",
    "tasks_read", "owners", "settings", "github",
  ],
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
    // CC-72: the tasks in review whose pull requests all merged, as the console's stat chip narrows them.
    merged: bool(),
  },
  ["query", "zone", "no_zone", "owner", "topic", "plan", "stuck", "state", "merged"],
);

/** The page of each column the board's lists show, from 0 (CC-72): a column it does not name shows its first. */
const boardListPages = object(Object.fromEntries(STATE_COUNTS.map((key) => [key, count])), STATE_COUNTS);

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
    // CC-72: the console's card flags that GET task-facts gives it.
    signals,
    open_prs: openPrs,
  },
  ["plan_id", "plan_item", "updated_at", "stuck", "grant", "signals", "open_prs"],
);

/** One board's lists: PROTOCOL.md, "The board's lists". */
const boardList = object(
  {
    board: boardId,
    status: str({ values: VIEW_STATUSES }),
    last_ok_at: isoTime,
    filters: boardListFilters,
    // CC-72: the pages asked for, as the request named them.
    pages: boardListPages,
    total: count,
    shown: count,
    // CC-72: `merged`, once GET task-facts has been read.
    stats: object(
      { open: count, in_review: count, merged: count, in_progress: count, todo: count, triage: count },
      ["merged"],
    ),
    columns: object(Object.fromEntries(STATE_COUNTS.map((key) => [key, pagedRows(boardListRow, BOARD_LIST_ROWS.column)]))),
    options: object({
      zones: rows(object({ id: viewText(VIEW_TEXT.id), name: viewText(VIEW_TEXT.name) }, ["name"]), BOARD_LIST_ROWS.zones),
      owners: rows(viewText(VIEW_TEXT.person), BOARD_LIST_ROWS.owners),
      topics: rows(viewText(VIEW_TEXT.id), BOARD_LIST_ROWS.topics),
      plans: rows(object({ id: viewText(VIEW_TEXT.id), title: viewText(VIEW_TEXT.title) }, ["title"]), BOARD_LIST_ROWS.plans),
    }),
  },
  ["last_ok_at", "pages", "total", "shown", "stats", "columns", "options"],
);

/** A machine key, as the board writes it: `ccm_` and 32 hex digits. */
const machineKey = str({ max: 200, pattern: /^ccm_[A-Za-z0-9_-]{8,}$/ });
/** The core's own name for a pairing: never the poll token, which stays in the core. */
const pairingId = str({ max: 64, pattern: /^[a-z0-9-]{1,64}$/ });
/** An invite ticket the console made: a pairing's poll token, `pair_` and 32 hex digits (CC-36). */
const pollToken = str({ max: 205, pattern: /^pair_[A-Za-z0-9_-]{8,200}$/ });
/** The core's own name for an export it holds (CC-36). */
const exportId = str({ max: 40, pattern: /^export-[0-9]{1,15}$/ });
/** The name the board suggests for its export's file, as the core keeps it: a plain file name ending in .md. */
export const EXPORT_FILENAME = /^[A-Za-z0-9][A-Za-z0-9._-]{0,96}\.md$/;
/** A tenant or repository name, as the board writes them. */
const boardName = str({ max: 63, pattern: /^[a-z0-9][a-z0-9._-]{0,62}$/ });
/** A person's address, as they type it and the board writes it back. */
const email = str({ max: 254, pattern: /^[^\s@]+@[^\s@]+$/ });
/**
 * A person's session, as the board's verify answer writes it: 43 characters of base64url
 * (pow/commitcycle apps/api/src/identity.ts:314). Secret: only session.set and auth.verify's
 * answer carry one.
 */
const sessionToken = str({ max: 200, pattern: /^[A-Za-z0-9_-]{20,200}$/ });
/** One of a person's sessions, by the twelve characters of its hash the board shows (identity.ts:296-317). */
const sessionId = str({ max: 64, pattern: /^[0-9a-f]{6,64}$/ });
/** What a request to a service's /v1/auth/ routes met: a refusal in the board's words, or no usable answer. */
const authRefused = object({ status: literal("refused"), http: int({ min: 400, max: 499 }), message });
const authFailed = object({ status: literal("failed"), message });
/** The board no longer takes the session the core held, or the core holds none: it holds none now. */
const signedOut = object({ status: literal("signed_out"), message });

// The fields of CC-41's writes, and what admin.read answers.
/** A user's id, as the board writes it in its members list. */
const userId = str({ max: ADMIN_TEXT.user, pattern: /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/ });
/** A machine's id in the board's list: the first 12 hex digits of its key's SHA-256, never the key (identity.ts:433-436). */
const machineId = str({ max: 12, pattern: /^[0-9a-f]{12}$/ });
/** A pairing code as the board writes it, `XXXX-XXXX`, upper case (pairing.ts:29, 113). */
const pairingCode = str({ max: 9, pattern: /^[A-Z2-9]{4}-[A-Z2-9]{4}$/ });
/** An address an owner types for a member or a zone's owner: with a dot in its domain, as the board's members route takes it. */
const memberEmail = str({ max: ADMIN_TEXT.email, pattern: /^[^@\s]+@[^@\s]+\.[^@\s]+$/ });
/** A zone's id, as zones.yml holds it: kebab-case (gate.ts, ZONE_ID). */
const zoneId = str({ max: 40, pattern: /^[a-z0-9][a-z0-9-]{0,39}$/ });
const glob = str({ max: ADMIN_TEXT.glob, pattern: /^\S(.*\S)?$/ });
const adminFields = {
  "settings.mode": object({ mode: str({ values: REPO_MODES }) }),
  "settings.failure_policy": object({ policy: str({ values: FAILURE_POLICIES }) }),
  "settings.pr_policy": object(
    {
      pr_open: bool(),
      github_repo: str({ max: 100, pattern: /^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/ }),
      credential: str({ max: 67, pattern: /^CC_[A-Z0-9_]{1,64}$/ }),
    },
    ["pr_open", "github_repo", "credential"],
  ),
  "settings.proof": object(
    {
      notes: str({ max: ADMIN_TEXT.notes }),
      ci_required: array(str({ max: ADMIN_TEXT.check, pattern: /^\S(.*\S)?$/ }), PAGE_ROWS.ci_required),
      add_url: object({ label: str({ max: 40, pattern: /^\S(.*\S)?$/ }), url: str({ max: ADMIN_TEXT.url, pattern: /^https:\/\/\S+$/ }) }),
      remove_url: str({ max: 40 }),
    },
    ["notes", "ci_required", "add_url", "remove_url"],
  ),
  "zones.edit": object(
    {
      zone: zoneId,
      risk: str({ values: ZONE_RISKS }),
      default_policy: str({ values: POLICIES }),
      owner: memberEmail,
      add_paths: array(glob, PAGE_ROWS.zone_paths),
      remove_paths: array(glob, PAGE_ROWS.zone_paths),
    },
    ["risk", "default_policy", "owner", "add_paths", "remove_paths"],
  ),
  "member.add": object({ email: memberEmail, role: str({ values: MEMBER_ROLES }) }),
  "member.role": object({ member: userId, role: str({ values: MEMBER_ROLES }) }),
  "member.remove": object({ member: userId }),
  "machine.revoke": object({ machine: machineId }),
  "pair.approve": object({ code: pairingCode, base: baseUrl }, ["base"]),
} satisfies Record<(typeof ADMIN_ACTIONS)[number], Schema>;
const mintFields = object({ label: str({ max: ADMIN_TEXT.label }) });
const memberRow = object(
  { user_id: userId, email: str({ max: ADMIN_TEXT.email }), role: str({ values: MEMBER_ROLES }), joined: isoTime },
  ["joined"],
);
const machineRow = object(
  {
    id: machineId,
    label: str({ max: ADMIN_TEXT.label }),
    paired_by: userId,
    paired_at: isoTime,
    last_seen_at: isoTime,
  },
  ["paired_by", "paired_at", "last_seen_at"],
);
const adminList = str({ values: ADMIN_LISTS });
/** CC-42: the organization's plan, as GET entitlement answers a person (entitlement.ts, `EntitlementView`). */
const entitlement = object(
  {
    plan: str({ values: PLANS }),
    team: rows(object({ capability: str({ max: ENTITLEMENT_TEXT.name }), open: bool() }), ENTITLEMENT_ROWS.team),
    free: rows(str({ max: ENTITLEMENT_TEXT.name }), ENTITLEMENT_ROWS.free),
    notice: object({
      headline: str({ max: ENTITLEMENT_TEXT.notice }),
      changed: str({ max: ENTITLEMENT_TEXT.notice }),
      unchanged: str({ max: ENTITLEMENT_TEXT.notice }),
      action: str({ max: ENTITLEMENT_TEXT.notice }),
    }),
  },
  ["notice"],
);

/**
 * CC-82: one file a setup wrote, as GET setup renders it: its path, its content cut to
 * SETUP_TEXT.content, and `cut` when it was.
 */
const setupFile = object(
  { path: str({ max: SETUP_TEXT.path }), content: str({ max: SETUP_TEXT.content }), cut: literal(true) },
  ["cut"],
);

/** A request's envelope around its method's params, which hello and boards.status may leave out. */
// --- This Mac's Claude Code sessions (CC-52) ---------------------------------------------
//
// Local, not the board's: the core learns them from cc-hook, from `claude agents --json` and
// from the app's own herdr-core, and sends the board nothing of them. See PROTOCOL.md,
// "This Mac's sessions".

/** The most sessions a sessions view lists, its newest states first; it says how many it left out. */
export const SESSIONS_ROWS = 50;
export const SESSION_STATES = ["started", "working", "waiting", "turn_ended", "ended", "not_reported"] as const;
export const SESSION_WAITS = ["permission", "question", "plan", "form", "auth"] as const;
/** Who started a session: the person through CC, the person elsewhere, or a Lead (a session with no task). */
export const SESSION_STARTERS = ["cc", "you", "lead"] as const;
export const SESSION_SOURCES = ["hooks", "agents", "herdr", "processes"] as const;
export const HERDR_STATUSES = ["starting", "running", "missing", "failed"] as const;
export const HOOKS_STATUSES = ["listening", "failed"] as const;
export const AGENTS_STATUSES = ["off", "polling", "failed"] as const;
/** The most UTF-16 code units of each text of a session. */
export const SESSION_TEXT = { id: 160, path: 1024, branch: 255, name: 120, terminal: 40 } as const;
/** The most terminals the core reads of herdr-core's list (herdr.ts), so the most a view counts (CC-57). */
export const HERDR_TERMINALS_MAX = 500;

// --- Codex sessions beside Claude Code's (CC-65) ------------------------------------------
//
// A session's engine is the program it runs: Claude Code, or Codex. The core learns Codex's
// sessions from ps, which names each codex, and lsof, which tells the folder it works in; from
// the app's own herdr-core, whose terminal state Codex reports for the sessions the app started
// (a wait for the person to sign in among them: auth); and from cc-hook, which Codex runs as
// its notify program when a turn ends. heard_from says herdr or processes for a Codex session
// only herdr-core's terminal or only ps told of, and hooks once its notify did. A Codex session
// the app did not start reports nothing but that it runs: not_reported. See PROTOCOL.md, "This
// Mac's sessions".

/** The program a session runs. */
export const SESSION_ENGINES = ["claude", "codex"] as const;

const localPath = str({ max: SESSION_TEXT.path, pattern: /^\/[^\0]*$/ });
const localSessionId = str({ max: SESSION_TEXT.id, pattern: /^[A-Za-z0-9][A-Za-z0-9._:-]*$/ });
/** The claude the app names: an absolute path to a program named claude. */
const claudePath = str({ max: SESSION_TEXT.path, pattern: /^\/(?:[^\0\n]*\/)?claude$/ });
const sessionRow = object(
  {
    id: localSessionId,
    engine: str({ values: SESSION_ENGINES }),
    cwd: localPath,
    branch: str({ max: SESSION_TEXT.branch }),
    board: boardId,
    task: str({ max: VIEW_TEXT.id, pattern: /^[A-Z]+-\d+$/ }),
    started_by: str({ values: SESSION_STARTERS }),
    lead: localSessionId,
    terminal: str({ max: SESSION_TEXT.terminal }),
    state: str({ values: SESSION_STATES }),
    waiting_for: str({ values: SESSION_WAITS }),
    since: isoTime,
    pid: int({ min: 2, max: 2_147_483_647 }),
    name: str({ max: SESSION_TEXT.name }),
    heard_from: str({ values: SESSION_SOURCES }),
  },
  ["branch", "board", "task", "lead", "terminal", "waiting_for", "pid", "name"],
);
const sessionsView = object({
  sessions: rows(sessionRow, SESSIONS_ROWS),
  herdr: object(
    { status: str({ values: HERDR_STATUSES }), terminals: int({ min: 0, max: HERDR_TERMINALS_MAX }), message },
    ["terminals", "message"],
  ),
  hooks: object({ status: str({ values: HOOKS_STATUSES }), socket: localPath, message }, ["socket", "message"]),
  agents: object({ status: str({ values: AGENTS_STATUSES }), message }, ["message"]),
});

// --- A board's checkout on this Mac (CC-57) -----------------------------------------------
//
// Whether a folder the person chose is the top folder of a git checkout whose
// .zones/board.json names the board: read as the sessions read a session's folder. See
// PROTOCOL.md, "A board's checkout on this Mac".

/** Why a folder is not a board's checkout: each the app words for the person. */
export const CHECKOUT_REFUSALS = ["not_a_folder", "not_a_checkout", "not_top_level", "no_board", "other_board"] as const;
/** The folder the person chose: an absolute path, on one line. */
const checkoutPath = str({ max: SESSION_TEXT.path, pattern: /^\/[^\0\n\r]*$/ });

// --- Starting a session through the gate (CC-60) ----------------------------------------
//
// A write the person confirmed behind Touch ID or the Mac's password, as board.write is: the
// app sends session.start only from the confirmation sheet. The core fetches origin's main in
// the board's checkout, cuts a worktree beside it, runs cycle start there, and once the gate
// passes asks the app's herdr-core to run claude in it; or, to start again, only runs claude
// in the worktree it made. See PROTOCOL.md, "Starting a session".

/** Where a start stopped: at the core's own checks, before anything ran, or at the step that ended it. */
export const START_STEPS = ["check", "fetch", "worktree", "gate", "claude", "codex"] as const;
/** Why the core refused a start before anything ran: each the app words for the person. */
export const START_REFUSALS = [
  "busy",
  "claude_path",
  "codex_path",
  "checkout",
  "holds_session",
  "worktree_exists",
  "no_worktree",
  "not_the_task",
  "no_hook",
  "hooks",
  "herdr",
] as const;
export const START_STATUSES = ["started", "refused", "failed"] as const;
/** The most UTF-16 code units of a program's words, as it printed them, that an answer carries. */
export const START_PRINTED_MAX = 4_000;
/** The cycle the app names: an absolute path to a program named cycle. */
const cyclePath = str({ max: SESSION_TEXT.path, pattern: /^\/(?:[^\0\n\r]*\/)?cycle$/ });
/** A task's id, as a branch binds it: CC-60. */
const startTask = str({ max: VIEW_TEXT.id, pattern: /^[A-Z]+-\d+$/ });
const startPrinted = str({ max: START_PRINTED_MAX });
/** A commit's id, in full: SHA-1's 40 hex digits, or SHA-256's 64. */
const commitId = str({ pattern: /^[0-9a-f]{40}(?:[0-9a-f]{24})?$/ });
/** What every start names: the board and the task, the board's checkout here, and the two programs the app names. */
const startFields = { board: boardId, task: startTask, checkout: checkoutPath, claude: claudePath, cycle: cyclePath };

// --- A Codex session's start (CC-65) ------------------------------------------------------
//
// The same write, confirmed the same way, naming the codex the app names in claude's place: the
// core asks herdr-core to run codex in the worktree with only command-line settings, the notify
// program cc-hook among them, and no prompt, no --trust and no sandbox or approval flag. A start
// stops at codex when herdr-core does not run it; refuses a codex whose path has = in it
// (codex_path); and says engine codex once it started. See PROTOCOL.md, "Starting a session".

/** The codex the app names: an absolute path to a program named codex. */
const codexPath = str({ max: SESSION_TEXT.path, pattern: /^\/(?:[^\0\n\r]*\/)?codex$/ });
/** What a Codex session's start names: a start's fields, with the codex the app names for claude. */
const codexStartFields = { board: boardId, task: startTask, checkout: checkoutPath, codex: codexPath, cycle: cyclePath };

// --- Hand in, close and send back in the task's own worktree (CC-62, CC-83) ----------------
//
// The worktree of a board's checkout that has a task's branch checked out, read with
// /usr/bin/git; and the one cycle command a close or a send-back runs there, by the cycle the
// app names, once a person confirmed it, and since CC-83 a hand-in's. See PROTOCOL.md, "Hand
// in, close and send back in the task's own worktree".

/** The moves cycle makes in a task's worktree, and no other: CC-62's two, and CC-83's hand-in. */
export const CYCLE_ACTIONS = ["task.close", "task.send_back", "task.hand_in"] as const;
/** Why the core found no worktree to run cycle in: each the app words for the person. */
export const WORKTREE_MISSES = ["no_worktree", "several", "gone", "no_board", "other_board", "not_a_checkout"] as const;
/** The most UTF-16 code units an answer carries of each of cycle's two streams. */
export const CYCLE_TEXT = { printed: 32_000 } as const;
// The cycle the app names is cyclePath, above (CC-60).
/** A task's branch, as the board binds it (taskIdFromBranch): its id after the prefix, and no space. */
const taskBranch = str({ max: SESSION_TEXT.branch, pattern: /^(?:task|spike|fix|feat)\/[A-Z]+-\d+(?:[-/][^\s\x00-\x1f\x7f]*)?$/ });
const printed = str({ max: CYCLE_TEXT.printed });
const cycleSaid = (max: number) => str({ max, pattern: /\S/ });
/** Where cycle runs: the board, the cycle, the board's checkout, the task's branch and the worktree that has it. */
const cyclePlace = { board: boardId, cycle: cyclePath, checkout: checkoutPath, branch: taskBranch, worktree: checkoutPath };
/** A run of cycle the core set going, by the id it gave it. */
const cycleRunId = str({ max: 64, pattern: /^[a-z0-9-]{1,64}$/ });
/** What a run is of: the board, the move, the task and the worktree. */
const cycleMove = { board: boardId, action: str({ values: CYCLE_ACTIONS }), task: plainId, worktree: checkoutPath };

// --- Sessions on an SSH machine (CC-64) ----------------------------------------------------
//
// Read with /usr/bin/ssh from the hosts the person names in the app, and never the board's:
// the core sends the board nothing of them. See PROTOCOL.md, "Sessions on an SSH machine".

/** The most hosts a request names, so the most a view shows. */
export const HOSTS_MAX = 10;
/** The longest host name: an alias of the person's ssh config or a host's name, with a user@ before it or not. */
export const HOST_NAME_MAX = 255;
/**
 * Letters, digits, dots, underscores and dashes, with one user@ before them or none: never an
 * option, since neither part starts with a dash, and never a path, a port or a shell word.
 */
export const HOST_NAME_PATTERN = /^(?:[A-Za-z0-9_][A-Za-z0-9._-]*@)?[A-Za-z0-9_][A-Za-z0-9._-]*$/;
/** How a host's last read went: `reading` until the first ends; then `read`, or why not. */
export const HOST_STATUSES = [
  "reading",
  "read",
  "unreachable",
  "key_refused",
  "host_key_unknown",
  "host_key_changed",
  "too_slow",
  "unreadable",
  "failed",
] as const;
export const HOST_ENGINES = ["claude", "codex"] as const;
/** Who started a host's session: the person, or a Lead, a session on that host with no task. */
export const HOST_STARTERS = ["you", "lead"] as const;

const hostName = str({ max: HOST_NAME_MAX, pattern: HOST_NAME_PATTERN });
/** A folder on the host: an absolute path. */
const hostPath = str({ max: SESSION_TEXT.path, pattern: /^\/[^\0]*$/ });
const hostPid = int({ min: 2, max: 2_147_483_647 });
const hostSession = object(
  {
    pid: hostPid,
    engine: str({ values: HOST_ENGINES }),
    cwd: hostPath,
    branch: str({ max: SESSION_TEXT.branch }),
    board: boardId,
    task: str({ max: VIEW_TEXT.id, pattern: /^[A-Z]+-\d+$/ }),
    started_by: str({ values: HOST_STARTERS }),
    lead: hostPid,
    since: isoTime,
  },
  ["branch", "board", "task", "lead"],
);
const hostState = object(
  {
    host: hostName,
    status: str({ values: HOST_STATUSES }),
    message,
    checked_at: isoTime,
    read_at: isoTime,
    sessions: rows(hostSession, SESSIONS_ROWS),
  },
  ["message", "checked_at", "read_at", "sessions"],
);
const hostsView = object({ hosts: array(hostState, HOSTS_MAX) });

// --- A session's terminal in the app (CC-61) ----------------------------------------------
//
// What the app's terminal view runs to show, in the session place, the herdr-core terminal a
// session of the view runs in: the app's herdr-core by its absolute path, its argv, the folder
// and the environment the core builds whole. The core runs none of it. See PROTOCOL.md, "A
// session's terminal in the app".

/** Why the core names no attach for a terminal: each the app words for the person. */
export const TERMINAL_REFUSALS = ["not_listed", "herdr_not_running", "terminal_ended"] as const;
/** The most words of the attach's argv, and variables of its environment. */
export const ATTACH_LIMITS = { argv: 8, env: 40, variable: 2048 } as const;
/** A terminal as a sessions view names it: one line, 40 at most. */
const terminalAddress = str({ max: SESSION_TEXT.terminal, pattern: /^[^\0\n\r]+$/ });
/** A terminal's size, in cells. */
const terminalCells = int({ min: 1, max: 10_000 });

// --- Who you are, and a new project or repository (CC-75) ---------------------------------
//
// What Settings' Account tab reads with the person's session, GET /v1/me, and the two writes it
// proposes as the person: a new project and a repository added to one. See PROTOCOL.md, "Who
// you are, and a new project or repository".

/** The writes account.write sends: POST /v1/projects and POST /v1/projects/<project>/repos. */
export const ACCOUNT_ACTIONS = ["project.create", "project.repo"] as const;
export type AccountAction = (typeof ACCOUNT_ACTIONS)[number];
/** The most projects account.read names, and repositories of each. */
export const ACCOUNT_ROWS = { projects: 50, repos: 50 } as const;
/** The most UTF-16 code units of a project's or a repository's name, as the person types it and the board shows it. */
export const ACCOUNT_TEXT = { name: 200 } as const;
/** A name the person typed: something in it, as the board takes it (auth.ts:446, 479). */
const accountName = str({ max: ACCOUNT_TEXT.name, pattern: /\S/ });
const accountRole = str({ values: ROLES });
const accountProject = object({
  id: boardName,
  name: accountName,
  role: accountRole,
  repos: rows(object({ id: boardName, name: accountName }), ACCOUNT_ROWS.repos),
});
const accountAction = str({ values: ACCOUNT_ACTIONS });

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
  // CC-52: this Mac's sessions.
  "sessions.view": object({ claude: claudePath, revision }, ["claude", "revision"]),
  // CC-57: a board's checkout on this Mac.
  "checkout.check": object({ board: boardId, path: checkoutPath }),
  // CC-60: a session's start through the gate, which only a confirmed write sends: a start, from
  // origin's main fetched, or, confirmed again once a fetch failed, from the origin/main the
  // checkout already has (skip_fetch); or a start again, claude alone, in the worktree the core
  // cut (again). Never both.
  "session.start": anyOf(
    object({ ...startFields, skip_fetch: literal(true) }, ["skip_fetch"]),
    object({ ...startFields, again: literal(true) }),
    // CC-65: a Codex session's, which names the codex the app names in claude's place.
    object({ ...codexStartFields, skip_fetch: literal(true) }, ["skip_fetch"]),
    object({ ...codexStartFields, again: literal(true) }),
  ),
  // CC-62: the task's own worktree, and the one cycle command a close or a send-back runs there;
  // CC-83: and a hand-in's.
  "worktree.find": object({ board: boardId, checkout: checkoutPath, branch: taskBranch }),
  "cycle.run": anyOf(
    object({
      ...cyclePlace,
      action: literal("task.close"),
      fields: object(
        {
          task: plainId,
          evidence: array(str({ max: MOVE_TEXT.evidence, pattern: /^https?:\/\/\S+$/ }), CLOSE_EVIDENCE_MAX),
          override: cycleSaid(MOVE_TEXT.override),
        },
        ["override"],
      ),
    }),
    object({ ...cyclePlace, action: literal("task.send_back"), fields: object({ task: plainId, reason: cycleSaid(MOVE_TEXT.reason) }) }),
    // CC-83: the note, held to what the board keeps, as board.write's task.hand_in holds it.
    object({ ...cyclePlace, action: literal("task.hand_in"), fields: object({ task: plainId, note: cycleSaid(MOVE_TEXT.note) }) }),
  ),
  "cycle.wait": object({ run: cycleRunId }),
  // CC-61: a session's terminal in the app.
  "terminal.attach": object({ terminal: terminalAddress }),
  "page.open": object({ board: boardId, place }),
  // CC-72: `list_page`, from 0, the page of the page's list to show: its requests, zones, plans, or a plan's phases and items.
  "page.view": object({ page: pageId, revision, list_page: count }, ["revision", "list_page"]),
  "page.close": object({ page: pageId }),
  "pair.start": object({ base: baseUrl, label: str({ max: 80 }) }),
  "pair.wait": object({ pairing: pairingId }),
  "pair.cancel": object({ pairing: pairingId }),
  "pair.revoke": object({ base: baseUrl, key: machineKey }),
  find: object({ query: str({ max: FIND_QUERY_MAX }), limit: int({ min: 1, max: FIND_ROWS }) }, ["limit"]),
  // CC-72: `pages`, the page of each column to list, from 0: its first page where it names none.
  "board.list": object({ board: boardId, revision, filters: boardListFilters, pages: boardListPages }, ["revision", "filters", "pages"]),
  // CC-85: how near a task is to the gate with the answers a person is typing, from what the core
  // holds. An answer left out is as the board holds it.
  "gate.readiness": object({
    board: boardId,
    task: plainId,
    answers: object(
      {
        // As long as the scope form sends them (task.scope): what it can send, it can preview.
        goal: str({ max: SPEC_WHOLE_TEXT.long }),
        non_goals: str({ max: SPEC_WHOLE_TEXT.long }),
        acceptance_criteria: array(str({ max: SPEC_WHOLE_TEXT.line, pattern: /\S/ }), SPEC_WHOLE_ROWS.criteria),
        affected_zones: array(object({ id: plainId, mode }), SPEC_WHOLE_ROWS.zones),
        quality_gate: str({ max: SPEC_WHOLE_TEXT.name }),
      },
      [...READINESS_FIELDS],
    ),
  }),
  // One option for each action of WRITE_ACTIONS, with its fields: a later action adds its own.
  "board.write": anyOf(
    object({
      board: boardId,
      action: literal("access.decide"),
      fields: object({ request: plainId, decision: str({ values: DECISIONS }) }),
    }),
    // CC-38: a task before the gate, and asking for access.
    ...taskWriteParams(),
    // As the signed-in person, with their session, and a time box (CC-37).
    object({
      board: boardId,
      action: literal("access.decide.person"),
      fields: object({ request: plainId, decision: str({ values: DECISIONS }), time_box: str({ values: TIME_BOXES }) }),
    }),
    // CC-40: moving a task.
    ...moveWriteParams(),
    // CC-39: plans.
    ...planWrites,
    // CC-74: a task's writes as the person signed in on this Mac.
    ...askWriteParams(),
    // CC-41: the board's settings, members, machines and the pairing code.
    ...ADMIN_ACTIONS.map((action) => object({ board: boardId, action: literal(action), fields: adminFields[action] })),
  ),
  // CC-73: `from`, the row, from 0, whose page of a list to show.
  "page.more": object({ page: pageId, part: str({ values: MORE_PARTS }), from: count }, ["part", "from"]),
  // Pairing with an invite ticket, and the board's export (CC-36).
  "pair.ticket": object({ base: baseUrl, ticket: pollToken }),
  "export.start": object({ board: boardId }),
  "export.part": object({ export: exportId, part: int({ min: 0, max: Number.MAX_SAFE_INTEGER }) }),
  "export.close": object({ export: exportId }),
  // Signing a person in (CC-37): see PROTOCOL.md, "Signing in".
  "auth.code": object({ base: baseUrl, email }),
  "auth.verify": object({ base: baseUrl, email, code: str({ max: 6, pattern: /^[0-9]{6}$/ }) }),
  "session.set": object({ sessions: array(object({ base: baseUrl, token: sessionToken }), MAX_SESSIONS) }),
  "session.list": object({ base: baseUrl }),
  "session.revoke": object({ base: baseUrl, session: sessionId }),
  "auth.logout": object({ base: baseUrl }),
  // CC-39: what a change to a plan would do, which the board answers and writes nothing for;
  // and a plan's body whole, for a person to change.
  "board.preview": anyOf(
    ...PREVIEW_ACTIONS.map((action) => object({ board: boardId, action: literal(action), fields: object(planChange) })),
  ),
  "plan.body": object({ board: boardId, plan: planId }),
  // CC-41
  "board.mint": anyOf(...MINT_ACTIONS.map((action) => object({ board: boardId, action: literal(action), fields: mintFields }))),
  "admin.read": object({ board: boardId, list: adminList }),
  // CC-82: what a setup wrote, as the board renders it, read with the Mac's key.
  "setup.read": object({ board: boardId }),
  // CC-64: sessions on an SSH machine, from the hosts the person named.
  "hosts.view": object({ hosts: array(hostName, HOSTS_MAX), revision }, ["revision"]),
  // CC-73: ⌘K's search of the boards the person chose, with their words.
  "find.board": object({ query: str({ max: FIND_QUERY_MAX, pattern: /\S/ }), boards: array(boardId, MAX_BOARDS) }),
  // CC-75: who the person signed in is, and a project or a repository made as them.
  "account.read": object({ base: baseUrl }),
  "account.write": anyOf(
    object({ base: baseUrl, action: literal("project.create"), fields: object({ name: accountName }) }),
    object({ base: baseUrl, action: literal("project.repo"), fields: object({ project: boardName, repo: accountName }) }),
  ),
  // CC-74: a task's spec whole, for a person to change.
  "task.spec": object({ board: boardId, task: plainId }),
} satisfies Record<string, Schema>;

/**
 * board.write's options for the writes of a task before the gate and of asking for access
 * (CC-38), one per action of TASK_WRITE_ACTIONS, with its fields. Every text is trimmed and
 * not empty; task.scope sends only the fields a person changed, at least one. CC-74: task.scope
 * sends a title and the expected files too, and texts as long as task.spec answers whole.
 */
function taskWriteParams(): Schema[] {
  const said = (max: number) => str({ max, pattern: /\S/ });
  const write = (action: (typeof TASK_WRITE_ACTIONS)[number], fields: Schema) => object({ board: boardId, action: literal(action), fields });
  const spec = {
    task: plainId,
    // CC-74
    title: said(SPEC_WHOLE_TEXT.title),
    goal: said(SPEC_WHOLE_TEXT.long),
    non_goals: str({ max: SPEC_WHOLE_TEXT.long }),
    acceptance_criteria: array(said(SPEC_WHOLE_TEXT.line), SPEC_WHOLE_ROWS.criteria),
    affected_zones: array(object({ id: plainId, mode }), SPEC_ROWS.zones),
    quality_gate: said(SPEC_TEXT.name),
    mode: str({ values: TASK_MODES }),
    topics: array(said(SPEC_TEXT.name), SPEC_ROWS.topics),
    priority: str({ values: PRIORITIES }),
    // CC-74: as the board keeps them, so that what is sent is what it holds.
    expected_files: array(str({ max: SPEC_WHOLE_TEXT.path, pattern: EXPECTED_FILE }), SPEC_WHOLE_ROWS.expected_files),
  };
  return [
    write("task.create", object({ title: said(SPEC_TEXT.title), requested_by: said(SPEC_TEXT.person) }, ["requested_by"])),
    write("task.file", object({ plan: plainId, item: plainId, title: said(SPEC_TEXT.title) }, ["title"])),
    write("task.scope", object(spec, Object.keys(spec).filter((key) => key !== "task"))),
    write("task.todo", object({ task: plainId })),
    write("task.interview", object({ request: said(SPEC_TEXT.request) })),
    write(
      "access.request",
      object({ task: plainId, zone: plainId, mode, reason: said(SPEC_TEXT.line), alternative: said(SPEC_TEXT.line) }),
    ),
  ];
}

/**
 * board.write's answers to those writes (CC-38), beside CC-29's: done with what the board
 * made, and refused with its failures field by field, which the app puts under its fields.
 * The interview writes nothing, so its refusal may be a 5xx with the board's words.
 */
function taskWriteResults(): Schema[] {
  const action = str({ values: TASK_WRITE_ACTIONS });
  return [
    object(
      {
        board: boardId,
        action,
        status: literal("done"),
        recorded_by: pageText(PAGE_TEXT.person),
        task: plainId,
        item: viewText(VIEW_TEXT.id),
        request: plainId,
        draft: specDraft,
        // CC-73: the open tasks that expect or touched the files the task expects, as the intake's and the scoping's answers say.
        overlaps: rows(overlapRow, WINDOW_ROWS.overlaps),
      },
      ["recorded_by", "task", "item", "request", "draft", "overlaps"],
    ),
    object(
      {
        board: boardId,
        action,
        status: literal("refused"),
        http: int({ min: 400, max: 599 }),
        message: str({ max: WRITE_REFUSAL_MAX }),
        failures: array(object({ field: viewText(VIEW_TEXT.id), message: str({ max: WRITE_REFUSAL_MAX }) }), WRITE_FAILURES_MAX),
      },
      ["failures"],
    ),
  ];
}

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
  // CC-52: this Mac's sessions.
  "sessions.view": anyOf(object({ revision, view: sessionsView }), object({ revision, unchanged: literal(true) })),
  // CC-57: a board's checkout on this Mac.
  "checkout.check": anyOf(
    object({ board: boardId, path: checkoutPath, status: literal("ok"), checkout: localPath }),
    object(
      { board: boardId, path: checkoutPath, status: literal("refused"), reason: str({ values: CHECKOUT_REFUSALS }), top: localPath, names: boardId },
      ["top", "names"],
    ),
    object({ board: boardId, path: checkoutPath, status: literal("failed"), message }),
  ),
  // CC-60: how a session's start went, and where it stopped.
  "session.start": anyOf(
    object(
      {
        board: boardId,
        task: startTask,
        status: literal("started"),
        // CC-65: a Codex session's start says so; Claude Code's says nothing of its engine.
        engine: literal("codex"),
        worktree: localPath,
        terminal: str({ max: SESSION_TEXT.terminal }),
        branch: str({ max: SESSION_TEXT.branch }),
        printed: startPrinted,
      },
      ["engine", "branch", "printed"],
    ),
    object(
      {
        board: boardId,
        task: startTask,
        status: literal("refused"),
        step: str({ values: START_STEPS }),
        reason: str({ values: START_REFUSALS }),
        message,
        worktree: localPath,
        printed: startPrinted,
      },
      ["reason", "worktree", "printed"],
    ),
    object(
      {
        board: boardId,
        task: startTask,
        status: literal("failed"),
        step: str({ values: START_STEPS }),
        message,
        worktree: localPath,
        printed: startPrinted,
        origin_main: commitId,
      },
      ["worktree", "printed", "origin_main"],
    ),
  ),
  // CC-62: the task's own worktree, and how cycle ended there, in its own words.
  "worktree.find": anyOf(
    object({ board: boardId, checkout: checkoutPath, branch: taskBranch, status: literal("found"), worktree: checkoutPath }),
    object(
      {
        board: boardId,
        checkout: checkoutPath,
        branch: taskBranch,
        status: literal("not_found"),
        reason: str({ values: WORKTREE_MISSES }),
        worktree: checkoutPath,
        names: boardId,
      },
      ["worktree", "names"],
    ),
    object({ board: boardId, checkout: checkoutPath, branch: taskBranch, status: literal("failed"), message }),
  ),
  "cycle.run": anyOf(
    object({ ...cycleMove, status: literal("running"), run: cycleRunId }),
    object({ ...cycleMove, status: literal("failed"), ran: literal(false), message }),
  ),
  "cycle.wait": anyOf(
    object({ run: cycleRunId, ...cycleMove, status: literal("done"), stdout: printed, stderr: printed, cut: literal(true) }, ["cut"]),
    object(
      {
        run: cycleRunId,
        ...cycleMove,
        status: literal("refused"),
        exit: int({ min: 1, max: 255 }),
        stdout: printed,
        stderr: printed,
        cut: literal(true),
      },
      ["cut"],
    ),
    object(
      { run: cycleRunId, ...cycleMove, status: literal("failed"), ran: bool(), message, stdout: printed, stderr: printed, cut: literal(true) },
      ["stdout", "stderr", "cut"],
    ),
    object({ run: cycleRunId, status: literal("unknown") }),
  ),
  // CC-61: a session's terminal in the app.
  "terminal.attach": anyOf(
    object(
      {
        terminal: terminalAddress,
        status: literal("ok"),
        program: localPath,
        argv: array(str({ max: SESSION_TEXT.path, pattern: /^[^\0]*$/ }), ATTACH_LIMITS.argv),
        cwd: localPath,
        env: array(str({ max: ATTACH_LIMITS.variable, pattern: /^[A-Za-z_][A-Za-z0-9_]*=[^\0]*$/ }), ATTACH_LIMITS.env),
        cols: terminalCells,
        rows: terminalCells,
      },
      ["cols", "rows"],
    ),
    object({ terminal: terminalAddress, status: literal("refused"), reason: str({ values: TERMINAL_REFUSALS }) }),
  ),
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
  // CC-85
  "gate.readiness": object({ board: boardId, task: plainId, readiness }),
  "board.write": anyOf(
    object(
      {
        board: boardId,
        action: str({ values: WRITE_ACTIONS }),
        status: literal("done"),
        recorded_by: pageText(PAGE_TEXT.person),
        // CC-41: what the board said beside it, such as that an address was a member already.
        note: message,
      },
      ["recorded_by", "note"],
    ),
    object({
      board: boardId,
      action: str({ values: WRITE_ACTIONS }),
      status: literal("refused"),
      http: int({ min: 400, max: 499 }),
      message: str({ max: WRITE_REFUSAL_MAX }),
    }),
    object({ board: boardId, action: str({ values: WRITE_ACTIONS }), status: literal("failed"), sent: bool(), message }),
    // CC-38: what a task's write adds to its answer.
    ...taskWriteResults(),
    // CC-40: a move the board did, with what its answer says; and its refusal field by field.
    ...moveResults(),
    // CC-39: what a plan's write adds to its answer.
    planWriteDone,
    // CC-74: the task a person's write concerns, and its refusal field by field.
    ...askWriteResults(),
  ),
  "page.more": object({ page: pageId, outcome: str({ values: MORE_OUTCOMES }) }),
  "pair.ticket": anyOf(object({ status: literal("waiting"), pairing: pairingId }), object({ status: literal("failed"), message })),
  "export.start": anyOf(
    object({
      export: exportId,
      status: literal("ready"),
      filename: str({ max: 100, pattern: EXPORT_FILENAME }),
      bytes: int({ min: 0, max: EXPORT.maxBytes }),
      parts: int({ min: 1, max: EXPORT.maxBytes }),
    }),
    object({ status: literal("failed"), message }),
  ),
  "export.part": object({ export: exportId, part: int({ min: 0, max: Number.MAX_SAFE_INTEGER }), text: str({ max: EXPORT.partUnits }) }),
  "export.close": object({ export: exportId, closed: bool() }),
  "auth.code": anyOf(object({ status: literal("sent"), from: email }, ["from"]), authRefused, authFailed),
  "auth.verify": anyOf(
    object({
      status: literal("signed_in"),
      token: sessionToken,
      email,
      organizations: array(object({ id: boardName, role: str({ values: ROLES }) }), ORGANIZATION_ROWS),
    }),
    authRefused,
    authFailed,
  ),
  "session.set": object({ sessions: array(object({ base: baseUrl }), MAX_SESSIONS) }),
  "session.list": anyOf(
    object({
      status: literal("listed"),
      sessions: array(
        object(
          {
            id: sessionId,
            label: str({ max: 80 }),
            created_at: isoTime,
            expires_at: isoTime,
            last_seen_at: isoTime,
            current: bool(),
          },
          ["label", "last_seen_at"],
        ),
        SESSION_ROWS,
      ),
    }),
    signedOut,
    authRefused,
    authFailed,
  ),
  "session.revoke": anyOf(object({ status: literal("revoked") }), signedOut, authRefused, authFailed),
  "auth.logout": anyOf(object({ status: literal("signed_out") }), authFailed),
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
  // CC-41
  "board.mint": anyOf(
    object({
      board: boardId,
      action: literal("pair.invite"),
      status: literal("done"),
      ticket: str({ max: 200, pattern: /^pair_[A-Za-z0-9_-]{8,}$/ }),
      expires_at: isoTime,
    }),
    object({
      board: boardId,
      action: literal("pair.connector"),
      status: literal("done"),
      url: str({ max: 400, pattern: /^https?:\/\/[^\s/?#]+\/v1\/mcp\/ccm_[A-Za-z0-9_-]{8,}$/ }),
      // CC-82: the id the machines list gives it, which the app waits for the first call by: not secret.
      machine: machineId,
    }),
    object({
      board: boardId,
      action: str({ values: MINT_ACTIONS }),
      status: literal("refused"),
      http: int({ min: 400, max: 499 }),
      message: str({ max: WRITE_REFUSAL_MAX }),
    }),
    object({ board: boardId, action: str({ values: MINT_ACTIONS }), status: literal("failed"), sent: bool(), message }),
  ),
  "admin.read": anyOf(
    object({ board: boardId, list: literal("members"), status: literal("read"), members: rows(memberRow, ADMIN_ROWS.members), seats: count }),
    object({ board: boardId, list: literal("machines"), status: literal("read"), machines: rows(machineRow, ADMIN_ROWS.machines) }),
    object({ board: boardId, list: literal("entitlement"), status: literal("read"), entitlement }),
    object({ board: boardId, list: adminList, status: literal("signed_out"), message }),
    object({ board: boardId, list: adminList, status: literal("refused"), http: int({ min: 400, max: 499 }), message: str({ max: WRITE_REFUSAL_MAX }) }),
    object({ board: boardId, list: adminList, status: literal("failed"), message }),
  ),
  // CC-82
  "setup.read": anyOf(
    object({ board: boardId, status: literal("read"), zones: count, files: rows(setupFile, SETUP_ROWS.files) }),
    object({ board: boardId, status: str({ values: SETUP_READ_STATUSES }), message }),
  ),
  // CC-74: a task's spec whole, for a person to change.
  "task.spec": taskSpecResult(),
  // CC-64: sessions on an SSH machine.
  "hosts.view": anyOf(object({ revision, view: hostsView }), object({ revision, unchanged: literal(true) })),
  // CC-73: what each board's search found for the person's words, best first, or why it found nothing.
  "find.board": object({
    results: array(
      anyOf(
        object({ board: boardId, status: literal("found"), rows: array(relatedRow, RELATED_READ), meaning: str({ values: SEARCH_MEANINGS }) }),
        object({ board: boardId, status: literal("failed"), message }),
      ),
      MAX_BOARDS,
    ),
  }),
  // CC-75
  "account.read": anyOf(
    object({ status: literal("read"), email, projects: rows(accountProject, ACCOUNT_ROWS.projects), read_at: isoTime }),
    signedOut,
    authRefused,
    authFailed,
  ),
  "account.write": anyOf(
    object({ action: literal("project.create"), status: literal("done"), project: object({ id: boardName, name: accountName }) }),
    object({ action: literal("project.repo"), status: literal("done"), repo: object({ project: boardName, id: boardName, name: accountName }) }),
    object(
      {
        action: accountAction,
        status: literal("refused"),
        http: int({ min: 400, max: 499 }),
        message: str({ max: WRITE_REFUSAL_MAX }),
        failures: array(object({ field: str({ max: 40 }), message: str({ max: WRITE_REFUSAL_MAX }) }), WRITE_FAILURES_MAX),
      },
      ["failures"],
    ),
    object({ action: accountAction, status: literal("failed"), sent: bool(), message }),
  ),
} satisfies Record<Method, Schema>;

// --- Moving a task (CC-40) ----------------------------------------------------------------

/**
 * board.write's options for the moves of a task (CC-40), one per action of MOVE_ACTIONS, with
 * its fields. A reason, a note and an override say something: trimmed, they are not empty. A
 * start's branch holds no space or control character, and its checkout is a path from the
 * root; a check names a criterion by its place, from 1; a close's evidence is links. The board
 * judges the rest, and its refusal is answered word for word.
 */
function moveWriteParams(): Schema[] {
  const said = (max: number) => str({ max, pattern: /\S/ });
  const write = (action: (typeof MOVE_ACTIONS)[number], fields: Schema) => object({ board: boardId, action: literal(action), fields });
  const because = object({ task: plainId, reason: said(MOVE_TEXT.reason) });
  return [
    write(
      "task.start",
      object(
        {
          task: plainId,
          branch: str({ max: MOVE_TEXT.branch, pattern: /^[^\s\x00-\x1f\x7f]+$/ }),
          checkout: str({ max: MOVE_TEXT.checkout, pattern: /^\/[^\x00-\x1f\x7f]*$/ }),
        },
        ["branch", "checkout"],
      ),
    ),
    write("task.pause", because),
    write("task.cancel", because),
    write("task.hand_in", object({ task: plainId, note: said(MOVE_TEXT.note) })),
    write("task.renew", object({ task: plainId })),
    write("task.send_back", because),
    write("task.check", object({ task: plainId, criterion: int({ min: 1, max: CRITERIA_MAX }), checked: bool() })),
    write(
      "task.close",
      object(
        {
          task: plainId,
          evidence: array(str({ max: MOVE_TEXT.evidence, pattern: /^https?:\/\/\S+$/ }), CLOSE_EVIDENCE_MAX),
          override: said(MOVE_TEXT.override),
        },
        ["override"],
      ),
    ),
  ];
}

/**
 * board.write's answer to a move the board did (CC-40): the task it moved; for a start, a
 * send-back and a renewal, the branch the grant binds and when the grant ends; who the board
 * recorded as issuing a new grant; and for a hand-in with a note, whether the board kept it.
 * And its refusal, with the board's words field by field when it gave them so, as CC-38's
 * are: the gate's spec failures, and the closing gate's `events`, which an override answers.
 */
function moveResults(): Schema[] {
  const action = str({ values: MOVE_ACTIONS });
  return [
    object(
      {
        board: boardId,
        action,
        status: literal("done"),
        recorded_by: pageText(PAGE_TEXT.person),
        task: plainId,
        branch: viewText(MOVE_TEXT.branch),
        expires: isoTime,
        note_kept: bool(),
      },
      ["recorded_by", "task", "branch", "expires", "note_kept"],
    ),
    object({
      board: boardId,
      action,
      status: literal("refused"),
      http: int({ min: 400, max: 499 }),
      message: str({ max: WRITE_REFUSAL_MAX }),
      failures: array(object({ field: viewText(VIEW_TEXT.id), message: str({ max: WRITE_REFUSAL_MAX }) }), WRITE_FAILURES_MAX),
    }),
  ];
}

// --- The ask after the gate, a person's cancel, and a task's spec whole (CC-74) ------------

/**
 * board.write's options for CC-74's writes of a task as the person signed in: task.amend, the
 * ask's fields a person changed, at least one, each as task.scope takes it; and
 * task.cancel.person, a cancel's fields.
 */
function askWriteParams(): Schema[] {
  const said = (max: number) => str({ max, pattern: /\S/ });
  const write = (action: (typeof ASK_ACTIONS)[number], fields: Schema) => object({ board: boardId, action: literal(action), fields });
  const ask = {
    task: plainId,
    goal: said(SPEC_WHOLE_TEXT.long),
    non_goals: str({ max: SPEC_WHOLE_TEXT.long }),
    acceptance_criteria: array(said(SPEC_WHOLE_TEXT.line), SPEC_WHOLE_ROWS.criteria),
  };
  return [
    write("task.amend", object(ask, [...ASK_FIELDS])),
    write("task.cancel.person", object({ task: plainId, reason: said(MOVE_TEXT.reason) })),
  ];
}

/**
 * board.write's answer to CC-74's writes: done with the task it concerns, as task.scope's and a
 * move's are; refused with the board's words field by field when it gave them so, as theirs
 * are: the ask a machine may not change, the plan a machine may not cancel a task of.
 */
function askWriteResults(): Schema[] {
  const action = str({ values: ASK_ACTIONS });
  return [
    object({ board: boardId, action, status: literal("done"), recorded_by: pageText(PAGE_TEXT.person), task: plainId }, ["recorded_by"]),
    object({
      board: boardId,
      action,
      status: literal("refused"),
      http: int({ min: 400, max: 499 }),
      message: str({ max: WRITE_REFUSAL_MAX }),
      failures: array(object({ field: viewText(VIEW_TEXT.id), message: str({ max: WRITE_REFUSAL_MAX }) }), WRITE_FAILURES_MAX),
    }),
  ];
}

/**
 * task.spec's answer (CC-74): a task's spec whole, as the board holds it, every field it
 * could answer whole; one it could not, past SPEC_WHOLE_TEXT or SPEC_WHOLE_ROWS, holding a text
 * shaped like a key, or one the app's fields cannot give back as it is, is left out and named
 * in `cut`; and whether the task declares its zones at all (CC-87). Or why there is none.
 */
function taskSpecResult(): Schema {
  const status = str({ values: TASK_SPEC_STATUSES.filter((value) => value !== "content") });
  return anyOf(
    object(
      {
        board: boardId,
        task: plainId,
        status: literal("content"),
        state: str({ values: BOARD_LIST_STATES }),
        title: str({ max: SPEC_WHOLE_TEXT.title }),
        goal: str({ max: SPEC_WHOLE_TEXT.long }),
        non_goals: str({ max: SPEC_WHOLE_TEXT.long }),
        acceptance_criteria: array(str({ max: SPEC_WHOLE_TEXT.line }), SPEC_WHOLE_ROWS.criteria),
        affected_zones: array(object({ id: plainId, mode: str({ values: ACCESS_MODES }) }), SPEC_WHOLE_ROWS.zones),
        quality_gate: str({ max: SPEC_WHOLE_TEXT.name }),
        mode: str({ values: TASK_MODES }),
        topics: array(str({ max: SPEC_WHOLE_TEXT.name }), SPEC_WHOLE_ROWS.topics),
        priority: str({ values: PRIORITIES }),
        expected_files: array(str({ max: SPEC_WHOLE_TEXT.path }), SPEC_WHOLE_ROWS.expected_files),
        // CC-87: whether the task holds a list of zones at all, which the gate asks of it.
        zones_declared: bool(),
        cut: array(str({ values: SPEC_WHOLE_FIELDS }), SPEC_WHOLE_FIELDS.length),
      },
      [...SPEC_WHOLE_FIELDS],
    ),
    object({ board: boardId, task: plainId, status, message }),
  );
}

/**
 * Messages that carry a key, a person's session or a poll token, in the order of PROTOCOL.md's
 * table. Never logged, by either side. No answer carries a poll token; the one request that does
 * is pair.ticket, with the invite ticket the person pasted, which is one (CC-36). board.mint's
 * answer carries an invite ticket the board made, a poll token made to be handed on, or a
 * connector, a key in its address (CC-41).
 */
export const SECRET_TYPES = new Set([
  "boards.set.request",
  "pair.wait.result",
  "pair.revoke.request",
  "pair.ticket.request",
  // A person's session (CC-37): handed to the app once, and back to the core.
  "auth.verify.result",
  "session.set.request",
  // An invite ticket or a connector the board made (CC-41): shown once, and nowhere else.
  "board.mint.result",
]);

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
