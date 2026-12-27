// The proof's own tests, on Linux (CC-9): what can be checked without Claude Code.
//
// Inputs shaped like the reference's documented ones (payloads.json) go through the real
// hook, compiled as run.sh compiles it, to the real listener. The records must hold each
// field's name, type and size, and never a value: every string a session could carry is
// planted as a CANARY, and with the session id, cwd and transcript path it is searched
// for in everything the listener wrote or printed. The hook must exit 0, print nothing
// and be gone within 2 seconds with no socket, a refused one, a listener that never
// reads, and stdin never closed. The settings file, the debug-log reader, the report and
// the MCP server are checked on their own.
//
//   bun test ./tools/hooks-proof/test/proof.test.ts

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { commandName, ownHooks, parseDebugLog, report } from "../analyze.ts";
import { CASES, runCase } from "../selftest.ts";
import { hooksSettings, mcpConfig } from "../settings.ts";
import { HOOKS, LABELS } from "../shared.ts";

const here = join(import.meta.dir, "..");
const bun = process.execPath;
const work = mkdtempSync(join(tmpdir(), "hp-"));
const privateFolder = join(work, "p");
const results = join(work, "results");
const scratch = join(work, "scratch");
const hook = join(privateFolder, "hook");
const socket = join(privateFolder, "l.sock");
const transcript = join(work, "transcript.jsonl");
const session = "5e55i0n-CANARY-0000-4000-8000-000000000001";
const BRANCH = "cc-hooks-proof";

const fixtures = JSON.parse(readFileSync(join(import.meta.dir, "payloads.json"), "utf8")) as Record<string, unknown>;
const payloadText = (label: string): string =>
  JSON.stringify(fixtures[label])
    .replaceAll("{{SESSION}}", session)
    .replaceAll("{{CWD}}", scratch)
    .replaceAll("{{TRANSCRIPT}}", transcript);

// The events Claude Code's hooks reference documents, from its table of events.
const DOCUMENTED_EVENTS = [
  "SessionStart", "Setup", "UserPromptSubmit", "UserPromptExpansion", "PreSkillShellCommand", "PreToolUse",
  "PermissionRequest", "PermissionDenied", "PostToolUse", "PostToolUseFailure", "PostToolBatch", "Notification",
  "MessageDisplay", "SubagentStart", "SubagentStop", "TaskCreated", "TaskCompleted", "Stop", "StopFailure",
  "Interrupt", "TeammateIdle", "InstructionsLoaded", "ConfigChange", "CwdChanged", "DirectoryAdded", "FileChanged",
  "WorktreeCreate", "WorktreeRemove", "PreCompact", "PostCompact", "PreModelSwitch", "PostModelSwitch",
  "Elicitation", "ElicitationResult", "SessionEnd",
];

let listener: ReturnType<typeof Bun.spawn> | null = null;

function git(...args: string[]): void {
  const result = Bun.spawnSync(["git", "-C", scratch, ...args], { stdout: "ignore", stderr: "pipe" });
  if (result.exitCode !== 0) throw new Error(`git ${args.join(" ")}: ${result.stderr.toString()}`);
}

async function until(condition: () => boolean, what: string, ms = 10_000): Promise<void> {
  const deadline = Date.now() + ms;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error(`timed out waiting for ${what}`);
    await Bun.sleep(20);
  }
}

function lines(file: string): Record<string, unknown>[] {
  if (!existsSync(file)) return [];
  return readFileSync(file, "utf8")
    .split("\n")
    .filter((line) => line !== "")
    .map((line) => JSON.parse(line) as Record<string, unknown>);
}

interface HookRun {
  exit: number | null;
  stdout: string;
  stderr: string;
  ms: number;
}

