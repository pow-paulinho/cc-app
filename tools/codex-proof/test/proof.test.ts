// The proof's own tests, on Linux (CC-54): what can be checked without Codex.
//
// Payloads shaped like the source's go through the real notify program, compiled as run.sh
// compiles it and run as Codex runs it (the payload appended as the last argument, nothing
// on stdin), to the real listener. The records must hold each field's name, type and size,
// and never a value: every string a session could carry is planted as a CANARY, and with
// the thread id, the turn id and cwd it is searched for in everything the listener wrote
// or printed. The program must exit 0, print nothing and be gone within 2 seconds with no
// socket, a refused one, a listener that never reads, stdin left open and a long payload.
// The session runner, the snapshots of Codex's home, the words kept from herdr-core, hc's
// allowlist and the report are checked on their own.
//
//   bun test ./tools/codex-proof/test

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { report } from "../analyze.ts";
import { changes, classOf, displayName, ownNotify, snapshot } from "../codex-home.ts";
import { checkCall } from "../hc.ts";
import { wordsOf } from "../herdr.ts";
import { CASES, runCase } from "../selftest.ts";
import { DOCUMENTED_FIELDS } from "../shared.ts";

const here = join(import.meta.dir, "..");
const bun = process.execPath;
const work = mkdtempSync(join(tmpdir(), "cxp-"));
const privateFolder = join(work, "p");
const results = join(work, "results");
const scratch = join(work, "scratch");
const notify = join(privateFolder, "notify");
const socket = join(privateFolder, "l.sock");
const thread = "0199a-CANARY-thread-0000-000000000001";
const turnId = "turn-CANARY-0001";

const payloadOf = (overrides: Record<string, unknown> = {}): Record<string, unknown> => ({
  type: "agent-turn-complete",
  "thread-id": thread,
  "turn-id": turnId,
  cwd: scratch,
  client: "codex_exec",
  "input-messages": ["CANARY-INPUT one", "CANARY-INPUT two"],
  "last-assistant-message": "CANARY-REPLY with a few words",
  ...overrides,
});

let listener: ReturnType<typeof Bun.spawn> | null = null;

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

interface NotifyRun {
  exit: number | null;
  stdout: string;
  stderr: string;
  ms: number;
}

// As Codex runs it: the configured arguments, then the payload; stdin, stdout and stderr
// null in Codex, here stdin null and the rest read, to see that nothing is printed.
async function runNotify(payload: string, run = "test-run", extra: string[] = []): Promise<NotifyRun> {
  const began = performance.now();
  const child = Bun.spawn([notify, socket, run, ...extra, payload], { stdin: "ignore", stdout: "pipe", stderr: "pipe" });
  const [exit, stdout, stderr] = await Promise.all([child.exited, new Response(child.stdout).text(), new Response(child.stderr).text()]);
  return { exit, stdout, stderr, ms: performance.now() - began };
}

function startListener(): ReturnType<typeof Bun.spawn> {
  return Bun.spawn([bun, join(here, "listener.ts"), "--socket", socket, "--out", results, "--scratch", scratch], {
    stdout: "pipe",
    stderr: "pipe",
  });
}

beforeAll(async () => {
  mkdirSync(privateFolder, { mode: 0o700 });
  chmodSync(privateFolder, 0o700);
  mkdirSync(scratch);
  const build = Bun.spawnSync(
    [bun, "build", join(here, "notify.ts"), "--compile", "--no-compile-autoload-dotenv", "--no-compile-autoload-bunfig", "--outfile", notify],
    { stdout: "pipe", stderr: "pipe" },
  );
  if (build.exitCode !== 0) throw new Error(`could not build the notify program: ${build.stderr.toString()}`);
  listener = startListener();
  await until(() => existsSync(socket), "the listener's socket");
}, 60_000);

afterAll(() => {
  listener?.kill("SIGTERM");
  rmSync(work, { recursive: true, force: true });
});

