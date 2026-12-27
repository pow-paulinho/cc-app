// The stub board's side of an owner's administration (CC-41), as pow/commitcycle@21aeb12
// answers it to a person's session: the settings PUTs under a board
// (apps/api/src/routes/board-config.ts:293-588), the members and machines routes, and a
// pairing code confirmed, an invite ticket and a connector made (routes/identity.ts:382-561,
// pairing.ts:109-135). A machine's key gets "Sign in first." from every identity route, and the
// board's sentence from every settings PUT, as the board answers them.
//
// A test names the people with sessions (`people`): each a member of every organization the
// stub's boards are in, with a role. The stub's other routes call `adminAnswer` before their
// own, and it answers undefined for a request that is not one of these.

import type { BoardFacts, Queued, StubMachine, StubPairing } from "./stub-board.ts";

/** A person signed in, as the board's identity store holds them, with their role in every organization here. */
export type StubPerson = { session: string; user_id: string; email: string; role: "owner" | "member"; joined?: string };

type Context = {
  people: StubPerson[];
  /** The boards the stub was started with, as "tenant/repo". */
  boards: string[];
  facts: (board: string) => BoardFacts;
  pairings: StubPairing[];
  machines: StubMachine[];
  now: () => number;
  origin: string;
};

const ownersOnly = (what: string): Queued => ({
  status: 403,
  body: { error: `${what} is an owner’s decision — ask an owner of this organization.` },
});
const failures = (status: number, field: string, message: string): Queued => ({ status, body: { ok: false, failures: [{ field, message }] } });
const bad = (error: string, status = 400): Queued => ({ status, body: { error } });
const hex32 = () => crypto.randomUUID().replace(/-/g, "");
const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

/** The first 12 hex digits of a key's SHA-256: the id the board's machines list gives (identity.ts:433-436). */
export function machineId(key: string): string {
  return new Bun.CryptoHasher("sha256").update(key).digest("hex").slice(0, 12);
}

function parsed(text: string | undefined): Record<string, unknown> | null {
  if (text === undefined || text.trim() === "") return {};
  try {
    const value: unknown = JSON.parse(text);
    return typeof value === "object" && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : {};
  } catch {
    return null;
  }
}

/** Whether a path is one of the routes this module answers, for the stub's record of request bodies. */
export function isAdminPath(pathname: string): boolean {
  return /^\/v1\/(members|machines)\//.test(pathname) || /^\/v1\/pair\/(invite|connector|[^/]+\/approve)$/.test(pathname);
}

/** The organizations' members: every person, in every organization the stub's boards are in. */
function membersOf(context: Context, tenant: string): StubPerson[] {
  return context.boards.some((board) => board.startsWith(`${tenant}/`)) ? context.people : [];
}

/**
 * Answers a request to an identity route with a person's session, or with a key; undefined
 * for one that is not.
 */
