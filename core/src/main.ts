// The CC for Mac core.
//
// The app starts this program with a pipe on stdin and one on stdout, and talks to
// it in JSON lines (see protocol.ts). When stdin closes, the core exits: that is
// how quitting the app ends it, and also how the app dying ends it, since the
// system closes the app's end of the pipe either way. Nothing here waits for
// timers or sockets to drain first, because a core outliving its app is the
// failure this file exists to prevent. The one thing it waits for is its own
// answers: they are flushed before it goes.
//
// Node-compatible APIs only, so a fallback runtime could run this file unchanged.

import { createInterface } from "node:readline";
import { answer } from "./protocol.ts";

const lines = createInterface({ input: process.stdin, crlfDelay: Infinity });

// If the app can no longer read what the core writes, it has gone, and so does the core.
process.stdout.on("error", () => process.exit(0));

lines.on("line", (line) => {
  try {
    const reply = answer(line);
    if (reply !== null) process.stdout.write(`${JSON.stringify(reply)}\n`);
  } catch (error) {
    // answer() is written never to throw. Should a bug make it throw, that line goes
    // unanswered, the app's request times out, and the conversation goes on.
    console.error(`cc-core: a line went unanswered (${error instanceof Error ? error.name : typeof error})`);
  }
});

lines.on("close", () => {
  // When the app reads slower than the core writes, answers are still queued in the
  // core as stdin closes. end() calls back once all of them are in the pipe; leaving
  // sooner drops them, and the callback of an empty write does not wait for them.
  process.stdout.end(() => process.exit(0));
});
