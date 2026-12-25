// The two lists an owner's administration reads with a person's session (CC-41): the members
// of the board's organization (GET /v1/members/<tenant>, pow/commitcycle
// apps/api/src/routes/identity.ts:459-472) and the machines paired to the board
// (GET /v1/machines/<tenant>/<repo>, identity.ts:429-438). The board answers neither to a
// machine's key ("Sign in first.", identity.ts:250), so the key is never sent there: a 401
// for the key would mark the board as not paired. With no person signed in, nothing is sent.
//
// One GET each time the app asks, never retried, under the board's budget, with the timeout a
// write has. What the board answers is cut to the protocol's rows and texts; a machine's key
// is never in it, only the first 12 hex digits of its hash, which is what revoking it names.
//
// CC-42: and the organization's plan (GET /v1/<tenant>/<repo>/entitlement, pow/commitcycle
// apps/api/src/routes/board-reads.ts:382-397), which the board refuses a machine's key on
// purpose, so that nothing carries billing state down to where the hook reads (D-10). It goes
// the same way: with the person's session alone, and with none, not at all.

import { ADMIN_ROWS, ADMIN_TEXT, ENTITLEMENT_ROWS, ENTITLEMENT_TEXT, PLANS, WRITE_REFUSAL_MAX } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { abortError, redact, type Runtime } from "../runtime/index.ts";
import { BOARD_PROTOCOL, type BoardClient, type BoardCredential, NAME, origin, outsidePerimeter } from "./client.ts";
import { boardWords } from "./writes.ts";

export type AdminList = "members" | "machines" | "entitlement";

type Rows<T> = { rows: T[]; left_out: number };
export type MemberRow = { user_id: string; email: string; role: "owner" | "member"; joined?: string };
/** `paired_by`: the id of the member who paired it, as the members list names them. */
export type MachineRow = { id: string; label: string; paired_by?: string; paired_at?: string; last_seen_at?: string };

/**
 * The organization's plan (CC-42), as GET entitlement answers a person (entitlement.ts,
 * `EntitlementView`): the plan, each of the Team plan's capabilities and whether it is open,
 * what no plan stands in front of, and the notice a lapse gives, in the board's words.
 */
export type Entitlement = {
  plan: (typeof PLANS)[number];
  team: Rows<{ capability: string; open: boolean }>;
  free: Rows<string>;
  notice?: { headline: string; changed: string; unchanged: string; action: string };
};

export type AdminReadOutcome =
  | { board: string; list: "members"; status: "read"; members: Rows<MemberRow>; seats: number }
  | { board: string; list: "machines"; status: "read"; machines: Rows<MachineRow> }
  | { board: string; list: "entitlement"; status: "read"; entitlement: Entitlement }
  | { board: string; list: AdminList; status: "signed_out" | "failed"; message: string }
  | { board: string; list: AdminList; status: "refused"; http: number; message: string }
  | { status: "over_budget"; message: string };

const READ_TIMEOUT_MS = 10_000;
const USER = /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/;
const MACHINE = /^[0-9a-f]{12}$/;
const ISO = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z$/;

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const time = (value: unknown): string | undefined => {
  if (typeof value !== "string") return undefined;
  if (ISO.test(value)) return value;
  // The board writes some times as Postgres does ("2026-12-21 10:00:00+00"): read them as instants.
  const ms = Date.parse(value);
  return Number.isNaN(ms) ? undefined : new Date(ms).toISOString();
};

/** The board's members list, cut to the protocol's: rows it cannot read are left out and counted. */
export function membersFrom(body: unknown): { members: Rows<MemberRow>; seats: number } | null {
  if (!isObject(body) || !Array.isArray(body.members)) return null;
  const rows: MemberRow[] = [];
  let leftOut = 0;
  for (const member of body.members) {
    if (
      !isObject(member) ||
      typeof member.user_id !== "string" ||
      !USER.test(member.user_id) ||
      typeof member.email !== "string" ||
      (member.role !== "owner" && member.role !== "member") ||
      rows.length >= ADMIN_ROWS.members
    ) {
      leftOut += 1;
      continue;
    }
    const joined = time(member.joined);
    rows.push({
      user_id: member.user_id,
      email: cut(redact(member.email), ADMIN_TEXT.email),
      role: member.role,
      ...(joined === undefined ? {} : { joined }),
    });
  }
  const seats = typeof body.seats === "number" && Number.isInteger(body.seats) && body.seats >= 0 ? body.seats : rows.length + leftOut;
  return { members: { rows, left_out: leftOut }, seats };
}

