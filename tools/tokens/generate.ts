// Writes the app's design tokens as Swift, from the design system's own files, which
// are copied byte for byte into vendor/ and never edited there.
//
//   bun tools/tokens/generate.ts           writes the Swift, and vendor/hugeicons/icons.json
//                                          from the pinned @iconify-json/hugeicons
//   bun tools/tokens/generate.ts --check   fails when a generated Swift file differs from what
//                                          this writes now, when a vendored file differs from its
//                                          record, or when a token is neither generated nor listed
//                                          in skip.json with a reason
//
// The generated Swift is committed, so building the app needs no bun. Run this after any
// change to vendor/, icons.txt, skip.json or this script, and commit what it writes.

import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { CSSError, type Kind, type Parsed, type RGBA, type Value, parseValue } from "./lib/css.ts";
import { type Art, type Element, type Paint, SVGError, readIconBody, readSVGFile } from "./lib/svg.ts";
import { doc, identifier, number, string } from "./lib/swift.ts";
import { type FontInfo, readFont } from "./lib/ttf.ts";

/** The repository this script lives in. */
export const REPOSITORY = join(import.meta.dir, "..", "..");
/** The installed icon set, pinned in package.json and bun.lock. */
export const HUGEICONS = join(import.meta.dir, "node_modules", "@iconify-json", "hugeicons");

const VENDOR = "vendor/design-system";
const ICON_VENDOR = "vendor/hugeicons";
const TOOLS = "tools/tokens";
const ICON_PACKAGE = "@iconify-json/hugeicons";
/** The folders this script owns: it writes every file in them, and --check fails on any other. */
export const GENERATED = ["app/Sources/CCTokens/Generated", "app/Sources/CCDesign/Generated"] as const;

/** A token group of tokens.json, in the order the file has them. */
const GROUPS = ["color", "gradient", "radius", "shadow", "space", "type", "motion", "layer"] as const;
type Group = (typeof GROUPS)[number];
/** What tokens.json holds besides its groups: read here, and never a token. */
const METADATA = ["name", "version", "meta"];
const COLLECTIONS = ["themes", "fonts", "typeStyles"];
/** Body text is set in --font-sans (tokens.css), so a type style that names no family uses it. */
const DEFAULT_FAMILY = "font-sans";
/** CC's weights stop at 600: ui-craft.md forbids 700 and up. */
const HEAVIEST_WEIGHT = 600;

/** Thrown with every reason generation cannot go on. */
export class Problems extends Error {
  constructor(readonly problems: string[]) {
    super(problems.join("\n"));
  }
}

const sha256 = (bytes: Uint8Array | string) => createHash("sha256").update(bytes).digest("hex");
const read = (root: string, path: string) => readFileSync(join(root, path));
const readText = (root: string, path: string) => readFileSync(join(root, path), "utf8");
const readJSON = (root: string, path: string) => JSON.parse(readText(root, path));
const unread = "Generate it (teach generate.ts) or list it in tools/tokens/skip.json with a reason";

// MARK: - skip.json

type SkipEntry = { group?: string; token?: string; typeStyle?: string; theme?: string; font?: string; reason?: string };
type Skips = { groups: Set<string>; tokens: Set<string>; typeStyles: Set<string>; themes: Set<string>; fonts: Set<string> };

function readSkips(root: string, problems: string[]): Skips {
  const skips: Skips = { groups: new Set(), tokens: new Set(), typeStyles: new Set(), themes: new Set(), fonts: new Set() };
  const file = readJSON(root, `${TOOLS}/skip.json`) as { skip?: SkipEntry[] };
  const keys: [keyof SkipEntry, keyof Skips][] = [
    ["group", "groups"],
    ["token", "tokens"],
    ["typeStyle", "typeStyles"],
    ["theme", "themes"],
    ["font", "fonts"],
  ];
  for (const entry of file.skip ?? []) {
    const named = keys.filter(([key]) => typeof entry[key] === "string");
    const extra = Object.keys(entry).filter((key) => key !== "reason" && !keys.some(([k]) => k === key));
    if (named.length !== 1 || extra.length > 0) {
      problems.push(`skip.json: ${JSON.stringify(entry)} must name one group, token, typeStyle, theme or font, and its reason`);
      continue;
    }
    const [key, kind] = named[0]!;
    const name = entry[key]!;
    if (typeof entry.reason !== "string" || entry.reason.trim().split(/\s+/).length < 3) {
      problems.push(`skip.json: ${key} ${name} needs a reason of a few words`);
    }
    if (skips[kind].has(name)) problems.push(`skip.json lists ${key} ${name} twice`);
    skips[kind].add(name);
  }
  return skips;
}

// MARK: - tokens.json

type TokenEntry = { name: string; value: string; dark?: string; usage?: string };
type ThemeEntry = { id: string; selector: string };
type FontEntry = { family: string; weight: number; file: string };
type StyleEntry = {
  class: string;
  size: string;
  lineHeight: string;
  weight: string;
  tracking?: string;
  color?: string;
  transform?: string;
  family?: string;
};

type Token = { group: Group; name: string; usage: string; light: Value; dark: Value; hasDark: boolean };
type FontFace = { entry: FontEntry; file: string; info: FontInfo };
type Style = {
  entry: StyleEntry;
  family: string;
  size: string;
  lineHeight: { token: string } | { multiple: number };
  weight: string;
  tracking: number;
  uppercase: boolean;
  color: string | null;
};

