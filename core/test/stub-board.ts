// A stand-in for the board, on this machine's loopback, for the core's tests.
//
// It answers the routes the core reads the way the real board does, as of
// pow/commitcycle@21aeb12 (apps/api/src, cited by file and line below): JSON with the
// cc-protocol header, 401 for a key it does not know, 404 "No such board." for the key
// of another board, and the six reads of the board reader, from facts a test holds
// in the board's own shapes and changes between reads. It records every request it
// gets, and lets a test queue the answer to the next request on a path: any status,
// any body, HTML, a redirect, a missing header or a delay.
//
// And the reads of the app's pages (CC-21): a task, its dossier, its files and the newest
// page of its events; every access request; a plan's computed view. And CC-35's: a task's
// plan context, its dossier's meta and proof, the board's task facts and its related tasks.
// And those of CC-33's: the audit trail, the recently changed files, one file's history, a
// task's older events by cursor and the records its close wrote.
//
// And the reads of the GitHub page and the proof queue (CC-36): GET github, GET github/items
// and GET proofs, from facts a test holds in the board's shapes; and GET export, the board's
// Markdown, from the text a test holds.
//
// It also answers pairing's three routes: POST /v1/pair, GET /v1/pair/<poll token> and
// DELETE /v1/pair, with the door's ten a minute for POST and DELETE. A test does what
// the person does in the console with `approve`, makes a code expire with `expire` or
// its own clock, and loses the answer that hands the key over with `dropCollect`. A
// key the stub hands over reads its board, as a paired Mac's does, until it is revoked.
// `invite` mints a ticket as the console's Connect a machine › From the board does
// (POST /v1/pair/invite, a pairing approved as it is made), which GET /v1/pair/<ticket>
// collects.
//
// And the one write the core sends (CC-29): POST access-requests/<id>/resolve, from a
// machine key, as routes/access.ts:53-171 and escalation.ts:197-284 answer it on a board with
// accounts. On a board with one member it decides a pending request in the name of whoever
// paired the key, and writes the event, "via <channel>"; on a board a test gives more
// members (`members`) it refuses with the board's own 403 sentence, as it does when nobody
// it knows paired the key (`pairer: null`) or the zone's owner is somebody else.
//
// And the writes of plans (CC-39, stub-plans.ts) a paired machine makes: a draft from
// Markdown, a change or its preview, a proposal, a task linked or taken out; a person's
// route answers a machine's key with the board's 403. Every other write is refused with
// 405: the core sends none.
//
// And CC-38's: POST tasks, POST plans/<id>/items/<key>/tasks, PUT tasks/<id>, POST
// tasks/<id>/transition to Todo, POST interview and POST access-requests, as routes/tasks.ts,
// plans.ts, drafting.ts and access.ts answer them, each with the board's own refusals. The
// interview answers as the deployment a test gives it (`interview`): no model (501), the
// rules' draft (interview/deterministic.ts), or a model that does not answer (503).
//
// And signing a person in (CC-37): POST /v1/auth/request-code, /v1/auth/verify and
// /v1/auth/logout, GET /v1/auth/sessions and DELETE /v1/auth/sessions/<id>, as
// routes/identity.ts:132-193 and :296-339 and auth.ts:97-335 answer them: a six-digit code for
// 10 minutes and five attempts, which a test reads with `code` as the person reads their mail,
// and a session for 30 days, labelled as verify names it. A session reads the boards of the
// organizations its person belongs to, and decides an access request in their own name, for a
// zone they own, or for a placeholder's zone as an owner of the organization (access.ts:85-158).
//
// And the moves of a task the core sends (CC-40), stub-board-moves.ts: POST
// tasks/<id>/transition and POST tasks/<id>/grant/renew, as the gate answers them; a move to
// Todo from anywhere but In Progress, CC-38's task.todo, is answered here. And a reviewer's
// two, as a person's session: PUT tasks/<id>/criteria/<n> and POST tasks/<id>/close, with the
// closing gate's refusals and an override signed with the person's address.
//
// `handle` answers a request in this process, without the network, for tests that
// move a clock of their own and must know when every answer is in.
//
// And an owner's administration, with a person's session (CC-41): the settings PUTs, the
// members and machines routes, a pairing code confirmed, an invite ticket and a connector
// made, for the people a test names (`people`). stub-board-admin.ts answers them.
//
// And what CC-42 reads: GET tasks/<id>/mentions, the mentions addressed to a task that no
// acknowledgement discharged, from the board's events (`stubMention`, `stubMentionAck`); and
// GET entitlement, the organization's plan, which a person's session reads and a machine's key
// gets the board's 403 for, on purpose (D-10).
//
// And who a person is, and the projects and repositories they make (CC-75),
// stub-board-account.ts: GET /v1/me, POST /v1/projects and POST /v1/projects/<project>/repos,
// with the board's refusals. A project is an organization: one for each tenant of the stub's
// boards to begin with (`projects`).

import { type AdminContext, identityAnswer, isAdminPath, settingsAnswer, type StubPerson } from "./stub-board-admin.ts";
// CC-75
import { type AccountContext, accountAnswer, isAccountPath, memberOf, projectsOf, type StubProject } from "./stub-board-account.ts";

import { stubMove, stubReview } from "./stub-board-moves.ts";
import { planWrite } from "./stub-plans.ts";

export type Recorded = {
  method: string;
  path: string;
  authorized: boolean;
  protocol: string | null;
  /** The body of a request that is not a GET, as it was sent. */
  body?: string;
};

export type Queued = {
  status?: number;
  body?: unknown;
  /** Raw text instead of JSON, such as an HTML page. */
  text?: string;
  headers?: Record<string, string>;
  /** Leave out the cc-protocol header. */
  noProtocolHeader?: boolean;
  delayMs?: number;
};

/** A task as the board's store holds it: apps/api/src/store.ts:42, `Task`. */
export type StubTask = {
  id: string;
  tenant_id: string;
  repo_id: string;
  title: string;
  state: string;
  goal: string | null;
  non_goals: string | null;
  affected_zones: { id: string; mode: "read" | "write" }[];
  acceptance_criteria: string[];
  expected_files?: string[];
  quality_gate: string;
  mode: "standard" | "spike";
  topics: string[];
  priority: string;
  triage_draft: string | null;
  branch: string | null;
  requested_by: string | null;
  owner: string | null;
  time_box: string | null;
  created_at: string;
  updated_at: string;
  /** Absent, not null, on a task in no plan (store.ts:72-81). */
  plan_id?: string;
  plan_item?: string | null;
  plan_item_hash?: string | null;
  plan_hold?: string | null;
};

/** A grant as the board's store holds it: apps/api/src/store.ts:339, `GrantRecord`. */
export type StubGrant = {
  task_id: string;
  tenant_id: string;
  repo_id: string;
  branch: string;
  mode: "standard" | "spike";
  zones: { id: string; mode: "read" | "write"; approved_by?: string; expires?: string }[];
  issued_at: string;
  expires: string;
  issued_by: string;
  holder?: { path: string; branch: string };
  sig?: string;
  repo_mode?: "memory" | "governance";
};

/** An access request: apps/api/src/store.ts:376, `AccessRequest`; the columns the board lists, d1.ts:126. */
export type StubRequest = {
  id: string;
  task_id: string;
  zone_id: string;
  mode: "read" | "write";
  reason: string;
  alternative: string;
  requested_by: string;
  state: "pending" | "approved" | "denied";
  decided_by: string | null;
  decided_at: string | null;
  ttl_hours: number | null;
  created_at: string;
};

/** A zone: apps/api/src/store.ts:325, `ZoneRecord`. */
export type StubZone = {
  zone_id: string;
  name: string;
  risk: "high" | "medium" | "low";
  owner: string;
  paths: string[];
  default_policy: "deny" | "read-only" | "open";
  secrets: boolean;
};

/** A plan as GET plans lists it: apps/api/src/plan-read.ts:35-41, `planSummaries`, with the counts of plans.ts:631 and 658. */
export type StubPlan = {
  id: string;
  title: string;
  state: "draft" | "active" | "closed";
  outcome: "achieved" | "abandoned" | null;
  rev: number;
  counts: {
    unfiled: number;
    open: number;
    in_progress: number;
    in_review: number;
    stale: number;
    declared: number;
    proved: number;
    items: number;
    unplanned: number;
    holds: number;
    proposals: number;
  };
  current_phase: string | null;
  updated_at: string;
};

/**
 * A row of the board's events, as GET events lists it: the nine columns of
 * apps/api/src/d1.ts:788, absent ones null. The board writes the types of
 * routes/tasks.ts:84 itself, with its own clock (gate.ts:732, :767, :885; escalation.ts:144,
 * :270); any other row is a machine's, mirrored through POST tasks/<id>/events
 * (routes/tasks.ts:549-580, store.ts:1204) with the `t` the machine gave it.
 */
export type StubEvent = {
  task_id: string;
  t: string;
  type: string;
  tool: string | null;
  path: string | null;
  zone: string | null;
  result: string | null;
  reason: string | null;
  actor: string | null;
};

/**
 * A note on a task as the dossier gives it: apps/api/src/store.ts:814, `TaskNote`, with
 * what handin.ts:98 `parseHandIn` makes of its body, which a test writes here itself.
 */
export type StubNote = {
  task_id: string;
  kind: "hand_in" | "reply";
  at: string;
  author: string;
  body: string;
  /** handin.ts:34, `HandInSummary`; null when the body carries none of its headings. */
  summary: {
    done: string[];
    extra: string[];
    different: string[];
    verification: string[];
    review?: string[];
    danger?: string[];
  } | null;
  /** Evidence by criterion, zero-based (handin.ts:48). */
  criteria: Record<number, string>;
};

/** A criterion a person checked: apps/api/src/store.ts:827, `TaskCheck`. */
export type StubCheck = { task_id: string; idx: number; checked_by: string; checked_at: string; text_hash: string | null };

/** A task's pull request: apps/api/src/store.ts:850, `TaskPr`. */
export type StubPr = {
  task_id: string;
  number: number;
  title: string;
  state: "OPEN" | "DRAFT" | "MERGED" | "CLOSED";
  url: string;
  head: string;
  head_sha: string;
  updated_at: string;
  /** Whether GitHub confirmed it (store.ts:860): a client's row never is. */
  verified?: boolean;
};

/** A task's record as the board keeps it: apps/api/src/store.ts:867, `TaskMeta`. */
export type StubMeta = {
  task_id: string;
  base_sha: string | null;
  record_state: string | null;
  record_owner: string | null;
  record_seen_at: string | null;
  reconciled_at?: string | null;
  /** In review with no pull request since this moment. */
  stale_since?: string | null;
  /** Why the closing gate refused a merge the board saw. */
  attention?: string | null;
};

/** A verifier's proof: apps/api/src/store.ts:886, `TaskProof`. */
export type StubProof = {
  task_id: string;
  verdict: "pass" | "fail" | "unclear";
  verifier: string;
  by: string;
  at: string;
  summary: string;
  criteria: { n: number; verdict: "pass" | "fail" | "unclear"; note: string; evidence: string[]; text_hash?: string }[];
  evidence: string[];
};

/** A task GET related finds: apps/api/src/search.ts, `Related`. */
export type StubRelated = {
  task_id: string;
  title: string;
  state: string;
  score: number;
  shared: string[];
  why: string | null;
  via: ("meaning" | "files" | "words")[];
};

/** A file a task touched: apps/api/src/store.ts:921, `TaskFile`. */
export type StubFile = { task_id: string; path: string; status: string; source: string; recorded_at: string };

/** A record a task's close wrote: apps/api/src/store.ts, `AuditRecord`, as GET tasks/<id>/audit gives it (CC-33). */
export type StubAudit = { task_id: string; closed_at: string; closed_by: string; body: string };

/**
 * The review packet the dossier spreads beside the hand-in (CC-51): apps/api/src/packet.ts,
 * `reviewPacket`, as a test writes it here itself, for the board builds it from records this
 * stub does not keep (its events by path, its zones' globs, the close's D-20 set).
 */
export type StubPacket = {
  ask: {
    goal: string | null;
    non_goals: string | null;
    criteria: { n: number; text: string; claim: string | null }[];
    orphan_claims: { n: number; claim: string }[];
    topics: string[];
    zones: { id: string; mode: "read" | "write" }[];
    expected_files: string[];
    amended: { t: string; actor: string; reason: string }[];
  };
  files: {
    recorded_at: string | null;
    watched: boolean;
    zones_judged: boolean;
    rows: {
      path: string;
      status: string;
      zone: string | null;
      declared: "read" | "write" | null;
      events: { t: string; tool: string | null }[];
      on_board: boolean;
    }[];
  };
  labels: {
    criteria: { n: number; label: "verified" | "asserted" | null; by: string | null }[];
    files: { path: string; label: "observed" | "asserted" }[];
  };
  counts: { unwitnessed: number; unwatched: number };
  plan: { id: string; title: string; rev: number; item: { ref: string; text: string; state: string; why: string } | null } | null;
  decisions: string[];
};

