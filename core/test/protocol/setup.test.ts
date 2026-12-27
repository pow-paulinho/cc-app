// The guided setup through the protocol (CC-82): the connector board.mint makes comes back with
// the id the board's machines list gives it, which is not secret and names nothing of the key;
// and setup.read reads what a setup wrote, GET setup, with this Mac's key, under the pages'
// budget, held nowhere once answered. The examples in protocol/fixtures/setup/, which the app's
// tests read too, are messages of their types.

import { afterAll, describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { AdminReads } from "../../src/board/admin-reads.ts";
import { connectorMachine } from "../../src/board/admin-writes.ts";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { setupFrom } from "../../src/board/setup-read.ts";
import { Writes } from "../../src/board/writes.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES, SECRET_TYPES, SETUP_ROWS, SETUP_TEXT } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import { type Runtime, sleep } from "../../src/runtime/index.ts";
import type { StubPerson } from "../stub-board-admin.ts";
import { setupAnswer, startStubBoard, stubZone } from "../stub-board.ts";

const FIXTURES = join(import.meta.dir, "..", "..", "protocol", "fixtures");
const EXAMPLES = join(FIXTURES, "setup");
const KEY = "ccm_0123456789abcdef0123456789abcdef";
const OWNER: StubPerson = { session: "session-owner-guided-setup", user_id: "u-owner", email: "owner@example.com", role: "owner" };
const stub = startStubBoard({ "pow/cc-app": KEY }, { people: [{ ...OWNER }] });
afterAll(() => stub.stop());

const examples = readdirSync(EXAMPLES)
  .filter((file) => file.endsWith(".json"))
  .map((file) => file.slice(0, -".json".length))
  .sort();
const example = (name: string) => JSON.parse(readFileSync(join(EXAMPLES, `${name}.json`), "utf8"));
const fixture = (name: string) => JSON.parse(readFileSync(join(FIXTURES, `${name}.json`), "utf8"));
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

  test("setup.read is not secret: it carries what the board renders for its repository, and no key", () => {
    expect(SECRET_TYPES.has("setup.read.request")).toBe(false);
    expect(SECRET_TYPES.has("setup.read.result")).toBe(false);
    for (const text of [...examples.map((name) => JSON.stringify(example(name))), JSON.stringify(fixture("setup.read.result"))]) {
      expect(text).not.toMatch(/ccm_[A-Za-z0-9_-]{8,}/);
    }
  });

  test("the connector's example names the machine its URL's token hashes to", () => {
    const answer = fixture("admin/board.mint.result.connector").result as { url: string; machine: string };
    const token = answer.url.slice(answer.url.indexOf("/v1/mcp/") + "/v1/mcp/".length);
    expect(answer.machine).toBe(createHash("sha256").update(token).digest("hex").slice(0, 12));
    expect(connectorMachine(answer.url)).toBe(answer.machine);
  });

  test("the largest answer fits the app's line", () => {
    const content = "\u0000".repeat(SETUP_TEXT.content);
    const files = Array.from({ length: SETUP_ROWS.files }, () => ({ path: "p".repeat(SETUP_TEXT.path), content, cut: true }));
    const answer = { id: Number.MAX_SAFE_INTEGER, result: { board: `${"t".repeat(63)}/${"r".repeat(63)}`, status: "read", zones: 1, files: { rows: files, left_out: 0 } } };
    expect(problems(MESSAGE_TYPES["setup.read.result"]!, answer)).toEqual([]);
    expect(new TextEncoder().encode(JSON.stringify(answer)).length).toBeLessThan(1024 * 1024);
  });
});

