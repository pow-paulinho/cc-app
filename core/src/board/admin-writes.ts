// The writes of an owner's administration (CC-41): the board's settings and its copy of the
// zone map, its organization's members, the machines paired to it, a pairing code confirmed,
// and an invite ticket or a connector made. Rows of the one table, WRITES (writes.ts), which
// sends them as it sends every write: once, never again, through the board's budget.
//
// Every one goes with a person's session, never with the Mac's key: the board takes the key
// for none of them (pow/commitcycle apps/api/src/routes/board-config.ts:353-470 refuse a
// machine with "… is a person’s decision — sign in to change it."; the identity routes under
// /v1 answer a machine "Sign in first.", routes/identity.ts:250). The core holds the person's
// session in memory, as the app hands it over in session.set once a person signed in
// (CC-37, auth/sessions.ts); with none, nothing is sent, and the answer says to sign in. Whether the person may is the board's to decide: settings,
// members and another person's machine are an owner's (identity.ts:31-32, ownersOnly), and
// its refusal is passed on word for word.
//
// Two rows read before they write, because the board's PUT replaces what it holds whole and
// the app holds only part of it: the zone map (PUT zones takes every zone, and a page holds 12
// paths of each), and the proof settings (PUT proof-config takes every address, and a page
// holds their labels only). The core reads the board's copy with the Mac's key, the read the
// zone map's page makes, changes the one thing the person confirmed, and sends the rest as
// the board gave it.
//
// The rows' paths are under the board, as every other write's, or one of five identity routes
// under /v1, each naming this board's own tenant and repository: never another, and never
// /v1/mcp.

import { createHash } from "node:crypto";
import { cut } from "../protocol/schema.ts";
import { redact } from "../runtime/index.ts";
import { type BoardCredential, NAME, origin } from "./client.ts";

/** One write as the board takes it, as writes.ts sends it. */
export type AdminRequest = {
  method: "POST" | "PUT" | "DELETE";
  path: string;
  body?: Record<string, unknown>;
  /** Where the path is: under the board, or one of the board's identity routes under /v1. */
  scope: "board" | "identity";
  /** Whose credential it goes with: a person's session, always. */
  credential: "person";
};


type Board = { tenant: string; repo: string };
type ProofUrl = { label: string; url: string };
/** The proof settings as the board holds them (pow/commitcycle apps/api/src/proofs.ts:28-33). */
export type ProofConfig = { urls: ProofUrl[]; notes: string; ci_required: string[] };
/** A zone as the board's map holds it (store.ts:325-337), and whatever else the board gave with it. */
export type ZoneRecord = { zone_id: string; paths: string[] } & Record<string, unknown>;

type PrPolicyFields = { pr_open?: boolean; github_repo?: string; credential?: string };
type ProofFields = { notes?: string; ci_required?: string[]; add_url?: ProofUrl; remove_url?: string };
type ZoneEditFields = {
  zone: string;
  risk?: "high" | "medium" | "low";
  default_policy?: "deny" | "read-only" | "open";
  owner?: string;
  add_paths?: string[];
  remove_paths?: string[];
};

const person = { credential: "person" } as const;

/** What the board's PUT pr-policy takes: only the fields given, as the console sends a patch (lib/pr-policy.ts). */
function prPolicyBody(fields: PrPolicyFields): Record<string, unknown> {
  const body: Record<string, unknown> = {};
  if (fields.pr_open !== undefined) body.pr_open = fields.pr_open;
  if (fields.github_repo !== undefined) body.github_repo = fields.github_repo;
  if (fields.credential !== undefined) body.credential = fields.credential;
  return body;
}

/** The board's proof settings with the one change made: every other address kept as the board gave it. */
function proofBody(fields: ProofFields, current: ProofConfig): ProofConfig {
  let urls = current.urls.filter((url) => url.label !== fields.remove_url && url.label !== fields.add_url?.label);
  if (fields.add_url) urls = [...urls, fields.add_url];
  return { urls, notes: fields.notes ?? current.notes, ci_required: fields.ci_required ?? current.ci_required };
}

