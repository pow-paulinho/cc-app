import { describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative, sep } from "node:path";
import { ALLOWED, type Finding, ParseError, RULES, check, importsOf, readWorld, walk } from "./guard.ts";
import { lex } from "../imports/guard.ts";

const here = import.meta.dir;
const guard = join(here, "guard.ts");
const fixtures = join(here, "fixtures");
const app = join(here, "..", "..", "..", "app");

const run = (...args: string[]) => {
  const result = Bun.spawnSync([process.execPath, guard, ...args], { cwd: here });
  return { code: result.exitCode, out: result.stdout.toString(), err: result.stderr.toString() };
};

/** A new package folder holding these files, by their paths in it. */
function folder(files: Record<string, string>): string {
  const root = mkdtempSync(join(tmpdir(), "worlds-guard-"));
  for (const [path, source] of Object.entries(files)) {
    mkdirSync(join(root, dirname(path)), { recursive: true });
    writeFileSync(join(root, path), source);
  }
  return root;
}

const swiftFiles = (dir: string): string[] =>
  readdirSync(dir, { withFileTypes: true, recursive: true })
    .filter((e) => e.isFile() && e.name.endsWith(".swift"))
    .map((e) => join(e.parentPath, e.name));

/** Whether a path lies in a folder named Worlds, in any letter case. */
const inWorld = (path: string) => path.split(sep).some((part) => part.toLowerCase() === "worlds");

/** A finding as the fixtures' markers write it: `file:line: names Process`. */
const said = (root: string, f: Finding) => `${relative(root, f.file)}${f.line ? `:${f.line}` : ""}: ${f.what}`;

/** What a planted fixture's `// expect: names A | imports B` and `// expect -1: …` markers expect. */
function markers(root: string): string[] {
  const out: string[] = [];
  for (const file of swiftFiles(root)) {
    readFileSync(file, "utf8")
      .split("\n")
      .forEach((line, k) => {
        const m = /\/\/ expect(?: ([+-]\d+))?: (.+)$/.exec(line);
        if (!m) return;
        for (const what of m[2]!.split(" | ")) out.push(`${relative(root, file)}:${k + 1 + Number(m[1] ?? 0)}: ${what}`);
      });
  }
  return out.sort();
}

const fixturesIn = (kind: "clean" | "planted") => readdirSync(join(fixtures, kind)).sort();

/** The findings of one file of a world. */
const world = (source: string) => readWorld("World.swift", source);

describe("what the guard lets through", () => {
  for (const name of fixturesIn("clean")) {
    test(name, () => {
      const root = join(fixtures, "clean", name);
      expect(check(root).findings.map((f) => said(root, f))).toEqual([]);
      const { code, out, err } = run(root);
      expect(err).toBe("");
      expect(code).toBe(0);
      // One line, and nothing else.
      expect(out.trimEnd().split("\n")).toEqual(["worlds: 1 Swift files in 1 Worlds folders import and name only what a world may."]);
    });
  }
});

describe("each planted world", () => {
  for (const name of fixturesIn("planted")) {
    test(name, () => {
      const root = join(fixtures, "planted", name);
      const expected = markers(root);
      expect(expected.length).toBeGreaterThan(0);
      expect(check(root).findings.map((f) => said(root, f)).sort()).toEqual(expected);
      const { code, err } = run(root);
      expect(code).toBe(1);
      expect(err).toContain("A world reads the Studio's state and emits intents");
    });
  }

  test("says the file, the line, what it does and why a world may not, once for each name", () => {
    const { err } = run(join(fixtures, "planted", "imports"));
    expect(err).toContain(
      "fixtures/planted/imports/Sources/CCForMacUI/Worlds/Imports.swift:11: imports Network, a world imports only " +
        "Foundation, SwiftUI, CCStudioModel, CCBoardView, CCDesign and CCTokens\n",
    );
    expect(err).toContain(
      "Imports.swift:19: imports CCStudioModel with @testable, a world sees a module's public face, and only that\n",
    );
    const process = run(join(fixtures, "planted", "process")).err;
    expect(process).toContain(
      "fixtures/planted/process/Sources/CCStudioModel/Worlds/Spawn.swift:10: names system(_:), which reaches a process " +
        "or another app; also on line 11\n",
    );
    expect(process).toContain("\nworlds: 10 finding(s) in 1 file(s).");
  });
});

