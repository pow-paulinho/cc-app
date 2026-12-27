// sessions.view as the app asks for it (CC-52): through the core's dispatch, and from the
// core as a process on a pipe, the compiled one when CC_CORE_BIN names it. With CC_HC_BIN
// too, the compiled core runs from a bundle laid out as make-app.sh lays it out, and starts
// the herdr-core beside it.
import { afterAll, describe, expect, test } from "bun:test";
import { chmodSync, copyFileSync, existsSync, linkSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import type { Runtime } from "../../src/runtime/index.ts";
import { herdrEnv, herdrHome } from "../../src/sessions/herdr.ts";
import { LocalSessions } from "../../src/sessions/sessions.ts";
import { makeCheckouts } from "./git-fixtures.ts";
import { recordedPayloads } from "./payloads.ts";

const CORE_DIR = join(import.meta.dir, "..", "..");
const REPO = join(CORE_DIR, "..");
const COMPILED = process.env.CC_CORE_BIN;
const HC = process.env.CC_HC_BIN;
const root = mkdtempSync(join(tmpdir(), "cc-sessions-view-"));
const checkouts = makeCheckouts(join(root, "code"));
const home = join(root, "home");
mkdirSync(home);
const cleanups: Array<() => void> = [];
afterAll(() => {
  for (const cleanup of cleanups.reverse()) {
    try {
      cleanup();
    } catch {}
  }
  rmSync(root, { recursive: true, force: true });
});

function shortTmp(): string {
  const folder = mkdtempSync("/tmp/ccs-");
  chmodSync(folder, 0o700);
  cleanups.push(() => rmSync(folder, { recursive: true, force: true }));
  return folder;
}

/** A stand-in claude that prints the list `entries` and notes each run. */
function standInClaude(entries: unknown[]): string {
  const bin = mkdtempSync(join(root, "bin-"));
  writeFileSync(join(bin, "agents.json"), JSON.stringify(entries));
  writeFileSync(
    join(bin, "claude"),
    ["#!/bin/sh", 'here="$(dirname "$0")"', 'echo run >> "$here/runs"', 'cat "$here/agents.json"', ""].join("\n"),
    { mode: 0o755 },
  );
  return join(bin, "claude");
}

const resultSchema = MESSAGE_TYPES["sessions.view.result"]!;

describe("the sessions.view fixtures", () => {
  const folder = join(CORE_DIR, "protocol", "fixtures", "sessions.view");
  const files = readdirSync(folder).filter((file) => file.endsWith(".json"));

  test("the folder holds the first answer, one unchanged, one with every source failing, and a request naming no claude; CC-65: one with Codex's sessions", () => {
    expect(files.sort()).toEqual(["codex.result.json", "failed.result.json", "first.result.json", "no-claude.request.json", "unchanged.result.json"]);
  });

  test.each(files)("%s decodes, and encodes again to the same JSON", (file) => {
    const value = JSON.parse(readFileSync(join(folder, file), "utf8"));
    const schema = MESSAGE_TYPES[file.endsWith(".request.json") ? "sessions.view.request" : "sessions.view.result"]!;
    expect(problems(schema, value)).toEqual([]);
    expect(rebuild(schema, value)).toEqual(value);
  });
});

describe("sessions.view through the core's dispatch", () => {
  const fetched: string[] = [];
  const runtime: Runtime = {
    fetch: (url) => {
      fetched.push(String(url));
      return Promise.reject(new Error("no network here"));
    },
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms) => Bun.sleep(ms),
    log: () => {},
  };
  const client = new BoardClient(runtime);
  const tmp = shortTmp();
  // CC-65: the Codex sessions the core looks for are this test's own, whatever else the machine runs.
  const sessions = new LocalSessions(runtime, { env: { HOME: home, TMPDIR: tmp }, codexUnder: root });
  const core = new Core(runtime, client, new Registry(client, runtime), undefined, undefined, undefined, undefined, undefined, undefined, undefined, sessions);
  cleanups.push(() => core.abortAll());

  test("answers the view, in the protocol's form, and then that it is unchanged", async () => {
    const claude = standInClaude([{ cwd: checkouts.task, kind: "interactive", startedAt: 1, sessionId: "listed", pid: process.pid, status: "busy" }]);
    const first = await core.handle(JSON.stringify({ id: 1, method: "sessions.view", params: { claude } }));
    expect(problems(resultSchema, first)).toEqual([]);
    const result = (first as { result: { revision: string; view: { sessions: { rows: Array<{ id: string; task?: string }> }; hooks: unknown } } }).result;
    expect(result.view.hooks).toEqual({ status: "listening", socket: join(tmp, "cc-for-mac", "hook.sock") });
    expect(result.view.sessions.rows.map((row) => [row.id, row.task])).toEqual([["listed", "CC-52"]]);
    const again = await core.handle(JSON.stringify({ id: 2, method: "sessions.view", params: { claude, revision: result.revision } }));
    expect(again).toEqual({ id: 2, result: { revision: result.revision, unchanged: true } });
    expect(problems(resultSchema, again)).toEqual([]);
  });

  test("refuses a claude that is not an absolute path to a program named claude, and runs nothing", async () => {
    for (const claude of ["claude", "/bin/sh", "/usr/local/bin/claude\n", "/opt/claude/../claude-x"]) {
      expect(await core.handle(JSON.stringify({ id: 3, method: "sessions.view", params: { claude } }))).toEqual({
        id: 3,
        error: { code: "invalid_params", message: "$.params.claude is not in the expected form." },
      });
    }
    expect(await core.handle(JSON.stringify({ id: 4, method: "sessions.view", params: { claude: "/x/claude", extra: 1 } }))).toMatchObject({
      error: { code: "invalid_params" },
    });
  });

  test("asks the board nothing", () => {
    expect(fetched).toEqual([]);
  });
});

