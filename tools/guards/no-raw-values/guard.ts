#!/usr/bin/env bun
// Fails on a design value typed into the app's Swift instead of taken from a token:
// a colour, a font size or system text style, a padding or spacing, a corner radius, a
// shadow or blur, an animation's duration, curve or spring; on an animation started
// anywhere but CCDesign's motion helper; and on the names of the old web kit (text-meta,
// night, night-wash), which the design system no longer has, as identifiers or as whole
// strings.
//
// It reads the code as text, not as Swift's compiler does: it catches the ways these
// values are written, in the calls and labels below, not every way a value can travel.
//
//   bun tools/guards/no-raw-values/guard.ts app/Sources
//
// It reads every .swift file under the folder, but none in the two folders that
// tools/tokens/generate.ts writes from the tokens, CCTokens/Generated and
// CCDesign/Generated. Comments and the insides of strings are not code: a number there is
// no value. A line that must keep a raw value says why, on the same line:
// `// no-raw-values: <the reason>`.

import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";

export type Rule = "colour" | "font-size" | "spacing" | "corner-radius" | "shadow" | "duration" | "animation" | "kit-name" | "waiver";

export type Finding = { file: string; line: number; rule: Rule; message: string; source: string };

/** The folders tools/tokens/generate.ts writes, under the folder the guard reads. */
export const GENERATED = [join("CCTokens", "Generated"), join("CCDesign", "Generated")];

/** The one file that may animate, under the folder the guard reads: CCDesign's motion helper. */
export const MOTION_HELPER = join("CCDesign", "Motion.swift");

const WAIVER = /\bno-raw-values:(.*)$/;

// MARK: - Reading Swift

type Lexed = {
  /** The file with comments and the insides of strings blanked, newlines kept. */
  code: string;
  /** The file with comments blanked and strings kept. */
  text: string;
  /** Each line's // comment, if it has one. */
  comments: string[];
};