describe("the app", () => {
  test("passes, reading both Worlds folders and every Swift file in them", () => {
    const found = check(app);
    expect(found.findings.map((f) => said(app, f))).toEqual([]);
    expect(found.folders.map((f) => relative(app, f))).toEqual([
      join("Sources", "CCForMacUI", "Worlds"),
      join("Sources", "CCStudioModel", "Worlds"),
    ]);
    expect(found.files.sort()).toEqual(found.folders.flatMap(swiftFiles).sort());
    expect(found.files.map((f) => relative(app, f))).toContain(join("Sources", "CCStudioModel", "Worlds", "WorldPresenter.swift"));
    expect(found.files.map((f) => relative(app, f))).toContain(join("Sources", "CCForMacUI", "Worlds", "StudioWorld.swift"));
    const { code, out, err } = run(app);
    expect(err).toBe("");
    expect(code).toBe(0);
    expect(out).toBe(`worlds: ${found.files.length} Swift files in 2 Worlds folders import and name only what a world may.\n`);
  });

  test("reads no file outside a Worlds folder", () => {
    const read: string[] = [];
    check(app, (path) => {
      read.push(path);
      return readFileSync(path, "utf8");
    });
    expect(read.length).toBeGreaterThan(0);
    expect(read.filter((path) => !inWorld(relative(app, path)))).toEqual([]);
    // The Studio's mapping of an intent, the world's key and its store are outside, where they
    // may name what they need.
    expect(read.map((path) => relative(app, path))).not.toContain(join("Sources", "CCStudioModel", "StudioActions.swift"));
  });

  test("so a file outside one that names everything, and one it could not lex, are not read", () => {
    const root = join(fixtures, "clean", "outside");
    const found = walk(join(root, "Sources"));
    expect(found.files.map((f) => relative(root, f))).toEqual([join("Sources", "CCForMacUI", "Worlds", "Clean.swift")]);
    expect(found.findings).toEqual([]);
    expect(() => lex(readFileSync(join(root, "Sources", "CCForMacUI", "Broken.swift"), "utf8"))).toThrow(ParseError);
  });

  test("its own words are the room's: no world file says a name a world may not, even in a string", () => {
    for (const file of check(app).files) {
      expect(readWorld(file, readFileSync(file, "utf8"))).toEqual([]);
    }
  });
});

