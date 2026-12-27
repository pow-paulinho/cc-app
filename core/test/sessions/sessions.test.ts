// This Mac's sessions as the core holds them (CC-52): placed by the hooks, added by a
// stand-in `claude agents --json` without doubles, bound to their branch, board and task,
// and told apart by who started them. The last part runs the core's herdr-core against a
// scratch core of Linux's hc 0.1.23, named by CC_HC_BIN, and is skipped without it.
import { afterAll, describe, expect, test } from "bun:test";
import { chmodSync, copyFileSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";

const rm = (path: string) => rmSync(path, { force: true });
import { createConnection, createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { type HookMessage, hookMessage } from "../../src/hook/message.ts";
import type { Runtime } from "../../src/runtime/index.ts";
import { HERDR_CALLS, herdrEnv, herdrHome, RUN_METHOD } from "../../src/sessions/herdr.ts";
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

function open(env: Record<string, string>, extra: { hc?: string; configHome?: string } = {}) {
  const { runtime, clock } = testRuntime();
  const sessions = new LocalSessions(runtime, { env, ...extra });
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