/** The board's whole zone map with one zone changed: every other zone, and every other field, as the board gave it. */
function zonesBody(fields: ZoneEditFields, map: ZoneRecord[]): ZoneRecord[] {
  return map.map((zone) => {
    if (zone.zone_id !== fields.zone) return zone;
    const removed = new Set(fields.remove_paths ?? []);
    const paths = zone.paths.filter((path) => !removed.has(path));
    for (const path of fields.add_paths ?? []) if (!paths.includes(path)) paths.push(path);
    return {
      ...zone,
      ...(fields.risk === undefined ? {} : { risk: fields.risk }),
      ...(fields.default_policy === undefined ? {} : { default_policy: fields.default_policy }),
      ...(fields.owner === undefined ? {} : { owner: fields.owner }),
      paths,
    };
  });
}

/**
 * The rows of CC-41, by action: each maps its fields, and for those that name them the board,
 * to exactly one request. writes.ts holds them at the end of WRITES, and its test pins them.
 */
export const ADMIN_WRITES = {
  /** The repository's mode: memory or governance (board-config.ts:353-359). */
  "settings.mode": (fields: { mode: "memory" | "governance" }): AdminRequest => ({
    method: "PUT",
    path: "mode",
    body: { mode: fields.mode },
    scope: "board",
    ...person,
  }),
  /** What the hook does when its core cannot answer (board-config.ts:416-426). */
  "settings.failure_policy": (fields: { policy: "open" | "closed" | "reads" | "journal" }): AdminRequest => ({
    method: "PUT",
    path: "failure-policy",
    body: { policy: fields.policy },
    scope: "board",
    ...person,
  }),
  /** Whether agents open pull requests, and on which GitHub repository (board-config.ts:467-588): only what changed. */
  "settings.pr_policy": (fields: PrPolicyFields): AdminRequest => ({
    method: "PUT",
    path: "pr-policy",
    body: prPolicyBody(fields),
    scope: "board",
    ...person,
  }),
  /** Where a verifier looks, its note and the checks a CI close requires (board-config.ts:389-401), the rest kept. */
  "settings.proof": (fields: ProofFields & { current: ProofConfig }): AdminRequest => ({
    method: "PUT",
    path: "proof-config",
    body: proofBody(fields, fields.current),
    scope: "board",
    ...person,
  }),
  /** One zone of the board's copy of the zone map changed, the rest kept (board-config.ts:293-330). */
  "zones.edit": (fields: ZoneEditFields & { map: ZoneRecord[] }): AdminRequest => ({
    method: "PUT",
    path: "zones",
    body: { zones: zonesBody(fields, fields.map) },
    scope: "board",
    ...person,
  }),
  /** A member added to the board's organization, with a role (identity.ts:474-511). */
  "member.add": (fields: Board & { email: string; role: "owner" | "member" }): AdminRequest => ({
    method: "POST",
    path: `members/${fields.tenant}`,
    body: { email: fields.email, role: fields.role },
    scope: "identity",
    ...person,
  }),
  /** A member's role changed (identity.ts:513-536). */
  "member.role": (fields: Board & { member: string; role: "owner" | "member" }): AdminRequest => ({
    method: "PUT",
    path: `members/${fields.tenant}/${fields.member}`,
    body: { role: fields.role },
    scope: "identity",
    ...person,
  }),
  /** A member removed, and the machines they paired revoked with them (identity.ts:538-561). */
  "member.remove": (fields: Board & { member: string }): AdminRequest => ({
    method: "DELETE",
    path: `members/${fields.tenant}/${fields.member}`,
    scope: "identity",
    ...person,
  }),
  /** A machine paired to the board revoked, by its id in the board's list (identity.ts:440-457). */
  "machine.revoke": (fields: Board & { machine: string }): AdminRequest => ({
    method: "DELETE",
    path: `machines/${fields.tenant}/${fields.repo}/${fields.machine}`,
    scope: "identity",
    ...person,
  }),
  /** A machine's pairing code confirmed into the board, as Connect does in the console (identity.ts:420-427). */
  "pair.approve": (fields: Board & { code: string }): AdminRequest => ({
    method: "POST",
    path: `pair/${fields.code}/approve`,
    body: { tenant: fields.tenant, repo: fields.repo },
    scope: "identity",
    ...person,
  }),
  /** An invite ticket: a pairing approved as it is made, for the board (identity.ts:382-397). */
  "pair.invite": (fields: Board & { label: string }): AdminRequest => ({
    method: "POST",
    path: "pair/invite",
    body: { tenant: fields.tenant, repo: fields.repo, label: fields.label },
    scope: "identity",
    ...person,
  }),
  /** A connector: a machine of the board's, as one URL (identity.ts:399-417). */
  "pair.connector": (fields: Board & { label: string }): AdminRequest => ({
    method: "POST",
    path: "pair/connector",
    body: { tenant: fields.tenant, repo: fields.repo, label: fields.label },
    scope: "identity",
    ...person,
  }),
} as const;

