// The proof's listener (CC-9): a throwaway program, not the core. It listens on a Unix
// socket in the private folder and records what the hooks and the owner's marker send:
//
//   bun listener.ts --socket <path> --out <results folder> --scratch <folder> --branch <name>
//
// For each hook it appends one line to <out>/events.jsonl: the run and the label, the
// session as an ordinal (s1, s2, … in the order this listener first saw each session id),
// the names of the input's top-level fields with their types and sizes, the times from
// the hook process starting to the listener receiving it, and three answers it works out
// from the values it was sent and then forgets: whether git derives a branch from cwd, and
// whether that branch is the scratch folder's; whether cwd is the scratch folder; and
// whether the file at transcript_path exists. It never writes or prints a value from a
// hook's input: not the session id, not the paths, not the branch, nothing of the
// conversation.
//
// The owner's marks go to <out>/marks.jsonl, with the time each key was pressed.
//
// It refuses a socket folder that is not this user's with mode 700, and ends on SIGINT or
// SIGTERM, removing its socket and writing what it already received.

import { appendFileSync, existsSync, mkdirSync, realpathSync, unlinkSync } from "node:fs";
import { createServer, type Socket } from "node:net";
import { dirname, join } from "node:path";
import { privateFolderProblem } from "./folder.ts";
import { LABELS, MAX_MESSAGE_BYTES, now, wallClock } from "./shared.ts";

function argument(name: string): string {
  const at = process.argv.indexOf(`--${name}`);
  const value = at >= 0 ? process.argv[at + 1] : undefined;
  if (value === undefined || value === "") {
    console.error(`listener: --${name} is required`);
    process.exit(64);
  }
  return value;
}

const socketPath = argument("socket");
const out = argument("out");
const scratch = argument("scratch");
const expectedBranch = argument("branch");

const problem = privateFolderProblem(dirname(socketPath));
if (problem !== null) {
  console.error(`listener: the socket's folder is not private: ${problem}`);
  process.exit(65);
}
mkdirSync(out, { recursive: true });
const eventsFile = join(out, "events.jsonl");
const marksFile = join(out, "marks.jsonl");

function real(path: string): string | null {
  try {
    return realpathSync(path);
  } catch {
    return null;
  }
}

const scratchReal = real(scratch) ?? scratch;

// Session ids are held here, in memory, to give each session an ordinal.
const sessions = new Map<string, string>();
function sessionOrdinal(id: unknown): string | null {
  if (typeof id !== "string" || id === "") return null;
  let ordinal = sessions.get(id);
  if (ordinal === undefined) {
    ordinal = `s${sessions.size + 1}`;
    sessions.set(id, ordinal);
  }
  return ordinal;
}

interface Branch {
  derived: boolean;
  matches_scratch: boolean;
  git_ms: number;
}

// The branch as the core would derive it: git, run in cwd, asked for the branch HEAD
// names. It runs with a bare environment, so nothing of this shell's git settings leaks
// in. Only whether it answered, and whether the answer is the scratch folder's branch,
// is kept.
async function deriveBranch(cwd: unknown): Promise<Branch | null> {
  if (typeof cwd !== "string" || cwd === "") return null;
  const began = now();
  try {
    const child = Bun.spawn(["git", "-C", cwd, "symbolic-ref", "--short", "-q", "HEAD"], {
      stdin: "ignore",
      stdout: "pipe",
      stderr: "ignore",
      env: { PATH: process.env.PATH ?? "/usr/bin:/bin", HOME: process.env.HOME ?? "/" },
    });
    const [code, text] = await Promise.all([child.exited, new Response(child.stdout).text()]);
    const branch = text.trim();
    return {
      derived: code === 0 && branch !== "",
      matches_scratch: code === 0 && branch === expectedBranch,
      git_ms: round(now() - began),
    };
  } catch {
    return { derived: false, matches_scratch: false, git_ms: round(now() - began) };
  }
}

function round(ms: number): number {
  return Math.round(ms * 100) / 100;
}

function inScratch(cwd: unknown): boolean | null {
  if (typeof cwd !== "string" || cwd === "") return null;
  const path = real(cwd);
  return path !== null && (path === scratchReal || path.startsWith(`${scratchReal}/`));
}

// The reference's own Stop example writes transcript_path under "~/", so it is read the
// way a shell would.
function expandHome(path: string): string {
  return path.startsWith("~/") && process.env.HOME ? join(process.env.HOME, path.slice(2)) : path;
}

