// The hooks' socket (CC-52): in a folder of this user's own at 0700, refused otherwise; one
// line a connection, read back as a hook message or dropped; removed when the core stops.
import { afterAll, describe, expect, test } from "bun:test";
import { chmodSync, chownSync, existsSync, lstatSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { createConnection } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { HookLine, HookMessage } from "../../src/hook/message.ts";
import { CONNECTION_MS, HookListener, privateFolderProblem, SOCKET_FOLDER, socketFolder } from "../../src/sessions/socket.ts";

const root = mkdtempSync(join(tmpdir(), "cc-socket-"));
afterAll(() => rmSync(root, { recursive: true, force: true }));

const isRoot = process.getuid?.() === 0;

function tmp(name: string): string {
  const folder = join(root, name);
  mkdirSync(folder, { recursive: true });
  return folder;
}

function send(path: string, text: string, end = true): Promise<void> {
  return new Promise((resolve) => {
    const socket = createConnection({ path });
    socket.on("connect", () => {
      socket.write(text);
      if (end) socket.end();
    });
    socket.on("close", () => resolve());
    socket.on("error", () => resolve());
  });
}

const waitFor = async (check: () => boolean, ms = 2000) => {
  const until = performance.now() + ms;
  while (!check() && performance.now() < until) await Bun.sleep(10);
};

const message = (folder: string): HookMessage => ({ v: 1, event: "Stop", session_id: "s-1", cwd: folder, pid: 4242 });

describe("the hooks' folder", () => {
  test("is made at 0700 under TMPDIR when it is not there", () => {
    const folder = socketFolder(tmp("fresh"));
    expect(folder).toBe(join(root, "fresh", SOCKET_FOLDER));
    expect(lstatSync(folder).mode & 0o777).toBe(0o700);
    expect(privateFolderProblem(folder)).toBeNull();
    // And taken as it is the second time.
    expect(socketFolder(join(root, "fresh"))).toBe(folder);
  });

  test("is refused when anyone else may enter it, and left as it was", () => {
    const parent = tmp("open");
    mkdirSync(join(parent, SOCKET_FOLDER), { mode: 0o755 });
    chmodSync(join(parent, SOCKET_FOLDER), 0o755);
    expect(() => socketFolder(parent)).toThrow("its mode is 0755, not 0700");
    expect(lstatSync(join(parent, SOCKET_FOLDER)).mode & 0o777).toBe(0o755);
  });

  test("is refused when it is a link, even to a folder of this user's at 0700", () => {
    const parent = tmp("linked");
    const real = join(root, "real-private");
    mkdirSync(real, { mode: 0o700 });
    symlinkSync(real, join(parent, SOCKET_FOLDER));
    expect(() => socketFolder(parent)).toThrow("it is a link");
  });

  test("is refused when it is not a folder", () => {
    const parent = tmp("file");
    writeFileSync(join(parent, SOCKET_FOLDER), "x");
    expect(() => socketFolder(parent)).toThrow("it is not a folder");
  });

  test("is refused when it belongs to another user", () => {
    if (isRoot) {
      const parent = tmp("theirs");
      mkdirSync(join(parent, SOCKET_FOLDER), { mode: 0o700 });
      chownSync(join(parent, SOCKET_FOLDER), 12345, 12345);
      expect(() => socketFolder(parent)).toThrow("it belongs to user 12345");
    } else {
      // Not root, this test cannot give a folder away: the system's root folder is another user's.
      expect(privateFolderProblem("/")).toContain("it belongs to user 0");
    }
  });
});

describe("the hooks' listener", () => {
  test("takes one hook message a connection, drops any other line, and removes its socket when it closes", async () => {
    const folder = socketFolder(tmp("listen"));
    const heard: HookLine[] = [];
    const listener = new HookListener(folder, (said) => heard.push(said));
    await listener.listen();
    expect(lstatSync(listener.path).isSocket()).toBe(true);

    await send(listener.path, `${JSON.stringify(message(folder))}\n`);
    await waitFor(() => heard.length === 1);
    expect(heard).toEqual([message(folder)]);

    for (const line of [
      "not json\n",
      `${JSON.stringify({ ...message(folder), extra: 1 })}\n`,
      `${JSON.stringify({ ...message(folder), event: "SubagentStop" })}\n`,
      `${JSON.stringify({ ...message(folder), tool: "AskUserQuestion" })}\n`,
      `${JSON.stringify({ ...message(folder), pid: 1 })}\n`,
      JSON.stringify(message(folder)),
      `${"x".repeat(9000)}\n`,
    ]) {
      await send(listener.path, line);
    }
    await Bun.sleep(100);
    expect(heard.length).toBe(1);

    listener.close();
    expect(existsSync(listener.path)).toBe(false);
  });

  test("CC-65: takes a Codex turn's end as cc-hook sends it, and drops one with anything else, of the conversation least", async () => {
    const folder = socketFolder(tmp("codex"));
    const heard: HookLine[] = [];
    const listener = new HookListener(folder, (said) => heard.push(said));
    await listener.listen();
    try {
      const turn = {
        v: 1,
        engine: "codex",
        type: "agent-turn-complete",
        thread_id: "0199a213-81c0-7800-8aa1-bbab2a035a53",
        turn_id: "0199a213-8f1c-7d21-9c3e-2a0e5c1d9b77",
        cwd: folder,
        pid: process.pid,
      };
      await send(listener.path, `${JSON.stringify(turn)}\n`);
      const { thread_id: _thread, turn_id: _turn, ...noIds } = turn;
      await send(listener.path, `${JSON.stringify(noIds)}\n`);
      await waitFor(() => heard.length === 2);
      expect(heard).toEqual([turn, noIds] as HookLine[]);

      for (const line of [
        { ...turn, "input-messages": ["the person's prompt"] },
        { ...turn, "last-assistant-message": "Codex's answer" },
        { ...turn, client: "codex-tui" },
        { ...turn, engine: "claude" },
        { ...turn, type: "agent-turn-start" },
        { ...turn, thread_id: "has space" },
        { ...turn, cwd: "relative/folder" },
        { ...turn, pid: 1 },
        { ...turn, v: 2 },
      ]) {
        await send(listener.path, `${JSON.stringify(line)}\n`);
      }
      await Bun.sleep(100);
      expect(heard.length).toBe(2);
    } finally {
      listener.close();
    }
  });

  test("closes a connection that sends no line within its time", async () => {
    const folder = socketFolder(tmp("slow"));
    const listener = new HookListener(folder, () => {});
    await listener.listen();
    try {
      const started = performance.now();
      await send(listener.path, '{"v":1', false);
      const took = performance.now() - started;
      expect(took).toBeGreaterThanOrEqual(CONNECTION_MS - 100);
      expect(took).toBeLessThan(CONNECTION_MS + 1500);
    } finally {
      listener.close();
    }
  });

  test("leaves a socket another core listens on, and takes the place of one nobody answers on", async () => {
    const folder = socketFolder(tmp("stale"));
    const path = join(folder, "hook.sock");
    // Another core, in a process of its own, listening.
    const other = Bun.spawn(
      [process.execPath, "-e", `require("node:net").createServer().listen(${JSON.stringify(path)}, () => console.log("up")); setInterval(() => {}, 1000);`],
      { stdout: "pipe", stderr: "ignore" },
    );
    const reader = (other.stdout as ReadableStream<Uint8Array>).getReader();
    await reader.read();
    const busy = new HookListener(folder, () => {});
    await expect(busy.listen()).rejects.toThrow(`Another core listens at ${path}.`);
    // Killed, it leaves its socket behind, and nobody answers on it.
    other.kill(9);
    await other.exited;
    expect(lstatSync(path).isSocket()).toBe(true);
    const listener = new HookListener(folder, () => {});
    await listener.listen();
    expect(lstatSync(path).isSocket()).toBe(true);
    listener.close();
    expect(existsSync(path)).toBe(false);
  });

  test("refuses to replace what is not a socket", async () => {
    const folder = socketFolder(tmp("not-socket"));
    writeFileSync(join(folder, "hook.sock"), "x");
    const listener = new HookListener(folder, () => {});
    await expect(listener.listen()).rejects.toThrow("Something that is not a socket");
  });
});
