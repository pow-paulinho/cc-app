#!/usr/bin/env bun
// Fails when Swift in a folder named Worlds imports or names what a world may not (CC-50). A
// world draws the paired boards from the Studio's state and emits intents, a place to open or a
// world to show, which the Studio does: it reads nothing else, and decides nothing. The worlds'
// model lives in app/Sources/CCStudioModel/Worlds/ and the views that draw them in
// app/Sources/CCForMacUI/Worlds/; what a world needs from outside, the Studio hands it.
//
//   bun tools/guards/worlds/guard.ts app
//
// It reads every Swift file in every folder named Worlds, in any letter case and at any depth,
// under the package's Sources, and no other file. A file fails:
//
// - on an import of any module but Foundation, SwiftUI, CCStudioModel, CCBoardView, CCDesign and
//   CCTokens, in any form (`import struct M.T`, `public import M`, under any #if), and on an
//   import with @testable, @_spi or @_exported, which reach past a module's public face or hand
//   a world's imports on;
// - on a name that reaches the network, a process or another app, the Keychain, the disk, the
//   defaults, the browser, the pasteboard, the notification centers, the core, a decision, or
//   code found by name. RULES lists them. SwiftUI hands a world AppKit, and Foundation the C
//   library, so the names, not the imports, are what keep a world to its screen.
//
// It reads the code as text, not as Swift's compiler does: comments are taken out and strings
// kept, so a name in a string counts, as one handed to NSClassFromString would. A name counts
// where no letter, digit or underscore touches it: myProcess and Processes are not Process. The
// families RULES marks are the exception, a prefix (`SecItem…`) or a part of a longer name
// (`…Write…`), and they are kept to names no world draws with: the app's own types are listed
// whole, so a world's own Desk, Store or Core is the world's. A few names are common words, which
// a world may well use for its own: those count only where they reach, as a call (`fork()`,
// `socket(…)`, `system("…")`) and not a world's own declaration of one, or as a keyword
// (`#selector`). Names on an #if line are a condition, and count only in the code it holds.
//
// A Worlds folder holds Swift only: a C, C++ or Objective-C source in one fails, as the guard
// cannot read it, and so does a link anywhere under Sources, which it does not follow. A Swift
// file in a Worlds folder that it cannot lex, or no folder named Worlds at all, is an error,
// not a pass: the guard would have read nothing.
//
// Exits 0 when every file passes, 1 on a finding, and 2 on a usage error or a source it cannot
// read.

import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { extname, join, relative } from "node:path";
import { ParseError, lex, tokens } from "../imports/guard.ts";

export { ParseError };

/** The modules a world may import. */
export const ALLOWED = ["Foundation", "SwiftUI", "CCStudioModel", "CCBoardView", "CCDesign", "CCTokens"];

/** Import attributes that reach past a module's public face, or hand the module on. */
const ATTRIBUTES = ["testable", "_spi", "_exported"];

/** What a world may not do, and the names that do it. */
export type Group = {
  /** What a name of the group reaches, after "which reaches": "the network". */
  reaches: string;
  /** Names that count whole. */
  names?: string[];
  /** Families of names that start so: each a regular expression's source, as `Sec\p{Lu}`. */
  prefixes?: string[];
  /** Families of names that hold this, anywhere in them, with its letter case. */
  parts?: string[];
  /** Calls and keywords a name alone cannot say: what a finding says it names (`$&` is the name
   *  matched), a regular expression's source that matches the name, and an example of each,
   *  which the tests plant. */
  forms?: { says: string; source: string; example: string }[];
};

/** A letter, a digit or an underscore: what touching a name makes it another name. */
const L = "[\\p{L}\\p{N}_]";
/** Where a call's name starts: not touched, not a member after a dot, not a declaration. */
const CALL = "(?<![.\\p{L}\\p{N}_])(?<!func\\s+)";