async function runHook(input: string | Uint8Array, label: string, run = "test-run", socketPath = socket): Promise<HookRun> {
  const began = performance.now();
  const child = Bun.spawn([hook, socketPath, label, run], { stdin: "pipe", stdout: "pipe", stderr: "pipe" });
  child.stdin.write(input);
  await child.stdin.end();
  const [exit, stdout, stderr] = await Promise.all([
    child.exited,
    new Response(child.stdout).text(),
    new Response(child.stderr).text(),
  ]);
  return { exit, stdout, stderr, ms: performance.now() - began };
}

beforeAll(async () => {
  mkdirSync(privateFolder, { mode: 0o700 });
  chmodSync(privateFolder, 0o700);
  mkdirSync(scratch);
  git("init", "-q");
  git("symbolic-ref", "HEAD", `refs/heads/${BRANCH}`);
  writeFileSync(join(scratch, "README.txt"), "scratch\n");
  git("add", "README.txt");
  git("-c", "user.name=t", "-c", "user.email=t@localhost", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "s");
  writeFileSync(transcript, "");
  const build = Bun.spawnSync(
    [bun, "build", join(here, "hook.ts"), "--compile", "--no-compile-autoload-dotenv", "--no-compile-autoload-bunfig", "--outfile", hook],
    { stdout: "pipe", stderr: "pipe" },
  );
  if (build.exitCode !== 0) throw new Error(`could not build the hook: ${build.stderr.toString()}`);
  listener = Bun.spawn(
    [bun, join(here, "listener.ts"), "--socket", socket, "--out", results, "--scratch", scratch, "--branch", BRANCH],
    { stdout: "pipe", stderr: "pipe" },
  );
  await until(() => existsSync(socket), "the listener's socket");
}, 60_000);

afterAll(() => {
  listener?.kill("SIGTERM");
  rmSync(work, { recursive: true, force: true });
});

describe("the hook, through the real listener", () => {
  const runs: Record<string, HookRun> = {};

  beforeAll(async () => {
    for (const label of LABELS) runs[label] = await runHook(payloadText(label), label);
    await until(() => lines(join(results, "events.jsonl")).length >= LABELS.length, "a record for each hook");
  }, 60_000);

  test("exits 0, prints nothing and is gone well within 2 seconds, for every hook", () => {
    for (const label of LABELS) {
      const run = runs[label];
      expect(run?.exit).toBe(0);
      expect(run?.stdout).toBe("");
      expect(run?.stderr).toBe("");
      expect(run?.ms).toBeLessThan(2000);
    }
  });

  test("the listener records every hook with its fields' names, types and sizes", () => {
    const records = lines(join(results, "events.jsonl"));
    for (const label of LABELS) {
      const record = records.find((one) => one.label === label);
      expect(record).toBeDefined();
      const input = JSON.parse(payloadText(label)) as Record<string, unknown>;
      const expected = Object.entries(input).map(([name, value]) => ({
        name,
        type: value === null ? "null" : Array.isArray(value) ? "array" : typeof value,
        size: new TextEncoder().encode(JSON.stringify(value)).length,
      }));
      expect(record?.fields).toEqual(expected);
      expect(record?.run).toBe("test-run");
      expect(record?.known_label).toBe(true);
      expect(record?.parsed).toBe(true);
      expect(record?.bytes).toBe(new TextEncoder().encode(payloadText(label)).length);
      expect(record?.event_matches_label).toBe(true);
      expect(record?.matcher_matches_label).toBe(label.includes(":") ? true : null);
    }
  });

  test("works out the session, the branch, cwd and the transcript, and keeps only the answers", () => {
    const records = lines(join(results, "events.jsonl"));
    for (const record of records) {
      expect(record.session).toBe("s1");
      expect(record.cwd_in_scratch).toBe(true);
      expect(record.transcript_exists).toBe(true);
      const branch = record.branch as { derived: boolean; matches_scratch: boolean; git_ms: number };
      expect(branch.derived).toBe(true);
      expect(branch.matches_scratch).toBe(true);
      expect(Object.keys(branch).sort()).toEqual(["derived", "git_ms", "matches_scratch"]);
    }
  });

  test("times each hook from its process starting to the listener", () => {
    for (const record of lines(join(results, "events.jsonl"))) {
      const ms = record.ms as Record<string, number | null>;
      for (const key of ["start_to_listener", "start_to_code", "code_to_read", "read_to_sent", "sent_to_listener"]) {
        expect(typeof ms[key]).toBe("number");
        expect(ms[key] as number).toBeGreaterThanOrEqual(0);
      }
      expect(ms.start_to_listener as number).toBeLessThan(2000);
    }
  });

  test("never records or prints a value: no canary, session id, cwd, transcript path or branch", async () => {
    listener?.kill("SIGTERM");
    await listener?.exited;
    const printed =
      (await new Response(listener?.stdout as ReadableStream).text()) +
      (await new Response(listener?.stderr as ReadableStream).text());
    const written = readdirSync(results).map((name) => readFileSync(join(results, name), "utf8")).join("\n");
    for (const text of [printed, written]) {
      expect(text).not.toContain("CANARY");
      expect(text).not.toContain(session);
      expect(text).not.toContain(scratch);
      expect(text).not.toContain(transcript);
      expect(text).not.toContain(BRANCH);
    }
    // The listener is started again for the tests after this one.
    listener = Bun.spawn(
      [bun, join(here, "listener.ts"), "--socket", socket, "--out", results, "--scratch", scratch, "--branch", BRANCH],
      { stdout: "pipe", stderr: "pipe" },
    );
    await until(() => existsSync(socket), "the listener's socket again");
  }, 20_000);
});

