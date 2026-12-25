// An owner's administration (CC-41): the rows of the write table that change the board's
// settings and its copy of the zone map, its members and machines, confirm a pairing code and
// make an invite ticket or a connector, each with a person's session, once, never again, and
// the two lists that session reads. Against the stub board, as the board answers them.

import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { AdminReads } from "../../src/board/admin-reads.ts";
import { ADMIN_WRITES, identityUrl } from "../../src/board/admin-writes.ts";
import { BoardClient, type BoardCredential } from "../../src/board/client.ts";
import { type WriteAction, WRITES, Writes } from "../../src/board/writes.ts";
import { ADMIN_ACTIONS, MINT_ACTIONS } from "../../src/protocol/messages.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import { machineId, type StubPerson } from "../stub-board-admin.ts";
import { startStubBoard, stubZone } from "../stub-board.ts";

const KEY = "ccm_stubadmin0123456789abcdef";
const OWNER: StubPerson = { session: "session-owner-0123456789", user_id: "u-owner", email: "owner@example.com", role: "owner" };
const MEMBER: StubPerson = { session: "session-member-0123456789", user_id: "u-member", email: "member@example.com", role: "member" };
const people: StubPerson[] = [];
const stub = startStubBoard({ "pow/cc-app": KEY }, { people });
afterAll(() => stub.stop());
const board: BoardCredential = { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY };
const facts = stub.facts();
const signal = () => new AbortController().signal;

/** Every request any test's runtime sent, with its bearer. */
const everySent: { method: string; path: string; bearer: string | null }[] = [];

/** A runtime on the stub's loopback that remembers the bearer each request went with. */
function testRuntime() {
  let now = Date.parse("2026-12-25T10:00:00Z");
  const logged: string[] = [];
  const sent: { method: string; path: string; bearer: string | null }[] = [];
  const runtime: Runtime = {
    fetch: (url, init) => {
      const headers = new Headers(init?.headers);
      const request = {
        method: init?.method ?? "GET",
        path: new URL(String(url)).pathname,
        bearer: headers.get("authorization")?.replace(/^Bearer /, "") ?? null,
      };
      sent.push(request);
      everySent.push(request);
      return fetch(url, init);
    },
    now: () => now,
    monotonic: () => now,
    sleep,
    log: (message) => logged.push(message),
  };
  return { runtime, logged, sent, advance: (ms: number) => (now += ms) };
}

let clock: ReturnType<typeof testRuntime>;
let client: BoardClient;
/** Whose session the core holds: none, or one of the people, as CC-37's Sessions holds it. */
let signedIn: StubPerson | null;
/** The sessions the core was told to forget: the board answered 401 to each. */
let forgotten: string[];
let writes: Writes;
let reads: AdminReads;
/** Sends as dispatch does: with the session the core holds for the board's service, and what forgets it. */
const send = (credential: BoardCredential, action: WriteAction, fields: unknown, abort: AbortSignal) =>
  writes.send(credential, action, fields, abort, signedIn?.session, (session) => forgotten.push(session));
const read = (credential: BoardCredential, list: "members" | "machines", abort: AbortSignal) =>
  reads.read(credential, list, abort, signedIn?.session, (session) => forgotten.push(session));

beforeEach(() => {
  clock = testRuntime();
  client = new BoardClient(clock.runtime);
  writes = new Writes(clock.runtime, client);
  reads = new AdminReads(clock.runtime, client);
  forgotten = [];
  people.splice(0, people.length, { ...OWNER }, { ...MEMBER });
  signedIn = people[0]!;
  facts.config = { mode: null, failure_policy: null, pr_policy: null, pr_repo: null, pr_credential: null, proof_config: null };
  facts.zones.splice(
    0,
    facts.zones.length,
    stubZone({ zone_id: "core", name: "The core", owner: "owner@example.com", paths: ["core/**"] }),
    stubZone({ zone_id: "app", name: "The app", owner: "owner@example.com", paths: ["app/**", "tools/**"] }),
  );
  stub.machines.splice(0, stub.machines.length);
  stub.pairings.splice(0, stub.pairings.length);
});