describe("the notify program, through the real listener", () => {
  let first: NotifyRun;
  let second: NotifyRun;

  beforeAll(async () => {
    first = await runNotify(JSON.stringify(payloadOf()));
    second = await runNotify(JSON.stringify(payloadOf({ "turn-id": "turn-CANARY-0002", client: "codex-tui" })), "test-run-2");
    await until(() => lines(join(results, "events.jsonl")).length >= 2, "two records");
  }, 30_000);

  test("exits 0, prints nothing and is gone well within 2 seconds", () => {
    for (const run of [first, second]) {
      expect(run.exit).toBe(0);
      expect(run.stdout).toBe("");
      expect(run.stderr).toBe("");
      expect(run.ms).toBeLessThan(2000);
    }
  });

  test("the listener records each field's name, type and size, and the documented words", () => {
    const [record, next] = lines(join(results, "events.jsonl"));
    const input = payloadOf();
    expect(record?.fields).toEqual(
      Object.entries(input).map(([name, value]) => ({
        name,
        type: Array.isArray(value) ? "array" : typeof value,
        size: new TextEncoder().encode(JSON.stringify(value)).length,
      })),
    );
    expect(record?.kind).toBe("notify");
    expect(record?.run).toBe("test-run");
    expect(record?.type).toBe("agent-turn-complete");
    expect(record?.client).toBe("codex_exec");
    expect(next?.client).toBe("codex-tui");
    expect(record?.parsed).toBe(true);
    expect(record?.extra_args).toBe(0);
    expect(record?.bytes).toBe(new TextEncoder().encode(JSON.stringify(input)).length);
    expect(record?.cwd_in_scratch).toBe(true);
  });

  test("gives the thread one session ordinal and each turn its own", () => {
    const [record, next] = lines(join(results, "events.jsonl"));
    expect(record?.session).toBe("s1");
    expect(next?.session).toBe("s1");
    expect(record?.turn).toBe("t1");
    expect(next?.turn).toBe("t2");
  });

  test("times the program from its process starting to the listener", () => {
    for (const record of lines(join(results, "events.jsonl"))) {
      const ms = record.ms as Record<string, number | null>;
      for (const key of ["start_to_listener", "start_to_code", "code_to_parsed", "parsed_to_sent", "sent_to_listener"]) {
        expect(typeof ms[key]).toBe("number");
        expect(ms[key] as number).toBeGreaterThanOrEqual(0);
      }
      expect(ms.start_to_listener as number).toBeLessThan(2000);
    }
  });

  test("the documented fields are the ones the source serializes", () => {
    expect(DOCUMENTED_FIELDS.map((field) => field.name)).toEqual(Object.keys(payloadOf()));
  });

  test("never records or prints a value: no canary, thread id, turn id or cwd", async () => {
    listener?.kill("SIGTERM");
    await listener?.exited;
    const printed =
      (await new Response(listener?.stdout as ReadableStream).text()) + (await new Response(listener?.stderr as ReadableStream).text());
    const written = readdirSync(results).map((name) => readFileSync(join(results, name), "utf8")).join("\n");
    for (const text of [printed, written]) {
      expect(text).not.toContain("CANARY");
      expect(text).not.toContain(thread);
      expect(text).not.toContain(scratch);
    }
    listener = startListener();
    await until(() => existsSync(socket), "the listener's socket again");
  }, 20_000);
});