export const RULES: Group[] = [
  {
    reaches: "the network",
    names: [
      "getStreamsToHost", "getBoundStreams", "InputStream", "OutputStream", "AsyncImage", "getaddrinfo", "connectx",
      "sendto", "recvfrom", "WKWebView", "WebView", "ASWebAuthenticationSession", "SFSafariViewController", "MKMapView",
      "NWConnection", "NWConnectionGroup", "NWListener", "NWBrowser", "NWPathMonitor", "NWPath", "NWParameters",
      "NWEndpoint", "NWEthernetChannel",
    ],
    // URL… is every address and what fetches one: URLSession, URLRequest, URLComponents.
    prefixes: [
      "URL", "NSURL", "nw_", "CFNetwork", "CFHTTP", "CFHost", "CFSocket", "CFStream", "CFReadStream", "CFWriteStream",
      "CFNetService", "CFFTP", "NSNetService", "NetService", "NSStream", "gethostby",
    ],
    forms: [{ says: "socket(_:_:_:)", source: `${CALL}socket(?=\\s*\\()`, example: "socket(2, 1, 0)" }],
  },
  {
    reaches: "a process or another app",
    names: [
      "Process", "NSTask", "execl", "execle", "execlp", "execv", "execve", "execvp", "execvP", "fexecve", "popen",
      "ProcessInfo", "NSProcessInfo", "getenv", "setenv", "unsetenv", "putenv", "environ", "NSRunningApplication",
      "NSApplication", "NSApp", "NSAppleScript", "NSUserScriptTask", "NSUserAppleScriptTask", "NSUserUnixTask",
      "NSUserAutomatorTask", "OSAScript", "osascript", "addGlobalMonitorForEvents", "SMAppService", "XPCSession",
      "XPCListener",
    ],
    prefixes: [
      "posix_spawn", "NSAppleEvent", "AESend", "NSXPC", "xpc_", "CFMessagePort", "CGEvent", "AXUIElement", "AXObserver",
      "AXIsProcessTrusted", "CGWindowList", "CGDisplayCreateImage", "SMLoginItem",
    ],
    forms: [
      {
        // Font.system(size:) is a member; Darwin's system(_:) is called bare, or by its module.
        says: "system(_:)",
        source: `(?:${CALL}|(?<=(?:Foundation|SwiftUI|Darwin|Glibc|Musl)\\.))system(?=\\s*\\()`,
        example: 'system("ls")',
      },
      // A world's own fork(at:) is its own; Darwin's takes nothing.
      { says: "$&()", source: `${CALL}v?fork(?=\\s*\\(\\s*\\))`, example: "fork()" },
    ],
  },
  {
    // The person's session is kept there too.
    reaches: "the Keychain",
    names: ["KeyStore", "KeyEntry"],
    prefixes: [
      "Sec\\p{Lu}", "kSec\\p{Lu}", "Keychain", "SessionStore", "SessionMemory", "SessionCredential", "SessionHandOver",
      "SessionRevoke", "SessionSet", "PersonSession", "AccountSession",
    ],
  },
  {
    reaches: "the disk",
    names: [
      "FileManager", "NSFileManager", "FileHandle", "NSFileHandle", "FileWrapper", "NSFileWrapper", "NSFileCoordinator",
      "NSFilePresenter", "FilePath", "Bundle", "NSBundle", "NSDataAsset", "fopen", "fdopen", "freopen", "fwrite", "creat",
      "mkstemp", "mkdtemp", "mkdir", "unlink", "rmdir", "ftruncate", "fileImporter", "fileExporter",
      "fileMover", "FileDocument", "ReferenceFileDocument", "DocumentGroup", "NSSavePanel", "NSOpenPanel", "atomically",
      "CCPicture", "CCFontRegistry",
    ],
    prefixes: ["contentsOf\\p{Lu}", "toFile", "fileDialog", "NSDocument", "NotificationLedger", "O_\\p{Lu}"],
    // An export is a file the person saves.
    parts: ["Export"],
    forms: [
      {
        // Data(contentsOf:), String(contentsOf:), NSImage(contentsOf:): a file's or an address's
        // contents. append(contentsOf:) and insert(contentsOf:at:) are a collection's.
        says: "contentsOf:",
        source: `(?<!(?:append|insert)\\s*\\(\\s*)(?<!${L})contentsOf(?!${L})`,
        example: "Data(contentsOf: file)",
      },
      { says: "write(to:)", source: `(?<!${L})write(?=\\s*\\(\\s*to(?:File)?\\s*:)`, example: "data.write(to: file)" },
      {
        // The C library's file calls, bare and given a path; a world's own open(…) is a member.
        says: '$&("…")',
        source: `${CALL}(?:open|remove|rename|access|stat|lstat|chmod|chown)(?=\\s*\\(\\s*")`,
        example: 'open("/tmp/world", 0)',
      },
    ],
  },
  {
    reaches: "the defaults",
    names: [
      "UserDefaults", "NSUserDefaults", "NSUserDefaultsController", "AppDefaults", "AppStorage", "SceneStorage",
      "NSUbiquitousKeyValueStore", "OnboardingModel", "AppearanceStore", "WorldStore", "IslandSettingsStore",
      "NotificationSettingsStore",
    ],
    prefixes: ["CFPreferences"],
  },
  {
    reaches: "the browser",
    names: ["NSWorkspace", "openURL", "OpenURLAction", "Link", "ShareLink", "GitHubPage"],
    prefixes: ["NSSharingService", "LSOpen"],
  },
  {
    // A drag, out of the app or into it, goes through a pasteboard of its own.
    reaches: "the pasteboard",
    names: [
      "PasteButton", "copyable", "cuttable", "pasteDestination", "onCopyCommand", "onCutCommand", "onPasteCommand",
      "draggable", "onDrag", "onDrop", "dropDestination", "NSItemProvider", "NSFilePromiseProvider", "copySecret",
    ],
    parts: ["Pasteboard"],
  },
  {
    reaches: "the notification centers",
    names: ["Notifier", "notify_post"],
    prefixes: ["UNNotification", "UNMutableNotification", "NSUserNotification"],
    parts: ["NotificationCenter"],
  },
  {
    reaches: "the core, the app's one link to CC",
    names: [
      "CCCoreLink", "CoreLink", "CoreSupervisor", "CoreProcess", "CoreWriter", "CoreRequest", "CoreMethod", "CoreCalling",
      "CoreMessages", "CorePlanReader", "CoreEnvironment", "AccountCore", "PairingCore", "CCPairing", "StudioLink",
      "PlanLink", "FindLink", "PairingFlow", "AccountFlow", "PairStart", "PairWait", "PairTicket", "PairCancel",
      "PairRevoke",
    ],
  },
  {
    reaches: "a decision",
    names: [
      "StudioAction", "StudioActions", "StudioModel", "StudioViewModel", "OnboardingActions", "AccountAction",
      "NotificationsAction", "PlanSheetAction", "MenuAction", "PlanDecide", "PlanPropose", "PageFormProposal",
      "AdminChange", "AdminFields", "TaskMove", "PlanStep", "PlanSteps", "PlanActivate", "PlanChange", "PlanClose",
      "PlanCreate", "PlanExit", "PlanDesk", "LAContext", "LocalAuthentication", "TouchIDAuthenticator",
    ],
    // ProposedWrite, BoardWrite, WriteConfirmation, WriteDesk, CCWriteSheet; TaskFormDesk.
    prefixes: ["Decide", "Propos", "TaskForm"],
    parts: ["Write"],
  },
  {
    reaches: "code by name",
    names: [
      "NSClassFromString", "NSSelectorFromString", "NSProtocolFromString", "dlopen", "dlsym", "NSInvocation",
      "sendAction", "tryToPerform", "Selector", "Darwin", "Glibc", "Musl", "_silgen_name", "_cdecl", "_extern",
      "_dynamicReplacement", "setValue", "NSExpression", "NSPredicate", "NSKeyedUnarchiver", "JSContext",
    ],
    prefixes: ["performSelector", "objc_", "class_", "method_", "sel_", "object_", "ivar_", "imp_", "protocol_"],
    forms: [
      { says: "perform(_:)", source: `(?<!${L})(?<!func\\s+)perform(?=\\s*\\()`, example: "actions.perform(action)" },
      { says: "#selector", source: `(?<=#)selector(?!${L})`, example: "#selector(close)" },
      { says: "#keyPath", source: `(?<=#)keyPath(?!${L})`, example: "#keyPath(Window.title)" },
      {
        says: "value(forKey:)",
        source: `(?<!${L})value(?=\\s*\\(\\s*forKey(?:Path)?\\s*:)`,
        example: 'window.value(forKey: "title")',
      },
    ],
  },
];

