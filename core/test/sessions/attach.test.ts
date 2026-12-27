// A session's terminal in the app (CC-61): the attach the core names for the terminal view,
// word for word, only for a terminal a session of the view runs in, and why it names none for
// any other. The core runs none of it. The last part asks a scratch core of Linux's hc 0.1.23,
// named by CC_HC_BIN, runs the answer as the view would, in a pseudo-terminal of the
// session's size, and sees the session's screen painted; the session's own program, the test's,
// records every byte that reaches it: none while nothing is typed, and then exactly what the
// test types, as the person would, into the attach's terminal. It is skipped without it.
import { afterAll, describe, expect, test } from "bun:test";
import { chmodSync, copyFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer, type Socket } from "node:net";
import { tmpdir, userInfo } from "node:os";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import type { HookMessage } from "../../src/hook/message.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems } from "../../src/protocol/schema.ts";
import type { Runtime } from "../../src/runtime/index.ts";
import { ATTACH_CWD, ATTACH_TERM, attachCommand } from "../../src/sessions/attach.ts";
import { herdrHome, readTerminals } from "../../src/sessions/herdr.ts";
import { type AttachAnswer, LocalSessions } from "../../src/sessions/sessions.ts";

const REPO = join(import.meta.dir, "..", "..", "..");
const root = mkdtempSync(join(tmpdir(), "cc-attach-"));
const home = join(root, "home");
mkdirSync(home);
const opened: LocalSessions[] = [];
const resultSchema = MESSAGE_TYPES["terminal.attach.result"]!;
const ACCOUNT = userInfo().username;

afterAll(() => {
  for (const sessions of opened) sessions.stop();
  rmSync(root, { recursive: true, force: true });
});

/** A runtime whose monotonic clock the test moves, with real, short sleeps. */
function testRuntime() {
  const clock = { mono: 1_000_000 };
  const runtime: Runtime = {
    fetch: () => Promise.reject(new Error("the sessions reach no network")),
    now: () => Date.parse("2026-12-27T10:00:00.000Z"),
    monotonic: () => clock.mono,
    sleep: (ms) => Bun.sleep(ms),
    log: () => {},
  };
  return { runtime, clock };
}

function shortTmp(): string {
  // Short, as a socket's path must be: the system allows 107 bytes on Linux and 103 on macOS.
  const folder = mkdtempSync("/tmp/cca-");
  chmodSync(folder, 0o700);
  return folder;
}

const hook = (session: string, pid: number): HookMessage => ({ v: 1, event: "SessionStart", session_id: session, cwd: root, pid });

/** 15 s for each wait: alone it takes a few rounds, and a machine busy with builds stretches the
 * programs' starts and the sockets' answers (CC-58). */
const WAIT_MS = 15_000;

/** Waits until `condition` holds, for at most `ms`, and says whether it did. */
async function until(condition: () => boolean | Promise<boolean>, ms = WAIT_MS): Promise<boolean> {
  for (const end = performance.now() + ms; performance.now() < end; await Bun.sleep(25)) if (await condition()) return true;
  return await condition();
}