describe("the notify program when things go wrong", () => {
  test("keeps its promises with no socket, a refused one, a silent listener, stdin left open and a long payload", async () => {
    for (const which of CASES) {
      for (const one of await runCase(notify, privateFolder, which, 3)) {
        expect(one.exit).toBe(0);
        expect(one.stdout_bytes).toBe(0);
        expect(one.stderr_bytes).toBe(0);
        expect(one.wall_ms).toBeLessThan(2000);
      }
    }
  }, 30_000);

  test("a payload that is not JSON, or not an object, is recorded as unparsed, with no fields", async () => {
    const before = lines(join(results, "events.jsonl")).length;
    expect((await runNotify("not json CANARY", "bad-input")).exit).toBe(0);
    expect((await runNotify('["CANARY"]', "bad-input")).exit).toBe(0);
    await until(() => lines(join(results, "events.jsonl")).length >= before + 2, "two records");
    for (const record of lines(join(results, "events.jsonl")).filter((one) => one.run === "bad-input")) {
      expect(record.parsed).toBe(false);
      expect(record.fields).toEqual([]);
      expect(record.session).toBeNull();
      expect(record.type).toBeNull();
    }
  });

  test("a type or client the source does not name is kept as (other), an odd key as (unnamed)", async () => {
    const payload = JSON.stringify({ ...payloadOf({ type: "CANARY-type", client: "CANARY-client" }), "CANARY key with spaces": 1 });
    await runNotify(payload, "odd-words", ["CANARY-extra"]);
    await until(() => lines(join(results, "events.jsonl")).some((one) => one.run === "odd-words"), "the record");
    const record = lines(join(results, "events.jsonl")).find((one) => one.run === "odd-words");
    expect(record?.type).toBe("(other)");
    expect(record?.client).toBe("(other)");
    expect(record?.extra_args).toBe(1);
    expect((record?.fields as { name: string }[]).map((field) => field.name).at(-1)).toBe("(unnamed)");
    expect(readFileSync(join(results, "events.jsonl"), "utf8")).not.toContain("CANARY");
  });

  test("with too few arguments it exits 0 and prints nothing", async () => {
    const child = Bun.spawn([notify, socket], { stdin: "ignore", stdout: "pipe", stderr: "pipe" });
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
    const result = Bun.spawnSync([bun, join(here, "listener.ts"), "--socket", join(open, "l.sock"), "--out", join(work, "r2"), "--scratch", scratch], {
      stdout: "pipe",
      stderr: "pipe",
      timeout: 10_000,
    });
    expect(result.exitCode).toBe(65);
    expect(existsSync(join(open, "l.sock"))).toBe(false);
  });
});

describe("the session runner", () => {
  test("keeps the event types and item types exec prints, sends the thread to the listener, and passes the exit on", async () => {
    const fake = join(work, "fake-exec.sh");
    writeFileSync(
      fake,
      [
        "#!/bin/sh",
        `echo '{"type":"thread.started","thread_id":"${thread}-session"}'`,
        `echo '{"type":"turn.started"}'`,
        `echo '{"type":"item.completed","item":{"id":"i","type":"agent_message","text":"CANARY-REPLY"}}'`,
        `echo '{"type":"item.completed","item":{"id":"j","type":"CANARY-item"}}'`,
        "echo 'CANARY not json'",
        `echo '{"type":"turn.completed","usage":{"input_tokens":7}}'`,
        "echo CANARY-STDERR >&2",
        "exit 3",
        "",
      ].join("\n"),
      { mode: 0o755 },
    );
    const run = Bun.spawnSync(
      [bun, join(here, "session.ts"), "--run", "exec-07", "--out", results, "--socket", socket, "--pidfile", join(privateFolder, "s.pid"), "--stderr", join(privateFolder, "s.err"), "--", fake],
      { stdout: "pipe", stderr: "pipe", timeout: 20_000 },
    );
    expect(run.exitCode).toBe(3);
    expect(readFileSync(join(privateFolder, "s.err"), "utf8")).toContain("CANARY-STDERR");
    const events = lines(join(results, "exec-events.jsonl")).filter((one) => one.run === "exec-07");
    expect(events.filter((one) => one.kind === "exec-event").map((one) => [one.type, one.item])).toEqual([
      ["thread.started", null],
      ["turn.started", null],
      ["item.completed", "agent_message"],
      ["item.completed", "(other)"],
      ["turn.completed", null],
    ]);
    expect(events.find((one) => one.kind === "exec-summary")).toMatchObject({ lines: 6, unparsed: 1 });
    expect(readFileSync(join(results, "exec-events.jsonl"), "utf8")).not.toContain("CANARY");
    await until(() => lines(join(results, "events.jsonl")).some((one) => one.kind === "thread" && one.run === "exec-07"), "the thread");
    const threadRecord = lines(join(results, "events.jsonl")).find((one) => one.kind === "thread" && one.run === "exec-07");
    expect(threadRecord?.session).toMatch(/^s\d+$/);
  }, 30_000);
});

