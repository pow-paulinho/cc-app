// The proof's notify program (CC-54). run.sh gives it to Codex on the command line only,
// with `-c notify=["<this program>","<socket>","<run>"]`, and Codex runs it after each
// completed turn with the payload appended as one last argument:
//
//   notify <socket> <run> <payload>
//
// It sends the listener at <socket> one JSON line: the run it was given, when its process
// started and when it parsed and sent, and the names of the payload's top-level fields
// with each one's type and size in bytes. The payload's type and client are sent only as
// one of the words the source documents, or "(other)". Three values go with them, because
// a listener cannot place a receipt without them: thread-id, turn-id and cwd. The listener
// keeps those in memory only and records none of them; no other value from the payload
// leaves this process, and none of the conversation (input-messages,
// last-assistant-message) ever does.
//
// It prints nothing, on stdout or stderr, and exits 0 whatever happens: with no socket,
// with nobody listening, with a listener that never reads, with a payload it cannot parse.
// It gives up GIVE_UP_MS after its process started, start-up included. It never reads
// stdin: Codex gives it none.
//
// run.sh compiles it with bun into one executable in the private folder, the way the core
// is built, so its start-up is what a notify program built like the core would cost.

import {
  CLIENTS,
  GIVE_UP_MS,
  MAX_MESSAGE_BYTES,
  MAX_PAYLOAD_BYTES,
  NOTIFY_TYPES,
  known,
  now,
  processStart,
  safeName,
  typeOf,
} from "./shared.ts";

const started = processStart();
const codeStarted = now();

function quit(): never {
  process.exit(0);
}

// Nothing may reach stderr, not even a crash.
process.on("uncaughtException", quit);
process.on("unhandledRejection", quit);

// The limit holds whatever the program is waiting for. It is unref'd, so a program that is
// done exits at once rather than at the limit.
setTimeout(quit, Math.max(0, started + GIVE_UP_MS - now())).unref();

// Codex appends exactly one argument to the ones it was given. Should there be more, the
// payload is still the last, and the others are only counted.
const args = process.argv.slice(2);
const socketPath = args[0];
const run = args[1];
const payload = args.length >= 3 ? args[args.length - 1] : undefined;
const extraArgs = Math.max(0, args.length - 3);

type Field = [name: string, type: string, size: number];

interface Shape {
  parsed: boolean;
  fields: Field[];
  type: string | null;
  client: string | null;
  threadId?: string;
  turnId?: string;
  cwd?: string;
}

const encoder = new TextEncoder();

function sizeOf(value: unknown): number {
  return encoder.encode(JSON.stringify(value) ?? "").length;
}

const UNPARSED: Shape = { parsed: false, fields: [], type: null, client: null };

// The payload's shape, read from its text.
function shapeOf(text: string): Shape {
  let input: unknown;
  try {
    input = JSON.parse(text);
  } catch {
    return UNPARSED;
  }
  if (typeOf(input) !== "object") return UNPARSED;
  const record = input as Record<string, unknown>;
  const shape: Shape = {
    parsed: true,
    fields: Object.entries(record).map(([key, value]) => [safeName(key), typeOf(value), sizeOf(value)]),
    type: known(record.type, NOTIFY_TYPES),
    client: known(record.client, CLIENTS),
  };
  if (typeof record["thread-id"] === "string") shape.threadId = record["thread-id"];
  if (typeof record["turn-id"] === "string") shape.turnId = record["turn-id"];
  if (typeof record.cwd === "string") shape.cwd = record.cwd;
  return shape;
}

// Done once the whole line is handed to the system: a Unix socket keeps what was written
// for the listener after the writer exits, so the program waits neither for the listener
// to read nor for it to close its end. A refused or missing socket ends it at once.
async function send(line: string): Promise<void> {
  const bytes = encoder.encode(line);
  await new Promise<void>((resolve) => {
    let offset = 0;
    const flush = (socket: { write(data: Uint8Array): number; end(): void }): void => {
      offset += Math.max(0, socket.write(bytes.subarray(offset)));
      if (offset >= bytes.length) {
        socket.end();
        resolve();
      }
    };
    Bun.connect({
      unix: socketPath ?? "",
      socket: {
        open: flush,
        drain: flush,
        data() {},
        close: () => resolve(),
        error: () => resolve(),
        connectError: () => resolve(),
      },
    }).catch(() => resolve());
  });
}

async function main(): Promise<void> {
  if (!socketPath || !run || payload === undefined) return;
  const bytes = encoder.encode(payload).length;
  const truncated = bytes > MAX_PAYLOAD_BYTES;
  const shape = truncated ? UNPARSED : shapeOf(payload);
  const message: Record<string, unknown> = {
    v: 1,
    kind: "notify",
    run,
    t_start: started,
    t_code: codeStarted,
    t_parsed: now(),
    bytes,
    truncated,
    extra_args: extraArgs,
    parsed: shape.parsed,
    type: shape.type,
    client: shape.client,
    fields: shape.fields,
    thread_id: shape.threadId,
    turn_id: shape.turnId,
    cwd: shape.cwd,
  };
  message.t_sent = now();
  let line = `${JSON.stringify(message)}\n`;
  if (encoder.encode(line).length > MAX_MESSAGE_BYTES) {
    // Thousands of fields would be a strange payload: send that it came, not its fields.
    message.fields = [];
    message.fields_dropped = shape.fields.length;
    line = `${JSON.stringify(message)}\n`;
  }
  await send(line);
}

main().then(quit, quit);