/** The requests the stub received since `from` that were not reads. */
const writesSince = (from: number) => stub.requests.slice(from).filter((request) => request.method !== "GET");

describe("the table's rows of CC-41", () => {
  test("are pinned whole: each maps its fields to one request, with a person's session", () => {
    expect([...ADMIN_ACTIONS, ...MINT_ACTIONS] as string[]).toEqual(Object.keys(ADMIN_WRITES));
    for (const action of Object.keys(ADMIN_WRITES)) expect(Object.hasOwn(WRITES, action)).toBe(true);
    const named = { tenant: "pow", repo: "cc-app" };
    expect(ADMIN_WRITES["settings.mode"]({ mode: "governance" })).toEqual({
      method: "PUT", path: "mode", body: { mode: "governance" }, scope: "board", credential: "person",
    });
    expect(ADMIN_WRITES["settings.failure_policy"]({ policy: "reads" })).toEqual({
      method: "PUT", path: "failure-policy", body: { policy: "reads" }, scope: "board", credential: "person",
    });
    expect(ADMIN_WRITES["settings.pr_policy"]({ pr_open: true })).toEqual({
      method: "PUT", path: "pr-policy", body: { pr_open: true }, scope: "board", credential: "person",
    });
    expect(
      ADMIN_WRITES["settings.proof"]({
        add_url: { label: "Staging", url: "https://staging.example.com" },
        current: { urls: [{ label: "Docs", url: "https://docs.example.com" }], notes: "Look here.", ci_required: ["test"] },
      }),
    ).toEqual({
      method: "PUT",
      path: "proof-config",
      body: {
        urls: [
          { label: "Docs", url: "https://docs.example.com" },
          { label: "Staging", url: "https://staging.example.com" },
        ],
        notes: "Look here.",
        ci_required: ["test"],
      },
      scope: "board",
      credential: "person",
    });
    expect(
      ADMIN_WRITES["zones.edit"]({ zone: "core", risk: "high", remove_paths: ["core/**"], add_paths: ["core/src/**"], map: [{ zone_id: "core", paths: ["core/**"], name: "Core" }] }),
    ).toEqual({ method: "PUT", path: "zones", body: { zones: [{ zone_id: "core", paths: ["core/src/**"], name: "Core", risk: "high" }] }, scope: "board", credential: "person" });
    expect(ADMIN_WRITES["member.add"]({ ...named, email: "new@example.com", role: "member" })).toEqual({
      method: "POST", path: "members/pow", body: { email: "new@example.com", role: "member" }, scope: "identity", credential: "person",
    });
    expect(ADMIN_WRITES["member.role"]({ ...named, member: "u-1", role: "owner" })).toEqual({
      method: "PUT", path: "members/pow/u-1", body: { role: "owner" }, scope: "identity", credential: "person",
    });
    expect(ADMIN_WRITES["member.remove"]({ ...named, member: "u-1" })).toEqual({
      method: "DELETE", path: "members/pow/u-1", scope: "identity", credential: "person",
    });
    expect(ADMIN_WRITES["machine.revoke"]({ ...named, machine: "0123456789ab" })).toEqual({
      method: "DELETE", path: "machines/pow/cc-app/0123456789ab", scope: "identity", credential: "person",
    });
    expect(ADMIN_WRITES["pair.approve"]({ ...named, code: "ABCD-2345" })).toEqual({
      method: "POST", path: "pair/ABCD-2345/approve", body: named, scope: "identity", credential: "person",
    });
    expect(ADMIN_WRITES["pair.invite"]({ ...named, label: "Build Mac" })).toEqual({
      method: "POST", path: "pair/invite", body: { ...named, label: "Build Mac" }, scope: "identity", credential: "person",
    });
    expect(ADMIN_WRITES["pair.connector"]({ ...named, label: "Connector" })).toEqual({
      method: "POST", path: "pair/connector", body: { ...named, label: "Connector" }, scope: "identity", credential: "person",
    });
  });

  test("an identity route is the board's own, naming this board, and never another or /v1/mcp", () => {
    expect(identityUrl(board, "members/pow")).toBe(`${stub.base}/v1/members/pow`);
    expect(identityUrl(board, "machines/pow/cc-app/0123456789ab")).toBe(`${stub.base}/v1/machines/pow/cc-app/0123456789ab`);
    expect(identityUrl(board, "pair/ABCD-2345/approve")).toBe(`${stub.base}/v1/pair/ABCD-2345/approve`);
    for (const path of [
      "members/other",
      "members/pow/../x",
      "members/pow/u-1/extra",
      "machines/pow/other/0123456789ab",
      "machines/other/cc-app",
      "pair",
      "pair/../mcp/x",
      "pair/abcd-2345/approve",
      "mcp/ccm_x",
      "auth/session",
      "me",
    ]) {
      expect(() => identityUrl(board, path)).toThrow();
    }
  });

  test("fields that are not an action's, or change nothing, are not sent: nothing reaches the board", async () => {
    const from = stub.requests.length;
    for (const [action, fields] of [
      ["settings.mode", { mode: "chaos" }],
      ["settings.mode", { mode: "memory", extra: 1 }],
      ["settings.failure_policy", { policy: "never" }],
      ["settings.pr_policy", {}],
      ["settings.pr_policy", { pr_merge: true }],
      ["settings.pr_policy", { github_repo: "a/b/c" }],
      ["settings.pr_policy", { credential: "ghp_secret" }],
      ["settings.proof", { add_url: { label: "x", url: "http://plain.example.com" } }],
      ["zones.edit", { zone: "core" }],
      ["zones.edit", { zone: "../x", risk: "high" }],
      ["member.add", { email: "not an address", role: "member" }],
      ["member.role", { member: "../../mcp", role: "owner" }],
      ["member.remove", { member: "u/1" }],
      ["machine.revoke", { machine: "ccm_0123456789abcdef" }],
      ["pair.approve", { code: "abcd-2345" }],
      ["pair.approve", { code: "ABCD-2345/../x" }],
    ] as const) {
      await expect(send(board, action, fields, signal())).rejects.toThrow("not a write");
    }
    expect(stub.requests.length).toBe(from);
  });
});

