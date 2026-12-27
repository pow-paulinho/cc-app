// Signing a person in (CC-37), against the stub board: auth.code, auth.verify with the label
// mac, session.set, session.list, session.revoke and auth.logout, in this process on a clock
// the test moves, and in the real core as the app runs it. And the person's decision on a
// team board, with the session the app handed back. The last test holds every request these
// tests sent to the service's /v1/auth/ routes and to the one write that takes a session.

import { afterAll, describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { AUTH, boardWords, clear } from "../../src/auth/sessions.ts";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import { type StubBoard, startStubBoard, stubRequest, stubZone } from "../stub-board.ts";
import { fetchError, TestClock, testRuntime } from "../test-clock.ts";

const KEY = "ccm_0123456789abcdef0123456789abcdef";
const EMAIL = "owner@example.com";
const START = Date.parse("2026-12-25T09:00:00.000Z");
const CODE_REFUSED = "That code is not valid. Ask for a new one.";

/** Every request each test sent, by the runtime that sent it or by the stub that got it. */
const everySent: Array<{ method: string; path: string }> = [];
const stubs: StubBoard[] = [];
afterAll(() => {
  for (const stub of stubs) stub.stop();
});

type Answer = { id: number; result?: any; error?: { code: string; message: string } };

/** A core in this process whose fetch the stub answers, on a clock the test moves, the stub's clock too. */
function signInCore() {
  const clock = new TestClock(START);
  const stub = startStubBoard({ "pow/cc-app": KEY }, { now: () => clock.now });
  stubs.push(stub);
  const facts = stub.facts();
  facts.zones.push(stubZone({ zone_id: "core", name: "The core" }));
  facts.requests.push(stubRequest({ id: "REQ-1", task_id: "CC-3", zone_id: "core", reason: "It reads the board." }));
  const { runtime, sent, logged, hold, fail } = testRuntime(clock, stub);
  const client = new BoardClient(runtime);
  const core = new Core(runtime, client, new Registry(client, runtime));
  let id = 0;
  const answers: Answer[] = [];
  /** One request, answered: every answer must fit the protocol's schema for it. */
  const call = async (method: string, params: unknown, timeout_ms = 15_000): Promise<Answer> => {
    const answer = (await core.handle(JSON.stringify({ id: ++id, method, params, timeout_ms }))) as Answer;
    const type = answer.error ? "error" : `${method}.result`;
    expect(problems(MESSAGE_TYPES[type]!, answer)).toEqual([]);
    answers.push(answer);
    return answer;
  };
  /** Asks for a code, reads it as the person reads their mail, and trades it for a session. */
  const signIn = async (email = EMAIL) => {
    expect((await call("auth.code", { base: stub.base, email })).result).toEqual({ status: "sent", from: "sign-in@commitcycle.com" });
    const code = stub.code(email) ?? "";
    const verified = (await call("auth.verify", { base: stub.base, email, code })).result;
    expect(verified.status).toBe("signed_in");
    return { token: verified.token as string, code, verified };
  };
  const hand = async (token: string) =>
    expect((await call("session.set", { sessions: [{ base: stub.base, token }] })).result).toEqual({ sessions: [{ base: stub.base }] });
  return {
    clock,
    stub,
    facts,
    core,
    call,
    signIn,
    hand,
    sent,
    logged,
    hold,
    fail,
    answers,
    /**
     * Checked by each test at its end: only auth.verify's answer and session.set's request
     * carry a session, no log line carries a session, an address or a code, and every
     * request went to the service's sign-in routes or the board's.
     */
    done() {
      everySent.push(...sent);
      const tokens = [...stub.sessions.map((session) => session.token), ...answers.flatMap((a) => (a.result?.token ? [a.result.token] : []))];
      const codes = stub.codes.map((code) => code.code);
      for (const answer of answers) {
        if (answer.result?.status === "signed_in") continue;
        for (const token of tokens) expect(JSON.stringify(answer)).not.toContain(token);
      }
      for (const line of logged) {
        for (const token of tokens) expect(line).not.toContain(token);
        for (const code of codes) expect(line).not.toContain(code);
        expect(line).not.toContain("@");
      }
    },
  };
}

describe("asking for a code and signing in", () => {
  test("auth.code asks once, and auth.verify trades the code once for a session labelled mac, which the core does not keep", async () => {
    const t = signInCore();
    const { token, verified } = await t.signIn();
    expect(verified).toEqual({ status: "signed_in", token, email: EMAIL, organizations: [{ id: "pow", role: "owner" }] });
    expect(token).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(t.stub.sessions).toHaveLength(1);
    expect(t.stub.sessions[0]).toMatchObject({ email: EMAIL, label: AUTH.label });
    expect(t.sent.map(({ method, path }) => `${method} ${path}`)).toEqual(["POST /v1/auth/request-code", "POST /v1/auth/verify"]);
    // Neither request carried a credential, and both the protocol's header.
    const auth = t.stub.requests.filter((request) => request.path.startsWith("/v1/auth/"));
    expect(auth.map((request) => [request.authorized, request.protocol])).toEqual([
      [false, "1"],
      [false, "1"],
    ]);
    // The core kept nothing of it: it holds a session only as session.set hands it back.
    expect((await t.call("session.list", { base: t.stub.base })).result).toEqual({
      status: "signed_out",
      message: `This Mac is not signed in at ${new URL(t.stub.base).host}.`,
    });
    expect(t.sent).toHaveLength(2);
    expect(t.logged).toEqual([
      `sign-in: ${new URL(t.stub.base).host} sent a code`,
      `sign-in: ${new URL(t.stub.base).host} signed the person in`,
    ]);
    t.done();
  });

  test("a wrong code, and an expired one, are the board's one refusal, in its words; a new code then signs in", async () => {
    const t = signInCore();
    expect((await t.call("auth.code", { base: t.stub.base, email: EMAIL })).result.status).toBe("sent");
    const code = t.stub.code(EMAIL) ?? "";
    const wrong = code === "000000" ? "111111" : "000000";
    expect((await t.call("auth.verify", { base: t.stub.base, email: EMAIL, code: wrong })).result).toEqual({
      status: "refused",
      http: 401,
      message: CODE_REFUSED,
    });
    // Ten minutes on, the code is spent whoever types it.
    await t.clock.advance(10 * 60_000);
    expect((await t.call("auth.verify", { base: t.stub.base, email: EMAIL, code })).result).toEqual({
      status: "refused",
      http: 401,
      message: CODE_REFUSED,
    });
    expect(t.stub.sessions).toHaveLength(0);
    await t.clock.advance(60_000);
    const { token } = await t.signIn();
    expect(t.stub.sessions.map((session) => session.token)).toEqual([token]);
    // Each was sent once: none again.
    expect(t.sent.filter((request) => request.path === "/v1/auth/verify")).toHaveLength(3);
    t.done();
  });

  test("an address the board will not mail is refused in its words, and its door's limit too", async () => {
    const t = signInCore();
    expect((await t.call("auth.code", { base: t.stub.base, email: "owner@localhost" })).result).toEqual({
      status: "refused",
      http: 400,
      message: "That does not look like an address mail could reach.",
    });
    for (let i = 0; i < 9; i++) await t.call("auth.code", { base: t.stub.base, email: `p${i}@example.com` });
    expect((await t.call("auth.code", { base: t.stub.base, email: EMAIL })).result).toEqual({
      status: "refused",
      http: 429,
      message: "Too many attempts from here. Wait a minute and try again.",
    });
    t.done();
  });

  test("no usable answer is failed, in the board's words when its 5xx has some, and never sent again", async () => {
    const t = signInCore();
    const base = t.stub.base;
    const host = new URL(base).host;
    t.stub.next("/v1/auth/request-code", {
      status: 503,
      body: { ok: false, failures: [{ field: "email", message: "Sign-in by email is not configured on this deployment." }] },
    });
    expect((await t.call("auth.code", { base, email: EMAIL })).result).toEqual({
      status: "failed",
      message: `${host} answered 503: Sign-in by email is not configured on this deployment.`,
    });
    t.stub.next("/v1/auth/request-code", { status: 502, text: "<!doctype html>", noProtocolHeader: true });
    expect((await t.call("auth.code", { base, email: EMAIL })).result).toEqual({
      status: "failed",
      message: `${host} answered 502, and nothing was sent again.`,
    });
    t.stub.next("/v1/auth/verify", { status: 302, headers: { location: "https://sso.example.com/" }, body: {} });
    expect((await t.call("auth.verify", { base, email: EMAIL, code: "123456" })).result).toEqual({
      status: "failed",
      message: `${host} redirected to sso.example.com: something stands in front of the board, such as a sign-in.`,
    });
    t.stub.next("/v1/auth/verify", { status: 200, body: { ok: true, token: "short" } });
    expect((await t.call("auth.verify", { base, email: EMAIL, code: "123456" })).result).toEqual({
      status: "failed",
      message: `${host} answered 200 in a shape this app cannot read.`,
    });
    t.fail("/v1/auth/request-code", "POST", fetchError("ECONNREFUSED"));
    expect((await t.call("auth.code", { base, email: EMAIL })).result).toEqual({
      status: "failed",
      message: `Could not reach ${host}: it refused the connection, and nothing was sent again.`,
    });
    const release = t.hold("/v1/auth/verify");
    const late = t.call("auth.verify", { base, email: EMAIL, code: "123456" });
    await t.clock.advance(AUTH.requestTimeoutMs);
    expect((await late).result).toEqual({
      status: "failed",
      message: `${host} did not answer within 10 s, and nothing was sent again.`,
    });
    await release();
    expect(t.sent.map((request) => request.path)).toEqual([
      "/v1/auth/request-code",
      "/v1/auth/request-code",
      "/v1/auth/verify",
      "/v1/auth/verify",
      "/v1/auth/request-code",
      "/v1/auth/verify",
    ]);
    t.done();
  });

  test("a base that is not https, or http off this machine, is refused before anything is sent", async () => {
    const t = signInCore();
    expect((await t.call("auth.code", { base: "http://example.com", email: EMAIL })).error?.code).toBe("invalid_params");
    expect((await t.call("auth.code", { base: "ftp://example.com", email: EMAIL })).error?.code).toBe("invalid_params");
    expect((await t.call("auth.verify", { base: t.stub.base, email: EMAIL, code: "12345" })).error?.code).toBe("invalid_params");
    expect(t.sent).toHaveLength(0);
    t.done();
  });
});

describe("the session the app hands back", () => {
  test("session.set replaces what the core held, one for a service, and session.list lists the person's sessions", async () => {
    const t = signInCore();
    const { token } = await t.signIn();
    // Another session of the same person, from the console.
    t.stub.sessions.push({
      token: "consolesession0123456789abcdefghijklmnopqrs",
      email: EMAIL,
      label: "console",
      created_at: "2026-12-20T16:40:00.000Z",
      expires_at: "2027-01-19T16:40:00.000Z",
      last_seen_at: null,
    });
    await t.hand(token);
    const listed = (await t.call("session.list", { base: t.stub.base })).result;
    expect(listed.status).toBe("listed");
    expect(listed.sessions.map((s: any) => [s.label, s.current])).toEqual([
      ["mac", true],
      ["console", false],
    ]);
    expect(listed.sessions[0].id).toMatch(/^[0-9a-f]{12}$/);
    expect(listed.sessions[1].last_seen_at).toBeUndefined();
    expect(listed.sessions[0].last_seen_at).toBe(new Date(START).toISOString());
    // The list carries the session's request with it, and only that.
    const listing = t.stub.requests.at(-1)!;
    expect(listing).toMatchObject({ method: "GET", path: "/v1/auth/sessions", authorized: true, protocol: "1" });
    // Handed nothing, the core holds nothing.
    expect((await t.call("session.set", { sessions: [] })).result).toEqual({ sessions: [] });
    expect((await t.call("session.list", { base: t.stub.base })).result.status).toBe("signed_out");
    // Two for one service, or a base off this machine, are refused.
    const twice = await t.call("session.set", {
      sessions: [
        { base: t.stub.base, token },
        { base: `${t.stub.base}/`, token },
      ],
    });
    expect(twice.error).toEqual({ code: "invalid_params", message: "$.params.sessions[1] names a service named before it." });
    expect((await t.call("session.set", { sessions: [{ base: "http://example.com", token }] })).error?.code).toBe("invalid_params");
    expect((await t.call("session.set", { sessions: [{ base: t.stub.base, token: "short" }] })).error?.code).toBe("invalid_params");
    t.done();
  });

  test("a session is sent only to its own service", async () => {
    const t = signInCore();
    const { token } = await t.signIn();
    await t.hand(token);
    const before = t.sent.length;
    expect((await t.call("session.list", { base: "https://dash.example.com" })).result).toEqual({
      status: "signed_out",
      message: "This Mac is not signed in at dash.example.com.",
    });
    expect(t.sent.length).toBe(before);
    t.done();
  });

  test("session.revoke ends another session; the one asking is refused in the board's words, an unknown one too", async () => {
    const t = signInCore();
    const { token } = await t.signIn();
    const other = (await t.signIn()).token;
    await t.hand(token);
    const listed = (await t.call("session.list", { base: t.stub.base })).result.sessions as Array<{ id: string; current: boolean }>;
    const mine = listed.find((s) => s.current)!.id;
    const theirs = listed.find((s) => !s.current)!.id;
    expect((await t.call("session.revoke", { base: t.stub.base, session: mine })).result).toEqual({
      status: "refused",
      http: 422,
      message: "That is the session you are using now. Sign out to end it.",
    });
    expect((await t.call("session.revoke", { base: t.stub.base, session: theirs })).result).toEqual({ status: "revoked" });
    expect(t.stub.sessions.map((session) => session.token)).toEqual([token]);
    expect(t.stub.sessions.some((session) => session.token === other)).toBe(false);
    expect((await t.call("session.revoke", { base: t.stub.base, session: theirs })).result).toEqual({
      status: "refused",
      http: 404,
      message: "No such session.",
    });
    expect(t.sent.filter((request) => request.method === "DELETE").map((request) => request.path)).toEqual([
      `/v1/auth/sessions/${mine}`,
      `/v1/auth/sessions/${theirs}`,
      `/v1/auth/sessions/${theirs}`,
    ]);
    expect((await t.call("session.revoke", { base: t.stub.base, session: "../../mcp" })).error?.code).toBe("invalid_params");
    t.done();
  });

  test("a session revoked elsewhere is signed_out at the next request, and the core forgets it", async () => {
    const t = signInCore();
    const { token } = await t.signIn();
    await t.hand(token);
    t.stub.endSessions(EMAIL);
    const host = new URL(t.stub.base).host;
    expect((await t.call("session.list", { base: t.stub.base })).result).toEqual({
      status: "signed_out",
      message: `${host} no longer takes this Mac's session: it was revoked, or it expired. It said: Sign in first.`,
    });
    const before = t.sent.length;
    expect((await t.call("session.list", { base: t.stub.base })).result).toEqual({
      status: "signed_out",
      message: `This Mac is not signed in at ${host}.`,
    });
    expect(t.sent.length).toBe(before);
    // And a session past its 30 days.
    const second = (await t.signIn()).token;
    await t.hand(second);
    await t.clock.advance(30 * 86_400_000);
    expect((await t.call("session.revoke", { base: t.stub.base, session: "abcdef123456" })).result.status).toBe("signed_out");
    t.done();
  });

  test("auth.logout ends the session at the board and forgets it at once, whatever the board answers", async () => {
    const t = signInCore();
    const { token } = await t.signIn();
    await t.hand(token);
    expect((await t.call("auth.logout", { base: t.stub.base })).result).toEqual({ status: "signed_out" });
    expect(t.stub.sessions).toHaveLength(0);
    expect(t.stub.requests.at(-1)).toMatchObject({ method: "POST", path: "/v1/auth/logout", authorized: true });
    // Nothing held: signed out, and nothing sent.
    const before = t.sent.length;
    expect((await t.call("auth.logout", { base: t.stub.base })).result).toEqual({ status: "signed_out" });
    expect(t.sent.length).toBe(before);
    // A board that does not answer: failed, and forgotten all the same.
    const again = (await t.signIn()).token;
    await t.hand(again);
    t.stub.next("/v1/auth/logout", { status: 503, text: "<!doctype html>", noProtocolHeader: true });
    const failed = (await t.call("auth.logout", { base: t.stub.base })).result;
    expect(failed.status).toBe("failed");
    expect(failed.message).toContain("This Mac signed out all the same");
    expect((await t.call("session.list", { base: t.stub.base })).result.status).toBe("signed_out");
    t.done();
  });
});

describe("a decision as the signed-in person", () => {
  test("on a team board, board.write's access.decide.person goes with the session the app handed back, and the machine key's is refused", async () => {
    const t = signInCore();
    t.facts.members = 2;
    await t.call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: t.stub.base, key: KEY }] });
    const write = (action: string, fields: Record<string, unknown>) =>
      t.call("board.write", { board: "pow/cc-app", action, fields: { request: "REQ-1", decision: "approved", ...fields } }, 20_000);
    // Not signed in: nothing sent.
    expect((await write("access.decide.person", { time_box: "1h" })).result).toEqual({
      board: "pow/cc-app",
      action: "access.decide.person",
      status: "failed",
      sent: false,
      message: `This Mac is not signed in at ${new URL(t.stub.base).host}, so nothing was sent.`,
    });
    expect((await write("access.decide", {})).result).toMatchObject({ status: "refused", http: 403 });
    const { token } = await t.signIn();
    await t.hand(token);
    expect((await write("access.decide.person", { time_box: "8h" })).result).toEqual({
      board: "pow/cc-app",
      action: "access.decide.person",
      status: "done",
      recorded_by: EMAIL,
    });
    expect(t.facts.requests[0]).toMatchObject({ state: "approved", decided_by: EMAIL, ttl_hours: 8 });
    expect(t.facts.events.at(-1)).toMatchObject({ type: "access_approved", reason: "write on The core — approved — for 8h — via mac" });
    // A session the board no longer takes: refused 401, and forgotten.
    t.facts.requests.push(stubRequest({ id: "REQ-2", task_id: "CC-4", zone_id: "core", reason: "It shows the board." }));
    t.stub.endSessions(EMAIL);
    expect((await write("access.decide.person", { request: "REQ-2", time_box: "close" })).result).toMatchObject({
      status: "refused",
      http: 401,
    });
    expect((await t.call("session.list", { base: t.stub.base })).result.status).toBe("signed_out");
    expect((await write("access.decide.person", { request: "REQ-2", time_box: "4h" })).result).toMatchObject({ status: "failed", sent: false });
    // A time box the table does not hold is refused before anything is sent.
    expect((await write("access.decide.person", { request: "REQ-2", time_box: "2h" })).error?.code).toBe("invalid_params");
    expect((await write("access.decide.person", { request: "REQ-2" })).error?.code).toBe("invalid_params");
    t.done();
  });
});