describe("the attach the core names", () => {
  const places = { hc: "/Applications/CC for Mac.app/Contents/MacOS/herdr-core", configHome: "/Applications/CC for Mac.app/Contents/Resources", home: "/Users/someone/Library/Application Support/CC for Mac/herdr", runtime: "/var/folders/xy/T/cc-for-mac" };
  const core = { HOME: "/Users/someone", TMPDIR: "/var/folders/xy/T/", LANG: "en_US.UTF-8" };

  test("the app's herdr-core by its path, attach -- the terminal, from /, with herdr-core's whole environment and TERM", () => {
    expect(attachCommand(places, core, "t4", "darwin")).toEqual({
      program: places.hc,
      argv: [places.hc, "attach", "--", "t4"],
      cwd: "/",
      env: [
        "HC_SESSION=cc-for-mac",
        "HC_SOCKET=/var/folders/xy/T/cc-for-mac/hc.sock",
        "HOME=/Users/someone",
        "LANG=en_US.UTF-8",
        `LOGNAME=${ACCOUNT}`,
        "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
        "SHELL=/bin/zsh",
        "TERM=xterm-256color",
        "TMPDIR=/var/folders/xy/T/",
        `USER=${ACCOUNT}`,
        "XDG_CONFIG_HOME=/Applications/CC for Mac.app/Contents/Resources",
        "XDG_DATA_HOME=/Users/someone/Library/Application Support/CC for Mac/herdr/data",
        "XDG_STATE_HOME=/Users/someone/Library/Application Support/CC for Mac/herdr/state",
      ],
    });
  });

  test("an address that looks like an option is still the terminal: -- ends the options", () => {
    expect(attachCommand(places, core, "--observe", "darwin").argv).toEqual([places.hc, "attach", "--", "--observe"]);
  });

  test("attach.ts names the attach and runs nothing: it imports only herdr.ts's environment", () => {
    const text = readFileSync(join(REPO, "core", "src", "sessions", "attach.ts"), "utf8");
    expect([...text.matchAll(/^import .* from "([^"]+)";$/gm)].map((match) => match[1])).toEqual(["./herdr.ts"]);
    expect(text).not.toMatch(/\b(?:spawn|spawnSync|exec|execFile|createConnection|connect|Programs|Bun\.)\b/);
  });
});

describe("the size a terminal view opens at", () => {
  test("herdr-core's cols and rows, kept only when both are whole numbers of cells it could have", () => {
    const listed = readTerminals({
      terminals: [
        { address: "t1", state: "live", cols: 120, rows: 40 },
        { address: "t2", state: "live", cols: 120 },
        { address: "t3", state: "live", cols: 0, rows: 40 },
        { address: "t4", state: "live", cols: 80.5, rows: 24 },
        { address: "t5", state: "live", cols: 10_001, rows: 24 },
        { address: "t6", state: "live", cols: "80", rows: "24" },
      ],
    });
    expect(listed.map((terminal) => [terminal.address, terminal.cols, terminal.rows])).toEqual([
      ["t1", 120, 40],
      ["t2", undefined, undefined],
      ["t3", undefined, undefined],
      ["t4", undefined, undefined],
      ["t5", undefined, undefined],
      ["t6", undefined, undefined],
    ]);
  });
});

describe("only for a terminal a session of the view runs in", () => {
  test("before the first sessions.view it refuses, and starts nothing", async () => {
    const tmp = shortTmp();
    const { runtime } = testRuntime();
    const sessions = new LocalSessions(runtime, { env: { HOME: home, TMPDIR: tmp } });
    opened.push(sessions);
    expect(await sessions.attach("t1")).toEqual({ terminal: "t1", status: "refused", reason: "not_listed" });
    expect(sessions.socket).toBeUndefined();
    expect(sessions.herdrProcess).toBeUndefined();
    expect(readdirSync(tmp)).toEqual([]);
    rmSync(tmp, { recursive: true, force: true });
  });

  test("ok for the terminal a session runs in; refused for a live one no session runs in, for an ended one, and once herdr-core has gone", async () => {
    const tmp = shortTmp();
    // A stand-in herdr-core: a start that answers at once, and a socket the test answers on,
    // in the core's own folder, made as the core makes it.
    const bin = mkdtempSync(join(root, "hc-"));
    const hc = join(bin, "herdr-core");
    writeFileSync(hc, "#!/bin/sh\necho '{}'\n", { mode: 0o755 });
    mkdirSync(join(tmp, "cc-for-mac"), { mode: 0o700 });
    const terminals: unknown[] = [
      // The test's own process runs in t1: a session's, once a hook says so.
      { address: "t1", state: "live", labels: {}, pid: process.pid, cols: 132, rows: 43 },
      { address: "t2", state: "live", labels: {}, pid: 999_999 },
      { address: "t3", state: "exited", labels: {} },
    ];
    const connections = new Set<Socket>();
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
    const { runtime, clock } = testRuntime();
    const env = { HOME: home, TMPDIR: tmp, LANG: "C.UTF-8" };
    const sessions = new LocalSessions(runtime, { env, hc, configHome: bin, platform: "linux" });
    opened.push(sessions);
    try {
      expect(
        await until(async () => {
          clock.mono += 3000;
          const answer = await sessions.view({});
          return "view" in answer && answer.view.herdr.terminals !== undefined;
        }),
      ).toBe(true);
      // Asked before any session runs in it: no view lists t1.
      expect(await sessions.attach("t1")).toEqual({ terminal: "t1", status: "refused", reason: "not_listed" });

      sessions.hear(hook("in-t1", process.pid));
      const ok = await sessions.attach("t1");
      const places = { hc, configHome: bin, home: herdrHome(home), runtime: join(tmp, "cc-for-mac") };
      expect(ok).toEqual({ terminal: "t1", status: "ok", ...attachCommand(places, env, "t1", "linux"), cols: 132, rows: 43 });
      expect(problems(resultSchema, { id: 1, result: ok })).toEqual([]);

      expect(await sessions.attach("t2")).toEqual({ terminal: "t2", status: "refused", reason: "not_listed" });
      expect(await sessions.attach("t3")).toEqual({ terminal: "t3", status: "refused", reason: "terminal_ended" });
      expect(await sessions.attach("t9")).toEqual({ terminal: "t9", status: "refused", reason: "terminal_ended" });

      // A terminal herdr-core lists with no size: the answer gives none.
      terminals[0] = { address: "t1", state: "live", labels: {}, pid: process.pid };
      const sizeless = (await sessions.attach("t1")) as AttachAnswer & { cols?: number };
      expect(sizeless.status).toBe("ok");
      expect(sizeless.cols).toBeUndefined();

      // herdr-core goes away: refused, whatever the terminal.
      for (const connection of connections) connection.destroy();
      let gone = await sessions.attach("t1");
      expect(await until(async () => (gone = await sessions.attach("t1")).status !== "ok")).toBe(true);
      expect(gone).toEqual({ terminal: "t1", status: "refused", reason: "herdr_not_running" });
    } finally {
      sessions.stop();
      server.close();
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 40_000);
});

// CC-65: a Codex session CC started runs in a terminal of the app's herdr-core, as Claude Code's
// does, and is given no prompt: the person types its first words there. So its terminal is
// attached as Claude Code's is, by the same rule: only a terminal a session of the view runs in.
describe("CC-65: a Codex session's terminal", () => {
  test("attached as Claude Code's is, while its session runs; refused for a terminal labelled Codex's that no session runs in, an unlabelled one, and once it has finished", async () => {
    const tmp = shortTmp();
    const bin = mkdtempSync(join(root, "hc-"));
    const hc = join(bin, "herdr-core");
    writeFileSync(hc, "#!/bin/sh\necho '{}'\n", { mode: 0o755 });
    mkdirSync(join(tmp, "cc-for-mac"), { mode: 0o700 });
    const worktree = mkdtempSync(join(root, "codex-wt-"));
    const terminals: Array<Record<string, unknown>> = [
      // Codex as a start of CC's runs it: labelled, in the worktree, waiting for the person to sign in.
      {
        address: "t5",
        state: "live",
        labels: { "cc-for-mac.engine": "codex" },
        pid: 424_242,
        cwd: worktree,
        status: { state: "blocked", kind: "auth" },
        cols: 100,
        rows: 30,
      },
      // Labelled so, with no folder: no session the core can place there.
      { address: "t6", state: "live", labels: { "cc-for-mac.engine": "codex" }, pid: 424_243 },
      // Unlabelled, and no session's.
      { address: "t7", state: "live", labels: {}, pid: 999_998 },
    ];
    const connections = new Set<Socket>();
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
    const { runtime, clock } = testRuntime();
    const env = { HOME: home, TMPDIR: tmp, LANG: "C.UTF-8" };
    const sessions = new LocalSessions(runtime, { env, hc, configHome: bin, platform: "linux" });
    opened.push(sessions);
    try {
      let row: Record<string, unknown> | undefined;
      expect(
        await until(async () => {
          clock.mono += 3000;
          const answer = await sessions.view({});
          row = "view" in answer ? (answer.view.sessions.rows.find((found) => found.terminal === "t5") as Record<string, unknown> | undefined) : undefined;
          return row !== undefined;
        }),
      ).toBe(true);
      expect(row).toMatchObject({ id: "codex:424242", engine: "codex", cwd: worktree, started_by: "cc", terminal: "t5", state: "waiting", waiting_for: "auth" });

      const ok = await sessions.attach("t5");
      const places = { hc, configHome: bin, home: herdrHome(home), runtime: join(tmp, "cc-for-mac") };
      expect(ok).toEqual({ terminal: "t5", status: "ok", ...attachCommand(places, env, "t5", "linux"), cols: 100, rows: 30 });
      expect(problems(resultSchema, { id: 1, result: ok })).toEqual([]);
      expect(await sessions.attach("t6")).toEqual({ terminal: "t6", status: "refused", reason: "not_listed" });
      expect(await sessions.attach("t7")).toEqual({ terminal: "t7", status: "refused", reason: "not_listed" });

      // Codex quit, and herdr-core's terminal finished: the session has ended, and nothing is attached.
      terminals[0] = { ...terminals[0], state: "exited" };
      expect(await sessions.attach("t5")).toEqual({ terminal: "t5", status: "refused", reason: "terminal_ended" });
      clock.mono += 3000;
      const after = await sessions.view({});
      expect("view" in after ? after.view.sessions.rows.find((found) => found.id === "codex:424242")?.state : undefined).toBe("ended");
    } finally {
      for (const connection of connections) connection.destroy();
      sessions.stop();
      server.close();
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 40_000);
});

describe("terminal.attach through the core's dispatch", () => {
  const runtime: Runtime = {
    fetch: () => Promise.reject(new Error("no network here")),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms) => Bun.sleep(ms),
    log: () => {},
  };
  const client = new BoardClient(runtime);
  const tmp = mkdtempSync("/tmp/cca-");
  const sessions = new LocalSessions(runtime, { env: { HOME: home, TMPDIR: tmp } });
  const core = new Core(runtime, client, new Registry(client, runtime), undefined, undefined, undefined, undefined, undefined, undefined, undefined, sessions);
  afterAll(() => {
    core.abortAll();
    sessions.stop();
    rmSync(tmp, { recursive: true, force: true });
  });

  test("answers in the protocol's form", async () => {
    const answer = await core.handle(JSON.stringify({ id: 1, method: "terminal.attach", params: { terminal: "t4" } }));
    expect(answer).toEqual({ id: 1, result: { terminal: "t4", status: "refused", reason: "not_listed" } });
    expect(problems(resultSchema, answer)).toEqual([]);
  });

  test("refuses a terminal that is not one line of 40 at most, and a field it does not know", async () => {
    for (const params of [{ terminal: "" }, { terminal: "t1\nt2" }, { terminal: "t".repeat(41) }, { terminal: "t1", cols: 80 }, {}]) {
      expect(await core.handle(JSON.stringify({ id: 2, method: "terminal.attach", params }))).toMatchObject({ id: 2, error: { code: "invalid_params" } });
    }
  });
});

// --- Against a scratch core of Linux's hc 0.1.23 -------------------------------------------------

const HC = process.env.CC_HC_BIN;
if (!HC) console.log("CC_HC_BIN is not set: the attach against a scratch herdr-core is skipped (bun tools/herdr-core/fetch.ts fetches one).");

/** What a pseudo-terminal of `cols` by `rows` shows of a program run with exactly `argv`, `env` and `cwd`. */
function runInTerminal(argv: string[], env: string[], cwd: string, cols: number, rows: number) {
  let shown = "";
  const proc = Bun.spawn(argv, {
    env: Object.fromEntries(env.map((pair) => [pair.slice(0, pair.indexOf("=")), pair.slice(pair.indexOf("=") + 1)])),
    cwd,
    terminal: { cols, rows, data: (_terminal, data) => (shown += new TextDecoder().decode(data)) },
  });
  return { proc, shown: () => shown };
}

describe.skipIf(!HC)("the attach, against a scratch core (CC_HC_BIN)", () => {
  test("argv and environment exact, refused for a terminal no session runs in, and run as named it paints the session's screen, sends the session only what is typed, ends, and attaches again", async () => {
    const tmp = shortTmp();
    const scratchHome = join(root, "hc-home");
    mkdirSync(scratchHome);
    const configHome = join(root, "hc-config");
    mkdirSync(join(configHome, "herdr-core"), { recursive: true });
    copyFileSync(join(REPO, "app", "Resources", "herdr-core", "config.toml"), join(configHome, "herdr-core", "config.toml"));
    const coreEnv = { HOME: scratchHome, TMPDIR: tmp, LANG: "C.UTF-8" };
    const { runtime, clock } = testRuntime();
    const sessions = new LocalSessions(runtime, { env: coreEnv, hc: HC!, configHome });
    opened.push(sessions);
    const state = join(scratchHome, "Library", "Application Support", "CC for Mac", "herdr");
    const herdrEnv = {
      PATH: "/usr/bin:/bin:/usr/sbin:/sbin",
      SHELL: "/bin/sh",
      HC_SESSION: "cc-for-mac",
      HC_SOCKET: join(tmp, "cc-for-mac", "hc.sock"),
      XDG_CONFIG_HOME: configHome,
      XDG_STATE_HOME: join(state, "state"),
      XDG_DATA_HOME: join(state, "data"),
      HOME: scratchHome,
      TMPDIR: tmp,
      LANG: "C.UTF-8",
      USER: ACCOUNT,
      LOGNAME: ACCOUNT,
    };
    const cli = (args: string[]) => {
      const out = Bun.spawnSync([HC!, ...args], { env: herdrEnv, cwd: scratchHome, stdout: "pipe", stderr: "pipe", timeout: 30_000 });
      if (out.exitCode !== 0) throw new Error(`${args.join(" ")}: ${out.stderr.toString()}`);
      return out.stdout.toString();
    };
    const get = (name: string) => JSON.parse(cli(["get", name, "--json"])) as { address: string; pid?: number | null; state: string; cols: number; rows: number };
    try {
      expect(
        await until(async () => {
          clock.mono += 3000;
          const answer = await sessions.view({});
          return "view" in answer && answer.view.herdr.terminals !== undefined;
        }),
      ).toBe(true);
      // A session's terminal, which prints a line and waits; and a terminal no session runs in.
      // run --bg answers before the program has a pid; get gives it.
      const started = async (name: string) => {
        let got = get(name);
        if (!(await until(() => typeof (got = get(name)).pid === "number"))) throw new Error(`${name} has no pid`);
        return { address: got.address, pid: got.pid as number };
      };
      // The session's program prints a line, then keeps every byte that reaches it, raw.
      const reached = join(root, "reached.bin");
      writeFileSync(reached, "");
      const program = `printf 'CC-61 paints this screen\\n'; /bin/stty raw -echo; exec /bin/cat >> '${reached}'`;
      cli(["run", "--name", "shown", "--bg", "--no-notify", "--json", "--", "/bin/sh", "-c", program]);
      cli(["run", "--name", "other", "--bg", "--no-notify", "--json", "--", "/bin/sleep", "301"]);
      const shown = await started("shown");
      const other = await started("other");
      sessions.hear(hook("shown-session", shown.pid));
      expect(
        await until(async () => {
          clock.mono += 3000;
          await sessions.view({});
          return sessions.terminals.length >= 2;
        }),
      ).toBe(true);

      const ok = await sessions.attach(shown.address);
      if (ok.status !== "ok") throw new Error(`refused: ${JSON.stringify(ok)}`);
      const size = get("shown");
      expect(ok).toEqual({
        terminal: shown.address,
        status: "ok",
        program: HC!,
        argv: [HC!, "attach", "--", shown.address],
        cwd: ATTACH_CWD,
        env: Object.entries({ ...herdrEnv, TERM: ATTACH_TERM })
          .map(([name, value]) => `${name}=${value}`)
          .sort(),
        cols: size.cols,
        rows: size.rows,
      });
      expect(problems(resultSchema, { id: 1, result: ok })).toEqual([]);
      expect(await sessions.attach(other.address)).toEqual({ terminal: other.address, status: "refused", reason: "not_listed" });

      // Run as the view runs it: exactly the program, argv, environment and folder, in a
      // pseudo-terminal of the session's size, written nothing.
      const first = runInTerminal(ok.argv, ok.env, ok.cwd, ok.cols!, ok.rows!);
      expect(await until(() => first.shown().includes("CC-61 paints this screen"))).toBe(true);
      const cmdline = readFileSync(`/proc/${first.proc.pid}/cmdline`, "utf8").split("\0").slice(0, -1);
      const environ = readFileSync(`/proc/${first.proc.pid}/environ`, "utf8").split("\0").filter((pair) => pair !== "");
      expect(cmdline).toEqual(ok.argv);
      expect(environ.sort()).toEqual(ok.env);
      // At the session's own size the attach resizes nothing.
      expect([get("shown").cols, get("shown").rows]).toEqual([size.cols, size.rows]);
      // Nothing typed, nothing reaches the session: the attach asked its terminal what it asks,
      // and sent the session none of it. A fixed wait, for nothing to happen in it: three times
      // the half second the attach gives its terminal to answer.
      await Bun.sleep(1500);
      expect(readFileSync(reached, "utf8")).toBe("");
      // Typed into the attach's terminal, as the person types: that, and only that, reaches it.
      first.proc.terminal!.write("typed by the person");
      expect(await until(() => readFileSync(reached, "utf8") === "typed by the person")).toBe(true);

      // Closing the view ends the attach; the session runs on in herdr-core.
      first.proc.kill("SIGTERM");
      expect(await first.proc.exited).toBe(0);
      expect(get("shown").state).toBe("live");

      // Opened again: asked again, attached again, the screen painted again. The time is said,
      // not held to CC-8's second: that is the owner's check on the Mac, where SwiftTerm answers
      // the attach's questions. This terminal answers none, so the attach waits its half second
      // for them, and a machine busy with builds stretches the rest.
      const startedAt = performance.now();
      const again = await sessions.attach(shown.address);
      if (again.status !== "ok") throw new Error(`refused: ${JSON.stringify(again)}`);
      const askedIn = performance.now() - startedAt;
      const second = runInTerminal(again.argv, again.env, again.cwd, again.cols!, again.rows!);
      expect(await until(() => second.shown().includes("CC-61 paints this screen"))).toBe(true);
      const paintedIn = performance.now() - startedAt;
      console.log(`asked the core in ${Math.round(askedIn)} ms, attached again and painted in ${Math.round(paintedIn)} ms`);
      // Quitting the app closes the attach's terminal: the attach ends, and the session runs on,
      // sent nothing more.
      second.proc.terminal!.close();
      await second.proc.exited;
      expect(get("shown").state).toBe("live");
      // A fixed wait, for nothing to happen in it: no byte reaches the session as the attach ends.
      await Bun.sleep(300);
      expect(readFileSync(reached, "utf8")).toBe("typed by the person");

      // The terminal ended: refused, saying so.
      cli(["kill", "shown"]);
      let ended = await sessions.attach(shown.address);
      expect(await until(async () => (ended = await sessions.attach(shown.address)).status !== "ok")).toBe(true);
      expect(ended).toEqual({ terminal: shown.address, status: "refused", reason: "terminal_ended" });
    } finally {
      sessions.stop();
      for (const name of ["shown", "other"]) {
        try {
          cli(["kill", name]);
        } catch {}
      }
      try {
        cli(["server", "stop", "--json"]);
      } catch {}
      rmSync(tmp, { recursive: true, force: true });
    }
  }, 150_000);
});