describe("with no person signed in", () => {
  test("every row says to sign in, and sends nothing", async () => {
    signedIn = null;
    const from = stub.requests.length;
    const cases = [
      ["settings.mode", { mode: "governance" }, "Sign in to change pow/cc-app's settings"],
      ["settings.proof", { notes: "x" }, "Sign in to change pow/cc-app's settings"],
      ["zones.edit", { zone: "core", risk: "low" }, "Sign in to change pow/cc-app's zone map"],
      ["member.add", { email: "new@example.com", role: "member" }, "Sign in to change who belongs to pow"],
      ["machine.revoke", { machine: "0123456789ab" }, "Sign in to revoke a machine of pow/cc-app"],
      ["pair.approve", { code: "ABCD-2345" }, "Sign in to confirm a pairing code"],
      ["pair.invite", { label: "Build Mac" }, "Sign in to make an invite ticket for pow/cc-app"],
      ["pair.connector", { label: "Connector" }, "Sign in to make a connector for pow/cc-app"],
    ] as const;
    for (const [action, fields, words] of cases) {
      const outcome = await send(board, action, fields, signal());
      expect(outcome).toEqual({ status: "failed", sent: false, message: `${words}: this Mac's key cannot, so nothing was sent.` });
    }
    expect(stub.requests.length).toBe(from);
  });

  test("the lists say to sign in, and read nothing", async () => {
    signedIn = null;
    const from = stub.requests.length;
    expect(await read(board, "members", signal())).toEqual({
      board: "pow/cc-app", list: "members", status: "signed_out", message: "Sign in to see who belongs to pow: this Mac's key cannot.",
    });
    expect(await read(board, "machines", signal())).toEqual({
      board: "pow/cc-app", list: "machines", status: "signed_out", message: "Sign in to see the machines paired with pow/cc-app: this Mac's key cannot.",
    });
    expect(stub.requests.length).toBe(from);
  });

  // CC-37: a session the board no longer takes is forgotten, as for a decision made as the person.
  test("a session the board answers 401 is forgotten, and its words never carry it", async () => {
    const revoked = "session-revoked-0123456789";
    signedIn = { ...OWNER, session: revoked };
    const write = await send(board, "member.add", { email: "new@example.com", role: "member" }, signal());
    expect(write).toEqual({ status: "refused", http: 401, message: "Sign in first." });
    const listed = await read(board, "members", signal());
    expect(listed).toEqual({ board: "pow/cc-app", list: "members", status: "refused", http: 401, message: "Sign in first." });
    expect(forgotten).toEqual([revoked, revoked]);
    expect(JSON.stringify([write, listed, clock.logged])).not.toContain(revoked);
  });
});

