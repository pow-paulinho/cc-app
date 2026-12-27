// An owner's administration through the protocol (CC-41): the examples in
// protocol/fixtures/admin/, which the app's tests read too, and how the core answers
// board.write's admin rows, board.mint and admin.read, with a person's session and without.

import { afterAll, describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { AdminReads } from "../../src/board/admin-reads.ts";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Writes } from "../../src/board/writes.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { ADMIN_ACTIONS, MESSAGE_TYPES, MINT_ACTIONS } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import type { StubPerson } from "../stub-board-admin.ts";
import { startStubBoard } from "../stub-board.ts";

const FIXTURES = join(import.meta.dir, "..", "..", "protocol", "fixtures");
const EXAMPLES = join(FIXTURES, "admin");
const KEY = "ccm_0123456789abcdef0123456789abcdef";
const OWNER: StubPerson = { session: "session-owner-protocol", user_id: "u-owner", email: "owner@example.com", role: "owner" };
const people: StubPerson[] = [{ ...OWNER }, { session: "session-member-protocol", user_id: "u-member", email: "member@example.com", role: "member" }];
const stub = startStubBoard({ "pow/cc-app": KEY }, { people });
afterAll(() => stub.stop());

const examples = readdirSync(EXAMPLES)
  .filter((file) => file.endsWith(".json"))
  .map((file) => file.slice(0, -".json".length))
  .sort();
const example = (name: string) => JSON.parse(readFileSync(join(EXAMPLES, `${name}.json`), "utf8"));
/** An example's message type: its name up to `.request` or `.result`. */
const typeOf = (name: string) => /^(.*?\.(request|result))(\.|$)/.exec(name)?.[1] ?? name;

describe("the examples", () => {
  test.each(examples)("%s is a message of its type, and encodes again to the same JSON", (name) => {
    const schema = MESSAGE_TYPES[typeOf(name)];
    expect(schema).toBeDefined();
    const value = example(name);
    expect(problems(schema!, value)).toEqual([]);
    expect(rebuild(schema!, value)).toEqual(value);
  });

  test("every admin action has an example request, and every mint action one", () => {
    const actions = examples
      .filter((name) => typeOf(name) === "board.write.request" || typeOf(name) === "board.mint.request")
      .map((name) => example(name).params.action as string);
    const fixture = JSON.parse(readFileSync(join(FIXTURES, "board.mint.request.json"), "utf8")).params.action as string;
    expect(new Set([...actions, fixture])).toEqual(new Set([...ADMIN_ACTIONS, ...MINT_ACTIONS]));
  });

  test("a mint is not a board.write, and a board.write is not a mint", () => {
    const write = MESSAGE_TYPES["board.write.request"]!;
    const mint = MESSAGE_TYPES["board.mint.request"]!;
    const params = { board: "pow/cc-app", action: "pair.invite", fields: { label: "x" } };
    expect(problems(write, { id: 1, method: "board.write", params })).not.toEqual([]);
    expect(problems(mint, { id: 1, method: "board.mint", params })).toEqual([]);
    const decide = { board: "pow/cc-app", action: "settings.mode", fields: { mode: "memory" } };
    expect(problems(mint, { id: 1, method: "board.mint", params: decide })).not.toEqual([]);
  });

  test("no example carries a key or a ticket of a real one's shape", () => {
    for (const name of examples) {
      const text = readFileSync(join(EXAMPLES, `${name}.json`), "utf8");
      expect(text).not.toMatch(/ccm_[0-9A-Fa-f]{32}/);
      expect(text).not.toMatch(/pair_[0-9A-Fa-f]{32}/);
    }
  });
});

/** A core in this process, handed the session `signed` names as the app hands it (CC-37's session.set), and its log. */
async function inProcessCore(signed: string | null) {
  const logged: string[] = [];
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep,
    log: (message) => logged.push(message),
  };
  const client = new BoardClient(runtime);
  const registry = new Registry(client, runtime);
  const writes = new Writes(runtime, client);
  const core = new Core(runtime, client, registry, undefined, undefined, undefined, writes, undefined, undefined, new AdminReads(runtime, client));
  if (signed !== null) {
    const held = await core.handle(line({ id: 99, method: "session.set", params: { sessions: [{ base: stub.base, token: signed }] } }));
    expect(held).toEqual({ id: 99, result: { sessions: [{ base: stub.base }] } });
  }
  return { core, logged };
}

const line = (value: unknown) => JSON.stringify(value);
const setBoards = (id: number) =>
  line({ id, method: "boards.set", params: { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] } });