/** Everything the stub holds for one board, which a test changes between reads. */
export type BoardFacts = {
  tasks: StubTask[];
  /** By task id. */
  grants: Map<string, StubGrant>;
  requests: StubRequest[];
  zones: StubZone[];
  plans: StubPlan[];
  /** In the order they were written: the board's autoincrement, which breaks ties in `t`. */
  events: StubEvent[];
  /** Hand-in notes and replies, oldest first: the dossier gives each kind's latest. */
  notes: StubNote[];
  checks: StubCheck[];
  prs: StubPr[];
  files: StubFile[];
  /** A plan's computed view as GET plans/<id> gives it (plans.ts:316-324, `viewOf`), by plan id. */
  planViews: Map<string, Record<string, unknown>>;
  /** Each task's record, the dossier's meta and the task facts' (CC-35). */
  metas: StubMeta[];
  /** The verifier's last proof, by task id. */
  proofs: Map<string, StubProof>;
  /** GET tasks/<id>'s plan_context (plan-read.ts, `PlanContext`), by task id. */
  planContexts: Map<string, Record<string, unknown>>;
  /** CC-51: the review packet each task's dossier carries, by task id; none, as a board older than it sends. */
  packets: Map<string, StubPacket>;
  /**
   * What GET related finds, by the task it is asked for (its `task`), or asked for none, by its
   * words (its `q`, trimmed: CC-73): none, and search off, for any other.
   */
  related: Map<string, StubRelated[]>;
  /** A plan's revisions as GET plans/<id> gives them beside its view (routes/plans.ts:322), by plan id. */
  planRevisions: Map<string, unknown[]>;
  /**
   * The board's humans, as `humanCount` counts its organization's members (solo.ts:46): one
   * is a board a paired machine may decide on; more is a team board, which refuses it.
   */
  members: number;
  /** The email of whoever paired the board's keys (`caller.paired_by`); null: nobody the board knows. */
  pairer: string | null;
  /** The records each task's close wrote, oldest first (CC-33). */
  audits: StubAudit[];
  /**
   * CC-42: the organization's plan, as the identity store holds it for the board's tenant
   * (entitlement.ts, `entitlementKey`): null when nobody ever paid, which reads as solo.
   */
  plan: StubPlanName | null;
  /**
   * The organization's members' addresses, as the identity store lists them for the zone
   * owners (routes/board-reads.ts:261-279): null for a board with no identity service (CC-34).
   */
  memberEmails: string[] | null;
  /** The board's settings as its config table holds them, each null when unset (CC-34). */
  config: StubConfig;
  /** GET github's answer (github-board.ts, `describeBoardGithub`), as the board writes it. */
  github: StubGithub;
  /** The GitHub page's table (github-items.ts, `GithubItem`), every status, newest first. */
  githubItems: StubGithubItem[];
  /** The proof queue (proofs.ts, `ProofItem`), in the board's order (CC-36). */
  proofQueue: StubQueuedProof[];
  /** GET export's Markdown (export.ts, `renderExport`); null answers the 404 of a board that predates it. */
  exportText: string | null;
  /**
   * CC-38: what POST interview meets: no model configured (501), the rules' draft that a
   * deployment without one answers with, or a model that does not answer (503).
   */
  interview: "not_configured" | "rules" | "unavailable";
};

/**
 * What the board's config table holds for one repository (routes/board-config.ts:345-470):
 * each null when nobody set it, which each route answers with its default (CC-34).
 */
export type StubConfig = {
  mode: "memory" | "governance" | null;
  failure_policy: string | null;
  pr_policy: "on" | "off" | null;
  pr_repo: string | null;
  pr_credential: string | null;
  /** proofs.ts:9-14, `ProofConfig`, as PUT proof-config stored it. */
  proof_config: { urls: { label: string; url: string }[]; notes: string; ci_required: string[] } | null;
};

/** GET github: apps/api/src/github-board.ts:16-32, `BoardGithub`. */
export type StubGithub = {
  repo: string | null;
  app: {
    configured: boolean;
    slug: string | null;
    install_url: string | null;
    installed: boolean | null;
    installation_id: number | null;
    account: string | null;
    manage_url: string | null;
  };
  webhook: { last_received_at: string | null };
  counts: Record<"needs_you" | "closed_on_merge" | "paused" | "waiting_pr" | "unverified", number>;
};

/** A row of the GitHub page's table: apps/api/src/github-items.ts:18-31, `GithubItem`. */
export type StubGithubItem = {
  status: "needs_you" | "closed_on_merge" | "paused" | "waiting_pr" | "unverified";
  task_id: string;
  title: string;
  state: string;
  at: string;
  reason: string | null;
  pr_number: number | null;
  pr_url: string | null;
  pr_verified: boolean | null;
};

/** A task of the proof queue: apps/api/src/proofs.ts, `ProofItem`. */
export type StubQueuedProof = {
  id: string;
  title: string;
  goal: string | null;
  non_goals: string | null;
  acceptance_criteria: string[];
  quality_gate: string;
  who: "verifier" | "person";
  prs: { number: number; url: string; head_sha: string; merged_at: string | null }[];
  last_proof: { verdict: "pass" | "fail" | "unclear"; at: string; by: string; verifier: string | null } | null;
};

/** A pairing as the board's store holds it: apps/api/src/pairing.ts:82-91. */
export type StubPairing = {
  code: string;
  pollToken: string;
  label: string | null;
  /** Since the epoch, on the stub's clock. */
  expiresAt: number;
  /** The board the person chose in the console, once they pressed Connect. */
  approved: { tenant: string; repo: string } | null;
  collected: boolean;
  /** The answer that hands the key over is lost on the way: a proxy's 502 replaces it. */
  dropCollect: boolean;
  /** The person who confirmed the code, by their user id (CC-41). */
  approvedBy?: string;
};

/** A paired machine: apps/api/src/pairing.ts:172-181. */
export type StubMachine = {
  key: string;
  tenant: string;
  repo: string;
  label: string;
  revoked: boolean;
  // CC-41: what the board's machines list says of it.
  paired_by?: string;
  paired_at?: string;
  last_seen_at?: string;
  revoked_at?: string;
};

/** A person the board knows (CC-37): their address, and their role in each organization they belong to. */
export type StubUser = { email: string; orgs: Record<string, "owner" | "member"> };
/** A code the board mailed: auth.ts:195-203, six digits, 10 minutes, five attempts, used once. */
export type StubCode = { email: string; code: string; expiresAt: number; attempts: number; consumed: boolean; createdAt: number };
/** A person's session: auth.ts:325-334, with the token the board hands over once. */
export type StubSession = {
  token: string;
  email: string;
  label: string | null;
  created_at: string;
  expires_at: string;
  last_seen_at: string | null;
};

export type StubOptions = {
  /** The stub's clock, since the epoch, for a pairing's 10 minutes and the door's minute. */
  now?: () => number;
  /**
   * Sees each request to a board's routes (/v1/<tenant>/<repo>/…) before the board does,
   * as the network and the board's own state would: what it answers replaces the board's
   * answer, undefined lets the board answer. It may wait first.
   */
  before?: (request: Request) => Promise<Queued | undefined>;
  /** The people signed in, each with a session and a role in every organization here (CC-41). */
  people?: StubPerson[];
};

export type StubBoard = {
  base: string;
  requests: Recorded[];
  /**
   * Answers the next request whose path starts with `path` with `answer`; with `key`,
   * the next such request that carries that key; with `method`, the next of that method.
   */
  next(path: string, answer: Queued, key?: string, method?: string): void;
  /** Every pairing started, oldest first. */
  pairings: StubPairing[];
  /** Every machine the board handed a key to, oldest first. */
  machines: StubMachine[];
  /**
   * What Connect does in the console: approves the code into a board
   * (apps/api/src/pairing.ts:109-148). Null when it did, else the board's message.
   */
  approve(code: string, board: string): string | null;
  /** Ends a code's 10 minutes now. */
  expire(code: string): void;
  /** The answer that hands this code's key over is lost on the way, after the key is made. */
  dropCollect(code: string): void;
  /**
   * What the console's Connect a machine › From the board does (identity.ts:382-393): a
   * pairing approved into `board` as it is made, whose ticket, its poll token, collects the
   * key. The pairing is the last of `pairings`.
   */
  invite(board: string): string;
  /** The board a key opens: one the stub was started with, or handed over, until revoked. */
  opens(key: string): string | null;
  /** The people the board knows (CC-37): owner@example.com, an owner of pow, to begin with. */
  users: StubUser[];
  /** Every code the board mailed, oldest first. */
  codes: StubCode[];
  /** Every live session, oldest first. */
  sessions: StubSession[];
  /** The newest code the board mailed to an address, still to be used: what the person reads in their mail. */
  code(email: string): string | null;
  /** Ends the 10 minutes of every code mailed to an address now. */
  expireCode(email: string): void;
  /** Ends every session of a person, as a revoke from another of their sessions does. */
  endSessions(email: string): void;
  /** What the stub holds for a board it was started with, such as "pow/cc-app". */
  facts(board?: string): BoardFacts;
  /** Answers one request in this process, as the server does over the network. */
  handle(request: Request): Promise<Response>;
  stop(): void;
  /** The people signed in, which the members routes change (CC-41). */
  people: StubPerson[];
  /** CC-75: every project, with its repositories, oldest first: one for each tenant of the stub's boards to begin with. */
  projects: StubProject[];
};

const AT = "2026-12-11T09:00:00.000Z";

/** A task with the fields the board's store gives every task. */
export function stubTask(board: string, fields: Partial<StubTask> & { id: string; title: string; state: string }): StubTask {
  const [tenant, repo] = board.split("/");
  return {
    tenant_id: tenant ?? "pow",
    repo_id: repo ?? "cc-app",
    goal: null,
    non_goals: null,
    affected_zones: [],
    acceptance_criteria: [],
    expected_files: [],
    quality_gate: "none",
    mode: "standard",
    topics: [],
    priority: "none",
    triage_draft: null,
    branch: null,
    requested_by: "owner@example.com",
    owner: null,
    time_box: null,
    created_at: AT,
    updated_at: AT,
    ...fields,
  };
}

export function stubGrant(board: string, fields: Partial<StubGrant> & { task_id: string; expires: string }): StubGrant {
  const [tenant, repo] = board.split("/");
  return {
    tenant_id: tenant ?? "pow",
    repo_id: repo ?? "cc-app",
    branch: `task/${fields.task_id}`,
    mode: "standard",
    zones: [],
    issued_at: AT,
    issued_by: "owner@example.com",
    ...fields,
  };
}

export function stubRequest(
  fields: Partial<StubRequest> & { id: string; task_id: string; zone_id: string; reason: string },
): StubRequest {
  return {
    mode: "write",
    alternative: "",
    requested_by: "owner@example.com",
    state: "pending",
    decided_by: null,
    decided_at: null,
    ttl_hours: null,
    created_at: AT,
    ...fields,
  };
}

