// Writes the proof's throwaway files to stdout (CC-9):
//
//   bun settings.ts hooks --hook <hook executable> --socket <path> --run <run id>
//   bun settings.ts mcp --bun <bun executable> --server <mcp-elicit.ts>
//
// `hooks` writes the settings file run.sh passes with --settings: a "hooks" key and
// nothing else. Every hook in it is a command hook in exec form (`command` with `args`,
// no shell), with async: true wherever the reference allows it (everywhere but
// Interrupt, which ignores it) and a timeout of 2 seconds. Claude Code merges these
// hooks with the person's own, from their settings files and plugins; it replaces none
// of them, and nothing here is written to any settings file of theirs.
//
// `mcp` writes the configuration run.sh passes with --mcp-config in the owner's
// elicitation run: one stdio server, the proof's own, whose one tool asks the person
// a question through an MCP elicitation form.

import { HOOK_TIMEOUT_SECONDS, HOOKS, labelOf } from "./shared.ts";

function argument(name: string): string {
  const at = process.argv.indexOf(`--${name}`);
  const value = at >= 0 ? process.argv[at + 1] : undefined;
  if (value === undefined || value === "") {
    console.error(`settings: --${name} is required`);
    process.exit(64);
  }
  return value;
}

interface CommandHook {
  type: "command";
  command: string;
  args: string[];
  async?: true;
  timeout: number;
}

interface MatcherGroup {
  matcher?: string;
  hooks: CommandHook[];
}

export function hooksSettings(hook: string, socket: string, run: string): { hooks: Record<string, MatcherGroup[]> } {
  const hooks: Record<string, MatcherGroup[]> = {};
  for (const spec of HOOKS) {
    const handler: CommandHook = {
      type: "command",
      command: hook,
      args: [socket, labelOf(spec), run],
      timeout: HOOK_TIMEOUT_SECONDS,
    };
    if (spec.async) handler.async = true;
    const group: MatcherGroup = { hooks: [handler] };
    if (spec.matcher !== undefined) group.matcher = spec.matcher;
    (hooks[spec.event] ??= []).push(group);
  }
  return { hooks };
}

export function mcpConfig(bun: string, server: string): unknown {
  return { mcpServers: { "cc-hooks-proof": { type: "stdio", command: bun, args: [server] } } };
}

if (import.meta.main) {
  const what = process.argv[2];
  if (what === "hooks") {
    const run = argument("run");
    if (!/^[a-z0-9-]{1,64}$/.test(run)) {
      console.error("settings: --run takes lower-case letters, digits and hyphens");
      process.exit(64);
    }
    console.log(JSON.stringify(hooksSettings(argument("hook"), argument("socket"), run), null, 2));
  } else if (what === "mcp") {
    console.log(JSON.stringify(mcpConfig(argument("bun"), argument("server")), null, 2));
  } else {
    console.error("usage: bun settings.ts hooks|mcp …");
    process.exit(64);
  }
}
