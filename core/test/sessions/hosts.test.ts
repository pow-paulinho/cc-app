// Sessions on an SSH machine (CC-64), without ssh: the host names the core hands ssh, ssh's
// arguments and environment, the program's text, how the core reads the program's answer and
// ssh's failures, how it binds a host's sessions, and when it reads which host. Nothing here
// runs ssh, which would read the person's ~/.ssh: hosts-program.test.ts runs the program
// itself, and hosts-ssh.test.ts runs ssh against a scratch sshd.
import { describe, expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { HOST_STATUSES, MESSAGE_TYPES, params as PARAMS } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import type { Runtime } from "../../src/runtime/index.ts";
import {
  ANSWER_MAX,
  bindHostSessions,
  type HostAnswer,
  HostSessions,
  isHostName,
  outcomeOf,
  READ_EVERY_MS,
  readAnswer,
  REMOTE_COMMAND,
  REMOTE_PROGRAM,
  sshArgv,
  sshEnv,
  sshFailure,
} from "../../src/sessions/hosts.ts";
import { Programs, type Ran, type RunOptions } from "../../src/sessions/programs.ts";

const hex = (text: string | Uint8Array) => Buffer.from(text).toString("hex");

/** One session's line, as the program prints it. */
function sessionLine(s: { pid: number; etime?: string; engine?: string; cwd: string; top?: string; branch?: string; board?: string | Uint8Array }) {
  const field = (value: string | Uint8Array | undefined) => (value === undefined ? "-" : hex(value));
  return `S ${s.pid} ${s.etime ?? "05:00"} ${s.engine ?? "claude"} ${hex(s.cwd)} ${field(s.top)} ${field(s.branch)} ${field(s.board)}`;
}

/** An answer as the program prints it, around these lines. */
const answer = (lines: string[], system = "Linux") => [`CC-SESSIONS 1 ${system}`, ...lines, "END", ""].join("\n");

const ran = (more: Partial<Ran>): Ran => ({ status: 0, stdout: "", stderr: "", timedOut: false, tooLong: false, ...more });
const BOARD = JSON.stringify({ tenant: "pow", repo: "cc-app", base: "https://dash.commitcycle.com" });
const OTHER_BOARD = JSON.stringify({ tenant: "pow", repo: "website" });

describe("the host names the core hands ssh", () => {
  const taken = ["build-box", "someone@mini.local", "a", "10.0.0.7", "host_1", "_admin@box", "x.y-z_w", "Box.Example.COM", "a".repeat(255)];
  const refused = [
    "",
    "-oProxyCommand=sh",
    "-p22",
    "someone@-x",
    "@host",
    "user@",
    "a b",
    "host;id",
    "host:22",
    "[::1]",
    "::1",
    "~/x",
    "/etc/passwd",
    "a/b",
    "$(id)",
    "`id`",
    "a\nb",
    "host\0",
    "é.local",
    "a@b@c",
    ".hidden",
    "user@.host",
    "ssh://host",
    "a".repeat(256),
    "'x'",
    "host\t",
    "%h",
  ];

  test.each(taken)("takes %p", (host) => {
    expect(isHostName(host)).toBe(true);
    expect(problems(PARAMS["hosts.view"], { hosts: [host] })).toEqual([]);
  });

  test.each(refused)("refuses %p, before ssh and in the protocol alike", (host) => {
    expect(isHostName(host)).toBe(false);
    expect(() => sshArgv(host)).toThrow("is not a host name the core reads");
    expect(problems(PARAMS["hosts.view"], { hosts: [host] })).not.toEqual([]);
  });

  test("a request names ten hosts at most", () => {
    const hosts = Array.from({ length: 11 }, (_, at) => `box-${at}`);
    expect(problems(PARAMS["hosts.view"], { hosts: hosts.slice(0, 10) })).toEqual([]);
    expect(problems(PARAMS["hosts.view"], { hosts })).toEqual(["$.hosts has more than 10 items"]);
  });
});

describe("ssh's arguments and environment", () => {
  test("are the fixed options, --, the host and the one command: nothing else, in this order", () => {
    expect(sshArgv("someone@build-box")).toEqual([
      "/usr/bin/ssh",
      "-o",
      "BatchMode=yes",
      "-o",
      "StrictHostKeyChecking=yes",
      "-o",
      "UpdateHostKeys=no",
      "-o",
      "ControlMaster=no",
      "-o",
      "ControlPath=none",
      "-o",
      "ConnectTimeout=5",
      "-o",
      "ClearAllForwardings=yes",
      "-o",
      "PermitLocalCommand=no",
      "-o",
      "ForwardAgent=no",
      "-o",
      "ForwardX11=no",
      "-o",
      "RemoteCommand=none",
      "-T",
      "--",
      "someone@build-box",
      REMOTE_COMMAND,
    ]);
  });

  test("the environment is built whole: the system's PATH, and HOME and the agent's socket as the app hands them", () => {
    expect(sshEnv({ HOME: "/Users/someone", SSH_AUTH_SOCK: "/private/tmp/com.apple.launchd.x1/Listeners" })).toEqual({
      PATH: "/usr/bin:/bin:/usr/sbin:/sbin",
      HOME: "/Users/someone",
      SSH_AUTH_SOCK: "/private/tmp/com.apple.launchd.x1/Listeners",
    });
    // A socket's path may hold spaces, as 1Password's does.
    expect(sshEnv({ SSH_AUTH_SOCK: "/Users/someone/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock" })).toEqual({
      PATH: "/usr/bin:/bin:/usr/sbin:/sbin",
      SSH_AUTH_SOCK: "/Users/someone/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock",
    });
    expect(sshEnv({})).toEqual({ PATH: "/usr/bin:/bin:/usr/sbin:/sbin" });
  });

  test("leaves out a HOME or a socket that is not an absolute path on one line, and anything else it is handed", () => {
    expect(sshEnv({ HOME: "Users/someone", SSH_AUTH_SOCK: "/tmp/agent\nLD_PRELOAD=/x" })).toEqual({ PATH: "/usr/bin:/bin:/usr/sbin:/sbin" });
    const handed = { HOME: "/Users/someone", LD_PRELOAD: "/tmp/x.dylib", SSH_ASKPASS: "/tmp/ask", DISPLAY: ":0" };
    expect(sshEnv(handed)).toEqual({ PATH: "/usr/bin:/bin:/usr/sbin:/sbin", HOME: "/Users/someone" });
  });
});

describe("the program the host runs", () => {
  test("is one fixed line that any login shell reads the same: no quote, backslash, exclamation mark or line break inside", () => {
    expect(REMOTE_COMMAND).toBe(`exec /bin/sh -c '${REMOTE_PROGRAM}'`);
    for (const character of ["'", "\\", "!", "\n", "\r", "\t", "`", "\0"]) expect(REMOTE_PROGRAM).not.toContain(character);
    expect(REMOTE_PROGRAM.length).toBeLessThan(4096);
  });

  test("writes nothing: its only redirections throw away or read", () => {
    const writes = REMOTE_PROGRAM.replace(/2?>\/dev\/null|2>&1/g, "");
    expect(writes).not.toContain(">");
    for (const word of [" tee ", "touch ", "mkdir ", " rm ", " mv ", " cp ", "chmod ", "eval ", "source ", " . /", "curl", "wget", " sudo "]) {
      expect(REMOTE_PROGRAM).not.toContain(word);
    }
    // Its one exec is ssh's command's own; the program itself replaces nothing with a program.
    expect(REMOTE_COMMAND.match(/exec /g)).toHaveLength(1);
  });

  test("runs git with none of the person's settings, no fsmonitor and no hooks, and reads 16 KiB and a byte of board.json", () => {
    expect(REMOTE_PROGRAM).toContain("GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_OPTIONAL_LOCKS=0 GIT_TERMINAL_PROMPT=0");
    expect(REMOTE_PROGRAM).toContain('-c core.fsmonitor=false -c core.hooksPath=/dev/null -C "$c"');
    expect(REMOTE_PROGRAM).toContain("rev-parse --show-toplevel");
    expect(REMOTE_PROGRAM).toContain("symbolic-ref --short -q HEAD");
    expect(REMOTE_PROGRAM).toContain('test -h "$t/.zones" || test -h "$t/.zones/board.json" ||');
    expect(REMOTE_PROGRAM).toContain("od -An -v -tx1 -N 16385");
  });
});

describe("the program's answer, read strictly", () => {
  test("gives every process's parent and each session's folder, checkout, branch and board.json", () => {
    const read = readAnswer(
      answer([
        "T 1 0",
        "T 812 1",
        sessionLine({ pid: 812, etime: "1-02:03:04", cwd: "/home/someone/code/cc-app", top: "/home/someone/code/cc-app", branch: "main", board: BOARD }),
        "T 900 812",
        sessionLine({ pid: 900, etime: "03:04", engine: "codex", cwd: "/home/someone/notes" }),
      ]),
    );
    expect(read.ok).toBe(true);
    const got = (read as { answer: HostAnswer }).answer;
    expect(got.system).toBe("Linux");
    expect([...got.parents]).toEqual([
      [1, 0],
      [812, 1],
      [900, 812],
    ]);
    expect(got.processes).toEqual([
      {
        pid: 812,
        elapsed: 86_400 + 2 * 3600 + 3 * 60 + 4,
        engine: "claude",
        cwd: "/home/someone/code/cc-app",
        top: "/home/someone/code/cc-app",
        branch: "main",
        board: new Uint8Array(Buffer.from(BOARD)),
      },
      { pid: 900, elapsed: 184, engine: "codex", cwd: "/home/someone/notes" },
    ]);
  });

  test("a folder's name with a line break, a quote or a space comes through whole, since it travels as hex", () => {
    const cwd = "/home/someone/odd\nname 'with' \"quotes\"";
    const read = readAnswer(answer(["T 5 1", sessionLine({ pid: 5, cwd })]));
    expect((read as { answer: HostAnswer }).answer.processes[0]?.cwd).toBe(cwd);
  });

  const refusals: Array<[string, string, string]> = [
    ["nothing", "", "It answered nothing: its login shell may not run commands."],
    ["an answer cut in a line", "CC-SESSIONS 1 Linux\nT 1 0\nEN", "Its answer was cut short, in the middle of a line."],
    ["a login shell's greeting first", "Welcome to build-box!\nCC-SESSIONS 1 Linux\nT 1 0\nEND\n", "Its answer did not start as CC's program starts: its first line was “Welcome to build-box!”."],
    ["another version of the program", "CC-SESSIONS 2 Linux\nT 1 0\nEND\n", "Its answer did not start as CC's program starts: its first line was “CC-SESSIONS 2 Linux”."],
    ["no end", "CC-SESSIONS 1 Linux\nT 1 0\n", "Its answer was cut short: it did not end as CC's program ends."],
    ["a line after the end", "CC-SESSIONS 1 Linux\nT 1 0\nEND\nlogout\n", "Its answer was cut short: it did not end as CC's program ends."],
    ["a line the program never prints", "CC-SESSIONS 1 Linux\nT 1 0\nhello there\nEND\n", "Line 3 of its answer is not one CC's program prints: “hello there”."],
    ["an end in the middle", "CC-SESSIONS 1 Linux\nEND\nT 1 0\nEND\n", "Line 2 of its answer is not one CC's program prints: “END”."],
    ["capital hex", `CC-SESSIONS 1 Linux\nT 1 0\nS 5 00:01 claude ${hex("/x").toUpperCase()} - - -\nEND\n`, "Line 3 of its answer is not one CC's program prints: “S 5 00:01 claude 2F78 - - -”."],
    ["hex of an odd length", "CC-SESSIONS 1 Linux\nT 1 0\nS 5 00:01 claude 2f7 - - -\nEND\n", "Line 3 of its answer is not one CC's program prints: “S 5 00:01 claude 2f7 - - -”."],
    ["another engine", `CC-SESSIONS 1 Linux\nT 1 0\nS 5 00:01 aider ${hex("/x")} - - -\nEND\n`, "Line 3 of its answer is not one CC's program prints: “S 5 00:01 aider 2f78 - - -”."],
    ["a control character, shown on one line", "CC-SESSIONS 1 Linux\nT 1 0\nbell\u0007\r\nEND\n", "Line 3 of its answer is not one CC's program prints: “bell”."],
  ];

  test.each(refusals)("refuses %s, in words", (_, stdout, message) => {
    expect(readAnswer(stdout)).toEqual({ ok: false, status: "unreadable", message });
  });

  test("quotes 80 characters at most of a line it refuses", () => {
    const read = readAnswer(`${"x".repeat(500)}\n`);
    expect((read as { message: string }).message).toBe(`Its answer did not start as CC's program starts: its first line was “${"x".repeat(80)}”.`);
  });

  test("a host that is neither Linux nor macOS, and a ps that listed nothing, fail in words", () => {
    expect(readAnswer("CC-SESSIONS 1 other\nEND\n")).toEqual({
      ok: false,
      status: "failed",
      message: "It is neither Linux nor macOS, the systems CC reads sessions on.",
    });
    expect(readAnswer("CC-SESSIONS 1 other\nT 1 0\nEND\n")).toMatchObject({ status: "unreadable" });
    expect(readAnswer(answer([]))).toEqual({ ok: false, status: "failed", message: "Its ps listed no processes." });
  });

  test("leaves out a session whose folder is not absolute or too long, or whose process cannot be one", () => {
    const read = readAnswer(
      answer([
        "T 1 0",
        sessionLine({ pid: 5, cwd: "relative/folder" }),
        sessionLine({ pid: 6, cwd: `/${"x".repeat(1024)}` }),
        sessionLine({ pid: 1, cwd: "/init" }),
        sessionLine({ pid: 7, cwd: "/kept", top: "not/absolute", branch: "task/CC-1-x", board: BOARD }),
      ]),
    );
    // The last keeps its folder, and no checkout: a top folder that is not absolute is none.
    expect((read as { answer: HostAnswer }).answer.processes).toEqual([{ pid: 7, elapsed: 300, engine: "claude", cwd: "/kept" }]);
  });
});

describe("why ssh ended with 255, from what OpenSSH 9.6 said", () => {
  const said: Array<[string, string, string, string]> = [
    [
      "a host key it does not know",
      "No ED25519 host key is known for [127.0.0.1]:42722 and you have requested strict checking.\r\nHost key verification failed.\r\n",
      "host_key_unknown",
      "No ED25519 host key is known for [127.0.0.1]:42722 and you have requested strict checking.",
    ],
    [
      "a host key other than the one kept",
      [
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@",
        "@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @",
        "@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@",
        "IT IS POSSIBLE THAT SOMEONE IS DOING SOMETHING NASTY!",
        "Someone could be eavesdropping on you right now (man-in-the-middle attack)!",
        "It is also possible that a host key has just been changed.",
        "The fingerprint for the ED25519 key sent by the remote host is",
        "SHA256:OSHWDI11NSv+WQgJDdrnkqOJyn2ZzTX0dIb4ihpdG40.",
        "Please contact your system administrator.",
        "Add correct host key in /Users/someone/.ssh/known_hosts to get rid of this message.",
        "Offending ED25519 key in /Users/someone/.ssh/known_hosts:1",
        "Host key for [127.0.0.1]:42722 has changed and you have requested strict checking.",
        "Host key verification failed.",
        "",
      ].join("\r\n"),
      "host_key_changed",
      "Host key for [127.0.0.1]:42722 has changed and you have requested strict checking.",
    ],
    ["a refused key", "root@127.0.0.1: Permission denied (publickey).\r\n", "key_refused", "root@127.0.0.1: Permission denied (publickey)."],
    [
      "a name it cannot resolve",
      "ssh: Could not resolve hostname no-such-host.invalid: Name or service not known\r\n",
      "unreachable",
      "ssh: Could not resolve hostname no-such-host.invalid: Name or service not known",
    ],
    ["a refused connection", "ssh: connect to host 127.0.0.1 port 1: Connection refused\r\n", "unreachable", "ssh: connect to host 127.0.0.1 port 1: Connection refused"],
    ["a Mac's time out", "ssh: connect to host mini.local port 22: Operation timed out\r\n", "unreachable", "ssh: connect to host mini.local port 22: Operation timed out"],
    ["a host that never greets", "Connection timed out during banner exchange\r\nConnection to 127.0.0.1 port 42723 timed out\r\n", "unreachable", "Connection timed out during banner exchange"],
    ["anything else", "Bad owner or permissions on /Users/someone/.ssh/config\r\n", "failed", "Bad owner or permissions on /Users/someone/.ssh/config"],
    ["nothing at all", "", "failed", "ssh ended with 255 and said nothing."],
  ];

  test.each(said)("%s", (_, stderr, status, message) => {
    expect(sshFailure(stderr)).toEqual({ status: status as never, message });
  });

  test("cuts ssh's line short at 200", () => {
    expect(sshFailure(`ssh: connect to host ${"x".repeat(400)} port 22: Connection refused`).message).toHaveLength(200);
  });
});

describe("how one run of ssh went", () => {
  test("in words, for each way it can end", () => {
    expect(outcomeOf(ran({ status: null, timedOut: true }))).toEqual({ ok: false, status: "too_slow", message: "It did not answer within 15 s." });
    expect(outcomeOf(ran({ status: null, tooLong: true }))).toEqual({
      ok: false,
      status: "unreadable",
      message: `Its answer was longer than the ${ANSWER_MAX / 1024 / 1024} MiB CC reads.`,
    });
    expect(outcomeOf(ran({ status: null, stderr: "ENOENT: no such file or directory, posix_spawn '/usr/bin/ssh'" }))).toEqual({
      ok: false,
      status: "failed",
      message: "/usr/bin/ssh could not run: ENOENT: no such file or directory, posix_spawn '/usr/bin/ssh'",
    });
    expect(outcomeOf(ran({ status: 255, stderr: "x@y: Permission denied (publickey).\n" }))).toEqual({
      ok: false,
      status: "key_refused",
      message: "x@y: Permission denied (publickey).",
    });
    expect(outcomeOf(ran({ status: 1, stderr: "\nThis account is currently not available.\n" }))).toEqual({
      ok: false,
      status: "failed",
      message: "It ended with status 1: This account is currently not available.",
    });
    expect(outcomeOf(ran({ status: 127, stdout: "CC-SESSIONS 1 Linux\n" }))).toEqual({ ok: false, status: "failed", message: "It ended with status 127." });
    expect(outcomeOf(ran({ status: 0, stdout: answer(["T 1 0"]) }))).toMatchObject({ ok: true });
  });
});

describe("a host's sessions, bound as this Mac's are", () => {
  const now = Date.parse("2026-12-27T10:20:00.000Z");
  const host: HostAnswer = {
    system: "Linux",
    parents: new Map([
      [100, 50],
      [555, 100],
      [101, 555],
      [104, 101],
      [102, 51],
      [103, 1],
      [105, 1],
      [106, 1],
      [107, 1],
    ]),
    processes: [
      { pid: 100, elapsed: 600, engine: "claude", cwd: "/home/someone/code/cc-app", top: "/home/someone/code/cc-app", branch: "main", board: Buffer.from(BOARD) },
      {
        pid: 101,
        elapsed: 300,
        engine: "claude",
        cwd: "/home/someone/code/cc-app-wt/cc-64/core",
        top: "/home/someone/code/cc-app-wt/cc-64",
        branch: "task/CC-64-sessions-on-an-ssh-machine",
        board: Buffer.from(BOARD),
      },
      { pid: 104, elapsed: 60, engine: "claude", cwd: "/home/someone/code/cc-app-wt/cc-64", top: "/home/someone/code/cc-app-wt/cc-64", branch: "task/CC-64-sessions-on-an-ssh-machine", board: Buffer.from(BOARD) },
      { pid: 102, elapsed: 900, engine: "codex", cwd: "/home/someone/code/website", top: "/home/someone/code/website", branch: "task/WEB-12-the-pricing-page", board: Buffer.from(OTHER_BOARD) },
      { pid: 103, elapsed: 1200, engine: "claude", cwd: "/home/someone/notes" },
      { pid: 105, elapsed: 1500, engine: "claude", cwd: "/srv/a", top: "/srv/a", branch: "task/CC-9-x", board: Buffer.from("not json") },
      { pid: 106, elapsed: 1800, engine: "claude", cwd: "/srv/b", top: "/srv/b", branch: "task/CC-9-x", board: Buffer.from(`${BOARD}${" ".repeat(17 * 1024)}`) },
      { pid: 107, elapsed: 2100, engine: "claude", cwd: "/srv/c", top: "/srv/c", branch: "task/CC-9-x" },
    ],
  };

  test("a task's session, the Lead that started it, another board's session, and folders with no board", () => {
    const { rows, left_out } = bindHostSessions(host, now, new Map());
    expect(left_out).toBe(0);
    expect(rows).toEqual([
      // Started from a session with a task: the person's, not a Lead's.
      { pid: 104, engine: "claude", cwd: "/home/someone/code/cc-app-wt/cc-64", branch: "task/CC-64-sessions-on-an-ssh-machine", board: "pow/cc-app", task: "CC-64", started_by: "you", since: "2026-12-27T10:19:00.000Z" },
      // Started, through a shell, from the session on main: a Lead.
      {
        pid: 101,
        engine: "claude",
        cwd: "/home/someone/code/cc-app-wt/cc-64/core",
        branch: "task/CC-64-sessions-on-an-ssh-machine",
        board: "pow/cc-app",
        task: "CC-64",
        started_by: "lead",
        lead: 100,
        since: "2026-12-27T10:15:00.000Z",
      },
      { pid: 100, engine: "claude", cwd: "/home/someone/code/cc-app", branch: "main", board: "pow/cc-app", started_by: "you", since: "2026-12-27T10:10:00.000Z" },
      { pid: 102, engine: "codex", cwd: "/home/someone/code/website", branch: "task/WEB-12-the-pricing-page", board: "pow/website", task: "WEB-12", started_by: "you", since: "2026-12-27T10:05:00.000Z" },
      { pid: 103, engine: "claude", cwd: "/home/someone/notes", started_by: "you", since: "2026-12-27T10:00:00.000Z" },
      // A board.json that is not JSON, one past 16 KiB, and none: no board, so no task.
      { pid: 105, engine: "claude", cwd: "/srv/a", branch: "task/CC-9-x", started_by: "you", since: "2026-12-27T09:55:00.000Z" },
      { pid: 106, engine: "claude", cwd: "/srv/b", branch: "task/CC-9-x", started_by: "you", since: "2026-12-27T09:50:00.000Z" },
      { pid: 107, engine: "claude", cwd: "/srv/c", branch: "task/CC-9-x", started_by: "you", since: "2026-12-27T09:45:00.000Z" },
    ]);
  });

  test("a session keeps the start it had when a later read finds the same process within 2 seconds", () => {
    const first = bindHostSessions(host, now, new Map());
    const later = bindHostSessions(
      { ...host, processes: host.processes.map((found) => ({ ...found, elapsed: found.elapsed + 11 })) },
      now + 9_400,
      first.since,
    );
    expect(later.rows.map((row) => row.since)).toEqual(first.rows.map((row) => row.since));
    // Another process with the same number, started since, is another session.
    const again = bindHostSessions({ ...host, processes: [{ ...host.processes[0]!, elapsed: 5 }] }, now + 60_000, first.since);
    expect(again.rows[0]?.since).toBe("2026-12-27T10:20:55.000Z");
  });

  test("lists 50, the newest first, and counts the rest", () => {
    const many: HostAnswer = {
      system: "Darwin",
      parents: new Map(Array.from({ length: 60 }, (_, at) => [1000 + at, 1] as [number, number])),
      processes: Array.from({ length: 60 }, (_, at) => ({ pid: 1000 + at, elapsed: at * 10, engine: "claude" as const, cwd: `/Users/someone/${at}` })),
    };
    const { rows, left_out } = bindHostSessions(many, now, new Map());
    expect(rows).toHaveLength(50);
    expect(left_out).toBe(10);
    expect(rows[0]?.pid).toBe(1000);
    expect(rows.at(-1)?.pid).toBe(1049);
  });
});

// --- When the core reads which host ---------------------------------------------------------

/** Runs nothing: answers each host's run as the test says, and notes every run. */
class StandInPrograms extends Programs {
  readonly runs: Array<{ argv: string[]; options: RunOptions }> = [];
  readonly answers = new Map<string, () => Promise<Ran>>();
  halted = false;

  override async run(argv: string[], options: RunOptions): Promise<Ran> {
    this.runs.push({ argv, options });
    const host = argv[argv.length - 2]!;
    return (this.answers.get(host) ?? (() => Promise.resolve(ran({ stdout: answer(["T 1 0"]) }))))();
  }

  override stop(): void {
    this.halted = true;
  }

  get hosts(): string[] {
    return this.runs.map((run) => run.argv[run.argv.length - 2]!);
  }
}

function hostsUnderTest(env = { HOME: "/Users/someone", SSH_AUTH_SOCK: "/private/tmp/agent.sock" }) {
  const clock = { wall: Date.parse("2026-12-27T10:00:00.000Z"), mono: 5_000_000 };
  const runtime: Runtime = {
    fetch: () => Promise.reject(new Error("the hosts reach no network but ssh's")),
    now: () => clock.wall,
    monotonic: () => clock.mono,
    sleep: (ms) => Bun.sleep(Math.min(ms, 40)),
    log: () => {},
  };
  const programs = new StandInPrograms();
  const hosts = new HostSessions(runtime, { env, programs });
  const later = (ms: number) => {
    clock.wall += ms;
    clock.mono += ms;
  };
  return { hosts, programs, later, runtime };
}

/** A run that ends when the test says. */
function heldRun(result: Ran = ran({ stdout: answer(["T 1 0"]) })) {
  let release!: () => void;
  const ended = new Promise<void>((resolve) => {
    release = resolve;
  });
  return { run: () => ended.then(() => result), release };
}

async function view(hosts: HostSessions, names: string[], revision?: string) {
  const answered = await hosts.view({ hosts: names, ...(revision !== undefined ? { revision } : {}) });
  return answered;
}

describe("when the core reads which host", () => {
  test("runs ssh with exactly its arguments and environment, for a host named, and for none other", async () => {
    const { hosts, programs } = hostsUnderTest();
    await view(hosts, ["build-box"]);
    expect(programs.runs).toEqual([
      {
        argv: sshArgv("build-box"),
        options: {
          env: { PATH: "/usr/bin:/bin:/usr/sbin:/sbin", HOME: "/Users/someone", SSH_AUTH_SOCK: "/private/tmp/agent.sock" },
          cwd: "/",
          timeoutMs: 15_000,
          maxBytes: 1024 * 1024,
        },
      },
    ]);
  });

  test("one host at a time, the one whose read ended longest ago first, each again 10 seconds after its read ended", async () => {
    const { hosts, programs, later } = hostsUnderTest();
    const first = await view(hosts, ["a-box", "b-box"]);
    expect(programs.hosts).toEqual(["a-box"]);
    expect("view" in first && first.view.hosts.map((host) => host.status)).toEqual(["read", "reading"]);
    await view(hosts, ["a-box", "b-box"]);
    expect(programs.hosts).toEqual(["a-box", "b-box"]);
    // Neither is due: nothing runs, however often the app asks.
    for (let asked = 0; asked < 5; asked++) await view(hosts, ["a-box", "b-box"]);
    later(READ_EVERY_MS - 1);
    await view(hosts, ["a-box", "b-box"]);
    expect(programs.hosts).toEqual(["a-box", "b-box"]);
    later(1);
    await view(hosts, ["a-box", "b-box"]);
    await view(hosts, ["a-box", "b-box"]);
    expect(programs.hosts).toEqual(["a-box", "b-box", "a-box", "b-box"]);
  });

  test("never two reads at once: a read under way holds the next, and the answer waits 1.5 seconds at most for it", async () => {
    const { hosts, programs } = hostsUnderTest();
    const held = heldRun();
    programs.answers.set("a-box", held.run);
    const first = await view(hosts, ["a-box", "b-box"]);
    expect("view" in first && first.view.hosts.map((host) => host.status)).toEqual(["reading", "reading"]);
    await view(hosts, ["a-box", "b-box"]);
    expect(programs.hosts).toEqual(["a-box"]);
    held.release();
    await Bun.sleep(5);
    const after = await view(hosts, ["a-box", "b-box"]);
    expect(programs.hosts).toEqual(["a-box", "b-box"]);
    expect("view" in after && after.view.hosts.map((host) => host.status)).toEqual(["read", "read"]);
  });

  test("forgets a host the request no longer names: it is not read again, and a read under way keeps nothing", async () => {
    const { hosts, programs, later } = hostsUnderTest();
    const held = heldRun();
    programs.answers.set("a-box", held.run);
    await view(hosts, ["a-box"]);
    const without = await view(hosts, ["b-box"]);
    expect("view" in without && without.view.hosts).toEqual([{ host: "b-box", status: "reading" }]);
    held.release();
    await Bun.sleep(5);
    await view(hosts, ["b-box"]);
    later(60_000);
    await view(hosts, ["b-box"]);
    expect(programs.hosts).toEqual(["a-box", "b-box", "b-box"]);
    // Named again, it starts over: read at once, as a host never read.
    programs.answers.delete("a-box");
    const again = await view(hosts, ["a-box"]);
    expect("view" in again && again.view.hosts[0]).toMatchObject({ host: "a-box", status: "read" });
    expect(programs.hosts).toEqual(["a-box", "b-box", "b-box", "a-box"]);
  });

  test("says how each read went, with when; a failure keeps when the host was last read, and drops its sessions", async () => {
    const { hosts, programs, later } = hostsUnderTest();
    programs.answers.set("build-box", () =>
      Promise.resolve(ran({ stdout: answer(["T 1 0", "T 4242 1", sessionLine({ pid: 4242, etime: "10:00", cwd: "/home/someone/notes" })]) })),
    );
    const read = await view(hosts, ["build-box"]);
    expect("view" in read && read.view).toEqual({
      hosts: [
        {
          host: "build-box",
          status: "read",
          checked_at: "2026-12-27T10:00:00.000Z",
          read_at: "2026-12-27T10:00:00.000Z",
          sessions: { rows: [{ pid: 4242, engine: "claude", cwd: "/home/someone/notes", started_by: "you", since: "2026-12-27T09:50:00.000Z" }], left_out: 0 },
        },
      ],
    });
    programs.answers.set("build-box", () => Promise.resolve(ran({ status: 255, stderr: "someone@build-box: Permission denied (publickey).\n" })));
    later(READ_EVERY_MS);
    const refused = await view(hosts, ["build-box"]);
    expect("view" in refused && refused.view).toEqual({
      hosts: [
        {
          host: "build-box",
          status: "key_refused",
          message: "someone@build-box: Permission denied (publickey).",
          checked_at: "2026-12-27T10:00:10.000Z",
          read_at: "2026-12-27T10:00:00.000Z",
        },
      ],
    });
    for (const answer of MESSAGE_TYPES["hosts.view.result"] ? [read, refused] : []) {
      expect(problems(MESSAGE_TYPES["hosts.view.result"]!, { id: 1, result: answer })).toEqual([]);
    }
  });

  test("answers that the view is unchanged while nothing is read and nothing changed", async () => {
    const { hosts } = hostsUnderTest();
    const first = await view(hosts, ["build-box"]);
    const again = await view(hosts, ["build-box"], first.revision);
    expect(again).toEqual({ revision: first.revision, unchanged: true });
    // Another list is another view.
    const other = await view(hosts, ["build-box", "mini"], first.revision);
    expect("view" in other).toBe(true);
  });

  test("names no host twice, and reads none for an empty list", async () => {
    const { hosts, programs } = hostsUnderTest();
    const twice = await view(hosts, ["build-box", "build-box"]);
    expect("view" in twice && twice.view.hosts.map((host) => host.host)).toEqual(["build-box"]);
    const none = await view(hosts, []);
    expect("view" in none && none.view).toEqual({ hosts: [] });
    expect(programs.hosts).toEqual(["build-box"]);
  });

  test("refuses a name that is not a host's, or more than ten, and runs nothing", async () => {
    const { hosts, programs } = hostsUnderTest();
    await expect(hosts.view({ hosts: ["build-box", "-oProxyCommand=touch /tmp/x"] })).rejects.toThrow(
      '"-oProxyCommand=touch /tmp/x" is not a host name the core reads.',
    );
    await expect(hosts.view({ hosts: Array.from({ length: 11 }, (_, at) => `box-${at}`) })).rejects.toThrow("A request names 10 hosts at most.");
    expect(programs.runs).toEqual([]);
  });

  test("stops: the read under way is ended, and no other starts", async () => {
    const { hosts, programs } = hostsUnderTest();
    hosts.stop();
    expect(programs.halted).toBe(true);
    await view(hosts, ["build-box"]);
    expect(programs.runs).toEqual([]);
  });
});

describe("hosts.view through the core's dispatch", () => {
  const runtime: Runtime = {
    fetch: () => Promise.reject(new Error("no network here")),
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms) => Bun.sleep(Math.min(ms, 40)),
    log: () => {},
  };
  const client = new BoardClient(runtime);
  const programs = new StandInPrograms();
  const hosts = new HostSessions(runtime, { env: {}, programs });
  const core = new Core(runtime, client, new Registry(client, runtime), undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, hosts);
  const resultSchema = MESSAGE_TYPES["hosts.view.result"]!;

  test("answers in the protocol's form, then that it is unchanged", async () => {
    const first = await core.handle(JSON.stringify({ id: 1, method: "hosts.view", params: { hosts: ["build-box"] } }));
    expect(problems(resultSchema, first)).toEqual([]);
    const revision = (first as { result: { revision: string } }).result.revision;
    const again = await core.handle(JSON.stringify({ id: 2, method: "hosts.view", params: { hosts: ["build-box"], revision } }));
    expect(again).toEqual({ id: 2, result: { revision, unchanged: true } });
  });

  test("refuses a host name that is not one, and runs nothing for it", async () => {
    const before = programs.runs.length;
    for (const host of ["-oProxyCommand=sh", "host;id", "a b", "$(id)"]) {
      expect(await core.handle(JSON.stringify({ id: 3, method: "hosts.view", params: { hosts: [host] } }))).toEqual({
        id: 3,
        error: { code: "invalid_params", message: "$.params.hosts[0] is not in the expected form." },
      });
    }
    expect(await core.handle(JSON.stringify({ id: 4, method: "hosts.view", params: { hosts: ["a"], extra: 1 } }))).toMatchObject({
      error: { code: "invalid_params" },
    });
    expect(programs.runs.length).toBe(before);
  });
});

