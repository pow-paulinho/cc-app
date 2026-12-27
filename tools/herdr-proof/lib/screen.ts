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

const WIDE =
  "[\\u1100-\\u115f\\u231a\\u231b\\u23e9-\\u23ec\\u23f0\\u23f3\\u25fd\\u25fe\\u2614\\u2615\\u2648-\\u2653\\u26a1\\u26aa\\u26ab\\u26bd\\u26be\\u26c4\\u26c5\\u26d4\\u26ea\\u26f2\\u26f3\\u26f5\\u26fa\\u26fd\\u2705\\u270a\\u270b\\u2728\\u274c\\u274e\\u2753-\\u2755\\u2757\\u2795-\\u2797\\u27b0\\u27bf\\u2b1b\\u2b1c\\u2b50\\u2b55\\u2e80-\\u303e\\u3041-\\u33ff\\u3400-\\u4dbf\\u4e00-\\u9fff\\ua000-\\ua4cf\\uac00-\\ud7a3\\uf900-\\ufaff\\ufe30-\\ufe4f\\uff00-\\uff60\\uffe0-\\uffe6\\u{1f300}-\\u{1f64f}\\u{1f680}-\\u{1f6ff}\\u{1f900}-\\u{1f9ff}]";
const WIDE_FILL = new RegExp(`(${WIDE})[ \\u0000]`, "gu");

/**
 * Whether a dump shows what herdr-core reads as the screen, text only. A view may write
 * a filler for the second cell of a wide character where hc read writes nothing: when the
 * text differs only by that, it matches, and says so.
 */
export function compareWithRead(dump: Dump, read: string): Comparison {
  const readRows = read.split("\n");
  const plain = compareDumps({ rows: dump.rows, cursor: null }, { rows: readRows, cursor: null });
  if (plain.matches) return plain;
  const unfilled = dump.rows.map((row) => row.replace(WIDE_FILL, "$1"));
  const filled = compareDumps({ rows: unfilled, cursor: null }, { rows: readRows, cursor: null });
  return filled.matches ? { matches: true, differences: ["only the filler the view writes after each wide character"] } : plain;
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
