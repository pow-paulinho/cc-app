// Who the signed-in person is, and a project or a repository made as them (CC-75), against the
// stub board: account.read's GET /v1/me with the person's session, at most once in 30 seconds,
// and account.write's POST /v1/projects and POST /v1/projects/<project>/repos, each sent once,
// one at a time with the writes to a board, with the board's refusals in its words. In this
// process, on a clock the test moves. The last test holds every request these tests sent.

import { afterAll, describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { ACCOUNT, meFrom } from "../../src/auth/account.ts";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { ACCOUNT_ROWS, MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import { PROJECTS_PER_MINUTE, slugify } from "../stub-board-account.ts";
import { type StubBoard, startStubBoard, stubRequest, stubZone } from "../stub-board.ts";
import { fetchError, TestClock, testRuntime } from "../test-clock.ts";

const KEY = "ccm_0123456789abcdef0123456789abcdef";
const EMAIL = "owner@example.com";
const START = Date.parse("2026-12-27T09:00:00.000Z");

/** Every request each test sent. */
const everySent: Array<{ method: string; path: string }> = [];
const stubs: StubBoard[] = [];
afterAll(() => {
  for (const stub of stubs) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A core in this process whose fetch the stub answers, on a clock the test moves, the stub's clock too. */
function accountCore() {
  const clock = new TestClock(START);
  const stub = startStubBoard({ "pow/cc-app": KEY }, { now: () => clock.now });
  stubs.push(stub);
  const { runtime, sent, logged, hold, fail, reset } = testRuntime(clock, stub);
  const client = new BoardClient(runtime);
  const core = new Core(runtime, client, new Registry(client, runtime));
  let id = 0;
  const answers: Answer[] = [];
  /** One request, answered: every answer must fit the protocol's schema for it. */
  const call = async (method: string, params: unknown, timeout_ms = 20_000): Promise<Answer> => {
    const answer = (await core.handle(JSON.stringify({ id: ++id, method, params, timeout_ms }))) as Answer;
    const type = answer.error ? "error" : `${method}.result`;
    expect(problems(MESSAGE_TYPES[type]!, answer)).toEqual([]);
    answers.push(answer);
    return answer;
  };
  /** Signs `email` in with a code, and hands the core the session, as the app does. */
  const signIn = async (email = EMAIL) => {
    await call("auth.code", { base: stub.base, email });
    const verified = (await call("auth.verify", { base: stub.base, email, code: stub.code(email) ?? "" })).result;
    expect(verified.status).toBe("signed_in");
    await call("session.set", { sessions: [{ base: stub.base, token: verified.token }] });
    return verified.token as string;
  };
  const read = async () => (await call("account.read", { base: stub.base }, 15_000)).result;
  const write = async (action: string, fields: Record<string, string>) => (await call("account.write", { base: stub.base, action, fields })).result;
  /** The requests sent to the account's routes, as `METHOD path`. */
  const accountSent = () =>
    sent.filter(({ path }) => path === "/v1/me" || path.startsWith("/v1/projects")).map(({ method, path }) => `${method} ${path}`);
  return {
    clock,
    stub,
    core,
    call,
    signIn,
    read,
    write,
    sent,
    accountSent,
    logged,
    hold,
    fail,
    reset,
    /** Checked by each test at its end: no answer but auth.verify's and no log line carries a session, an address or a name. */
    done() {
      everySent.push(...sent);
      const tokens = stub.sessions.map((session) => session.token);
      for (const answer of answers) {
        if (answer.result?.status === "signed_in") continue;
        for (const token of tokens) expect(JSON.stringify(answer)).not.toContain(token);
      }
      for (const line of logged) {
        for (const token of tokens) expect(line).not.toContain(token);
        expect(line).not.toContain("@");
        expect(line).not.toMatch(/Acme|acme|Web App|web-app/);
      }
    },
  };
}

describe("account.read: who the person is, with their session", () => {
  test("it reads GET /v1/me once with the session, and answers the person's projects, their role in each and its repositories", async () => {
    const t = accountCore();
    await t.signIn();
    expect(await t.read()).toEqual({
      status: "read",
      email: EMAIL,
      projects: { rows: [{ id: "pow", name: "pow", role: "owner", repos: { rows: [{ id: "cc-app", name: "cc-app" }], left_out: 0 } }], left_out: 0 },
      read_at: new Date(START).toISOString(),
    });
    expect(t.accountSent()).toEqual(["GET /v1/me"]);
    // With the session as a bearer, and the protocol's header; the machine's key goes nowhere here.
    const me = t.stub.requests.filter((request) => request.path === "/v1/me");
    expect(me.map((request) => [request.authorized, request.protocol])).toEqual([[true, "1"]]);
    expect(t.logged.filter((line) => line.startsWith("account:"))).toEqual(["account: " + new URL(t.stub.base).host + " read, 1 projects, 0 ms"]);
    t.done();
  });

  test("within 30 seconds the core answers the last read again and sends nothing; after them it reads again", async () => {
    const t = accountCore();
    await t.signIn();
    const first = await t.read();
    expect(await t.read()).toEqual(first);
    await t.clock.advance(ACCOUNT.readFloorMs - 1);
    // A project made in the console meanwhile is not seen before the 30 seconds are over.
    t.stub.users[0]!.orgs.acme = "member";
    t.stub.projects.push({ id: "acme", name: "Acme", created_at: "2026-12-26T09:00:00.000Z", created_by: "U-2", repos: [] });
    expect(await t.read()).toEqual(first);
    expect(t.accountSent()).toEqual(["GET /v1/me"]);
    await t.clock.advance(1);
    const again = await t.read();
    expect(t.accountSent()).toEqual(["GET /v1/me", "GET /v1/me"]);
    expect(again.projects.rows.map((project: { id: string; role: string }) => [project.id, project.role])).toEqual([
      ["pow", "owner"],
      ["acme", "member"],
    ]);
    expect(again.read_at).toBe(new Date(START + ACCOUNT.readFloorMs).toISOString());
    t.done();
  });

  test("two reads at once send one request, and both get its answer", async () => {
    const t = accountCore();
    await t.signIn();
    const release = t.hold("/v1/me");
    const both = Promise.all([t.read(), t.read()]);
    await t.clock.settle();
    await release();
    const [one, two] = await both;
    expect(one).toEqual(two);
    expect(one.status).toBe("read");
    expect(t.accountSent()).toEqual(["GET /v1/me"]);
    t.done();
  });

  test("with no session held, nothing is sent: signed_out, and the writes fail unsent", async () => {
    const t = accountCore();
    const host = new URL(t.stub.base).host;
    expect(await t.read()).toEqual({ status: "signed_out", message: `This Mac is not signed in at ${host}.` });
    // The core holds the board's key, which never goes to these routes.
    await t.call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: t.stub.base, key: KEY }] });
    expect(await t.write("project.create", { name: "Acme Labs" })).toEqual({
      action: "project.create",
      status: "failed",
      sent: false,
      message: `This Mac is not signed in at ${host}, so nothing was sent.`,
    });
    expect(await t.write("project.repo", { project: "pow", repo: "web" })).toMatchObject({ status: "failed", sent: false });
    expect(t.accountSent()).toEqual([]);
    t.done();
  });

  test("a 401 means the board no longer takes the session: the core forgets it, and says so", async () => {
    const t = accountCore();
    await t.signIn();
    t.stub.endSessions(EMAIL);
    const host = new URL(t.stub.base).host;
    expect(await t.read()).toEqual({
      status: "signed_out",
      message: `${host} no longer takes this Mac's session: it was revoked, or it expired. It said: Sign in first.`,
    });
    // Forgotten: the next read, and a list of sessions, send nothing.
    expect(await t.read()).toEqual({ status: "signed_out", message: `This Mac is not signed in at ${host}.` });
    expect((await t.call("session.list", { base: t.stub.base })).result).toEqual({ status: "signed_out", message: `This Mac is not signed in at ${host}.` });
    expect(t.accountSent()).toEqual(["GET /v1/me"]);
    t.done();
  });

  test("a session handed over anew reads at once: the last read was another session's", async () => {
    const t = accountCore();
    await t.signIn();
    await t.read();
    t.stub.users.push({ email: "rita@example.com", orgs: { pow: "member" } });
    await t.signIn("rita@example.com");
    const read = await t.read();
    expect(read.email).toBe("rita@example.com");
    expect(read.projects.rows[0].role).toBe("member");
    expect(t.accountSent()).toEqual(["GET /v1/me", "GET /v1/me"]);
    t.done();
  });

  test("a 5xx, no answer, a sign-in in front of the board and a refusal each say so, and nothing is sent again", async () => {
    const t = accountCore();
    await t.signIn();
    const host = new URL(t.stub.base).host;
    t.stub.next("/v1/me", { status: 503, body: { error: "down" } });
    expect(await t.read()).toEqual({ status: "failed", message: `${host} answered 503, and nothing was sent again.` });
    await t.clock.advance(ACCOUNT.readFloorMs);
    t.fail("/v1/me", "GET", fetchError("ECONNREFUSED"));
    expect((await t.read()).status).toBe("failed");
    await t.clock.advance(ACCOUNT.readFloorMs);
    t.stub.next("/v1/me", { text: "<!doctype html><title>Sign in</title>", noProtocolHeader: true });
    expect((await t.read()).status).toBe("failed");
    await t.clock.advance(ACCOUNT.readFloorMs);
    t.stub.next("/v1/me", { status: 429, body: { ok: false, failures: [{ field: "rate", message: "Too many requests. Slow down and try again shortly." }] } });
    expect(await t.read()).toEqual({ status: "refused", http: 429, message: "Too many requests. Slow down and try again shortly." });
    await t.clock.advance(ACCOUNT.readFloorMs);
    const release = t.hold("/v1/me");
    const late = t.read();
    await t.clock.advance(ACCOUNT.requestTimeoutMs);
    expect(await late).toEqual({ status: "failed", message: `${host} did not answer within 10 s, and nothing was sent again.` });
    await release();
    expect(t.accountSent()).toEqual(Array(5).fill("GET /v1/me"));
    t.done();
  });

  test("the answer is cut to the protocol's rows: unreadable rows are left out and counted", () => {
    const repos = Array.from({ length: ACCOUNT_ROWS.repos + 2 }, (_, i) => ({ org_id: "pow", repo_id: `repo-${i}`, name: `Repo ${i}`, created_at: "x" }));
    const read = meFrom({
      user: { id: "U-1", email: EMAIL, created_at: "x" },
      projects: [
        { id: "pow", name: "", created_by: "U-1", role: "owner", repos: [...repos, { repo_id: "Not A Name" }] },
        { id: "Acme Corp", name: "Acme", role: "owner", repos: [] },
        { id: "acme", name: "Acme", role: "admin", repos: [] },
        { id: "acme", name: "Acme ccm_0123456789abcdef", role: "member" },
        ...Array.from({ length: ACCOUNT_ROWS.projects }, (_, i) => ({ id: `p-${i}`, name: `P ${i}`, role: "member", repos: [] })),
      ],
    });
    expect(read?.email).toBe(EMAIL);
    const rows = read?.projects.rows ?? [];
    expect(rows).toHaveLength(ACCOUNT_ROWS.projects);
    // Two it cannot read, and two past the 50.
    expect(read?.projects.left_out).toBe(2 + 2);
    // A project with no name shows its id; a name with a key in it shows it redacted.
    expect(rows[0]).toMatchObject({ id: "pow", name: "pow", role: "owner" });
    expect(rows[0]?.repos.rows).toHaveLength(ACCOUNT_ROWS.repos);
    expect(rows[0]?.repos.left_out).toBe(2 + 1);
    expect(rows[1]).toEqual({ id: "acme", name: "Acme ccm_[redacted]", role: "member", repos: { rows: [], left_out: 0 } });
    expect(meFrom({ user: { email: "not an address" }, projects: [] })).toBeNull();
    expect(meFrom({ projects: [] })).toBeNull();
  });
});

