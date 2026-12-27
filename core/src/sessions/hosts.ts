// Sessions on an SSH machine (CC-64): the claude and codex sessions on a host the person names
// in the app, read through /usr/bin/ssh with one fixed program, and bound to their board and
// task by the rules this Mac's sessions follow (binding.ts).
//
// The core runs /usr/bin/ssh by its absolute path, with an environment it builds whole (HOME and
// the agent's socket, as the app hands them, and the system's PATH), the fixed options below,
// the host and one fixed command; with stdin closed, a time limit and a cap on what it reads
// back. ssh reads the person's own ~/.ssh/config and known_hosts, from the home the password
// database names; the core reads neither. Nothing asks: no password, no passphrase, no host key
// to take, and nothing is written to ~/.ssh. A host name is checked against HOST_NAME_PATTERN
// before it reaches ssh's arguments, and no host name is ever part of a shell string on this Mac.
//
// The command runs REMOTE_PROGRAM under the host's /bin/sh: it lists this user's claude and
// codex processes with each one's folder, parent and running time, and for each folder its
// checkout's top folder, branch and .zones/board.json. It writes nothing, runs nothing it is
// sent, and prints a framed answer that the core reads strictly (readAnswer), refusing in words
// anything else.
//
// A host is read when the app asks, at most once every 10 seconds after its last read ended,
// one host at a time, and only a host the last request named.

import { createHash } from "node:crypto";
import {
  type HOST_ENGINES,
  HOST_NAME_MAX,
  HOST_NAME_PATTERN,
  type HOST_STARTERS,
  type HOST_STATUSES,
  HOSTS_MAX,
  SESSION_TEXT,
  SESSIONS_ROWS,
} from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import type { Runtime } from "../runtime/index.ts";
import { BOARD_FILE_MAX, BRANCH_MAX, boardIn, TASK_ID_MAX, taskIdFromBranch } from "./binding.ts";
import { ancestry, Programs, type Ran, SYSTEM_PATH } from "./programs.ts";
import { VIEW_WAIT_MS } from "./sessions.ts";

export const SSH = "/usr/bin/ssh";

/**
 * ssh's options, the same for every host: nothing asks (BatchMode), only a host key the person
 * already keeps is taken and none is added or changed, no connection is shared or kept, no
 * forwarding the person's config names is set up, and no command runs on this Mac. The last
 * three are ClearAllForwardings' gaps: it clears the ports' forwardings, not the agent's or
 * X11's; and a RemoteCommand the config names would make ssh refuse the one command.
 */
export const SSH_OPTIONS = [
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
] as const;

/** How long a read may take, over ssh's own 5 seconds to connect: then it is too slow, and ended. */
export const SSH_TIME_LIMIT_MS = 15_000;
/** The most bytes of an answer the core reads; past it, the read is ended and the answer refused. */
export const ANSWER_MAX = 1024 * 1024;
/** How long after a host's last read ended the core reads it again, while the app asks. */
export const READ_EVERY_MS = 10_000;

/**
 * The program the host's /bin/sh runs: POSIX sh, for dash, bash as sh, and the bash 3.2 a Mac
 * has. It holds no quote, backslash, exclamation mark or line break, so that the one-line
 * command below reads the same in any login shell (sh, bash, zsh, fish, csh), and its case
 * patterns open with a parenthesis, which bash 3.2 needs inside $(...).
 *
 * It prints `CC-SESSIONS 1 <system>`, then `T <pid> <ppid>` for every process, then, for each of
 * this user's claude and codex processes whose folder it can read, `S <pid> <elapsed> <engine>
 * <folder> <top folder> <branch> <board.json>` with each text in hex, or `-` for none, and last
 * `END`. A host that is neither Linux nor macOS answers `CC-SESSIONS 1 other` and `END`.
 */
