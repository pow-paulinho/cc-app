// The board's export (CC-36): every task, its history and the files it touched, as one
// Markdown file, which the console's Export button downloads (pow/commitcycle
// apps/api/src/routes/board-reads.ts, GET export; apps/dashboard/src/views/Board.vue).
//
// The app asks for it with export.start. The core reads it with one GET, under the
// board's budget like every read, holds the text in memory, and hands it to the app in
// parts with export.part, each within the app's 1 MiB line; export.close lets it go. The
// core writes nothing to disk: the app writes the file, where the person chooses.
//
// The core holds one export at a time: a newer export.start lets go of the one before. One
// nobody closes is let go of EXPORT.keepMs after its read, and every export when the core
// exits. Its text is redacted as everything the core passes on: anything shaped like a key
// or a poll token. The log says how it went and how big it was, never what it holds.

import { EXPORT, EXPORT_FILENAME } from "../protocol/messages.ts";
import { redact, type Runtime } from "../runtime/index.ts";
import type { BoardClient } from "./client.ts";
import { READER } from "./reader.ts";
import type { Registry } from "./registry.ts";

export type ExportStart =
  | { export: string; status: "ready"; filename: string; bytes: number; parts: number }
  | { status: "failed"; message: string };

type Held = {
  id: string;
  board: string;
  text: string;
  /** Where each part starts, in UTF-16 code units, and where the text ends. */
  bounds: number[];
  /** Lets go of it once EXPORT.keepMs pass. */
  timer: AbortController;
};

/**
 * Where each part of `text` starts, and its end: parts of at most `units` UTF-16 code units,
 * never a surrogate pair cut in two.
 */
export function partBounds(text: string, units: number = EXPORT.partUnits): number[] {
  const bounds = [0];
  let at = 0;
  while (at < text.length) {
    let end = Math.min(at + units, text.length);
    // A high surrogate last, its low half first in the next part: it goes with its half.
    if (end < text.length) {
      const last = text.charCodeAt(end - 1);
      if (last >= 0xd800 && last <= 0xdbff) end -= 1;
    }
    bounds.push(end);
    at = end;
  }
  if (bounds.length === 1) bounds.push(0);
  return bounds;
}

/** The file name the board gives its export: `<repo>-board.md` (board-reads.ts), kept to a plain name. */
export function exportFilename(repo: string): string {
  const name = `${repo}-board.md`;
  return EXPORT_FILENAME.test(name) ? name : "board.md";
}

export class Exports {
  private held: Held | null = null;
  private next = 0;

  constructor(
    private readonly runtime: Runtime,
    private readonly client: BoardClient,
    private readonly registry: Registry,
  ) {}

  /**
   * Reads the board's export and holds it, letting go of the one held before. Null when the
   * core holds no key for the board. Rejects only with an AbortError, when `signal` aborts:
   * the request ran out of time, and nothing is held.
   */
  async start(board: string, signal: AbortSignal): Promise<ExportStart | null> {
    const credential = this.registry.credential(board);
    if (!credential) return null;
    this.release();
    const started = this.runtime.monotonic();
    const result = await this.client.get(credential, "export", signal, {
      text: { maxBytes: EXPORT.maxBytes },
      timeoutMs: EXPORT.tryTimeoutMs,
      tries: EXPORT.tries,
      limit: READER.perMinute,
    });
    const ms = Math.round(this.runtime.monotonic() - started);
    if (result.kind !== "ok" || typeof result.body !== "string") {
      const outcome = result.kind === "ok" ? "not_markdown" : result.kind;
      this.runtime.log(`export ${board}: ${outcome}, ${ms} ms`);
      return { status: "failed", message: failure(board, result) };
    }
    // The registry may have let go of the board, or its key, while it was read.
    if (this.registry.credential(board) !== credential) {
      this.runtime.log(`export ${board}: new_key, ${ms} ms`);
      return { status: "failed", message: `${board} was given another key while its export was read: export it again.` };
    }
    // A newer export.start ran meanwhile: it is the one held.
    this.release();
    const text = redact(result.body);
    const id = `export-${++this.next}`;
    const held: Held = { id, board, text, bounds: partBounds(text), timer: new AbortController() };
    this.held = held;
    this.runtime.sleep(EXPORT.keepMs, held.timer.signal).then(
      () => {
        if (this.held === held) this.held = null;
      },
      () => {},
    );
    const bytes = Buffer.byteLength(text, "utf8");
    const parts = held.bounds.length - 1;
    this.runtime.log(`export ${board}: ok, ${bytes} bytes in ${parts} parts, ${ms} ms`);
    return { export: id, status: "ready", filename: exportFilename(credential.repo), bytes, parts };
  }

  /** One part of the export held. Undefined when the core holds no such export, or no such part. */
  part(id: string, part: number): { export: string; part: number; text: string } | undefined {
    const held = this.held;
    if (!held || held.id !== id || part >= held.bounds.length - 1) return undefined;
    return { export: id, part, text: held.text.slice(held.bounds[part], held.bounds[part + 1]) };
  }

  /** Lets go of an export. Whether the core held it. */
  close(id: string): boolean {
    if (this.held?.id !== id) return false;
    this.release();
    return true;
  }

  /** Lets go of the export held: the core is exiting, or a newer one comes. */
  release(): void {
    this.held?.timer.abort();
    this.held = null;
  }
}

/** Why the export could not be read, in plain words. */
function failure(board: string, result: Awaited<ReturnType<BoardClient["get"]>>): string {
  switch (result.kind) {
    case "ok":
      return `${board} answered its export without Markdown: it may predate the export. Update it.`;
    case "not_found":
      // The console's words for a board with no export route (Board.vue).
      return `${board} predates the export. Update it.`;
    case "over_budget":
      return `${result.message} Export it again in a minute.`;
    default:
      return result.message;
  }
}
