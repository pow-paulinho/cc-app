// Parses the CSS values tokens.json holds. Each value has one kind, read from its
// syntax; a value of any other syntax is an error, never a guess.

export type RGBA = { red: number; green: number; blue: number; alpha: number };
export type ShadowLayer = { x: number; y: number; blur: number; spread: number; color: RGBA; inset: boolean };
export type GradientStop = { color: RGBA; location: number };

export type Value =
  | { kind: "color"; color: RGBA }
  | { kind: "gradient"; angle: number; stops: GradientStop[] }
  | { kind: "length"; px: number }
  | { kind: "number"; value: number }
  | { kind: "duration"; seconds: number }
  | { kind: "easing"; x1: number; y1: number; x2: number; y2: number }
  | { kind: "shadow"; layers: ShadowLayer[] }
  | { kind: "family"; names: string[] };

export type Kind = Value["kind"];

/** A value or a var() reference to another token. */
export type Parsed = Value | { kind: "alias"; name: string };

export class CSSError extends Error {}

const NUMBER = String.raw`[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?`;
const whole = (pattern: string) => new RegExp(`^${pattern}$`);

/** Splits at `separator` where no parenthesis is open. */
export function splitTopLevel(text: string, separator: "," | " "): string[] {
  const parts: string[] = [];
  let depth = 0;
  let current = "";
  for (const char of text) {
    if (char === "(") depth++;
    if (char === ")") depth--;
    if (depth < 0) throw new CSSError(`unbalanced parentheses in "${text}"`);
    const splits = separator === " " ? /\s/.test(char) : char === separator;
    if (splits && depth === 0) {
      if (current.trim() !== "") parts.push(current.trim());
      current = "";
    } else {
      current += char;
    }
  }
  if (depth !== 0) throw new CSSError(`unbalanced parentheses in "${text}"`);
  if (current.trim() !== "") parts.push(current.trim());
  return parts;
}

function channel(text: string, value: string): number {
  if (!/^\d{1,3}$/.test(text)) throw new CSSError(`"${value}": a channel must be an integer from 0 to 255, not "${text}"`);
  const number = Number(text);
  if (number > 255) throw new CSSError(`"${value}": channel ${number} is over 255`);
  return number;
}

function alpha(text: string, value: string): number {
  const percent = whole(`(${NUMBER})%`).exec(text);
  const number = percent ? Number(percent[1]) / 100 : whole(NUMBER).test(text) ? Number(text) : NaN;
  if (!(number >= 0 && number <= 1)) throw new CSSError(`"${value}": alpha "${text}" is not between 0 and 1`);
  return number;
}

/** A colour in hex, rgb() or rgba(), in either the comma or the space syntax; null if the text is no colour. */
export function parseColor(text: string): RGBA | null {
  const value = text.trim();
  const hex = /^#([0-9a-fA-F]{3,4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.exec(value);
  if (hex) {
    let digits = hex[1]!;
    if (digits.length <= 4) digits = [...digits].map((d) => d + d).join("");
    const byte = (i: number) => parseInt(digits.slice(i, i + 2), 16);
    return { red: byte(0), green: byte(2), blue: byte(4), alpha: digits.length === 8 ? byte(6) / 255 : 1 };
  }
  const fn = /^(rgba?)\((.*)\)$/.exec(value);
  if (!fn) return null;
  const inside = fn[2]!.trim();
  let channels: string[];
  let alphaText: string | undefined;
  if (inside.includes(",")) {
    channels = inside.split(",").map((part) => part.trim());
    if (channels.length === 4) alphaText = channels.pop();
  } else {
    const [rgb, slash, ...rest] = inside.split("/");
    if (rest.length > 0) throw new CSSError(`"${value}" has more than one slash`);
    channels = rgb!.trim().split(/\s+/);
    alphaText = slash?.trim();
  }
  if (channels.length !== 3) throw new CSSError(`"${value}" does not have three channels`);
  return {
    red: channel(channels[0]!, value),
    green: channel(channels[1]!, value),
    blue: channel(channels[2]!, value),
    alpha: alphaText === undefined ? 1 : alpha(alphaText, value),
  };
}

function length(text: string): number | null {
  if (text === "0") return 0;
  const match = whole(`(${NUMBER})px`).exec(text);
  return match ? Number(match[1]) : null;
}

