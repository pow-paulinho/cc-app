// cc-hook, compiled as the bundle carries it (CC-52): what it sends the core for each of
// CC-9's recorded payloads, and that it prints nothing and exits 0 within 2 seconds with no
// socket, a refused socket, a listener that never reads and a stdin that never closes.
//
// With CC_CORE_BIN, the tests run the cc-hook built beside that core (bun run build puts
// both in dist/); without it, they compile src/hook/main.ts into a scratch folder first.
import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer, type Server, type Socket } from "node:net";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { HOOK_EVENTS, readHookMessage } from "../../src/hook/message.ts";

const CORE_ROOT = join(import.meta.dir, "..", "..");
const PAYLOADS = join(CORE_ROOT, "..", "tools", "hooks-proof", "test", "payloads.json");
const scratch = mkdtempSync(join(tmpdir(), "cc-hook-"));
let hook = "";

beforeAll(() => {
  const built = process.env.CC_CORE_BIN ? join(dirname(process.env.CC_CORE_BIN), "cc-hook") : "";
  if (built && existsSync(built)) {
    hook = built;
    return;
  }
  hook = join(scratch, "cc-hook");
  const out = Bun.spawnSync(
    [
      process.execPath,
      "build",
      join(CORE_ROOT, "src", "hook", "main.ts"),
      "--compile",
      "--no-compile-autoload-dotenv",
      "--no-compile-autoload-bunfig",
      "--outfile",
      hook,
    ],
    { cwd: CORE_ROOT, stdout: "pipe", stderr: "pipe" },
  );
  if (out.exitCode !== 0) throw new Error(`cannot compile cc-hook: ${out.stderr.toString()}`);
});

afterAll(() => rmSync(scratch, { recursive: true, force: true }));

/** CC-9's recorded inputs, one a label, with their placeholders filled in. */
function payloads(session: string, cwd: string): Array<[label: string, text: string]> {
  const raw = JSON.parse(readFileSync(PAYLOADS, "utf8")) as Record<string, unknown>;
  return Object.entries(raw)
    .filter(([label]) => label !== "_about")
    .map(([label, value]) => [
      label,
      JSON.stringify(value)
        .replaceAll("{{SESSION}}", session)
        .replaceAll("{{CWD}}", cwd)
        .replaceAll("{{TRANSCRIPT}}", "/CANARY-transcripts/session.jsonl"),
    ]);
}

type Ran = { status: number | null; stdout: string; stderr: string; ms: number };

async function runHook(socket: string, stdin: string | "open"): Promise<Ran> {
  const started = performance.now();
  const child = Bun.spawn([hook, socket], {
    stdin: stdin === "open" ? "pipe" : new Blob([stdin]),
    stdout: "pipe",
    stderr: "pipe",
    env: { PATH: "/usr/bin:/bin" },
  });
  const [stdout, stderr, status] = await Promise.all([
    new Response(child.stdout).text(),
    new Response(child.stderr).text(),
    child.exited,
  ]);
  return { status, stdout, stderr, ms: performance.now() - started };
}

/** A listener that keeps each line it is sent, as the core's would. */
async function listener(path: string): Promise<{ server: Server; lines: string[] }> {
  const lines: string[] = [];
  const server = createServer((socket) => {
    let text = "";
    socket.setEncoding("utf8");
    socket.on("data", (chunk) => (text += chunk));
    socket.on("end", () => {
      if (text !== "") lines.push(text);
    });
  });
  await new Promise<void>((resolve) => server.listen(path, resolve));
  return { server, lines };
}

/** A listener that takes each connection and never reads from it or closes it. */
async function silentListener(path: string): Promise<{ server: Server; held: Socket[] }> {
  const held: Socket[] = [];
  const server = createServer((socket) => {
    socket.pause();
    held.push(socket);
  });
  await new Promise<void>((resolve) => server.listen(path, resolve));
  return { server, held };
}

function privateFolder(name: string): string {
  const folder = join(scratch, name);
  mkdirSync(folder, { mode: 0o700 });
  return folder;
}

const waitFor = async (check: () => boolean, ms = 2000) => {
  const until = performance.now() + ms;
  while (!check() && performance.now() < until) await Bun.sleep(10);
};

