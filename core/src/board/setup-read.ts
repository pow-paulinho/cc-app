// What a setup wrote into a repository, as the board renders it (CC-82): GET
// /v1/<tenant>/<repo>/setup (pow/commitcycle apps/api/src/routes/board-reads.ts:215-231), the
// three files `cc_setup` hands an agent, rendered by the same functions from the zone map the
// board holds now (apps/api/src/setup-files.ts), and how many zones that map has. An empty map
// answers no files: the setup has not run yet.
//
// The route is behind the same door as GET zones, which the board reader reads with this Mac's
// key: setup.read reads it with the same key, under the pages' budget (pages.ts, readOnce), and
// no other credential. The board cannot see a repository, so nothing here reads one either: what
// comes back is the board's rendering, cut to the protocol's lengths, and held nowhere once
// answered.

import { SETUP_ROWS, SETUP_TEXT } from "../protocol/messages.ts";
import { cut } from "../protocol/schema.ts";
import { redact } from "../runtime/index.ts";

/** One file a setup wrote, by its path in the repository: `cut` when its content was longer than the protocol's. */
export type SetupFile = { path: string; content: string; cut?: true };

/** What setup.read answers of GET setup: the zones the map holds, and the files, each at most SETUP_TEXT's. */
export type SetupFiles = { zones: number; files: { rows: SetupFile[]; left_out: number } };

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/**
 * The board's answer cut to the protocol's: null when it is not of its shape, `{zones, files}`.
 * A file that is not a path and a content, or one past SETUP_ROWS.files, is left out and counted.
 */
export function setupFrom(body: unknown): SetupFiles | null {
  if (!isObject(body) || !Array.isArray(body.files)) return null;
  const { zones } = body;
  if (typeof zones !== "number" || !Number.isSafeInteger(zones) || zones < 0) return null;
  const rows: SetupFile[] = [];
  let leftOut = 0;
  for (const file of body.files) {
    if (!isObject(file) || typeof file.path !== "string" || file.path === "" || typeof file.content !== "string") {
      leftOut += 1;
      continue;
    }
    if (rows.length >= SETUP_ROWS.files) {
      leftOut += 1;
      continue;
    }
    // The board's own text: anything shaped like a key or a poll token is cut down to its kind.
    const said = redact(file.content);
    const content = cut(said, SETUP_TEXT.content);
    rows.push({ path: cut(redact(file.path), SETUP_TEXT.path), content, ...(content.length < said.length ? { cut: true as const } : {}) });
  }
  return { zones, files: { rows, left_out: leftOut } };
}