describe("account.write: a project or a repository, as the person", () => {
  test("project.create sends POST /v1/projects with the name, once, and answers the address the board gave it", async () => {
    const t = accountCore();
    await t.signIn();
    expect(await t.write("project.create", { name: "  Acme Labs " })).toEqual({
      action: "project.create",
      status: "done",
      project: { id: "acme-labs", name: "Acme Labs" },
    });
    expect(t.accountSent()).toEqual(["POST /v1/projects"]);
    const posted = t.stub.requests.find((request) => request.path === "/v1/projects");
    expect([posted?.authorized, posted?.protocol, posted?.body]).toEqual([true, "1", JSON.stringify({ name: "  Acme Labs " })]);
    // The address is taken now: the next one with that name gets -2, as the board gives it.
    expect((await t.write("project.create", { name: "Acme Labs" })).project).toEqual({ id: "acme-labs-2", name: "Acme Labs" });
    // A tenant whose board holds data is taken too, with no project of that id (CC-1309).
    t.stub.projects.splice(t.stub.projects.findIndex((project) => project.id === "pow"), 1);
    expect((await t.write("project.create", { name: "POW" })).project).toEqual({ id: "pow-2", name: "POW" });
    t.done();
  });

  test("a write that was sent lets the next read go at once, which shows the project made", async () => {
    const t = accountCore();
    await t.signIn();
    await t.read();
    await t.write("project.create", { name: "Acme Labs" });
    const read = await t.read();
    expect(t.accountSent()).toEqual(["GET /v1/me", "POST /v1/projects", "GET /v1/me"]);
    expect(read.projects.rows.map((project: { id: string; role: string }) => [project.id, project.role])).toEqual([
      ["pow", "owner"],
      ["acme-labs", "owner"],
    ]);
    // Within its 30 seconds again.
    expect(await t.read()).toEqual(read);
    expect(t.accountSent()).toHaveLength(3);
    t.done();
  });

  test("project.repo sends POST /v1/projects/<project>/repos with the name as both, once, and answers the board's address", async () => {
    const t = accountCore();
    await t.signIn();
    expect(await t.write("project.repo", { project: "pow", repo: "Web App" })).toEqual({
      action: "project.repo",
      status: "done",
      repo: { project: "pow", id: "web-app", name: "Web App" },
    });
    const posted = t.stub.requests.find((request) => request.path === "/v1/projects/pow/repos");
    expect([posted?.authorized, posted?.body]).toEqual([true, JSON.stringify({ repo: "Web App", name: "Web App" })]);
    expect(t.stub.projects.find((project) => project.id === "pow")?.repos.map((repo) => repo.repo_id)).toEqual(["cc-app", "web-app"]);
    expect(t.accountSent()).toEqual(["POST /v1/projects/pow/repos"]);
    t.done();
  });

  test("the board's refusals come back in its words, whole, and field by field", async () => {
    const t = accountCore();
    await t.signIn();
    expect(await t.write("project.create", { name: "!!!" })).toEqual({
      action: "project.create",
      status: "refused",
      http: 400,
      message: "That name has no letters or digits in it, so there is no address to make from it.",
      failures: [{ field: "name", message: "That name has no letters or digits in it, so there is no address to make from it." }],
    });
    expect(await t.write("project.repo", { project: "acme", repo: "web" })).toMatchObject({
      status: "refused",
      http: 403,
      message: "You do not belong to that project.",
    });
    expect(await t.write("project.repo", { project: "pow", repo: "CC App" })).toMatchObject({
      status: "refused",
      http: 409,
      message: 'This project already has a repository called "cc-app".',
      failures: [{ field: "repo", message: 'This project already has a repository called "cc-app".' }],
    });
    expect(await t.write("project.repo", { project: "pow", repo: "--" })).toMatchObject({
      status: "refused",
      http: 400,
      message: "A repository needs a name — it is the second half of every board address.",
    });
    // The board's five projects a minute, the one refused above among them.
    for (let i = 1; i < PROJECTS_PER_MINUTE; i++) expect((await t.write("project.create", { name: `Project ${i}` })).status).toBe("done");
    expect(await t.write("project.create", { name: "One more" })).toMatchObject({
      status: "refused",
      http: 429,
      message: "That is a lot of projects at once. Wait a minute.",
    });
    t.done();
  });

  test("a 401 to a write forgets the session, and comes back in the board's words", async () => {
    const t = accountCore();
    await t.signIn();
    t.stub.endSessions(EMAIL);
    expect(await t.write("project.create", { name: "Acme Labs" })).toEqual({
      action: "project.create",
      status: "refused",
      http: 401,
      message: "Sign in first.",
    });
    expect(await t.write("project.create", { name: "Acme Labs" })).toMatchObject({ status: "failed", sent: false });
    expect(t.accountSent()).toEqual(["POST /v1/projects"]);
    t.done();
  });

  test("a write is never sent again: no answer, a 5xx or one this app cannot read is failed, sent, and may have happened", async () => {
    const t = accountCore();
    await t.signIn();
    const host = new URL(t.stub.base).host;
    t.stub.next("/v1/projects", { status: 502, body: { error: "bad gateway" } });
    expect(await t.write("project.create", { name: "Acme Labs" })).toEqual({
      action: "project.create",
      status: "failed",
      sent: true,
      message: `${host} answered 502, and nothing was sent again. The board may have made the project: CC reads your projects again, and shows it if it did.`,
    });
    t.reset("/v1/projects/pow/repos", "POST");
    expect(await t.write("project.repo", { project: "pow", repo: "web" })).toMatchObject({
      status: "failed",
      sent: true,
      message: expect.stringContaining("The board may have added the repository"),
    });
    t.stub.next("/v1/projects", { status: 201, body: { ok: true, project: { id: "Not An Id" } } });
    expect(await t.write("project.create", { name: "Acme Labs" })).toMatchObject({
      status: "failed",
      sent: true,
      message: expect.stringContaining(`${host} answered 201 in a shape this app cannot read.`),
    });
    const release = t.hold("/v1/projects");
    const late = t.write("project.create", { name: "Acme Labs" });
    await t.clock.advance(ACCOUNT.requestTimeoutMs);
    expect(await late).toMatchObject({ status: "failed", sent: true, message: expect.stringContaining(`${host} did not answer within 10 s`) });
    await release();
    expect(t.accountSent()).toEqual(["POST /v1/projects", "POST /v1/projects/pow/repos", "POST /v1/projects", "POST /v1/projects"]);
    t.done();
  });

  test("one write at a time: while a decision is on its way to a board, a project is not sent", async () => {
    const t = accountCore();
    await t.signIn();
    const facts = t.stub.facts();
    facts.zones.push(stubZone({ zone_id: "core", name: "The core" }));
    facts.requests.push(stubRequest({ id: "REQ-1", task_id: "CC-3", zone_id: "core", reason: "It reads the board." }));
    await t.call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: t.stub.base, key: KEY }] });
    const release = t.hold("/v1/pow/cc-app/access-requests/REQ-1/resolve");
    const decision = t.call("board.write", { board: "pow/cc-app", action: "access.decide", fields: { request: "REQ-1", decision: "approved" } });
    await t.clock.settle();
    expect(await t.write("project.create", { name: "Acme Labs" })).toEqual({
      action: "project.create",
      status: "failed",
      sent: false,
      message: "Another decision is on its way to a board, so nothing was sent.",
    });
    await release();
    await decision;
    expect(t.accountSent()).toEqual([]);
    // And the other way round: a decision waits for no project, but is not sent while one is on its way.
    const releaseProject = t.hold("/v1/projects");
    const project = t.write("project.create", { name: "Acme Labs" });
    await t.clock.settle();
    expect((await t.call("board.write", { board: "pow/cc-app", action: "access.decide", fields: { request: "REQ-1", decision: "denied" } })).result).toMatchObject({
      status: "failed",
      sent: false,
    });
    await releaseProject();
    expect((await project).status).toBe("done");
    t.done();
  });

  test("the protocol's schema refuses a project that is not a board's name, and fields that are not the action's", async () => {
    const t = accountCore();
    await t.signIn();
    for (const params of [
      { base: t.stub.base, action: "project.repo", fields: { project: "pow/cc-app", repo: "web" } },
      { base: t.stub.base, action: "project.repo", fields: { project: "../me", repo: "web" } },
      { base: t.stub.base, action: "project.create", fields: { project: "pow", repo: "web" } },
      { base: t.stub.base, action: "project.create", fields: { name: "   " } },
      { base: t.stub.base, action: "project.create", fields: { name: "x".repeat(201) } },
      { base: t.stub.base, action: "project.delete", fields: { project: "pow" } },
      { base: "ftp://dash.commitcycle.com", action: "project.create", fields: { name: "Acme" } },
    ]) {
      expect((await t.call("account.write", params)).error?.code).toBe("invalid_params");
    }
    expect(t.accountSent()).toEqual([]);
    t.done();
  });
});