describe("an owner's settings", () => {
  test("the mode and the failure policy are each one PUT with the session, never the key", async () => {
    const from = clock.sent.length;
    expect(await send(board, "settings.mode", { mode: "governance" }, signal())).toEqual({ status: "done" });
    expect(await send(board, "settings.failure_policy", { policy: "reads" }, signal())).toEqual({ status: "done" });
    expect(facts.config.mode).toBe("governance");
    expect(facts.config.failure_policy).toBe("reads");
    expect(clock.sent.slice(from)).toEqual([
      { method: "PUT", path: "/v1/pow/cc-app/mode", bearer: OWNER.session },
      { method: "PUT", path: "/v1/pow/cc-app/failure-policy", bearer: OWNER.session },
    ]);
    expect(clock.logged.slice(-2)).toEqual([
      "write pow/cc-app: settings.mode, done, 0 ms",
      "write pow/cc-app: settings.failure_policy, done, 0 ms",
    ]);
  });

  test("the PR policy sends only what changed", async () => {
    facts.config.pr_repo = "pow/cc-app";
    const from = stub.requests.length;
    expect(await send(board, "settings.pr_policy", { pr_open: true }, signal())).toEqual({ status: "done" });
    const [sent] = writesSince(from);
    expect(JSON.parse(sent?.body ?? "")).toEqual({ pr_open: true });
    expect(facts.config.pr_policy).toBe("on");
    expect(facts.config.pr_repo).toBe("pow/cc-app");
  });

  test("the proof settings read the board's copy with the key first, and keep every address the change does not name", async () => {
    facts.config.proof_config = { urls: [{ label: "Docs", url: "https://docs.example.com/a?token=kept" }], notes: "Old", ci_required: ["test"] };
    const from = clock.sent.length;
    const fromRequests = stub.requests.length;
    expect(await send(board, "settings.proof", { add_url: { label: "Staging", url: "https://staging.example.com" } }, signal())).toEqual({
      status: "done",
    });
    expect(clock.sent.slice(from)).toEqual([
      { method: "GET", path: "/v1/pow/cc-app/proof-config", bearer: KEY },
      { method: "PUT", path: "/v1/pow/cc-app/proof-config", bearer: OWNER.session },
    ]);
    expect(JSON.parse(writesSince(fromRequests)[0]?.body ?? "")).toEqual({
      urls: [
        { label: "Docs", url: "https://docs.example.com/a?token=kept" },
        { label: "Staging", url: "https://staging.example.com" },
      ],
      notes: "Old",
      ci_required: ["test"],
    });
    expect(await send(board, "settings.proof", { remove_url: "Docs", notes: "New" }, signal())).toEqual({ status: "done" });
    expect(facts.config.proof_config).toEqual({ urls: [{ label: "Staging", url: "https://staging.example.com" }], notes: "New", ci_required: ["test"] });
  });

  test("the zone map is read first and sent whole, with the one zone changed and every other kept", async () => {
    const before = structuredClone(facts.zones[1]);
    const from = stub.requests.length;
    expect(await send(board, "zones.edit", { zone: "core", risk: "high", add_paths: ["core/src/**"], remove_paths: ["core/**"] }, signal())).toEqual({
      status: "done",
    });
    const sent = writesSince(from);
    expect(sent).toHaveLength(1);
    expect(sent[0]?.path).toBe("/v1/pow/cc-app/zones");
    expect(facts.zones[0]).toMatchObject({ zone_id: "core", risk: "high", paths: ["core/src/**"], name: "The core" });
    expect(facts.zones[1]).toEqual(before!);
  });

  test("a zone change that changes nothing, or names a zone the map no longer holds, sends nothing", async () => {
    const from = stub.requests.length;
    expect(await send(board, "zones.edit", { zone: "core", add_paths: ["core/**"] }, signal())).toEqual({
      status: "failed", sent: false, message: "pow/cc-app's zone map already holds that, so nothing was sent.",
    });
    expect(await send(board, "zones.edit", { zone: "gone", risk: "low" }, signal())).toEqual({
      status: "failed", sent: false, message: "pow/cc-app's zone map holds no zone gone now, so nothing was sent.",
    });
    expect(writesSince(from)).toHaveLength(0);
  });
});

