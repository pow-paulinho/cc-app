// Small helpers that write Swift source: identifiers, literals and doc comments.

const KEYWORDS = new Set(
  (
    "associatedtype class deinit enum extension fileprivate func import init inout internal let open " +
    "operator private precedencegroup protocol public rethrows static struct subscript typealias var break " +
    "case catch continue default defer do else fallthrough for guard if in repeat return throw switch where " +
    "while Any as await false is nil self Self super throws true try"
  ).split(" "),
);

/** "bg-elev-1" → bgElev1, "PlusJakartaSans-Light" → plusJakartaSansLight. */
export function identifier(name: string): string {
  const words = name.split(/[^A-Za-z0-9]+/).filter((word) => word !== "");
  if (words.length === 0) throw new Error(`"${name}" gives no Swift identifier`);
  const joined = words
    .map((word, i) => (i === 0 ? word.charAt(0).toLowerCase() + word.slice(1) : word.charAt(0).toUpperCase() + word.slice(1)))
    .join("");
  if (/^\d/.test(joined)) throw new Error(`"${name}" gives a Swift identifier that starts with a digit`);
  return KEYWORDS.has(joined) ? `\`${joined}\`` : joined;
}

/** A Swift string literal. */
export function string(text: string): string {
  let out = '"';
  for (const char of text) {
    const code = char.codePointAt(0)!;
    if (char === "\\") out += "\\\\";
    else if (char === '"') out += '\\"';
    else if (char === "\n") out += "\\n";
    else if (char === "\r") out += "\\r";
    else if (char === "\t") out += "\\t";
    else if (code < 0x20 || code === 0x7f) out += `\\u{${code.toString(16)}}`;
    else out += char;
  }
  return out + '"';
}

/** A number as Swift reads it back to the same Double: the shortest form that round-trips. */
export function number(value: number): string {
  if (!Number.isFinite(value)) throw new Error(`${value} is not a finite number`);
  return Object.is(value, -0) ? "0" : String(value);
}

/** A doc comment, one /// line per line of text. */
export function doc(text: string, indent: string): string {
  return text
    .trim()
    .split("\n")
    .map((line) => `${indent}/// ${line.trim()}`.trimEnd())
    .join("\n");
}