/** One way a name is matched: the expression, what it reaches, and what to say it names. */
type Matcher = { pattern: RegExp; reaches: string; says?: string };

const escape = (text: string) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

/** Every group's names, families and forms, as expressions, in the groups' order. */
const MATCHERS: Matcher[] = RULES.flatMap((group) => {
  const make = (source: string, says?: string): Matcher => ({ pattern: new RegExp(source, "gu"), reaches: group.reaches, says });
  return [
    ...(group.names ?? []).map((name) => make(`(?<!${L})${escape(name)}(?!${L})`)),
    ...(group.prefixes ?? []).map((prefix) => make(`(?<!${L})${prefix}${L}*`)),
    ...(group.parts ?? []).map((part) => make(`(?<!${L})${L}*${escape(part)}${L}*`)),
    ...(group.forms ?? []).map((form) => make(form.source, form.says)),
  ];
});

// MARK: - Reading a world

/** What a file does that a world may not: `imports Network`, `names Process`. */
export type Finding = { file: string; line?: number; what: string; why: string };

/** The start of each line of a source, to tell an offset's line. */
function lineStarts(source: string): number[] {
  const starts = [0];
  for (let k = 0; k < source.length; k++) if (source[k] === "\n") starts.push(k + 1);
  return starts;
}

function lineAt(starts: number[], at: number): number {
  let low = 0;
  let high = starts.length - 1;
  while (low < high) {
    const middle = (low + high + 1) >> 1;
    if (starts[middle]! <= at) low = middle;
    else high = middle - 1;
  }
  return low + 1;
}