/** Runs the core with `env` as its whole environment, sends lines as `next` asks, then closes its stdin. */
async function converse(command: string[], env: Record<string, string>, next: (answers: Array<Record<string, unknown>>) => string | null | Promise<string | null>) {
  const proc = Bun.spawn(command, { cwd: root, env, stdin: "pipe", stdout: "pipe", stderr: "pipe" });
  const answers: Array<Record<string, unknown>> = [];
  let buffered = "";
  const decoder = new TextDecoder();
  const read = (async () => {
    for await (const chunk of proc.stdout) {
      buffered += decoder.decode(chunk, { stream: true });
      const lines = buffered.split("\n");
      buffered = lines.pop() ?? "";
      for (const line of lines) if (line.trim() !== "") answers.push(JSON.parse(line));
    }
  })();
  const stderr = new Response(proc.stderr).text();
  const deadline = performance.now() + 50_000;
  let sent = 0;
  for (;;) {
    const line = await next(answers);
    if (line === null) break;
    sent++;
    proc.stdin.write(`${line}\n`);
    await proc.stdin.flush();
    while (answers.length < sent) {
      if (performance.now() > deadline) throw new Error(`the core never answered: ${await stderr}`);
      await Bun.sleep(10);
    }
  }
  const closedAt = performance.now();
  await proc.stdin.end();
  await read;
  await proc.exited;
  return { answers, stderr: await stderr, status: proc.exitCode, msToExit: performance.now() - closedAt };
}

const hookCommand = (): string[] => {
  const compiled = COMPILED ? join(dirname(COMPILED), "cc-hook") : undefined;
  return compiled && existsSync(compiled) ? [compiled] : [process.execPath, join(CORE_DIR, "src", "hook", "main.ts")];
};

describe(COMPILED ? `sessions.view from the compiled core (${COMPILED})` : "sessions.view from the core run from source", () => {
  test("listens for cc-hook, shows what it sent, and removes its socket as it exits; the core's own environment goes nowhere", async () => {
    const tmp = shortTmp();
    const command = COMPILED ? [COMPILED] : [process.execPath, join(CORE_DIR, "src", "main.ts")];
    const claude = standInClaude([]);
    writeFileSync(join(dirname(claude), "claude"), ["#!/bin/sh", '/usr/bin/env > "$(dirname "$0")/env"', "echo '[]'", ""].join("\n"), { mode: 0o755 });
    const session = "0f6c7a52-2b2b-4c52-9a52-0000000000aa";
    const permission = recordedPayloads(session, checkouts.task).find(([label]) => label === "PermissionRequest")![1];
    let socket = "";
    let asked = 0;
    const { answers, status, msToExit, stderr } = await converse(
      command,
      { PATH: "/usr/bin:/bin", HOME: home, TMPDIR: tmp, CC_SESSIONS_CANARY: "the core's own" },
      async (got) => {
        if (asked === 0) {
          asked++;
          return JSON.stringify({ id: 1, method: "sessions.view", params: { claude } });
        }
        const last = got.at(-1) as { result?: { view?: { hooks: { socket?: string }; sessions: { rows: Array<{ id: string; state: string }> } } } };
        if (asked === 1) {
          socket = last.result?.view?.hooks.socket ?? "";
          expect(socket).toBe(join(tmp, "cc-for-mac", "hook.sock"));
          // Claude Code runs cc-hook with the payload on its stdin, and its socket's path as its one argument.
          const hook = Bun.spawn([...hookCommand(), socket], { stdin: "pipe", stdout: "pipe", stderr: "pipe", env: { PATH: "/usr/bin:/bin" } });
          hook.stdin.write(JSON.stringify(permission));
          await hook.stdin.end();
          expect(await new Response(hook.stdout).text()).toBe("");
          expect(await hook.exited).toBe(0);
        }
        const rows = last.result?.view?.sessions.rows ?? [];
        if (rows.some((row) => row.id === session) || asked > 40) return null;
        asked++;
        await Bun.sleep(50);
        return JSON.stringify({ id: asked, method: "sessions.view", params: { claude } });
      },
    );
    for (const answer of answers) expect(problems(resultSchema, answer)).toEqual([]);
    const view = (answers.at(-1) as { result: { view: { sessions: { rows: Array<Record<string, unknown>> }; herdr: unknown; agents: unknown } } }).result.view;
    expect(view.sessions.rows.find((row) => row.id === session)).toMatchObject({
      cwd: checkouts.task,
      branch: "task/CC-52-the-app-keeps-its-own-herdr-core",
      board: "pow/cc-app",
      task: "CC-52",
      state: "waiting",
      waiting_for: "permission",
      heard_from: "hooks",
    });
    // Neither herdr-core beside this core, nor a claude that lists anything.
    expect(view.herdr).toEqual({ status: "missing", message: "The app carries no herdr-core beside its core." });
    expect(view.agents).toEqual({ status: "polling" });
    expect(status).toBe(0);
    expect(msToExit).toBeLessThan(1000);
    expect(existsSync(socket)).toBe(false);
    expect(existsSync(join(tmp, "cc-for-mac"))).toBe(true);
    const claudeEnv = readFileSync(join(dirname(claude), "env"), "utf8");
    expect(claudeEnv).not.toContain("CC_SESSIONS_CANARY");
    expect(claudeEnv).toContain("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1");
    expect(stderr).not.toContain("CC_SESSIONS_CANARY");
  }, 60_000);
});

