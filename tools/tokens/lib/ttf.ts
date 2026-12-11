// Reads what the generator needs from a TrueType file: its PostScript name, family,
// weight class and vertical metrics. Only the tables it reads are parsed.

export type FontInfo = {
  postScriptName: string;
  family: string;
  /** usWeightClass from the OS/2 table: 300 for Light, 600 for SemiBold. */
  weight: number;
  unitsPerEm: number;
  /** hhea ascender, descender (negative) and line gap, in font units. */
  ascender: number;
  descender: number;
  lineGap: number;
};

function tables(bytes: Uint8Array): Map<string, { offset: number; length: number }> {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const version = view.getUint32(0);
  if (version !== 0x00010000 && version !== 0x74727565) throw new Error("not a TrueType font");
  const count = view.getUint16(4);
  const found = new Map<string, { offset: number; length: number }>();
  for (let i = 0; i < count; i++) {
    const record = 12 + i * 16;
    const tag = String.fromCharCode(...bytes.subarray(record, record + 4));
    found.set(tag, { offset: view.getUint32(record + 8), length: view.getUint32(record + 12) });
  }
  return found;
}

function table(bytes: Uint8Array, all: ReturnType<typeof tables>, tag: string): DataView {
  const entry = all.get(tag);
  if (!entry) throw new Error(`the font has no ${tag} table`);
  return new DataView(bytes.buffer, bytes.byteOffset + entry.offset, entry.length);
}

/** A name from the name table, preferring Windows Unicode (3, 1, 0x409), then Macintosh Roman. */
function name(names: DataView, id: number): string {
  const count = names.getUint16(2);
  const storage = names.getUint16(4);
  let mac: string | undefined;
  for (let i = 0; i < count; i++) {
    const record = 6 + i * 12;
    const platform = names.getUint16(record);
    const encoding = names.getUint16(record + 2);
    const language = names.getUint16(record + 4);
    if (names.getUint16(record + 6) !== id) continue;
    const length = names.getUint16(record + 8);
    const offset = storage + names.getUint16(record + 10);
    if (platform === 3 && encoding === 1 && language === 0x409) {
      let text = "";
      for (let j = 0; j < length; j += 2) text += String.fromCharCode(names.getUint16(offset + j));
      return text;
    }
    if (platform === 1 && encoding === 0 && mac === undefined) {
      mac = "";
      for (let j = 0; j < length; j++) mac += String.fromCharCode(names.getUint8(offset + j));
    }
  }
  if (mac !== undefined) return mac;
  throw new Error(`the font has no name ${id}`);
}

export function readFont(bytes: Uint8Array): FontInfo {
  const all = tables(bytes);
  const names = table(bytes, all, "name");
  const head = table(bytes, all, "head");
  const hhea = table(bytes, all, "hhea");
  const os2 = table(bytes, all, "OS/2");
  let family: string;
  try {
    family = name(names, 16); // the typographic family, when the font has one
  } catch {
    family = name(names, 1);
  }
  return {
    postScriptName: name(names, 6),
    family,
    weight: os2.getUint16(4),
    unitsPerEm: head.getUint16(18),
    ascender: hhea.getInt16(4),
    descender: hhea.getInt16(6),
    lineGap: hhea.getInt16(8),
  };
}
