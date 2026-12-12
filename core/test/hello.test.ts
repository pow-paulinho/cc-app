// Tests for the skeleton core: the hello answer, and the process's life on the pipe.
//
// The process tests run the TypeScript source with bun, or, when CC_CORE_BIN names
// a compiled core, that executable. CI runs them both ways.

import { describe, expect, test } from "bun:test";
import { join } from "node:path";
import pkg from "../package.json" with { type: "json" };
import { BoardClient } from "../src/board/client.ts";
import { Registry } from "../src/board/registry.ts";
import { Core, NAME, VERSION } from "../src/protocol/dispatch.ts";
import { PROTOCOL } from "../src/protocol/messages.ts";
import type { Runtime } from "../src/runtime/index.ts";

/** A core with no network: these tests only send it lines that need none. */
function offlineCore(logged: string[] = []): Core {
  const runtime: Runtime = {
    fetch: () => Promise.reject(new Error("no network in this test")),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms) => Bun.sleep(ms),
    log: (message) => logged.push(message),
  };
  const client = new BoardClient(runtime);
  return new Core(runtime, client, new Registry(client, runtime));
}
const answer = (line: string) => offlineCore().handle(line);

const CORE_DIR = join(import.meta.dir, "..");
const COMPILED = process.env.CC_CORE_BIN;

describe("answer", () => {
  test("hello returns the core's name, version and protocol, and echoes the id", async () => {
    expect(await answer('{"id":1,"method":"hello"}')).toEqual({
      id: 1,
      result: { name: "cc-core", version: pkg.version, protocol: 1 },
    });
    expect(await answer('{"id":"a-7","method":"hello"}')).toMatchObject({ id: "a-7" });
  });

  test("the version is the package's", () => {
    expect(NAME).toBe("cc-core");
    expect(VERSION).toBe(pkg.version);
    expect(PROTOCOL).toBe(1);
  });

  test("a blank line is not a request", async () => {
    expect(await answer("")).toBeNull();
    expect(await answer("   ")).toBeNull();
  });

  test("a method that is not a string is malformed, however deep it is nested", async () => {
    expect(await answer('{"id":4}')).toMatchObject({ id: 4, error: { code: "malformed" } });
    expect(await answer('{"id":5,"method":{"name":"hello"}}')).toMatchObject({ id: 5, error: { code: "malformed" } });
    const deep = "[".repeat(100_000) + "]".repeat(100_000);
    expect(await answer(`{"id":6,"method":${deep}}`)).toMatchObject({ id: 6, error: { code: "malformed" } });
  });

  test("an unknown method is named in the error, cut short when it is long", async () => {
    expect(await answer('{"id":7,"method":"nope"}')).toEqual({
      id: 7,
      error: { code: "unknown_method", message: 'This core does not know the method "nope".' },
    });
    const long = await answer(JSON.stringify({ id: 8, method: "x".repeat(10_000) }));
    expect(long).toMatchObject({ id: 8, error: { code: "unknown_method" } });
    expect(JSON.stringify(long).length).toBeLessThan(300);
  });
});

/** The command that runs the core: the compiled executable, or the source with bun. */
const CORE_COMMAND = COMPILED ? [COMPILED] : [process.execPath, "run", join(CORE_DIR, "src/main.ts")];

/** Start the core, or a command around it, with nothing but PATH in its environment. */
function startCore(cmd: string[] = CORE_COMMAND) {
  return Bun.spawn(cmd, {
    cwd: CORE_DIR,
    stdin: "pipe",
    stdout: "pipe",
    stderr: "pipe",
    env: { PATH: process.env.PATH ?? "/usr/bin:/bin" },
  });
}

/** Read stdout until `count` complete lines have arrived, or the stream ends. */
async function readLines(stream: ReadableStream<Uint8Array>, count: number): Promise<string[]> {
  const reader = stream.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  const lines: string[] = [];
  while (lines.length < count) {
    const { value, done } = await reader.read();
    if (done) break;
    buffer += decoder.decode(value, { stream: true });
    let newline = buffer.indexOf("\n");
    while (newline !== -1) {
      lines.push(buffer.slice(0, newline));
      buffer = buffer.slice(newline + 1);
      newline = buffer.indexOf("\n");
    }
  }
  reader.releaseLock();
  return lines;
}

