// hc run --bg --keep --no-parent --name s1 -- /bin/sh starts a session that holds a shell.
export const run = { jsonrpc: "2.0", id: 6, method: "terminal.run", params: { argv: [], no_parent: true } };
export const read = { jsonrpc: "2.0", id: 7, method: "terminal.read", params: { terminal: "t1", lines: 100 } };
const bun = [process.execPath, "run", "src/main.ts"];
export const listing = "hc ls --json";