describe("Codex's home", () => {
  test("names below the top show only the top folder and the extension; ids are masked", () => {
    expect(displayName("config.toml")).toBe("config.toml");
    expect(displayName("sessions/2026/12/27/rollout-2026-12-27T10-00-00-0199a1b2-c3d4-4e5f-8a9b-0c1d2e3f4a5b.jsonl")).toBe("sessions/…/*.jsonl");
    expect(displayName("worktrees/acme-secret-project/notes")).toBe("worktrees/…/*");
    expect(displayName("0199a1b2-c3d4-4e5f-8a9b-0c1d2e3f4a5b.json")).toBe("<id>.json");
    expect(displayName("a name; with odd characters?")).toBe("(unnamed)");
  });

  test("what the person sets is told from what Codex keeps", () => {
    for (const name of ["config.toml", "managed_config.toml", "requirements.toml", "AGENTS.md", "AGENTS.override.md", "hooks.json", "rules/default.rules", "prompts/x.md", "skills/mine/SKILL.md", "agents/reviewer.toml"]) {
      expect(classOf(name)).toBe("settings");
    }
    for (const name of ["auth.json", "history.jsonl", "log/codex-tui.log", "sessions/2026/x.jsonl", "state_5.sqlite", "skills/.system/a/SKILL.md", "models_cache.json"]) {
      expect(classOf(name)).toBe("records");
    }
  });

  test("a snapshot hashes every file and link, and the changes between two are found by path", async () => {
    const home = join(work, "codex-home");
    mkdirSync(join(home, "sessions", "2026"), { recursive: true });
    writeFileSync(join(home, "config.toml"), 'model = "CANARY"\n');
    writeFileSync(join(home, "sessions", "2026", "rollout-CANARY.jsonl"), "CANARY\n");
    symlinkSync("/home/someone/CANARY-target", join(home, "link"));
    const before = await snapshot(home, "before");
    expect(before.files.map((file) => [file.name, file.class, file.type])).toEqual([
      ["config.toml", "settings", "file"],
      ["link", "records", "link"],
      ["sessions/…/*.jsonl", "records", "file"],
    ]);
    writeFileSync(join(home, "sessions", "2026", "rollout-CANARY.jsonl"), "CANARY again\n");
    writeFileSync(join(home, "history.jsonl"), "CANARY\n");
    rmSync(join(home, "link"));
    const after = await snapshot(home, "after");
    const found = changes(before, after);
    expect(found.unchanged).toBe(1);
    expect(found.changes.map((change) => [change.name, change.change]).sort()).toEqual([
      ["history.jsonl", "added"],
      ["link", "removed"],
      ["sessions/…/*.jsonl", "changed"],
    ]);
    expect(JSON.stringify([before, after])).not.toContain("CANARY");
    expect((await snapshot(join(work, "no-such-home"), "before")).home).toBe("absent");
  });

  test("the person's notify is named by its program's file name only", () => {
    const home = join(work, "own");
    mkdirSync(home);
    expect(ownNotify(home)).toEqual({ kind: "own-notify", config: "absent" });
    writeFileSync(join(home, "config.toml"), 'notify = ["/Users/someone/bin/notify.sh", "--token", "CANARY"]\n');
    expect(ownNotify(home)).toEqual({ kind: "own-notify", config: "present", notify: "set", program: "notify.sh", arguments: 2 });
    writeFileSync(join(home, "config.toml"), 'model = "x"\n');
    expect(ownNotify(home)).toEqual({ kind: "own-notify", config: "present", notify: "not set" });
  });
});

describe("herdr-core", () => {
  test("of an hc get answer, only the documented words, times and counts are kept", () => {
    const seen = wordsOf({
      state: "live",
      argv: ["/usr/bin/env", "HOME=/home/someone", "codex", "CANARY prompt"],
      cwd: "/home/someone/CANARY",
      screen: "CANARY screen",
      title: "CANARY title",
      status: { state: "blocked", kind: "permission", app: "codex", title: "CANARY", msg: "CANARY message" },
      status_ms: 1798000000000,
      records: { "startup/trust": { state: "blocked", kind: "question" }, "CANARY/id": { state: "CANARY" } },
      turn: 2,
      reported: true,
      exit_code: null,
      signal: null,
    });
    expect(seen).toEqual({
      live: true,
      status: "blocked",
      status_kind: "permission",
      app: "codex",
      status_ms: 1798000000000,
      turn: 2,
      reported: true,
      records: [
        { id: "startup/trust", status: "blocked", kind: "question" },
        { id: "(other)", status: "(other)", kind: null },
      ],
      exit_code: null,
      signal: null,
      title_bytes: 6,
      msg_bytes: 14,
    });
  });

  test("hc runs only what starts, reads and stops, and a program only by absolute path", () => {
    for (const args of [["get", "x", "--json"], ["kill", "x"], ["rm", "x"], ["ls", "--all", "--json"], ["server", "start", "--json"], ["run", "--json", "--bg", "--no-parent", "--name", "x", "--cwd", "/tmp", "--", "/usr/bin/env", "codex"]]) {
      expect(() => checkCall(args)).not.toThrow();
    }
    for (const args of [["send", "x", "hello"], ["keys", "x", "y"], ["attach", "x"], ["exec", "x"], ["run", "--", "codex"], ["run", "--keep", "--", "/bin/sh"], ["get"]]) {
      expect(() => checkCall(args)).toThrow();
    }
  });
});