const PROGRAM = [
  // The system's own tools, and no locale's words.
  "export LC_ALL=C PATH=/usr/bin:/bin:/usr/sbin:/sbin;",
  // Every text goes as hex, so that no name can break a line or pass for another field.
  'x() { od -An -v -tx1 | tr -d "[:space:]"; };',
  'h() { v=$(printf %s "$1" | x); echo "${v:--}"; };',
  "os=$(uname -s);",
  'case $os in (Linux|Darwin) ;; (*) echo "CC-SESSIONS 1 other"; echo END; exit 0;; esac;',
  // On a Mac without the command line tools, /usr/bin/git offers to install them: Homebrew's git then, or none.
  'G=git; if [ "$os" = Darwin ]; then G=; if xcode-select -p >/dev/null 2>&1; then G=/usr/bin/git;',
  "elif [ -x /opt/homebrew/bin/git ]; then G=/opt/homebrew/bin/git; elif [ -x /usr/local/bin/git ]; then G=/usr/local/bin/git; fi; fi;",
  // git with none of the person's settings, locks or prompts, no fsmonitor and no hooks: two
  // read-only commands, as this Mac's sessions run them.
  'g() { [ -n "$G" ] || return 1; env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C HOME=/dev/null',
  "GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_OPTIONAL_LOCKS=0 GIT_TERMINAL_PROMPT=0",
  '"$G" -c core.fsmonitor=false -c core.hooksPath=/dev/null -C "$c" "$@" 2>/dev/null </dev/null; };',
  "me=$(id -u);",
  'echo "CC-SESSIONS 1 $os";',
  // Every process with its parent, which tells who started which, and this user's claude and codex.
  "ps -A -ww -o pid= -o ppid= -o uid= -o etime= -o comm= 2>/dev/null | while read -r p q u e n; do",
  'echo "T $p $q";',
  '[ "$u" = "$me" ] || continue;',
  "case ${n##*/} in (claude) k=claude;; (codex|codex-*) k=codex;; (*) continue;; esac;",
  // Its folder: on Linux, where /proc says it is; on a Mac, where lsof does.
  'if [ "$os" = Linux ]; then c=$(cd -P "/proc/$p/cwd" 2>/dev/null && pwd -P && echo .); c=${c%.}; c=${c%?};',
  'else c=$(lsof -a -d cwd -p "$p" -Fn 2>/dev/null </dev/null | while IFS= read -r f; do case $f in (n*) printf %s "${f#n}";; esac; done); fi;',
  '[ -n "$c" ] || continue;',
  "t=$(g rev-parse --show-toplevel); b=; j=;",
  'if [ -n "$t" ]; then b=$(g symbolic-ref --short -q HEAD);',
  // The checkout's .zones/board.json, when neither it nor .zones is a link, and no more of it
  // than the core reads and a byte.
  'if [ -d "$t/.zones" ] && [ -f "$t/.zones/board.json" ]; then test -h "$t/.zones" || test -h "$t/.zones/board.json" ||',
  `j=$(od -An -v -tx1 -N ${BOARD_FILE_MAX + 1} < "$t/.zones/board.json" 2>/dev/null | tr -d "[:space:]"); fi; fi;`,
  'echo "S $p $e $k $(h "$c") $(h "$t") $(h "$b") ${j:--}";',
  "done;",
  "echo END",
];

export const REMOTE_PROGRAM = PROGRAM.join(" ");

/** The one command ssh sends: the host's /bin/sh, whatever the person's login shell, running the program. */
export const REMOTE_COMMAND = `exec /bin/sh -c '${REMOTE_PROGRAM}'`;

/** Of the core's environment, what the app hands it for ssh. */
export type HostEnvironment = { HOME?: string; SSH_AUTH_SOCK?: string };

export type HostStatus = (typeof HOST_STATUSES)[number];
type HostFailure = Exclude<HostStatus, "reading" | "read">;

export type HostSessionRow = {
  pid: number;
  engine: (typeof HOST_ENGINES)[number];
  cwd: string;
  branch?: string;
  board?: string;
  task?: string;
  started_by: (typeof HOST_STARTERS)[number];
  lead?: number;
  since: string;
};

export type HostState = {
  host: string;
  status: HostStatus;
  message?: string;
  checked_at?: string;
  read_at?: string;
  sessions?: { rows: HostSessionRow[]; left_out: number };
};