describe("the hook when things go wrong", () => {
  test("keeps its promises with no socket, a refused one, a listener that never reads, and stdin left open", async () => {
    for (const which of CASES) {
      const tries = await runCase(hook, privateFolder, which, 3);
      for (const one of tries) {
        expect(one.exit).toBe(0);
        expect(one.stdout_bytes).toBe(0);
        expect(one.stderr_bytes).toBe(0);
        expect(one.wall_ms).toBeLessThan(2000);
      }
    }
  }, 30_000);

  test("input that is not JSON, or an array, is recorded as unparsed, with no fields", async () => {
    const before = lines(join(results, "events.jsonl")).length;
    expect((await runHook("not json CANARY", "Stop", "bad-input")).exit).toBe(0);
    expect((await runHook("[1,2,3]", "Stop", "bad-input")).exit).toBe(0);
    await until(() => lines(join(results, "events.jsonl")).length >= before + 2, "two records");
    const records = lines(join(results, "events.jsonl")).filter((one) => one.run === "bad-input");
    for (const record of records) {
      expect(record.parsed).toBe(false);
      expect(record.fields).toEqual([]);
      expect(record.session).toBeNull();
    }
  });

  test("input past the limit is counted, not read, and the hook still ends in time", async () => {
    const big = new Uint8Array(17 * 1024 * 1024).fill(0x20);
    const run = await runHook(big, "PostToolUse", "big-input");
    expect(run.exit).toBe(0);
    expect(run.stdout + run.stderr).toBe("");
    expect(run.ms).toBeLessThan(2000);
    await until(() => lines(join(results, "events.jsonl")).some((one) => one.run === "big-input"), "the big input's record");
    const record = lines(join(results, "events.jsonl")).find((one) => one.run === "big-input");
    expect(record?.truncated).toBe(true);
    expect(record?.bytes).toBe(big.length);
    expect(record?.fields).toEqual([]);
  }, 20_000);

  test("a key that does not read as a name is kept as (unnamed)", async () => {
    const input = JSON.stringify({ session_id: session, "CANARY key with spaces": 1, hook_event_name: "Stop" });
    await runHook(input, "Stop", "odd-key");
    await until(() => lines(join(results, "events.jsonl")).some((one) => one.run === "odd-key"), "the odd key's record");
    const record = lines(join(results, "events.jsonl")).find((one) => one.run === "odd-key");
    expect((record?.fields as { name: string }[]).map((field) => field.name)).toEqual(["session_id", "(unnamed)", "hook_event_name"]);
  });

  test("the hook with too few arguments exits 0 and prints nothing", async () => {
    const child = Bun.spawn([hook], { stdin: "pipe", stdout: "pipe", stderr: "pipe" });
    await child.stdin.end();
    expect(await child.exited).toBe(0);
    expect(await new Response(child.stdout).text()).toBe("");
    expect(await new Response(child.stderr).text()).toBe("");
  });
});