const MODIFIERS = new Set(["public", "package", "internal", "fileprivate", "private", "open"]);
const SCOPED = new Set(["typealias", "struct", "class", "enum", "protocol", "let", "var", "func", "actor"]);

/** An import: its module, its attributes, its line, and the code it spans, attributes and all. */
type Import = { module: string; attributes: string[]; line: number; from: number; to: number };

/** Every import of a source, from its code with comments and strings blanked. */
export function importsOf(path: string, code: string): Import[] {
  const list = tokens(code);
  const found: Import[] = [];
  for (let k = 0; k < list.length; k++) {
    const t = list[k]!;
    // `import` the keyword: not a member, not a backticked name.
    if (t.text !== "import" || !t.name || code[t.at] === "`" || code[t.at - 1] === ".") continue;
    // Its attributes and modifiers, read back: `@testable`, `@_spi(Name)`, `public`, on the
    // line or the lines before.
    const attributes: string[] = [];
    let from = t.at;
    let j = k - 1;
    while (j >= 0) {
      const back = list[j]!;
      if (back.name && MODIFIERS.has(back.text)) {
        from = back.at;
        j--;
        continue;
      }
      let end = j;
      if (back.text === ")") {
        let depth = 0;
        for (; end >= 0; end--) {
          if (list[end]!.text === ")") depth++;
          else if (list[end]!.text === "(" && --depth === 0) break;
        }
        end--;
      }
      const name = list[end];
      const at = list[end - 1];
      if (name?.name && at?.text === "@" && at.at + 1 === name.at) {
        attributes.push(name.text);
        from = at.at;
        j = end - 2;
        continue;
      }
      break;
    }
    let next = k + 1;
    if (list[next]?.name && SCOPED.has(list[next]!.text)) next++;
    const module = list[next];
    if (!module?.name) throw new ParseError(`${path}:${t.line}: an import with no module`);
    let last = module;
    while (list[next + 1]?.text === "." && list[next + 2]?.name) {
      next += 2;
      last = list[next]!;
    }
    const to = last.at + (code[last.at] === "`" ? last.text.length + 2 : last.text.length);
    found.push({ module: module.text, attributes: attributes.reverse(), line: t.line, from, to });
  }
  return found;
}