type Model = {
  commit: string;
  repository: string;
  name: string;
  version: number;
  synced: string;
  themes: ThemeEntry[];
  groups: Group[];
  tokens: Token[];
  fonts: FontFace[];
  styles: Style[];
  logos: { id: string; file: string; art: Art }[];
  icons: { name: string; art: Art }[];
  iconPackage: { name: string; version: string };
};

/** The kinds a value can have in each theme; the others must be the same in both. */
const THEMABLE: Kind[] = ["color", "gradient", "shadow"];

const FIELDS: Record<string, string[]> = {
  token: ["name", "value", "dark", "usage"],
  themes: ["id", "selector"],
  fonts: ["family", "weight", "file"],
  typeStyles: ["class", "size", "lineHeight", "weight", "tracking", "color", "transform", "family"],
};

function unknownFields(where: string, entry: object, allowed: string[], problems: string[]): void {
  for (const key of Object.keys(entry)) {
    if (!allowed.includes(key)) problems.push(`tokens.json: ${where} has a field ${key} that generate.ts does not read. ${unread}.`);
  }
}

function readTokens(root: string, skips: Skips, problems: string[]) {
  const file = readJSON(root, `${VENDOR}/tokens.json`) as Record<string, unknown>;
  const seen = new Map<string, { group: Group; entry: TokenEntry }>();
  const groups: Group[] = [];
  for (const key of Object.keys(file)) {
    if (METADATA.includes(key) || COLLECTIONS.includes(key) || skips.groups.has(key)) continue;
    if (!(GROUPS as readonly string[]).includes(key)) {
      problems.push(`tokens.json has a group ${key} that generate.ts does not generate. ${unread}.`);
      continue;
    }
    const group = key as Group;
    groups.push(group);
    for (const entry of file[key] as TokenEntry[]) {
      unknownFields(`${group}/${entry.name}`, entry, FIELDS.token!, problems);
      if (seen.has(entry.name)) problems.push(`tokens.json names ${entry.name} twice`);
      seen.set(entry.name, { group, entry });
    }
  }

  const resolve = (name: string, theme: "light" | "dark", chain: string[]): Value => {
    const found = seen.get(name);
    if (!found) throw new CSSError(`var(--${name}) names no token`);
    if (chain.includes(name)) throw new CSSError(`var() loops: ${[...chain, name].join(" → ")}`);
    const text = theme === "dark" ? (found.entry.dark ?? found.entry.value) : found.entry.value;
    const parsed: Parsed = parseValue(text);
    return parsed.kind === "alias" ? resolve(parsed.name, theme, [...chain, name]) : parsed;
  };

  const tokens: Token[] = [];
  for (const [name, { group, entry }] of seen) {
    if (skips.tokens.has(name)) continue;
    try {
      const light = resolve(name, "light", []);
      const dark = resolve(name, "dark", []);
      if (light.kind !== dark.kind) throw new CSSError(`its dark value is a ${dark.kind}, its light one a ${light.kind}`);
      // generate.ts writes the color group's tokens as colours, and its own enum CCColor;
      // anything else there would be written into a second enum CCColor.
      if (group === "color" && light.kind !== "color") throw new CSSError(`the color group holds colours, and this is a ${light.kind}`);
      if (!THEMABLE.includes(light.kind) && JSON.stringify(light) !== JSON.stringify(dark)) {
        throw new CSSError(`a ${light.kind} has one value for both themes in Swift, but this one has two`);
      }
      tokens.push({ group, name, usage: entry.usage ?? "", light, dark, hasDark: entry.dark !== undefined });
    } catch (error) {
      if (!(error instanceof CSSError)) throw error;
      problems.push(`tokens.json: ${group}/${name}: ${error.message}. ${unread}.`);
    }
  }
  for (const name of skips.tokens) {
    if (!seen.has(name)) problems.push(`skip.json lists token ${name}, which tokens.json does not have`);
  }
  for (const name of skips.groups) {
    if (!(name in file) || METADATA.includes(name)) problems.push(`skip.json lists group ${name}, which tokens.json does not have`);
  }
  return { file, tokens, groups, all: seen };
}

function readThemes(file: Record<string, unknown>, skips: Skips, problems: string[]): ThemeEntry[] {
  const themes = ((file.themes ?? []) as ThemeEntry[]).filter((theme) => {
    unknownFields(`themes/${theme.id}`, theme, FIELDS.themes!, problems);
    return !skips.themes.has(theme.id);
  });
  for (const id of skips.themes) {
    if (!((file.themes ?? []) as ThemeEntry[]).some((theme) => theme.id === id)) {
      problems.push(`skip.json lists theme ${id}, which tokens.json does not have`);
    }
  }
  const ids = themes.map((theme) => theme.id).join(", ");
  if (ids !== "light, dark") {
    problems.push(`tokens.json: generate.ts draws the themes light and dark, in that order, and tokens.json has ${ids}. ${unread}.`);
  }
  return themes;
}