describe("the listener", () => {
  test("refuses a socket folder others can enter", () => {
    const open = join(work, "open");
    mkdirSync(open, { mode: 0o755 });
    chmodSync(open, 0o755);
    const result = Bun.spawnSync(
      [bun, join(here, "listener.ts"), "--socket", join(open, "l.sock"), "--out", join(work, "r2"), "--scratch", scratch, "--branch", BRANCH],
      { stdout: "pipe", stderr: "pipe", timeout: 10_000 },
    );
    expect(result.exitCode).toBe(65);
    expect(existsSync(join(open, "l.sock"))).toBe(false);
  });

  test("records the owner's marks, and drops a mark it does not know", async () => {
    const send = (message: unknown): Promise<void> =>
      new Promise((resolve) => {
        void Bun.connect({
          unix: socket,
          socket: {
            open(peer) {
              peer.write(`${JSON.stringify(message)}\n`);
              peer.end();
            },
            close: () => resolve(),
            data() {},
            error: () => resolve(),
          },
        });
      });
    await send({ v: 1, kind: "mark", what: "turn-ended", run: "owner-permission-01", t_mark: 1 });
    await send({ v: 1, kind: "mark", what: "CANARY-not-a-mark", run: "owner-permission-01", t_mark: 2 });
    await until(() => lines(join(results, "marks.jsonl")).length >= 1, "the mark");
    await Bun.sleep(100);
    const marks = lines(join(results, "marks.jsonl"));
    expect(marks.map((mark) => mark.what)).toEqual(["turn-ended"]);
    expect(readFileSync(join(results, "marks.jsonl"), "utf8")).not.toContain("CANARY");
  });
});

describe("the throwaway settings file", () => {
  const settings = hooksSettings("/p/bin/hook", "/p/l.sock", "auto-01");

  test("holds hooks and nothing else, each a command hook in exec form with a 2-second timeout", () => {
    expect(Object.keys(settings)).toEqual(["hooks"]);
    const handlers = Object.values(settings.hooks).flatMap((groups) => groups.flatMap((group) => group.hooks));
    expect(handlers.length).toBe(HOOKS.length);
    for (const handler of handlers) {
      expect(handler.type).toBe("command");
      expect(handler.command).toBe("/p/bin/hook");
      expect(handler.args.slice(0, 1)).toEqual(["/p/l.sock"]);
      expect(handler.args[2]).toBe("auto-01");
      expect(handler.timeout).toBe(2);
    }
  });

  test("is async everywhere but Interrupt, which the reference says ignores it", () => {
    for (const [event, groups] of Object.entries(settings.hooks)) {
      for (const group of groups) expect(group.hooks[0]?.async).toBe(event === "Interrupt" ? undefined : true);
    }
  });

  test("names only events the reference documents, each label once, with its matcher", () => {
    for (const event of Object.keys(settings.hooks)) expect(DOCUMENTED_EVENTS).toContain(event);
    const labels = Object.entries(settings.hooks).flatMap(([event, groups]) =>
      groups.map((group) => (group.matcher === undefined ? event : `${event}:${group.matcher}`)),
    );
    expect(labels.sort()).toEqual([...LABELS].sort());
    for (const [event, groups] of Object.entries(settings.hooks)) {
      for (const group of groups) {
        expect(group.hooks[0]?.args[1]).toBe(group.matcher === undefined ? event : `${event}:${group.matcher}`);
      }
    }
  });

  test("the MCP configuration names one stdio server, the proof's", () => {
    expect(mcpConfig("/b/bun", "/r/mcp-elicit.ts")).toEqual({
      mcpServers: { "cc-hooks-proof": { type: "stdio", command: "/b/bun", args: ["/r/mcp-elicit.ts"] } },
    });
  });
});

