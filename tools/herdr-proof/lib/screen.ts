// Screens as the harness dumps them and as herdr-core reads them (CC-8), and whether two
// of them match.

export type Dump = { rows: string[]; cursor: { row: number; col: number } | null };

/** A --dump-screen file: one line a row, then "cursor <row> <col>". */
export function parseDump(text: string): Dump {
  const lines = text.replace(/\r\n/g, "\n").replace(/\n$/, "").split("\n");
  let cursor: Dump["cursor"] = null;
  const last = lines.at(-1)?.match(/^cursor (\d+) (\d+)$/);
  if (last) {
    cursor = { row: Number(last[1]), col: Number(last[2]) };
    lines.pop();
  }
  return { rows: lines, cursor };
}

/** Rows without trailing spaces, and without the empty rows at the bottom. */
export function normalize(rows: string[]): string[] {
  const out = rows.map((row) => row.replace(/\s+$/u, ""));
  while (out.length > 0 && out.at(-1) === "") out.pop();
  return out;
}

export function blank(dump: Dump): boolean {
  return normalize(dump.rows).length === 0;
}

export type Comparison = { matches: boolean; differences: string[] };

/** Whether two screens show the same text with the cursor in the same place. */
export function compareDumps(before: Dump, after: Dump): Comparison {
  const a = normalize(before.rows);
  const b = normalize(after.rows);
  const differences: string[] = [];
  for (let i = 0; i < Math.max(a.length, b.length); i++) {
    if ((a[i] ?? "") !== (b[i] ?? "")) {
      differences.push(`row ${i + 1}: before ${JSON.stringify(a[i] ?? "")}, after ${JSON.stringify(b[i] ?? "")}`);
    }
  }
  const cursorBefore = before.cursor ? `${before.cursor.row},${before.cursor.col}` : "none";
  const cursorAfter = after.cursor ? `${after.cursor.row},${after.cursor.col}` : "none";
  if (cursorBefore !== cursorAfter) differences.push(`cursor: before ${cursorBefore}, after ${cursorAfter}`);
  return { matches: differences.length === 0, differences };
}

/** Whether a dump shows what herdr-core reads as the screen, text only. */
export function compareWithRead(dump: Dump, read: string): Comparison {
  return compareDumps({ rows: dump.rows, cursor: null }, { rows: read.split("\n"), cursor: null });
}

export type Place = "screen" | "history" | "lost";

/** Where each marker is: on the dumped screen, only in what herdr-core reads with history, or nowhere. */
export function placeMarkers(markers: string[], screen: Dump, withHistory: string): Record<string, Place> {
  const shown = screen.rows.join("\n");
  const out: Record<string, Place> = {};
  for (const marker of markers) {
    out[marker] = shown.includes(marker) ? "screen" : withHistory.includes(marker) ? "history" : "lost";
  }
  return out;
}
