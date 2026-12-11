// The core's side of the pipe protocol, kept free of I/O so it can be tested on its own.
//
// One JSON object per line in each direction. A request carries an `id` and a
// `method`; the answer echoes the `id` and carries either `result` or `error`.
// This skeleton knows one method, `hello`. The full protocol, with its table and
// fixtures, is CC-2's.

import pkg from "../package.json" with { type: "json" };

export const NAME = "cc-core";
export const VERSION: string = pkg.version;
/** Bumped when a message changes shape. The app compares it with its own at hello. */
export const PROTOCOL = 1;

export type Id = number | string | null;

export type HelloResult = { name: string; version: string; protocol: number };

export type Answer =
  | { id: Id; result: HelloResult }
  | { id: Id; error: { code: "malformed" | "unknown_method"; message: string } };

/** The id to echo: a number or a string as sent, anything else as null. */
function idOf(value: unknown): Id {
  return typeof value === "number" || typeof value === "string" ? value : null;
}

/**
 * Answer one line. Returns null for a blank line, which is not a request.
 * Never throws: a line the core cannot read gets an error answer, so one bad
 * line cannot end the conversation.
 */
export function answer(line: string): Answer | null {
  if (line.trim() === "") return null;
  let request: unknown;
  try {
    request = JSON.parse(line);
  } catch {
    return { id: null, error: { code: "malformed", message: "That line is not JSON." } };
  }
  if (typeof request !== "object" || request === null || Array.isArray(request)) {
    return { id: null, error: { code: "malformed", message: "A request is a JSON object." } };
  }
  const { id, method } = request as { id?: unknown; method?: unknown };
  if (method === "hello") {
    return { id: idOf(id), result: { name: NAME, version: VERSION, protocol: PROTOCOL } };
  }
  return {
    id: idOf(id),
    error: { code: "unknown_method", message: `This core does not know the method ${JSON.stringify(method)}.` },
  };
}