function number(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

function difference(later: number | null, earlier: number | null): number | null {
  return later === null || earlier === null ? null : round(later - earlier);
}

function text(value: unknown, pattern: RegExp): string | null {
  return typeof value === "string" && pattern.test(value) ? value : null;
}

const RUN = /^[a-z0-9-]{1,64}$/;

async function recordHook(message: Record<string, unknown>, received: number): Promise<void> {
  const label = text(message.label, /^[A-Za-z]+(:[a-z_A-Z]+)?$/);
  const tStart = number(message.t_start);
  const tCode = number(message.t_code);
  const tRead = number(message.t_read);
  const tSent = number(message.t_sent);
  const fields = Array.isArray(message.fields)
    ? message.fields
        .filter(
          (field): field is [string, string, number] =>
            Array.isArray(field) &&
            typeof field[0] === "string" &&
            /^([A-Za-z_][A-Za-z0-9_]{0,63}|\(unnamed\))$/.test(field[0]) &&
            typeof field[1] === "string" &&
            /^(string|number|boolean|object|array|null)$/.test(field[1]) &&
            typeof field[2] === "number",
        )
        .map(([name, type, size]) => ({ name, type, size }))
    : [];
  const transcript = message.transcript_path;
  const record = {
    kind: "hook",
    run: text(message.run, RUN),
    label,
    known_label: label !== null && LABELS.includes(label),
    event_matches_label: typeof message.event_matches_label === "boolean" ? message.event_matches_label : null,
    matcher_matches_label:
      typeof message.matcher_matches_label === "boolean" ? message.matcher_matches_label : null,
    session: sessionOrdinal(message.session_id),
    parsed: message.parsed === true,
    truncated: message.truncated === true,
    bytes: number(message.bytes),
    fields,
    fields_dropped: number(message.fields_dropped),
    t_recv: round(received),
    ms: {
      start_to_listener: difference(received, tStart),
      start_to_code: difference(tCode, tStart),
      code_to_read: difference(tRead, tCode),
      read_to_sent: difference(tSent, tRead),
      sent_to_listener: difference(received, tSent),
    },
    cwd_in_scratch: inScratch(message.cwd),
    branch: await deriveBranch(message.cwd),
    transcript_exists: typeof transcript === "string" && transcript !== "" ? existsSync(expandHome(transcript)) : null,
  };
  appendFileSync(eventsFile, `${JSON.stringify(record)}\n`);
  const latency = record.ms.start_to_listener;
  console.log(
    `listener: ${record.run ?? "?"} ${label ?? "?"} ${latency === null ? "?" : latency.toFixed(1)} ms` +
      ` ${record.session ?? ""} branch ${record.branch?.derived ? "derived" : "not derived"}`,
  );
}

const MARKS = /^(session-shown|turn-ended|permission-shown|question-shown|session-gone|undo|calibration|end-signal)$/;

function recordMark(message: Record<string, unknown>, received: number): void {
  const what = text(message.what, MARKS);
  if (what === null) return;
  const record = {
    kind: "mark",
    what,
    run: text(message.run, RUN),
    t_mark: number(message.t_mark),
    t_recv: round(received),
    reaction_ms: number(message.reaction_ms),
    signal_sent: message.signal_sent === true,
  };
  appendFileSync(marksFile, `${JSON.stringify(record)}\n`);
  console.log(`listener: mark ${what} ${record.run ?? "(between runs)"}`);
}

// Hooks received and not yet written: git may still be deriving their branch.
const pending = new Set<Promise<void>>();

function handle(line: string, received: number): void {
  let message: unknown;
  try {
    message = JSON.parse(line);
  } catch {
    return;
  }
  if (typeof message !== "object" || message === null) return;
  const record = message as Record<string, unknown>;
  if (record.v !== 1) return;
  if (record.kind === "hook") {
    const recording = recordHook(record, received).catch(() => console.error("listener: a hook went unrecorded"));
    pending.add(recording);
    void recording.finally(() => pending.delete(recording));
  } else if (record.kind === "mark") {
    recordMark(record, received);
  }
}

function serve(socket: Socket): void {
  let buffered = "";
  let size = 0;
  let done = false;
  socket.setEncoding("utf8");
  socket.on("data", (chunk: string) => {
    if (done) return;
    const received = wallClock();
    size += Buffer.byteLength(chunk);
    if (size > MAX_MESSAGE_BYTES) {
      done = true;
      socket.destroy();
      return;
    }
    buffered += chunk;
    const end = buffered.indexOf("\n");
    if (end >= 0) {
      done = true;
      handle(buffered.slice(0, end), received);
      socket.end();
    }
  });
  socket.on("error", () => socket.destroy());
}

process.umask(0o077);
if (existsSync(socketPath)) unlinkSync(socketPath);
const server = createServer(serve);
server.on("error", (error) => {
  console.error(`listener: ${error.message}`);
  process.exit(1);
});
server.listen(socketPath, () => console.log("listener: listening"));

// It stops taking hooks at once, and writes those it has, for two seconds at most.
async function stop(): Promise<void> {
  server.close();
  try {
    unlinkSync(socketPath);
  } catch {
    // Already gone.
  }
  await Promise.race([Promise.allSettled([...pending]), Bun.sleep(2000)]);
  process.exit(0);
}
process.on("SIGINT", () => void stop());
process.on("SIGTERM", () => void stop());