describe("the core's answers", () => {
  test("with no person signed in, a change, a mint and a list say to sign in, and nothing is sent", async () => {
    const { core } = await inProcessCore(null);
    await core.handle(setBoards(1));
    const from = stub.requests.filter((request) => request.method !== "GET").length;
    expect(
      await core.handle(line({ id: 2, method: "board.write", params: { board: "pow/cc-app", action: "settings.mode", fields: { mode: "governance" } } })),
    ).toEqual({ id: 2, result: example("board.write.result.signed-out").result });
    expect(await core.handle(line({ id: 3, method: "board.mint", params: { board: "pow/cc-app", action: "pair.connector", fields: { label: "x" } } }))).toEqual({
      id: 3,
      result: {
        board: "pow/cc-app",
        action: "pair.connector",
        status: "failed",
        sent: false,
        message: "Sign in to make a connector for pow/cc-app: this Mac's key cannot, so nothing was sent.",
      },
    });
    expect(await core.handle(line({ id: 4, method: "admin.read", params: { board: "pow/cc-app", list: "members" } }))).toEqual({
      id: 4,
      result: example("admin.read.result.signed-out").result,
    });
    expect(stub.requests.filter((request) => request.method !== "GET").length).toBe(from);
    core.abortAll();
  });

  test("an owner's change is done, each answer a message of its type", async () => {
    const { core } = await inProcessCore(OWNER.session);
    await core.handle(setBoards(1));
    const answer = await core.handle(
      line({ id: 2, method: "board.write", params: { board: "pow/cc-app", action: "settings.failure_policy", fields: { policy: "journal" } } }),
    );
    expect(answer).toEqual({ id: 2, result: { board: "pow/cc-app", action: "settings.failure_policy", status: "done" } });
    expect(problems(MESSAGE_TYPES["board.write.result"]!, answer)).toEqual([]);
    expect(stub.facts().config.failure_policy).toBe("journal");
    const already = await core.handle(
      line({ id: 3, method: "board.write", params: { board: "pow/cc-app", action: "member.add", fields: { email: "member@example.com", role: "member" } } }),
    );
    expect(already).toEqual({ id: 3, result: example("board.write.result.note").result });
    core.abortAll();
  });

  // CC-37: the core forgets a session the board answers 401, and the next change says to sign in.
  test("a session the board no longer takes is forgotten: the next change sends nothing", async () => {
    const { core } = await inProcessCore("session-revoked-protocol");
    await core.handle(setBoards(1));
    const refused = await core.handle(
      line({ id: 2, method: "board.write", params: { board: "pow/cc-app", action: "member.remove", fields: { member: "u-member" } } }),
    );
    expect(refused).toEqual({ id: 2, result: { board: "pow/cc-app", action: "member.remove", status: "refused", http: 401, message: "Sign in first." } });
    const from = stub.requests.length;
    expect(await core.handle(line({ id: 3, method: "admin.read", params: { board: "pow/cc-app", list: "members" } }))).toEqual({
      id: 3,
      result: example("admin.read.result.signed-out").result,
    });
    expect(stub.requests.length).toBe(from);
    core.abortAll();
  });

  test("a mint's answer carries what it made, a message of its secret type, and the log names it nowhere", async () => {
    const { core, logged } = await inProcessCore(OWNER.session);
    await core.handle(setBoards(1));
    const answer = (await core.handle(line({ id: 2, method: "board.mint", params: { board: "pow/cc-app", action: "pair.invite", fields: { label: "Build Mac" } } }))) as {
      result: Record<string, unknown>;
    };
    expect(problems(MESSAGE_TYPES["board.mint.result"]!, answer)).toEqual([]);
    expect(answer.result.status).toBe("done");
    const ticket = String(answer.result.ticket);
    const connector = (await core.handle(line({ id: 3, method: "board.mint", params: { board: "pow/cc-app", action: "pair.connector", fields: { label: "MCP" } } }))) as {
      result: Record<string, unknown>;
    };
    expect(problems(MESSAGE_TYPES["board.mint.result"]!, connector)).toEqual([]);
    const url = String(connector.result.url);
    for (const entry of logged) {
      expect(entry.includes(ticket)).toBe(false);
      expect(entry.includes(url.slice(url.lastIndexOf("/") + 1))).toBe(false);
    }
    core.abortAll();
  });

  test("the lists, each a message of its type", async () => {
    const { core } = await inProcessCore(OWNER.session);
    await core.handle(setBoards(1));
    for (const [id, list] of [[2, "members"], [3, "machines"]] as const) {
      const answer = (await core.handle(line({ id, method: "admin.read", params: { board: "pow/cc-app", list } }))) as { result: { status: string } };
      expect(problems(MESSAGE_TYPES["admin.read.result"]!, answer)).toEqual([]);
      expect(answer.result.status).toBe("read");
    }
    expect(await core.handle(line({ id: 4, method: "admin.read", params: { board: "pow/other", list: "members" } }))).toMatchObject({
      id: 4,
      error: { code: "unknown_board" },
    });
    core.abortAll();
  });

  test("a code is confirmed into a board the core holds no key for yet, on the service the write names", async () => {
    const { core } = await inProcessCore(OWNER.session);
    const response = await fetch(`${stub.base}/v1/pair`, { method: "POST", body: JSON.stringify({ label: "This Mac" }) });
    const { code } = (await response.json()) as { code: string };
    const answer = await core.handle(
      line({ id: 2, method: "board.write", params: { board: "pow/cc-app", action: "pair.approve", fields: { code, base: stub.base } } }),
    );
    expect(answer).toEqual({ id: 2, result: { board: "pow/cc-app", action: "pair.approve", status: "done" } });
    expect(stub.pairings.at(-1)?.approved).toEqual({ tenant: "pow", repo: "cc-app" });
    // Without the service, a board the core holds no key for is unknown; and only a code names one.
    expect(await core.handle(line({ id: 3, method: "board.write", params: { board: "pow/cc-app", action: "pair.approve", fields: { code } } }))).toMatchObject({
      error: { code: "unknown_board" },
    });
    expect(
      await core.handle(line({ id: 4, method: "board.write", params: { board: "pow/cc-app", action: "settings.mode", fields: { mode: "memory" } } })),
    ).toMatchObject({ error: { code: "unknown_board" } });
    expect(
      await core.handle(line({ id: 5, method: "board.write", params: { board: "pow/cc-app", action: "pair.approve", fields: { code, base: "ftp://x" } } })),
    ).toMatchObject({ error: { code: "invalid_params" } });
    core.abortAll();
  });
});
