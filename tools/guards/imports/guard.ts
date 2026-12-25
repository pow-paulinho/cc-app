#!/usr/bin/env bun
// Fails when a Swift file names a type that one of the package's own modules declares, and
// does not import that module. Nothing on Linux compiles the targets the manifest declares on
// macOS only (CCDesign, CCForMacUI, CCForMac, RenderScreens and their tests), so a missing
// import there was found only by the first build on the Mac (CC-25). This finds it on Linux.
//
//   bun tools/guards/imports/guard.ts app
//
// It reads the package's manifest for its targets, each one's folder and dependencies,
// whichever platform declares them, and every Swift file in those folders. For each module it
// lists the types declared at the top level of its files (struct, class, enum, protocol,
// actor and typealias, and a C target's Objective-C interfaces) that another module can see:
// public, package and open ones, and internal ones in a target that imports the module with
// @testable. A file fails when it names one of them outside comments and strings and does not
// import the module that declares it, directly or through a module that re-exports it with
// @_exported.
//
// It reads the code as text, not as Swift's compiler does. A name the file's own module
// declares, a generic parameter, or a type declared in an enclosing scope or nested in the type
// being extended is the file's own. A name after a dot is a member, not a type, unless what
// comes before the dot is one of the package's modules. A name more than one module declares
// needs any one of them. A name none of the package's modules declares (Foundation's, AppKit's,
// SwiftUI's) is not this guard's to check, and neither is an #if: every import counts, whatever
// it is conditioned on.
//
// Exits 0 when every file imports what it names, 1 on a missing import, and 2 on a usage error
// or a manifest or source it cannot read.

import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";

/** A manifest or a source the guard cannot read: exit 2, not a finding. */
export class ParseError extends Error {}

// MARK: - Reading Swift