export type HostsView = { hosts: HostState[] };
export type HostsAnswer = { revision: string; view: HostsView } | { revision: string; unchanged: true };

/** Whether `host` is a name the core hands ssh: an alias or a host's name, with a user@ or not. */
export function isHostName(host: string): boolean {
  return host.length <= HOST_NAME_MAX && HOST_NAME_PATTERN.test(host);
}

/** ssh's arguments for `host`, the whole of them: the fixed options, `--`, the host and the one command. */
export function sshArgv(host: string): string[] {
  if (!isHostName(host)) throw new Error(`${JSON.stringify(cut(host, 80))} is not a host name the core reads.`);
  return [SSH, ...SSH_OPTIONS, "--", host, REMOTE_COMMAND];
}

/**
 * ssh's environment, the whole of it: the system's PATH, and HOME and the agent's socket when the
 * app handed them, each an absolute path on one line. ssh finds the person's files from the
 * password database, not from HOME; a command their config names may read HOME.
 */
export function sshEnv(env: HostEnvironment): Record<string, string> {
  const built: Record<string, string> = { PATH: SYSTEM_PATH };
  const path = (value: string | undefined) => value !== undefined && value.length <= SESSION_TEXT.path && /^\/[^\0\n\r]*$/.test(value);
  if (path(env.HOME)) built.HOME = env.HOME!;
  if (path(env.SSH_AUTH_SOCK)) built.SSH_AUTH_SOCK = env.SSH_AUTH_SOCK!;
  return built;
}

// --- The answer -----------------------------------------------------------------------------

/** One of this user's claude or codex processes, as the program told of it. */
export type HostProcess = {
  pid: number;
  /** How long it has run, in seconds. */
  elapsed: number;
  engine: (typeof HOST_ENGINES)[number];
  cwd: string;
  top?: string;
  branch?: string;
  board?: Uint8Array;
};

export type HostAnswer = { system: "Linux" | "Darwin"; parents: Map<number, number>; processes: HostProcess[] };

type Outcome = { ok: true; answer: HostAnswer } | { ok: false; status: HostFailure; message: string };

const HEADER = /^CC-SESSIONS 1 (Linux|Darwin|other)$/;
const PROCESS_LINE = /^T (\d{1,10}) (\d{1,10})$/;
const HEX = "(?:[0-9a-f]{2})+";
const SESSION_LINE = new RegExp(
  `^S (\\d{1,10}) ((?:\\d{1,5}-)?(?:\\d{1,2}:)?\\d{1,2}:\\d{2}) (claude|codex) (${HEX}) (${HEX}|-) (${HEX}|-) (${HEX}|-)$`,
);

/** A line of what the host sent, as the person may read it: on one line, cut short. */
function shown(line: string): string {
  return `“${cut(line.replace(/[\u0000-\u001f\u007f]/g, " ").trim(), 80)}”`;
}

const unreadable = (message: string): Outcome => ({ ok: false, status: "unreadable", message });

/** `[[dd-]hh:]mm:ss`, as ps gives it, in seconds. */
function elapsedOf(etime: string): number {
  const [days, clock] = etime.includes("-") ? [Number(etime.split("-")[0]), etime.split("-")[1]!] : [0, etime];
  const parts = clock.split(":").map(Number);
  const [hours, minutes, seconds] = parts.length === 3 ? parts : [0, ...parts];
  return days * 86_400 + hours! * 3600 + minutes! * 60 + seconds!;
}