describe("the board's refusal", () => {
  test("to a member who is not an owner is its own 403 sentence, word for word", async () => {
    signedIn = people[1]!;
    const cases = [
      ["settings.mode", { mode: "memory" }, "The repository mode is an owner’s decision — ask an owner of this organization."],
      ["settings.failure_policy", { policy: "closed" }, "The failure policy is an owner’s decision — ask an owner of this organization."],
      ["settings.pr_policy", { pr_open: false }, "The PR policy is an owner’s decision — ask an owner of this organization."],
      ["settings.proof", { notes: "x" }, "Where a verifier looks is an owner’s decision — ask an owner of this organization."],
      ["member.add", { email: "new@example.com", role: "member" }, "Adding a member is an owner’s decision — ask an owner of this organization."],
      ["member.role", { member: "u-owner", role: "member" }, "Changing a member’s role is an owner’s decision — ask an owner of this organization."],
      ["member.remove", { member: "u-owner" }, "Removing a member is an owner’s decision — ask an owner of this organization."],
    ] as const;
    for (const [action, fields, words] of cases) {
      const from = stub.requests.length;
      expect(await send(board, action, fields, signal())).toEqual({ status: "refused", http: 403, message: words });
      expect(writesSince(from)).toHaveLength(1);
    }
    expect(facts.config.mode).toBeNull();
  });

  test("a zone change a member makes is the board's to take when it loosens nothing, and refused in its words when it does", async () => {
    signedIn = people[1]!;
    expect(await send(board, "zones.edit", { zone: "core", add_paths: ["core/test/**"] }, signal())).toEqual({ status: "done" });
    expect(await send(board, "zones.edit", { zone: "core", owner: "member@example.com", risk: "low" }, signal())).toEqual({
      status: "refused",
      http: 403,
      message:
        "Reducing what this board enforces is an owner’s decision — ask an owner of this organization to save it " +
        "(core drops from medium risk to \"low\"; core changes owner from owner@example.com to member@example.com).",
    });
  });

  test("the last owner stays one, in the board's 422 sentence", async () => {
    people.splice(1, 1);
    people.push({ ...MEMBER });
    expect(await send(board, "member.role", { member: "u-owner", role: "member" }, signal())).toEqual({
      status: "refused",
      http: 422,
      message:
        "The last owner cannot stop being one — nobody would be left who can add members or change this organization’s settings. Make somebody else an owner first.",
    });
  });

  test("a 5xx is failed, sent, and never sent again", async () => {
    stub.next("/v1/members/pow", { status: 503, body: { error: "down" } }, undefined, "POST");
    const from = stub.requests.length;
    const outcome = await send(board, "member.add", { email: "new@example.com", role: "member" }, signal());
    expect(outcome).toMatchObject({ status: "failed", sent: true });
    expect(writesSince(from)).toHaveLength(1);
  });

  test("an admin write counts against the board's budget, and none is sent once it is spent", async () => {
    while (client.spend(board)) {
      // Spend the minute's budget.
    }
    const from = stub.requests.length;
    const outcome = await send(board, "settings.mode", { mode: "memory" }, signal());
    expect(outcome.status).toBe("over_budget");
    expect(stub.requests.length).toBe(from);
  });
});

