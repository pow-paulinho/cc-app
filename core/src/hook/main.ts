// cc-hook: the program Claude Code runs for each hook the core relies on (CC-52). bun
// compiles it into an executable of its own, which the app carries beside its core in
// Contents/MacOS, signed before the core and never stripped. The settings the app hands a
// session (a later task writes them) run it in exec form, with the path of the core's
// socket as its one argument:
//
//   cc-hook <socket>
//
// It reads the hook's input from stdin and sends the core one JSON line at <socket>, with
// only the fields src/hook/message.ts names. It learns the socket from its argument, never
// from a file or the environment.
//
// It prints nothing, on stdout or stderr, and exits 0 whatever happens: with no socket, a
// refused socket, a listener that never reads, input it cannot read, or a stdin that never
// closes. It gives up GIVE_UP_MS after its process started, start-up included. A hook that
// printed would put words in front of Claude on some events (SessionStart and
// UserPromptSubmit read stdout as context), and one that failed or hung would show in the
// person's session (docs/proofs/claude-code-hooks.md). It reads and sends with bun's own
// stdin stream and socket, which CC-9 measured loading several times faster than
// node:stream and node:net.

import { GIVE_UP_MS, hookMessage, MAX_INPUT_BYTES } from "./message.ts";

function quit(): never {
  process.exit(0);
}

// Nothing may reach stderr, not even a crash.
process.on("uncaughtException", quit);
process.on("unhandledRejection", quit);

// The limit holds whatever the hook waits for. It is unref'd, so a hook that is done exits
// at once rather than at the limit.
const startedAt = performance.timeOrigin;
setTimeout(quit, Math.max(0, startedAt + GIVE_UP_MS - (performance.timeOrigin + performance.now()))).unref();

const socketPath = process.argv[2];

/** The whole input, or null when it is longer than the hook reads. */
async function readInput(): Promise<string | null> {
  const chunks: Uint8Array[] = [];
  let bytes = 0;
  const reader = Bun.stdin.stream().getReader();
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    bytes += value.length;
    if (bytes > MAX_INPUT_BYTES) return null;
    chunks.push(value);
  }
  return Buffer.concat(chunks).toString("utf8");
}

// Done once the whole line is handed to the system: a Unix socket keeps what was written
// for the listener after the writer exits, so the hook waits neither for the core to read
// nor for it to close its end. A refused or missing socket ends it at once.
async function send(line: string): Promise<void> {
  const bytes = new TextEncoder().encode(line);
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
  if (!socketPath?.startsWith("/")) return;
  const text = await readInput();
  if (text === null) return;
  let input: unknown;
  try {
    input = JSON.parse(text);
  } catch {
    return;
  }
  const message = hookMessage(input, process.ppid);
  if (message === null) return;
  await send(`${JSON.stringify(message)}\n`);
}

main().then(quit, quit);