export type AdminAction = keyof typeof ADMIN_WRITES;

/** The rows that read the board's copy first, and the path under the board they read. */
export const READ_FIRST: Partial<Record<AdminAction, string>> = { "settings.proof": "proof-config", "zones.edit": "zones" };

// --- Fields, checked again: the request's path and body are built from them ---------------

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const text = (value: unknown, max: number, pattern?: RegExp): value is string =>
  typeof value === "string" && value.length <= max && (pattern === undefined || pattern.test(value));
const oneOf = <T extends string>(value: unknown, values: readonly T[]): value is T =>
  typeof value === "string" && (values as readonly string[]).includes(value);
const list = (value: unknown, max: number, item: (each: unknown) => boolean): value is string[] =>
  Array.isArray(value) && value.length <= max && value.every(item);
const only = (fields: Record<string, unknown>, known: readonly string[]) => Object.keys(fields).every((key) => known.includes(key));

const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
const USER = /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/;
const MACHINE = /^[0-9a-f]{12}$/;
const CODE = /^[A-Z2-9]{4}-[A-Z2-9]{4}$/;
const ZONE = /^[a-z0-9][a-z0-9-]{0,39}$/;
const TRIMMED = /^\S(.*\S)?$/;
const GITHUB_REPO = /^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/;
const BINDING = /^CC_[A-Z0-9_]{1,64}$/;
const HTTPS = /^https:\/\/\S+$/;

/**
 * The fields of an admin action as the table takes them, with the board's own names where a
 * row needs them; null for fields that are not this action's, or say nothing to change.
 */
export function adminFields(action: AdminAction, fields: unknown, board: Board): Record<string, unknown> | null {
  if (!isObject(fields) || !NAME.test(board.tenant) || !NAME.test(board.repo)) return null;
  const f = fields;
  const named = { tenant: board.tenant, repo: board.repo };
  switch (action) {
    case "settings.mode":
      return only(f, ["mode"]) && oneOf(f.mode, ["memory", "governance"]) ? { mode: f.mode } : null;
    case "settings.failure_policy":
      return only(f, ["policy"]) && oneOf(f.policy, ["open", "closed", "reads", "journal"]) ? { policy: f.policy } : null;
    case "settings.pr_policy": {
      if (!only(f, ["pr_open", "github_repo", "credential"])) return null;
      if (f.pr_open !== undefined && typeof f.pr_open !== "boolean") return null;
      if (f.github_repo !== undefined && !text(f.github_repo, 100, GITHUB_REPO)) return null;
      if (f.credential !== undefined && !text(f.credential, 67, BINDING)) return null;
      const body = prPolicyBody(f as PrPolicyFields);
      return Object.keys(body).length > 0 ? body : null;
    }
    case "settings.proof": {
      if (!only(f, ["notes", "ci_required", "add_url", "remove_url"])) return null;
      if (f.notes !== undefined && !text(f.notes, 1_000)) return null;
      if (f.ci_required !== undefined && !list(f.ci_required, 10, (each) => text(each, 100, TRIMMED))) return null;
      if (f.remove_url !== undefined && !text(f.remove_url, 40)) return null;
      if (f.add_url !== undefined) {
        const url = f.add_url;
        if (!isObject(url) || !only(url, ["label", "url"]) || !text(url.label, 40, TRIMMED) || !text(url.url, 300, HTTPS)) return null;
      }
      const given = ["notes", "ci_required", "add_url", "remove_url"].filter((key) => f[key] !== undefined);
      return given.length > 0 ? Object.fromEntries(given.map((key) => [key, f[key]])) : null;
    }
    case "zones.edit": {
      if (!only(f, ["zone", "risk", "default_policy", "owner", "add_paths", "remove_paths"])) return null;
      if (!text(f.zone, 40, ZONE)) return null;
      if (f.risk !== undefined && !oneOf(f.risk, ["high", "medium", "low"])) return null;
      if (f.default_policy !== undefined && !oneOf(f.default_policy, ["deny", "read-only", "open"])) return null;
      if (f.owner !== undefined && !text(f.owner, 254, EMAIL)) return null;
      for (const key of ["add_paths", "remove_paths"]) {
        if (f[key] !== undefined && !list(f[key], 12, (each) => text(each, 120, TRIMMED))) return null;
      }
      const given = ["risk", "default_policy", "owner", "add_paths", "remove_paths"].filter((key) => f[key] !== undefined);
      return given.length > 0 ? Object.fromEntries(["zone", ...given].map((key) => [key, f[key]])) : null;
    }
    case "member.add":
      return only(f, ["email", "role"]) && text(f.email, 254, EMAIL) && oneOf(f.role, ["owner", "member"])
        ? { ...named, email: f.email, role: f.role }
        : null;
    case "member.role":
      return only(f, ["member", "role"]) && text(f.member, 64, USER) && oneOf(f.role, ["owner", "member"])
        ? { ...named, member: f.member, role: f.role }
        : null;
    case "member.remove":
      return only(f, ["member"]) && text(f.member, 64, USER) ? { ...named, member: f.member } : null;
    case "machine.revoke":
      return only(f, ["machine"]) && text(f.machine, 12, MACHINE) ? { ...named, machine: f.machine } : null;
    case "pair.approve":
      // `base` names where a board the core holds no key for lives: dispatch.ts reads it, and no request carries it.
      return only(f, ["code", "base"]) && text(f.code, 9, CODE) ? { ...named, code: f.code } : null;
    case "pair.invite":
    case "pair.connector":
      return only(f, ["label"]) && text(f.label, 80) ? { ...named, label: f.label } : null;
  }
}