describe("the report", () => {
  function results(name: string, options: { settingChanged?: boolean } = {}): string {
    const dir = join(work, name);
    mkdirSync(dir);
    const runs: string[] = [];
    const events: string[] = [];
    const exec: string[] = [];
    for (let i = 1; i <= 10; i++) {
      const run = `exec-${String(i).padStart(2, "0")}`;
      runs.push(JSON.stringify({ run, scenario: "exec", host: "exec", listener: "on", notify: true, exit: 0, seconds: 9, ended_by: "itself", codex_version: "0.180.0", stderr_bytes: 0 }));
      events.push(JSON.stringify({ kind: "thread", run, session: `s${i}`, t_recv: 1000 * i }));
      events.push(
        JSON.stringify({
          kind: "notify",
          run,
          session: `s${i}`,
          turn: `t${i}`,
          type: "agent-turn-complete",
          client: "codex_exec",
          parsed: true,
          fields: DOCUMENTED_FIELDS.map((field) => ({ name: field.name, type: field.types[0], size: 10 })),
          t_start: 1000 * i + 500,
          t_recv: 1000 * i + 520,
          ms: { start_to_listener: 20, start_to_code: 5 },
          cwd_in_scratch: true,
        }),
      );
      exec.push(JSON.stringify({ kind: "exec-event", run, n: 1, type: "turn.completed", item: null, t: 1000 * i + 510 }));
    }
    const file = (hash: string): object => ({ name: "config.toml", path_sha256: "p1", sha256: hash, class: "settings", type: "file" });
    const snapshots = [
      { kind: "snapshot", label: "before", t: 1, home: "present", files: [file("a")] },
      { kind: "snapshot", label: "after", t: 2, home: "present", files: [file(options.settingChanged ? "b" : "a")] },
    ];
    writeFileSync(join(dir, "runs.jsonl"), `${runs.join("\n")}\n`);
    writeFileSync(join(dir, "events.jsonl"), `${events.join("\n")}\n`);
    writeFileSync(join(dir, "exec-events.jsonl"), `${exec.join("\n")}\n`);
    writeFileSync(join(dir, "codex-home.jsonl"), `${snapshots.map((one) => JSON.stringify(one)).join("\n")}\n`);
    writeFileSync(join(dir, "meta.json"), JSON.stringify({ commit: "abc1234", codex_version: "0.180.0" }));
    return dir;
  }

  const verdict = (markdown: string, threshold: string): string | undefined =>
    markdown.split("\n").find((line) => line.startsWith(`| ${threshold} `))?.match(/\*\*(.+?)\*\*/)?.[1];

  test("ten exec runs, each with its notify, meet T1 to T5 and T7; what was not run is not measured", () => {
    const { markdown, summary } = report(results("r-good"));
    for (const threshold of ["T1", "T2", "T3", "T4", "T5", "T7"]) expect(verdict(markdown, threshold)).toBe("met");
    for (const threshold of ["T6", "T8", "T9", "T10", "T11"]) expect(verdict(markdown, threshold)).toBe("not measured");
    expect(summary).toBe("codex-proof: abc1234 Codex 0.180.0, 10 runs (0 under herdr-core), thresholds met 6, not met 0, not measured 5");
    expect(markdown).toContain("| exec printed turn.completed | the listener | 10 | 10 / 10 / 10 |");
  });

  test("a settings file that changed fails T7, and is named", () => {
    const { markdown } = report(results("r-setting", { settingChanged: true }));
    expect(verdict(markdown, "T7")).toBe("not met");
    expect(markdown).toContain("changed: config.toml changed");
  });
});