/**
 * The board's machines list, cut to the protocol's: a revoked machine is not one that reads
 * the board, so it is left out without being counted, as the console's list leaves it out.
 * Who paired each is a member's id, which the app names from the members list it holds.
 */
export function machinesFrom(body: unknown): Rows<MachineRow> | null {
  if (!isObject(body) || !Array.isArray(body.machines)) return null;
  const rows: MachineRow[] = [];
  let leftOut = 0;
  for (const machine of body.machines) {
    if (isObject(machine) && machine.revoked_at !== null && machine.revoked_at !== undefined) continue;
    if (!isObject(machine) || typeof machine.id !== "string" || !MACHINE.test(machine.id) || rows.length >= ADMIN_ROWS.machines) {
      leftOut += 1;
      continue;
    }
    const by = typeof machine.paired_by === "string" && USER.test(machine.paired_by) ? machine.paired_by : undefined;
    const pairedAt = time(machine.paired_at);
    const seenAt = time(machine.last_seen_at);
    rows.push({
      id: machine.id,
      label: cut(redact(typeof machine.label === "string" ? machine.label : ""), ADMIN_TEXT.label),
      ...(by === undefined ? {} : { paired_by: by }),
      ...(pairedAt === undefined ? {} : { paired_at: pairedAt }),
      ...(seenAt === undefined ? {} : { last_seen_at: seenAt }),
    });
  }
  return { rows, left_out: leftOut };
}

/**
 * The board's answer for the plan, cut to the protocol's: null when it names no plan this app
 * knows, or holds no capabilities. A notice is kept only whole, its four lines each a string.
 */
export function entitlementFrom(body: unknown): Entitlement | null {
  if (!isObject(body) || typeof body.plan !== "string" || !(PLANS as readonly string[]).includes(body.plan) || !isObject(body.team)) {
    return null;
  }
  const name = (value: string) => cut(redact(value), ENTITLEMENT_TEXT.name);
  const team = Object.entries(body.team)
    .filter((entry): entry is [string, boolean] => typeof entry[1] === "boolean" && entry[0].trim() !== "")
    .map(([capability, open]) => ({ capability: name(capability), open }));
  const free = (Array.isArray(body.free) ? body.free : []).filter((item): item is string => typeof item === "string" && item.trim() !== "").map(name);
  const notice = isObject(body.notice) ? body.notice : null;
  const lines = notice ? [notice.headline, notice.changed, notice.unchanged, notice.action] : [];
  const whole = lines.length === 4 && lines.every((text) => typeof text === "string");
  const say = (text: unknown) => cut(redact(String(text)), ENTITLEMENT_TEXT.notice);
  return {
    plan: body.plan as Entitlement["plan"],
    team: { rows: team.slice(0, ENTITLEMENT_ROWS.team), left_out: Math.max(team.length - ENTITLEMENT_ROWS.team, 0) },
    free: { rows: free.slice(0, ENTITLEMENT_ROWS.free), left_out: Math.max(free.length - ENTITLEMENT_ROWS.free, 0) },
    ...(whole ? { notice: { headline: say(lines[0]), changed: say(lines[1]), unchanged: say(lines[2]), action: say(lines[3]) } } : {}),
  };
}

export class AdminReads {
  constructor(
    private readonly runtime: Runtime,
    private readonly client: BoardClient,
  ) {}