describe("the board's words", () => {
  test("never carry a session back: it has no prefix the log's redaction finds, so it is cleared", () => {
    const token = "Zx9_abcdefghijklmnopqrstuvwxyz0123456789ABC";
    expect(clear(`one ${token} two ${token}`, token)).toBe("one [session] two [session]");
    expect(boardWords({ failures: [{ message: `Bad ${token}.` }, { message: "And ccm_abcdef0123." }] }, token)).toBe(
      "Bad [session]. And ccm_[redacted].",
    );
    expect(boardWords({ error: "x".repeat(600) })?.length).toBe(500);
    expect(boardWords({ ok: false })).toBeNull();
  });
});

// The real core, as the app runs it: the compiled executable when CC_CORE_BIN names one, or
// the source with bun, with HOME, TMPDIR and its working directory new and empty.
const CORE_DIR = join(import.meta.dir, "..", "..");
const COMPILED = process.env.CC_CORE_BIN;
const CORE_COMMAND = COMPILED ? [COMPILED] : [process.execPath, "run", join(CORE_DIR, "src/main.ts")];

test(`${COMPILED ? "the compiled core" : "the core run from source"} signs in, hands the session over once, and never writes it, the address or the code to stderr`, async () => {
  const stub = startStubBoard({ "pow/cc-app": KEY });
  stubs.push(stub);
  const facts = stub.facts();
  facts.members = 2;
  facts.zones.push(stubZone({ zone_id: "core", name: "The core" }));
  facts.requests.push(stubRequest({ id: "REQ-1", task_id: "CC-3", zone_id: "core", reason: "It reads the board." }));
  const dirs = ["home", "tmp", "work"].map((name) => mkdtempSync(join(tmpdir(), `cc-sign-in-${name}-`)));
  const [home, tmp, work] = dirs as [string, string, string];
  const proc = Bun.spawn(CORE_COMMAND, {
    cwd: work,
    stdin: "pipe",
    stdout: "pipe",
    stderr: "pipe",
    env: { PATH: process.env.PATH ?? "/usr/bin:/bin", HOME: home, TMPDIR: tmp, ...(COMPILED ? {} : { BUN_RUNTIME_TRANSPILER_CACHE_PATH: "0" }) },
  });
  const stderr = new Response(proc.stderr).text();
  let stdout = "";
  const waiting = new Map<number, (answer: Answer) => void>();
  const reading = (async () => {
    const decoder = new TextDecoder();
    let buffer = "";
    for await (const chunk of proc.stdout) {
      const text = decoder.decode(chunk, { stream: true });
      stdout += text;
      buffer += text;
      for (let end = buffer.indexOf("\n"); end !== -1; end = buffer.indexOf("\n")) {
        const answer = JSON.parse(buffer.slice(0, end)) as Answer;
        buffer = buffer.slice(end + 1);
        waiting.get(answer.id)?.(answer);
        waiting.delete(answer.id);
      }
    }
  })();
  let next = 0;
  const call = (method: string, params: unknown, timeout_ms = 15_000) =>
    new Promise<Answer>((resolve) => {
      const id = ++next;
      waiting.set(id, resolve);
      proc.stdin.write(`${JSON.stringify({ id, method, params, timeout_ms })}\n`);
      void proc.stdin.flush();
    });
  try {
    expect((await call("boards.set", { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] })).result.boards).toHaveLength(1);
    expect((await call("auth.code", { base: stub.base, email: EMAIL })).result.status).toBe("sent");
    const code = stub.code(EMAIL) ?? "";
    const verified = (await call("auth.verify", { base: stub.base, email: EMAIL, code })).result;
    expect(verified.status).toBe("signed_in");
    const token = verified.token as string;
    expect((await call("session.set", { sessions: [{ base: stub.base, token }] })).result).toEqual({ sessions: [{ base: stub.base }] });
    expect((await call("session.list", { base: stub.base })).result.sessions).toHaveLength(1);
    const decided = (
      await call("board.write", { board: "pow/cc-app", action: "access.decide.person", fields: { request: "REQ-1", decision: "approved", time_box: "4h" } }, 20_000)
    ).result;
    expect(decided).toMatchObject({ status: "done", recorded_by: EMAIL });
    expect((await call("auth.logout", { base: stub.base })).result).toEqual({ status: "signed_out" });
    expect(stub.sessions).toHaveLength(0);
    await proc.stdin.end();
    await proc.exited;
    await reading;
    const log = await stderr;
    // The session is on stdout once, in the answer that hands it over.
    expect(stdout.split(token)).toHaveLength(2);
    expect(log).not.toContain(token);
    expect(log).not.toContain(EMAIL);
    expect(log).not.toContain(code);
    expect(log).not.toContain(KEY);
    expect(log).toContain("sign-in: ");
    expect(proc.exitCode).toBe(0);
    everySent.push(...stub.requests);
  } finally {
    if (proc.exitCode === null) proc.kill();
    for (const dir of dirs) rmSync(dir, { recursive: true, force: true });
  }
}, 20_000);

test("every request these tests sent went to the service's /v1/auth/ routes, the board's reads, or the one write a session takes", () => {
  const routes =
    /^(POST \/v1\/auth\/(request-code|verify|logout)|GET \/v1\/auth\/sessions|DELETE \/v1\/auth\/sessions\/[0-9a-f]{6,64}|POST \/v1\/pow\/cc-app\/access-requests\/REQ-\d+\/resolve|GET \/(health|v1\/pow\/cc-app\/.+))$/;
  const seen = everySent.map(({ method, path }) => `${method} ${path}`);
  expect(seen.length).toBeGreaterThan(20);
  for (const request of seen) {
    expect(request).toMatch(routes);
    expect(request).not.toContain("/v1/mcp");
  }
  // A session's id that is not one is refused before it is sent: it never reached the board.
  expect(seen.some((request) => request.includes("../"))).toBe(false);
});