function processOf(match: RegExpExecArray): HostProcess | undefined {
  const text = (hex: string) => Buffer.from(hex, "hex").toString("utf8");
  const pid = Number(match[1]);
  const cwd = text(match[4]!);
  if (pid < 2 || pid > 2_147_483_647 || !cwd.startsWith("/") || cwd.includes("\0") || cwd.length > SESSION_TEXT.path) return undefined;
  const found: HostProcess = { pid, elapsed: elapsedOf(match[2]!), engine: match[3] as HostProcess["engine"], cwd };
  // As this Mac's binding: a top folder on one line, from the root, or no checkout at all.
  const top = match[5] === "-" ? undefined : text(match[5]!);
  if (top === undefined || !top.startsWith("/") || top.includes("\n") || top.includes("\0")) return found;
  found.top = top;
  const branch = match[6] === "-" ? undefined : text(match[6]!);
  if (branch !== undefined && !branch.includes("\n") && branch.length <= BRANCH_MAX) found.branch = branch;
  if (match[7] !== "-") found.board = Buffer.from(match[7]!, "hex");
  return found;
}

/**
 * The program's answer, read strictly: its first line and its last as the program prints them,
 * and every line between them a process or a session. Anything else is refused, in words.
 */
export function readAnswer(stdout: string): Outcome {
  if (stdout === "") return unreadable("It answered nothing: its login shell may not run commands.");
  const lines = stdout.split("\n");
  if (lines.pop() !== "") return unreadable("Its answer was cut short, in the middle of a line.");
  const header = HEADER.exec(lines[0] ?? "");
  if (!header) return unreadable(`Its answer did not start as CC's program starts: its first line was ${shown(lines[0] ?? "")}.`);
  if (lines.length < 2 || lines.at(-1) !== "END") return unreadable("Its answer was cut short: it did not end as CC's program ends.");
  if (header[1] === "other") {
    if (lines.length !== 2) return unreadable(`Line 2 of its answer is not one CC's program prints: ${shown(lines[1]!)}.`);
    return { ok: false, status: "failed", message: "It is neither Linux nor macOS, the systems CC reads sessions on." };
  }
  const parents = new Map<number, number>();
  const processes: HostProcess[] = [];
  for (let at = 1; at < lines.length - 1; at++) {
    const line = lines[at]!;
    const parent = PROCESS_LINE.exec(line);
    if (parent) {
      parents.set(Number(parent[1]), Number(parent[2]));
      continue;
    }
    const session = SESSION_LINE.exec(line);
    if (!session) return unreadable(`Line ${at + 1} of its answer is not one CC's program prints: ${shown(line)}.`);
    const found = processOf(session);
    if (found) processes.push(found);
  }
  if (parents.size === 0) return { ok: false, status: "failed", message: "Its ps listed no processes." };
  return { ok: true, answer: { system: header[1] as "Linux" | "Darwin", parents, processes } };
}

/**
 * Why ssh ended with 255, from what it said: the line that says so, as ssh wrote it, cut short.
 * A host key it does not know, or one other than the key the person keeps; a key the host
 * refused; a host it could not reach; else the first thing it said.
 */
export function sshFailure(stderr: string): { status: HostFailure; message: string } {
  const lines = stderr
    .split(/\r?\n/)
    .map((line) => line.replace(/[\u0000-\u001f\u007f]/g, " ").trim())
    .filter((line) => /[A-Za-z]/.test(line));
  const said = (line: string) => cut(line, 200);
  const first = (pattern: RegExp) => lines.find((line) => pattern.test(line));
  const unknown = first(/host key is known for/i);
  if (unknown) return { status: "host_key_unknown", message: said(unknown) };
  const verification = first(/Host key verification failed/i);
  if (verification) {
    const line = first(/Host key for .* has changed/i) ?? first(/IDENTIFICATION HAS CHANGED|REVOKED HOST KEY|DNS SPOOFING/i) ?? verification;
    return { status: "host_key_changed", message: said(line) };
  }
  const refused = first(/Permission denied|Too many authentication failures|No more authentication methods/i);
  if (refused) return { status: "key_refused", message: said(refused) };
  const unreachable = first(
    /Could not resolve hostname|Connection refused|timed out|No route to host|Network is unreachable|Host is down|Connection closed by|Connection reset by|kex_exchange_identification|banner exchange/i,
  );
  if (unreachable) return { status: "unreachable", message: said(unreachable) };
  return { status: "failed", message: lines[0] !== undefined ? said(lines[0]) : "ssh ended with 255 and said nothing." };
}