/** The board's copy a row reads first, in the shape the row takes; null when the board answered another shape. */
export function readFirst(action: AdminAction, body: unknown, fields: Record<string, unknown>): Record<string, unknown> | null {
  if (!isObject(body)) return null;
  if (action === "settings.proof") {
    const urls = Array.isArray(body.urls)
      ? body.urls.filter((url): url is ProofUrl => isObject(url) && typeof url.label === "string" && typeof url.url === "string")
      : [];
    const notes = typeof body.notes === "string" ? body.notes : "";
    const required = Array.isArray(body.ci_required) ? body.ci_required.filter((check): check is string => typeof check === "string") : [];
    return { ...fields, current: { urls, notes, ci_required: required } };
  }
  if (action === "zones.edit") {
    if (!Array.isArray(body.zones)) return null;
    const map = body.zones.filter(
      (zone): zone is ZoneRecord =>
        isObject(zone) && typeof zone.zone_id === "string" && Array.isArray(zone.paths) && zone.paths.every((p) => typeof p === "string"),
    );
    if (map.length !== body.zones.length) return null;
    return { ...fields, map: map.map((zone) => ({ ...zone, paths: [...zone.paths] })) };
  }
  return fields;
}

/**
 * Why a row that read first sends nothing: the zone it names is not on the board's map now,
 * or the change leaves the board's copy as it is. Null when it goes.
 */
export function nothingToSend(action: AdminAction, fields: Record<string, unknown>, id: string): string | null {
  if (action === "zones.edit") {
    const map = fields.map as ZoneRecord[];
    const zone = map.find((candidate) => candidate.zone_id === fields.zone);
    if (!zone) return `${id}'s zone map holds no zone ${String(fields.zone)} now, so nothing was sent.`;
    const after = zonesBody(fields as unknown as ZoneEditFields, map).find((candidate) => candidate.zone_id === fields.zone);
    if (JSON.stringify(after) === JSON.stringify(zone)) return `${id}'s zone map already holds that, so nothing was sent.`;
  }
  return null;
}

/** The URL of one of the board's identity routes the rows name. Throws on any other path. */
export function identityUrl(board: BoardCredential, path: string): string {
  if (!NAME.test(board.tenant) || !NAME.test(board.repo)) throw new Error("not a board name");
  const [first, second, third, fourth, ...rest] = path.split("/");
  const tenant = second === board.tenant;
  const ok =
    rest.length === 0 &&
    ((first === "members" && tenant && third === undefined) ||
      (first === "members" && tenant && third !== undefined && USER.test(third) && fourth === undefined) ||
      (first === "machines" && tenant && third === board.repo && (fourth === undefined || MACHINE.test(fourth))) ||
      (first === "pair" && (second === "invite" || second === "connector") && third === undefined) ||
      (first === "pair" && second !== undefined && CODE.test(second) && third === "approve" && fourth === undefined));
  if (!ok) throw new Error("not one of the board's identity routes");
  const url = `${origin(board.base)}/v1/${path}`;
  const pathname = new URL(url).pathname;
  if (pathname === "/v1/mcp" || pathname.startsWith("/v1/mcp/")) throw new Error("the MCP endpoint is not written to here");
  return url;
}