function readFonts(root: string, file: Record<string, unknown>, skips: Skips, problems: string[]): FontFace[] {
  const faces: FontFace[] = [];
  const entries = (file.fonts ?? []) as FontEntry[];
  for (const entry of entries) {
    unknownFields(`fonts/${entry.file}`, entry, FIELDS.fonts!, problems);
    if (skips.fonts.has(entry.file)) continue;
    if (entry.weight > HEAVIEST_WEIGHT) {
      problems.push(`tokens.json: fonts/${entry.file} weighs ${entry.weight}, and ui-craft.md forbids 700 and up`);
      continue;
    }
    // tokens.json names the web's woff2; the app bundles the TTF of the same name.
    const ttf = entry.file.replace(/\.woff2$/, ".ttf");
    if (!existsSync(join(root, VENDOR, ttf))) {
      problems.push(`tokens.json: fonts/${entry.file}: ${VENDOR}/${ttf} is not vendored. ${unread}.`);
      continue;
    }
    const info = readFont(new Uint8Array(read(root, `${VENDOR}/${ttf}`)));
    if (info.family !== entry.family || info.weight !== entry.weight) {
      problems.push(`${VENDOR}/${ttf} is ${info.family} ${info.weight}, but tokens.json says ${entry.family} ${entry.weight}`);
    }
    faces.push({ entry, file: ttf, info });
  }
  for (const name of skips.fonts) {
    if (!entries.some((entry) => entry.file === name)) problems.push(`skip.json lists font ${name}, which tokens.json does not have`);
  }
  // The app bundles exactly these TTFs: a Bold or an ExtraBold must never come along.
  const fontsFolder = join(root, VENDOR, "fonts");
  const wanted = new Set(faces.map((face) => face.file.replace(/^fonts\//, "")));
  for (const name of existsSync(fontsFolder) ? readdirSync(fontsFolder) : []) {
    if (/\.(ttf|otf|woff2?)$/i.test(name) && !wanted.has(name)) {
      problems.push(`${VENDOR}/fonts/${name} is vendored, but no font of tokens.json is that file: remove it`);
    }
  }
  if (!existsSync(join(fontsFolder, "OFL-PlusJakartaSans.txt"))) {
    problems.push(`${VENDOR}/fonts/OFL-PlusJakartaSans.txt, the fonts' licence, is not vendored`);
  }
  return faces;
}

function readStyles(file: Record<string, unknown>, tokens: Token[], fonts: FontFace[], skips: Skips, problems: string[]): Style[] {
  const byName = new Map(tokens.map((token) => [token.name, token]));
  const styles: Style[] = [];
  const entries = (file.typeStyles ?? []) as StyleEntry[];
  for (const entry of entries) {
    unknownFields(`typeStyles/${entry.class}`, entry, FIELDS.typeStyles!, problems);
    if (skips.typeStyles.has(entry.class)) continue;
    const where = `tokens.json: typeStyles/${entry.class}`;
    const before = problems.length;
    const token = (name: string | undefined, kind: Kind, field: string) => {
      const found = name === undefined ? undefined : byName.get(name);
      if (!found || found.light.kind !== kind) {
        problems.push(`${where}: its ${field} ${name} is no ${kind} token that generate.ts generates. ${unread}.`);
      }
      return found;
    };
    const family = entry.family ?? DEFAULT_FAMILY;
    const familyToken = token(family, "family", "family");
    token(entry.size, "length", "size");
    const weight = token(entry.weight, "number", "weight");
    if (entry.color !== undefined) token(entry.color, "color", "color");
    let lineHeight: Style["lineHeight"] = { multiple: Number(entry.lineHeight) };
    if (byName.has(entry.lineHeight) || !/^\d*\.?\d+$/.test(entry.lineHeight)) {
      token(entry.lineHeight, "number", "lineHeight");
      lineHeight = { token: entry.lineHeight };
    }
    const tracking = entry.tracking === undefined ? "0em" : entry.tracking;
    if (!/^-?\d*\.?\d+em$/.test(tracking)) problems.push(`${where}: generate.ts reads tracking only in em, not ${tracking}. ${unread}.`);
    if (entry.transform !== undefined && entry.transform !== "uppercase") {
      problems.push(`${where}: generate.ts reads only the transform uppercase, not ${entry.transform}. ${unread}.`);
    }
    if (problems.length > before) continue;
    const weightValue = weight!.light.kind === "number" ? weight!.light.value : NaN;
    if (weightValue > HEAVIEST_WEIGHT) problems.push(`${where} weighs ${weightValue}, and ui-craft.md forbids 700 and up`);
    // A style set in a family the app bundles needs that family's face at its weight.
    const first = familyToken!.light.kind === "family" ? familyToken!.light.names[0] : undefined;
    const bundled = fonts.filter((face) => face.entry.family === first);
    if (bundled.length > 0 && !bundled.some((face) => face.entry.weight === weightValue)) {
      problems.push(`${where}: ${first} has no vendored face at ${weightValue}`);
    }
    styles.push({
      entry,
      family,
      size: entry.size,
      lineHeight,
      weight: entry.weight,
      tracking: Number(tracking.replace(/em$/, "")),
      uppercase: entry.transform === "uppercase",
      color: entry.color ?? null,
    });
  }
  for (const name of skips.typeStyles) {
    if (!entries.some((entry) => entry.class === name)) problems.push(`skip.json lists typeStyle ${name}, which tokens.json does not have`);
  }
  return styles;
}

// MARK: - Art: the logos and the icons

function readLogos(root: string, problems: string[]): Model["logos"] {
  const folder = join(root, VENDOR, "logos");
  if (!existsSync(folder)) return [];
  return readdirSync(folder)
    .filter((name) => name.endsWith(".svg"))
    .sort((a, b) => a.replace(/\.svg$/, "").localeCompare(b.replace(/\.svg$/, ""), "en"))
    .flatMap((name) => {
      try {
        const art = readSVGFile(readText(root, `${VENDOR}/logos/${name}`));
        return [{ id: name.replace(/\.svg$/, ""), file: `logos/${name}`, art }];
      } catch (error) {
        if (!(error instanceof SVGError)) throw error;
        problems.push(`${VENDOR}/logos/${name}: ${error.message}`);
        return [];
      }
    });
}

/** The names in icons.txt, in its order. */
export function readIconNames(root: string, problems: string[]): string[] {
  const names: string[] = [];
  for (const [index, raw] of readText(root, `${TOOLS}/icons.txt`).split("\n").entries()) {
    const line = raw.replace(/#.*/, "").trim();
    if (line === "") continue;
    if (!/^[a-z0-9]+(-[a-z0-9]+)*$/.test(line)) problems.push(`icons.txt:${index + 1}: "${line}" is no Hugeicons name`);
    else if (names.includes(line)) problems.push(`icons.txt:${index + 1}: ${line} is listed twice`);
    else names.push(line);
  }
  return names;
}

type IconSet = { prefix: string; width: number; height: number; icons: Record<string, { body: string }> };

/** icons.json, limited to icons.txt, as generate.ts writes it from the installed package. */
export function iconSubset(root: string, packageDir: string, problems: string[]): string | null {
  if (!existsSync(join(packageDir, "icons.json"))) {
    problems.push(`${ICON_PACKAGE} is not installed: run bun install --frozen-lockfile in ${TOOLS}`);
    return null;
  }
  const set = JSON.parse(readFileSync(join(packageDir, "icons.json"), "utf8")) as IconSet & {
    aliases?: Record<string, unknown>;
  };
  const subset: IconSet = { prefix: set.prefix, width: set.width, height: set.height, icons: {} };
  for (const name of readIconNames(root, problems)) {
    const icon = set.icons[name] as Record<string, unknown> | undefined;
    if (!icon) {
      const alias = set.aliases?.[name] ? " (an alias: list the icon it points to)" : "";
      problems.push(`icons.txt: ${ICON_PACKAGE} has no icon ${name}${alias}`);
      continue;
    }
    const extra = Object.keys(icon).filter((key) => key !== "body");
    if (extra.length > 0) problems.push(`icons.txt: ${name} sets ${extra.join(", ")}, which generate.ts does not read`);
    subset.icons[name] = { body: icon.body as string };
  }
  return `${JSON.stringify(subset, null, 2)}\n`;
}

function readIcons(root: string, problems: string[]): { icons: Model["icons"]; iconPackage: Model["iconPackage"] } {
  const record = readJSON(root, `${ICON_VENDOR}/PROVENANCE.json`) as { package: string; version: string };
  const set = readJSON(root, `${ICON_VENDOR}/icons.json`) as IconSet;
  const icons = Object.entries(set.icons).flatMap(([name, { body }]) => {
    try {
      return [{ name, art: readIconBody(body, set.width, set.height) }];
    } catch (error) {
      if (!(error instanceof SVGError)) throw error;
      problems.push(`${ICON_VENDOR}/icons.json: ${name}: ${error.message}`);
      return [];
    }
  });
  return { icons, iconPackage: { name: record.package, version: record.version } };
}

// MARK: - The model

export function readModel(root: string): Model {
  const problems: string[] = [];
  const skips = readSkips(root, problems);
  const provenance = readJSON(root, `${VENDOR}/PROVENANCE.json`) as { repository: string; commit: string };
  const { file, tokens, groups } = readTokens(root, skips, problems);
  const themes = readThemes(file, skips, problems);
  const fonts = readFonts(root, file, skips, problems);
  const styles = readStyles(file, tokens, fonts, skips, problems);
  const logos = readLogos(root, problems);
  const { icons, iconPackage } = readIcons(root, problems);
  if (file.version !== 1) problems.push(`tokens.json is version ${file.version}; generate.ts reads version 1`);
  if (problems.length > 0) throw new Problems(problems);
  return {
    commit: provenance.commit,
    repository: provenance.repository,
    name: String(file.name),
    version: Number(file.version),
    synced: String((file.meta as { synced?: string } | undefined)?.synced ?? ""),
    themes,
    groups,
    tokens,
    fonts,
    styles,
    logos,
    icons,
    iconPackage,
  };
}

// MARK: - Swift

/** The Swift type of each kind's value, and its enum. */
const KINDS: { kind: Kind; enumName: string; valueType: string; about: string }[] = [
  { kind: "color", enumName: "CCColorToken", valueType: "CCRGBA", about: "Colours, in sRGB with their alpha." },
  { kind: "gradient", enumName: "CCGradientToken", valueType: "CCLinearGradient", about: "Linear gradients." },
  { kind: "length", enumName: "CCLengthToken", valueType: "Double", about: "Lengths, in points: a CSS px is a point." },
  {
    kind: "number",
    enumName: "CCNumberToken",
    valueType: "Double",
    about: "Numbers without a unit: line heights, font weights, layers.",
  },
  { kind: "duration", enumName: "CCDurationToken", valueType: "Double", about: "Durations, in seconds." },
  { kind: "easing", enumName: "CCEasingToken", valueType: "CCCubicBezier", about: "Easing curves." },
  { kind: "shadow", enumName: "CCShadowToken", valueType: "[CCShadowLayer]", about: "Shadows, as CSS box-shadow layers." },
  { kind: "family", enumName: "CCFontFamilyToken", valueType: "[String]", about: "Font stacks, in CSS's order of preference." },
];

const rgba = (c: RGBA) =>
  `CCRGBA(red: ${c.red}, green: ${c.green}, blue: ${c.blue}, alpha: ${number(c.alpha)})`;

function literal(value: Value): string {
  switch (value.kind) {
    case "color":
      return rgba(value.color);
    case "gradient":
      return `CCLinearGradient(angle: ${number(value.angle)}, stops: [${value.stops
        .map((stop) => `CCGradientStop(color: ${rgba(stop.color)}, location: ${number(stop.location)})`)
        .join(", ")}])`;
    case "length":
      return number(value.px);
    case "number":
      return number(value.value);
    case "duration":
      return number(value.seconds);
    case "easing":
      return `CCCubicBezier(x1: ${number(value.x1)}, y1: ${number(value.y1)}, x2: ${number(value.x2)}, y2: ${number(value.y2)})`;
    case "shadow":
      return `[${value.layers
        .map(
          (layer) =>
            `CCShadowLayer(x: ${number(layer.x)}, y: ${number(layer.y)}, blur: ${number(layer.blur)}, spread: ${number(layer.spread)}, color: ${rgba(layer.color)}, inset: ${layer.inset})`,
        )
        .join(", ")}]`;
    case "family":
      return `[${value.names.map(string).join(", ")}]`;
  }
}

function header(model: Model, sources: string): string {
  return [
    "// GENERATED by tools/tokens/generate.ts. Do not edit: change its sources and run",
    "// `bun tools/tokens/generate.ts`. CI fails when this file differs from what that writes.",
    `// Sources: ${sources}.`,
    `// Design system: ${model.repository} at ${model.commit}.`,
    "",
  ].join("\n");
}

function swiftTokens(model: Model): string {
  const out: string[] = [header(model, "vendor/design-system/tokens.json")];
  out.push(
    "/// Where these tokens come from.",
    "public enum CCTokenSource {",
    "    /// The design system's repository, and the commit vendor/design-system was copied from.",
    `    public static let repository = ${string(model.repository)}`,
    `    public static let commit = ${string(model.commit)}`,
    "    /// tokens.json's name, version, and the day it was last synced with tokens.css.",
    `    public static let name = ${string(model.name)}`,
    `    public static let version = ${model.version}`,
    `    public static let synced = ${string(model.synced)}`,
    "}",
    "",
    "/// The design system's themes. Light is canonical.",
    "public enum CCTheme: String, CaseIterable, Sendable {",
  );
  for (const theme of model.themes) {
    out.push(`    /// The theme CSS selects with \`${theme.selector}\`.`, `    case ${identifier(theme.id)} = ${string(theme.id)}`);
  }
  out.push("}", "", "/// The groups of tokens.json.", "public enum CCTokenGroup: String, CaseIterable, Sendable {");
  for (const group of model.groups) out.push(`    case ${identifier(group)} = ${string(group)}`);
  out.push("}");

  for (const { kind, enumName, valueType, about } of KINDS) {
    const tokens = model.tokens.filter((token) => token.light.kind === kind);
    out.push("", `/// ${about}`, `public enum ${enumName}: String, CaseIterable, Sendable {`);
    for (const token of tokens) {
      if (token.usage) out.push(doc(token.usage, "    "));
      out.push(`    case ${identifier(token.name)} = ${string(token.name)}`);
    }
    out.push("", "    /// The group of tokens.json the token is in.", "    public var group: CCTokenGroup {", "        switch self {");
    for (const token of tokens) out.push(`        case .${identifier(token.name)}: .${identifier(token.group)}`);
    out.push("        }", "    }", "");
    out.push(
      "    /// The token's value in each theme, with every var() resolved. A token with no dark",
      "    /// value in tokens.json has its light one in both.",
      `    public var value: CCThemed<${valueType}> {`,
      "        switch self {",
    );
    for (const token of tokens) {
      out.push(`        case .${identifier(token.name)}:`, `            CCThemed(light: ${literal(token.light)}, dark: ${literal(token.dark)})`);
    }
    out.push("        }", "    }", "}");
  }
  return `${out.join("\n")}\n`;
}

function swiftType(model: Model): string {
  const out: string[] = [header(model, "vendor/design-system/tokens.json and fonts/")];
  out.push(
    "/// The faces the app bundles: the fonts of tokens.json, as the TTFs make-app.sh copies",
    "/// into Contents/Resources/Fonts. The raw value is the face's PostScript name, read from",
    "/// the TTF.",
    "public enum CCFontFace: String, CaseIterable, Sendable {",
  );
  for (const face of model.fonts) {
    out.push(
      `    /// ${face.entry.family} ${face.entry.weight}, from ${face.file}.`,
      `    case ${identifier(face.info.postScriptName)} = ${string(face.info.postScriptName)}`,
    );
  }
  const property = (name: string, type: string, about: string, value: (face: FontFace) => string) => {
    out.push("", `    /// ${about}`, `    public var ${name}: ${type} {`, "        switch self {");
    for (const face of model.fonts) out.push(`        case .${identifier(face.info.postScriptName)}: ${value(face)}`);
    out.push("        }", "    }");
  };
  out.push("", "    /// The name AppKit and Core Text find the face by.", "    public var postScriptName: String { rawValue }");
  property("family", "String", "The face's family.", (face) => string(face.entry.family));
  property("weight", "Int", "The face's weight, as CSS gives it: 400 is regular.", (face) => String(face.entry.weight));
  property("fileName", "String", "The TTF's name in Contents/Resources/Fonts.", (face) => string(face.file.replace(/^fonts\//, "")));
  property("webFile", "String", "The file tokens.json names, which the web loads.", (face) => string(face.entry.file));
  out.push("}", "");

  out.push("/// The type styles of tokens.json, the .t-* classes of tokens.css.", "public enum CCTypeStyleToken: String, CaseIterable, Sendable {");
  const styleCase = (style: Style) => identifier(style.entry.class.replace(/^t-/, ""));
  for (const style of model.styles) {
    const parts = [
      style.size,
      "token" in style.lineHeight ? style.lineHeight.token : `line height ${number(style.lineHeight.multiple)}`,
      style.weight,
      ...(style.tracking !== 0 ? [`tracking ${number(style.tracking)}em`] : []),
      ...(style.uppercase ? ["uppercase"] : []),
      ...(style.color ? [style.color] : []),
      ...(style.family !== DEFAULT_FAMILY ? [style.family] : []),
    ];
    out.push(`    /// \`.${style.entry.class}\`: ${parts.join(", ")}.`, `    case ${styleCase(style)} = ${string(style.entry.class)}`);
  }
  out.push("", "    /// What the style sets, by token.", "    public var style: CCTypeStyle {", "        switch self {");
  for (const style of model.styles) {
    const lineHeight =
      "token" in style.lineHeight ? `.token(.${identifier(style.lineHeight.token)})` : `.multiple(${number(style.lineHeight.multiple)})`;
    out.push(
      `        case .${styleCase(style)}:`,
      `            CCTypeStyle(family: .${identifier(style.family)}, size: .${identifier(style.size)}, lineHeight: ${lineHeight}, ` +
        `weight: .${identifier(style.weight)}, tracking: ${number(style.tracking)}, uppercase: ${style.uppercase}, ` +
        `color: ${style.color === null ? "nil" : `.${identifier(style.color)}`})`,
    );
  }
  out.push("        }", "    }", "}");
  return `${out.join("\n")}\n`;
}

function paint(paint: Paint): string {
  return paint.kind === "currentColor" ? ".currentColor" : `.color(${rgba(paint.color)})`;
}

function element(element: Element): string {
  const geometry =
    element.geometry.kind === "path"
      ? `.path(${string(element.geometry.d)})`
      : `.circle(cx: ${number(element.geometry.cx)}, cy: ${number(element.geometry.cy)}, r: ${number(element.geometry.r)})`;
  const fill = element.fill ? paint(element.fill) : "nil";
  const stroke = element.stroke
    ? `CCVectorStroke(paint: ${paint(element.stroke.paint)}, width: ${number(element.stroke.width)}, lineCap: .${element.stroke.lineCap}, lineJoin: .${element.stroke.lineJoin})`
    : "nil";
  return `CCVectorElement(geometry: ${geometry}, fill: ${fill}, stroke: ${stroke})`;
}

function artLiteral(art: Art, indent: string): string[] {
  return [
    `${indent}CCVectorArt(width: ${number(art.width)}, height: ${number(art.height)}, elements: [`,
    ...art.elements.map((e) => `${indent}    ${element(e)},`),
    `${indent}])`,
  ];
}

function swiftArt(model: Model): string {
  const out: string[] = [
    header(model, `vendor/design-system/logos/, and vendor/hugeicons/icons.json from ${model.iconPackage.name} ${model.iconPackage.version}`),
  ];
  out.push(
    "/// The logos, from the design system's own files. Their colours are the art's, never",
    "/// tokens: use another file for another ground, never a recoloured one.",
    "public enum CCLogo: String, CaseIterable, Sendable {",
  );
  for (const logo of model.logos) {
    out.push(`    /// ${logo.file}: ${logo.art.title ?? "no title"}.`, `    case ${identifier(logo.id.replace(/^commitcycle-/, ""))} = ${string(logo.id)}`);
  }
  out.push("", "    /// The file's <title>.", "    public var title: String {", "        switch self {");
  for (const logo of model.logos) out.push(`        case .${identifier(logo.id.replace(/^commitcycle-/, ""))}: ${string(logo.art.title ?? "")}`);
  out.push("        }", "    }", "", "    /// The drawing, element by element, as the file has it.", "    public var art: CCVectorArt {", "        switch self {");
  for (const logo of model.logos) {
    out.push(`        case .${identifier(logo.id.replace(/^commitcycle-/, ""))}:`, ...artLiteral(logo.art, "            "));
  }
  out.push("        }", "    }", "}", "");
  out.push(
    `/// The icons of tools/tokens/icons.txt: Hugeicons (MIT, vendor/hugeicons/LICENSE.md), from`,
    `/// ${model.iconPackage.name} ${model.iconPackage.version}. The raw value is the icon's name in the set.`,
    "public enum CCIcon: String, CaseIterable, Sendable {",
  );
  for (const icon of model.icons) out.push(`    case ${identifier(icon.name)} = ${string(icon.name)}`);
  out.push("", "    /// The drawing, element by element, as the set has it.", "    public var art: CCVectorArt {", "        switch self {");
  for (const icon of model.icons) out.push(`        case .${identifier(icon.name)}:`, ...artLiteral(icon.art, "            "));
  out.push("        }", "    }", "}");
  return `${out.join("\n")}\n`;
}

/** The SwiftUI and AppKit names of the tokens, one per token. */
function swiftDesign(model: Model): string {
  const out: string[] = [header(model, "vendor/design-system/tokens.json"), "import AppKit", "import CCTokens", "import SwiftUI", ""];
  const colors = model.tokens.filter((token) => token.light.kind === "color");
  const usage = (token: Token) => (token.usage ? [doc(token.usage, "    ")] : []);
  out.push("/// The colour tokens as SwiftUI colours, each drawn in its light or dark value as the", "/// appearance it is drawn in asks.", "public enum CCColor {");
  for (const token of colors) out.push(...usage(token), `    public static let ${identifier(token.name)} = Color.cc(.${identifier(token.name)})`);
  out.push("}", "", "/// The colour tokens as dynamic NSColors, for AppKit.", "public enum CCNSColor {");
  for (const token of colors) out.push(...usage(token), `    public static var ${identifier(token.name)}: NSColor { .cc(.${identifier(token.name)}) }`);
  out.push("}");
  const accessor: Partial<Record<Kind, (name: string) => string>> = {
    length: (name) => `public static let ${name} = CGFloat.cc(.${name})`,
    number: (name) => `public static let ${name} = Double.cc(.${name})`,
    duration: (name) => `public static let ${name} = TimeInterval.cc(.${name})`,
    easing: (name) => `public static let ${name} = CCEasingToken.${name}.value.light`,
    family: (name) => `public static let ${name} = CCFontFamilyToken.${name}.value.light`,
  };
  const as: Partial<Record<Kind, string>> = {
    length: "lengths in CGFloat points",
    number: "plain numbers",
    duration: "durations in seconds",
    easing: "easing curves",
    family: "font stacks",
  };
  for (const group of model.groups) {
    const tokens = model.tokens.filter((token) => token.group === group && accessor[token.light.kind]);
    if (tokens.length === 0) continue;
    const name = `CC${group.charAt(0).toUpperCase()}${group.slice(1)}`;
    const kinds = [...new Set(tokens.map((token) => as[token.light.kind]!))];
    const listed = kinds.length === 1 ? kinds[0] : `${kinds.slice(0, -1).join(", ")} and ${kinds.at(-1)}`;
    out.push("", `/// The ${group} group of tokens.json: ${listed}.`, `public enum ${name} {`);
    for (const token of tokens) out.push(...usage(token), `    ${accessor[token.light.kind]!(identifier(token.name))}`);
    out.push("}");
  }
  out.push("", "/// The type styles of tokens.json, resolved to fonts: `.ccTextStyle(.body)`.", "extension CCTextStyle {");
  for (const style of model.styles) {
    const name = identifier(style.entry.class.replace(/^t-/, ""));
    out.push(`    /// \`.${style.entry.class}\`.`, `    public static let ${name} = CCTextStyle(.${name})`);
  }
  out.push("}");
  return `${out.join("\n")}\n`;
}

/** Every file this script writes, by its path in the repository. */
export function generate(root: string): Map<string, string> {
  const model = readModel(root);
  return new Map([
    [`${GENERATED[0]}/Tokens.swift`, swiftTokens(model)],
    [`${GENERATED[0]}/Type.swift`, swiftType(model)],
    [`${GENERATED[0]}/Art.swift`, swiftArt(model)],
    [`${GENERATED[1]}/Design.swift`, swiftDesign(model)],
  ]);
}

// MARK: - Provenance

type Record_ = { files: Record<string, { sha256: string }> };

function listFiles(folder: string, prefix = ""): string[] {
  if (!existsSync(folder)) return [];
  return readdirSync(folder).flatMap((name) => {
    const path = join(folder, name);
    return statSync(path).isDirectory() ? listFiles(path, `${prefix}${name}/`) : [`${prefix}${name}`];
  });
}

/** Every way a vendored folder and its PROVENANCE.json disagree. */
function checkRecord(root: string, folder: string, problems: string[]): Record_ | null {
  const path = `${folder}/PROVENANCE.json`;
  if (!existsSync(join(root, path))) {
    problems.push(`${path} is missing`);
    return null;
  }
  const record = readJSON(root, path) as Record_;
  for (const [file, entry] of Object.entries(record.files ?? {})) {
    if (!existsSync(join(root, folder, file))) {
      problems.push(`${folder}/${file} is in PROVENANCE.json but not vendored`);
      continue;
    }
    const actual = sha256(read(root, `${folder}/${file}`));
    if (actual !== entry.sha256) problems.push(`${folder}/${file} has SHA-256 ${actual}, but PROVENANCE.json records ${entry.sha256}`);
  }
  for (const file of listFiles(join(root, folder))) {
    if (file !== "PROVENANCE.json" && !(file in (record.files ?? {}))) problems.push(`${folder}/${file} is vendored but not in PROVENANCE.json`);
  }
  return record;
}

/** The version and integrity bun.lock resolves for a package, read from its line. */
export function locked(lock: string, name: string): { version: string; integrity: string } | null {
  const escaped = name.replace(/[.*+?^${}()|[\]\\/]/g, "\\$&");
  const line = new RegExp(`^\\s*"${escaped}": \\["${escaped}@([^"]+)", .*"(sha512-[^"]+)"\\],?$`, "m").exec(lock);
  return line ? { version: line[1]!, integrity: line[2]! } : null;
}

export function checkProvenance(root: string, packageDir: string): string[] {
  const problems: string[] = [];
  const design = checkRecord(root, VENDOR, problems) as (Record_ & { repository?: string; commit?: string }) | null;
  if (design && (!/^[0-9a-f]{40}$/.test(design.commit ?? "") || !design.repository)) {
    problems.push(`${VENDOR}/PROVENANCE.json must name the repository and the full commit its files come from`);
  }
  const icons = checkRecord(root, ICON_VENDOR, problems) as (Record_ & { package?: string; version?: string; integrity?: string }) | null;
  if (!icons) return problems;
  const pinned = (readJSON(root, `${TOOLS}/package.json`).devDependencies ?? {})[ICON_PACKAGE];
  if (icons.package !== ICON_PACKAGE || pinned !== icons.version) {
    problems.push(`${ICON_VENDOR}/PROVENANCE.json records ${icons.package} ${icons.version}, but ${TOOLS}/package.json pins ${pinned}`);
  }
  const resolved = locked(readText(root, `${TOOLS}/bun.lock`), ICON_PACKAGE);
  if (!resolved || resolved.version !== icons.version || resolved.integrity !== icons.integrity) {
    problems.push(`${ICON_VENDOR}/PROVENANCE.json's integrity is not the one ${TOOLS}/bun.lock resolves for ${ICON_PACKAGE} ${icons.version}`);
  }
  const installed = existsSync(join(packageDir, "package.json")) ? JSON.parse(readFileSync(join(packageDir, "package.json"), "utf8")).version : null;
  if (installed !== icons.version) {
    problems.push(`${ICON_PACKAGE} ${installed ?? "is not"} installed, not ${icons.version}: run bun install --frozen-lockfile in ${TOOLS}`);
    return problems;
  }
  const subset = iconSubset(root, packageDir, problems);
  if (subset !== null && existsSync(join(root, ICON_VENDOR, "icons.json")) && readText(root, `${ICON_VENDOR}/icons.json`) !== subset) {
    problems.push(`${ICON_VENDOR}/icons.json differs from ${ICON_PACKAGE} ${icons.version} limited to icons.txt: run bun tools/tokens/generate.ts`);
  }
  return problems;
}

// MARK: - Check and write

/** Every reason the committed Swift and vendor/ disagree with what this script writes, or none. */
export function check(root: string, packageDir = HUGEICONS): string[] {
  const problems = checkProvenance(root, packageDir);
  let files: Map<string, string>;
  try {
    files = generate(root);
  } catch (error) {
    if (!(error instanceof Problems)) throw error;
    return [...problems, ...error.problems];
  }
  for (const [path, contents] of files) {
    if (!existsSync(join(root, path))) problems.push(`${path} is missing: run bun tools/tokens/generate.ts`);
    else if (readText(root, path) !== contents) problems.push(`${path} differs from what generate.ts writes now: run bun tools/tokens/generate.ts`);
  }
  for (const folder of GENERATED) {
    for (const file of listFiles(join(root, folder))) {
      if (!files.has(`${folder}/${file}`)) problems.push(`${folder}/${file} is not written by generate.ts: remove it`);
    }
  }
  return problems;
}

/** Writes vendor/hugeicons/icons.json and its record, then every Swift file. */
export function write(root: string, packageDir = HUGEICONS): string[] {
  const problems: string[] = [];
  const subset = iconSubset(root, packageDir, problems);
  if (subset === null || problems.length > 0) throw new Problems(problems);
  const recordPath = `${ICON_VENDOR}/PROVENANCE.json`;
  const old = readJSON(root, recordPath);
  const installed = JSON.parse(readFileSync(join(packageDir, "package.json"), "utf8")).version as string;
  const resolved = locked(readText(root, `${TOOLS}/bun.lock`), ICON_PACKAGE);
  if (!resolved || resolved.version !== installed) {
    throw new Problems([`${TOOLS}/bun.lock does not resolve ${ICON_PACKAGE} ${installed}: run bun install in ${TOOLS}`]);
  }
  const record = {
    about: old.about,
    package: ICON_PACKAGE,
    version: installed,
    integrity: resolved.integrity,
    files: { ...old.files, "icons.json": { ...old.files["icons.json"], sha256: sha256(subset) } },
  };
  writeFileSync(join(root, ICON_VENDOR, "icons.json"), subset);
  writeFileSync(join(root, recordPath), `${JSON.stringify(record, null, 2)}\n`);
  const files = generate(root);
  for (const folder of GENERATED) rmSync(join(root, folder), { recursive: true, force: true });
  for (const [path, contents] of files) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), contents);
  }
  return [...files.keys()];
}

if (import.meta.main) {
  try {
    if (process.argv.includes("--check")) {
      const problems = check(REPOSITORY);
      for (const problem of problems) console.error(problem);
      if (problems.length > 0) process.exit(1);
      console.log("The generated Swift is what generate.ts writes, vendor/ matches its records, and every token is generated or skipped with a reason.");
    } else {
      for (const path of write(REPOSITORY)) console.log(path);
    }
  } catch (error) {
    if (!(error instanceof Problems)) throw error;
    for (const problem of error.problems) console.error(problem);
    process.exit(1);
  }
}
