// The CC for Mac core.
//
// The app starts this program with a pipe on stdin and one on stdout, and talks to
// it in JSON lines (see protocol.ts). When stdin closes, the core exits: that is
// how quitting the app ends it, and also how the app dying ends it, since the
// system closes the app's end of the pipe either way. Nothing here waits for
// timers or sockets to drain first, because a core outliving its app is the
// failure this file exists to prevent.
//
// Node-compatible APIs only, so a fallback runtime could run this file unchanged.

import { createInterface } from "node:readline";
import { answer } from "./protocol.ts";

const lines = createInterface({ input: process.stdin, crlfDelay: Infinity });

lines.on("line", (line) => {
  const reply = answer(line);
  if (reply !== null) process.stdout.write(`${JSON.stringify(reply)}\n`);
});

lines.on("close", () => {
  // Writes to a pipe can still be queued on macOS. The callback of an empty
  // write runs once everything written before it has been flushed.
  process.stdout.write("", () => process.exit(0));
});