/**
 * What a 2xx answer means for an admin row: done, with what the board said beside it, or not
 * the board's shape. A connector made comes with its `machine` (CC-82): the id the board's
 * machines list gives it, which is not secret.
 */
export type AdminDone =
  | { kind: "done"; note?: string; minted?: { ticket: string; expires_at: string } | { url: string; machine: string } }
  | { kind: "unreadable" };

const ISO = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z$/;
const TICKET = /^pair_[A-Za-z0-9_-]{8,}$/;
const CONNECTOR = /^https?:\/\/[^\s/?#]+\/v1\/mcp\/ccm_[A-Za-z0-9_-]{8,}$/;

export function adminDone(action: AdminAction, answer: Record<string, unknown>, fields: Record<string, unknown>): AdminDone {
  // PUT zones answers the count it stored, and nothing else (board-config.ts:328).
  if (action === "zones.edit") return typeof answer.count === "number" ? { kind: "done" } : { kind: "unreadable" };
  if (answer.ok !== true) return { kind: "unreadable" };
  switch (action) {
    case "member.add": {
      if (answer.already_member !== true) return { kind: "done" };
      // Somebody already in is not an addition (identity.ts:487-500): the board says the role
      // it holds. Its own note goes on to name an API route, which is not the app's to show.
      const member = isObject(answer.member) ? answer.member : {};
      const role = member.role === "owner" ? "an owner" : "a member";
      return { kind: "done", note: cut(redact(`${String(fields.email)} is already ${role} here, so nothing changed.`), 500) };
    }
    case "member.remove": {
      const revoked = answer.machines_revoked;
      if (typeof revoked !== "number" || revoked < 1) return { kind: "done" };
      return { kind: "done", note: `The board revoked the ${revoked === 1 ? "machine" : `${revoked} machines`} they paired with it.` };
    }
    case "pair.invite": {
      const { ticket, expires_at: expires } = answer;
      return typeof ticket === "string" && TICKET.test(ticket) && typeof expires === "string" && ISO.test(expires)
        ? { kind: "done", minted: { ticket, expires_at: expires } }
        : { kind: "unreadable" };
    }
    case "pair.connector": {
      const { url } = answer;
      return typeof url === "string" && url.length <= 400 && CONNECTOR.test(url)
        ? { kind: "done", minted: { url, machine: connectorMachine(url) } }
        : { kind: "unreadable" };
    }
    default:
      return { kind: "done" };
  }
}

/**
 * The id the board's machines list gives the connector behind a URL (CC-82): the first 12 hex
 * digits of the SHA-256 of its token, the URL's last segment, as the board lists every machine
 * (pow/commitcycle apps/api/src/routes/identity.ts:429-438) and the console derives it
 * (apps/dashboard/src/lib/clients.ts, `connectorMachineId`). It is not secret: the machines
 * list shows it to every member, and nothing about the key can be had from it. The app waits
 * for the connector's first call by it.
 */
export function connectorMachine(url: string): string {
  const token = url.slice(url.indexOf("/v1/mcp/") + "/v1/mcp/".length);
  return createHash("sha256").update(token).digest("hex").slice(0, 12);
}

/** What the answer says when no person is signed in: what to sign in for, and that nothing went. */
export function signInFirst(action: AdminAction, board: Board): string {
  const id = `${board.tenant}/${board.repo}`;
  const what = (() => {
    switch (action) {
      case "settings.mode":
      case "settings.failure_policy":
      case "settings.pr_policy":
      case "settings.proof":
        return `change ${id}'s settings`;
      case "zones.edit":
        return `change ${id}'s zone map`;
      case "member.add":
      case "member.role":
      case "member.remove":
        return `change who belongs to ${board.tenant}`;
      case "machine.revoke":
        return `revoke a machine of ${id}`;
      case "pair.approve":
        return "confirm a pairing code";
      case "pair.invite":
        return `make an invite ticket for ${id}`;
      case "pair.connector":
        return `make a connector for ${id}`;
    }
  })();
  return `Sign in to ${what}: this Mac's key cannot, so nothing was sent.`;
}
