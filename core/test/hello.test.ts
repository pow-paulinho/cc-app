// Tests for the skeleton core: the hello answer, and the process's life on the pipe.
//
// The process tests run the TypeScript source with bun, or, when CC_CORE_BIN names
// a compiled core, that executable. CI runs them both ways.

import { describe, expect, test } from "bun:test";
import { join } from "node:path";
import pkg from "../package.json" with { type: "json" };
import { answer, NAME, PROTOCOL, VERSION } from "../src/protocol.ts";

const CORE_DIR = join(import.meta.dir, "..");
const COMPILED = process.env.CC_CORE_BIN;

describe("answer", () => {
  test("hello returns the core's name, version and protocol, and echoes the id", () => {
    expect(answer('{"id":1,"method":"hello"}')).toEqual({
      id: 1,
      result: { name: "cc-core", version: pkg.version, protocol: 1 },
    });
    expect(answer('{"id":"a-7","method":"hello"}')).toMatchObject({ id: "a-7" });
  });

  test("the version is the package's", () => {
    expect(NAME).toBe("cc-core");
    expect(VERSION).toBe(pkg.version);
    expect(PROTOCOL).toBe(1);
  });

  test("a blank line is not a request", () => {
    expect(answer("")).toBeNull();
    expect(answer("   ")).toBeNull();
  });
});

/** Start the core with nothing but PATH in its environment. */
function startCore() {
  const cmd = COMPILED ? [COMPILED] : [process.execPath, "run", join(CORE_DIR, "src/main.ts")];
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

  test("answers two requests sent in one write, in order", async () => {
    const core = startCore();
    core.stdin.write('{"id":1,"method":"hello"}\n{"id":2,"method":"hello"}\n');
    await core.stdin.flush();
    const lines = await readLines(core.stdout, 2);
    expect(lines.map((l) => JSON.parse(l).id)).toEqual([1, 2]);
    await core.stdin.end();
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
