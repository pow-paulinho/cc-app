// A board's checkout on this Mac (CC-57): whether a folder the person chose in the app is the
// top folder of a git checkout whose .zones/board.json names that board. The core reads it as
// it reads a session's folder (binding.ts), so that a checkout it accepts is one whose
// sessions it binds to that board: /usr/bin/git, with none of the person's settings, says
// where the checkout's top folder is, and the board's file is the one file of it the core
// reads. It looks at the folder itself with a stat, and writes nothing.

import { statSync } from "node:fs";
import { type CHECKOUT_REFUSALS, SESSION_TEXT } from "../protocol/messages.ts";
import { boardOf, gitEnv } from "./binding.ts";
import { GIT, GIT_SAFE, type Programs } from "./programs.ts";

export type CheckoutRefusal = (typeof CHECKOUT_REFUSALS)[number];

export type CheckoutAnswer =
  | { board: string; path: string; status: "ok"; checkout: string }
  | { board: string; path: string; status: "refused"; reason: CheckoutRefusal; top?: string; names?: string }
  | { board: string; path: string; status: "failed"; message: string };

/** How long git may take to say where a checkout's top folder is, as for a session's folder. */
export const CHECKOUT_GIT_MS = 5000;

/**
 * Whether `path` is the top folder of a checkout whose .zones/board.json names `board`:
 * `ok`, with the checkout's top folder as git names it, which resolves any link on the way;
 * `refused`, with the reason; or `failed` when git could not say.
 */
export async function checkCheckout(programs: Programs, board: string, path: string): Promise<CheckoutAnswer> {
  const refused = (reason: CheckoutRefusal, more: { top?: string; names?: string } = {}): CheckoutAnswer => ({
    board,
    path,
    status: "refused",
    reason,
    ...more,
  });
  const failed = (message: string): CheckoutAnswer => ({ board, path, status: "failed", message });

  let folder = false;
  try {
    folder = statSync(path).isDirectory();
  } catch {
    // Not there, or not to be looked at: not a folder this Mac user can choose.
  }
  if (!folder) return refused("not_a_folder");

  // Read-only, with no fsmonitor and no hook whatever the checkout's own config says, as
  // bindingOf runs it: the top folder, then the folder's place under it, which is empty at the top.
  const ran = await programs.run([GIT, ...GIT_SAFE, "-C", path, "rev-parse", "--show-toplevel", "--show-prefix"], {
    env: gitEnv(),
    cwd: "/",
    timeoutMs: CHECKOUT_GIT_MS,
    maxBytes: 16 * 1024,
  });
  if (ran.timedOut) return failed(`git did not say where the checkout is within ${CHECKOUT_GIT_MS / 1000} s.`);
  // git ends with 128 when it finds no work tree: no repository, or the inside of a .git.
  if (ran.status === 128) return refused("not_a_checkout");
  if (ran.status !== 0) {
    const why = ran.stderr.trim().split("\n")[0]?.slice(0, 300) ?? "";
    return failed(`/usr/bin/git could not read the folder${why ? `: ${why}` : "."}`);
  }
  const [top, prefix, ...rest] = ran.stdout.split("\n");
  if (top === undefined || !top.startsWith("/") || prefix === undefined || rest.some((line) => line !== "")) {
    return failed("git answered in a form the core does not read.");
  }
  if (top.length > SESSION_TEXT.path) return failed(`The checkout's path is longer than ${SESSION_TEXT.path} characters.`);
  if (prefix !== "") return refused("not_top_level", { top });
  const names = boardOf(top);
  if (names === undefined) return refused("no_board");
  if (names !== board) return refused("other_board", { names });
  return { board, path, status: "ok", checkout: top };
}