describe("the fixtures and the stub", () => {
  const folder = join(import.meta.dir, "..", "..", "protocol", "fixtures", "account");
  test.each(readdirSync(folder).filter((file) => file.endsWith(".json")))("account/%s decodes, and encodes again to the same JSON", (file) => {
    const type = file.split(".").slice(0, 3).join(".");
    const value = JSON.parse(readFileSync(join(folder, file), "utf8"));
    const schema = MESSAGE_TYPES[type]!;
    expect(problems(schema, value)).toEqual([]);
    expect(rebuild(schema, value)).toEqual(value);
  });

  test("the stub makes an address as the board does", () => {
    expect(slugify("Acme Corp")).toBe("acme-corp");
    expect(slugify("  Áudio São Paulo!  ")).toBe("audio-sao-paulo");
    expect(slugify("!!!")).toBe("");
    expect(slugify("x".repeat(50))).toHaveLength(40);
  });
});

test("every request these tests sent went to the service's sign-in routes, its account's or the board's one write, and none to /v1/mcp", () => {
  const allowed = /^(POST \/v1\/auth\/(request-code|verify)|GET \/v1\/me|POST \/v1\/projects(\/[a-z0-9][a-z0-9._-]*\/repos)?|GET \/health|GET \/v1\/pow\/cc-app\/.+|POST \/v1\/pow\/cc-app\/access-requests\/REQ-1\/resolve)$/;
  expect(everySent.length).toBeGreaterThan(0);
  for (const { method, path } of everySent) expect(`${method} ${path}`).toMatch(allowed);
  expect(everySent.some(({ path }) => path.startsWith("/v1/mcp"))).toBe(false);
});