  /**
   * Reads one of a board's lists, once, with `session`: the person's session the core holds
   * for the board's service (CC-37, auth/sessions.ts), and nothing with none. `signedOut`
   * hears the board's 401 to it, which it no longer takes.
   */
  async read(
    board: BoardCredential,
    list: AdminList,
    signal: AbortSignal,
    session?: string,
    signedOut?: (session: string) => void,
  ): Promise<AdminReadOutcome> {
    const id = `${board.tenant}/${board.repo}`;
    if (!NAME.test(board.tenant) || !NAME.test(board.repo)) throw new Error("not a board name");
    const path =
      list === "members"
        ? `/v1/members/${board.tenant}`
        : list === "machines"
          ? `/v1/machines/${board.tenant}/${board.repo}`
          : `/v1/${board.tenant}/${board.repo}/entitlement`;
    const url = `${origin(board.base)}${path}`;
    const host = new URL(url).host;
    if (!session) {
      // CC-42: the board refuses the plan to a machine's key on purpose (D-10), so it is not sent there either.
      if (list === "entitlement") {
        return { board: id, list, status: "signed_out", message: `Sign in to see ${board.tenant}'s plan: the board shows it to a person, never to this Mac's key.` };
      }
      const what = list === "members" ? `see who belongs to ${board.tenant}` : `see the machines paired with ${id}`;
      return { board: id, list, status: "signed_out", message: `Sign in to ${what}: this Mac's key cannot.` };
    }
    const blocked = this.client.blocked(id);
    if (blocked?.kind === "paused") {
      return { board: id, list, status: "failed", message: `${id} asked this Mac to wait until ${new Date(blocked.until).toISOString()}.` };
    }
    if (!this.client.spend(board)) {
      return { status: "over_budget", message: `This Mac already sent ${id} its most requests in the last minute.` };
    }
    const failed = (message: string): AdminReadOutcome => ({ board: id, list, status: "failed", message: cut(redact(message), 500) });
    const answer = await this.get(url, host, session, signal);
    if ("failed" in answer) return failed(answer.failed);
    const { status, body } = answer;
    if (status >= 400 && status < 500) {
      if (status === 401) signedOut?.(session);
      const said = isObject(body) ? boardWords(body, session) : null;
      return { board: id, list, status: "refused", http: status, message: cut(said ?? `${id} refused it (${status}).`, WRITE_REFUSAL_MAX) };
    }
    if (status < 200 || status >= 300) return failed(`${host} answered ${status}.`);
    if (list === "members") {
      const read = membersFrom(body);
      return read ? { board: id, list, status: "read", ...read } : failed(`${host} answered the members list in a shape this app cannot read.`);
    }
    if (list === "entitlement") {
      const entitlement = entitlementFrom(body);
      return entitlement ? { board: id, list, status: "read", entitlement } : failed(`${host} answered the plan in a shape this app cannot read.`);
    }
    const machines = machinesFrom(body);
    if (!machines) return failed(`${host} answered the machines list in a shape this app cannot read.`);
    return { board: id, list, status: "read", machines };
  }

  private async get(url: string, host: string, session: string, signal: AbortSignal): Promise<{ status: number; body: unknown } | { failed: string }> {
    const controller = new AbortController();
    const timer = new AbortController();
    let late = false;
    const abort = () => controller.abort();
    if (signal.aborted) throw abortError();
    signal.addEventListener("abort", abort, { once: true });
    this.runtime.sleep(READ_TIMEOUT_MS, timer.signal).then(
      () => {
        late = true;
        controller.abort();
      },
      () => {},
    );
    try {
      const response = await this.runtime.fetch(url, {
        method: "GET",
        headers: { authorization: `Bearer ${session}`, "cc-protocol": String(BOARD_PROTOCOL), accept: "application/json" },
        redirect: "manual",
        signal: controller.signal,
      });
      if (outsidePerimeter(response, host)) return { failed: `Something between this Mac and ${host} answered instead of the board.` };
      if (response.status >= 300 && response.status < 400) return { failed: `${host} answered ${response.status}, a redirect CC does not follow.` };
      const text = await response.text();
      let body: unknown = null;
      try {
        body = JSON.parse(text);
      } catch {
        if (response.status < 500) return { failed: `${host} answered ${response.status} in a shape this app cannot read.` };
      }
      return { status: response.status, body };
    } catch (error) {
      if (signal.aborted) throw abortError();
      return { failed: late ? `${host} did not answer within ${READ_TIMEOUT_MS / 1000} s.` : `CC could not reach ${host}: ${(error as Error).message}` };
    } finally {
      timer.abort();
      signal.removeEventListener("abort", abort);
    }
  }
}