describe("the debug log reader", () => {
  const log = [
    "2026-07-19T02:03:24.382Z [DEBUG] Hook output does not start with {, treating as plain text",
    "2026-07-19T02:03:24.382Z [DEBUG] \"Hook PostToolUse:Write (PostToolUse) success:\\nCANARY-hook-ran\"",
    "2026-07-19T02:03:24.400Z [DEBUG] Hooks: PostToolUse:Write [.claude/hooks/log-write.sh] finished with status 0 (31ms)",
    "2026-07-19T02:03:25.000Z [DEBUG] Getting matching hook commands for SessionStart with query: startup CANARY-convo",
    "2026-07-19T02:03:25.004Z [DEBUG] Hooks: SessionStart:startup [/p/bin/hook /p/l.sock SessionStart auto-01] moved to the background",
    "2026-07-19T02:03:26.000Z [DEBUG] Hooks: Stop [/p/bin/hook /p/l.sock Stop auto-01] moved to the background (3ms)",
    "2026-07-19T02:03:26.010Z [DEBUG] Hooks: Stop [/Users/someone/.claude/hooks/notify.sh --token CANARY-secret] finished with status 0 (12ms)",
    "2026-07-19T02:03:26.020Z [DEBUG] Hooks: PostToolUse:Write [${CLAUDE_PLUGIN_ROOT}/scripts/fmt.sh] (plugin formatter@market) finished with status 1 (8ms)",
    "2026-07-19T02:03:27.000Z [DEBUG] Hooks: Interrupt:user [/p/bin/hook /p/l.sock Interrupt auto-01] timed out after 2000ms",
    "2026-07-19T02:03:28.000Z [DEBUG] Hooks: SessionEnd:other [bash /Users/someone/bin/CANARY dir/end.sh] completed with status 0",
  ].join("\n");
  const { hooks } = parseDebugLog(log, "auto-01", "/p/bin/hook");

  test("reads the documented Hooks: lines, and tells the proof's hooks from the person's", () => {
    expect(hooks.map((line) => [line.event, line.ours, line.outcome, line.ms])).toEqual([
      ["PostToolUse", false, "finished", 31],
      ["SessionStart", true, "moved to the background", null],
      ["Stop", true, "moved to the background", 3],
      ["Stop", false, "finished", 12],
      ["PostToolUse", false, "finished", 8],
      ["Interrupt", true, "timed out", 2000],
      ["SessionEnd", false, "completed", null],
    ]);
  });

  test("bounds a line with no time by the nearest earlier line naming its event", () => {
    expect(hooks[1]?.window_ms).toBe(4);
  });

  test("keeps only names of the person's hooks: a program's file name and a plugin's", () => {
    expect(hooks.filter((line) => !line.ours).map((line) => [line.name, line.plugin])).toEqual([
      ["log-write.sh", null],
      ["notify.sh", null],
      ["fmt.sh", "formatter@market"],
      ["bash end.sh", null],
    ]);
    expect(JSON.stringify(hooks)).not.toContain("CANARY");
    expect(JSON.stringify(hooks)).not.toContain("someone");
  });

  test("names a command by its program, and by its script after an interpreter", () => {
    expect(commandName("jq -c '{source, reason}' >> ~/claude-interrupts.log")).toBe("jq");
    expect(commandName("bash ~/.claude/hooks/notify.sh --loud")).toBe("bash notify.sh");
    expect(commandName('"${CLAUDE_PROJECT_DIR}"/.claude/hooks/check-style.sh')).toBe("check-style.sh");
    expect(commandName("node")).toBe("node");
    expect(commandName("/Users/some one/bin/notifier --flag")).toBe("(a program at a path)");
    expect(commandName("/opt/homebrew/bin/terminal-notifier -title x")).toBe("(a program at a path)");
    expect(commandName("SECRET=CANARY curl https://example.com")).toBe("(unnamed)");
    expect(commandName("python3 /Users/a b/hook.py")).toBe("python3 hook.py");
  });

  test("lists the person's own hooks by event, matcher and name, read-only, and nothing else of theirs", () => {
    const user = join(work, "own-user.json");
    const managed = join(work, "own-managed.json");
    const userText = JSON.stringify({
      env: { TOKEN: "CANARY-token" },
      hooks: {
        Stop: [{ hooks: [{ type: "command", command: "bash ~/.claude/hooks/notify.sh --key CANARY-key" }] }],
        PreToolUse: [
          { matcher: "Bash", hooks: [{ type: "command", command: "/Users/CANARY/bin/guard" }] },
          { matcher: "mcp__CANARY.*", hooks: [{ type: "mcp_tool", server: "audit", tool: "log" }] },
        ],
      },
      enabledPlugins: { "formatter@market": true, "off@market": false },
    });
    writeFileSync(user, userText);
    writeFileSync(managed, JSON.stringify({ allowManagedHooksOnly: true, disableAllHooks: false }));
    const listed = ownHooks([
      { source: "user", path: user },
      { source: "managed", path: managed },
      { source: "missing", path: join(work, "no-such-file.json") },
    ]);
    const text = JSON.stringify(listed);
    expect(text).not.toContain("CANARY");
    expect(text).not.toContain("TOKEN");
    expect(listed).toEqual({
      kind: "own-hooks",
      sources: [
        {
          source: "user",
          present: true,
          readable: true,
          disable_all_hooks: false,
          allow_managed_hooks_only: false,
          events: {
            Stop: [{ matcher: "(all)", handlers: [{ type: "command", name: "bash notify.sh" }] }],
            PreToolUse: [
              { matcher: "Bash", handlers: [{ type: "command", name: "(a program at a path)" }] },
              { matcher: "(pattern)", handlers: [{ type: "mcp_tool", name: "audit/log" }] },
            ],
          },
          plugins_enabled: ["formatter@market"],
        },
        { source: "managed", present: true, readable: true, disable_all_hooks: false, allow_managed_hooks_only: true, events: {}, plugins_enabled: [] },
        { source: "missing", present: false },
      ],
    });
    expect(readFileSync(user, "utf8")).toBe(userText);
  });
});

