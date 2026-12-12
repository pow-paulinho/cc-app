// The stub board as a program of its own, for the app's tests, which run where bun is
// not installed: CI compiles it next to the core (`bun run build:stub`).
//
// It serves one board, pow/cc-app, on this machine's loopback, with a few of every
// fact the reader reads, and writes one line to stdout: where it listens, the board, and
// the key it accepts. Then it reads commands from stdin, one JSON object a line, and
// answers each with one line:
//
//   {"patch_title": {"task": "CC-2", "title": "…"}}  → {"ok": true}; the task's
//                                                        updated_at moves to now
//   {"requests": true}                                 → {"requests": [{"method", "path"}, …]}
//
// It exits when its stdin closes.

import { startStubBoard, stubGrant, stubPlan, stubRequest, stubTask, stubZone } from "./stub-board.ts";

const BOARD = "pow/cc-app";
const KEY = "ccm_stubboard0123456789abcdef";

const stub = startStubBoard({ [BOARD]: KEY });
const facts = stub.facts(BOARD);
const now = Date.now();
const at = (offset: number) => new Date(now + offset).toISOString();
facts.tasks.push(
  stubTask(BOARD, { id: "CC-1", title: "The zones", state: "Done", created_at: at(-9e6), updated_at: at(-9e6) }),
  stubTask(BOARD, { id: "CC-2", title: "The core", state: "In Progress", created_at: at(-8e6), updated_at: at(-2e6) }),
  stubTask(BOARD, { id: "CC-3", title: "The reader", state: "In Progress", created_at: at(-7e6), updated_at: at(-1e6) }),
  stubTask(BOARD, { id: "CC-4", title: "The window", state: "In Review", created_at: at(-6e6), updated_at: at(-5e5) }),
  stubTask(BOARD, { id: "CC-5", title: "The menu", state: "Todo", priority: "high", created_at: at(-5e6), updated_at: at(-5e6) }),
);
facts.grants.set("CC-2", stubGrant(BOARD, { task_id: "CC-2", expires: at(8 * 3_600_000), zones: [{ id: "core", mode: "write" }] }));
facts.requests.push(stubRequest({ id: "REQ-1", task_id: "CC-3", zone_id: "core", reason: "It reads the board." }));
facts.zones.push(stubZone({ zone_id: "core", name: "The core", paths: ["core/**"] }));
facts.plans.push(stubPlan({ id: "P-1", title: "CC for Mac", current_phase: "The reader" }));

const write = (value: unknown) => process.stdout.write(`${JSON.stringify(value)}\n`);
write({ base: stub.base, board: BOARD, key: KEY });

const answer = (line: string) => {
  let command: Record<string, unknown>;
  try {
    command = JSON.parse(line) as Record<string, unknown>;
  } catch {
    write({ error: "not JSON" });
    return;
  }
  const patch = command.patch_title as { task?: unknown; title?: unknown } | undefined;
  if (patch && typeof patch.task === "string" && typeof patch.title === "string") {
    const task = facts.tasks.find((candidate) => candidate.id === patch.task);
    if (!task) {
      write({ error: `no task ${patch.task}` });
      return;
    }
    task.title = patch.title;
    task.updated_at = new Date().toISOString();
    write({ ok: true });
    return;
  }
  if (command.requests === true) {
    write({ requests: stub.requests.map(({ method, path }) => ({ method, path })) });
    return;
  }
  write({ error: "no such command" });
};

let partial = "";
const decoder = new TextDecoder();
process.stdin.on("data", (chunk: Uint8Array) => {
  const lines = (partial + decoder.decode(chunk, { stream: true })).split("\n");
  partial = lines.pop() ?? "";
  for (const line of lines) if (line.trim() !== "") answer(line);
});
const close = () => {
  stub.stop();
  process.stdout.end(() => process.exit(0));
};
process.stdin.on("end", close);
process.stdin.on("close", close);