/** Where a string literal opens: its #s and its quote. */
const STRING_OPEN = /(#*)("""|")/y;
/** Where an extended regex literal opens: #/ with one or more #s. */
const REGEX_OPEN = /(#+)\//y;

/** The line `at` is on, counted from 1. */
function lineOf(source: string, at: number): number {
  let line = 1;
  for (let k = 0; k < at && k < source.length; k++) if (source[k] === "\n") line++;
  return line;
}

/**
 * The source with comments and the text of its string and regex literals blanked, every offset
 * and newline kept where it was. What an interpolation holds is code, and stays code: a type
 * named in `\(…)` is named. With `keepStrings`, only comments are blanked.
 */
export function lex(source: string, file = "<source>", keepStrings = false): string {
  const out: string[] = source.split("");
  let i = 0;
  const blank = (count: number) => {
    for (const end = Math.min(source.length, i + count); i < end; i++) if (out[i] !== "\n") out[i] = " ";
  };
  // A literal's text: blanked, or kept where the caller reads strings, as a manifest's names.
  const literal = (count: number) => {
    if (keepStrings) i = Math.min(source.length, i + count);
    else blank(count);
  };
  const fail = (what: string, at: number): never => {
    throw new ParseError(`${file}:${lineOf(source, at)}: ${what} that does not close`);
  };

  // Block comments, which Swift lets nest.
  const comment = () => {
    const start = i;
    let depth = 0;
    while (i < source.length) {
      if (source.startsWith("/*", i)) {
        depth++;
        blank(2);
      } else if (source.startsWith("*/", i)) {
        depth--;
        blank(2);
        if (depth === 0) return;
      } else blank(1);
    }
    fail("a block comment", start);
  };

  const string = (hashes: string, quote: string) => {
    const start = i;
    const close = quote + hashes;
    const escape = `\\${hashes}`;
    const multiline = quote === '"""';
    literal(hashes.length + quote.length);
    while (i < source.length) {
      if (source.startsWith(close, i)) {
        literal(close.length);
        return;
      }
      if (!multiline && source[i] === "\n") break;
      if (source.startsWith(`${escape}(`, i)) {
        literal(escape.length + 1);
        code(true);
        literal(1);
      } else if (source.startsWith(escape, i)) literal(escape.length + 1);
      else literal(1);
    }
    fail("a string", start);
  };

  const regex = (hashes: string) => {
    const start = i;
    const close = `/${hashes}`;
    literal(hashes.length + 1);
    while (i < source.length) {
      if (source.startsWith(close, i)) {
        literal(close.length);
        return;
      }
      if (source[i] === "\\") literal(2);
      else literal(1);
    }
    fail("a regex literal", start);
  };

  // Code, to the end of the source or, in an interpolation, to the parenthesis that closes it.
  function code(interpolation: boolean) {
    const start = i;
    let depth = 0;
    while (i < source.length) {
      if (source.startsWith("//", i)) {
        const end = source.indexOf("\n", i);
        blank((end === -1 ? source.length : end) - i);
        continue;
      }
      if (source.startsWith("/*", i)) {
        comment();
        continue;
      }
      STRING_OPEN.lastIndex = i;
      const quote = STRING_OPEN.exec(source);
      if (quote) {
        string(quote[1]!, quote[2]!);
        continue;
      }
      REGEX_OPEN.lastIndex = i;
      const slash = REGEX_OPEN.exec(source);
      if (slash) {
        regex(slash[1]!);
        continue;
      }
      if (interpolation) {
        if (source[i] === "(") depth++;
        else if (source[i] === ")" && depth-- === 0) return;
      }
      i++;
    }
    if (interpolation) fail("an interpolation", start);
  }

  code(false);
  return out.join("");
}

export type Token = { text: string; at: number; line: number; name: boolean };

const IDENTIFIER = /[\p{L}_][\p{L}\p{N}_]*/uy;
const BACKTICKED = /`([^`\n]+)`/y;
const DOLLAR = /\$[\p{L}\p{N}_]*/uy;
const NUMBER = /\d[\p{L}\p{N}_]*(?:\.\d[\p{L}\p{N}_]*)*/uy;

/** The lexed code's names and punctuation, one character a token, each with its line. */
export function tokens(code: string): Token[] {
  const out: Token[] = [];
  let line = 1;
  let i = 0;
  const at = (pattern: RegExp) => {
    pattern.lastIndex = i;
    return pattern.exec(code);
  };
  while (i < code.length) {
    const c = code[i]!;
    if (c === "\n") {
      line++;
      i++;
      continue;
    }
    if (c === " " || c === "\t" || c === "\r") {
      i++;
      continue;
    }
    let match = at(IDENTIFIER);
    if (match) {
      out.push({ text: match[0], at: i, line, name: true });
      i += match[0].length;
      continue;
    }
    match = at(BACKTICKED);
    if (match) {
      out.push({ text: match[1]!, at: i, line, name: true });
      i += match[0].length;
      continue;
    }
    match = at(DOLLAR) ?? at(NUMBER);
    if (match) {
      out.push({ text: match[0], at: i, line, name: false });
      i += match[0].length;
      continue;
    }
    out.push({ text: c, at: i, line, name: false });
    i++;
  }
  return out;
}

// MARK: - Reading a file

export type Access = "open" | "public" | "package" | "internal" | "file";

/** A type declared at the top level of a file. */
export type Declaration = { name: string; access: Access; file: string; line: number };

export type Import = { module: string; testable: boolean; exported: boolean; scoped?: string; line: number };

/** A run of tokens in which some names are the file's own: a scope's types, a generic's parameters. */
type Shadow = { from: number; to: number; names: Set<string> };

/** A type's declaration or an extension of one, from its keyword to the end of its body. */
type Body = { from: number; open: number; to: number; owner: string };

export type SwiftFile = {
  path: string;
  tokens: Token[];
  code: string;
  imports: Import[];
  declarations: Declaration[];
  /** Types declared inside other types or their extensions, by the type that holds them. */
  nested: Map<string, Set<string>>;
  shadows: Shadow[];
  bodies: Body[];
  /** Indices of tokens that never name a type: imports, #if lines, declared names. */
  skip: Set<number>;
};

const TYPE_KEYWORDS = new Set(["struct", "class", "enum", "protocol", "actor", "typealias"]);
const ACCESS = new Set(["open", "public", "package", "internal", "fileprivate", "private"]);
const MODIFIERS = new Set([
  ...ACCESS, "final", "indirect", "nonisolated", "distributed", "static", "override", "required",
  "convenience", "mutating", "nonmutating", "lazy", "dynamic", "weak", "unowned", "optional",
  "isolated", "consuming", "borrowing",
]);
/** Keywords that start a new declaration: a generic's parameters do not reach past one. */
const DECLARATION_START = new Set([
  "func", "var", "let", "struct", "class", "enum", "protocol", "actor", "typealias", "init",
  "deinit", "subscript", "case", "extension", "import", "associatedtype", "operator",
  "precedencegroup", "macro",
]);
/** Swift's keywords, which a declaration never takes as its name. */
const KEYWORDS = new Set([
  ...DECLARATION_START, ...MODIFIERS, "some", "any", "inout", "throws", "rethrows", "async",
  "await", "try", "return", "if", "else", "guard", "switch", "default", "for", "while", "repeat",
  "do", "catch", "break", "continue", "fallthrough", "defer", "in", "is", "as", "where", "self",
  "Self", "super", "nil", "true", "false", "get", "set", "willSet", "didSet", "each",
]);
const DIRECTIVES = new Set(["if", "elseif", "else", "endif", "sourceLocation", "warning", "error"]);

/** Whether the token at `k` follows a dot as a member does: `x.Name`, `.name`, not `...Name`. */
function afterDot(code: string, list: Token[], k: number): boolean {
  const at = list[k]!.at;
  return code[at - 1] === "." && code[at - 2] !== ".";
}

/** The access a declaration's modifiers give it, read back from its keyword at `k`. */
function accessBefore(list: Token[], k: number): Access {
  let access: Access = "internal";
  let j = k - 1;
  while (j >= 0) {
    const t = list[j]!;
    if (t.name && MODIFIERS.has(t.text)) {
      if (t.text === "open" || t.text === "public" || t.text === "package") access = t.text;
      else if (t.text === "private" || t.text === "fileprivate") access = "file";
      j--;
    } else if (t.text === ")") {
      // An attribute's arguments, as in @available(macOS 14, *), or a modifier's, as in
      // private(set): back to its name.
      let depth = 0;
      let open = j;
      for (; open >= 0; open--) {
        if (list[open]!.text === ")") depth++;
        else if (list[open]!.text === "(" && --depth === 0) break;
      }
      j = open - 1;
      if (j >= 0 && list[j]!.name && MODIFIERS.has(list[j]!.text)) continue;
      if (j >= 1 && list[j]!.name && list[j - 1]!.text === "@") j -= 2;
      else break;
    } else if (t.name && j >= 1 && list[j - 1]!.text === "@") j -= 2;
    else break;
  }
  return access;
}

/** Reads one Swift file: its imports, its top-level types, and the names it keeps for its own. */
export function readSwift(path: string, source: string): SwiftFile {
  const code = lex(source, path);
  const list = tokens(code);
  const skip = new Set<number>();
  const imports: Import[] = [];
  const declarations: Declaration[] = [];
  const nested = new Map<string, Set<string>>();
  const shadows: Shadow[] = [];
  const bodies: Body[] = [];

  // Braces: each token's depth, the brace that holds it, and each brace's partner.
  const depth: number[] = [];
  const holder: number[] = [];
  const close = new Map<number, number>();
  const stack: number[] = [];
  for (let k = 0; k < list.length; k++) {
    const t = list[k]!;
    depth.push(stack.length);
    holder.push(stack.at(-1) ?? -1);
    if (t.text === "{") stack.push(k);
    else if (t.text === "}") {
      const open = stack.pop();
      if (open === undefined) throw new ParseError(`${path}:${t.line}: a } that closes nothing`);
      close.set(open, k);
    }
  }
  if (stack.length > 0) throw new ParseError(`${path}:${list[stack.at(-1)!]!.line}: a { that does not close`);

  // Compiler directives: nothing on an #if line names a type.
  for (let k = 0; k + 1 < list.length; k++) {
    if (list[k]!.text !== "#" || !DIRECTIVES.has(list[k + 1]!.text)) continue;
    const line = list[k]!.line;
    for (let j = k; j < list.length && list[j]!.line === line; j++) skip.add(j);
  }

  // Imports: `@testable import M`, `@_exported import M`, `public import M`, `import struct M.T`.
  for (let k = 0; k < list.length; k++) {
    const t = list[k]!;
    if (t.text !== "import" || !t.name || afterDot(code, list, k) || depth[k] !== 0) continue;
    let testable = false;
    let exported = false;
    for (let j = k - 1; j >= 1 && list[j]!.line === t.line; j--) {
      if (list[j - 1]!.text === "@" && list[j]!.text === "testable") testable = true;
      if (list[j - 1]!.text === "@" && list[j]!.text === "_exported") exported = true;
    }
    skip.add(k);
    let j = k + 1;
    let kind: string | undefined;
    if (TYPE_KEYWORDS.has(list[j]?.text ?? "") || ["func", "var", "let"].includes(list[j]?.text ?? "")) {
      kind = list[j]!.text;
      skip.add(j++);
    }
    const parts: string[] = [];
    while (j < list.length && list[j]!.name) {
      parts.push(list[j]!.text);
      skip.add(j++);
      if (list[j]?.text !== ".") break;
      skip.add(j++);
    }
    if (parts.length === 0) throw new ParseError(`${path}:${t.line}: an import with no module`);
    imports.push({ module: parts[0]!, testable, exported, scoped: kind ? parts.at(-1) : undefined, line: t.line });
  }

  // Declarations: types at the top level are the module's; types inside a scope are that
  // scope's; a generic's parameters are its own, to the end of its body.
  const ensure = (owner: string) => {
    let names = nested.get(owner);
    if (!names) nested.set(owner, (names = new Set()));
    return names;
  };
  const scopeNames = new Map<number, Set<string>>();
  for (let k = 0; k < list.length; k++) {
    const t = list[k]!;
    if (!t.name || skip.has(k) || afterDot(code, list, k)) continue;
    const keyword = t.text;
    const isType = TYPE_KEYWORDS.has(keyword) || keyword === "associatedtype";
    const generic = isType || keyword === "func" || keyword === "init" || keyword === "subscript";
    if (!generic && keyword !== "extension") continue;

    // The declared name, if it has one, and where a generic clause would open.
    let after = k + 1;
    let name: string | undefined;
    if (keyword === "extension") {
      // `extension A.B where …`: the body belongs to B.
      while (list[after]?.name && !KEYWORDS.has(list[after]!.text)) {
        name = list[after]!.text;
        if (list[after + 1]?.text !== ".") break;
        after += 2;
      }
      after++;
    } else if (keyword === "init" || keyword === "subscript") {
      if (list[after]?.text === "?" || list[after]?.text === "!") after++;
    } else {
      const next = list[after];
      if (!next?.name || KEYWORDS.has(next.text)) continue;
      // `actor` is a keyword only where a declaration can be: `actor Name {`, `actor Name:`.
      const following = list[after + 1];
      if (
        keyword === "actor" &&
        !(following && (["{", ":", "<"].includes(following.text) || following.text === "where" || following.line > next.line))
      ) {
        continue;
      }
      name = next.text;
      skip.add(after);
      after++;
    }

    if (isType && name) {
      if (depth[k] === 0 && keyword !== "associatedtype") {
        declarations.push({ name, access: accessBefore(list, k), file: path, line: t.line });
      } else if (depth[k]! > 0) {
        const scope = holder[k]!;
        let names = scopeNames.get(scope);
        if (!names) scopeNames.set(scope, (names = new Set()));
        names.add(name);
      }
    }

    // The generic clause, `<T, each U: P>`, right after the name.
    const params = new Set<string>();
    if (generic && list[after]?.text === "<") {
      let angle = 0;
      let parens = 0;
      for (let j = after; j < list.length; j++) {
        const g = list[j]!;
        if (g.text === "(" || g.text === "[") parens++;
        else if (g.text === ")" || g.text === "]") parens--;
        else if (g.text === "<") angle++;
        else if (g.text === ">" && list[j - 1]?.text !== "-" && --angle === 0) {
          after = j + 1;
          break;
        } else if (angle === 1 && parens === 0 && g.name && (list[j - 1]!.text === "<" || list[j - 1]!.text === ",")) {
          const param = g.text === "each" && list[j + 1]?.name ? list[j + 1]!.text : g.text;
          params.add(param);
          skip.add(g.text === "each" ? j + 1 : j);
        }
      }
    }

    // The body: the first { at the declaration's own level, before another declaration starts
    // or the scope that holds this one closes.
    let body = -1;
    let end = list.length - 1;
    let parens = 0;
    for (let j = after; j < list.length; j++) {
      const b = list[j]!;
      if (depth[j]! < depth[k]!) {
        end = j - 1;
        break;
      }
      if (depth[j] !== depth[k]) continue;
      if (b.text === "(" || b.text === "[") parens++;
      else if (b.text === ")" || b.text === "]") parens--;
      else if (b.text === "{" && parens === 0) {
        body = j;
        end = close.get(j)!;
        break;
      } else if (parens === 0 && b.name && DECLARATION_START.has(b.text) && !afterDot(code, list, j)) {
        end = j - 1;
        break;
      }
      if (keyword === "typealias" || keyword === "associatedtype") {
        // No body: a typealias ends with its line.
        if (list[j + 1] && list[j + 1]!.line > b.line && parens === 0) {
          end = j;
          break;
        }
      }
    }
    if (params.size > 0) shadows.push({ from: k, to: end, names: params });
    // From the keyword: an extension's where clause names the type's parameters before its body.
    if (body !== -1 && name && keyword !== "func") bodies.push({ from: k, open: body, to: close.get(body)!, owner: name });
    // An extension of a generic type names its parameters as the type's body does.
    if (isType && name && keyword !== "typealias") for (const p of params) ensure(name).add(p);
  }

  // Each scope's own types, and the types nested in each type, whichever file extends it.
  for (const [scope, names] of scopeNames) {
    if (scope === -1) continue;
    shadows.push({ from: scope, to: close.get(scope)!, names });
    const owner = bodies.find((b) => b.open === scope)?.owner;
    if (owner) for (const n of names) ensure(owner).add(n);
  }

  return { path, tokens: list, code, imports, declarations, nested, shadows, bodies, skip };
}

// MARK: - Reading Objective-C headers

/** The types a C target's public headers give Swift: its interfaces, protocols and typedefs. */
export function readHeader(path: string, source: string): Declaration[] {
  const code = source.replace(/\/\*[\s\S]*?\*\//g, (c) => c.replace(/[^\n]/g, " ")).replace(/\/\/[^\n]*/g, "");
  const out: Declaration[] = [];
  const add = (name: string, at: number) => out.push({ name, access: "public", file: path, line: lineOf(code, at) });
  for (const m of code.matchAll(/@(?:interface|protocol)\s+([A-Za-z_]\w*)(?!\s*\()/g)) add(m[1]!, m.index!);
  for (const m of code.matchAll(/\bNS_(?:ENUM|OPTIONS|CLOSED_ENUM|ERROR_ENUM|TYPED_ENUM)\s*\(\s*\w+\s*,\s*([A-Za-z_]\w*)\s*\)/g)) {
    add(m[1]!, m.index!);
  }
  for (const m of code.matchAll(/\btypedef\b[^;{]*(?:\{[^}]*\}[^;]*)?\b([A-Za-z_]\w*)\s*;/g)) add(m[1]!, m.index!);
  return out;
}

// MARK: - Reading the manifest

export type Target = {
  name: string;
  kind: "target" | "executableTarget" | "testTarget" | "macro" | "systemLibrary";
  /** The target's folder, relative to the package. */
  path: string;
  dependencies: string[];
  publicHeadersPath: string;
};

/** The targets a Package.swift declares, under any #if: a manifest is code, read here as text. */
export function readManifest(source: string, file = "Package.swift"): Target[] {
  // Comments blanked, strings kept: the names are in the strings.
  const kept = lex(source, file, true);
  const targets: Target[] = [];
  const call = /\.(target|executableTarget|testTarget|macro|systemLibrary|binaryTarget|plugin)\s*\(/g;
  let m: RegExpExecArray | null;
  while ((m = call.exec(kept))) {
    const open = m.index + m[0].length - 1;
    const end = closing(kept, open);
    const args = kept.slice(open + 1, end);
    call.lastIndex = end;
    const kind = m[1] as Target["kind"] | "binaryTarget" | "plugin";
    const name = /\bname\s*:\s*"([^"]+)"/.exec(args)?.[1];
    if (!name) throw new ParseError(`${file}:${lineOf(source, m.index)}: a .${kind} with no name`);
    if (kind === "binaryTarget" || kind === "plugin") continue;
    const path = /\bpath\s*:\s*"([^"]+)"/.exec(args)?.[1] ?? join(kind === "testTarget" ? "Tests" : "Sources", name);
    const dependencies: string[] = [];
    const deps = /\bdependencies\s*:\s*\[/.exec(args);
    if (deps) {
      const from = deps.index + deps[0].length - 1;
      const list = args.slice(from + 1, closing(args, from));
      // "Name", .target(name: "Name"), .byName(name: "Name"); never .product, another package's.
      for (const d of list.matchAll(/\.product\s*\([^)]*\)|"([^"]+)"/g)) if (d[1]) dependencies.push(d[1]);
    }
    const publicHeadersPath = /\bpublicHeadersPath\s*:\s*"([^"]+)"/.exec(args)?.[1] ?? "include";
    targets.push({ name, kind, path, dependencies, publicHeadersPath });
  }
  if (targets.length === 0) throw new ParseError(`${file}: no targets`);
  return targets;
}

/** The index of the bracket that closes the one at `open`, `(` or `[`, in text. */
function closing(text: string, open: number): number {
  const opener = text[open]!;
  const closer = opener === "(" ? ")" : "]";
  let depth = 0;
  let quoted = false;
  for (let j = open; j < text.length; j++) {
    const c = text[j];
    if (c === '"' && text[j - 1] !== "\\") quoted = !quoted;
    if (quoted) continue;
    if (c === opener) depth++;
    else if (c === closer && --depth === 0) return j;
  }
  throw new ParseError(`Package.swift: a ${opener} that does not close`);
}

// MARK: - The package

export type Package = {
  root: string;
  targets: Target[];
  /** Each target's Swift files, read. */
  files: Map<string, SwiftFile[]>;
  /** Each module's top-level types. */
  declarations: Map<string, Declaration[]>;
};

/** Every file under `dir` whose name ends with `suffix`, sorted; a symbolic link to a folder is not followed. */
function walk(dir: string, suffix: string): string[] {
  const out: string[] = [];
  for (const entry of readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) out.push(...walk(path, suffix));
    else if (entry.name.endsWith(suffix) && (entry.isFile() || (entry.isSymbolicLink() && statSync(path).isFile()))) out.push(path);
  }
  return out;
}

/**
 * Reads the package at `root`: its manifest, and every Swift file in Sources and Tests, each of
 * which must be in a target's folder. `sources` stands in for files on disk, by their path.
 */
export function readPackage(root: string, sources: Map<string, string> = new Map()): Package {
  const manifest = join(root, "Package.swift");
  if (!existsSync(manifest)) throw new ParseError(`${manifest}: no such file`);
  const targets = readManifest(readFileSync(manifest, "utf8"), manifest);
  const files = new Map<string, SwiftFile[]>();
  const declarations = new Map<string, Declaration[]>();
  const owned = new Set<string>();
  const read = (path: string) => sources.get(path) ?? readFileSync(path, "utf8");
  for (const target of targets) {
    const dir = join(root, target.path);
    if (!existsSync(dir) || !statSync(dir).isDirectory()) {
      throw new ParseError(`${manifest}: the target ${target.name} has no folder at ${target.path}`);
    }
    const swift = walk(dir, ".swift").map((path) => {
      owned.add(path);
      return readSwift(path, read(path));
    });
    files.set(target.name, swift);
    const declared = swift.flatMap((f) => f.declarations);
    const headers = join(dir, target.publicHeadersPath);
    if (existsSync(headers) && statSync(headers).isDirectory()) {
      for (const h of walk(headers, ".h")) declared.push(...readHeader(h, read(h)));
    }
    declarations.set(target.name, declared);
  }
  // A Swift file in no target's folder is a target this reading of the manifest missed.
  for (const top of ["Sources", "Tests"]) {
    const dir = join(root, top);
    if (!existsSync(dir)) continue;
    for (const path of walk(dir, ".swift")) {
      if (!owned.has(path)) throw new ParseError(`${path}: in no target's folder in ${manifest}`);
    }
  }
  return { root, targets, files, declarations };
}

// MARK: - What a file names

export type Finding = {
  file: string;
  line: number;
  /** The type the file names. */
  type: string;
  /** The modules that declare it, any one of which the file must import. */
  modules: string[];
  /** Whether the type is internal to its module, so the import must be @testable. */
  testable: boolean;
  /** The modules the target does not depend on, which its manifest entry must add. */
  undeclared: string[];
  target: string;
};

const VISIBLE: Access[] = ["open", "public", "package"];

/** The modules each module re-exports with @_exported, whole: its own and theirs. */
function reexports(pkg: Package): Map<string, Set<string>> {
  const direct = new Map<string, Set<string>>();
  for (const [module, files] of pkg.files) {
    direct.set(module, new Set(files.flatMap((f) => f.imports.filter((i) => i.exported).map((i) => i.module))));
  }
  const whole = new Map<string, Set<string>>();
  const visit = (module: string, seen: Set<string>) => {
    for (const next of direct.get(module) ?? []) {
      if (seen.has(next)) continue;
      seen.add(next);
      visit(next, seen);
    }
    return seen;
  };
  for (const module of direct.keys()) whole.set(module, visit(module, new Set()));
  return whole;
}

/** Every finding in the package: each place a file names a type whose module it does not import. */
export function check(pkg: Package): Finding[] {
  const exported = reexports(pkg);
  const modules = new Set(pkg.targets.map((t) => t.name));
  const byName = new Map<string, { module: string; access: Access }[]>();
  for (const [module, declared] of pkg.declarations) {
    for (const d of declared) {
      if (d.access === "file") continue;
      const list = byName.get(d.name) ?? [];
      list.push({ module, access: d.access });
      byName.set(d.name, list);
    }
  }
  // The types nested in each type, and its generic parameters, from every file that declares
  // or extends it: an extension in one file sees what the type's declaration in another holds.
  const nested = new Map<string, Set<string>>();
  for (const files of pkg.files.values()) {
    for (const f of files) {
      for (const [owner, names] of f.nested) {
        const all = nested.get(owner) ?? new Set<string>();
        for (const n of names) all.add(n);
        nested.set(owner, all);
      }
    }
  }

  const findings: Finding[] = [];
  for (const target of pkg.targets) {
    const files = pkg.files.get(target.name) ?? [];
    const own = new Set((pkg.declarations.get(target.name) ?? []).filter((d) => d.access !== "file").map((d) => d.name));
    // A module @testable-imported anywhere in the target lends its internal types to the list.
    const testableHere = new Set(files.flatMap((f) => f.imports.filter((i) => i.testable).map((i) => i.module)));
    // What the target re-exports, every one of its files sees.
    const moduleWide = exported.get(target.name) ?? new Set<string>();

    for (const file of files) {
      const imported = new Set<string>(moduleWide);
      const testable = new Set<string>();
      const scoped = new Set<string>();
      for (const i of file.imports) {
        if (i.scoped) {
          scoped.add(`${i.module}.${i.scoped}`);
          continue;
        }
        imported.add(i.module);
        for (const m of exported.get(i.module) ?? []) imported.add(m);
        if (i.testable) testable.add(i.module);
      }
      const fileOwn = new Set(file.declarations.map((d) => d.name));
      const list = file.tokens;

      for (let k = 0; k < list.length; k++) {
        const t = list[k]!;
        if (!t.name || file.skip.has(k)) continue;
        const declared = byName.get(t.text);
        if (!declared) continue;

        // `Module.Name` names Name in that module; `x.Name` and `.Name` are members.
        let qualifier: string | undefined;
        if (afterDot(file.code, list, k)) {
          const before = list[k - 2];
          if (!before?.name || !modules.has(before.text) || list[k - 1]!.at !== before.at + before.text.length) continue;
          if (afterDot(file.code, list, k - 2)) continue;
          qualifier = before.text;
        }
        if (qualifier === target.name) continue;

        if (!qualifier) {
          // A declaration's own name, an argument label, a parameter's name: not a type.
          const prev = list[k - 1]?.text;
          if (prev === "func" || prev === "var" || prev === "let") continue;
          const next = list[k + 1];
          if (next?.text === ":" && list[k + 2]?.text !== ":") {
            const p = list[k - 1];
            const pp = list[k - 2];
            if (p && (p.text === "(" || p.text === ",")) continue;
            if (p?.name && pp && (pp.text === "(" || pp.text === ",")) continue;
          }
          if (prev === "case" && next && next.text !== "." && next.text !== ":") continue;
          // The file's own module's types, and names a scope or a generic keeps for its own.
          if (own.has(t.text) || fileOwn.has(t.text)) continue;
          if (file.shadows.some((s) => s.from <= k && k <= s.to && s.names.has(t.text))) continue;
          if (file.bodies.some((b) => b.from <= k && k <= b.to && nested.get(b.owner)?.has(t.text))) continue;
        }

        const candidates = declared.filter(
          (d) =>
            d.module !== target.name &&
            (qualifier === undefined || d.module === qualifier) &&
            (VISIBLE.includes(d.access) || (d.access === "internal" && testableHere.has(d.module))),
        );
        if (candidates.length === 0) continue;
        const met = candidates.some((d) =>
          VISIBLE.includes(d.access) ? imported.has(d.module) || scoped.has(`${d.module}.${t.text}`) : testable.has(d.module),
        );
        if (met) continue;
        const names = [...new Set(candidates.map((d) => d.module))].sort();
        findings.push({
          file: file.path,
          line: t.line,
          type: t.text,
          modules: names,
          testable: candidates.every((d) => d.access === "internal"),
          undeclared: names.filter((m) => !target.dependencies.includes(m)),
          target: target.name,
        });
      }
    }
  }
  return findings;
}

/** A finding in words: the file, the line, the type and the import that would let it in. */
export function message(finding: Finding, base = process.cwd(), lines: number[] = []): string {
  const where = `${relative(base, finding.file)}:${finding.line}`;
  const imports = finding.modules.map((m) => `${finding.testable ? "@testable " : ""}import ${m}`).join(" or ");
  let words: string;
  if (finding.testable) {
    words = `names ${finding.type}, internal to ${finding.modules.join(" and ")}, without @testable: ${imports}`;
  } else if (finding.modules.length === 1) {
    words = `names ${finding.type}, declared in ${finding.modules[0]}, without importing it: ${imports}`;
  } else {
    words = `names ${finding.type}, declared in ${finding.modules.join(" and ")}, without importing either: ${imports}`;
  }
  if (finding.undeclared.length === finding.modules.length) {
    words += ` (and add ${finding.undeclared.join(" or ")} to ${finding.target}'s dependencies in Package.swift)`;
  }
  const others = [...new Set(lines)].filter((line) => line !== finding.line);
  if (others.length > 0) words += `; also on line${others.length > 1 ? "s" : ""} ${others.join(", ")}`;
  return `${where}: ${words}`;
}

if (import.meta.main) {
  const root = process.argv[2];
  if (!root || process.argv.length > 3) {
    console.error("usage: bun tools/guards/imports/guard.ts <folder of a Swift package, as app>");
    process.exit(2);
  }
  let pkg: Package;
  let findings: Finding[];
  try {
    pkg = readPackage(root);
    findings = check(pkg);
  } catch (error) {
    if (!(error instanceof ParseError)) throw error;
    console.error(`imports: ${error.message}`);
    process.exit(2);
  }
  // One line for each file and type, at its first line, with the others it is named on.
  const groups = new Map<string, Finding[]>();
  for (const f of findings) {
    const key = `${f.file}\0${f.type}`;
    groups.set(key, [...(groups.get(key) ?? []), f]);
  }
  for (const group of groups.values()) {
    console.error(message(group[0]!, process.cwd(), group.map((f) => f.line)));
  }
  const fileCount = [...pkg.files.values()].reduce((n, files) => n + files.length, 0);
  if (findings.length > 0) {
    const missing = new Set(findings.map((f) => `${f.file}\0${f.modules.join(" ")}`)).size;
    console.error(
      `\nimports: ${missing} missing import(s) in ${new Set(findings.map((f) => f.file)).size} file(s). Add each: ` +
        "nothing on Linux compiles the macOS-only targets, so the Mac's build is the first to fail on one.",
    );
    process.exit(1);
  }
  console.log(`imports: ${fileCount} Swift files in ${pkg.targets.length} targets import every module whose types they name.`);
}