/** A string literal's delimiters at `at`, if one opens there: its #s and its quote. */
const STRING_OPEN = /^(#*)("""|")/;

/** From a string's opening delimiter, the index just past its closing one. */
function stringEnd(source: string, at: number, hashes: string, quote: string): number {
  const close = quote + hashes;
  const escape = `\\${hashes}`;
  let j = at + hashes.length + quote.length;
  while (j < source.length && !source.startsWith(close, j)) {
    if (source.startsWith(`${escape}(`, j)) j = interpolationEnd(source, j + escape.length + 1);
    else if (source.startsWith(escape, j)) j += escape.length + 1;
    else j++;
  }
  return Math.min(source.length, j + close.length);
}

/** From just inside an interpolation's parenthesis, the index just past its partner. The
 *  strings inside are skipped whole, with their escapes and their own interpolations. */
function interpolationEnd(source: string, at: number): number {
  let depth = 1;
  let j = at;
  while (j < source.length) {
    const quote = STRING_OPEN.exec(source.slice(j, j + 8));
    if (quote) {
      j = stringEnd(source, j, quote[1], quote[2]);
      continue;
    }
    if (source[j] === "(") depth++;
    if (source[j] === ")" && --depth === 0) return j + 1;
    j++;
  }
  return source.length;
}

/** Blanks comments and string contents, keeping every offset and line where it was. */
export function lex(source: string): Lexed {
  let code = "";
  let text = "";
  const comments: string[] = [""];
  let i = 0;
  const blank = (count: number, keep?: string) => {
    for (let k = 0; k < count; k++) {
      const c = keep?.[k] ?? " ";
      const newline = keep?.[k] === "\n";
      code += newline ? "\n" : " ";
      text += newline ? "\n" : keep !== undefined ? c : " ";
      if (newline) comments.push("");
    }
  };
  const copy = (c: string) => {
    code += c;
    text += c;
    if (c === "\n") comments.push("");
  };
  // A string from i: its quotes kept, its contents blanked in `code` and kept in `text`.
  const string = (hashes: string, quote: string) => {
    const close = quote + hashes;
    const escape = `\\${hashes}`;
    const open = hashes + quote;
    code += open;
    text += open;
    i += open.length;
    while (i < source.length && !source.startsWith(close, i)) {
      if (source.startsWith(`${escape}(`, i)) {
        // An interpolation: skip to its closing parenthesis, strings inside included.
        const j = interpolationEnd(source, i + escape.length + 1);
        blank(j - i, source.slice(i, j));
        i = j;
      } else if (source.startsWith(escape, i)) {
        blank(escape.length + 1, source.slice(i, i + escape.length + 1));
        i += escape.length + 1;
      } else {
        blank(1, source[i]);
        i++;
      }
    }
    code += close;
    text += close;
    i += close.length;
  };
  let depth = 0;
  while (i < source.length) {
    if (depth > 0) {
      // Inside a block comment, which Swift lets nest.
      if (source.startsWith("/*", i)) {
        depth++;
        blank(2);
        i += 2;
      } else if (source.startsWith("*/", i)) {
        depth--;
        blank(2);
        i += 2;
      } else {
        if (source[i] === "\n") copy("\n");
        else blank(1);
        i++;
      }
      continue;
    }
    if (source.startsWith("//", i)) {
      const end = source.indexOf("\n", i);
      const stop = end === -1 ? source.length : end;
      comments[comments.length - 1] += source.slice(i + 2, stop);
      blank(stop - i);
      i = stop;
      continue;
    }
    if (source.startsWith("/*", i)) {
      depth = 1;
      blank(2);
      i += 2;
      continue;
    }
    const quote = STRING_OPEN.exec(source.slice(i, i + 8));
    if (quote) {
      string(quote[1], quote[2]);
      continue;
    }
    copy(source[i]);
    i++;
  }
  return { code, text, comments };
}

// MARK: - What a raw value is

/** A number written out, other than zero: decimal, or hexadecimal, binary or octal. */
const NUMBER = /(?<![\w.$])(?:0x[\dA-Fa-f][\dA-Fa-f_]*|0b[01][01_]*|0o[0-7][0-7_]*|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?)(?![\w.])/g;

export function rawNumbers(expression: string): string[] {
  return [...expression.matchAll(NUMBER)].map((m) => m[0]).filter((n) => Number(n.replaceAll("_", "")) !== 0);
}

/** The text from an opening parenthesis to its partner, without them. */
function balanced(code: string, open: number): string {
  let depth = 0;
  for (let j = open; j < code.length; j++) {
    if (code[j] === "(" || code[j] === "[") depth++;
    if (code[j] === ")" || code[j] === "]") depth--;
    if (depth === 0) return code.slice(open + 1, j);
  }
  return code.slice(open + 1);
}

/** The argument after a label, to the next comma or closing parenthesis at its level. It
 *  may start on the next line. */
function argument(code: string, start: number): string {
  let depth = 0;
  let first = start;
  while (first < code.length && /\s/.test(code[first]!)) first++;
  for (let j = first; j < code.length; j++) {
    const c = code[j];
    if (c === "(" || c === "[" || c === "{") depth++;
    if (c === ")" || c === "]" || c === "}") {
      if (depth === 0) return code.slice(start, j);
      depth--;
    }
    if ((c === "," || c === "\n") && depth === 0) return code.slice(start, j);
  }
  return code.slice(start);
}

// MARK: - The rules

type Hit = { offset: number; rule: Rule; message: string };

const SWIFTUI_COLORS = "red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|white|gray|black|primary|secondary|tertiary|quaternary";
/** SwiftUI's colours that are not also colour tokens' names: after `color:`, `.primary` can be a CCColorToken. */
const SWIFTUI_ONLY_COLORS = SWIFTUI_COLORS.split("|").filter((name) => !["primary", "secondary"].includes(name)).join("|");
const TEXT_STYLES = "largeTitle|title|title2|title3|headline|subheadline|body|callout|caption|caption2|footnote";

/** A call of one of these names, with a dot or on an implicit self, but not its declaration. */
const call = (names: string) => new RegExp(`(?<!\\bfunc\\s+)\\b(?:${names})\\s*\\(`, "g");

/** Calls whose arguments, or with `first` only the first, must hold no raw number. */
const CALLS: { rule: Rule; head: RegExp; message: string; when?: RegExp; first?: true }[] = [
  { rule: "spacing", head: call("padding|safeAreaPadding|scenePadding"), message: "a padding that is not a space token (CCSpace)" },
  { rule: "spacing", head: call("lineSpacing"), message: "a line spacing that is not from a type style (CCTextStyle)" },
  { rule: "spacing", head: /\b(?:NS)?(?:Directional)?EdgeInsets\s*\(/g, message: "insets that are not space tokens (CCSpace)" },
  { rule: "corner-radius", head: call("cornerRadius"), message: "a corner radius that is not a radius token (CCRadius)" },
  { rule: "font-size", head: /\.system\s*\(/g, message: "a font size that is not a type token (CCTextStyle)", when: /\bsize\s*:/ },
  { rule: "font-size", head: /\.custom\s*\(/g, message: "a font size that is not a type token (CCTextStyle)", when: /\b(?:size|fixedSize)\s*:/ },
  { rule: "font-size", head: /\bNSFont\s*\(/g, message: "a font size that is not a type token (CCTextStyle)", when: /\bsize\s*:/ },
  {
    rule: "font-size",
    head: /\b(?:systemFont|boldSystemFont|monospacedSystemFont|monospacedDigitSystemFont|labelFont|messageFont|menuFont|menuBarFont|titleBarFont|toolTipsFont|paletteFont|controlContentFont|userFont|userFixedPitchFont)\s*\(/g,
    message: "a font size that is not a type token (CCTextStyle)",
  },
  { rule: "font-size", head: call("withSize"), message: "a font size that is not a type token (CCTextStyle)" },
  {
    rule: "colour",
    head: /\b(?:Color|NSColor|CGColor|CIColor|CCRGBA)(?:\.init)?\s*\(/g,
    message: "a colour that is not a colour token (CCColor, CCNSColor)",
    when: /\b(?:red|green|blue|white|gray|hue|srgbRed|calibratedRed|deviceRed|displayP3Red|calibratedWhite|deviceWhite|genericGamma22White|calibratedHue|deviceHue|cyan|deviceCyan|components)\s*:/,
  },
  { rule: "shadow", head: call("shadow|blur"), message: "a shadow or blur that is not a shadow or layer token (CCShadow, CCLayer)" },
  {
    rule: "duration",
    head: /\.(?:spring|interactiveSpring|interpolatingSpring|smooth|snappy|bouncy|timingCurve)\s*\(|\b(?:Spring|CAMediaTimingFunction)\s*\(/g,
    message: "an animation timing that is not a motion token (CCMotion)",
  },
  { rule: "duration", head: /\.delay\s*\(\s*(?=[-+]?\d)/g, message: "an animation delay that is not a duration token (CCMotion)", first: true },
  { rule: "duration", head: call("setAnimationDuration"), message: "a duration that is not a duration token (CCMotion)" },
];

/** Labelled arguments and properties that must hold no raw number. */
const LABELS: { rule: Rule; label: RegExp; message: string }[] = [
  {
    rule: "spacing",
    label: /\b(?:spacing|minLength|horizontalSpacing|verticalSpacing|padding|constant)\s*:/g,
    message: "a spacing that is not a space token (CCSpace)",
  },
  {
    rule: "spacing",
    label: /\.(?:spacing|edgeInsets|contentInsets|lineSpacing|paragraphSpacing)\s*=(?!=)/g,
    message: "a spacing that is not a space token (CCSpace)",
  },
  {
    rule: "corner-radius",
    label: /\b(?:cornerRadius|xRadius|yRadius|topLeadingRadius|topTrailingRadius|bottomLeadingRadius|bottomTrailingRadius|cornerSize|cornerWidth|cornerHeight)\s*:/g,
    message: "a corner radius that is not a radius token (CCRadius)",
  },
  { rule: "corner-radius", label: /\.cornerRadius\s*=(?!=)/g, message: "a corner radius that is not a radius token (CCRadius)" },
  { rule: "duration", label: /\b(?:duration|animationDuration)\s*:/g, message: "a duration that is not a duration token (CCMotion)" },
  { rule: "duration", label: /\.(?:duration|animationDuration)\s*=(?!=)/g, message: "a duration that is not a duration token (CCMotion)" },
  { rule: "font-size", label: /\bpointSize\s*[:=](?!=)/g, message: "a font size that is not a type token (CCTextStyle)" },
  {
    rule: "shadow",
    label: /\.(?:shadowRadius|shadowOpacity|shadowOffset|shadowBlurRadius)\s*=(?!=)/g,
    message: "a shadow that is not a shadow token (CCShadow)",
  },
];

/** Patterns that are wrong wherever they are, in the code. */
const PATTERNS: { rule: Rule; pattern: RegExp; message: string }[] = [
  { rule: "colour", pattern: /#colorLiteral\s*\(/g, message: "a colour literal: use a colour token (CCColor, CCNSColor)" },
  { rule: "colour", pattern: /\b0x[0-9A-Fa-f]{6}(?:[0-9A-Fa-f]{2})?\b/g, message: "a hex colour: use a colour token (CCColor, CCNSColor)" },
  {
    rule: "colour",
    // Color.clear is no colour: it draws nothing.
    pattern: /\b(?:Color|NSColor|CGColor|CIColor)\.(?!cc\b|init\b|clear\b)[a-z]\w*/g,
    message: "a system colour: use a colour token (CCColor, CCNSColor)",
  },
  {
    rule: "colour",
    pattern: new RegExp(
      `(?<!\\bfunc\\s+)\\b(?:foregroundColor|foregroundStyle|tint|accentColor|fill|stroke|strokeBorder|background|border|overlay)\\s*\\(\\s*\\.(?:${SWIFTUI_COLORS})\\b` +
        `|\\bcolor\\s*:\\s*\\.(?:${SWIFTUI_ONLY_COLORS})\\b` +
        `|\\bcolors\\s*:\\s*\\[(?:[^\\]]*?,)?\\s*\\.(?:${SWIFTUI_COLORS})\\b`,
      "g",
    ),
    message: "a system colour: use a colour token (CCColor, CCNSColor)",
  },
  {
    rule: "colour",
    pattern: /\b(?:Color|NSColor)\s*\(\s*(?:nsColor\s*:\s*)?\.(?!cc\b|sRGB\b|sRGBLinear\b|displayP3\b)[a-z]\w*/g,
    message: "a system colour: use a colour token (CCColor, CCNSColor)",
  },
  { rule: "colour", pattern: /\b(?:NS)?Color\s*\(\s*(?:named\s*:|")/g, message: "a catalogue colour: use a colour token (CCColor, CCNSColor)" },
  {
    rule: "font-size",
    pattern: new RegExp(`(?:(?:\\.font\\s*\\(\\s*|\\bFont)\\.|\\.system\\s*\\(\\s*\\.)(?:${TEXT_STYLES})\\b|\\bpreferredFont\\s*\\(\\s*forTextStyle\\b`, "g"),
    message: "a system text style: use a type style (CCTextStyle)",
  },
];

const ANIMATION = new RegExp(
  [
    "(?<!\\bfunc\\s+)\\banimation\\s*\\(",
    "\\.animation\\s*=(?!=)",
    "\\bwithAnimation\\b",
    "\\bwithTransaction\\b",
    "\\bTransaction\\s*\\(\\s*animation\\b",
    "\\.transaction\\s*[({]",
    "\\b(?:phaseAnimator|keyframeAnimator|PhaseAnimator|KeyframeAnimator)\\b",
    "\\bNSAnimationContext\\b",
    "\\bCATransaction\\b",
    "\\.animator\\s*\\(\\s*\\)",
  ].join("|"),
  "g",
);

/** The old kit's names: as identifiers in any case and separator, or as a whole string. */
const KIT_NAME = /\b(?:text[-_]?meta|night(?:[-_]?wash)?)\b/gi;
const KIT_STRING = /"(?:--|var\(--)?(?:text-meta|night(?:-wash)?)\)?"/g;

function hits(lexed: Lexed, motionHelper: boolean): Hit[] {
  const { code, text } = lexed;
  const found: Hit[] = [];
  for (const call of CALLS) {
    for (const m of code.matchAll(call.head)) {
      const open = (m.index ?? 0) + m[0].lastIndexOf("(");
      const args = call.first ? argument(code, (m.index ?? 0) + m[0].length) : balanced(code, open);
      if (call.when && !call.when.test(args)) continue;
      const numbers = rawNumbers(args);
      if (numbers.length > 0) found.push({ offset: m.index ?? 0, rule: call.rule, message: `${call.message}: ${numbers.join(", ")}` });
    }
  }
  for (const label of LABELS) {
    for (const m of code.matchAll(label.label)) {
      const numbers = rawNumbers(argument(code, (m.index ?? 0) + m[0].length));
      if (numbers.length > 0) found.push({ offset: m.index ?? 0, rule: label.rule, message: `${label.message}: ${numbers.join(", ")}` });
    }
  }
  for (const pattern of PATTERNS) {
    for (const m of code.matchAll(pattern.pattern)) found.push({ offset: m.index ?? 0, rule: pattern.rule, message: `${pattern.message}: ${m[0].trim()}` });
  }
  for (const m of text.matchAll(/"#(?:[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})"/g)) {
    found.push({ offset: m.index ?? 0, rule: "colour", message: `a hex colour: use a colour token (CCColor, CCNSColor): ${m[0]}` });
  }
  if (!motionHelper) {
    for (const m of code.matchAll(ANIMATION)) {
      found.push({ offset: m.index ?? 0, rule: "animation", message: `an animation outside the motion helper: use CCMotion.perform or .ccAnimation: ${m[0]}` });
    }
  }
  for (const m of [...code.matchAll(KIT_NAME), ...text.matchAll(KIT_STRING)]) {
    found.push({ offset: m.index ?? 0, rule: "kit-name", message: `${m[0]} is a name of the old kit, which the design system no longer has` });
  }
  return found;
}

// MARK: - Files

/** The findings in one file's source, waivers applied. `motionHelper`: the file is the
 *  motion helper, which may animate. */
export function scanSource(file: string, source: string, motionHelper = false): Finding[] {
  const lexed = lex(source);
  const lines = source.split("\n");
  const starts = [0];
  for (let i = 0; i < source.length; i++) if (source[i] === "\n") starts.push(i + 1);
  const lineOf = (offset: number) => {
    let low = 0;
    let high = starts.length - 1;
    while (low < high) {
      const middle = (low + high + 1) >> 1;
      if (starts[middle] <= offset) low = middle;
      else high = middle - 1;
    }
    return low;
  };
  const findings: Finding[] = [];
  const seen = new Set<string>();
  for (const hit of hits(lexed, motionHelper).sort((a, b) => a.offset - b.offset)) {
    const index = lineOf(hit.offset);
    const waiver = WAIVER.exec(lexed.comments[index] ?? "");
    if (waiver && waiver[1].trim().split(/\s+/).filter(Boolean).length >= 3) continue;
    // One finding of a kind per line.
    const key = `${index}:${hit.rule}`;
    if (seen.has(key)) continue;
    seen.add(key);
    findings.push({ file, line: index + 1, rule: hit.rule, message: hit.message, source: lines[index].trim() });
  }
  // A waiver must say why: at least three words.
  lexed.comments.forEach((comment, index) => {
    const waiver = WAIVER.exec(comment);
    if (waiver && waiver[1].trim().split(/\s+/).filter(Boolean).length < 3) {
      findings.push({ file, line: index + 1, rule: "waiver", message: "a waiver needs a reason of three words or more, on its line", source: lines[index].trim() });
    }
  });
  return findings.sort((a, b) => a.line - b.line);
}

/** Every .swift file under a folder, none in the folders generate.ts writes. */
export function swiftFiles(root: string): string[] {
  const files: string[] = [];
  const walk = (folder: string) => {
    for (const name of readdirSync(folder).sort()) {
      const path = join(folder, name);
      if (statSync(path).isDirectory()) {
        if (!GENERATED.includes(relative(root, path))) walk(path);
      } else if (name.endsWith(".swift")) {
        files.push(path);
      }
    }
  };
  walk(root);
  return files;
}

export function scan(root: string, base = process.cwd()): { files: number; findings: Finding[] } {
  const files = swiftFiles(root);
  const findings = files.flatMap((path) =>
    scanSource(relative(base, path), readFileSync(path, "utf8"), relative(root, path) === MOTION_HELPER),
  );
  return { files: files.length, findings };
}

if (import.meta.main) {
  const root = process.argv[2];
  if (!root) {
    console.error("usage: bun tools/guards/no-raw-values/guard.ts <folder of Swift sources>");
    process.exit(2);
  }
  const { files, findings } = scan(root);
  if (files === 0) {
    console.error(`no-raw-values: no Swift files under ${root}`);
    process.exit(2);
  }
  for (const finding of findings) {
    console.error(`${finding.file}:${finding.line}: ${finding.rule}: ${finding.message}\n    ${finding.source}`);
  }
  if (findings.length > 0) {
    console.error(
      `\nno-raw-values: ${findings.length} raw value(s). Take each from a token (CCDesign), or keep it with ` +
        "`// no-raw-values: <the reason>` on its line.",
    );
    process.exit(1);
  }
  console.log(`no-raw-values: ${files} Swift files under ${root}, outside the generated folders, take every value from a token.`);
}
