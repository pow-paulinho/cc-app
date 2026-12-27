// CC-61: the attach the app's terminal view runs to show, in the session place, the
// herdr-core terminal a session runs in. The core names it here and starts nothing: the
// view, app/Sources/CCTerminal/, runs it in a pseudo-terminal with SwiftTerm, and only the
// person's own keys and paste reach it (tools/guards/no-typing).
//
// It is the app's own herdr-core, by its absolute path, attaching to one of its own
// terminals: `herdr-core attach -- <terminal>`, a viewer that types, and that gives the
// session its own size while it is attached. `--` ends the options, so no address is read
// as one. The environment is the one the core starts herdr-core with (herdrEnv), whole, and
// TERM, which the view emulates: an attach that finds no core on HC_SOCKET starts one with
// its own environment, and with anything less that core would keep its state where the
// person's own hc keeps theirs (docs/proofs/terminal.md, CC-61).
//
// This file names the attach and runs nothing: it imports no way to start a program or to
// open a socket, and the core's tests hold it to that.

import { type CoreEnvironment, type HerdrPlaces, herdrEnv } from "./herdr.ts";

/** The terminal SwiftTerm emulates, which the attach paints for. */
export const ATTACH_TERM = "xterm-256color";
/** The folder the attach starts in: it reads and writes nothing there. */
export const ATTACH_CWD = "/";

/** What the view runs: the program by its absolute path, its whole argv, the folder and the environment. */
export type AttachCommand = { program: string; argv: string[]; cwd: string; env: string[] };

/** The attach that shows `terminal`: the app's herdr-core, with the environment built whole, as `NAME=value`, by name. */
export function attachCommand(places: HerdrPlaces, core: CoreEnvironment, terminal: string, platform?: string): AttachCommand {
  const env: Record<string, string> = { ...herdrEnv(places, core, platform), TERM: ATTACH_TERM };
  return {
    program: places.hc,
    argv: [places.hc, "attach", "--", terminal],
    cwd: ATTACH_CWD,
    env: Object.keys(env)
      .sort()
      .map((name) => `${name}=${env[name]}`),
  };
}