export function identityAnswer(context: Context, method: string, url: URL, key: string | null, text: string | undefined): Queued | undefined {
  if (!isAdminPath(url.pathname)) return undefined;
  const seg = url.pathname.split("/").slice(2);
  const user = context.people.find((person) => person.session === key);
  // identity.ts:250: anything here needs a person; a machine's key is not one.
  if (!user) return { status: 401, body: { error: "Sign in first." } };
  const body = parsed(text);
  if (body === null) return bad("body must be JSON");
  const at = new Date(context.now()).toISOString();
  const member = (tenant: string) => membersOf(context, tenant).find((person) => person.user_id === user.user_id);

  // POST /v1/pair/invite and /v1/pair/connector: identity.ts:382-417.
  if (seg[0] === "pair" && (seg[1] === "invite" || seg[1] === "connector") && method === "POST") {
    const tenant = String(body.tenant ?? "");
    const repo = String(body.repo ?? "");
    if (!tenant || !repo) return failures(422, "repo", "A project and a repository are required.");
    if (!member(tenant)) return bad("No such board.", 404);
    if (seg[1] === "invite") {
      const pairing: StubPairing = {
        code: Array.from({ length: 8 }, () => CODE_ALPHABET[Math.floor(Math.random() * CODE_ALPHABET.length)]).join("").replace(/^(.{4})/, "$1-"),
        pollToken: `pair_${hex32()}`,
        label: String(body.label ?? "a machine").slice(0, 80),
        expiresAt: context.now() + 10 * 60_000,
        approved: { tenant, repo },
        approvedBy: user.user_id,
        collected: false,
        dropCollect: false,
      };
      context.pairings.push(pairing);
      return { status: 201, body: { ok: true, ticket: pairing.pollToken, expires_at: new Date(pairing.expiresAt).toISOString() } };
    }
    const token = `ccm_${hex32()}`;
    context.machines.push({
      key: token,
      tenant,
      repo,
      label: String(body.label ?? "MCP connector"),
      revoked: false,
      paired_by: user.user_id,
      paired_at: at,
    });
    return { status: 201, body: { ok: true, url: `${context.origin}/v1/mcp/${token}` } };
  }

  // POST /v1/pair/<code>/approve: identity.ts:420-427 and pairing.ts:109-135.
  if (seg[0] === "pair" && seg[1] && seg[2] === "approve" && method === "POST") {
    const pairing = context.pairings.find((candidate) => candidate.code === (seg[1] ?? "").trim().toUpperCase());
    const fail = (field: string, message: string) => failures(422, field, message);
    if (!pairing) return fail("code", "That code is not one this board is waiting for. Check it, or start again in your editor.");
    if (pairing.collected) return fail("code", "That code has already been used. Start a new pairing in your editor.");
    if (pairing.approved) return fail("code", "That code was already confirmed.");
    if (pairing.expiresAt <= context.now()) return fail("code", "That code has expired — they last 10 minutes. Start a new one in your editor.");
    const tenant = String(body.tenant ?? "");
    if (!member(tenant)) return fail("org_id", "No such organization.");
    pairing.approved = { tenant, repo: String(body.repo ?? "") };
    pairing.approvedBy = user.user_id;
    return { body: { ok: true } };
  }

  // GET /v1/machines/<tenant>/<repo>: identity.ts:429-438, the hash cut to 12 digits.
  if (seg[0] === "machines" && seg[1] && seg[2] && !seg[3] && method === "GET") {
    if (!member(seg[1])) return bad("No such board.", 404);
    const machines = context.machines
      .filter((machine) => machine.tenant === seg[1] && machine.repo === seg[2])
      .map((machine) => ({
        org_id: machine.tenant,
        repo_id: machine.repo,
        label: machine.label,
        paired_by: machine.paired_by ?? null,
        paired_at: machine.paired_at ?? at,
        last_seen_at: machine.last_seen_at ?? null,
        revoked_at: machine.revoked ? (machine.revoked_at ?? at) : null,
        id: machineId(machine.key),
      }));
    return { body: { machines } };
  }

  // DELETE /v1/machines/<tenant>/<repo>/<id>: identity.ts:440-457.
  if (seg[0] === "machines" && seg[1] && seg[2] && seg[3] && method === "DELETE") {
    const own = member(seg[1]);
    if (!own) return bad("No such board.", 404);
    const target = context.machines.find((machine) => machine.tenant === seg[1] && machine.repo === seg[2] && machineId(machine.key).startsWith(seg[3]!));
    if (!target) return bad("No such machine.", 404);
    if (own.role !== "owner" && target.paired_by !== user.user_id) return ownersOnly("Revoking a machine somebody else paired");
    target.revoked = true;
    target.revoked_at = at;
    return { body: { ok: true } };
  }

  // GET /v1/members/<tenant>: identity.ts:459-472.
  if (seg[0] === "members" && seg[1] && !seg[2] && method === "GET") {
    if (!member(seg[1])) return bad("No such board.", 404);
    const members = membersOf(context, seg[1]);
    return {
      body: {
        members: members.map((m) => ({ user_id: m.user_id, email: m.email, role: m.role, joined: m.joined ?? "2026-12-01 09:00:00" })),
        seats: members.length,
      },
    };
  }

  // POST /v1/members/<tenant>: identity.ts:474-511.
  if (seg[0] === "members" && seg[1] && !seg[2] && method === "POST") {
    const own = member(seg[1]);
    if (!own) return bad("No such board.", 404);
    if (own.role !== "owner") return ownersOnly("Adding a member");
    const email = String(body.email ?? "").trim().toLowerCase();
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return failures(422, "email", "A member is an address a code can reach.");
    const existing = context.people.find((person) => person.email === email);
    if (existing) {
      return {
        body: {
          ok: true,
          already_member: true,
          member: { user_id: existing.user_id, email, role: existing.role },
          ...(body.role !== undefined && body.role !== existing.role
            ? {
                note: `${email} is already a ${existing.role} here, and adding them again changes nothing. Change a role with PUT /v1/members/${seg[1]}/${existing.user_id} {"role": …}, or the role control in Settings → Members.`,
              }
            : {}),
        },
      };
    }
    const added: StubPerson = { session: `session-${hex32()}`, user_id: crypto.randomUUID(), email, role: body.role === "owner" ? "owner" : "member", joined: at };
    context.people.push(added);
    return { status: 201, body: { ok: true, member: { user_id: added.user_id, email, role: added.role } } };
  }

  // PUT /v1/members/<tenant>/<user>: identity.ts:513-536.
  if (seg[0] === "members" && seg[1] && seg[2] && !seg[3] && method === "PUT") {
    const own = member(seg[1]);
    if (!own) return bad("No such board.", 404);
    if (own.role !== "owner") return ownersOnly("Changing a member’s role");
    const role = body.role === "owner" || body.role === "member" ? body.role : null;
    if (!role) return failures(422, "role", '"role" must be exactly "owner" or "member".');
    const members = membersOf(context, seg[1]);
    const target = members.find((m) => m.user_id === seg[2]);
    if (!target) return bad("No such member.", 404);
    if (target.role !== role && role === "member" && members.filter((m) => m.role === "owner").length === 1) {
      return failures(
        422,
        "role",
        "The last owner cannot stop being one — nobody would be left who can add members or change this organization’s settings. Make somebody else an owner first.",
      );
    }
    target.role = role;
    return { body: { ok: true, member: { user_id: target.user_id, email: target.email, role } } };
  }

  // DELETE /v1/members/<tenant>/<user>: identity.ts:538-561, their machines revoked with them.
  if (seg[0] === "members" && seg[1] && seg[2] && method === "DELETE") {
    const own = member(seg[1]);
    if (!own) return bad("No such board.", 404);
    if (own.role !== "owner" && seg[2] !== user.user_id) return ownersOnly("Removing a member");
    const members = membersOf(context, seg[1]);
    const target = members.find((m) => m.user_id === seg[2]);
    if (!target) return bad("No such member.", 404);
    if (members.length === 1) {
      return failures(422, "member", "The last member cannot be removed — an organization with nobody in it is unreachable. Add somebody first.");
    }
    if (target.role === "owner" && members.filter((m) => m.role === "owner").length === 1) {
      return failures(
        422,
        "member",
        "The last owner cannot be removed — nobody would be left who can add members or change this organization’s settings. Add another owner first.",
      );
    }
    context.people.splice(context.people.indexOf(target), 1);
    let revoked = 0;
    for (const machine of context.machines) {
      if (machine.tenant === seg[1] && machine.paired_by === target.user_id && !machine.revoked) {
        machine.revoked = true;
        machine.revoked_at = at;
        revoked += 1;
      }
    }
    return { body: { ok: true, machines_revoked: revoked } };
  }
  return { status: 404, body: { error: "not found" } };
}

