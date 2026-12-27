// The proof's listener (CC-54): a throwaway program, not the core. It listens on a Unix
// socket in the private folder and records what the notify program and the session runner
// send:
//
//   bun listener.ts --socket <path> --out <results folder> --scratch <folder>
//
// For each notify it appends one line to <out>/events.jsonl: the run, the session as an
// ordinal (s1, s2, … in the order this listener first saw each thread id), the turn as an
// ordinal (t1, t2, …, by turn id), the payload's type and client when they are words the
// source documents, the names of its top-level fields with their types and sizes, the times
// from the notify process starting to the listener receiving it, and one answer it works
// out from a value it was sent and then forgets: whether cwd is the scratch folder.
//
// The session runner sends the thread id that `codex exec --json` printed when its thread
// started; the listener records only its ordinal, so that the report can show a notify's
// thread-id is its own session's.
//
// It never writes or prints a value from a payload: not the thread id, not the turn id, not
// cwd, nothing of the conversation. It refuses a socket folder that is not this user's with
// mode 700, and ends on SIGINT or SIGTERM, removing its socket.

import { appendFileSync, existsSync, mkdirSync, realpathSync, unlinkSync } from "node:fs";
import { createServer, type Socket } from "node:net";
import { dirname, join } from "node:path";
import { privateFolderProblem } from "./folder.ts";
import { CLIENTS, MAX_MESSAGE_BYTES, NOTIFY_TYPES, RUN, round, wallClock } from "./shared.ts";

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

const problem = privateFolderProblem(dirname(socketPath));
if (problem !== null) {
  console.error(`listener: the socket's folder is not private: ${problem}`);
  process.exit(65);
}
mkdirSync(out, { recursive: true });
const eventsFile = join(out, "events.jsonl");

function real(path: string): string | null {
  try {
    return realpathSync(path);
  } catch {
    return null;
  }
}

const scratchReal = real(scratch) ?? scratch;

// Thread ids and turn ids are held here, in memory, to give each an ordinal.
function ordinals(prefix: string): (id: unknown) => string | null {
  const seen = new Map<string, string>();
  return (id) => {
    if (typeof id !== "string" || id === "") return null;
    let ordinal = seen.get(id);
    if (ordinal === undefined) {
      ordinal = `${prefix}${seen.size + 1}`;
      seen.set(id, ordinal);
    }
    return ordinal;
  };
}
const sessionOrdinal = ordinals("s");
const turnOrdinal = ordinals("t");

function inScratch(cwd: unknown): boolean | null {
  if (typeof cwd !== "string" || cwd === "") return null;
  const path = real(cwd);
  return path !== null && (path === scratchReal || path.startsWith(`${scratchReal}/`));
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

function word(value: unknown, words: readonly string[]): string | null {
  if (value === null || value === undefined) return null;
  return typeof value === "string" && (words.includes(value) || value === "(other)") ? value : "(other)";
}

function recordNotify(message: Record<string, unknown>, received: number): void {
  const tStart = number(message.t_start);
  const tCode = number(message.t_code);
  const tParsed = number(message.t_parsed);
  const tSent = number(message.t_sent);
  const fields = Array.isArray(message.fields)
    ? message.fields
        .filter(
          (field): field is [string, string, number] =>
            Array.isArray(field) &&
            typeof field[0] === "string" &&
            /^([A-Za-z_][A-Za-z0-9_-]{0,63}|\(unnamed\))$/.test(field[0]) &&
            typeof field[1] === "string" &&
            /^(string|number|boolean|object|array|null)$/.test(field[1]) &&
            typeof field[2] === "number",
        )
        .map(([name, type, size]) => ({ name, type, size }))
    : [];
  const record = {
    kind: "notify",
    run: text(message.run, RUN),
    session: sessionOrdinal(message.thread_id),
    turn: turnOrdinal(message.turn_id),
    type: word(message.type, NOTIFY_TYPES),
    client: word(message.client, CLIENTS),
    parsed: message.parsed === true,
    truncated: message.truncated === true,
    bytes: number(message.bytes),
    extra_args: number(message.extra_args),
    fields,
    fields_dropped: number(message.fields_dropped),
    t_start: tStart === null ? null : round(tStart),
    t_recv: round(received),
    ms: {
      start_to_listener: difference(received, tStart),
      start_to_code: difference(tCode, tStart),
      code_to_parsed: difference(tParsed, tCode),
      parsed_to_sent: difference(tSent, tParsed),
      sent_to_listener: difference(received, tSent),
    },
    cwd_in_scratch: inScratch(message.cwd),
  };
  appendFileSync(eventsFile, `${JSON.stringify(record)}\n`);
  const latency = record.ms.start_to_listener;
  console.log(
    `listener: ${record.run ?? "?"} notify ${record.type ?? "?"} ${latency === null ? "?" : latency.toFixed(1)} ms ${record.session ?? ""}`,
  );
}

function recordThread(message: Record<string, unknown>, received: number): void {
  const record = {
    kind: "thread",
    run: text(message.run, RUN),
    session: sessionOrdinal(message.thread_id),
    t_recv: round(received),
  };
  appendFileSync(eventsFile, `${JSON.stringify(record)}\n`);
  console.log(`listener: ${record.run ?? "?"} thread ${record.session ?? "?"}`);
}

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
  if (record.kind === "notify") recordNotify(record, received);
  else if (record.kind === "thread") recordThread(record, received);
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

function stop(): void {
  server.close();
  try {
    unlinkSync(socketPath);
  } catch {
    // Already gone.
  }
  process.exit(0);
}
process.on("SIGINT", stop);
process.on("SIGTERM", stop);