describe("members", () => {
  test("added, already in, a role changed, and removed with the machines they paired", async () => {
    expect(await send(board, "member.add", { email: "New@Example.com", role: "member" }, signal())).toEqual({ status: "done" });
    expect(people.map((person) => person.email)).toContain("new@example.com");
    expect(await send(board, "member.add", { email: "member@example.com", role: "owner" }, signal())).toEqual({
      status: "done",
      note: "member@example.com is already a member here, so nothing changed.",
    });
    expect(await send(board, "member.role", { member: "u-member", role: "owner" }, signal())).toEqual({ status: "done" });
    expect(people.find((person) => person.user_id === "u-member")?.role).toBe("owner");
    stub.machines.push(
      { key: "ccm_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", tenant: "pow", repo: "cc-app", label: "Laptop", revoked: false, paired_by: "u-member" },
      { key: "ccm_bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", tenant: "pow", repo: "cc-app", label: "Desk", revoked: false, paired_by: "u-member" },
    );
    expect(await send(board, "member.remove", { member: "u-member" }, signal())).toEqual({
      status: "done",
      note: "The board revoked the 2 machines they paired with it.",
    });
    expect(stub.machines.every((machine) => machine.revoked)).toBe(true);
  });

  test("the list reads with the session, and names each member's role", async () => {
    const from = clock.sent.length;
    const listed = await read(board, "members", signal());
    expect(listed).toEqual({
      board: "pow/cc-app",
      list: "members",
      status: "read",
      members: {
        rows: [
          { user_id: "u-owner", email: "owner@example.com", role: "owner", joined: "2026-12-01T09:00:00.000Z" },
          { user_id: "u-member", email: "member@example.com", role: "member", joined: "2026-12-01T09:00:00.000Z" },
        ],
        left_out: 0,
      },
      seats: 2,
    });
    expect(clock.sent.slice(from)).toEqual([{ method: "GET", path: "/v1/members/pow", bearer: OWNER.session }]);
  });

  test("a list the board refuses is its words, and one it answers in another shape fails", async () => {
    stub.next("/v1/members/pow", { status: 404, body: { error: "No such board." } });
    expect(await read(board, "members", signal())).toEqual({
      board: "pow/cc-app", list: "members", status: "refused", http: 404, message: "No such board.",
    });
    stub.next("/v1/members/pow", { body: { people: [] } });
    expect(await read(board, "members", signal())).toMatchObject({ status: "failed" });
  });
});

describe("machines", () => {
  test("listed by the id the board gives, never the key, without the revoked, and revoked by that id", async () => {
    stub.machines.push(
      { key: "ccm_cccccccccccccccccccccccccccccccc", tenant: "pow", repo: "cc-app", label: "Build Mac", revoked: false, paired_by: "u-owner", paired_at: "2026-12-20T09:00:00.000Z" },
      { key: "ccm_dddddddddddddddddddddddddddddddd", tenant: "pow", repo: "cc-app", label: "Old", revoked: true, paired_by: "u-owner" },
      { key: "ccm_eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee", tenant: "pow", repo: "other", label: "Elsewhere", revoked: false },
    );
    const listed = await read(board, "machines", signal());
    const id = machineId("ccm_cccccccccccccccccccccccccccccccc");
    expect(listed).toEqual({
      board: "pow/cc-app",
      list: "machines",
      status: "read",
      machines: { rows: [{ id, label: "Build Mac", paired_by: "u-owner", paired_at: "2026-12-20T09:00:00.000Z" }], left_out: 0 },
    });
    expect(JSON.stringify(listed)).not.toContain("ccm_");
    expect(await send(board, "machine.revoke", { machine: id }, signal())).toEqual({ status: "done" });
    expect(stub.machines[0]?.revoked).toBe(true);
    expect(await send(board, "machine.revoke", { machine: "0123456789ab" }, signal())).toEqual({
      status: "refused", http: 404, message: "No such machine.",
    });
  });

  test("another person's machine is an owner's to revoke, in the board's words", async () => {
    stub.machines.push({ key: "ccm_ffffffffffffffffffffffffffffffff", tenant: "pow", repo: "cc-app", label: "Owner's", revoked: false, paired_by: "u-owner" });
    signedIn = people[1]!;
    expect(await send(board, "machine.revoke", { machine: machineId("ccm_ffffffffffffffffffffffffffffffff") }, signal())).toEqual({
      status: "refused",
      http: 403,
      message: "Revoking a machine somebody else paired is an owner’s decision — ask an owner of this organization.",
    });
  });
});

