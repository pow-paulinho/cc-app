// ⌘K's search of the boards (CC-73): the person's words, sent to each board they chose as
// GET related?q=, only when they chose the line that says so (PROTOCOL.md, "Find"). Nothing
// here runs as the person types, keeps the words or what the boards found, or logs either:
// one GET a board, in the pages' line and under their budget, as a plan's body is read.

import { RELATED_READ } from "../protocol/messages.ts";
import { encodeQuery, relatedFrom, type RelatedRow } from "./page-view.ts";
import { type Pages, sendable } from "./pages.ts";
import { line } from "./view.ts";

/** What one board's search found, best first, and whether it searched by meaning; or why it found nothing, in the board's words. */
export type BoardSearch =
  | { board: string; status: "found"; rows: RelatedRow[]; meaning: "on" | "off" }
  | { board: string; status: "failed"; message: string };

/** Whether the core sends these words to a board: no control character, nothing shaped like a key. */
export function searchable(query: string): boolean {
  return query.trim() !== "" && sendable(query);
}

/** The path that asks a board for the tasks related to the person's words, the most it answers. */
export function searchPath(query: string): string {
  return `related?q=${encodeQuery(query.trim())}&limit=${RELATED_READ}`;
}

/**
 * Each board's search for `query`, in the order the boards were named, each named once: the
 * boards read at once, each in its own line. A board the core holds no key for, or whose key
 * changed, says so in its place.
 */
export async function searchBoards(pages: Pages, boards: readonly string[], query: string, signal: AbortSignal): Promise<BoardSearch[]> {
  const path = searchPath(query);
  return Promise.all([...new Set(boards)].map((board) => searchBoard(pages, board, path, signal)));
}

async function searchBoard(pages: Pages, board: string, path: string, signal: AbortSignal): Promise<BoardSearch> {
  const result = await pages.readOnce(board, path, signal);
  if (result === null) return { board, status: "failed", message: `This core holds no key it can use for ${board} now.` };
  if (result.kind !== "ok") return { board, status: "failed", message: line(result.message, 500) ?? "" };
  if (result.http < 200 || result.http >= 300) return { board, status: "failed", message: `${board} answered ${result.http}.` };
  const found = relatedFrom(result.body, "", RELATED_READ);
  if (found?.state !== "read") return { board, status: "failed", message: `${board} answered its search in a shape this app cannot read.` };
  const meaning = typeof result.body === "object" && result.body !== null && (result.body as { meaning?: unknown }).meaning === "on" ? "on" : "off";
  return { board, status: "found", rows: found.rows.rows, meaning };
}