function shadowLayer(text: string, value: string): ShadowLayer {
  const parts = splitTopLevel(text, " ");
  let inset = false;
  let color: RGBA | null = null;
  const lengths: number[] = [];
  for (const part of parts) {
    if (part === "inset" && !inset) {
      inset = true;
      continue;
    }
    const px = length(part);
    if (px !== null && color === null) {
      lengths.push(px);
      continue;
    }
    const parsed = color === null ? parseColor(part) : null;
    if (!parsed) throw new CSSError(`"${value}": cannot read "${part}" in a shadow`);
    color = parsed;
  }
  if (lengths.length < 2 || lengths.length > 4) throw new CSSError(`"${value}": a shadow takes two to four lengths`);
  if (!color) throw new CSSError(`"${value}": a shadow needs its colour`);
  const [x, y, blur = 0, spread = 0] = lengths as [number, number, number?, number?];
  if (blur < 0) throw new CSSError(`"${value}": a shadow's blur cannot be negative`);
  return { x, y, blur, spread, color, inset };
}

function gradient(value: string): Value | null {
  const fn = /^linear-gradient\((.*)\)$/.exec(value);
  if (!fn) return null;
  const [direction, ...stopTexts] = splitTopLevel(fn[1]!, ",");
  const angle = whole(`(${NUMBER})deg`).exec(direction ?? "");
  if (!angle) throw new CSSError(`"${value}": generate.ts reads a gradient's direction only as an angle in deg`);
  if (stopTexts.length < 2) throw new CSSError(`"${value}": a gradient needs two stops`);
  const stops = stopTexts.map((stop) => {
    const [colorText, at, ...rest] = splitTopLevel(stop, " ");
    const color = parseColor(colorText ?? "");
    const location = at === undefined ? null : whole(`(${NUMBER})%`).exec(at);
    if (!color || !location || rest.length > 0) throw new CSSError(`"${value}": a stop must be a colour and a percentage`);
    return { color, location: Number(location[1]) / 100 };
  });
  return { kind: "gradient", angle: Number(angle[1]), stops };
}

function family(value: string): Value | null {
  const names = splitTopLevel(value, ",").map((name) => {
    const quoted = /^'([^']+)'$|^"([^"]+)"$/.exec(name);
    if (quoted) return quoted[1] ?? quoted[2]!;
    return /^-?[A-Za-z][A-Za-z0-9-]*$/.test(name) ? name : null;
  });
  if (names.length === 0 || names.some((name) => name === null)) return null;
  return { kind: "family", names: names as string[] };
}

/** Reads one value of tokens.json. */
export function parseValue(text: string): Parsed {
  const value = text.trim();
  const alias = /^var\(--([a-z0-9-]+)\)$/.exec(value);
  if (alias) return { kind: "alias", name: alias[1]! };
  const color = parseColor(value);
  if (color) return { kind: "color", color };
  const linear = gradient(value);
  if (linear) return linear;
  const easing = /^cubic-bezier\((.*)\)$/.exec(value);
  if (easing) {
    const points = easing[1]!.split(",").map((point) => point.trim());
    if (points.length !== 4 || !points.every((point) => whole(NUMBER).test(point))) {
      throw new CSSError(`"${value}": cubic-bezier takes four numbers`);
    }
    const [x1, y1, x2, y2] = points.map(Number) as [number, number, number, number];
    if (x1 < 0 || x1 > 1 || x2 < 0 || x2 > 1) throw new CSSError(`"${value}": a cubic-bezier's x values lie in 0...1`);
    return { kind: "easing", x1, y1, x2, y2 };
  }
  const duration = whole(`(${NUMBER})(ms|s)`).exec(value);
  if (duration) return { kind: "duration", seconds: Number(duration[1]) / (duration[2] === "ms" ? 1000 : 1) };
  // A bare 0 is a length in a shadow, but alone it could be a length or a number.
  if (value === "0") throw new CSSError(`"0" alone could be a length or a number`);
  const px = length(value);
  if (px !== null) return { kind: "length", px };
  if (whole(NUMBER).test(value)) return { kind: "number", value: Number(value) };
  const layers = splitTopLevel(value, ",");
  if (layers.length > 0 && layers.every((layer) => /\d(px)?\s/.test(`${layer} `) && /\(|#/.test(layer))) {
    return { kind: "shadow", layers: layers.map((layer) => shadowLayer(layer, value)) };
  }
  // One bare word is a keyword (none, transparent, ease, white), not a font stack: a stack
  // of one font quotes its name.
  const families = family(value);
  if (families && (families.names.length > 1 || /^['"]/.test(value))) return families;
  throw new CSSError(`generate.ts cannot read "${value}"`);
}