/** Milliseconds until the process exits, or Infinity if it is still running after `limit`. */
async function msUntilExit(proc: ReturnType<typeof startCore>, limit: number): Promise<number> {
  const started = performance.now();
  const outcome = await Promise.race([
    proc.exited.then(() => "exited" as const),
    Bun.sleep(limit).then(() => "running" as const),
  ]);
  if (outcome === "running") {
    proc.kill();
    return Infinity;
  }
  return performance.now() - started;
}

describe(COMPILED ? `the compiled core (${COMPILED})` : "the core run from source", () => {
  test("answers hello over stdin and stdout", async () => {
    const core = startCore();
    core.stdin.write('{"id":1,"method":"hello"}\n');
    await core.stdin.flush();
    const [line] = await readLines(core.stdout, 1);
    expect(JSON.parse(line ?? "null")).toEqual({
      id: 1,
      result: { name: "cc-core", version: pkg.version, protocol: 1 },
    });
    await core.stdin.end();
    await core.exited;
  });

  test("ends a line only at a newline: a carriage return inside one is JSON's whitespace", async () => {
    const core = startCore();
    core.stdin.write('{"id":1,\r"method":"hello"}\r\n{"id":2,"method":"hello"}');
    await core.stdin.flush();
    await core.stdin.end();
    // The second request has no newline after it: the end of stdin ends it.
    const lines = await readLines(core.stdout, 2);
    expect(lines.map((line) => JSON.parse(line).id)).toEqual([1, 2]);
    await core.exited;
  });

  test("answers two requests sent in one write, in order", async () => {
    const core = startCore();
    core.stdin.write('{"id":1,"method":"hello"}\n{"id":2,"method":"hello"}\n');
    await core.stdin.flush();
    const lines = await readLines(core.stdout, 2);
    expect(lines.map((l) => JSON.parse(l).id)).toEqual([1, 2]);
    await core.stdin.end();
    await core.exited;
  });

  test("keeps answering after a line it cannot use", async () => {
    const core = startCore();
    const deep = "[".repeat(100_000) + "]".repeat(100_000);
    core.stdin.write(`{"id":1,"method":${deep}}\n{"id":2,"method":"hello"}\n`);
    await core.stdin.flush();
    const lines = await readLines(core.stdout, 2);
    expect(lines.map((l) => JSON.parse(l))).toEqual([
      { id: 1, error: { code: "malformed", message: "A request names its method in a string." } },
      { id: 2, result: { name: "cc-core", version: pkg.version, protocol: 1 } },
    ]);
    await core.stdin.end();
    expect(await core.exited).toBe(0);
  });

  test("delivers every answer before it exits, even when they back up in the pipe", async () => {
    // Bun.spawn drains a child's stdout as fast as it fills, so the slow reader here is
    // a shell that waits a second before reading. Until then the answers fill the pipe
    // and queue up in the core, and its stdin has long closed.
    const core = startCore(["/bin/sh", "-c", '"$@" | { sleep 1; cat; }', "sh", ...CORE_COMMAND]);
    const count = 5000;
    let requests = "";
    for (let id = 1; id <= count; id++) requests += `{"id":${id},"method":"hello"}\n`;
    core.stdin.write(requests);
    await core.stdin.end();
    const lines = await readLines(core.stdout, count + 1);
    expect(lines.length).toBe(count);
    expect(JSON.parse(lines[count - 1] ?? "null")).toMatchObject({ id: count, result: { name: "cc-core" } });
    await core.exited;
  });

  test("exits within one second after stdin closes, with status 0", async () => {
    const core = startCore();
    core.stdin.write('{"id":1,"method":"hello"}\n');
    await core.stdin.flush();
    await readLines(core.stdout, 1);
    await core.stdin.end();
    const ms = await msUntilExit(core, 1000);
    expect(ms).toBeLessThan(1000);
    expect(await core.exited).toBe(0);
  });

  test("exits within one second when stdin closes before any request", async () => {
    const core = startCore();
    await core.stdin.end();
    expect(await msUntilExit(core, 1000)).toBeLessThan(1000);
  });
});