if (COMPILED && !HC) console.log("CC_HC_BIN is not set: the compiled core's run with the herdr-core beside it is skipped.");

describe.skipIf(!COMPILED || !HC)("the compiled core in a bundle, with the herdr-core beside it (CC_CORE_BIN, CC_HC_BIN)", () => {
  test("finds herdr-core and its config in the bundle, starts it with nothing of its own environment, and leaves it running", async () => {
    // As make-app.sh lays it out: herdr-core and cc-hook beside cc-core, the config in Resources.
    const app = join(root, "CC for Mac.app", "Contents");
    mkdirSync(join(app, "MacOS"), { recursive: true });
    mkdirSync(join(app, "Resources", "herdr-core"), { recursive: true });
    const place = (from: string, to: string) => {
      try {
        linkSync(from, to);
      } catch {
        copyFileSync(from, to);
        chmodSync(to, 0o755);
      }
    };
    place(COMPILED!, join(app, "MacOS", "cc-core"));
    place(HC!, join(app, "MacOS", "herdr-core"));
    copyFileSync(join(REPO, "app", "Resources", "herdr-core", "config.toml"), join(app, "Resources", "herdr-core", "config.toml"));
    const tmp = shortTmp();
    const scratchHome = join(root, "bundle-home");
    mkdirSync(scratchHome);
    const coreEnv = { HOME: scratchHome, TMPDIR: tmp };
    const env = herdrEnv({ hc: join(app, "MacOS", "herdr-core"), configHome: join(app, "Resources"), home: herdrHome(scratchHome), runtime: join(tmp, "cc-for-mac") }, coreEnv);
    const hc = (args: string[]) => Bun.spawnSync([HC!, ...args], { env, cwd: scratchHome, stdout: "pipe", stderr: "pipe", timeout: 30_000 });
    cleanups.push(() => hc(["server", "stop", "--json"]));

    let asked = 0;
    const { answers, status } = await converse(
      [join(app, "MacOS", "cc-core")],
      { PATH: "/usr/bin:/bin", ...coreEnv, CC_SESSIONS_CANARY: "the core's own" },
      async (got) => {
        const herdr = (got.at(-1) as { result?: { view?: { herdr: { status: string; terminals?: number } } } } | undefined)?.result?.view?.herdr;
        // CC-57: running, once it has listed its terminals.
        if ((herdr?.status === "running" && herdr.terminals !== undefined) || herdr?.status === "failed" || asked > 80) return null;
        asked++;
        if (asked > 1) await Bun.sleep(250);
        return JSON.stringify({ id: asked, method: "sessions.view", params: {} });
      },
    );
    expect(status).toBe(0);
    for (const answer of answers) expect(problems(resultSchema, answer)).toEqual([]);
    // A scratch home's herdr-core has no terminal yet (CC-57).
    expect((answers.at(-1) as { result: { view: { herdr: unknown } } }).result.view.herdr).toEqual({ status: "running", terminals: 0 });

    // Still running after the core exited, with the environment the core built and HC_RUNTIME.
    const state = hc(["server", "status", "--json"]);
    expect(state.exitCode).toBe(0);
    const pid = (JSON.parse(state.stdout.toString()) as { pid: number }).pid;
    const environ = readFileSync(`/proc/${pid}/environ`, "utf8").split("\0").filter((pair) => pair !== "").sort();
    expect(environ).toEqual(
      Object.entries({ ...env, HC_RUNTIME: "1" })
        .map(([key, value]) => `${key}=${value}`)
        .sort(),
    );
    expect(environ.join("\n")).not.toContain("CC_SESSIONS_CANARY");
    expect(env.XDG_CONFIG_HOME).toBe(join(app, "Resources"));
  }, 60_000);
});