/** The zones' fields every record needs: board-config.ts, malformedZones. */
function malformedZones(zones: unknown[]): string[] {
  const found: string[] = [];
  for (const zone of zones) {
    const z = (typeof zone === "object" && zone !== null ? zone : {}) as Record<string, unknown>;
    if (typeof z.zone_id !== "string" || !/^[a-z0-9][a-z0-9-]*$/.test(z.zone_id)) found.push("a kebab-case zone_id");
    else if (typeof z.name !== "string" || z.name === "") found.push("a name");
    else if (!["high", "medium", "low"].includes(String(z.risk))) found.push('a risk of "high", "medium" or "low"');
    else if (!["deny", "read-only", "open"].includes(String(z.default_policy))) found.push('a default_policy of "deny", "read-only" or "open"');
    else if (!Array.isArray(z.paths) || !z.paths.every((p) => typeof p === "string")) found.push("paths as a list of globs");
    else if (typeof z.owner !== "string") found.push("an owner");
  }
  return found;
}

/**
 * A settings write to a board, with a person's session: routes/board-config.ts. Undefined for
 * a request this module does not answer; `person` null for a request with a machine's key.
 */
export function settingsAnswer(
  context: Context,
  board: string,
  method: string,
  rest: string[],
  person: StubPerson | null,
  text: string | undefined,
): Queued | undefined {
  if (method !== "PUT" || rest.length !== 1) return undefined;
  const facts = context.facts(board);
  const body = parsed(text);
  if (body === null) return bad("body must be JSON");
  const owner = person?.role === "owner";
  switch (rest[0]) {
    // board-config.ts:353-359.
    case "mode": {
      if (!person) return { status: 403, body: { error: "The repository mode is a person’s decision — sign in to change it." } };
      if (!owner) return ownersOnly("The repository mode");
      if (body.mode !== "memory" && body.mode !== "governance") return bad('"mode" must be memory or governance');
      facts.config.mode = body.mode;
      return { body: { ok: true, mode: body.mode, chosen: true } };
    }
    // board-config.ts:416-426.
    case "failure-policy": {
      if (!person) return { status: 403, body: { error: "The failure policy is a person’s decision — sign in to change it." } };
      if (!owner) return ownersOnly("The failure policy");
      if (!["open", "closed", "reads", "journal"].includes(String(body.policy))) return bad('"policy" must be open, closed, reads or journal');
      facts.config.failure_policy = String(body.policy);
      return { body: { ok: true, policy: body.policy } };
    }
    // board-config.ts:467-588, without the GitHub App: no App is configured here.
    case "pr-policy": {
      if (!person) return { status: 403, body: { error: "The PR policy is a person’s decision — sign in to change it." } };
      if (!owner) return ownersOnly("The PR policy");
      if ("pr_open" in body) {
        if (typeof body.pr_open !== "boolean") return bad('"pr_open" must be a boolean');
        facts.config.pr_policy = body.pr_open ? "on" : "off";
      }
      if ("github_repo" in body) {
        const repo = String(body.github_repo ?? "");
        if (!/^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/.test(repo) || repo.split("/").some((s) => s === "." || s === "..")) {
          return bad('"github_repo" must be "owner/name" — and no segment may be "." or ".."');
        }
        facts.config.pr_repo = repo;
      }
      if ("credential" in body) {
        const name = String(body.credential ?? "");
        if (!/^CC_[A-Z0-9_]{1,64}$/.test(name)) {
          return bad('"credential" names a Worker secret binding (CC_*, e.g. CC_GITHUB_TOKEN) — never the secret itself');
        }
        if (name !== "CC_GITHUB_TOKEN" && name !== "CC_GITHUB_PR_TOKEN") {
          return bad(
            `"${name}" is not a pull-request credential binding. The ones that exist are: CC_GITHUB_TOKEN, CC_GITHUB_PR_TOKEN — any other CC_* secret this deployment holds is held for something else, and naming it here would spend it against GitHub.`,
          );
        }
        facts.config.pr_credential = name;
      }
      return {
        body: {
          ok: true,
          pr_open: facts.config.pr_policy === "on",
          github_repo: facts.config.pr_repo || null,
          credential: facts.config.pr_credential ?? "CC_GITHUB_TOKEN",
        },
      };
    }
    // board-config.ts:389-401 and proofs.ts:51-70.
    case "proof-config": {
      if (!person) return { status: 403, body: { error: "Where a verifier looks is a person’s decision — sign in to change it." } };
      if (!owner) return ownersOnly("Where a verifier looks");
      const urls = Array.isArray(body.urls) ? body.urls : [];
      if (urls.length > 5) return bad("at most 5 urls");
      for (const url of urls) {
        const u = url as Record<string, unknown>;
        if (typeof u.url !== "string" || !u.url.startsWith("https://")) return bad("each url must be https");
      }
      const config = {
        urls: urls as { label: string; url: string }[],
        notes: typeof body.notes === "string" ? body.notes : "",
        ci_required: Array.isArray(body.ci_required) ? (body.ci_required as string[]) : [],
      };
      facts.config.proof_config = config;
      return { body: { ok: true, ...config } };
    }
    // board-config.ts:293-330: the whole map, an owner's or one that loses nothing.
    case "zones": {
      const zones = Array.isArray(body.zones) ? body.zones : null;
      if (!zones) return bad('"zones" must be an array');
      const malformed = malformedZones(zones);
      if (malformed.length > 0) {
        return { status: 422, body: { ok: false, failures: malformed.map((m) => ({ field: "zones", message: `Not stored — every zone needs ${m}.` })) } };
      }
      if (person && !owner) {
        // board-config.ts:119-176, enforcementLosses, for one entry per zone.
        const strict = { open: 0, "read-only": 1, deny: 2 } as Record<string, number>;
        const risky = { low: 0, medium: 1, high: 2 } as Record<string, number>;
        const losses: string[] = [];
        for (const zone of facts.zones) {
          const row = zones.find((candidate) => (candidate as { zone_id: string }).zone_id === zone.zone_id) as BoardFacts["zones"][number] | undefined;
          if (!row) {
            losses.push(`${zone.zone_id} is gone from the map`);
            continue;
          }
          if ((strict[row.default_policy] ?? 0) < (strict[zone.default_policy] ?? 0)) {
            losses.push(`${zone.zone_id} drops from ${zone.default_policy} to ${JSON.stringify(row.default_policy)}`);
          }
          if ((risky[row.risk] ?? 0) < (risky[zone.risk] ?? 0)) losses.push(`${zone.zone_id} drops from ${zone.risk} risk to ${JSON.stringify(row.risk)}`);
          if (!zone.owner.toLowerCase().startsWith("todo@") && row.owner.toLowerCase() !== zone.owner.toLowerCase()) {
            losses.push(`${zone.zone_id} changes owner from ${zone.owner} to ${row.owner.toLowerCase()}`);
          }
          const dropped = zone.paths.filter((path) => !row.paths.includes(path));
          if (dropped.length > 0) losses.push(`${zone.zone_id} no longer covers ${dropped.join(", ")}`);
        }
        if (losses.length > 0) {
          return {
            status: 403,
            body: { error: `Reducing what this board enforces is an owner’s decision — ask an owner of this organization to save it (${losses.join("; ")}).` },
          };
        }
      }
      facts.zones.splice(0, facts.zones.length, ...(zones as BoardFacts["zones"]));
      return { body: { count: zones.length } };
    }
  }
  return undefined;
}

export type { Context as AdminContext };
