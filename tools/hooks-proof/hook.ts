// The proof's hook command (CC-9). The throwaway settings file has Claude Code run it,
// in exec form, for every hook the proof tries:
//
//   hook <socket> <label> <run>
//
// It reads the hook's input from stdin and sends the listener at <socket> one JSON line:
// the label and the run it was given, when its process started and when it read and sent,
// and the names of the input's top-level fields with each one's type and size in bytes.
// Three values go with them, because a listener cannot place an event without them:
// session_id, cwd and transcript_path. The listener keeps those in memory only and
// records none of them; no other value from the input leaves this process.
//
// It prints nothing, on stdout or stderr, and exits 0 whatever happens: with no socket,
// with nobody listening, with a listener that never reads, with input it cannot parse.
// It gives up GIVE_UP_MS after its process started, start-up included, and exits then
// even if stdin never closes. A hook that printed would put words in front of Claude on
// some events (SessionStart and UserPromptSubmit read plain stdout as context), and one
// that failed or hung would show in the person's session: this one does neither.
//
// run.sh compiles it with bun into one executable in the private folder, the way the
// core is built, so its start-up is what a hook built into the core would cost. It reads
// and sends with bun's own stdin stream and socket, not node:stream and node:net, which
// took several times longer to load and read than the whole of the rest.

import {
  GIVE_UP_MS,
  MATCHER_FIELD,
  MAX_INPUT_BYTES,
  MAX_MESSAGE_BYTES,
  now,
  processStart,
  safeName,
} from "./shared.ts";

const started = processStart();
const codeStarted = now();

function quit(): never {
  process.exit(0);
}

// Nothing may reach stderr, not even a crash.
process.on("uncaughtException", quit);
process.on("unhandledRejection", quit);

// The limit holds whatever the hook is waiting for. It is unref'd, so a hook that is
// done exits at once rather than at the limit.
setTimeout(quit, Math.max(0, started + GIVE_UP_MS - now())).unref();

const [socketPath, label, run] = process.argv.slice(2);

type Field = [name: string, type: string, size: number];

interface Shape {
  parsed: boolean;
  fields: Field[];
  eventMatches: boolean | null;
  matcherMatches: boolean | null;
  sessionId?: string;
  cwd?: string;
  transcriptPath?: string;
}

function typeOf(value: unknown): string {
  if (value === null) return "null";
  if (Array.isArray(value)) return "array";
  return typeof value;
}

const encoder = new TextEncoder();

function sizeOf(value: unknown): number {
  return encoder.encode(JSON.stringify(value) ?? "").length;
}

// The input's shape, read from its text. The label's event and matcher are checked
// against hook_event_name and the matcher's field, and only the answer is kept.
function shapeOf(text: string, hookLabel: string): Shape {
  let input: unknown;
  try {
    input = JSON.parse(text);
  } catch {
    return { parsed: false, fields: [], eventMatches: null, matcherMatches: null };
  }
  if (typeOf(input) !== "object") {
    return { parsed: false, fields: [], eventMatches: null, matcherMatches: null };
  }
  const record = input as Record<string, unknown>;
  const fields: Field[] = Object.entries(record).map(([key, value]) => [
    safeName(key),
    typeOf(value),
    sizeOf(value),
  ]);
  const [event, matcher] = hookLabel.split(":", 2);
  const matcherField = event === undefined ? undefined : MATCHER_FIELD[event];
  const shape: Shape = {
    parsed: true,
    fields,
    eventMatches: record.hook_event_name === event,
    matcherMatches:
      matcher === undefined || matcherField === undefined ? null : record[matcherField] === matcher,
  };
  if (typeof record.session_id === "string") shape.sessionId = record.session_id;
  if (typeof record.cwd === "string") shape.cwd = record.cwd;
  if (typeof record.transcript_path === "string") shape.transcriptPath = record.transcript_path;
  return shape;
}

async function readInput(): Promise<{ text: string; bytes: number; truncated: boolean }> {
  const chunks: Uint8Array[] = [];
  let kept = 0;
  let bytes = 0;
  const reader = Bun.stdin.stream().getReader();
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    bytes += value.length;
    if (kept + value.length <= MAX_INPUT_BYTES) {
      chunks.push(value);
      kept += value.length;
    }
  }
  const truncated = bytes > kept;
  return { text: truncated ? "" : Buffer.concat(chunks).toString("utf8"), bytes, truncated };
}

// Done once the whole line is handed to the system: a Unix socket keeps what was written
// for the listener after the writer exits, so the hook waits neither for the listener to
// read nor for it to close its end. A refused or missing socket ends it at once.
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
  if (!socketPath || !label || !run) return;
  const input = await readInput();
  const read = now();
  const shape = input.truncated
    ? { parsed: false, fields: [], eventMatches: null, matcherMatches: null }
    : shapeOf(input.text, label);
  const message: Record<string, unknown> = {
    v: 1,
    kind: "hook",
    label,
    run,
    t_start: started,
    t_code: codeStarted,
    t_read: read,
    bytes: input.bytes,
    truncated: input.truncated,
    parsed: shape.parsed,
    event_matches_label: shape.eventMatches,
    matcher_matches_label: shape.matcherMatches,
    fields: shape.fields,
    session_id: shape.sessionId,
    cwd: shape.cwd,
    transcript_path: shape.transcriptPath,
  };
  message.t_sent = now();
  let line = `${JSON.stringify(message)}\n`;
  if (encoder.encode(line).length > MAX_MESSAGE_BYTES) {
    // Thousands of fields would be a strange input: send that it came, not its fields.
    message.fields = [];
    message.fields_dropped = shape.fields.length;
    line = `${JSON.stringify(message)}\n`;
  }
  await send(line);
}

main().then(quit, quit);
