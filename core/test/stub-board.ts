// A stand-in for the board, on this machine's loopback, for the core's tests.
//
// It answers the routes the core reads the way the real board does, as of
// pow/commitcycle@21aeb12 (apps/api/src, cited by file and line below): JSON with the
// cc-protocol header, 401 for a key it does not know, 404 "No such board." for the key
// of another board, and the five reads of the board reader, from facts a test holds
// in the board's own shapes and changes between reads. It records every request it
// gets, and lets a test queue the answer to the next request on a path: any status,
// any body, HTML, a redirect, a missing header or a delay.
//
// `handle` answers a request in this process, without the network, for tests that
// move a clock of their own and must know when every answer is in.

export type Recorded = { method: string; path: string; authorized: boolean; protocol: string | null };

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

/** Everything the stub holds for one board, which a test changes between reads. */
export type BoardFacts = {
  tasks: StubTask[];
  /** By task id. */
  grants: Map<string, StubGrant>;
  requests: StubRequest[];
  zones: StubZone[];
  plans: StubPlan[];
};

export type StubBoard = {
  base: string;
  requests: Recorded[];
  /**
   * Answers the next request whose path starts with `path` with `answer`; with `key`,
   * the next such request that carries that key.
   */
  next(path: string, answer: Queued, key?: string): void;
  /** What the stub holds for a board it was started with, such as "pow/cc-app". */
  facts(board?: string): BoardFacts;
  /** Answers one request in this process, as the server does over the network. */
  handle(request: Request): Promise<Response>;
  stop(): void;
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

export function startStubBoard(boards: Record<string, string> = { "pow/cc-app": "ccm_stub0123456789abcdef" }): StubBoard {
  const requests: Recorded[] = [];
  const queue: { path: string; answer: Queued; key?: string }[] = [];
  const held = new Map<string, BoardFacts>();
  const facts = (board: string): BoardFacts => {
    let found = held.get(board);
    if (!found) {
      found = { tasks: [], grants: new Map(), requests: [], zones: [], plans: [] };
      held.set(board, found);
    }
    return found;
  };

  // Every answer the board writes goes through `json`, apps/api/src/routes/http.ts:47-55:
  // pretty-printed, as application/json, with the cc-protocol header.
  const reply = async (answer: Queued): Promise<Response> => {
    if (answer.delayMs) await Bun.sleep(answer.delayMs);
    const headers: Record<string, string> = { ...(answer.headers ?? {}) };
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
    const facts = held.get(board) ?? { tasks: [], grants: new Map(), requests: [], zones: [], plans: [] };
    const [first, second, third] = rest;
    if (first === "mode" && rest.length === 1) return { body: { mode: "memory", chosen: false } };
    // GET tasks: routes/tasks.ts:251, `json({ tasks: await store.listTasks(scope) })`, in the
    // order D1 reads them, ORDER BY created_at (d1.ts:492).
    if (first === "tasks" && rest.length === 1) {
      const ordered = [...facts.tasks].sort((a, b) => (a.created_at < b.created_at ? -1 : a.created_at > b.created_at ? 1 : 0));
      return { body: { tasks: ordered } };
    }
    // GET tasks/<id>/grant: routes/tasks.ts:491, the grant, or a 404 whose body is
    // {grant: null}, whether or not the task exists.
    if (first === "tasks" && second && third === "grant" && rest.length === 3) {
      const grant = facts.grants.get(second);
      return grant ? { body: { grant } } : { status: 404, body: { grant: null } };
    }
    // GET access-requests?state=pending: routes/access.ts:16-19, every request in that state.
    if (first === "access-requests" && rest.length === 1) {
      const state = query.get("state");
      return { body: { requests: state ? facts.requests.filter((r) => r.state === state) : facts.requests } };
    }
    // GET zones: routes/board-config.ts:296.
    if (first === "zones" && rest.length === 1) return { body: { zones: facts.zones } };
    // GET plans: routes/plans.ts:310, each plan's summary from plan-read.ts:35-41.
    if (first === "plans" && rest.length === 1) return { body: { plans: facts.plans } };
    // Any other path: routes.ts:629, `bad('not found', 404)`.
    return { status: 404, body: { error: "not found" } };
  };

  const handle = async (request: Request): Promise<Response> => {
    const url = new URL(request.url);
    const authorization = request.headers.get("authorization") ?? "";
    const key = authorization.startsWith("Bearer ") ? authorization.slice(7) : null;
    requests.push({
      method: request.method,
      path: url.pathname + url.search,
      authorized: key !== null,
      protocol: request.headers.get("cc-protocol"),
    });
    const queued = queue.findIndex(
      (entry) => (url.pathname + url.search).startsWith(entry.path) && (entry.key === undefined || entry.key === key),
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
    const match = /^\/v1\/([^/]+)\/([^/]+)\/(.+)$/.exec(url.pathname);
    if (!match) return reply({ text: "<!doctype html><title>CC</title>", noProtocolHeader: true });
    const board = `${match[1]}/${match[2]}`;
    // routes/identity.ts:50 without a key, :97 with one the board does not know, and :81
    // with the key of another board.
    if (key === null) return reply({ status: 401, body: { error: "Sign in first — this board is not public." } });
    if (!Object.values(boards).includes(key)) {
      return reply({ status: 401, body: { error: "That session is not valid any more. Sign in again." } });
    }
    if (boards[board] !== key) return reply({ status: 404, body: { error: "No such board." } });
    // The board answers other methods on these paths; the core sends none.
    if (request.method !== "GET") return reply({ status: 405, body: { error: "method not allowed" } });
    return reply(answerFor(board, (match[3] ?? "").split("/"), url.searchParams));
  };

  const server = Bun.serve({ hostname: "127.0.0.1", port: 0, fetch: handle });
  for (const board of Object.keys(boards)) facts(board);

  return {
    base: `http://127.0.0.1:${server.port}`,
    requests,
    next: (path, answer, key) => queue.push({ path, answer, key }),
    facts: (board = "pow/cc-app") => facts(board),
    handle,
    stop: () => server.stop(true),
  };
}
