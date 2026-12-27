// Times the compiled notify program on its own (CC-54), with no Codex: what it costs at
// most, and that it keeps its promises when the listener is not there.
//
//   bun selftest.ts --notify <notify executable> --folder <private folder> [--tries N] [--out <file>]
//
// Each case runs the program N times as Codex would, with a payload shaped like the
// source's appended as the last argument and no stdin, and records its exit status, how
// many bytes it printed on stdout and on stderr, and how long it took from spawn to exit:
//   - missing:    no socket file at all;
//   - refused:    a file where the socket should be, and nobody listening;
//   - listening:  a listener that reads the line, as the proof's does;
//   - hung:       a listener that accepts and never reads or closes;
//   - stdin-open: a listener, and a stdin that never closes, which the program must not
//                 wait for;
//   - big:        a listener, and a payload of 100 KiB, as a long reply would make (one
//                 argument may not pass 128 KiB on Linux).
// It prints a line a case, and with --out appends one JSON line a try. It needs a folder
// of this user's with mode 700 for its sockets, and leaves nothing in it.

import { appendFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer, type Server, type Socket } from "node:net";
import { join } from "node:path";
import { privateFolderProblem } from "./folder.ts";
import { now, percentile } from "./shared.ts";

export const CASES = ["missing", "refused", "listening", "hung", "stdin-open", "big"] as const;
export type Case = (typeof CASES)[number];

export interface Try {
  case: Case;
  exit: number | null;
  stdout_bytes: number;
  stderr_bytes: number;
  wall_ms: number;
}

// The documented payload, with made-up values: nothing here is anyone's conversation.
export function payload(replyBytes = 40): string {
  return JSON.stringify({
    type: "agent-turn-complete",
    "thread-id": "00000000-0000-4000-8000-000000000000",
    "turn-id": "00000000-0000-4000-8000-000000000001",
    cwd: "/nonexistent",
    client: "codex_exec",
    "input-messages": ["A made-up prompt for the self-test."],
    "last-assistant-message": "A made-up reply.".padEnd(replyBytes, "."),
  });
}

function listen(path: string, onConnection: (socket: Socket) => void): Promise<Server> {
  return new Promise((resolve, reject) => {
    const server = createServer(onConnection);
    server.on("error", reject);
    server.listen(path, () => resolve(server));
  });
}

function close(server: Server): Promise<void> {
  return new Promise((resolve) => server.close(() => resolve()));
}

async function once(notify: string, socket: string, which: Case): Promise<Try> {
  const argument = which === "big" ? payload(100 * 1024) : payload();
  const began = now();
  const child = Bun.spawn([notify, socket, "selftest", argument], {
    stdin: which === "stdin-open" ? "pipe" : "ignore",
    stdout: "pipe",
    stderr: "pipe",
  });
  const [exit, stdout, stderr] = await Promise.all([
    child.exited,
    new Response(child.stdout).arrayBuffer(),
    new Response(child.stderr).arrayBuffer(),
  ]);
  const wall = now() - began;
  if (which === "stdin-open") {
    try {
      await (child.stdin as { end(): unknown }).end();
    } catch {
      // The program has gone; its stdin went with it.
    }
  }
  return {
    case: which,
    exit,
    stdout_bytes: stdout.byteLength,
    stderr_bytes: stderr.byteLength,
    wall_ms: Math.round(wall * 100) / 100,
  };
}

export async function runCase(notify: string, folder: string, which: Case, tries: number): Promise<Try[]> {
  const socket = join(folder, `selftest-${which}.sock`);
  rmSync(socket, { force: true });
  const held: Socket[] = [];
  let server: Server | null = null;
  if (which === "refused") {
    // A file where the socket should be, and nobody listening: connect is refused.
    writeFileSync(socket, "");
  } else if (which === "hung") {
    server = await listen(socket, (peer) => {
      peer.pause();
      held.push(peer);
    });
  } else if (which !== "missing") {
    server = await listen(socket, (peer) => {
      peer.on("data", () => peer.end());
      peer.on("error", () => peer.destroy());
    });
  }
  const results: Try[] = [];
  for (let i = 0; i < tries; i++) results.push(await once(notify, socket, which));
  for (const peer of held) peer.destroy();
  if (server !== null) await close(server);
  rmSync(socket, { force: true });
  return results;
}

if (import.meta.main) {
  const argument = (name: string): string | undefined => {
    const at = process.argv.indexOf(`--${name}`);
    return at >= 0 ? process.argv[at + 1] : undefined;
  };
  const notify = argument("notify");
  const folder = argument("folder");
  const tries = Number.parseInt(argument("tries") ?? "20", 10);
  const out = argument("out");
  if (notify === undefined || folder === undefined || !(tries > 0)) {
    console.error("usage: bun selftest.ts --notify <program> --folder <private folder> [--tries N] [--out <file>]");
    process.exit(64);
  }
  const problem = privateFolderProblem(folder);
  if (problem !== null) {
    console.error(`selftest: ${problem}`);
    process.exit(65);
  }
  let kept = true;
  for (const which of CASES) {
    const results = await runCase(notify, folder, which, tries);
    if (out !== undefined) {
      for (const result of results) appendFileSync(out, `${JSON.stringify(result)}\n`);
    }
    const walls = results.map((result) => result.wall_ms);
    const exits = results.filter((result) => result.exit === 0).length;
    const quiet = results.filter((result) => result.stdout_bytes === 0 && result.stderr_bytes === 0).length;
    const within = results.filter((result) => result.wall_ms <= 2000).length;
    if (exits !== tries || quiet !== tries || within !== tries) kept = false;
    console.log(
      `selftest: ${which.padEnd(10)} exit 0 ${exits}/${tries}, printed nothing ${quiet}/${tries},` +
        ` within 2 s ${within}/${tries}; ms p50 ${percentile(walls, 50)} p95 ${percentile(walls, 95)} max ${percentile(walls, 100)}`,
    );
  }
  process.exit(kept ? 0 : 1);
}