describe("the report", () => {
  test("pairs the owner's marks with hooks less the reaction time, and judges each threshold", () => {
    const folder = join(work, "report");
    mkdirSync(folder);
    const write = (name: string, records: unknown[]): void =>
      writeFileSync(join(folder, name), records.map((record) => `${JSON.stringify(record)}\n`).join(""));
    const field = (name: string): { name: string; type: string; size: number } => ({ name, type: "string", size: 40 });
    const event = (run: string, label: string, t: number): unknown => ({
      kind: "hook",
      run,
      label,
      session: "s1",
      fields: [field("session_id"), field("cwd"), field("transcript_path")],
      t_recv: t,
      ms: { start_to_listener: 9, start_to_code: 2 },
      event_matches_label: true,
      matcher_matches_label: null,
      cwd_in_scratch: true,
      branch: { derived: true, matches_scratch: true, git_ms: 3 },
      transcript_exists: true,
    });
    write("runs.jsonl", [
      { run: "owner-permission-01", scenario: "permission", driver: "owner", listener: "on", exit: 143, seconds: 90, ended_by: "SIGTERM from the marker", claude_version: "9.9.9" },
    ]);
    write("events.jsonl", [
      event("owner-permission-01", "SessionStart", 1000),
      event("owner-permission-01", "PermissionRequest", 5000),
      event("owner-permission-01", "Notification:permission_prompt", 11000),
      event("owner-permission-01", "Stop", 20000),
    ]);
    write("marks.jsonl", [
      { kind: "mark", what: "calibration", run: null, t_mark: 1, reaction_ms: 200 },
      { kind: "mark", what: "calibration", run: null, t_mark: 2, reaction_ms: 300 },
      { kind: "mark", what: "calibration", run: null, t_mark: 3, reaction_ms: 250 },
      { kind: "mark", what: "permission-shown", run: "owner-permission-01", t_mark: 5100, reaction_ms: null },
      { kind: "mark", what: "turn-ended", run: "owner-permission-01", t_mark: 25000, reaction_ms: null },
      { kind: "mark", what: "undo", run: "owner-permission-01", t_mark: 25500, reaction_ms: null },
      { kind: "mark", what: "turn-ended", run: "owner-permission-01", t_mark: 20300, reaction_ms: null },
    ]);
    const { markdown, summary } = report(folder);
    // Pressed 100 ms after the hook arrived: -100 as pressed, +150 less the 250 ms reaction.
    expect(markdown).toContain("| permission-shown (PermissionRequest) | 1 | -100 | -100 | -100 | 150 | 150 | 150 |");
    // The undone mark at 25000 is left out; the one at 20300 is 300 ms after Stop arrived.
    expect(markdown).toContain("| turn-ended (Stop, StopFailure, Interrupt) | 1 | -300 | -300 | -300 | -50 | -50 | -50 |");
    expect(markdown).toContain("| PermissionRequest | Notification:permission_prompt | 1 | 6.0 | 6.0 | 6.0 |");
    expect(markdown).toContain("T8 Each of the owner's runs brings the hook of the state it shows");
    expect(markdown).toMatch(/T8 [^|]*\| \*\*met\*\*/);
    expect(markdown).toMatch(/T1 [^|]*\| \*\*not measured\*\*/);
    expect(markdown).toContain("1 were undone");
    expect(summary).toContain("1 runs (1 by the owner)");
  });
});