describe("the hosts.view fixtures", () => {
  const fixtures = join(import.meta.dir, "..", "..", "protocol", "fixtures");
  const folder = join(fixtures, "hosts.view");
  const files = readdirSync(folder).filter((file) => file.endsWith(".json"));
  const read = (path: string) => JSON.parse(readFileSync(path, "utf8"));

  test("the folder holds the first answer, one unchanged, one with a host refused in each way, and a request naming no host", () => {
    expect(files.sort()).toEqual(["first.result.json", "no-hosts.request.json", "refused.result.json", "unchanged.result.json"]);
  });

  test.each(files)("%s decodes, and encodes again to the same JSON", (file) => {
    const value = read(join(folder, file));
    const schema = MESSAGE_TYPES[file.endsWith(".request.json") ? "hosts.view.request" : "hosts.view.result"]!;
    expect(problems(schema, value)).toEqual([]);
    expect(rebuild(schema, value)).toEqual(value);
  });

  test("between them, the fixtures show every status a host can have", () => {
    const answers = [read(join(fixtures, "hosts.view.result.json")), ...files.filter((file) => file.endsWith(".result.json")).map((file) => read(join(folder, file)))];
    const statuses = new Set(answers.flatMap((answer) => (answer.result.view?.hosts ?? []).map((host: { status: string }) => host.status)));
    expect([...statuses].sort()).toEqual([...HOST_STATUSES].sort());
  });
});
