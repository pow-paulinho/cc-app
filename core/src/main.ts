// The CC for Mac core.
//
// The app starts this program with a pipe on stdin and one on stdout, and talks to
// it in JSON lines (see PROTOCOL.md). When stdin closes, the core exits: that is
// how quitting the app ends it, and also how the app dying ends it, since the
// system closes the app's end of the pipe either way. Nothing here waits for
// sockets to drain first, because a core outliving its app is the failure this
// file exists to prevent: requests still reading a board are aborted. The one thing
// it waits for is its own answers: those already made are flushed before it goes.

import { createInterface } from "node:readline";
import { BoardClient } from "./board/client.ts";
import { Registry } from "./board/registry.ts";
import { Core } from "./protocol/dispatch.ts";
import { systemRuntime } from "./runtime/index.ts";

const runtime = systemRuntime;
const client = new BoardClient(runtime);
const core = new Core(runtime, client, new Registry(client, runtime));
const pending = new Set<Promise<void>>();

const lines = createInterface({ input: process.stdin, crlfDelay: Infinity });

// If the app can no longer read what the core writes, it has gone, and so does the core.
process.stdout.on("error", () => process.exit(0));

lines.on("line", (line) => {
  const answered = core.handle(line).then(
    (reply) => {
      if (reply !== null) process.stdout.write(`${JSON.stringify(reply)}\n`);
    },
    // handle() is written never to throw. Should a bug make it throw, that line goes
    // unanswered, the app's request times out, and the conversation goes on.
    () => runtime.log("a line went unanswered"),
  );
  pending.add(answered);
  void answered.finally(() => pending.delete(answered));
});

lines.on("close", () => {
  // Requests still reading a board are aborted and answer nothing. Those already done
  // are written first: answers that settle within half a second are still sent.
  core.abortAll();
  const settled = Promise.allSettled([...pending]);
  void Promise.race([settled, runtime.sleep(500)]).then(() => {
    // When the app reads slower than the core writes, answers are still queued in the
    // core as stdin closes. end() calls back once all of them are in the pipe; leaving
    // sooner drops them, and the callback of an empty write does not wait for them.
    process.stdout.end(() => process.exit(0));
  });
});