/** An example of each family, and of each name, as code a world would write. */
function examples(): { group: string; kind: string; rule: string; example: string; says: string }[] {
  const out: { group: string; kind: string; rule: string; example: string; says: string }[] = [];
  const sample = (source: string) => source.replaceAll("\\p{Lu}", "Thing");
  for (const group of RULES) {
    for (const name of group.names ?? []) out.push({ group: group.reaches, kind: "name", rule: name, example: name, says: name });
    for (const prefix of group.prefixes ?? []) {
      const example = `${sample(prefix)}${sample(prefix).endsWith("Thing") ? "" : "Thing"}`;
      out.push({ group: group.reaches, kind: "prefix", rule: prefix, example, says: example });
    }
    for (const part of group.parts ?? []) {
      const example = `Head${part}Tail`;
      out.push({ group: group.reaches, kind: "part", rule: part, example, says: example });
    }
    for (const form of group.forms ?? []) {
      // What the finding says: the form's words, with the name the example calls.
      const called = /([\p{L}_]+)\s*\(/u.exec(form.example)?.[1] ?? "";
      const says = form.says.replace("$&", called);
      out.push({ group: group.reaches, kind: "form", rule: says, example: form.example, says });
    }
  }
  return out;
}

describe("every name a world may not use", () => {
  const all = examples();

  test("each group has names, and no name is listed twice", () => {
    expect(RULES.map((g) => g.reaches)).toEqual([
      "the network",
      "a process or another app",
      "the Keychain",
      "the disk",
      "the defaults",
      "the browser",
      "the pasteboard",
      "the notification centers",
      "the core, the app's one link to CC",
      "a decision",
      "code by name",
    ]);
    const names = RULES.flatMap((g) => [...(g.names ?? []), ...(g.prefixes ?? []), ...(g.parts ?? [])]);
    expect(names.length).toBe(new Set(names).size);
    // The coordinator's list, every one of them.
    for (const name of [
      "URLSession", "URLRequest", "NWConnection", "CFNetwork", "Process", "NSTask", "posix_spawn", "fork()", "execv",
      "execve", "execvp", 'system("ls")', "popen", "SecItemAdd", "kSecClass", "KeyStore", "Keychain", "FileManager",
      "FileHandle", "UserDefaults", "AppDefaults", "NSWorkspace", "openURL", "ProposedWrite", "BoardWrite",
      "StudioAction", "CoreLink", "CCCoreLink", "NSClassFromString", "NSSelectorFromString", "dlopen", "dlsym",
      "objc_getClass", "x.perform(y)",
    ]) {
      expect(world(`let value = ${name}\n`).length, name).toBeGreaterThan(0);
    }
  });

  for (const { group, kind, rule, example, says } of all) {
    test(`${kind} ${rule}: in code and in strings, and not in comments`, () => {
      // In code, it names what it reaches.
      const found = world(`let value = ${example}\n`);
      expect(found.map((f) => `${f.what}, ${f.why}`)).toContain(`names ${says}, which reaches ${group}`);
      // On a later line, on that line.
      expect(world(`import SwiftUI\n\nlet value = ${example}\n`).find((f) => f.what === `names ${says}`)?.line).toBe(3);
      // In a comment, never.
      expect(world(`// ${example}\n/* ${example} /* ${example} */ */\n/// ${example}\nlet value = 1\n`)).toEqual([]);
      // In a string, as a name handed to a lookup would be; forms are calls, not words.
      if (kind !== "form") {
        expect(world(`let value = "${example}"\n`).map((f) => f.what)).toContain(`names ${says}`);
        expect(world(`let value = "a \\(${example}) b"\n`).map((f) => f.what)).toContain(`names ${says}`);
      }
    });
  }

  test("a name counts only whole: touched by a letter, a digit or an underscore, it is another name", () => {
    for (const { kind, example } of all.filter((e) => e.kind === "name")) {
      for (const touched of [`x${example}`, `${example}x`, `_${example}`, `${example}_`, `${example}2`, `X${example}`]) {
        expect(world(`let value = ${touched}\n`).map((f) => f.what), `${kind} ${example} as ${touched}`).not.toContain(
          `names ${example}`,
        );
      }
    }
  });

  test("a prefix family counts a name that starts so, and none that only holds it", () => {
    const parts = RULES.flatMap((g) => g.parts ?? []);
    for (const { example } of all.filter((e) => e.kind === "prefix")) {
      expect(world(`let value = ${example}More\n`).map((f) => f.what)).toContain(`names ${example}More`);
      // CFWriteStream holds Write, which counts wherever it is.
      if (parts.some((part) => example.includes(part))) continue;
      expect(world(`let value = x${example}\n`), `x${example}`).toEqual([]);
    }
  });

  test("a part counts wherever it is, in its letter case", () => {
    for (const { rule } of all.filter((e) => e.kind === "part")) {
      expect(world(`let value = ${rule}\n`).map((f) => f.what)).toContain(`names ${rule}`);
      expect(world(`let value = my${rule}s\n`).map((f) => f.what)).toContain(`names my${rule}s`);
      expect(world(`let value = ${rule.toLowerCase()}\n`)).toEqual([]);
    }
  });

  test("a common word counts only as the call that reaches, not as a member, a declaration or a word", () => {
    const calls = ['system("ls")', "fork()", "socket(2, 1, 0)", 'open("/tmp/x", 0)', "x.perform(y)"];
    for (const call of calls) expect(world(`let value = ${call}\n`).length, call).toBe(1);
    for (const fine of [
      "Font.system(size: 12)",
      ".system(.body)",
      "let system = 1",
      "func system(size: Int) -> Int { size }",
      "fork(at: place)",
      "let fork = 1",
      "func fork() {}",
      "board.socket(1)",
      "let socket = 1",
      "intent.open(place)",
      "emit(.open(place))",
      'func open(_ name: String) {}',
      "func perform() {}",
      "let performance = 1",
      "rows.append(contentsOf: more)",
      "rows.insert(contentsOf: more, at: 0)",
      "let selector = 1",
      "store.value(for: key)",
      "text.write(into: buffer)",
    ]) {
      expect(world(`${fine}\n`), fine).toEqual([]);
    }
  });

  test("a world's own words are its own: Desk, Store, Core, Pair, Session, NW", () => {
    for (const own of ["struct Desk {}", "struct PositionStore {}", "struct CoreGlow {}", "struct PairOfDesks {}", "let sessions = 0", "struct NWCorner {}"]) {
      expect(world(`${own}\n`), own).toEqual([]);
    }
  });

  test("an #if's condition runs nothing, and what it holds is read", () => {
    expect(world("#if canImport(LocalAuthentication)\nlet a = 1\n#elseif os(Linux)\nlet b = 2\n#endif\n")).toEqual([]);
    expect(world("#if os(macOS)\nlet defaults = UserDefaults.standard\n#endif\n").map((f) => `${f.line}: ${f.what}`)).toEqual([
      "2: names UserDefaults",
    ]);
  });
});

describe("every import a world may not make", () => {
  const forbidden = [
    "Network", "AppKit", "Security", "LocalAuthentication", "Combine", "CCCoreLink", "CCPairing", "CCFixtures",
    "CCForMacUI", "Darwin", "Glibc", "WebKit", "os", "OSLog", "UniformTypeIdentifiers", "ServiceManagement",
    "UserNotifications", "ApplicationServices", "Carbon", "Dispatch", "SystemConfiguration", "XCTest", "Testing",
  ];

  test("any module but the six", () => {
    for (const module of forbidden) {
      expect(world(`import ${module}\n`).map((f) => `${f.line}: ${f.what}`), module).toEqual([`1: imports ${module}`]);
    }
  });

  test("in any form, under any #if", () => {
    for (const source of [
      "import struct Network.NWConnection",
      "import func Darwin.fork",
      "import class AppKit.NSWorkspace",
      "import Network.NWConnection",
      "public import Network",
      "internal import Network",
      "@preconcurrency import Network",
      "import `Network`",
      "#if canImport(Network)\nimport Network\n#endif",
      "#if false\nimport Network\n#endif",
    ]) {
      const found = world(`${source}\n`);
      expect(found.length, source).toBe(1);
      expect(found[0]!.what, source).toMatch(/^imports (Network|Darwin|AppKit)$/);
    }
  });

  test("with @testable, @_spi or @_exported, even of a module a world may import", () => {
    expect(world("@testable import CCStudioModel\n").map((f) => f.what)).toEqual(["imports CCStudioModel with @testable"]);
    expect(world("@testable\nimport CCStudioModel\n").map((f) => `${f.line}: ${f.what}`)).toEqual([
      "2: imports CCStudioModel with @testable",
    ]);
    expect(world("@_spi(Testing) import CCDesign\n").map((f) => f.what)).toEqual(["imports CCDesign with @_spi"]);
    expect(world("@_exported import SwiftUI\n").map((f) => f.what)).toEqual(["imports SwiftUI with @_exported"]);
    expect(world("@testable @_exported import Network\n").map((f) => f.what)).toEqual([
      "imports Network",
      "imports Network with @testable",
      "imports Network with @_exported",
    ]);
  });

  test("the six, in every form, pass", () => {
    for (const module of ALLOWED) {
      for (const form of [`import ${module}`, `@preconcurrency import ${module}`, `public import ${module}`, `import struct ${module}.Thing`]) {
        expect(world(`${form}\n`), form).toEqual([]);
      }
    }
  });

  test("an import in a comment or a string is none", () => {
    expect(world('// import Network\n/* import Network */\nlet words = "import Network"\n')).toEqual([]);
  });

  test("the names in an import are the import's", () => {
    expect(world("import func Darwin.fork\n").map((f) => f.what)).toEqual(["imports Darwin"]);
    expect(world("import struct SwiftUI.Link\n")).toEqual([]);
  });

  test("reads every form of an import", () => {
    const code = lex(
      "import A\n@testable import B\n@_exported import C\npublic import D\nimport struct E.Thing\n@_spi(S) @preconcurrency import F.Sub\n" +
        "@testable\ninternal import G\nimport `H`\n",
    );
    expect(importsOf("A.swift", code).map((i) => [i.module, i.attributes.join(" "), i.line])).toEqual([
      ["A", "", 1],
      ["B", "testable", 2],
      ["C", "_exported", 3],
      ["D", "", 4],
      ["E", "", 5],
      ["F", "_spi preconcurrency", 6],
      ["G", "testable", 8],
      ["H", "", 9],
    ]);
  });
});

describe("what the guard cannot read", () => {
  test("no folder, or more than one, is a usage error", () => {
    expect(run().code).toBe(2);
    expect(run("app", "more").code).toBe(2);
  });

  test("a folder with no Sources", () => {
    const { code, err } = run(folder({ "README.md": "nothing\n" }));
    expect(code).toBe(2);
    expect(err).toContain("Sources: no such folder");
  });

  test("Sources with no folder named Worlds: the guard would read nothing", () => {
    const { code, err } = run(folder({ "Sources/A/A.swift": "import Network\n" }));
    expect(code).toBe(2);
    expect(err).toContain("no folder named Worlds, so there is nothing to read");
  });

  test("a world it cannot lex", () => {
    const { code, err } = run(folder({ "Sources/A/Worlds/W.swift": "let a = 1\n/* never closed\n" }));
    expect(code).toBe(2);
    expect(err).toContain("W.swift:2: a block comment that does not close");
  });

  test("an import with no module", () => {
    const { code, err } = run(folder({ "Sources/A/Worlds/W.swift": "import\n" }));
    expect(code).toBe(2);
    expect(err).toContain("W.swift:1: an import with no module");
  });

  test("a C or Objective-C source in a Worlds folder fails: a world is Swift only", () => {
    for (const name of ["Bridge.m", "Bridge.mm", "Bridge.c", "Bridge.h", "Bridge.cpp"]) {
      const root = folder({ "Sources/A/Worlds/W.swift": "import SwiftUI\n", [`Sources/A/Worlds/${name}`]: "void f(void) {}\n" });
      const { code, err } = run(root);
      expect(code, name).toBe(1);
      expect(err).toContain(`Worlds/${name}: is not Swift, which the guard cannot read: a world is Swift only`);
    }
    // A resource is no source.
    expect(run(folder({ "Sources/A/Worlds/W.swift": "import SwiftUI\n", "Sources/A/Worlds/desk.png": "png" })).code).toBe(0);
  });

  test("a link anywhere under Sources fails: the guard does not follow it, and Swift's build would", () => {
    for (const at of ["Sources/A/Worlds/Linked.swift", "Sources/A/Elsewhere"]) {
      const root = folder({ "Sources/A/Worlds/W.swift": "import SwiftUI\n", "Outside/Effects.swift": "import Network\n" });
      mkdirSync(join(root, dirname(at)), { recursive: true });
      symlinkSync(join(root, "Outside", at.endsWith(".swift") ? "Effects.swift" : ""), join(root, at));
      const { code, err } = run(root);
      expect(code, at).toBe(1);
      expect(err).toContain(`${at.split("/").at(-1)}: is a link, which the guard does not follow`);
    }
  });
});