/** How one run of ssh went: an answer the core reads, or why not, in words. */
export function outcomeOf(ran: Ran): Outcome {
  if (ran.timedOut) return { ok: false, status: "too_slow", message: `It did not answer within ${SSH_TIME_LIMIT_MS / 1000} s.` };
  if (ran.tooLong) return unreadable(`Its answer was longer than the ${ANSWER_MAX / 1024 / 1024} MiB CC reads.`);
  if (ran.status === null) return { ok: false, status: "failed", message: cut(`${SSH} could not run: ${ran.stderr}`, 200) };
  if (ran.status === 255) return { ok: false, ...sshFailure(ran.stderr) };
  if (ran.status !== 0) {
    const line = ran.stderr.split("\n").find((said) => said.trim() !== "");
    return { ok: false, status: "failed", message: cut(`It ended with status ${ran.status}${line ? `: ${line.trim()}` : "."}`, 200) };
  }
  return readAnswer(ran.stdout);
}

/**
 * A host's sessions as a view lists them, bound by this Mac's rules: a checkout's branch, the
 * board its .zones/board.json names, and the task the branch binds there. A session started
 * from a session with no task, its nearest ancestor among them, was started by a Lead. Each
 * keeps the start it had at the last read, when it is the same process within 2 seconds, so a
 * read that finds nothing new changes nothing. The newest first, 50 at most.
 */
export function bindHostSessions(
  answer: HostAnswer,
  now: number,
  before: ReadonlyMap<string, number>,
): { rows: HostSessionRow[]; left_out: number; since: Map<string, number> } {
  const bound = answer.processes.map((found) => {
    const board = found.top !== undefined && found.board !== undefined ? boardIn(found.board) : undefined;
    const task = board !== undefined ? taskIdFromBranch(found.branch) : null;
    return { found, board, task: task !== null && task.length <= TASK_ID_MAX ? task : undefined };
  });
  const byPid = new Map(bound.map((session) => [session.found.pid, session]));
  const since = new Map<string, number>();
  const rows = bound.map(({ found, board, task }): HostSessionRow => {
    const parent = ancestry(found.pid, answer.parents)
      .slice(1)
      .map((pid) => byPid.get(pid))
      .find((session) => session !== undefined);
    const key = `${found.engine}:${found.pid}`;
    const started = Math.floor((now - found.elapsed * 1000) / 1000) * 1000;
    const kept = before.get(key);
    const at = kept !== undefined && Math.abs(kept - started) <= 2000 ? kept : started;
    since.set(key, at);
    return {
      pid: found.pid,
      engine: found.engine,
      cwd: found.cwd,
      ...(found.branch !== undefined ? { branch: found.branch } : {}),
      ...(board !== undefined ? { board } : {}),
      ...(task !== undefined ? { task } : {}),
      started_by: parent !== undefined && parent.task === undefined ? "lead" : "you",
      ...(parent !== undefined && parent.task === undefined ? { lead: parent.found.pid } : {}),
      since: new Date(at).toISOString(),
    };
  });
  rows.sort((a, b) => (a.since < b.since ? 1 : a.since > b.since ? -1 : a.pid - b.pid));
  return { rows: rows.slice(0, SESSIONS_ROWS), left_out: Math.max(0, rows.length - SESSIONS_ROWS), since };
}

// --- The reads --------------------------------------------------------------------------------

type HostRecord = {
  status: HostStatus;
  message?: string;
  /** The wall clock when the last read ended, and when the last that read the host did. */
  checkedAt?: number;
  readAt?: number;
  /** The monotonic clock when the last read ended. */
  endedAt: number;
  sessions?: { rows: HostSessionRow[]; left_out: number };
  since: Map<string, number>;
};

export type HostSessionsOptions = {
  /** Of the core's environment, HOME and the agent's socket: what the app hands it, and no more. */
  env: HostEnvironment;
  /**
   * For the tests that must not run ssh, which would read the person's ~/.ssh: what runs it,
   * in place of the core's own. The core itself never passes one.
   */
  programs?: Programs;
};