describe("cc-hook sends the core only what the core reads", () => {
  test("one line for each of CC-9's recorded payloads, with its event, tool and notification, and no other value", async () => {
    const folder = privateFolder("payloads");
    const socket = join(folder, "hook.sock");
    const { server, lines } = await listener(socket);
    const session = "0f6c7a52-2b2b-4c52-9a52-00000000cc52";
    try {
      const all = payloads(session, folder);
      expect(all.length).toBe(15);
      for (const [label, text] of all) {
        const before = lines.length;
        const ran = await runHook(socket, text);
        expect({ label, status: ran.status, stdout: ran.stdout, stderr: ran.stderr }).toEqual({ label, status: 0, stdout: "", stderr: "" });
        await waitFor(() => lines.length > before);
        expect(lines.length).toBe(before + 1);
        const line = lines[before]!;
        expect(line.endsWith("\n")).toBe(true);
        expect(line).not.toContain("CANARY");
        const message = readHookMessage(line.trimEnd());
        const [event, matcher] = label.split(":");
        expect(message).toEqual({
          v: 1,
          event: event as (typeof HOOK_EVENTS)[number],
          session_id: session,
          cwd: folder,
          ...(event === "PreToolUse" ? { tool: matcher } : {}),
          ...(event === "Notification" ? { notification: matcher } : {}),
          // The hook's parent: here this test, in a session Claude Code.
          pid: process.pid,
        } as never);
      }
    } finally {
      server.close();
    }
  });

  test("nothing for input the core does not rely on: not JSON, another event, no session, a relative folder, too long", async () => {
    const folder = privateFolder("refused-input");
    const socket = join(folder, "hook.sock");
    const { server, lines } = await listener(socket);
    const base = { session_id: "s-1", cwd: folder, hook_event_name: "Stop" };
    try {
      for (const input of [
        "not json",
        "[1,2]",
        JSON.stringify({ ...base, hook_event_name: "SubagentStop" }),
        JSON.stringify({ ...base, session_id: undefined }),
        JSON.stringify({ ...base, session_id: "has space" }),
        JSON.stringify({ ...base, cwd: "relative/folder" }),
        JSON.stringify({ ...base, cwd: `/${"x".repeat(1100)}` }),
        `{"session_id":"s-1","cwd":"${folder}","hook_event_name":"Stop","pad":"${"x".repeat(17 * 1024 * 1024)}"}`,
      ]) {
        const ran = await runHook(socket, input);
        expect({ status: ran.status, stdout: ran.stdout, stderr: ran.stderr }).toEqual({ status: 0, stdout: "", stderr: "" });
      }
      await Bun.sleep(100);
      expect(lines).toEqual([]);
    } finally {
      server.close();
    }
  });
});

describe("cc-hook prints nothing and exits 0 within 2 seconds", () => {
  const input = () => JSON.stringify({ session_id: "s-2", cwd: scratch, hook_event_name: "Stop" });

  test("with no socket", async () => {
    const ran = await runHook(join(privateFolder("missing"), "hook.sock"), input());
    expect(ran).toMatchObject({ status: 0, stdout: "", stderr: "" });
    expect(ran.ms).toBeLessThan(2000);
  });

  test("with a refused socket: a file where the socket should be", async () => {
    const path = join(privateFolder("refused"), "hook.sock");
    writeFileSync(path, "not a socket");
    const ran = await runHook(path, input());
    expect(ran).toMatchObject({ status: 0, stdout: "", stderr: "" });
    expect(ran.ms).toBeLessThan(2000);
  });

  test("with a refused socket: one a listener left behind, which nobody answers on", async () => {
    const path = join(privateFolder("stale"), "hook.sock");
    // A listener killed before it could remove its socket.
    const listening = `require("node:net").createServer().listen(${JSON.stringify(path)}, () => process.kill(process.pid, "SIGKILL"))`;
    await Bun.spawn([process.execPath, "-e", listening], { stdout: "ignore", stderr: "ignore" }).exited;
    expect(lstatSync(path).isSocket()).toBe(true);
    const ran = await runHook(path, input());
    expect(ran).toMatchObject({ status: 0, stdout: "", stderr: "" });
    expect(ran.ms).toBeLessThan(2000);
  });

  test("with a listener that takes the connection and never reads", async () => {
    const path = join(privateFolder("silent"), "hook.sock");
    const { server, held } = await silentListener(path);
    try {
      const ran = await runHook(path, input());
      expect(ran).toMatchObject({ status: 0, stdout: "", stderr: "" });
      expect(ran.ms).toBeLessThan(2000);
      expect(held.length).toBe(1);
    } finally {
      for (const socket of held) socket.destroy();
      server.close();
    }
  });

  test("with a stdin that never closes", async () => {
    const path = join(privateFolder("open-stdin"), "hook.sock");
    const { server, lines } = await listener(path);
    try {
      const ran = await runHook(path, "open");
      expect(ran).toMatchObject({ status: 0, stdout: "", stderr: "" });
      expect(ran.ms).toBeLessThan(2000);
      expect(lines).toEqual([]);
    } finally {
      server.close();
    }
  });

  test("with no argument at all", async () => {
    const started = performance.now();
    const child = Bun.spawn([hook], { stdin: new Blob([input()]), stdout: "pipe", stderr: "pipe", env: { PATH: "/usr/bin:/bin" } });
    const [stdout, stderr, status] = await Promise.all([new Response(child.stdout).text(), new Response(child.stderr).text(), child.exited]);
    expect({ status, stdout, stderr }).toEqual({ status: 0, stdout: "", stderr: "" });
    expect(performance.now() - started).toBeLessThan(2000);
  });
});