describe("the MCP server for the elicitation run", () => {
  test("asks one elicitation in form mode when its tool is called, and tells Claude only what the person did", async () => {
    const server = Bun.spawn([bun, join(here, "mcp-elicit.ts")], { stdin: "pipe", stdout: "pipe", stderr: "pipe" });
    const reader = server.stdout.getReader();
    let buffered = "";
    const next = async (): Promise<Record<string, unknown>> => {
      for (;;) {
        const end = buffered.indexOf("\n");
        if (end >= 0) {
          const line = buffered.slice(0, end);
          buffered = buffered.slice(end + 1);
          return JSON.parse(line) as Record<string, unknown>;
        }
        const { value, done } = await reader.read();
        if (done) throw new Error("the server closed its output");
        buffered += new TextDecoder().decode(value);
      }
    };
    const send = (message: unknown): void => {
      server.stdin.write(`${JSON.stringify({ jsonrpc: "2.0", ...(message as object) })}\n`);
    };
    send({ id: 1, method: "initialize", params: { protocolVersion: "2025-06-18", capabilities: { elicitation: { form: {}, url: {} } }, clientInfo: { name: "t", version: "0" } } });
    const init = await next();
    expect((init.result as Record<string, unknown>).protocolVersion).toBe("2025-06-18");
    send({ method: "notifications/initialized" });
    send({ id: 2, method: "tools/list" });
    const list = (await next()).result as { tools: { name: string }[] };
    expect(list.tools.map((tool) => tool.name)).toEqual(["ask_colour"]);
    send({ id: 3, method: "tools/call", params: { name: "ask_colour", arguments: {} } });
    const ask = await next();
    expect(ask.method).toBe("elicitation/create");
    const params = ask.params as { message: string; requestedSchema: { properties: Record<string, unknown> } };
    expect(Object.keys(params.requestedSchema.properties)).toEqual(["colour"]);
    send({ id: ask.id, result: { action: "accept", content: { colour: "blue" } } });
    const answer = await next();
    expect(answer.id).toBe(3);
    const text = JSON.stringify(answer.result);
    expect(text).toContain("accepted");
    expect(text).not.toContain("blue");
    await server.stdin.end();
    expect(await server.exited).toBe(0);
  });
});
