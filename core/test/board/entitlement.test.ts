// The organization's plan (CC-42): GET /v1/<tenant>/<repo>/entitlement, which the board shows
// a person and refuses a machine's key on purpose (D-10), read with the person's session alone
// and, with none, not at all. Against the stub board, as the board answers it, and through the
// protocol, as protocol/fixtures/admin/ gives it to the app.

import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { AdminReads, entitlementFrom } from "../../src/board/admin-reads.ts";
import { BoardClient, type BoardCredential } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { ENTITLEMENT_ROWS, ENTITLEMENT_TEXT, MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import type { StubPerson } from "../stub-board-admin.ts";
import { ENTITLEMENT_REFUSAL, startStubBoard } from "../stub-board.ts";

const EXAMPLES = join(import.meta.dir, "..", "..", "protocol", "fixtures", "admin");
const example = (name: string) => JSON.parse(readFileSync(join(EXAMPLES, `${name}.json`), "utf8"));
const KEY = "ccm_stubplan0123456789abcdef";
const OWNER: StubPerson = { session: "session-plan-owner-0123456789", user_id: "u-owner", email: "owner@example.com", role: "owner" };
const MEMBER: StubPerson = { session: "session-plan-member-0123456789", user_id: "u-member", email: "member@example.com", role: "member" };
const people: StubPerson[] = [{ ...OWNER }, { ...MEMBER }];
const stub = startStubBoard({ "pow/cc-app": KEY }, { people });
afterAll(() => stub.stop());
const board: BoardCredential = { tenant: "pow", repo: "cc-app", base: stub.base, key: KEY };
const facts = stub.facts();
const PATH = "/v1/pow/cc-app/entitlement";

/** Every request any runtime here sent, with its bearer. */
const everySent: { method: string; path: string; bearer: string | null }[] = [];

function testRuntime(): Runtime {
  return {
    fetch: (url, init) => {
      const headers = new Headers(init?.headers);
      everySent.push({
        method: init?.method ?? "GET",
        path: new URL(String(url)).pathname,
        bearer: headers.get("authorization")?.replace(/^Bearer /, "") ?? null,
      });
      return fetch(url, init);
    },
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep,
    log: () => {},
  };
}

let reads: AdminReads;
let signedIn: StubPerson | null;
let forgotten: string[];
const read = () => reads.read(board, "entitlement", new AbortController().signal, signedIn?.session, (session) => forgotten.push(session));

beforeEach(() => {
  const runtime = testRuntime();
  reads = new AdminReads(runtime, new BoardClient(runtime));
  signedIn = people[0]!;
  forgotten = [];
  facts.plan = null;
});

describe("the board", () => {
  test("refuses the plan to this Mac's key, on purpose, in its own words", async () => {
    const response = await fetch(`${stub.base}${PATH}`, { headers: { authorization: `Bearer ${KEY}`, "cc-protocol": "1" } });
    expect(response.status).toBe(403);
    expect(await response.json()).toEqual({ error: ENTITLEMENT_REFUSAL });
  });
});

describe("with no person signed in", () => {
  test("the plan says to sign in, and nothing is sent", async () => {
    signedIn = null;
    const from = stub.requests.length;
    const sent = everySent.length;
    expect(await read()).toEqual({
      board: "pow/cc-app",
      list: "entitlement",
      status: "signed_out",
      message: "Sign in to see pow's plan: the board shows it to a person, never to this Mac's key.",
    });
    expect(stub.requests.length).toBe(from);
    expect(everySent.length).toBe(sent);
  });
});

describe("with a person's session", () => {
  test("an organization that never paid reads as Solo mode, every capability of the Team plan closed, and no notice", async () => {
    const sent = everySent.length;
    expect(await read()).toEqual({
      board: "pow/cc-app",
      list: "entitlement",
      status: "read",
      entitlement: {
        plan: "solo",
        team: {
          rows: [
            { capability: "members-past-the-first", open: false },
            { capability: "cross-person-approvals", open: false },
            { capability: "audit-across-people", open: false },
            { capability: "required-check", open: false },
          ],
          left_out: 0,
        },
        free: {
          rows: ["board", "cycle-start", "grant-issue", "layer-2-enforcement", "layer-3-advisory", "agent-to-human-approvals", "audit-record"],
          left_out: 0,
        },
      },
    });
    expect(everySent.slice(sent)).toEqual([{ method: "GET", path: PATH, bearer: OWNER.session }]);
  });

  test("the Team plan opens each capability; a member reads it as an owner does", async () => {
    facts.plan = "team";
    signedIn = people[1]!;
    const outcome = await read();
    expect(outcome).toMatchObject({ status: "read", entitlement: { plan: "team" } });
    if (outcome.status !== "read" || outcome.list !== "entitlement") throw new Error("not read");
    expect(outcome.entitlement.team.rows.every((row) => row.open)).toBe(true);
    expect(outcome.entitlement.notice).toBeUndefined();
  });

  test("a lapse closes them again and carries the board's notice, word for word", async () => {
    facts.plan = "lapsed";
    const outcome = await read();
    if (outcome.status !== "read" || outcome.list !== "entitlement") throw new Error("not read");
    expect(outcome.entitlement.plan).toBe("lapsed");
    expect(outcome.entitlement.team.rows.some((row) => row.open)).toBe(false);
    expect(outcome.entitlement.notice?.headline).toBe("The Team plan on this organization has lapsed.");
    expect(outcome.entitlement.notice?.action).toBe(
      "Renew the Team plan to reopen them. Your tasks, specs, decisions, playbooks and audit records stay exactly where they are.",
    );
  });

  test("a session the board no longer takes is forgotten, and its words never carry it", async () => {
    const revoked = "session-plan-revoked-0123456789";
    signedIn = { ...OWNER, session: revoked };
    const outcome = await read();
    expect(outcome).toEqual({ board: "pow/cc-app", list: "entitlement", status: "refused", http: 401, message: "That session is not valid any more. Sign in again." });
    expect(forgotten).toEqual([revoked]);
    expect(JSON.stringify(outcome)).not.toContain(revoked);
  });

  test("a refusal is the board's words, and an answer in another shape, or a plan this app does not know, fails", async () => {
    stub.next(PATH, { status: 403, body: { error: ENTITLEMENT_REFUSAL } });
    expect(await read()).toEqual({ board: "pow/cc-app", list: "entitlement", status: "refused", http: 403, message: ENTITLEMENT_REFUSAL });
    for (const body of [{ plan: "enterprise", team: {}, free: [] }, { plan: "team" }, ["solo"]]) {
      stub.next(PATH, { body });
      expect(await read()).toEqual({
        board: "pow/cc-app",
        list: "entitlement",
        status: "failed",
        message: `${new URL(stub.base).host} answered the plan in a shape this app cannot read.`,
      });
    }
    expect(forgotten).toEqual([]);
  });
});

describe("the board's answer, cut to the protocol's", () => {
  test("capabilities and free surfaces at their rows and lengths, a key in them redacted, and a notice kept only whole", () => {
    const key = "ccm_0123456789abcdef0123456789abcdef";
    const cut = entitlementFrom({
      plan: "lapsed",
      team: {
        ...Object.fromEntries(Array.from({ length: ENTITLEMENT_ROWS.team + 2 }, (_, i) => [`capability-${i}-${"x".repeat(ENTITLEMENT_TEXT.name)}`, i % 2 === 0])),
        "not-a-verdict": "yes",
      },
      free: [...Array.from({ length: ENTITLEMENT_ROWS.free + 1 }, (_, i) => `surface-${i}`), 7, ""],
      notice: { headline: `Lapsed: ${key}`, changed: "x".repeat(ENTITLEMENT_TEXT.notice + 10), unchanged: "Solo keeps working.", action: "Renew." },
    });
    expect(cut?.team.rows).toHaveLength(ENTITLEMENT_ROWS.team);
    expect(cut?.team.left_out).toBe(2);
    expect(cut?.team.rows[0]?.capability).toHaveLength(ENTITLEMENT_TEXT.name);
    expect(cut?.free.rows).toHaveLength(ENTITLEMENT_ROWS.free);
    expect(cut?.free.left_out).toBe(1);
    expect(cut?.notice?.headline).toBe("Lapsed: ccm_[redacted]");
    expect(cut?.notice?.changed).toHaveLength(ENTITLEMENT_TEXT.notice);
    expect(entitlementFrom({ plan: "lapsed", team: {}, notice: { headline: "Only a headline." } })).toEqual({
      plan: "lapsed",
      team: { rows: [], left_out: 0 },
      free: { rows: [], left_out: 0 },
    });
    expect(entitlementFrom({ plan: "solo", team: [] })).toBeNull();
  });
});

describe("through the protocol", () => {
  const line = (value: unknown) => JSON.stringify(value);
  async function core(signed: string | null) {
    const runtime = testRuntime();
    const client = new BoardClient(runtime);
    const registry = new Registry(client, runtime);
    const made = new Core(runtime, client, registry, undefined, undefined, undefined, undefined, undefined, undefined, new AdminReads(runtime, client));
    await made.handle(line({ id: 1, method: "boards.set", params: { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] } }));
    if (signed !== null) await made.handle(line({ id: 2, method: "session.set", params: { sessions: [{ base: stub.base, token: signed }] } }));
    return made;
  }

  test("signed out, admin.read of the plan is the example's answer, and nothing is sent", async () => {
    const made = await core(null);
    const from = stub.requests.length;
    const request = example("admin.read.request.entitlement");
    expect(await made.handle(line(request))).toEqual({ id: request.id, result: example("admin.read.result.entitlement-signed-out").result });
    expect(stub.requests.length).toBe(from);
    made.abortAll();
  });

  test("signed in, the plan the board holds, each answer the example's and a message of its type", async () => {
    const made = await core(OWNER.session);
    const request = example("admin.read.request.entitlement");
    for (const [plan, name] of [
      ["team", "admin.read.result.entitlement"],
      ["lapsed", "admin.read.result.entitlement-lapsed"],
    ] as const) {
      facts.plan = plan;
      const answer = await made.handle(line(request));
      expect(problems(MESSAGE_TYPES["admin.read.result"]!, answer)).toEqual([]);
      expect(answer).toEqual({ id: request.id, result: example(name).result });
    }
    made.abortAll();
  });
});

describe("after every test above", () => {
  test("the plan was never asked for with this Mac's key, but by the board's own test of its refusal", () => {
    const asked = everySent.filter((request) => request.path === PATH);
    expect(asked.length).toBeGreaterThan(5);
    for (const request of asked) expect(request.bearer).not.toBe(KEY);
  });
});