describe("the board's answer, cut to the protocol's", () => {
  test("an empty map is no files; a map is the files in the board's order", () => {
    expect(setupFrom({ zones: 0, files: [] })).toEqual({ zones: 0, files: { rows: [], left_out: 0 } });
    const answer = setupAnswer([stubZone({ zone_id: "core", name: "Core", paths: ["core/**"] })], { api_url: "https://x.example", tenant: "pow", repo: "cc-app" });
    expect(setupFrom(answer)?.files.rows.map((file) => file.path)).toEqual([".zones/zones.yml", ".zones/board.json", "AGENTS.md"]);
  });

  test("a long content is cut and says so, past five files are left out and counted, and a key's shape is cut down", () => {
    const long = "x".repeat(SETUP_TEXT.content + 10);
    const files = [
      { path: "a", content: long },
      { path: "b", content: `token ${KEY} here` },
      { path: "c", content: "c" },
      { path: "d", content: "d" },
      { path: "e", content: "e" },
      { path: "f", content: "f" },
      { path: 7, content: "not a path" },
    ];
    const setup = setupFrom({ zones: 2, files });
    expect(setup?.files.rows[0]).toEqual({ path: "a", content: "x".repeat(SETUP_TEXT.content), cut: true });
    expect(setup?.files.rows[1]?.content).toBe("token ccm_[redacted] here");
    expect(setup?.files.rows).toHaveLength(SETUP_ROWS.files);
    expect(setup?.files.left_out).toBe(2);
  });

  test("an answer not of the board's shape is none", () => {
    for (const body of [null, [], {}, { zones: -1, files: [] }, { zones: 1.5, files: [] }, { zones: "2", files: [] }, { zones: 2 }]) {
      expect(setupFrom(body)).toBeNull();
    }
  });
});

/** A core in this process, handed the owner's session as the app hands it, and its log. */
async function inProcessCore() {
  const logged: string[] = [];
  const runtime: Runtime = {
    fetch: (url, init) => fetch(url, init),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms, signal) => sleep(Math.min(ms, 5), signal),
    log: (message) => logged.push(message),
  };
  const client = new BoardClient({ ...runtime, sleep });
  const registry = new Registry(client, runtime);
  const writes = new Writes({ ...runtime, sleep }, client);
  const core = new Core(runtime, client, registry, undefined, undefined, undefined, writes, undefined, undefined, new AdminReads(runtime, client));
  const held = await core.handle(line({ id: 90, method: "session.set", params: { sessions: [{ base: stub.base, token: OWNER.session }] } }));
  expect(held).toEqual({ id: 90, result: { sessions: [{ base: stub.base }] } });
  await core.handle(line({ id: 91, method: "boards.set", params: { boards: [{ tenant: "pow", repo: "cc-app", base: stub.base, key: KEY }] } }));
  return { core, logged };
}

const line = (value: unknown) => JSON.stringify(value);

