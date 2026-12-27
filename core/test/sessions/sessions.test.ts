// This Mac's sessions as the core holds them (CC-52): placed by the hooks, added by a
// stand-in `claude agents --json` without doubles, bound to their branch, board and task,
// and told apart by who started them. CC-65: and Codex's beside them, from a stand-in codex
// ps names and lsof places, the turn's end cc-hook sends for Codex's notify, and what a
// stand-in herdr-core says of the terminals the app started for Codex. The last part runs the
// core's herdr-core against a scratch core of Linux's hc 0.1.23, named by CC_HC_BIN, and is
// skipped without it.
import { afterAll, describe, expect, test } from "bun:test";
import { chmodSync, copyFileSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";

const rm = (path: string) => rmSync(path, { force: true });
import { createConnection, createServer } from "node:net";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { type CodexMessage, type HookMessage, hookMessage } from "../../src/hook/message.ts";
import type { Runtime } from "../../src/runtime/index.ts";
import { HERDR_CALLS, herdrEnv, herdrHome, readTerminals, RUN_METHOD } from "../../src/sessions/herdr.ts";
import { isCodexProgram, lsofName, lsofPath, processParents, type Programs, type Ran } from "../../src/sessions/programs.ts";
import { LocalSessions, type SessionRow, type SessionsView } from "../../src/sessions/sessions.ts";
import { makeCheckouts } from "./git-fixtures.ts";
import { EXPECTED, recordedPayloads } from "./payloads.ts";

const REPO = join(import.meta.dir, "..", "..", "..");
const root = mkdtempSync(join(tmpdir(), "cc-sessions-"));
const checkouts = makeCheckouts(join(root, "code"));
const home = join(root, "home");
mkdirSync(home);
const opened: LocalSessions[] = [];

afterAll(() => {
  for (const sessions of opened) sessions.stop();
  rmSync(root, { recursive: true, force: true });
});

/** A runtime whose two clocks the test moves, with real, short sleeps. */
function testRuntime() {
  const clock = { wall: Date.parse("2026-12-27T10:00:00.000Z"), mono: 1_000_000 };
  const runtime: Runtime = {
    fetch: () => Promise.reject(new Error("the sessions reach no network")),
    now: () => clock.wall,
    monotonic: () => clock.mono,
    sleep: (ms) => Bun.sleep(ms),
    log: () => {},
  };
  return { runtime, clock };
}

function shortTmp(): string {
  // Short, as a socket's path must be: the system allows 107 bytes on Linux and 103 on macOS.
  const folder = mkdtempSync("/tmp/ccs-");
  chmodSync(folder, 0o700);
  return folder;
}

function open(env: Record<string, string>, extra: { hc?: string; configHome?: string; hook?: string } = {}) {
  const { runtime, clock } = testRuntime();
  // CC-65: the Codex sessions the core looks for are this test's own, whatever else the machine runs.
  const sessions = new LocalSessions(runtime, { env, codexUnder: root, ...extra });
  opened.push(sessions);
  return { sessions, clock };
}

async function view(sessions: LocalSessions, params: { claude?: string } = {}): Promise<SessionsView> {
  const answer = await sessions.view(params);
  if (!("view" in answer)) throw new Error("the view was unchanged");
  return answer.view;
}

const row = (v: SessionsView, id: string): SessionRow | undefined => v.sessions.rows.find((r) => r.id === id);

function sendLine(path: string, line: string): Promise<void> {
  return new Promise((resolve) => {
    const socket = createConnection({ path });
    socket.on("connect", () => socket.end(line));
    socket.on("close", () => resolve());
    socket.on("error", () => resolve());
  });
}

const message = (event: HookMessage["event"], session: string, cwd: string, pid: number, more: Partial<HookMessage> = {}): HookMessage => ({
  v: 1,
  event,
  session_id: session,
  cwd,
  pid,
  ...more,
});

/** A process that stays up: a shell and, under it, a sleep. Both are ended at the end of the file. */
const longLived: number[] = [];
async function shellWithChild(): Promise<{ shell: number; child: number }> {
  const proc = Bun.spawn(["/bin/sh", "-c", "/bin/sleep 300 & echo $!; wait"], { stdout: "pipe", stderr: "ignore" });
  const reader = (proc.stdout as ReadableStream<Uint8Array>).getReader();
  const { value } = await reader.read();
  reader.releaseLock();
  const child = Number(new TextDecoder().decode(value).trim());
  longLived.push(child, proc.pid);
  return { shell: proc.pid, child };
}
afterAll(() => {
  for (const pid of longLived) {
    try {
      process.kill(pid, "SIGKILL");
    } catch {}
  }
});

describe("where the core listens, and what it has not got", () => {
  test("with no TMPDIR, it has no folder for its socket and says so; with no herdr-core beside it, it says it carries none", async () => {
    const { sessions } = open({ HOME: home });
    const v = await view(sessions);
    expect(v.hooks).toEqual({ status: "failed", message: "The core has no TMPDIR, so it has no folder of its own for its sockets." });
    expect(v.herdr).toEqual({ status: "missing", message: "The app carries no herdr-core beside its core." });
    expect(v.agents).toEqual({ status: "off", message: "The app named no claude, so the core does not run claude agents --json." });
    expect(v.sessions).toEqual({ rows: [], left_out: 0 });
  });

  test("it refuses a socket folder that is not this user's own at 0700, and says why", async () => {
    const tmp = shortTmp();
    mkdirSync(join(tmp, "cc-for-mac"), { mode: 0o755 });
    chmodSync(join(tmp, "cc-for-mac"), 0o755);
    const { sessions } = open({ HOME: home, TMPDIR: tmp });
    const v = await view(sessions);
    expect(v.hooks.status).toBe("failed");
    expect(v.hooks.message).toBe(`The core refuses the hooks' folder ${join(tmp, "cc-for-mac")}: its mode is 0755, not 0700.`);
    expect(existsSync(join(tmp, "cc-for-mac", "hook.sock"))).toBe(false);
    rmSync(tmp, { recursive: true, force: true });
  });

  test("it listens in a 0700 folder of this user's own under TMPDIR, a hook places its session there, and the socket goes when it stops", async () => {
    const tmp = shortTmp();
    const { sessions, clock } = open({ HOME: home, TMPDIR: tmp });
    let v = await view(sessions);
    const socket = join(tmp, "cc-for-mac", "hook.sock");
    expect(v.hooks).toEqual({ status: "listening", socket });
    expect(lstatSync(join(tmp, "cc-for-mac")).mode & 0o777).toBe(0o700);

    await sendLine(socket, `${JSON.stringify(message("UserPromptSubmit", "sess-task", checkouts.task, process.pid))}\n`);
    for (let i = 0; i < 100 && !row(v, "sess-task"); i++) {
      await Bun.sleep(10);
      clock.mono += 11_000;
      v = await view(sessions);
    }
    expect(row(v, "sess-task")).toEqual({
      id: "sess-task",
      engine: "claude",
      cwd: checkouts.task,
      branch: "task/CC-52-the-app-keeps-its-own-herdr-core",
      board: "pow/cc-app",
      task: "CC-52",
      started_by: "you",
      state: "working",
      since: "2026-12-27T10:00:00.000Z",
      pid: process.pid,
      heard_from: "hooks",
    });
    sessions.stop();
    expect(existsSync(socket)).toBe(false);
    rmSync(tmp, { recursive: true, force: true });
  });
});

describe("the hooks place a session's state", () => {
  test("each recorded payload in turn: its state, and a notification changes none a hook placed", async () => {
    const { sessions, clock } = open({ HOME: home });
    await view(sessions);
    const session = "0f6c7a52-2b2b-4c52-9a52-00000000cc52";
    let last: SessionRow | undefined;
    for (const [label, input] of recordedPayloads(session, checkouts.main)) {
      clock.wall += 1000;
      clock.mono += 1000;
      sessions.hear(hookMessage(input, process.pid)!);
      const now = row(await view(sessions), session)!;
      const expected = EXPECTED[label] as { state?: { state: string; waitingFor?: string } };
      if (expected.state) {
        expect({ label, state: now.state, waiting_for: now.waiting_for }).toEqual({
          label,
          state: expected.state.state as never,
          waiting_for: expected.state.waitingFor as never,
        });
      } else {
        // A hint: the state the hooks placed stays, and so does its time.
        expect({ label, state: now.state, since: now.since }).toEqual({ label, state: last!.state, since: last!.since });
      }
      last = now;
    }
    expect(last?.state).toBe("ended");
  });

  test("a session no hook has placed takes a notification's hint", async () => {
    const { sessions } = open({ HOME: home });
    await view(sessions);
    sessions.hear(message("Notification", "hinted", checkouts.main, process.pid, { notification: "permission_prompt" }));
    expect(row(await view(sessions), "hinted")).toMatchObject({ state: "waiting", waiting_for: "permission" });
    sessions.hear(message("Notification", "hinted", checkouts.main, process.pid, { notification: "idle_prompt" }));
    expect(row(await view(sessions), "hinted")?.state).toBe("turn_ended");
  });

  test("a session whose process has gone has ended, once the processes were read after it was heard from", async () => {
    const { sessions, clock } = open({ HOME: home });
    await view(sessions);
    const gone = Bun.spawn(["/bin/true"]);
    await gone.exited;
    sessions.hear(message("SessionStart", "gone", checkouts.main, gone.pid));
    expect(row(await view(sessions), "gone")?.state).toBe("started");
    clock.mono += 2500;
    clock.wall += 2500;
    const ended = row(await view(sessions), "gone");
    expect(ended).toMatchObject({ state: "ended", since: "2026-12-27T10:00:02.500Z" });
  });

  test("the view is unchanged until something in it changes", async () => {
    const { sessions } = open({ HOME: home });
    const first = await sessions.view({});
    expect("view" in first).toBe(true);
    const again = await sessions.view({ revision: first.revision });
    expect(again).toEqual({ revision: first.revision, unchanged: true });
    sessions.hear(message("SessionStart", "new", checkouts.main, process.pid));
    const changed = await sessions.view({ revision: first.revision });
    expect("view" in changed && changed.revision !== first.revision).toBe(true);
  });
});

describe("claude agents --json adds the sessions no hook reported, without doubles", () => {
  const bin = join(root, "bin");
  const claude = join(bin, "claude");
  mkdirSync(bin, { recursive: true });
  writeFileSync(
    claude,
    [
      "#!/bin/sh",
      "# A stand-in for claude agents --json: prints the list the test wrote, counts its runs and notes its environment.",
      'here="$(dirname "$0")"',
      '[ "$1" = agents ] && [ "$2" = --json ] && [ $# -eq 2 ] || exit 64',
      'echo run >> "$here/runs"',
      '/usr/bin/env > "$here/env"',
      'cat "$here/agents.json"',
      "",
    ].join("\n"),
    { mode: 0o755 },
  );
  const runs = () => (existsSync(join(bin, "runs")) ? readFileSync(join(bin, "runs"), "utf8").trim().split("\n").length : 0);
  const list = (entries: unknown[]) => writeFileSync(join(bin, "agents.json"), JSON.stringify(entries));

  test("at the first request and every 30 seconds, merged with the hooks' sessions by id, else by process", async () => {
    const { shell, child } = await shellWithChild();
    process.env.CC_SESSIONS_CANARY = "the core's own environment";
    const { sessions, clock } = open({ HOME: home });
    await view(sessions);
    sessions.hear(message("PermissionRequest", "from-hook", checkouts.task, shell));
    sessions.hear(message("Stop", "by-pid", checkouts.main, child));
    list([
      // The hooks' own session, by its id: the hooks' state stays.
      { cwd: checkouts.task, kind: "interactive", startedAt: 1, sessionId: "from-hook", pid: shell, status: "busy" },
      // The hooks' other session, listed without its id: matched by its process.
      { cwd: checkouts.main, kind: "interactive", startedAt: 2, pid: child, status: "idle", name: "tidy up" },
      // A session no hook told of, started before the app.
      { cwd: checkouts.noBoard, kind: "interactive", startedAt: 3, sessionId: "before-the-app", pid: process.pid, status: "waiting", waitingFor: "input needed" },
      // A background session, by its short id alone.
      { cwd: checkouts.main, kind: "background", startedAt: 4, id: "bg7", state: "working" },
    ]);
    const v = await view(sessions, { claude });
    expect(runs()).toBe(1);
    expect(v.agents).toEqual({ status: "polling" });
    expect(v.sessions.rows.map((r) => r.id).sort()).toEqual(["agent:bg7", "before-the-app", "by-pid", "from-hook"]);
    expect(row(v, "from-hook")).toMatchObject({ state: "waiting", waiting_for: "permission", heard_from: "hooks" });
    expect(row(v, "by-pid")).toMatchObject({ state: "turn_ended", name: "tidy up", heard_from: "hooks" });
    expect(row(v, "before-the-app")).toMatchObject({
      cwd: checkouts.noBoard,
      branch: "task/CC-7-no-board-here",
      state: "waiting",
      waiting_for: "question",
      pid: process.pid,
      heard_from: "agents",
    });
    expect(row(v, "before-the-app")?.board).toBeUndefined();
    expect(row(v, "before-the-app")?.task).toBeUndefined();
    expect(row(v, "agent:bg7")).toMatchObject({ state: "working", heard_from: "agents", board: "pow/cc-app" });

    // claude got an environment of the core's making, not the core's own.
    const env = readFileSync(join(bin, "env"), "utf8");
    expect(env).toContain(`HOME=${home}\n`);
    expect(env).toContain("PATH=/usr/bin:/bin\n");
    expect(env).toContain("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1\n");
    expect(env).not.toContain("CC_SESSIONS_CANARY");
    delete process.env.CC_SESSIONS_CANARY;

    // Not again within 30 seconds; again after.
    clock.mono += 29_000;
    await view(sessions, { claude });
    expect(runs()).toBe(1);
    clock.mono += 2000;
    list([{ cwd: checkouts.task, kind: "interactive", startedAt: 1, sessionId: "from-hook", pid: shell, status: "busy" }]);
    const later = await view(sessions, { claude });
    expect(runs()).toBe(2);
    // The sessions only the list knew, which it no longer holds, have ended; the hooks' stay as they were.
    expect(row(later, "before-the-app")?.state).toBe("ended");
    expect(row(later, "agent:bg7")?.state).toBe("ended");
    expect(row(later, "from-hook")?.state).toBe("waiting");
    expect(later.sessions.rows.length).toBe(4);
  });

  test("a hook from a session the list held by its process alone takes its place, and makes no double", async () => {
    rmSync(join(bin, "runs"), { force: true });
    const { sessions } = open({ HOME: home });
    list([{ cwd: checkouts.main, kind: "interactive", startedAt: 1, pid: process.pid, status: "busy" }]);
    let v = await view(sessions, { claude });
    expect(v.sessions.rows.map((r) => r.id)).toEqual([`pid:${process.pid}`]);
    sessions.hear(message("PermissionRequest", "now-with-an-id", checkouts.main, process.pid));
    v = await view(sessions, { claude });
    expect(v.sessions.rows.map((r) => r.id)).toEqual(["now-with-an-id"]);
    expect(row(v, "now-with-an-id")).toMatchObject({ state: "waiting", heard_from: "hooks" });
  });

  test("a request that names no claude stops the list: no run, and the sessions only the list knew leave the view", async () => {
    rm(join(bin, "runs"));
    const { shell } = await shellWithChild();
    const { sessions, clock } = open({ HOME: home });
    list([
      { cwd: checkouts.main, kind: "interactive", startedAt: 1, sessionId: "listed-only", pid: process.pid, status: "busy" },
      { cwd: checkouts.task, kind: "interactive", startedAt: 2, sessionId: "hooked", pid: shell, status: "idle" },
    ]);
    sessions.hear(message("PermissionRequest", "hooked", checkouts.task, shell));
    let v = await view(sessions, { claude });
    expect(v.sessions.rows.map((r) => r.id).sort()).toEqual(["hooked", "listed-only"]);
    expect(runs()).toBe(1);
    clock.mono += 31_000;
    v = await view(sessions);
    expect(runs()).toBe(1);
    expect(v.agents).toEqual({ status: "off", message: "The app named no claude, so the core does not run claude agents --json." });
    expect(v.sessions.rows.map((r) => r.id)).toEqual(["hooked"]);
    // Named again, it lists again at once.
    v = await view(sessions, { claude });
    expect(runs()).toBe(2);
    expect(v.sessions.rows.map((r) => r.id).sort()).toEqual(["hooked", "listed-only"]);
  });

  test("with no claude named it does not poll, and says so; a claude that is not absolute or not named claude is refused", async () => {
    rmSync(join(bin, "runs"), { force: true });
    const { sessions } = open({ HOME: home });
    expect((await view(sessions)).agents.status).toBe("off");
    expect(runs()).toBe(0);
    await expect(sessions.view({ claude: "claude" })).rejects.toThrow("claude must be an absolute path");
    await expect(sessions.view({ claude: "/bin/sh" })).rejects.toThrow("claude must be an absolute path");
    expect(runs()).toBe(0);
  });

  test("a claude that fails or prints what the core cannot read: the view says so", async () => {
    const failing = join(root, "failing", "claude");
    mkdirSync(join(root, "failing"));
    writeFileSync(failing, "#!/bin/sh\nexit 3\n", { mode: 0o755 });
    const { sessions } = open({ HOME: home });
    expect((await view(sessions, { claude: failing })).agents).toEqual({ status: "failed", message: "claude agents --json failed (exit 3)." });
    const junk = join(root, "junk", "claude");
    mkdirSync(join(root, "junk"));
    writeFileSync(junk, "#!/bin/sh\necho 'Welcome to Claude Code'\n", { mode: 0o755 });
    const other = open({ HOME: home }).sessions;
    expect((await view(other, { claude: junk })).agents).toEqual({
      status: "failed",
      message: "claude agents --json printed something the core cannot read.",
    });
  });
});

describe("who started a session, through the processes' parents", () => {
  test("a session started from a session with no task was started by a Lead; from one with a task, by you", async () => {
    const lead = await shellWithChild();
    const { sessions, clock } = open({ HOME: home });
    await view(sessions);
    sessions.hear(message("SessionStart", "the-lead", checkouts.main, lead.shell));
    sessions.hear(message("SessionStart", "its-worker", checkouts.task, lead.child));
    clock.mono += 11_000;
    let v = await view(sessions);
    expect(row(v, "its-worker")).toMatchObject({ started_by: "lead", lead: "the-lead", task: "CC-52" });
    expect(row(v, "the-lead")).toMatchObject({ started_by: "you" });
    expect(row(v, "the-lead")?.task).toBeUndefined();

    const task = await shellWithChild();
    sessions.hear(message("SessionStart", "a-task-session", checkouts.task, task.shell));
    sessions.hear(message("SessionStart", "started-from-it", checkouts.noBoard, task.child));
    clock.mono += 11_000;
    v = await view(sessions);
    expect(row(v, "started-from-it")).toMatchObject({ started_by: "you" });
    expect(row(v, "started-from-it")?.lead).toBeUndefined();
  });
});

// --- CC-57: how many terminals the app's herdr-core keeps running -------------------------------

describe("the terminals the app's herdr-core keeps running", () => {
  test("while it runs, the view counts its live terminals once it has listed them; while it does not, none", async () => {
    const tmp = shortTmp();
    // A stand-in herdr-core: a start that answers at once, and a socket the test answers on,
    // in the core's own folder, made as the core makes it.
    const bin = mkdtempSync(join(root, "hc-"));
    const hc = join(bin, "herdr-core");
    writeFileSync(hc, "#!/bin/sh\necho '{}'\n", { mode: 0o755 });
    mkdirSync(join(tmp, "cc-for-mac"), { mode: 0o700 });
    let terminals: unknown[] = [
      { address: "t1", state: "live", labels: { "cc-for-mac": "session" }, pid: 4242 },
      { address: "t2", state: "live", labels: {}, parent: "t1" },
      { address: "t3", state: "exited", labels: {} },
    ];
    const connections = new Set<import("node:net").Socket>();
    const server = createServer((connection) => {
      connections.add(connection);
      let buffered = "";
      connection.setEncoding("utf8");
      connection.on("data", (chunk: string) => {
        buffered += chunk;
        for (let end = buffered.indexOf("\n"); end >= 0; end = buffered.indexOf("\n")) {
          const call = JSON.parse(buffered.slice(0, end)) as { id: number; method: string };
          buffered = buffered.slice(end + 1);
          const result = call.method === "hello" ? { version: "0.1.23", generation: 1, methods: ["hello", "terminal.list"] } : { terminals };
          connection.write(`${JSON.stringify({ jsonrpc: "2.0", id: call.id, result })}\n`);
        }
      });
    });
    await new Promise<void>((resolve) => server.listen(join(tmp, "cc-for-mac", "hc.sock"), resolve));
    try {
      const { sessions, clock } = open({ HOME: home, TMPDIR: tmp }, { hc, configHome: bin });
      let v = await view(sessions);
      // 15 s for each wait below: alone it takes a few rounds, and a machine busy with builds
      // stretches the stand-in's start and the socket's answers (CC-58).
      let deadline = performance.now() + 15_000;
      while (v.herdr.terminals === undefined && performance.now() < deadline) {
        await Bun.sleep(50);
        clock.mono += 3000;
        v = await view(sessions);
      }
      expect(v.herdr).toEqual({ status: "running", terminals: 2 });

      terminals = [{ address: "t1", state: "live", labels: {} }];
      clock.mono += 3000;
      v = await view(sessions);
      expect(v.herdr).toEqual({ status: "running", terminals: 1 });

      // herdr-core goes away: the view says so, and counts none.
      for (const connection of connections) connection.destroy();
      deadline = performance.now() + 15_000;
      while (v.herdr.status === "running" && performance.now() < deadline) {
        await Bun.sleep(50);
        v = await view(sessions);
      }
      expect(v.herdr).toEqual({ status: "failed", message: "herdr-core's connection closed." });
      sessions.stop();
    } finally {
      server.close();
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 40_000);
});

// --- CC-65: Codex's sessions beside Claude Code's ---------------------------------------------

/** A stand-in codex: ps names it codex, as Linux names a script's process after its file, and it waits on its stdin. */
const codexBin = join(root, "codex-bin");
mkdirSync(codexBin);
const standInCodex = join(codexBin, "codex");
writeFileSync(standInCodex, "#!/bin/sh\n# A stand-in codex (CC-65's tests): it waits, as a session does, until its stdin closes.\nread line\n", { mode: 0o755 });
const codexes: Array<ReturnType<typeof Bun.spawn>> = [];
function codexIn(cwd: string) {
  const proc = Bun.spawn([standInCodex], { cwd, stdin: "pipe", stdout: "ignore", stderr: "ignore" });
  codexes.push(proc);
  return proc;
}
afterAll(() => {
  for (const proc of codexes) proc.kill("SIGKILL");
});

const turnEnd = (cwd: string, pid: number, more: Partial<CodexMessage> = {}): CodexMessage => ({
  v: 1,
  engine: "codex",
  type: "agent-turn-complete",
  thread_id: "0199a213-81c0-7800-8aa1-bbab2a035a53",
  turn_id: "0199a213-8f1c-7d21-9c3e-2a0e5c1d9b77",
  cwd,
  pid,
  ...more,
});

/** Views until `check` holds of the view, moving the core's clock as it goes; 15 s at most (CC-58). */
async function viewUntil(sessions: LocalSessions, clock: { mono: number }, check: (v: SessionsView) => boolean): Promise<SessionsView> {
  let v = await view(sessions);
  const deadline = performance.now() + 15_000;
  while (!check(v) && performance.now() < deadline) {
    await Bun.sleep(50);
    clock.mono += 3000;
    v = await view(sessions);
  }
  return v;
}

/**
 * A stand-in herdr-core, as the terminals test above makes one: a start that answers at once,
 * and a socket in the core's own folder that answers hello and lists what `listed` gives.
 */
async function standInHerdrCore(tmp: string, listed: () => unknown[]) {
  const bin = mkdtempSync(join(root, "hc-codex-"));
  const hc = join(bin, "herdr-core");
  writeFileSync(hc, "#!/bin/sh\necho '{}'\n", { mode: 0o755 });
  mkdirSync(join(tmp, "cc-for-mac"), { mode: 0o700 });
  const server = createServer((connection) => {
    let buffered = "";
    connection.setEncoding("utf8");
    connection.on("data", (chunk: string) => {
      buffered += chunk;
      for (let end = buffered.indexOf("\n"); end >= 0; end = buffered.indexOf("\n")) {
        const call = JSON.parse(buffered.slice(0, end)) as { id: number; method: string };
        buffered = buffered.slice(end + 1);
        const result = call.method === "hello" ? { version: "0.1.23", generation: 1, methods: ["hello", "terminal.list"] } : { terminals: listed() };
        connection.write(`${JSON.stringify({ jsonrpc: "2.0", id: call.id, result })}\n`);
      }
    });
  });
  await new Promise<void>((resolve) => server.listen(join(tmp, "cc-for-mac", "hc.sock"), resolve));
  return { hc, configHome: bin, close: () => server.close() };
}

const CODEX_LABELS = { "cc-for-mac": "session", "cc-for-mac.board": "pow/cc-app", "cc-for-mac.task": "CC-52", "cc-for-mac.engine": "codex" };

const LSOF = existsSync(lsofPath(process.platform));
if (!LSOF) console.log(`${lsofPath(process.platform)} is not on this machine: the tests of the Codex sessions the app did not start are skipped.`);

describe("Codex's sessions beside Claude Code's (CC-65)", () => {
  test.skipIf(!LSOF)("a codex the app did not start, in a board's worktree: engine codex, its task, not reported, heard from the processes; none in a folder that names no board; ended once it has gone", async () => {
    const tmp = shortTmp();
    const { sessions, clock } = open({ HOME: home, TMPDIR: tmp });
    const worker = codexIn(checkouts.task);
    const elsewhere = codexIn(checkouts.noBoard);
    try {
      const id = `codex:${worker.pid}`;
      let v = await viewUntil(sessions, clock, (seen) => row(seen, id)?.task !== undefined);
      expect(row(v, id)).toEqual({
        id,
        engine: "codex",
        cwd: checkouts.task,
        branch: "task/CC-52-the-app-keeps-its-own-herdr-core",
        board: "pow/cc-app",
        task: "CC-52",
        started_by: "you",
        state: "not_reported",
        since: "2026-12-27T10:00:00.000Z",
        pid: worker.pid,
        heard_from: "processes",
      });
      // The codex in a repository that names no board is not one of a board's sessions.
      expect(row(v, `codex:${elsewhere.pid}`)).toBeUndefined();
      expect(v.sessions.rows.map((r) => r.id)).toEqual([id]);

      worker.kill("SIGKILL");
      await worker.exited;
      clock.wall += 60_000;
      v = await viewUntil(sessions, clock, (seen) => row(seen, id)?.state === "ended");
      expect(row(v, id)).toMatchObject({ engine: "codex", state: "ended", since: "2026-12-27T10:01:00.000Z", task: "CC-52", heard_from: "processes" });
    } finally {
      sessions.stop();
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 40_000);

  test.skipIf(!LSOF)("notify, through cc-hook and the socket: the session whose codex ran it ended its turn, heard from the hooks; one from a codex the core holds no session of is a session of its own", async () => {
    const tmp = shortTmp();
    const { sessions, clock } = open({ HOME: home, TMPDIR: tmp });
    const worker = codexIn(checkouts.task);
    try {
      const id = `codex:${worker.pid}`;
      let v = await viewUntil(sessions, clock, (seen) => row(seen, id)?.task !== undefined);
      expect(row(v, id)?.state).toBe("not_reported");
      const socket = join(tmp, "cc-for-mac", "hook.sock");

      // Codex runs cc-hook itself: the hook's parent is the session's codex.
      clock.wall += 5_000;
      await sendLine(socket, `${JSON.stringify(turnEnd(checkouts.task, worker.pid))}\n`);
      v = await viewUntil(sessions, clock, (seen) => row(seen, id)?.state === "turn_ended");
      expect(row(v, id)).toEqual({
        id,
        engine: "codex",
        cwd: checkouts.task,
        branch: "task/CC-52-the-app-keeps-its-own-herdr-core",
        board: "pow/cc-app",
        task: "CC-52",
        started_by: "you",
        state: "turn_ended",
        since: "2026-12-27T10:00:05.000Z",
        pid: worker.pid,
        heard_from: "hooks",
      });

      // A turn's end from a process the core holds no Codex session of, in the board's main checkout.
      await sendLine(socket, `${JSON.stringify(turnEnd(checkouts.main, process.pid))}\n`);
      v = await viewUntil(sessions, clock, (seen) => row(seen, `codex:${process.pid}`)?.board !== undefined);
      expect(row(v, `codex:${process.pid}`)).toMatchObject({
        engine: "codex",
        cwd: checkouts.main,
        branch: "main",
        board: "pow/cc-app",
        started_by: "you",
        state: "turn_ended",
        heard_from: "hooks",
      });
      expect(row(v, `codex:${process.pid}`)?.task).toBeUndefined();
      // Neither is a Claude Code session: the Claude Code hooks' sessions stay apart.
      expect(v.sessions.rows.every((r) => r.engine === "codex")).toBe(true);
    } finally {
      sessions.stop();
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 40_000);

  test("the app's own Codex terminals: each reading of herdr-core's places the session's state, started through CC and heard from herdr-core; ended once the terminal has finished", async () => {
    const tmp = shortTmp();
    // The terminal's program: a live process, as herdr-core's terminal has one.
    const { shell } = await shellWithChild();
    const labels = CODEX_LABELS;
    const at = Date.parse("2026-12-27T09:59:30.000Z");
    // As hc 0.1.23 lists a terminal, with what the core never keeps: its screen, title, argv and the status's words.
    const terminalWith = (more: Record<string, unknown>) => ({
      address: "t5",
      name: "cc-52",
      state: "live",
      labels,
      pid: shell,
      cwd: checkouts.task,
      argv: ["/usr/bin/env", "-i", "HOME=/x", "/opt/homebrew/bin/codex", "--no-daemon"],
      title: "CANARY title",
      screen: "CANARY screen",
      turn: 0,
      status_ms: 0,
      ...more,
    });
    let terminals: unknown[] = [terminalWith({})];
    const herdr = await standInHerdrCore(tmp, () => terminals);
    try {
      const { sessions, clock } = open({ HOME: home, TMPDIR: tmp }, { hc: herdr.hc, configHome: herdr.configHome });
      const id = `codex:${shell}`;
      let v = await viewUntil(sessions, clock, (seen) => row(seen, id)?.task !== undefined);
      expect(row(v, id)).toEqual({
        id,
        engine: "codex",
        cwd: checkouts.task,
        branch: "task/CC-52-the-app-keeps-its-own-herdr-core",
        board: "pow/cc-app",
        task: "CC-52",
        started_by: "cc",
        terminal: "t5",
        state: "started",
        since: "2026-12-27T10:00:00.000Z",
        pid: shell,
        heard_from: "herdr",
      });
      expect(JSON.stringify(v)).not.toContain("CANARY");

      // Each state Codex reports in its terminal, as herdr-core lists it, since the time herdr-core
      // gives; a reading that leaves the state as it was leaves its time too.
      const readings: Array<[Record<string, unknown>, Record<string, unknown>, number]> = [
        [{ status: { app: "codex", state: "working", title: "CANARY" }, status_ms: at }, { state: "working" }, at],
        [{ status: { app: "codex", state: "blocked", kind: "permission", msg: "CANARY" }, status_ms: at + 1000 }, { state: "waiting", waiting_for: "permission" }, at + 1000],
        [{ status: { app: "codex", state: "blocked", kind: "question" }, status_ms: at + 2000 }, { state: "waiting", waiting_for: "question" }, at + 2000],
        [{ status: { app: "codex", state: "blocked", kind: "auth" }, status_ms: at + 3000 }, { state: "waiting", waiting_for: "auth" }, at + 3000],
        [{ status: { app: "codex", state: "done" }, status_ms: at + 4000, turn: 1 }, { state: "turn_ended" }, at + 4000],
        [{ status: { app: "codex", state: "working" }, status_ms: at + 5000, turn: 1 }, { state: "working" }, at + 5000],
        [{ status: { app: "codex", state: "error" }, status_ms: at + 6000, turn: 2 }, { state: "turn_ended" }, at + 6000],
        [{ status: { app: "codex", state: "idle" }, status_ms: at + 7000, turn: 2 }, { state: "turn_ended" }, at + 6000],
        [{ status: { app: "codex", state: "blocked" }, status_ms: at + 8000, turn: 2 }, { state: "waiting" }, at + 8000],
      ];
      for (const [reading, said, from] of readings) {
        terminals = [terminalWith(reading)];
        const since = new Date(from).toISOString();
        clock.mono += 3000;
        v = await viewUntil(sessions, clock, (seen) => row(seen, id)?.since === since && row(seen, id)?.state === said.state);
        expect({ reading, row: row(v, id) }).toMatchObject({ reading, row: { ...said, since, started_by: "cc", terminal: "t5", heard_from: "herdr" } });
        if (said.waiting_for === undefined) expect(row(v, id)?.waiting_for).toBeUndefined();
        expect(JSON.stringify(v)).not.toContain("CANARY");
      }

      // A turn's end notify told of stays told while herdr-core's reading is the same.
      terminals = [terminalWith({ status: { app: "codex", state: "working" }, status_ms: at + 8500, turn: 2 })];
      v = await viewUntil(sessions, clock, (seen) => row(seen, id)?.state === "working");
      sessions.hearCodex(turnEnd(checkouts.task, shell));
      clock.mono += 3000;
      v = await view(sessions);
      expect(row(v, id)).toMatchObject({ state: "turn_ended", heard_from: "hooks", started_by: "cc" });
      clock.mono += 3000;
      v = await view(sessions);
      expect(row(v, id)?.state).toBe("turn_ended");

      // The terminal has finished: the session has ended.
      terminals = [terminalWith({ state: "exited", status: { app: "codex", state: "idle" }, status_ms: at + 9000, turn: 3 })];
      v = await viewUntil(sessions, clock, (seen) => row(seen, id)?.state === "ended");
      expect(row(v, id)).toMatchObject({ state: "ended", started_by: "cc", terminal: "t5", task: "CC-52" });
      sessions.stop();
    } finally {
      herdr.close();
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 60_000);

  test("a turn's end notify told of before herdr-core listed the terminal stands, from Codex's own process or one under it, until herdr-core reads something newer", async () => {
    const tmp = shortTmp();
    // Two terminals' programs: one Codex runs as itself, and one, as npm's codex does, under node.
    const brew = await shellWithChild();
    const npm = await shellWithChild();
    const listedAt = Date.parse("2026-12-27T09:58:00.000Z");
    const terminal = (address: string, pid: number, more: Record<string, unknown> = {}) => ({
      address,
      state: "live",
      labels: CODEX_LABELS,
      pid,
      cwd: checkouts.task,
      status: null,
      status_ms: null,
      turn: 0,
      ...more,
    });
    let terminals: unknown[] = [];
    const herdr = await standInHerdrCore(tmp, () => terminals);
    try {
      const { sessions, clock } = open({ HOME: home, TMPDIR: tmp }, { hc: herdr.hc, configHome: herdr.configHome });
      // Notify runs before the core has read either terminal: from Codex's own process, and from the one under node.
      sessions.hearCodex(turnEnd(checkouts.task, brew.shell));
      clock.wall += 1000;
      sessions.hearCodex(turnEnd(checkouts.task, npm.child));
      terminals = [terminal("t7", brew.shell), terminal("t8", npm.shell)];
      clock.wall += 1000;
      const v = await viewUntil(
        sessions,
        clock,
        (seen) => row(seen, `codex:${brew.shell}`)?.terminal === "t7" && row(seen, `codex:${npm.shell}`)?.terminal === "t8" && row(seen, `codex:${npm.child}`) === undefined,
      );
      expect(row(v, `codex:${brew.shell}`)).toMatchObject({ state: "turn_ended", since: "2026-12-27T10:00:00.000Z", started_by: "cc", terminal: "t7", heard_from: "hooks" });
      expect(row(v, `codex:${npm.shell}`)).toMatchObject({ state: "turn_ended", since: "2026-12-27T10:00:01.000Z", started_by: "cc", terminal: "t8", heard_from: "hooks" });
      expect(row(v, `codex:${npm.child}`)).toBeUndefined();

      // A reading that began before the turn's end is older news; one after it is placed.
      terminals = [terminal("t7", brew.shell, { status: { state: "working" }, status_ms: listedAt }), terminal("t8", npm.shell)];
      clock.mono += 3000;
      let later = await viewUntil(sessions, clock, (seen) => sessions.terminals.some((t) => t.status?.at === listedAt));
      clock.mono += 3000;
      later = await view(sessions);
      expect(row(later, `codex:${brew.shell}`)?.state).toBe("turn_ended");
      const newer = Date.parse("2026-12-27T10:00:05.000Z");
      clock.wall = newer + 1000;
      terminals = [terminal("t7", brew.shell, { status: { state: "working" }, status_ms: newer }), terminal("t8", npm.shell)];
      later = await viewUntil(sessions, clock, (seen) => row(seen, `codex:${brew.shell}`)?.state === "working");
      expect(row(later, `codex:${brew.shell}`)).toMatchObject({ state: "working", since: "2026-12-27T10:00:05.000Z", heard_from: "hooks" });
      sessions.stop();
    } finally {
      herdr.close();
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 60_000);

  test("of a terminal, herdr-core's folder and state are kept only for a Codex session's, and only in words the core knows", () => {
    const codex = { "cc-for-mac": "session", "cc-for-mac.engine": "codex" };
    const listed = readTerminals({
      terminals: [
        { address: "t1", state: "live", labels: { "cc-for-mac": "session" }, pid: 4242, cwd: "/w", status: { state: "working" }, turn: 1, status_ms: 5 },
        { address: "t2", state: "live", labels: codex, pid: 4243, cwd: "/w", status: { state: "blocked", kind: "permission", title: "x", msg: "y" }, turn: 1, status_ms: 5 },
        { address: "t3", state: "live", labels: codex, pid: 4244, cwd: "relative", status: { state: "thinking" } },
        { address: "t4", state: "live", labels: codex, pid: 4245, cwd: "/w", status: { state: "working", kind: "permission" }, turn: -1, status_ms: 0 },
        { address: "t5", state: "live", labels: codex, pid: 4246, status: { state: "blocked", kind: "money" } },
      ],
    });
    expect(listed).toEqual([
      { address: "t1", labels: { "cc-for-mac": "session" }, pid: 4242, live: true },
      { address: "t2", labels: codex, pid: 4243, live: true, cwd: "/w", status: { state: "blocked", kind: "permission", turn: 1, at: 5 } },
      { address: "t3", labels: codex, pid: 4244, live: true },
      { address: "t4", labels: codex, pid: 4245, live: true, cwd: "/w", status: { state: "working" } },
      { address: "t5", labels: codex, pid: 4246, live: true, status: { state: "blocked" } },
    ]);
  });

  test("lsof's names: a folder's bytes past ASCII, which lsof prints as \\xNN, read back as UTF-8; none when they are not", () => {
    expect(lsofName("/Users/someone/code/cc-app")).toBe("/Users/someone/code/cc-app");
    expect(lsofName("/tmp/lsof-\\xc3\\xa9 x")).toBe("/tmp/lsof-é x");
    expect(lsofName("/tmp/\\xff")).toBeUndefined();
    expect(lsofName("/tmp/\\xzz")).toBe("/tmp/\\xzz");
  });

  test("ps's programs: codex, or codex- and more, by name or by path, are Codex's, as a host's are (CC-64); no other is", async () => {
    for (const comm of ["codex", "/opt/homebrew/bin/codex", "codex-aarch64-apple-darwin", "codex-x86_64-un", "/x/vendor/codex-aarch64-apple-darwin"]) {
      expect(isCodexProgram(comm)).toBe(true);
    }
    for (const comm of ["node", "Codex", "/Applications/Codex.app/Contents/MacOS/Codex", "codexx", "my-codex", "/x/codex/node", "", "claude"]) {
      expect(isCodexProgram(comm)).toBe(false);
    }
    const ran: Ran = {
      status: 0,
      stdout: ["    1     0 launchd", "  410     1 /usr/local/bin/node", "  411   410 codex-aarch64-apple-darwin", "  512   300 /opt/homebrew/bin/codex", "  600   512 /bin/zsh", ""].join("\n"),
      stderr: "",
      timedOut: false,
      tooLong: false,
    };
    const asked: string[][] = [];
    const programs = { run: async (argv: string[]) => (asked.push(argv), ran) } as unknown as Programs;
    const table = await processParents(programs);
    expect(asked).toEqual([["/bin/ps", "-A", "-o", "pid=", "-o", "ppid=", "-o", "comm="]]);
    expect([...(table?.codex ?? [])].sort()).toEqual([411, 512]);
    expect(table?.parents.get(600)).toBe(512);
  });
});

// --- The app's herdr-core, against a scratch core of Linux's hc 0.1.23 -------------------------

const HC = process.env.CC_HC_BIN;
if (!HC) console.log("CC_HC_BIN is not set: the tests against a scratch herdr-core are skipped (bun tools/herdr-core/fetch.ts fetches one).");

describe.skipIf(!HC)("the app's herdr-core, against a scratch core (CC_HC_BIN)", () => {
  test("starts with the built environment and nothing of the core's own, says hello, lists terminals with labels and parent, and calls nothing else", async () => {
    const tmp = shortTmp();
    const scratchHome = join(root, "hc-home");
    mkdirSync(scratchHome);
    const configHome = join(root, "hc-config");
    mkdirSync(join(configHome, "herdr-core"), { recursive: true });
    copyFileSync(join(REPO, "app", "Resources", "herdr-core", "config.toml"), join(configHome, "herdr-core", "config.toml"));
    const coreEnv = { HOME: scratchHome, TMPDIR: tmp, LANG: "C.UTF-8" };
    const { sessions, clock } = open(coreEnv, { hc: HC!, configHome });
    const places = { hc: HC!, configHome, home: herdrHome(scratchHome), runtime: join(tmp, "cc-for-mac") };
    const env = herdrEnv(places, coreEnv);
    const cli = (args: string[]) => {
      const out = Bun.spawnSync([HC!, ...args], { env, cwd: scratchHome, stdout: "pipe", stderr: "pipe", timeout: 30_000 });
      if (out.exitCode !== 0) throw new Error(`${args.join(" ")}: ${out.stderr.toString()}`);
      return out.stdout.toString();
    };
    try {
      let v = await view(sessions);
      for (let i = 0; i < 60 && (v.herdr.status !== "running" || v.herdr.terminals === undefined); i++) {
        await Bun.sleep(250);
        clock.mono += 3000;
        v = await view(sessions);
      }
      // CC-57: a scratch core has no terminal yet.
      expect(v.herdr).toEqual({ status: "running", terminals: 0 });

      // The environment it started with: the one the core built, and HC_RUNTIME, which hc
      // sets on the cores it starts. Nothing else of the test's, or the core's.
      const pid = sessions.herdrProcess!;
      expect(pid).toBeGreaterThan(1);
      const environ = Object.fromEntries(
        readFileSync(`/proc/${pid}/environ`, "utf8")
          .split("\0")
          .filter((pair) => pair !== "")
          .map((pair) => [pair.slice(0, pair.indexOf("=")), pair.slice(pair.indexOf("=") + 1)]),
      );
      expect(environ).toEqual({ ...env, HC_RUNTIME: "1" });
      expect(env).toMatchObject({
        HC_SESSION: "cc-for-mac",
        HC_SOCKET: join(tmp, "cc-for-mac", "hc.sock"),
        SHELL: "/bin/sh",
        HOME: scratchHome,
        TMPDIR: tmp,
        XDG_CONFIG_HOME: configHome,
        XDG_STATE_HOME: join(scratchHome, "Library", "Application Support", "CC for Mac", "herdr", "state"),
      });
      // hc made its state where it was told, in its session's own folder.
      expect(existsSync(join(env.XDG_STATE_HOME!, "herdr-core", "cc-for-mac"))).toBe(true);

      // Terminals started from outside, as a later task's would be: a Lead's, one it started,
      // and one carrying the label the core puts on its own.
      // run --bg answers before the program has a pid; get gives it.
      const started = async (args: string[]) => {
        const { address, name } = JSON.parse(cli(args)) as { address: string; name: string };
        for (let i = 0; i < 50; i++) {
          const got = JSON.parse(cli(["get", name, "--json"])) as { pid?: number | null };
          if (typeof got.pid === "number") return { address, pid: got.pid };
          await Bun.sleep(50);
        }
        throw new Error(`${name} has no pid`);
      };
      const leadTerminal = await started(["run", "--name", "lead", "--label", "role=lead", "--bg", "--no-notify", "--json", "--", "/bin/sleep", "300"]);
      const workerTerminal = await started([
        "run", "--name", "worker", "--parent", "lead", "--label", "role=worker", "--bg", "--no-notify", "--json", "--", "/bin/sleep", "301",
      ]);
      const ccTerminal = await started(["run", "--name", "through-cc", "--label", "cc-for-mac=session", "--bg", "--no-notify", "--json", "--", "/bin/sleep", "302"]);
      sessions.hear(message("SessionStart", "lead-session", checkouts.main, leadTerminal.pid));
      sessions.hear(message("SessionStart", "worker-session", checkouts.task, workerTerminal.pid));
      sessions.hear(message("SessionStart", "cc-session", checkouts.task, ccTerminal.pid));
      clock.mono += 11_000;
      v = await view(sessions);
      for (let i = 0; i < 20 && sessions.terminals.length < 3; i++) {
        await Bun.sleep(100);
        clock.mono += 3000;
        v = await view(sessions);
      }

      const listed = Object.fromEntries(sessions.terminals.map((t) => [t.address, t]));
      // CC-61: with each one's size in cells, as hc gives it.
      const size = (name: string) => {
        const { cols, rows } = JSON.parse(cli(["get", name, "--json"])) as { cols: number; rows: number };
        return { cols, rows };
      };
      expect(listed[leadTerminal.address]).toEqual({
        address: leadTerminal.address,
        labels: { role: "lead" },
        pid: leadTerminal.pid,
        live: true,
        ...size("lead"),
      });
      expect(listed[workerTerminal.address]).toEqual({
        address: workerTerminal.address,
        labels: { role: "worker" },
        parent: leadTerminal.address,
        pid: workerTerminal.pid,
        live: true,
        ...size("worker"),
      });
      expect(row(v, "worker-session")).toMatchObject({ started_by: "lead", lead: "lead-session", terminal: workerTerminal.address });
      expect(row(v, "cc-session")).toMatchObject({ started_by: "cc", terminal: ccTerminal.address });
      expect(row(v, "lead-session")).toMatchObject({ started_by: "you", terminal: leadTerminal.address });
      // CC-57: the three live terminals, counted in a view made from the list read last.
      v = await view(sessions);
      expect(v.herdr).toEqual({ status: "running", terminals: 3 });

      // The only methods it called: hello, then the list, again and again. It starts a terminal
      // only for a session the person confirmed starting (CC-60), and none was.
      expect(sessions.herdrCalls[0]).toBe("hello");
      expect(new Set(sessions.herdrCalls)).toEqual(new Set(HERDR_CALLS.filter((call) => call !== RUN_METHOD)));
    } finally {
      sessions.stop();
      for (const name of ["through-cc", "worker", "lead"]) {
        try {
          cli(["kill", name]);
        } catch {}
      }
      try {
        cli(["server", "stop", "--json"]);
      } catch {}
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 60_000);
});