describe("a pairing code, a ticket and a connector", () => {
  /** A code the stub gave, as POST /v1/pair gives one to a machine. */
  async function code(): Promise<string> {
    const response = await fetch(`${stub.base}/v1/pair`, { method: "POST", body: JSON.stringify({ label: "Laptop" }) });
    return ((await response.json()) as { code: string }).code;
  }

  test("a code confirmed into the board once; again, it is the board's 422 sentence", async () => {
    const given = await code();
    const from = clock.sent.length;
    expect(await send(board, "pair.approve", { code: given }, signal())).toEqual({ status: "done" });
    expect(stub.pairings.at(-1)?.approved).toEqual({ tenant: "pow", repo: "cc-app" });
    expect(clock.sent.slice(from)).toEqual([{ method: "POST", path: `/v1/pair/${given}/approve`, bearer: OWNER.session }]);
    expect(await send(board, "pair.approve", { code: given }, signal())).toEqual({
      status: "refused", http: 422, message: "That code was already confirmed.",
    });
    expect(await send(board, "pair.approve", { code: "ZZZZ-9999" }, signal())).toEqual({
      status: "refused", http: 422, message: "That code is not one this board is waiting for. Check it, or start again in your editor.",
    });
  });

  test("a ticket and a connector come back in the outcome alone: the log names neither", async () => {
    const ticket = await send(board, "pair.invite", { label: "Build Mac" }, signal());
    expect(ticket).toMatchObject({ status: "done", minted: { ticket: expect.stringMatching(/^pair_[0-9a-f]{32}$/) } });
    const connector = await send(board, "pair.connector", { label: "Connector" }, signal());
    expect(connector).toMatchObject({ status: "done", minted: { url: expect.stringMatching(new RegExp(`^${stub.base}/v1/mcp/ccm_[0-9a-f]{32}$`)) } });
    expect(stub.machines.at(-1)?.label).toBe("Connector");
    for (const line of clock.logged) {
      expect(line).not.toContain("pair_");
      expect(line).not.toContain("ccm_");
    }
    expect(clock.logged.slice(-2)).toEqual(["write pow/cc-app: pair.invite, done, 0 ms", "write pow/cc-app: pair.connector, done, 0 ms"]);
  });

  test("a ticket the board answers in another shape is not a ticket", async () => {
    stub.next("/v1/pair/invite", { status: 201, body: { ok: true, ticket: "not-a-ticket", expires_at: "soon" } });
    expect(await send(board, "pair.invite", { label: "x" }, signal())).toMatchObject({ status: "failed", sent: true });
  });
});

describe("after every test above", () => {
  test("no identity route and no write got the key, and nothing reached /v1/mcp", () => {
    expect(everySent.length).toBeGreaterThan(20);
    for (const request of everySent) {
      expect(request.path === "/v1/mcp" || request.path.startsWith("/v1/mcp/")).toBe(false);
      if (request.method !== "GET" || !request.path.startsWith("/v1/pow/cc-app/")) expect(request.bearer).not.toBe(KEY);
      else expect(request.bearer).toBe(KEY);
    }
  });
});
