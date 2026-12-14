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

export const ERROR_CODES = [
  "malformed",
  "unknown_method",
  "invalid_params",
  "protocol_mismatch",
  "unknown_board",
  "unknown_pairing",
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
    in_progress: rows(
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
      VIEW_ROWS.in_progress,
    ),
    in_review: rows(
      object({ id: viewText(VIEW_TEXT.id), title: viewText(VIEW_TEXT.title), updated_at: isoTime }, ["updated_at"]),
      VIEW_ROWS.in_review,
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
    requests: rows(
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
  "board.view": object({ board: boardId, revision }, ["revision"]),
  "board.refresh": object({ board: boardId }),
  "pair.start": object({ base: baseUrl, label: str({ max: 80 }) }),
  "pair.wait": object({ pairing: pairingId }),
  "pair.cancel": object({ pairing: pairingId }),
  "pair.revoke": object({ base: baseUrl, key: machineKey }),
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