/** What one Swift file of a world does that a world may not. */
export function readWorld(path: string, source: string): Finding[] {
  const findings: Finding[] = [];
  const starts = lineStarts(source);

  const imports = importsOf(path, lex(source, path));
  for (const i of imports) {
    if (!ALLOWED.includes(i.module)) {
      findings.push({
        file: path, line: i.line, what: `imports ${i.module}`,
        why: `a world imports only ${ALLOWED.slice(0, -1).join(", ")} and ${ALLOWED.at(-1)}`,
      });
    }
    for (const attribute of i.attributes.filter((a) => ATTRIBUTES.includes(a))) {
      findings.push({
        file: path, line: i.line, what: `imports ${i.module} with @${attribute}`,
        why:
          attribute === "_exported"
            ? "a world hands on no module"
            : "a world sees a module's public face, and only that",
      });
    }
  }

  // Names, in code and strings: one finding for each place, the first group's that matches it.
  // An import's names are the import's, and an #if's condition runs nothing.
  const code = lex(source, path, true);
  const skip: [number, number][] = imports.map((i) => [i.from, i.to]);
  for (const directive of code.matchAll(/^[ \t]*#(?:if|elseif)\b.*$/gm)) {
    skip.push([directive.index, directive.index + directive[0].length]);
  }
  const seen = new Set<number>();
  for (const matcher of MATCHERS) {
    for (const match of code.matchAll(matcher.pattern)) {
      const at = match.index;
      if (seen.has(at) || skip.some(([from, to]) => from <= at && at < to)) continue;
      seen.add(at);
      findings.push({
        file: path, line: lineAt(starts, at), what: `names ${matcher.says?.replace("$&", match[0]) ?? match[0]}`,
        why: `which reaches ${matcher.reaches}`,
      });
    }
  }
  return findings.sort((a, b) => (a.line ?? 0) - (b.line ?? 0));
}

// MARK: - Reading a package

/** Sources a world cannot hold, as the guard cannot read them. */
const UNREAD = new Set([".c", ".cc", ".cpp", ".cxx", ".m", ".mm", ".h", ".hh", ".hpp", ".hxx", ".s", ".S"]);

/** A package's worlds: each folder named Worlds, the Swift files in them, and what the walk found. */
export type Walk = { folders: string[]; files: string[]; findings: Finding[] };

/** Walks `sources` for folders named Worlds, reading no file outside one. */
export function walk(sources: string): Walk {
  const out: Walk = { folders: [], files: [], findings: [] };
  const visit = (dir: string, inWorld: boolean) => {
    for (const entry of readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const path = join(dir, entry.name);
      if (entry.isSymbolicLink()) {
        out.findings.push({
          file: path, what: "is a link", why: "which the guard does not follow, and Swift's build would: no link under Sources",
        });
      } else if (entry.isDirectory()) {
        const isWorld = entry.name.toLowerCase() === "worlds";
        if (isWorld && !inWorld) out.folders.push(path);
        visit(path, inWorld || isWorld);
      } else if (inWorld && entry.name.endsWith(".swift")) {
        out.files.push(path);
      } else if (inWorld && UNREAD.has(extname(entry.name))) {
        out.findings.push({ file: path, what: "is not Swift", why: "which the guard cannot read: a world is Swift only" });
      }
    }
  };
  visit(sources, false);
  return out;
}

/** Every finding in the package at `root`: its Sources, every world in them. */
export function check(root: string, read: (path: string) => string = (path) => readFileSync(path, "utf8")): Walk {
  const sources = join(root, "Sources");
  if (!existsSync(sources) || !statSync(sources).isDirectory()) throw new ParseError(`${sources}: no such folder`);
  const found = walk(sources);
  if (found.folders.length === 0) {
    throw new ParseError(`${sources}: no folder named Worlds, so there is nothing to read`);
  }
  for (const file of found.files) found.findings.push(...readWorld(file, read(file)));
  return found;
}

/** A finding in words: the file, the line, what it does and why a world may not. */
export function message(finding: Finding, base = process.cwd(), lines: number[] = []): string {
  const where = `${relative(base, finding.file)}${finding.line ? `:${finding.line}` : ""}`;
  let words = `${finding.what}, ${finding.why}`;
  const others = [...new Set(lines)].filter((line) => line !== finding.line);
  if (others.length > 0) words += `; also on line${others.length > 1 ? "s" : ""} ${others.join(", ")}`;
  return `${where}: ${words}`;
}

if (import.meta.main) {
  const root = process.argv[2];
  if (!root || process.argv.length > 3) {
    console.error("usage: bun tools/guards/worlds/guard.ts <folder of a Swift package, as app>");
    process.exit(2);
  }
  let found: Walk;
  try {
    found = check(root);
  } catch (error) {
    if (!(error instanceof ParseError)) throw error;
    console.error(`worlds: ${error.message}`);
    process.exit(2);
  }
  // One line for each file and what it does, at its first line, with the others.
  const groups = new Map<string, Finding[]>();
  for (const f of found.findings) {
    const key = `${f.file}\0${f.what}\0${f.why}`;
    groups.set(key, [...(groups.get(key) ?? []), f]);
  }
  for (const group of groups.values()) {
    console.error(message(group[0]!, process.cwd(), group.flatMap((f) => (f.line ? [f.line] : []))));
  }
  if (found.findings.length > 0) {
    console.error(
      `\nworlds: ${groups.size} finding(s) in ${new Set(found.findings.map((f) => f.file)).size} file(s). A world reads ` +
        "the Studio's state and emits intents, a place to open or a world to show; the Studio does the rest.",
    );
    process.exit(1);
  }
  console.log(
    `worlds: ${found.files.length} Swift files in ${found.folders.length} Worlds folders import and name only what a world may.`,
  );
}