describe("the core's answers", () => {
  test("a connector made comes back with the machine the machines list names it by, and its URL in no log line and no other answer", async () => {
    const { core, logged } = await inProcessCore();
    const made = (await core.handle(
      line({ id: 2, method: "board.mint", params: { board: "pow/cc-app", action: "pair.connector", fields: { label: "Claude Code · cc-app" } } }),
    )) as { result: { url: string; machine: string } };
    expect(problems(MESSAGE_TYPES["board.mint.result"]!, made)).toEqual([]);
    const token = made.result.url.slice(made.result.url.lastIndexOf("/") + 1);
    expect(made.result.machine).toBe(createHash("sha256").update(token).digest("hex").slice(0, 12));
    // The board's own list names the connector by the same id, and with the label it was made with.
    const machines = (await core.handle(line({ id: 3, method: "admin.read", params: { board: "pow/cc-app", list: "machines" } }))) as {
      result: { machines: { rows: { id: string; label: string }[] } };
    };
    expect(machines.result.machines.rows).toContainEqual(expect.objectContaining({ id: made.result.machine, label: "Claude Code · cc-app" }));
    const setup = await core.handle(line({ id: 4, method: "setup.read", params: { board: "pow/cc-app" } }));
    for (const text of [...logged, JSON.stringify(machines), JSON.stringify(setup)]) {
      expect(text.includes(token)).toBe(false);
    }
    core.abortAll();
  });

  test("setup.read reads GET setup once, with this Mac's key and never the person's session, and says how it ended in one line", async () => {
    const { core, logged } = await inProcessCore();
    const from = stub.requests.length;
    const empty = await core.handle(line({ id: 2, method: "setup.read", params: { board: "pow/cc-app" } }));
    expect(empty).toEqual({ id: 2, result: { board: "pow/cc-app", status: "read", zones: 0, files: { rows: [], left_out: 0 } } });
    const sent = stub.requests.slice(from).filter((request) => request.path.endsWith("/setup"));
    expect(sent).toHaveLength(1);
    expect(sent[0]).toMatchObject({ method: "GET", path: "/v1/pow/cc-app/setup", authorized: true });
    expect(logged.filter((entry) => entry.startsWith("setup read "))).toEqual([expect.stringMatching(/^setup read pow\/cc-app: read, \d+ ms$/)]);
    // The answer the board keeps for a request with this Mac's key, and no other, is the one read.
    stub.next("/v1/pow/cc-app/setup", { body: { zones: 0, files: [{ path: "keyed", content: "with the Mac's key" }] } }, KEY);
    const keyed = (await core.handle(line({ id: 9, method: "setup.read", params: { board: "pow/cc-app" } }))) as { result: { files: { rows: { path: string }[] } } };
    expect(keyed.result.files.rows.map((file) => file.path)).toEqual(["keyed"]);

    stub.facts("pow/cc-app").zones.push(stubZone({ zone_id: "signing", name: "Signing", paths: ["app/scripts/signing/**"], secrets: true }));
    const wrote = (await core.handle(line({ id: 3, method: "setup.read", params: { board: "pow/cc-app" } }))) as {
      result: { zones: number; files: { rows: { path: string; content: string }[] } };
    };
    expect(problems(MESSAGE_TYPES["setup.read.result"]!, wrote)).toEqual([]);
    expect(wrote.result.zones).toBe(1);
    expect(wrote.result.files.rows.map((file) => file.path)).toEqual([".zones/zones.yml", ".zones/board.json", "AGENTS.md"]);
    expect(wrote.result.files.rows[0]?.content).toContain("app/scripts/signing/**");
    // The log says how it ended, and nothing of what the files hold.
    for (const entry of logged) {
      expect(entry.includes("signing")).toBe(false);
      expect(entry.includes(".zones")).toBe(false);
    }
    stub.facts("pow/cc-app").zones.splice(0);
    core.abortAll();
  });

  test("a board without the route, a board that refuses the key and a board the core holds no key for", async () => {
    const { core } = await inProcessCore();
    stub.next("/v1/pow/cc-app/setup", { status: 404, body: { error: "not found" } });
    const missing = await core.handle(line({ id: 2, method: "setup.read", params: { board: "pow/cc-app" } }));
    expect(missing).toEqual({ id: 2, result: example("setup.read.result.not-found").result });
    expect(problems(MESSAGE_TYPES["setup.read.result"]!, missing)).toEqual([]);
    stub.next("/v1/pow/cc-app/setup", { status: 200, body: { zones: "two" } });
    const odd = await core.handle(line({ id: 3, method: "setup.read", params: { board: "pow/cc-app" } }));
    expect(odd).toEqual({ id: 3, result: { board: "pow/cc-app", status: "refused", message: "pow/cc-app answered in a shape this app cannot read." } });
    expect(await core.handle(line({ id: 4, method: "setup.read", params: { board: "pow/other" } }))).toMatchObject({ id: 4, error: { code: "unknown_board" } });
    expect(await core.handle(line({ id: 5, method: "setup.read", params: { board: "pow/cc-app", extra: 1 } }))).toMatchObject({
      id: 5,
      error: { code: "invalid_params" },
    });
    core.abortAll();
  });
});