/** overlap.ts:26-36, `normalizeExpectedFiles` (CC-74): strings, trimmed, without a leading `./` or `/`, never above the repository, once, at most 200. */
export function expectedFiles(value: unknown): string[] | undefined {
  if (!Array.isArray(value)) return undefined;
  const out: string[] = [];
  for (const raw of value) {
    if (typeof raw !== "string") continue;
    const path = raw.trim().replace(/^\.\//, "").replace(/^\/+/, "");
    if (path && !path.startsWith("..") && !out.includes(path)) out.push(path);
    if (out.length >= 200) break;
  }
  return out;
}

/** store.ts:157-158, the ask and how the board names its fields (CC-74). */
const ASK_FIELDS = ["goal", "non_goals", "acceptance_criteria"] as const;
const ASK_WORDS: Record<string, string> = { goal: "the goal", non_goals: "the non-goals", acceptance_criteria: "the acceptance criteria" };
/** store.ts:165-168, `askValue`: whitespace does not count, and an empty field reads as empty. */
const askValue = (value: unknown): string => {
  const squash = (text: string) => text.replace(/\s+/g, " ").trim();
  const plain = Array.isArray(value) ? value.map((entry) => squash(String(entry))) : typeof value === "string" ? squash(value) : "";
  return plain.length ? JSON.stringify(plain) : "";
};

/** store.ts:209-217, `askMessage`: the refusal a machine meets, in the board's words. */
export function askMessage(task: string, fields: readonly string[]): string {
  const words = fields.map((field) => ASK_WORDS[field] ?? field);
  const list = words.length > 1 ? `${words.slice(0, -1).join(", ")} and ${words.at(-1)}` : (words[0] ?? "");
  const these = fields.length > 1 || fields[0] !== "goal";
  return (
    `${list.slice(0, 1).toUpperCase()}${list.slice(1)} ${these ? "are" : "is"} what ${task} was started to do, and its close is judged by ${these ? "them" : "it"}, ` +
    `so an agent does not change ${these ? "them" : "it"} after the gate (D-69). If the work turned out different, say so under ` +
    '"Different from the ask" in the hand-in, where the reviewer reads it beside the ask. ' +
    "Only a person amends the ask, through their own signed-in session, not a machine's token."
  );
}

/** store.ts:200-207, `askAmended`'s reason: the text each changed field replaced. */
function askAmended(task: StubTask, fields: readonly string[]): string {
  const was = fields.map((field) => {
    const prior = (task as Record<string, unknown>)[field];
    const text = Array.isArray(prior) ? prior.map((entry, i) => `${i + 1}. "${entry}"`).join(" ") : prior ? `"${prior}"` : "";
    return `${ASK_WORDS[field]} ${field === "goal" ? "was" : "were"} ${text || "empty"}`;
  });
  return `Ask amended — ${was.join("; ")}`;
}

export function stubEvent(fields: Partial<StubEvent> & { task_id: string; t: string; type: string }): StubEvent {
  return { tool: null, path: null, zone: null, result: null, reason: null, actor: null, ...fields };
}

/** The most events one GET events answers: apps/api/src/routes/board-reads.ts:21. */
export const EVENTS_PAGE = 1000;

/**
 * A mention, as the board writes one (CC-42, pow/commitcycle apps/api/src/mention.ts:258-290):
 * an event on the task addressed, `result` unacknowledged, `reason` the board's own sentence
 * (renderMention: the fact, then its zone and the checkout the sender claims), and `actor`
 * stamped from the sender's credential, a machine's label for a paired machine.
 */
export function stubMention(fields: {
  from: string;
  to: string;
  fact: string;
  t: string;
  zone?: string | null;
  checkout?: string | null;
  actor?: string;
}): StubEvent {
  const parts = [`${fields.from} → ${fields.to}: ${fields.fact}`];
  if (fields.zone) parts.push(`zone ${fields.zone}`);
  if (fields.checkout) parts.push(`claims checkout ${fields.checkout}`);
  return stubEvent({
    task_id: fields.to,
    t: fields.t,
    type: "mention",
    zone: fields.zone ?? null,
    result: "unacknowledged",
    reason: parts.join(" · "),
    actor: fields.actor ?? "machine:cycle on build-runner-2",
  });
}

/** A mention's acknowledgement, by the task it was addressed to: mention.ts:314-340, a second event, never an erasure. */
export function stubMentionAck(fields: { task: string; mention: string; t: string; actor?: string }): StubEvent {
  return stubEvent({ task_id: fields.task, t: fields.t, type: "mention_ack", reason: `acknowledged the mention of ${fields.mention}`, actor: fields.actor ?? "agent" });
}

/** mention.ts, `unacknowledged`: the mentions addressed to `task` that no acknowledgement discharged, in the order written. */
function openMentions(events: StubEvent[], task: string) {
  const acked = new Set<string>();
  for (const event of events) {
    const match = event.type === "mention_ack" ? /acknowledged the mention of (\S+)/.exec(event.reason ?? "") : null;
    if (match) acked.add(`${event.task_id}@${match[1]}`);
  }
  return events
    .filter((event) => event.type === "mention" && event.task_id === task && !acked.has(`${task}@${event.t}`))
    .map((event) => ({ t: event.t, to_task: event.task_id, zone: event.zone, actor: event.actor ?? "", reason: event.reason ?? "" }));
}

/** An organization's plan, in the board's words (entitlement.ts, `Plan`). */
export type StubPlanName = "solo" | "team" | "lapsed";

/** What GET entitlement answers a machine's key: routes/board-reads.ts:389-393, word for word. */
export const ENTITLEMENT_REFUSAL =
  "The plan is a person’s to read — sign in. A machine token is refused here on purpose: nothing may carry billing state down to where the hook reads (D-10).";

/**
 * GET entitlement (CC-42): routes/board-reads.ts:382-397 and entitlement.ts, `view`. A person
 * reads the plan; a machine's key gets the board's 403. `solo` and `lapsed` open nothing of
 * the Team plan, and only a lapse has a notice.
 */
function entitlementAnswer(plan: StubPlanName | null, person: boolean): Queued {
  if (!person) return { status: 403, body: { error: ENTITLEMENT_REFUSAL } };
  const held = plan ?? "solo";
  const team = held === "team";
  return {
    body: {
      plan: held,
      team: { "members-past-the-first": team, "cross-person-approvals": team, "audit-across-people": team, "required-check": team },
      free: ["board", "cycle-start", "grant-issue", "layer-2-enforcement", "layer-3-advisory", "agent-to-human-approvals", "audit-record"],
      notice:
        held === "lapsed"
          ? {
              headline: "The Team plan on this organization has lapsed.",
              changed:
                "Closed until it is paid again: seats past the first, cross-person approvals, the audit record gathered across more than one person, and the org-grade required check.",
              unchanged:
                "Everything Solo mode includes keeps working and is free: the board, cycle start, the grants already issued — which run to their own expiry — and the enforcement on your machine, which has never asked this board for permission and does not now.",
              action: "Renew the Team plan to reopen them. Your tasks, specs, decisions, playbooks and audit records stay exactly where they are.",
            }
          : null,
    },
  };
}

export function stubNote(fields: Partial<StubNote> & { task_id: string; body: string }): StubNote {
  return { kind: "hand_in", at: AT, author: "agent", summary: null, criteria: {}, ...fields };
}

/** A review packet with nothing in it, the hook watching and zones judged, with `fields` over it (CC-51). */
export function stubPacket(
  fields: {
    ask?: Partial<StubPacket["ask"]>;
    files?: Partial<StubPacket["files"]>;
    labels?: Partial<StubPacket["labels"]>;
    counts?: Partial<StubPacket["counts"]>;
    plan?: StubPacket["plan"];
    decisions?: string[];
  } = {},
): StubPacket {
  return {
    ask: {
      goal: null,
      non_goals: null,
      criteria: [],
      orphan_claims: [],
      topics: [],
      zones: [],
      expected_files: [],
      amended: [],
      ...fields.ask,
    },
    files: { recorded_at: AT, watched: true, zones_judged: true, rows: [], ...fields.files },
    labels: { criteria: [], files: [], ...fields.labels },
    counts: { unwitnessed: 0, unwatched: 0, ...fields.counts },
    plan: fields.plan ?? null,
    decisions: fields.decisions ?? [],
  };
}

export function stubPr(fields: Partial<StubPr> & { task_id: string; number: number; title: string }): StubPr {
  return {
    state: "OPEN",
    url: `https://github.com/pow/cc-app/pull/${fields.number}`,
    head: `task/${fields.task_id}`,
    head_sha: "0".repeat(40),
    updated_at: AT,
    ...fields,
  };
}

/**
 * CC-73: the open tasks but `id` that expect the same files as `expected`, or touched them, as
 * the board's overlap advice finds them (overlap.ts, overlapsFor) from its memory store's
 * search of paths (store.ts:1550-1568): a folder, a path ending in `/`, meets what is under it;
 * at most 50 touching rows a path, newest first; in task id order, numbers by their value.
 */
export function overlapsOf(facts: BoardFacts, id: string, expected: readonly string[]) {
  const open = ["Triage", "Todo", "In Progress", "In Review"];
  const meet = (a: string, b: string) => a === b || (a.endsWith("/") && b.startsWith(a)) || (b.endsWith("/") && a.startsWith(b));
  const stateOf = (task: string) => facts.tasks.find((candidate) => candidate.id === task)?.state ?? "";
  const wanted = expected.slice(0, 200);
  const found = new Map<string, { task_id: string; paths: string[]; touched: boolean }>();
  const add = (task: string, path: string, touched: boolean) => {
    const hit = found.get(task) ?? { task_id: task, paths: [], touched: false };
    found.set(task, hit);
    if (!hit.paths.includes(path)) hit.paths.push(path);
    hit.touched ||= touched;
  };
  const files = [...facts.files].sort((a, b) => b.recorded_at.localeCompare(a.recorded_at) || (a.task_id < b.task_id ? -1 : a.task_id > b.task_id ? 1 : 0));
  for (const path of wanted) {
    files.filter((file) => meet(path, file.path) && open.includes(stateOf(file.task_id))).slice(0, 50).forEach((file) => add(file.task_id, path, true));
  }
  for (const task of facts.tasks) {
    if (!open.includes(task.state)) continue;
    for (const path of wanted) if ((task.expected_files ?? []).some((other) => meet(path, other))) add(task.id, path, false);
  }
  return [...found.values()]
    .slice(0, 100)
    .filter((hit) => hit.task_id !== id)
    .flatMap((hit) => {
      const task = facts.tasks.find((candidate) => candidate.id === hit.task_id);
      if (!task || !open.includes(task.state)) return [];
      return [{ task_id: hit.task_id, title: task.title, state: task.state, paths: hit.paths, how: hit.touched ? "touched" : "expected" }];
    })
    .sort((a, b) => a.task_id.localeCompare(b.task_id, undefined, { numeric: true }));
}

/** routes/board-reads.ts:261-279: the zone map against the organization's members (CC-34). */
function zoneOwners(facts: BoardFacts) {
  const reason =
    facts.memberEmails === null
      ? "This board has no identity service, so who belongs to it cannot be established from here."
      : "This board knows no members for this organization, so whether an owner is one of them cannot be established. " +
        "An organization always has at least one member, so this is a board that cannot answer rather than an empty one.";
  const members = facts.memberEmails?.length ? facts.memberEmails : null;
  const roll = new Set((members ?? []).map((member) => member.trim().toLowerCase()));
  return {
    determined: members !== null,
    reason: members !== null ? null : reason,
    seats: members === null ? null : members.length,
    zones: facts.zones.map((zone) => {
      const owner = zone.owner.trim().toLowerCase();
      const resolution = owner === "" || owner.startsWith("todo@") ? "unowned" : members === null ? "unknown" : roll.has(owner) ? "member" : "stranger";
      return { zone_id: zone.zone_id, name: zone.name, risk: zone.risk, owner: zone.owner.trim() || null, resolution };
    }),
  };
}

/** The most events one page of a task's events holds: audit-page.ts:122, `LIMIT_MAX`. */
export const TASK_EVENTS_PAGE = 100;

const emptyFacts = (): BoardFacts => ({
  tasks: [],
  grants: new Map(),
  requests: [],
  zones: [],
  plans: [],
  events: [],
  notes: [],
  checks: [],
  prs: [],
  files: [],
  planViews: new Map(),
  metas: [],
  proofs: new Map(),
  planContexts: new Map(),
  packets: new Map(),
  related: new Map(),
  planRevisions: new Map(),
  members: 1,
  pairer: "owner@example.com",
  audits: [],
  plan: null,
  memberEmails: ["owner@example.com"],
  config: { mode: null, failure_policy: null, pr_policy: null, pr_repo: null, pr_credential: null, proof_config: null },
  github: {
    repo: null,
    app: { configured: false, slug: null, install_url: null, installed: null, installation_id: null, account: null, manage_url: null },
    webhook: { last_received_at: null },
    counts: { needs_you: 0, closed_on_merge: 0, paused: 0, waiting_pr: 0, unverified: 0 },
  },
  githubItems: [],
  proofQueue: [],
  exportText: null,
  interview: "not_configured",
});

/** The board's order of the GitHub page's statuses: github-items.ts, STATUSES. */
const GITHUB_STATUSES = ["needs_you", "closed_on_merge", "paused", "waiting_pr", "unverified"] as const;

export function stubGithubItem(fields: Partial<StubGithubItem> & { task_id: string; title: string }): StubGithubItem {
  return { status: "needs_you", state: "In Review", at: AT, reason: null, pr_number: null, pr_url: null, pr_verified: null, ...fields };
}

export function stubQueuedProof(fields: Partial<StubQueuedProof> & { id: string; title: string }): StubQueuedProof {
  return { goal: null, non_goals: null, acceptance_criteria: [], quality_gate: "manual", who: "person", prs: [], last_proof: null, ...fields };
}

export function stubZone(fields: Partial<StubZone> & { zone_id: string; name: string }): StubZone {
  return { risk: "medium", owner: "owner@example.com", paths: [], default_policy: "open", secrets: false, ...fields };
}

export function stubPlan(fields: Partial<StubPlan> & { id: string; title: string }): StubPlan {
  return {
    state: "active",
    outcome: null,
    rev: 1,
    counts: {
      unfiled: 0,
      open: 0,
      in_progress: 0,
      in_review: 0,
      stale: 0,
      declared: 0,
      proved: 0,
      items: 0,
      unplanned: 0,
      holds: 0,
      proposals: 0,
    },
    current_phase: null,
    updated_at: AT,
    ...fields,
  };
}

/**
 * The board's refusal of a paired machine's answer to an access request on a board with more
 * than one member: routes/access.ts:98-108, with solo.ts:58-68 `notSoloMessage` for a count.
 */
export function notSolo(members: number): string {
  return (
    `This board has ${members} members, so answering an access request from a paired machine is not the way through here — there is somebody to ask, ` +
    "and cross-person approval is exactly what a board with more than one human is for (D-44). " +
    'The ordinary path still works: `cycle pause <task> --reason "..."` hands the grant back and ' +
    "`cycle start <task>` re-earns it at the gate. " +
    "Answer it in the console, signed in as the zone’s owner: a machine token is one the " +
    "agent holds too, so on a board with somebody to ask it cannot be the one that says yes."
  );
}

/** A sign-in code lasts 10 minutes, and takes five attempts: identity.ts:359-362. */
const SIGN_IN_CODE_TTL_MS = 10 * 60_000;
const SIGN_IN_CODE_ATTEMPTS = 5;
/** Five codes an hour for one address: identity.ts:362, auth.ts:149-168. */
const SIGN_IN_CODES_PER_HOUR = 5;
/** A session lasts 30 days: identity.ts:365. */
const SESSION_MS = 30 * 86_400_000;
/** What the board says of every code it will not take: auth.ts:280-285. */
const CODE_REFUSED = "That code is not valid. Ask for a new one.";

const sha256 = (text: string) => new Bun.CryptoHasher("sha256").update(text).digest("hex");

/** The board's 32 characters for a code: apps/api/src/pairing.ts:29. */
const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
/** A pairing lasts 10 minutes: apps/api/src/pairing.ts:31. */
const PAIRING_TTL_MS = 10 * 60_000;
/** The door's bucket: 10 a minute per address (routes.ts:383-401, wrangler's 10/60). */
const DOOR_PER_MINUTE = 10;

const hex32 = () => crypto.randomUUID().replace(/-/g, "");

/**
 * GET setup's answer (CC-82), as apps/api/src/setup-files.ts renders it from the zones the board
 * holds: the zone map, the board binding and the AGENTS.md block, in cc_setup's order; and none
 * while the map is empty. The block is shorter than the board's: its markers and its zones.
 */
export function setupAnswer(zones: StubZone[], board: { api_url: string; tenant: string; repo: string }) {
  if (zones.length === 0) return { zones: 0, files: [] };
  const yml = ["# CC zone map — the parts of this codebase that are dangerous to touch.", "", "version: 1", "", "zones:"];
  for (const z of zones) {
    yml.push(`  - id: ${z.zone_id}`, `    name: "${z.name.replace(/"/g, "'")}"`, `    risk: ${z.risk}`, `    owner: ${z.owner}`);
    if (z.secrets) yml.push("    secrets: true");
    yml.push("    paths:", ...z.paths.map((path) => `      - "${path}"`), `    default_policy: ${z.default_policy}`, "");
  }
  const block = [
    "<!-- cc:begin -->",
    "## CommitCycle",
    "",
    `This repository answers to the board \`${board.tenant}/${board.repo}\` at ${board.api_url}.`,
    "",
    "### Protected zones",
    "",
    ...zones.map((z) => `- **${z.name}** (\`${z.zone_id}\`, ${z.default_policy}): ${z.paths.join(", ")}`),
    "<!-- cc:end -->",
  ];
  return {
    zones: zones.length,
    files: [
      { path: ".zones/zones.yml", content: yml.join("\n") },
      { path: ".zones/board.json", content: JSON.stringify(board, null, 2) },
      { path: "AGENTS.md", content: block.join("\n") },
    ],
  };
}

export function startStubBoard(
  boards: Record<string, string> = { "pow/cc-app": "ccm_stub0123456789abcdef" },
  options: StubOptions = {},
): StubBoard {
  const now = options.now ?? (() => Date.now());
  const requests: Recorded[] = [];
  const queue: { path: string; answer: Queued; key?: string; method?: string }[] = [];
  const pairings: StubPairing[] = [];
  const machines: StubMachine[] = [];
  const people: StubPerson[] = options.people ?? [];
  const revoked = new Set<string>();
  const users: StubUser[] = [{ email: "owner@example.com", orgs: { pow: "owner" } }];
  const codes: StubCode[] = [];
  const sessions: StubSession[] = [];
  /** The live session a token is, if any: an expired one is deleted as it is met (auth.ts:422-438). */
  const sessionOf = (token: string | null): StubSession | null => {
    if (token === null) return null;
    const found = sessions.find((session) => session.token === token);
    if (!found) return null;
    if (found.expires_at <= new Date(now()).toISOString()) {
      sessions.splice(sessions.indexOf(found), 1);
      return null;
    }
    return found;
  };
  const userOf = (email: string) => users.find((user) => user.email === email);
  /** When each request to the door went, on the stub's clock. */
  const door: number[] = [];
  /** The board a key opens, or null: a key the stub was started with, or one it handed over. */
  const holder = (key: string): string | null => {
    if (revoked.has(key)) return null;
    for (const [board, held] of Object.entries(boards)) if (held === key) return board;
    const machine = machines.find((m) => m.key === key && !m.revoked);
    return machine ? `${machine.tenant}/${machine.repo}` : null;
  };
  const held = new Map<string, BoardFacts>();
  /**
   * Each board's rows in the order the events route reads them: by `t` as text, ties in
   * the order they were written. Rows written since the last read are sorted and merged in,
   * so a log of a hundred thousand rows is not sorted again for every page; a row changed
   * in place after it was read sorts the whole log again.
   */
  const orders = new WeakMap<StubEvent[], { rows: { event: StubEvent; id: number }[]; count: number }>();
  const before = (a: { event: StubEvent; id: number }, b: { event: StubEvent; id: number }) =>
    a.event.t < b.event.t ? -1 : a.event.t > b.event.t ? 1 : a.id - b.id;
  const inOrder = (events: StubEvent[]) => {
    let order = orders.get(events);
    if (!order || events.length < order.count || order.rows.some((row, i) => events[row.id] !== row.event || (i > 0 && before(order!.rows[i - 1]!, row) > 0))) {
      order = { rows: [], count: 0 };
      orders.set(events, order);
    }
    if (events.length > order.count) {
      const added = events.slice(order.count).map((event, i) => ({ event, id: order!.count + i })).sort(before);
      const merged: { event: StubEvent; id: number }[] = [];
      let i = 0;
      let j = 0;
      while (i < order.rows.length || j < added.length) {
        if (j >= added.length || (i < order.rows.length && before(order.rows[i]!, added[j]!) <= 0)) merged.push(order.rows[i++]!);
        else merged.push(added[j++]!);
      }
      order.rows = merged;
      order.count = events.length;
    }
    return order.rows;
  };
  /** The first row whose `t` is at or after `since`, as text. */
  const firstFrom = (rows: { event: StubEvent }[], since: string) => {
    let low = 0;
    let high = rows.length;
    while (low < high) {
      const mid = (low + high) >> 1;
      if (rows[mid]!.event.t < since) low = mid + 1;
      else high = mid;
    }
    return low;
  };
  const facts = (board: string): BoardFacts => {
    let found = held.get(board);
    if (!found) {
      found = emptyFacts();
      held.set(board, found);
    }
    return found;
  };

  // Every answer the board writes goes through `json`, apps/api/src/routes/http.ts:47-55:
  // pretty-printed, as application/json, with the cc-protocol header. Cloudflare, in front
  // of the board, adds a Date header to every answer, on the stub's clock here.
  const reply = async (answer: Queued): Promise<Response> => {
    if (answer.delayMs) await Bun.sleep(answer.delayMs);
    const headers: Record<string, string> = { date: new Date(now()).toUTCString(), ...(answer.headers ?? {}) };
    if (!answer.noProtocolHeader) headers["cc-protocol"] = "1";
    if (answer.text !== undefined) {
      headers["content-type"] ??= "text/html";
      return new Response(answer.text, { status: answer.status ?? 200, headers });
    }
    headers["content-type"] ??= "application/json; charset=utf-8";
    return new Response(answer.body === undefined ? null : JSON.stringify(answer.body, null, 2), {
      status: answer.status ?? 200,
      headers,
    });
  };

  /** The answer of one board's routes, once the key has been checked. */
  const answerFor = (board: string, rest: string[], query: URLSearchParams): Queued => {
    const facts = held.get(board) ?? emptyFacts();
    const [first, second, third] = rest;
    // GET mode: routes/board-config.ts:349-351 and repo-mode.ts:21-30, what a person chose,
    // else governance for a board with zones and memory for one without (CC-34).
    if (first === "mode" && rest.length === 1) {
      const chosen = facts.config.mode;
      return { body: chosen ? { mode: chosen, chosen: true } : { mode: facts.zones.length ? "governance" : "memory", chosen: false } };
    }
    // GET failure-policy: routes/board-config.ts:406-415, open unless a person chose another.
    if (first === "failure-policy" && rest.length === 1) {
      const stored = facts.config.failure_policy;
      return { body: { policy: stored === "closed" || stored === "reads" || stored === "journal" || stored === "open" ? stored : "open" } };
    }
    // GET pr-policy: routes/board-config.ts:445-466.
    if (first === "pr-policy" && rest.length === 1) {
      return {
        body: {
          pr_open: facts.config.pr_policy === "on",
          github_repo: facts.config.pr_repo || null,
          credential: facts.config.pr_credential ?? "CC_GITHUB_TOKEN",
          never: ["pr.merge", "pr.automerge", "trunk-push"],
        },
      };
    }
    // GET proof-config: routes/board-config.ts:390-391 and proofs.ts:38-49, empty when unset.
    if (first === "proof-config" && rest.length === 1) {
      return { body: facts.config.proof_config ?? { urls: [], notes: "", ci_required: [] } };
    }
    // GET zone-owners: routes/board-reads.ts:261-279 and zone-owners.ts:120-150, each zone's
    // owner against the members: unowned when blank or cycle init's TODO@ placeholder, and
    // every row unknown, with the reason, when the members cannot be established.
    if (first === "zone-owners" && rest.length === 1) return { body: zoneOwners(facts) };
    // GET tasks: routes/tasks.ts:251, `json({ tasks: await store.listTasks(scope) })`, in the
    // order D1 reads them, ORDER BY created_at (d1.ts:492).
    if (first === "tasks" && rest.length === 1) {
      const ordered = [...facts.tasks].sort((a, b) => (a.created_at < b.created_at ? -1 : a.created_at > b.created_at ? 1 : 0));
      return { body: { tasks: ordered } };
    }
    // GET tasks/<id>: routes/tasks.ts:305-316, the task, or `bad('no such task', 404)`, and
    // its plan_context, only for a task in a plan.
    if (first === "tasks" && second && rest.length === 2) {
      const task = facts.tasks.find((candidate) => candidate.id === second);
      const plan_context = task?.plan_id ? facts.planContexts.get(second) : undefined;
      return task ? { body: { task, ...(plan_context ? { plan_context } : {}) } } : { status: 404, body: { error: "no such task" } };
    }
    // GET task-facts: routes/board-reads.ts:354-357, every pull request (ORDER BY task_id,
    // number) and every record of the board.
    if (first === "task-facts" && rest.length === 1) {
      const prs = [...facts.prs].sort((a, b) => (a.task_id < b.task_id ? -1 : a.task_id > b.task_id ? 1 : a.number - b.number));
      return { body: { prs, meta: facts.metas } };
    }
    // GET related: routes/board-reads.ts:172-187, `q` or `paths` required, `limit` from 1 to
    // 10, 5 when left out; search off answers none.
    if (first === "related" && rest.length === 1) {
      const q = (query.get("q") ?? "").trim().slice(0, 2000);
      const paths = (query.get("paths") ?? "").split(",").map((path) => path.trim()).filter(Boolean).slice(0, 10);
      if (!q && !paths.length) return { status: 400, body: { error: '"q" (the request, in a sentence) or "paths" (comma-separated) is required' } };
      const limit = Math.min(Math.max(Number(query.get("limit") ?? 5) || 5, 1), 10);
      // CC-73: asked for no task, as ⌘K's search asks, what it finds is by the words.
      const found = facts.related.get(query.get("task") ?? q);
      return { body: found ? { related: found.slice(0, limit), meaning: "on" } : { related: [], meaning: "off" } };
    }
    // GET events: routes/board-reads.ts:48-93. `since` is inclusive and compared as text,
    // as D1 compares the column (d1.ts:807-812); rows in `t` order, ties in the order they
    // were written (d1.ts:835); a page of at most 1000, and `next_since`, the last row's `t`,
    // when there is more.
    if (first === "events" && rest.length === 1) {
      const since = query.get("since");
      const zone = query.get("zone");
      if (since !== null && Number.isNaN(Date.parse(since))) {
        return {
          status: 400,
          body: { error: '"since" must be an ISO-8601 timestamp, as events carry in `t` — e.g. 2026-08-21T10:00:00.000Z' },
        };
      }
      if (zone !== null && zone.trim() === "") {
        return { status: 400, body: { error: '"zone" must name a zone — drop the parameter to read every zone' } };
      }
      const asked = query.get("limit");
      const limit = asked === null ? EVENTS_PAGE : Number(asked);
      if (!Number.isInteger(limit) || limit < 1) {
        return {
          status: 400,
          body: { error: `"limit" must be a whole number from 1 to ${EVENTS_PAGE} — or leave it out for ${EVENTS_PAGE}` },
        };
      }
      const page = Math.min(limit, EVENTS_PAGE);
      const ordered = inOrder(facts.events);
      const rows: StubEvent[] = [];
      for (let i = since === null ? 0 : firstFrom(ordered, since); i < ordered.length && rows.length <= page; i++) {
        const event = ordered[i]!.event;
        if (zone === null || event.zone === zone) rows.push(event);
      }
      const more = rows.length > page;
      const events = more ? rows.slice(0, page) : rows;
      return { body: { events, ...(more ? { next_since: String(events[events.length - 1]?.t ?? "") } : {}) } };
    }
    // GET tasks/<id>/grant: routes/tasks.ts:491, the grant, or a 404 whose body is
    // {grant: null}, whether or not the task exists.
    if (first === "tasks" && second && third === "grant" && rest.length === 3) {
      const grant = facts.grants.get(second);
      return grant ? { body: { grant } } : { status: 404, body: { grant: null } };
    }
    // GET tasks/<id>/dossier: routes/tasks.ts:622-639, a 404 for a task the board has not,
    // else each kind's latest note, the checks, the pull requests, its meta and its proof;
    // and, from a board that builds one, the review packet beside them (packet.ts, CC-51).
    if (first === "tasks" && second && third === "dossier" && rest.length === 3) {
      if (!facts.tasks.some((task) => task.id === second)) return { status: 404, body: { error: "no such task" } };
      const latest = (kind: StubNote["kind"]) => facts.notes.filter((note) => note.task_id === second && note.kind === kind).pop() ?? null;
      return {
        body: {
          hand_in: latest("hand_in"),
          reply: latest("reply"),
          checks: facts.checks.filter((check) => check.task_id === second),
          prs: facts.prs.filter((pr) => pr.task_id === second),
          meta: facts.metas.find((meta) => meta.task_id === second) ?? null,
          proof: facts.proofs.get(second) ?? null,
          ...facts.packets.get(second),
        },
      };
    }
    // CC-73: GET tasks/<id>/overlaps: routes/tasks.ts:598-606, of a task that exists.
    if (first === "tasks" && second && third === "overlaps" && rest.length === 3) {
      const task = facts.tasks.find((candidate) => candidate.id === second);
      if (!task) return { status: 404, body: { error: "no such task" } };
      return { body: { overlaps: overlapsOf(facts, task.id, task.expected_files ?? []) } };
    }
    // GET tasks/<id>/files: routes/tasks.ts:609-615, whether or not the task exists.
    if (first === "tasks" && second && third === "files" && rest.length === 3) {
      return { body: { files: facts.files.filter((file) => file.task_id === second) } };
    }
    // GET tasks/<id>/events with paging asked for: routes/tasks.ts:583-593 and
    // audit-page.ts:111-152, newest first, 25 unless `limit` says up to 100, from the
    // cursor's time on, less the events at that time it already handed out, and `next`, a
    // cursor, while there is more; whether or not the task exists. As the memory store
    // (store.ts:1463-1476), ties in `t` in the order the rows were written.
    if (first === "tasks" && second && third === "events" && rest.length === 3 && query.has("limit")) {
      if ((query.get("order") ?? "newest") !== "newest") return { status: 400, body: { error: "the stub pages newest first only" } };
      const limit = Math.min(Math.max(Math.floor(Number(query.get("limit")) || 25), 1), TASK_EVENTS_PAGE);
      let cursor: { t: string; skip: number } | null = null;
      const raw = query.get("cursor");
      if (raw) {
        try {
          const [t, skip] = JSON.parse(atob(raw)) as unknown[];
          if (typeof t !== "string" || !Number.isInteger(skip) || (skip as number) < 0) throw new Error("shape");
          cursor = { t, skip: skip as number };
        } catch {
          return { status: 400, body: { error: '"cursor" is not one this board issued' } };
        }
      }
      let rows = inOrder(facts.events)
        .filter((row) => row.event.task_id === second)
        .reverse()
        .map((row) => row.event);
      if (cursor) {
        const c = cursor;
        rows = rows.filter((event) => event.t <= c.t);
        let drop = 0;
        while (drop < c.skip && drop < rows.length && rows[drop]!.t === c.t) drop++;
        rows = rows.slice(drop);
      }
      const events = rows.slice(0, limit);
      let next: string | null = null;
      if (rows.length > limit && events.length > 0) {
        // audit-page.ts:145-152, nextEventsCursor.
        const t = events[events.length - 1]!.t;
        let run = 0;
        for (let i = events.length - 1; i >= 0 && events[i]!.t === t; i--) run++;
        const carried = run === events.length && cursor && cursor.t === t ? cursor.skip : 0;
        next = btoa(JSON.stringify([t, run + carried])).replace(/=+$/, "");
      }
      return { body: { events, next, limit } };
    }
    // GET tasks/<id>/mentions: routes/tasks.ts:830-834, whether or not the task exists (CC-42).
    if (first === "tasks" && second && third === "mentions" && rest.length === 3) {
      return { body: { mentions: openMentions(facts.events, second) } };
    }
    // GET tasks/<id>/audit: routes/tasks.ts:764-770, every record the task's close wrote,
    // oldest first, whether or not the task exists (CC-33).
    if (first === "tasks" && second && third === "audit" && rest.length === 3) {
      return { body: { audits: facts.audits.filter((audit) => audit.task_id === second) } };
    }
    // GET audit: routes/board-reads.ts:317-331 and audit-page.ts, one page of the tasks with
    // history, the board's totals and how many match (CC-33).
    if (first === "audit" && rest.length === 1) return auditAnswer(facts, query);
    // GET files/recent: routes/board-reads.ts:333-352 and store.ts:1487-1500 (CC-33).
    if (first === "files" && second === "recent" && rest.length === 2) return recentFilesAnswer(facts, query);
    // GET files?path=: routes/board-reads.ts:96-130 and store.ts:1304-1310 (CC-33).
    if (first === "files" && rest.length === 1) return fileAnswer(facts, query);
    // GET access-requests?state=pending: routes/access.ts:16-19, every request in that state.
    if (first === "access-requests" && rest.length === 1) {
      const state = query.get("state");
      return { body: { requests: state ? facts.requests.filter((r) => r.state === state) : facts.requests } };
    }
    // GET zones: routes/board-config.ts:296.
    if (first === "zones" && rest.length === 1) return { body: { zones: facts.zones } };
    // GET setup: routes/board-reads.ts:215-231, the three files cc_setup hands an agent,
    // rendered from the zone map the board holds; none while it holds no zone (CC-82).
    if (first === "setup" && rest.length === 1) {
      const [tenant, repo] = board.split("/");
      return { body: setupAnswer(facts.zones, { api_url: `http://127.0.0.1:${server.port}`, tenant: tenant ?? "", repo: repo ?? "" }) };
    }
    // GET plans: routes/plans.ts:310, each plan's summary from plan-read.ts:35-41.
    if (first === "plans" && rest.length === 1) return { body: { plans: facts.plans } };
    // GET plans/<id>: routes/plans.ts:316-324, the computed view and its revisions, or
    // plans.ts:42, a 404 for a plan the board has not.
    if (first === "plans" && second && rest.length === 2) {
      const plan = facts.planViews.get(second);
      return plan
        ? { body: { plan, revisions: facts.planRevisions.get(second) ?? [] } }
        : { status: 404, body: { error: `no plan ${second} on this board` } };
    }
    // GET github: routes/board-reads.ts:286-289, github-board.ts, `describeBoardGithub`.
    if (first === "github" && rest.length === 1) return { body: facts.github };
    // GET github/items: routes/board-reads.ts:293-302, one page of one status (or all),
    // newest first, keyset-paged, with every status's count; github-items.ts:126-131,
    // a limit of 1 to 100, 50 when left out.
    if (first === "github" && second === "items" && rest.length === 2) {
      const status = query.get("status");
      if (status !== null && !(GITHUB_STATUSES as readonly string[]).includes(status)) return { status: 400, body: { error: `unknown status ${status}` } };
      const n = Number(query.get("limit") ?? 50);
      const limit = Math.min(Math.max(Number.isFinite(n) ? Math.floor(n) : 50, 1), 100);
      const rows = facts.githubItems.filter((item) => status === null || item.status === status);
      const items = rows.slice(0, limit);
      const last = items[items.length - 1];
      const next = rows.length > limit && last ? btoa(JSON.stringify({ at: last.at, task_id: last.task_id, status: last.status })) : null;
      const counts = Object.fromEntries(GITHUB_STATUSES.map((s) => [s, Math.min(facts.githubItems.filter((item) => item.status === s).length, 1000)]));
      return { body: { items, next, counts, limit } };
    }
    // GET proofs: routes/board-reads.ts:308-314, proofs.ts, `listProofs`: a limit of 1 to 50, 20 when left out.
    if (first === "proofs" && rest.length === 1) {
      const n = Number(query.get("limit") ?? 20);
      const limit = Math.min(Math.max(Number.isFinite(n) ? Math.floor(n) : 20, 1), 50);
      const items = facts.proofQueue.slice(0, limit);
      const next = facts.proofQueue.length > limit ? items[items.length - 1]?.id ?? null : null;
      return { body: { items, next, config: { urls: [], notes: "", ci_required: [] }, limit } };
    }
    // GET export: routes/board-reads.ts:138-165, Markdown with the protocol header.
    if (first === "export" && rest.length === 1 && facts.exportText !== null) {
      return {
        text: facts.exportText,
        headers: {
          "content-type": "text/markdown; charset=utf-8",
          "content-disposition": `attachment; filename="${board.split("/")[1]}-board.md"`,
        },
      };
    }
    // Any other path: routes.ts:629, `bad('not found', 404)`.
    return { status: 404, body: { error: "not found" } };
  };

  /** Pairing's three routes: apps/api/src/routes/identity.ts:204-248, after routes.ts's door. */
  const pairingAnswer = async (request: Request, url: URL, key: string | null, text: string | undefined): Promise<Queued> => {
    // routes.ts:174-182: a client that says it speaks an older protocol.
    const claimed = request.headers.get("cc-protocol");
    if (claimed && Number(claimed) < 1) {
      return {
        status: 426,
        body: { error: `this client speaks cc-protocol ${claimed} and the board requires 1 or newer — upgrade the CLI` },
      };
    }
    const seg = url.pathname.split("/").slice(2);
    const at = now();
    const rate = { "cc-rate": "ok" };
    // routes.ts:122-132 and 383-401: POST and DELETE /v1/pair are the door, ten a minute.
    if (seg.length === 1 && (request.method === "POST" || request.method === "DELETE")) {
      while (door.length > 0 && at - (door[0] ?? 0) >= 60_000) door.shift();
      if (door.length >= DOOR_PER_MINUTE) {
        return {
          status: 429,
          body: { ok: false, failures: [{ field: "rate", message: "Too many attempts from here. Wait a minute and try again." }] },
          headers: { "cc-rate": "limited" },
        };
      }
      door.push(at);
    }
    // identity.ts:204-211 and pairing.ts:65-91: a code, a poll token, and 10 minutes.
    if (seg.length === 1 && request.method === "POST") {
      let body: Record<string, unknown> = {};
      const raw = text ?? "";
      if (raw.trim()) {
        try {
          body = JSON.parse(raw) as Record<string, unknown>;
        } catch {
          // routes.ts:358: `bad('body must be JSON')`.
          return { status: 400, body: { error: "body must be JSON" }, headers: rate };
        }
      }
      let code = "";
      do {
        const letters = Array.from({ length: 8 }, () => CODE_ALPHABET[Math.floor(Math.random() * CODE_ALPHABET.length)]);
        code = `${letters.slice(0, 4).join("")}-${letters.slice(4).join("")}`;
      } while (pairings.some((pairing) => pairing.code === code));
      const pairing: StubPairing = {
        code,
        pollToken: `pair_${hex32()}`,
        label: typeof body.label === "string" ? body.label.slice(0, 80) : null,
        expiresAt: at + PAIRING_TTL_MS,
        approved: null,
        collected: false,
        dropCollect: false,
      };
      pairings.push(pairing);
      return {
        status: 201,
        body: { code, poll_token: pairing.pollToken, expires_at: new Date(pairing.expiresAt).toISOString() },
        headers: rate,
      };
    }
    // identity.ts:230-238: a machine revoking itself, with its key as the bearer token.
    if (seg.length === 1 && request.method === "DELETE") {
      const board = key === null ? null : holder(key);
      if (key === null || board === null) {
        return { status: 401, body: { error: "That is not a machine key this board is holding open." }, headers: rate };
      }
      revoked.add(key);
      const machine = machines.find((m) => m.key === key);
      if (machine) machine.revoked = true;
      const [tenant, repo] = board.split("/");
      return { body: { ok: true, tenant, repo, label: machine?.label ?? "a machine" }, headers: rate };
    }
    // identity.ts:240-248 and pairing.ts:153-186: the poll, on the collect bucket.
    if (seg.length === 2 && request.method === "GET") {
      const pairing = pairings.find((candidate) => candidate.pollToken === seg[1]);
      const fail = (message: string): Queued => ({
        status: 410,
        body: { ok: false, failures: [{ field: "poll", message }] },
        headers: rate,
      });
      if (!pairing) return fail("That pairing does not exist.");
      if (pairing.collected) return fail("That pairing was already collected.");
      if (pairing.expiresAt <= at) return fail("That pairing expired — codes last 10 minutes. Run it again.");
      if (!pairing.approved) return { body: { ok: true, pending: true }, headers: rate };
      const machine: StubMachine = {
        key: `ccm_${hex32()}`,
        tenant: pairing.approved.tenant,
        repo: pairing.approved.repo,
        label: pairing.label ?? "a machine",
        revoked: false,
        ...(pairing.approvedBy === undefined ? {} : { paired_by: pairing.approvedBy }),
        paired_at: new Date(at).toISOString(),
      };
      machines.push(machine);
      pairing.collected = true;
      if (pairing.dropCollect) return { status: 502, text: "<!doctype html><title>502 Bad Gateway</title>", noProtocolHeader: true };
      return {
        body: { ok: true, pending: false, token: machine.key, tenant: machine.tenant, repo: machine.repo },
        headers: rate,
      };
    }
    // identity.ts:250: anything else under /v1/pair needs a person.
    return { status: 401, body: { error: "Sign in first." }, headers: rate };
  };

  /** Signing in: routes/identity.ts:132-193 and :296-339, after routes.ts's door for the first two. */
  const authAnswer = (request: Request, url: URL, token: string | null, text: string | undefined): Queued => {
    const seg = url.pathname.split("/").slice(2);
    const at = now();
    let body: Record<string, unknown> = {};
    if (request.method !== "GET" && (text ?? "").trim() !== "") {
      try {
        const parsed: unknown = JSON.parse(text ?? "");
        body = typeof parsed === "object" && parsed !== null ? (parsed as Record<string, unknown>) : {};
      } catch {
        return { status: 400, body: { error: "body must be JSON" } };
      }
    }
    const failure = (status: number, field: string, message: string): Queued => ({
      status,
      body: { ok: false, failures: [{ field, message }] },
    });
    if (seg.length === 2 && (seg[1] === "request-code" || seg[1] === "verify") && request.method === "POST") {
      while (door.length > 0 && at - (door[0] ?? 0) >= 60_000) door.shift();
      if (door.length >= DOOR_PER_MINUTE) {
        return { ...failure(429, "rate", "Too many attempts from here. Wait a minute and try again."), headers: { "cc-rate": "limited" } };
      }
      door.push(at);
      const email = String(body.email ?? "").trim().toLowerCase();
      if (seg[1] === "request-code") {
        // auth.ts:97-205: an address, five codes an hour, then a code, the same answer for anybody.
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return failure(400, "email", "That does not look like an address mail could reach.");
        if (codes.filter((code) => code.email === email && at - code.createdAt < 3_600_000).length >= SIGN_IN_CODES_PER_HOUR) {
          return failure(
            429,
            "email",
            `That address has asked for ${SIGN_IN_CODES_PER_HOUR} codes in the last hour, which is the limit. Try again in a while, or use a code you already have — they last 10 minutes.`,
          );
        }
        const code = String(Math.floor(Math.random() * 1_000_000)).padStart(6, "0");
        codes.push({ email, code, expiresAt: at + SIGN_IN_CODE_TTL_MS, attempts: 0, consumed: false, createdAt: at });
        return { status: 202, body: { ok: true, sent: true, from: "sign-in@commitcycle.com" } };
      }
      // auth.ts:272-335: the newest live code, an attempt spent before the comparison, used once.
      const latest = [...codes].reverse().find((code) => code.email === email && !code.consumed && code.expiresAt > at);
      if (!latest || latest.attempts >= SIGN_IN_CODE_ATTEMPTS) return failure(401, "code", CODE_REFUSED);
      latest.attempts++;
      if (latest.code !== String(body.code ?? "").trim()) return failure(401, "code", CODE_REFUSED);
      latest.consumed = true;
      let user = userOf(email);
      const signedUp = !user;
      if (!user) {
        user = { email, orgs: {} };
        users.push(user);
      }
      const bytes = crypto.getRandomValues(new Uint8Array(32));
      const token = btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
      sessions.push({
        token,
        email,
        label: typeof body.label === "string" ? body.label : "console",
        created_at: new Date(at).toISOString(),
        expires_at: new Date(at + SESSION_MS).toISOString(),
        last_seen_at: null,
      });
      const organizations = Object.entries(user.orgs).map(([id, role]) => ({
        id,
        name: id,
        created_at: AT,
        created_by: "U-1",
        role,
      }));
      return {
        body: { ok: true, token, user: { id: `U-${sha256(email).slice(0, 8)}`, email, created_at: AT }, signed_up: signedUp, organizations },
        headers: { "set-cookie": `cc_session=${token}; Path=/; HttpOnly; SameSite=Lax` },
      };
    }
    if (seg.length === 2 && seg[1] === "logout" && request.method === "POST") {
      const held = sessions.findIndex((session) => session.token === token);
      if (held !== -1) sessions.splice(held, 1);
      return { body: { ok: true }, headers: { "set-cookie": "cc_session=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0" } };
    }
    const session = sessionOf(token);
    // identity.ts:250: everything below is someone's.
    if (!session) return { status: 401, body: { error: "Sign in first." } };
    session.last_seen_at = new Date(at).toISOString();
    const mine = sessions.filter((other) => other.email === session.email);
    if (seg.length === 2 && seg[1] === "sessions" && request.method === "GET") {
      return {
        body: {
          sessions: mine.map((other) => ({
            id: sha256(other.token).slice(0, 12),
            label: other.label,
            created_at: other.created_at,
            expires_at: other.expires_at,
            last_seen_at: other.last_seen_at,
            current: other.token === session.token,
          })),
        },
      };
    }
    if (seg.length === 3 && seg[1] === "sessions" && request.method === "DELETE") {
      const target = mine.find((other) => sha256(other.token).startsWith(seg[2] ?? "-"));
      if (!target) return { status: 404, body: { error: "No such session." } };
      if (target.token === session.token) {
        return failure(422, "session", "That is the session you are using now. Sign out to end it.");
      }
      sessions.splice(sessions.indexOf(target), 1);
      return { body: { ok: true } };
    }
    return { status: 404, body: { error: "not found" } };
  };

  const handle = async (request: Request): Promise<Response> => {
    const url = new URL(request.url);
    const authorization = request.headers.get("authorization") ?? "";
    // The board takes the scheme in any case (auth.ts:398).
    const key = /^bearer\s+/i.test(authorization) ? authorization.replace(/^bearer\s+/i, "") : null;
    // A write's body, read once here: the pairing routes and the resolve read it from this.
    const body = request.method === "GET" || request.method === "HEAD" ? undefined : await request.text();
    const recorded: Recorded = {
      method: request.method,
      path: url.pathname + url.search,
      authorized: key !== null,
      protocol: request.headers.get("cc-protocol"),
    };
    if (body !== undefined && body !== "" && /^\/v1\/[^/]+\/[^/]+\/./.test(url.pathname) && !url.pathname.startsWith("/v1/pair/")) {
      recorded.body = body;
    }
    // CC-41: the bodies of the identity writes, which carry no key.
    if (body !== undefined && body !== "" && isAdminPath(url.pathname)) recorded.body = body;
    // CC-75: and of a project or a repository made.
    if (body !== undefined && body !== "" && isAccountPath(url.pathname)) recorded.body = body;
    requests.push(recorded);
    const queued = queue.findIndex(
      (entry) =>
        (url.pathname + url.search).startsWith(entry.path) &&
        (entry.key === undefined || entry.key === key) &&
        (entry.method === undefined || entry.method === request.method),
    );
    if (queued !== -1) {
      const [entry] = queue.splice(queued, 1);
      return reply(entry!.answer);
    }
    if (url.pathname === "/health") {
      return reply({
        body: {
          ok: true,
          protocol: 1,
          min_protocol: 1,
          latest: "0.1.26",
          started_at: "2026-12-11T18:22:23.198Z",
          ref: "main",
          commit: "21aeb122c7224b3545788a2e8585c7ab7e598898",
        },
      });
    }
    // CC-75: who a session is, and the projects and repositories it makes.
    const made = accountAnswer(account(), request.method, url, key, body);
    if (made) return reply(made);
    // CC-41: the identity routes a person's session writes to, before pairing's own.
    const identity = identityAnswer(admin(), request.method, url, key, body);
    if (identity) return reply(identity);
    if (url.pathname === "/v1/pair" || url.pathname.startsWith("/v1/pair/")) {
      return reply(await pairingAnswer(request, url, key, body));
    }
    if (url.pathname.startsWith("/v1/auth/")) return reply(authAnswer(request, url, key, body));
    const match = /^\/v1\/([^/]+)\/([^/]+)\/(.+)$/.exec(url.pathname);
    if (!match) return reply({ text: "<!doctype html><title>CC</title>", noProtocolHeader: true });
    const board = `${match[1]}/${match[2]}`;
    const instead = options.before ? await options.before(request) : undefined;
    if (instead) return reply(instead);
    // CC-41: a person's session, a member of every board here, reads it and writes its settings.
    const owner = people.find((candidate) => candidate.session === key);
    if (owner) {
      const rest = (match[3] ?? "").split("/");
      // CC-42: the plan is a person's to read.
      if (request.method === "GET" && rest.length === 1 && rest[0] === "entitlement") return reply(entitlementAnswer(facts(board).plan, true));
      if (request.method === "GET") return reply(answerFor(board, rest, url.searchParams));
      return reply(settingsAnswer(admin(), board, request.method, rest, owner, body) ?? { status: 405, body: { error: "method not allowed" } });
    }
    // routes/identity.ts:50 without a key, :97 with one the board does not know, and :81
    // with the key of another board.
    if (key === null) return reply({ status: 401, body: { error: "Sign in first — this board is not public." } });
    // A person's session (CC-37), checked after a machine's key as identity.ts:45-111 checks it:
    // its person must belong to the board's organization.
    const person = holder(key) === null ? sessionOf(key) : null;
    const known = Object.hasOwn(boards, board) || machines.some((m) => `${m.tenant}/${m.repo}` === board && !m.revoked);
    const opens = person ? (userOf(person.email)?.orgs[match[1] ?? ""] && known ? board : null) : holder(key);
    if (opens === null && !person) {
      return reply({ status: 401, body: { error: "That session is not valid any more. Sign in again." } });
    }
    if (opens !== board) return reply({ status: 404, body: { error: "No such board." } });
    if (request.method !== "GET") {
      const rest = (match[3] ?? "").split("/");
      // The writes the core sends. The board answers other writes on these paths; the core sends none.
      if (request.method === "POST" && rest.length === 3 && rest[0] === "access-requests" && rest[2] === "resolve") {
        return reply(resolve(board, rest[1] ?? "", body, person ? userOf(person.email) : undefined));
      }
      // CC-40: the moves of a task, which leave CC-38's move to Todo to it; CC-74: in the name of
      // the person whose session it carried, who may cancel what a machine's key may not.
      const moved = request.method === "POST" ? stubMove(held.get(board) ?? emptyFacts(), rest, body, now(), person ? person.email : null) : null;
      if (moved) return reply(moved);
      // And a reviewer's two, in the name of the person whose session it carried.
      const reviewed = stubReview(held.get(board) ?? emptyFacts(), request.method, rest, body, person ? person.email : null, now());
      if (reviewed) return reply(reviewed);
      // CC-38: a task's writes before the gate, and asking for access; CC-74: the ask amended as a person.
      const taskWrite = taskWriteAnswer(board, request.method, rest, body, person ? person.email : null);
      if (taskWrite) return reply(taskWrite);
      // CC-39: the writes of plans (stub-plans.ts), recorded in the name of whoever paired the key,
      // or of the person whose session it carries, who may take a person's steps (CC-37).
      const actor = person ? person.email : (facts(board).pairer ?? "a machine");
      const planned = planWrite(facts(board), request.method, rest, body, new Date(now()).toISOString(), actor, person !== null);
      if (planned) return reply(planned);
      // CC-41: a settings PUT with a machine's key, which the board refuses in its own words.
      const settings = settingsAnswer(admin(), board, request.method, rest, null, body);
      if (settings) return reply(settings);
      return reply({ status: 405, body: { error: "method not allowed" } });
    }
    // CC-42: the plan is a person's to read; a machine's key gets the board's 403 on purpose.
    if (match[3] === "entitlement") return reply(entitlementAnswer(facts(board).plan, person !== null));
    return reply(answerFor(board, (match[3] ?? "").split("/"), url.searchParams));
  };

  /**
   * POST access-requests/<id>/resolve from a paired machine, on a board with accounts:
   * routes/access.ts:53-171, with resolveAccess (escalation.ts:197-284) for a decision the
   * route lets through. It does not widen a grant or amend a declaration: the core reads
   * neither from its answer.
   */
  const resolve = (board: string, id: string, text: string | undefined, person?: StubUser): Queued => {
    let body: Record<string, unknown> = {};
    // routes.ts:346-361: an empty body is empty, a malformed one refused.
    if (text !== undefined && text.trim() !== "") {
      try {
        const parsed: unknown = JSON.parse(text);
        body = typeof parsed === "object" && parsed !== null ? (parsed as Record<string, unknown>) : {};
      } catch {
        return { status: 400, body: { error: "body must be JSON" } };
      }
    }
    const facts = held.get(board) ?? emptyFacts();
    const fail = (status: number, field: string, message: string): Queued => ({
      status,
      body: { ok: false, failures: [{ field, message }] },
    });
    const state = body.state === "approved" || body.state === "denied" ? body.state : null;
    if (!state) {
      return fail(
        422,
        "state",
        '"state" must be exactly "approved" or "denied". An answer the board cannot read ' +
          "is not a yes: it used to be, and a mistyped denial widened the live grant and " +
          "amended the declaration. Send the decision again.",
      );
    }
    // A person decides as themself, on any board (access.ts:85-87); a paired machine as its pairer, alone on the board.
    if (!person && facts.members !== 1) return fail(403, "caller", notSolo(facts.members));
    if (!person && facts.pairer === null) {
      return fail(
        403,
        "caller",
        "Nobody this board knows paired this machine, so there is nobody to record as deciding. Pair it again, or answer in the console.",
      );
    }
    const decidedBy = person ? person.email : (facts.pairer as string);
    const asked = facts.requests.find((request) => request.id === id);
    const owner = asked ? facts.zones.find((zone) => zone.zone_id === asked.zone_id)?.owner : undefined;
    const placeholder = typeof owner === "string" && owner.trim().toLowerCase().startsWith("todo@");
    if (owner && !placeholder && owner.toLowerCase() !== decidedBy.toLowerCase()) {
      return fail(
        403,
        "decided_by",
        `${asked!.zone_id} is owned by ${owner}, and this answer would come from ${decidedBy}. ` +
          "An approval attributed to somebody who did not give it is worth less than no approval.",
      );
    }
    // A placeholder owner answers to an owner of the organization (access.ts:139-157): Solo's one person is that owner.
    const tenant = board.split("/")[0] ?? "";
    if (placeholder && person && person.orgs[tenant] !== "owner") {
      return fail(
        403,
        "decided_by",
        `${asked!.zone_id} has no owner yet (${owner} is cycle init's placeholder), so an owner of ` +
          `this organization answers its requests, and ${decidedBy} is not one. Ask an owner to decide it, ` +
          "or name the zone's owner in .zones/zones.yml and sync.",
      );
    }
    const ttl = typeof body.ttl_hours === "number" ? body.ttl_hours : null;
    if (!asked) return fail(422, "id", `No access request ${id}.`);
    if (asked.state !== "pending") {
      return fail(422, "state", `${asked.id} was already ${asked.state} by ${asked.decided_by ?? "someone"}.`);
    }
    if (ttl !== null && !(Number.isFinite(ttl) && ttl > 0 && ttl <= 168)) {
      return fail(
        422,
        "ttl_hours",
        '"ttl_hours" must be a positive number of hours, at most 168, or null for ' +
          '"until the task closes". An absurd value overflowed the expiry date and threw — after the ' +
          "request had already been marked approved, so the board recorded an approval the caller only saw as an error.",
      );
    }
    const at = new Date(now()).toISOString();
    asked.state = state;
    asked.decided_by = decidedBy;
    asked.decided_at = at;
    asked.ttl_hours = ttl;
    const zone = facts.zones.find((candidate) => candidate.zone_id === asked.zone_id);
    const channel = typeof body.channel === "string" ? body.channel : undefined;
    facts.events.push(
      stubEvent({
        task_id: asked.task_id,
        t: at,
        type: state === "approved" ? "access_approved" : "access_denied",
        actor: decidedBy,
        reason: [
          `${asked.mode} on ${zone?.name ?? asked.zone_id}`,
          state,
          ttl ? `for ${ttl}h` : null,
          channel && channel !== "console" ? `via ${channel}` : null,
        ]
          .filter(Boolean)
          .join(" — "),
      }),
    );
    return { body: { ok: true, request: { ...asked }, grant: null } };
  };

  // --- CC-38: a task's writes before the gate, and asking for access ----------------------

  /**
   * The writes CC-38 sends, as the board answers them from a paired machine on a board with
   * accounts; null for any other. Who asks is the pairer, as `actorFor` gives it
   * (routes.ts:604-613), except POST tasks, which records the body's claim or "unknown"
   * (routes/tasks.ts:258).
   */
  const taskWriteAnswer = (board: string, method: string, rest: string[], text: string | undefined, person: string | null = null): Queued | null => {
    const known =
      (method === "POST" && rest.length === 1 && (rest[0] === "tasks" || rest[0] === "interview" || rest[0] === "access-requests")) ||
      (method === "POST" && rest.length === 5 && rest[0] === "plans" && rest[2] === "items" && rest[4] === "tasks") ||
      (method === "PUT" && rest.length === 2 && rest[0] === "tasks") ||
      (method === "POST" && rest.length === 3 && rest[0] === "tasks" && rest[2] === "transition");
    if (!known) return null;
    let body: Record<string, unknown> = {};
    // routes.ts:346-361: an empty body is empty, a malformed one refused.
    if (text !== undefined && text.trim() !== "") {
      try {
        const parsed: unknown = JSON.parse(text);
        body = typeof parsed === "object" && parsed !== null ? (parsed as Record<string, unknown>) : {};
      } catch {
        return { status: 400, body: { error: "body must be JSON" } };
      }
    }
    const facts = held.get(board) ?? emptyFacts();
    const at = new Date(now()).toISOString();
    const actor = facts.pairer ?? "machine:CC for Mac";
    const failures = (status: number, field: string, message: string): Queued => ({ status, body: { failures: [{ field, message }] } });
    // gate.ts:1112-1140, `intake`: the board's next number, in Triage, unscoped.
    const intake = (title: string, requestedBy: string): StubTask => {
      const next = Math.max(0, ...facts.tasks.map((task) => Number(/^CC-(\d+)$/.exec(task.id)?.[1] ?? 0))) + 1;
      const task = stubTask(board, {
        id: `CC-${next}`,
        title,
        state: "Triage",
        requested_by: requestedBy,
        created_at: at,
        updated_at: at,
      });
      facts.tasks.push(task);
      return task;
    };

    // POST tasks: routes/tasks.ts:255-299.
    if (rest[0] === "tasks" && rest.length === 1) {
      const title = typeof body.title === "string" ? body.title.trim() : "";
      if (!title) return { status: 400, body: { error: "a title is required — one line is enough" } };
      const task = intake(title, typeof body.requested_by === "string" ? body.requested_by : "unknown");
      // CC-73: and the open tasks that expect or touched the files it was filed with, as the board answers.
      const expected = Array.isArray(body.expected_files) ? body.expected_files.filter((path): path is string => typeof path === "string") : [];
      return { status: 201, body: { task: { ...task }, overlaps: overlapsOf(facts, task.id, expected) } };
    }

    // POST plans/<id>/items/<key>/tasks: routes/plans.ts:458-463 and fileOnPlan, plans.ts:190-222.
    if (rest[0] === "plans") {
      const plan = facts.planViews.get(rest[1] ?? "");
      if (!plan) return { status: 404, body: { error: `no plan ${rest[1]} on this board` } };
      if (plan.state !== "active") return { status: 409, body: { error: `${plan.id} is ${plan.state}; tasks are filed on an active plan` } };
      const phases = Array.isArray(plan.phases) ? (plan.phases as Record<string, unknown>[]) : [];
      const item = phases
        .flatMap((phase) => (Array.isArray(phase.items) ? (phase.items as Record<string, unknown>[]) : []))
        .find((candidate) => candidate.key === rest[3]);
      if (!item) return { status: 404, body: { error: `no item ${rest[3]} in ${plan.id}` } };
      const titled = typeof body.title === "string" ? body.title.trim().slice(0, 300) : "";
      const task = intake(titled || String(item.text ?? "").slice(0, 300), actor);
      task.plan_id = String(plan.id);
      task.plan_item = String(item.key);
      return { status: 201, body: { task: { ...task }, item: `${plan.id}#${item.key}` } };
    }

    // PUT tasks/<id>: routes/tasks.ts:318-373, with store.ts's criteriaRefusal, sanitizeTaskPatch
    // and gateBoundChanges, and gate.ts's unknownZoneMessage. CC-74: the expected files as
    // overlap.ts's normalizeExpectedFiles keeps them; and the ask, which only a person changes
    // after the gate (boundAskChanges, askMessage), on the record (askAmended).
    if (rest[0] === "tasks" && method === "PUT") {
      const criteria = body.acceptance_criteria;
      if ("acceptance_criteria" in body && !(Array.isArray(criteria) && criteria.every((entry) => typeof entry === "string"))) {
        return failures(422, "acceptance_criteria", '"acceptance_criteria" is a list of sentences — every entry a string.');
      }
      const patch: Record<string, unknown> = {};
      for (const field of ["title", "goal", "non_goals", "affected_zones", "acceptance_criteria", "quality_gate", "mode", "branch", "owner", "topics", "priority", "expected_files"]) {
        if (field in body) patch[field] = body[field];
      }
      if ("priority" in patch && !["urgent", "high", "medium", "low", "none"].includes(String(patch.priority))) delete patch.priority;
      if ("expected_files" in patch) {
        const files = expectedFiles(patch.expected_files);
        if (files === undefined) delete patch.expected_files;
        else patch.expected_files = files;
      }
      if (Array.isArray(patch.affected_zones)) {
        const ids = (patch.affected_zones as Record<string, unknown>[]).map((zone) => String(zone?.id ?? ""));
        const holds = facts.zones.map((zone) => zone.zone_id);
        const unknown = [...new Set(ids.filter((id) => id && !holds.includes(id)))];
        if (unknown.length) {
          return failures(
            422,
            "affected_zones",
            holds.length
              ? `This board has no zone called ${unknown.map((z) => `"${z}"`).join(", ")}. It holds: ${holds.join(", ")}. Declaring one that does not exist gives the gate nothing to open and the closing check nothing to compare against.`
              : `This board has no zone map yet, so "${unknown[0]}" cannot be declared. Run \`cycle sync\` from a machine that has the repository, or set it up through the connector, and the map arrives with it.`,
          );
        }
      }
      const task = facts.tasks.find((candidate) => candidate.id === rest[1]);
      if (!task) return { status: 404, body: { error: "no such task" } };
      if (task.state !== "Triage" && task.state !== "Todo") {
        const key = (zones: unknown) => JSON.stringify(zones);
        const frozen = ["affected_zones", "quality_gate", "mode"].filter((field) =>
          field in patch && (field === "affected_zones" ? key(patch[field]) !== key(task.affected_zones) : patch[field] !== (task as Record<string, unknown>)[field]),
        );
        if (frozen.length) {
          const these = frozen.length > 1;
          return failures(
            422,
            frozen[0] ?? "",
            `${frozen.join(", ")} ${these ? "are" : "is"} what the gate checked when ${task.id} started, and the close judges the work by ${these ? "them" : "it"} — so ${these ? "they do" : "it does"} not change while the task is ${task.state}. ` +
              `A zone the work needs now: \`cycle request-access ${task.id} --zone <id> --mode <read|write>\`, which amends the declaration once approved. ` +
              `Anything else goes back to Todo (\`cycle pause ${task.id} --reason "..."\` from In Progress), changes there, and starts again with \`cycle start ${task.id}\`, where the gate re-checks it.`,
          );
        }
      }
      // The ask is bound from the first start on: a pause back to Todo does not open it again.
      const started = task.state !== "Triage" && (task.state !== "Todo" || facts.events.some((event) => event.task_id === task.id && event.type === "gate_passed"));
      const ask = started ? ASK_FIELDS.filter((field) => field in patch && askValue(patch[field]) !== askValue((task as Record<string, unknown>)[field])) : [];
      if (ask.length && person === null) return failures(422, ask[0] ?? "", askMessage(task.id, ask));
      if (ask.length) facts.events.push(stubEvent({ task_id: task.id, t: at, type: "ask_amended", actor: person, reason: askAmended(task, ask) }));
      Object.assign(task, patch, { updated_at: at });
      // CC-73: the open tasks that expect or touched the files it expects, as the board answers.
      return { body: { task: { ...task }, overlaps: overlapsOf(facts, task.id, task.expected_files ?? []) } };
    }

    // POST tasks/<id>/transition: routes/tasks.ts:376-440 and gate.ts:526-542, Triage to Todo
    // the one move this stub makes.
    if (rest[0] === "tasks" && rest[2] === "transition") {
      const to = body.to;
      if (!to) return { status: 400, body: { error: '"to" is required' } };
      const task = facts.tasks.find((candidate) => candidate.id === rest[1]);
      if (!task) return { status: 422, body: { ok: false, failures: [{ field: "task", message: `No task ${rest[1]}.` }] } };
      const legal: Record<string, string[]> = {
        Triage: ["Todo", "Canceled"],
        Todo: ["In Progress", "Canceled"],
        "In Progress": ["In Review", "Todo"],
        "In Review": ["Done", "In Progress"],
      };
      const moves = legal[task.state] ?? [];
      if (moves.includes(String(to)) && to !== "Todo") return { status: 405, body: { error: "the stub moves a task to Todo only" } };
      if (!moves.includes(String(to))) {
        return {
          status: 422,
          body: {
            ok: false,
            failures: [
              {
                field: "state",
                message: moves.length
                  ? `A task in "${task.state}" can only move to ${moves.join(" or ")} — not ${String(to)}.`
                  : `"${task.state}" is final. Nothing moves out of it.`,
              },
            ],
          },
        };
      }
      const from = task.state;
      task.state = "Todo";
      task.updated_at = at;
      facts.events.push(stubEvent({ task_id: task.id, t: at, type: "transition", actor, reason: `${from} → Todo` }));
      return { body: { ok: true, task: { ...task } } };
    }

    // POST interview: routes/drafting.ts:23-48.
    if (rest[0] === "interview") {
      const request = typeof body.request === "string" ? body.request.trim() : "";
      if (!request) return { status: 400, body: { error: '"request" is required — one line describing what you need' } };
      if (request.length > 2_000) return { status: 413, body: { error: '"request" is one line — at most 2000 characters' } };
      if (facts.interview === "not_configured") {
        return {
          status: 501,
          body: { ok: false, reason: "not_configured", message: "No model is configured for this deployment. Fill in the four fields directly." },
        };
      }
      if (facts.interview === "unavailable") {
        return { status: 503, body: { ok: false, reason: "unavailable", problems: [], attempts: 3, promptVersion: "v-stub", source: "model" } };
      }
      // interview/deterministic.ts:225-273, the rules' draft, judged and passed (index.ts:110-137).
      const lower = request.toLowerCase();
      const matched = facts.zones.filter((zone) => lower.includes(zone.zone_id.toLowerCase()));
      return {
        body: {
          ok: true,
          draft: {
            refusal: null,
            goal: /[.!?]$/.test(request) ? request : `${request}.`,
            non_goals: null,
            acceptance_criteria: [],
            affected_zones: matched.map((zone) => ({
              id: zone.zone_id,
              mode: "read",
              why: `matched the word "${zone.zone_id}" in the request; a rule did not read the code, so confirm this zone or remove it`,
            })),
            quality_gate: null,
            topics: [],
            priority: null,
            unknowns: [
              "goal — this is your own sentence, copied word for word. A rule cannot turn a request into a goal: say what the change should DO, in one or two sentences.",
              'non_goals — what must this NOT do? Name the tempting adjacent change that is out of scope. "Does not change the price" is an answer; "no other changes" is refused by the gate.',
              "acceptance_criteria — how would someone else know it worked? Two to five observable outcomes, not tasks.",
              "quality_gate — pick one: none, visual review, API contract check, regression suite, QA sign-off.",
            ],
          },
          quickConfirm: false,
          attempts: 0,
          promptVersion: "rules-2026-09-06.1",
          source: "rules",
          notice:
            "No model is configured on this board, so nothing below was written by one. A rule copied your own sentence into the goal and matched zone names against the words you used. " +
            'It did not read your code, and it cannot answer the questions in "unknowns" for you.',
        },
      };
    }

    // POST access-requests: routes/access.ts:21-51 and requestAccess, escalation.ts:53-149.
    const mode = body.mode === "read" || body.mode === "write" ? body.mode : null;
    if (!mode) {
      return {
        status: 422,
        body: {
          ok: false,
          failures: [
            {
              field: "mode",
              message:
                '"mode" must be exactly "read" or "write". It was not guessed at: an unreadable mode used to become "write", which is the wider of the two, so the typo asked for more than the person typing it did.',
            },
          ],
        },
      };
    }
    const taskId = String(body.task_id ?? "");
    const zoneId = String(body.zone_id ?? "");
    const reason = String(body.reason ?? "");
    const alternative = String(body.alternative ?? "");
    if (!facts.tasks.some((task) => task.id === taskId)) {
      return { status: 422, body: { ok: false, failures: [{ field: "task_id", message: `No task ${taskId}.` }] } };
    }
    const said: { field: string; message: string }[] = [];
    const zone = facts.zones.find((candidate) => candidate.zone_id === zoneId);
    if (!zone) {
      said.push({ field: "zone_id", message: `"${zoneId}" is not a zone in this repository. Run \`cycle sync\` if the zone map changed.` });
    }
    const words = (value: string) => value.trim().split(/\s+/).filter(Boolean).length;
    if (words(reason) < 4) {
      said.push({
        field: "reason",
        message: "Say why the work genuinely needs this, in a sentence of at least 4 words. The owner is deciding, not rubber-stamping.",
      });
    }
    if (words(alternative) < 4) {
      said.push({
        field: "alternative",
        message:
          "Say what you would do if the answer were no, in at least 4 words. Half the time writing this down shows the access was not needed — and it gives the owner something to weigh the yes against.",
      });
    }
    if (said.length) return { status: 422, body: { ok: false, failures: said } };
    const existing = facts.requests.find((r) => r.state === "pending" && r.task_id === taskId && r.zone_id === zoneId && r.mode === mode);
    if (existing) return { status: 201, body: { ok: true, request: { ...existing } } };
    const next = Math.max(0, ...facts.requests.map((r) => Number(/^REQ-(\d+)$/.exec(r.id)?.[1] ?? 0))) + 1;
    const created = stubRequest({
      id: `REQ-${next}`,
      task_id: taskId,
      zone_id: zoneId,
      mode,
      reason: reason.trim(),
      alternative: alternative.trim(),
      requested_by: actor,
      created_at: at,
    });
    facts.requests.push(created);
    facts.events.push(
      stubEvent({
        task_id: taskId,
        t: at,
        type: "access_requested",
        actor,
        reason: `${mode} on ${zone!.name} — ${created.reason} (otherwise: ${created.alternative})`,
      }),
    );
    return { status: 201, body: { ok: true, request: { ...created } } };
  };

  const server = Bun.serve({ hostname: "127.0.0.1", port: 0, fetch: handle });
  for (const board of Object.keys(boards)) facts(board);
  /** CC-41: what stub-board-admin.ts reads and changes. */
  // CC-75: who a session is, the projects and the repositories they make.
  const projects: StubProject[] = projectsOf(Object.keys(boards), AT);
  const projectDoor = new Map<string, number[]>();
  /** The projects a person a test names (CC-41) made, as their owner, beside those of the stub's boards. */
  const madeBy = new Map<string, Record<string, "owner" | "member">>();
  const account = (): AccountContext => ({
    projects,
    member: (key) =>
      memberOf(key, (token) => sessionOf(token)?.email ?? null, users, people, Object.keys(boards), madeBy, (email) => `U-${sha256(email).slice(0, 8)}`, AT),
    join: (key, project, role) => {
      const email = sessionOf(key)?.email;
      const user = email === undefined ? undefined : userOf(email);
      if (user) user.orgs[project] = role;
      else madeBy.set(key, { ...(madeBy.get(key) ?? {}), [project]: role });
    },
    inUse: (id) => Object.keys(boards).some((board) => board.startsWith(`${id}/`)) || machines.some((machine) => machine.tenant === id),
    now,
    projectDoor,
  });

  const admin = (): AdminContext => ({
    people,
    boards: Object.keys(boards),
    facts,
    pairings,
    machines,
    now,
    origin: `http://127.0.0.1:${server.port}`,
  });

  const pairingOf = (code: string): StubPairing => {
    const pairing = pairings.find((candidate) => candidate.code === code);
    if (!pairing) throw new Error(`the stub made no code ${code}`);
    return pairing;
  };

  return {
    base: `http://127.0.0.1:${server.port}`,
    requests,
    next: (path, answer, key, method) => queue.push({ path, answer, key, method }),
    pairings,
    machines,
    approve: (code, board) => {
      // pairing.ts:117-123, with the board's own words; the person is a member of every board here.
      const pairing = pairings.find((candidate) => candidate.code === code.trim().toUpperCase());
      if (!pairing) return "That code is not one this board is waiting for. Check it, or start again in your editor.";
      if (pairing.collected) return "That code has already been used. Start a new pairing in your editor.";
      if (pairing.approved) return "That code was already confirmed.";
      if (pairing.expiresAt <= now()) return "That code has expired — they last 10 minutes. Start a new one in your editor.";
      const [tenant, repo] = board.split("/");
      pairing.approved = { tenant: tenant ?? "", repo: repo ?? "" };
      return null;
    },
    expire: (code) => {
      pairingOf(code).expiresAt = now();
    },
    dropCollect: (code) => {
      pairingOf(code).dropCollect = true;
    },
    invite: (board) => {
      const [tenant, repo] = board.split("/");
      const pairing: StubPairing = {
        code: `INVITE-${pairings.length}`,
        pollToken: `pair_${hex32()}`,
        label: "a machine",
        expiresAt: now() + PAIRING_TTL_MS,
        approved: { tenant: tenant ?? "", repo: repo ?? "" },
        collected: false,
        dropCollect: false,
      };
      pairings.push(pairing);
      return pairing.pollToken;
    },
    opens: holder,
    users,
    codes,
    sessions,
    code: (email) => [...codes].reverse().find((code) => code.email === email.trim().toLowerCase() && !code.consumed)?.code ?? null,
    expireCode: (email) => {
      for (const code of codes) if (code.email === email.trim().toLowerCase()) code.expiresAt = now();
    },
    endSessions: (email) => {
      for (let i = sessions.length - 1; i >= 0; i--) if (sessions[i]!.email === email) sessions.splice(i, 1);
    },
    facts: (board = "pow/cc-app") => facts(board),
    handle,
    stop: () => server.stop(true),
    people,
    projects,
  };
}

// --- The audit trail and the files' history (CC-33) --------------------------------------

/** The six kinds the audit trail counts, and the notable ones: audit-page.ts:11-16. */
const AUDIT_KINDS = ["block", "reverted", "access_requested", "access_approved", "access_denied", "close"] as const;
const NOTABLE_KINDS: readonly string[] = AUDIT_KINDS.filter((kind) => kind !== "close");
/** audit-page.ts:42, `AUDIT_COUNT_CAP`. */
export const AUDIT_COUNT_CAP = 10_000;

type AuditRow = { id: string; title: string; total: number; notable: number; last_at: string | null };

/** audit-page.ts:78-89, `compareAudit`. */
function compareAudit(sort: string, a: AuditRow, b: AuditRow): number {
  if (sort === "notable") {
    if (a.notable !== b.notable) return b.notable - a.notable;
    if (a.total !== b.total) return b.total - a.total;
  } else {
    const la = a.last_at ?? "";
    const lb = b.last_at ?? "";
    if (la !== lb) return la < lb ? 1 : -1;
  }
  return a.id < b.id ? -1 : a.id > b.id ? 1 : 0;
}

/** GET audit, as the route and the memory store answer it (board-reads.ts:317-331, store.ts:1013-1044 and 1449-1462). */
function auditAnswer(facts: BoardFacts, params: URLSearchParams): Queued {
  // audit-page.ts:57-73, `auditQueryFrom`.
  const kind = params.get("kind") || undefined;
  if (kind && !(AUDIT_KINDS as readonly string[]).includes(kind)) return { status: 400, body: { error: `"kind" is one of ${AUDIT_KINDS.join(", ")}` } };
  const sort = params.get("sort") || "notable";
  if (sort !== "notable" && sort !== "recent") return { status: 400, body: { error: '"sort" is notable or recent' } };
  const notable = params.get("notable");
  if (notable !== null && notable !== "" && notable !== "0" && notable !== "1") return { status: 400, body: { error: '"notable" is 0 or 1' } };
  const rawLimit = params.get("limit");
  const n = rawLimit === null || rawLimit === "" ? 50 : Number(rawLimit);
  if (!Number.isFinite(n)) return { status: 400, body: { error: '"limit" is a number, 1 to 100' } };
  const limit = Math.min(Math.max(Math.floor(n), 1), 100);
  const raw = params.get("cursor");
  let cursor: AuditRow | null = null;
  if (raw) {
    try {
      const [notable, total, last_at, id] = JSON.parse(atob(raw)) as unknown[];
      if (!Number.isInteger(notable) || !Number.isInteger(total) || typeof last_at !== "string" || typeof id !== "string") throw new Error("shape");
      cursor = { id, title: "", total: total as number, notable: notable as number, last_at };
    } catch {
      return { status: 400, body: { error: '"cursor" is not one this board issued' } };
    }
  }
  const q = (params.get("q") ?? "").trim().slice(0, 100).toLowerCase() || undefined;

  // The rollup: every event counted against its task.
  const rollup = new Map<string, { total: number; notable: number; last_at: string | null; kinds: Record<string, number> }>();
  for (const event of facts.events) {
    let row = rollup.get(event.task_id);
    if (!row) {
      row = { total: 0, notable: 0, last_at: null, kinds: Object.fromEntries(AUDIT_KINDS.map((k) => [k, 0])) };
      rollup.set(event.task_id, row);
    }
    row.total++;
    if (NOTABLE_KINDS.includes(event.type)) row.notable++;
    if (event.type in row.kinds) row.kinds[event.type]! += 1;
    if (row.last_at === null || event.t > row.last_at) row.last_at = event.t;
  }
  const totals = Object.fromEntries(AUDIT_KINDS.map((k) => [k, 0])) as Record<string, number>;
  for (const row of rollup.values()) for (const k of AUDIT_KINDS) totals[k]! += row.kinds[k]!;
  const matching: AuditRow[] = [];
  for (const [id, row] of rollup) {
    const task = facts.tasks.find((candidate) => candidate.id === id);
    if (!task) continue;
    if (kind && (row.kinds[kind] ?? 0) <= 0) continue;
    if (notable === "1" && row.notable <= 0) continue;
    if (q && !id.toLowerCase().includes(q) && !task.title.toLowerCase().includes(q)) continue;
    matching.push({ id, title: task.title, total: row.total, notable: row.notable, last_at: row.last_at });
  }
  matching.sort((a, b) => compareAudit(sort, a, b));
  const after = matching.filter((row) => !cursor || compareAudit(sort, row, cursor) > 0);
  const rows = after.slice(0, limit);
  const last = rows[rows.length - 1];
  const next = after.length > limit && last ? btoa(JSON.stringify([last.notable, last.total, last.last_at ?? "", last.id])).replace(/=+$/, "") : null;
  return { body: { rows, next_cursor: next, totals, count: Math.min(AUDIT_COUNT_CAP, matching.length), limit } };
}

/** GET files/recent: the latest row of each path, newest first, keyset-paged. */
function recentFilesAnswer(facts: BoardFacts, params: URLSearchParams): Queued {
  const n = Number(params.get("limit") ?? 50);
  const limit = Math.min(Math.max(Number.isFinite(n) ? Math.floor(n) : 50, 1), 100);
  let after: { at: string; task_id: string; path: string } | null = null;
  const raw = params.get("cursor");
  if (raw) {
    try {
      const [at, task_id, path] = JSON.parse(atob(raw)) as unknown[];
      if (typeof at !== "string" || typeof task_id !== "string" || typeof path !== "string") throw new Error("shape");
      after = { at, task_id, path };
    } catch {
      return { status: 400, body: { error: '"cursor" is not one this board issued' } };
    }
  }
  const list = [...facts.files].sort(
    (a, b) => b.recorded_at.localeCompare(a.recorded_at) || b.task_id.localeCompare(a.task_id) || b.path.localeCompare(a.path),
  );
  const latest = new Map<string, StubFile>();
  const touched = new Map<string, Set<string>>();
  for (const file of list) {
    if (!latest.has(file.path)) latest.set(file.path, file);
    let tasks = touched.get(file.path);
    if (!tasks) touched.set(file.path, (tasks = new Set()));
    tasks.add(file.task_id);
  }
  const all = [...latest.values()].filter(
    (f) => !after || f.recorded_at < after.at || (f.recorded_at === after.at && (f.task_id < after.task_id || (f.task_id === after.task_id && f.path < after.path))),
  );
  const taskOf = (id: string) => facts.tasks.find((task) => task.id === id);
  const files = all.slice(0, limit).map((f) => ({
    path: f.path,
    task_id: f.task_id,
    title: taskOf(f.task_id)?.title ?? "",
    state: taskOf(f.task_id)?.state ?? "",
    recorded_at: f.recorded_at,
    tasks: touched.get(f.path)!.size,
  }));
  const last = files[files.length - 1];
  const next = all.length > limit && last ? btoa(JSON.stringify([last.recorded_at, last.task_id, last.path])).replace(/=+$/, "") : null;
  return { body: { files, next, limit } };
}

/** GET files?path=: the tasks that changed a file, or anything under a folder, newest first. */
function fileAnswer(facts: BoardFacts, params: URLSearchParams): Queued {
  const path = (params.get("path") ?? "").trim().replace(/^\.\//, "");
  if (!path) return { status: 400, body: { error: '"path" names the file, relative to the repository root — e.g. ?path=src/app.ts' } };
  const folder = path.endsWith("/");
  const rows = facts.files
    .filter((f) => (folder ? f.path.startsWith(path) : f.path === path))
    .sort((a, b) => b.recorded_at.localeCompare(a.recorded_at) || a.task_id.localeCompare(b.task_id));
  const order: string[] = [];
  const byTask = new Map<string, StubFile[]>();
  for (const row of rows) {
    if (!byTask.has(row.task_id)) {
      byTask.set(row.task_id, []);
      order.push(row.task_id);
    }
    byTask.get(row.task_id)!.push(row);
  }
  return {
    body: {
      path,
      folder,
      touched_by: order.map((taskId) => {
        const task = facts.tasks.find((candidate) => candidate.id === taskId);
        const files = byTask.get(taskId)!;
        return {
          task_id: taskId,
          title: task?.title ?? null,
          state: task?.state ?? null,
          goal: task?.goal ?? null,
          status: files[0]!.status,
          source: files.some((f) => f.source === "git") ? "git" : "reported",
          recorded_at: files[0]!.recorded_at,
          files: files.map((f) => f.path).sort(),
        };
      }),
    },
  };
}