function revisionOf(view: HostsView): string {
  return createHash("sha256").update(JSON.stringify(view)).digest("hex").slice(0, 16);
}

export class HostSessions {
  private readonly programs: Programs;
  private readonly records = new Map<string, HostRecord>();
  private named: string[] = [];
  private reading?: Promise<void>;
  private stopped = false;

  constructor(
    private readonly runtime: Runtime,
    private readonly options: HostSessionsOptions,
  ) {
    this.programs = options.programs ?? new Programs();
  }

  /**
   * The hosts the request names, in its order, or that their view is unchanged since
   * `revision`. The core forgets every host the request does not name, and starts the read of
   * the one whose last read ended longest ago, when it ended 10 seconds ago or more and no read
   * is under way; the answer waits 1.5 seconds at most for it.
   */
  async view(params: { hosts: string[]; revision?: string }): Promise<HostsAnswer> {
    if (params.hosts.length > HOSTS_MAX) throw new Error(`A request names ${HOSTS_MAX} hosts at most.`);
    for (const host of params.hosts) if (!isHostName(host)) throw new Error(`${JSON.stringify(cut(host, 80))} is not a host name the core reads.`);
    this.named = [...new Set(params.hosts)];
    for (const host of [...this.records.keys()]) if (!this.named.includes(host)) this.records.delete(host);
    for (const host of this.named) if (!this.records.has(host)) this.records.set(host, { status: "reading", endedAt: -Infinity, since: new Map() });
    const started = this.readNext();
    if (started) await Promise.race([started, this.runtime.sleep(VIEW_WAIT_MS)]);
    const view = this.build();
    const revision = revisionOf(view);
    return params.revision === revision ? { revision, unchanged: true } : { revision, view };
  }

  /** Ends the read under way, and reads no more. */
  stop(): void {
    this.stopped = true;
    this.programs.stop();
  }

  /** Starts the read that is due, unless one is under way: one host at a time. */
  private readNext(): Promise<void> | undefined {
    if (this.reading || this.stopped) return undefined;
    const now = this.runtime.monotonic();
    let next: string | undefined;
    for (const host of this.named) {
      const record = this.records.get(host)!;
      if (now - record.endedAt < READ_EVERY_MS) continue;
      if (next === undefined || record.endedAt < this.records.get(next)!.endedAt) next = host;
    }
    if (next === undefined) return undefined;
    this.reading = this.read(next).finally(() => {
      this.reading = undefined;
    });
    return this.reading;
  }

  private async read(host: string): Promise<void> {
    const ran = await this.programs.run(sshArgv(host), {
      env: sshEnv(this.options.env),
      cwd: "/",
      timeoutMs: SSH_TIME_LIMIT_MS,
      maxBytes: ANSWER_MAX,
    });
    // A host no longer named keeps nothing of its read.
    const record = this.records.get(host);
    if (!record || this.stopped) return;
    const now = this.runtime.now();
    record.endedAt = this.runtime.monotonic();
    record.checkedAt = now;
    const outcome = outcomeOf(ran);
    if (outcome.ok) {
      const read = bindHostSessions(outcome.answer, now, record.since);
      record.status = "read";
      record.message = undefined;
      record.readAt = now;
      record.sessions = { rows: read.rows, left_out: read.left_out };
      record.since = read.since;
    } else {
      record.status = outcome.status;
      record.message = outcome.message;
      record.sessions = undefined;
    }
  }

  private build(): HostsView {
    return {
      hosts: this.named.map((host): HostState => {
        const record = this.records.get(host)!;
        return {
          host,
          status: record.status,
          ...(record.message !== undefined ? { message: cut(record.message, 500) } : {}),
          ...(record.checkedAt !== undefined ? { checked_at: new Date(record.checkedAt).toISOString() } : {}),
          ...(record.readAt !== undefined ? { read_at: new Date(record.readAt).toISOString() } : {}),
          ...(record.sessions !== undefined ? { sessions: record.sessions } : {}),
        };
      }),
    };
  }
}
