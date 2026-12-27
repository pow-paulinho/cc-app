// Runs one `codex exec --json` session for run.sh (CC-54) and reads what it prints, keeping
// only the words:
//
//   bun session.ts --run <id> --out <results folder> --socket <listener socket>
//                  --pidfile <file> --stderr <file> -- <codex> exec --json … "<prompt>"
//
// The session starts in this process's folder (run.sh starts it in the scratch folder),
// through `sh -c 'echo $$ >pidfile; exec …'`, so that run.sh can signal Codex itself by the
// pid in <pidfile>. Its stdin is /dev/null and its stderr goes to <stderr>, in the private
// folder. Its stdout is read here, a JSONL event a line: for each line, one line goes to
// <out>/exec-events.jsonl with the event's type and, for an item.* event, the item's type,
// each only when it is a word the source documents, and the wall-clock time the line was
// read, which is how the report knows when exec said the turn ended (turn.completed). When
// the thread starts, its id is sent to the listener, which keeps only its ordinal; nothing
// else of what Codex prints is kept: no message, no command, no output, no usage figure.
//
// It exits with the session's exit status, or 128 plus the signal that ended it.

import { appendFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { EXEC_EVENTS, EXEC_ITEMS, RUN, known, round, wallClock } from "./shared.ts";

function argument(name: string): string {
  const end = process.argv.indexOf("--");
  const at = process.argv.indexOf(`--${name}`);
  const value = at >= 0 && (end < 0 || at < end) ? process.argv[at + 1] : undefined;
  if (value === undefined || value === "") {
    console.error(`session: --${name} is required`);
    process.exit(64);
  }
  return value;
}

const run = argument("run");
const out = argument("out");
const socketPath = argument("socket");
const pidfile = argument("pidfile");
const stderrFile = argument("stderr");
const end = process.argv.indexOf("--");
const command = end >= 0 ? process.argv.slice(end + 1) : [];
if (!RUN.test(run) || command.length === 0) {
  console.error("usage: bun session.ts --run <id> --out <dir> --socket <path> --pidfile <file> --stderr <file> -- <program> …");
  process.exit(64);
}
const eventsFile = join(out, "exec-events.jsonl");

// The thread id goes to the listener as the notify program sends its own: one line, and
// nothing waits for an answer. With no listener it is dropped.
function sendThread(threadId: string): Promise<void> {
  const line = `${JSON.stringify({ v: 1, kind: "thread", run, thread_id: threadId })}\n`;
  return new Promise<void>((resolve) => {
    const timer = setTimeout(resolve, 1000);
    const done = (): void => {
      clearTimeout(timer);
      resolve();
    };
    Bun.connect({
      unix: socketPath,
      socket: {
        open(socket) {
          socket.write(line);
          socket.end();
        },
        data() {},
        close: done,
        error: done,
        connectError: done,
      },
    }).catch(done);
  });
}

writeFileSync(stderrFile, "");
const child = Bun.spawn(["/bin/sh", "-c", 'echo $$ >"$1"; shift; exec "$@"', "sh", pidfile, ...command], {
  stdin: "ignore",
  stdout: "pipe",
  stderr: Bun.file(stderrFile),
});

let n = 0;
let lines = 0;
let unparsed = 0;
let bytes = 0;
let pending = "";
const sends: Promise<void>[] = [];

function line(textLine: string, t: number): void {
  lines += 1;
  let event: unknown;
  try {
    event = JSON.parse(textLine);
  } catch {
    unparsed += 1;
    return;
  }
  if (typeof event !== "object" || event === null || Array.isArray(event)) {
    unparsed += 1;
    return;
  }
  const record = event as Record<string, unknown>;
  const type = known(record.type, EXEC_EVENTS);
  const item =
    typeof record.item === "object" && record.item !== null ? known((record.item as Record<string, unknown>).type, EXEC_ITEMS) : null;
  n += 1;
  appendFileSync(eventsFile, `${JSON.stringify({ kind: "exec-event", run, n, type, item, t: round(t) })}\n`);
  if (type === "thread.started" && typeof record.thread_id === "string" && record.thread_id !== "") {
    sends.push(sendThread(record.thread_id));
  }
}

const decoder = new TextDecoder();
const reader = child.stdout.getReader();
for (;;) {
  const { done, value } = await reader.read();
  if (done) break;
  const t = wallClock();
  bytes += value.length;
  pending += decoder.decode(value, { stream: true });
  let at = pending.indexOf("\n");
  while (at >= 0) {
    const textLine = pending.slice(0, at).trim();
    pending = pending.slice(at + 1);
    if (textLine !== "") line(textLine, t);
    at = pending.indexOf("\n");
  }
}
if (pending.trim() !== "") line(pending.trim(), wallClock());

const status = await child.exited;
await Promise.all(sends);
appendFileSync(eventsFile, `${JSON.stringify({ kind: "exec-summary", run, lines, unparsed, bytes, t_exit: round(wallClock()) })}\n`);
const signal = child.signalCode;
const signals: Record<string, number> = { SIGHUP: 1, SIGINT: 2, SIGKILL: 9, SIGTERM: 15 };
process.exit(signal !== null && signal !== undefined ? 128 + (signals[signal] ?? 0) : status);
