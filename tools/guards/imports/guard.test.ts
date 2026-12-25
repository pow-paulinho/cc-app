import { describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative } from "node:path";
import { type Finding, ParseError, check, lex, readManifest, readPackage, readSwift, tokens } from "./guard.ts";

const here = import.meta.dir;
const guard = join(here, "guard.ts");
const fixtures = join(here, "fixtures");
const app = join(here, "..", "..", "..", "app");

const run = (...args: string[]) => {
  const result = Bun.spawnSync(["bun", guard, ...args], { cwd: here });
  return { code: result.exitCode, out: result.stdout.toString(), err: result.stderr.toString() };
};

/** A new package folder holding these files, by their paths in it. */
function folder(files: Record<string, string>): string {
  const root = mkdtempSync(join(tmpdir(), "imports-guard-"));
  for (const [path, source] of Object.entries(files)) {
    mkdirSync(join(root, dirname(path)), { recursive: true });
    writeFileSync(join(root, path), source);
  }
  return root;
}

/** A manifest declaring these targets, `name` or `name: dependency, dependency`. */
function manifest(...targets: string[]): string {
  const lines = targets.map((t) => {
    const [name, deps] = t.split(":");
    const list = deps ? `, dependencies: [${deps.split(",").map((d) => `"${d.trim()}"`).join(", ")}]` : "";
    return `        .target(name: "${name}"${list}),`;
  });
  return ["// swift-tools-version: 6.0", "import PackageDescription", "let package = Package(", '    name: "P",', "    targets: [", ...lines, "    ]", ")", ""].join("\n");
}

const swiftFiles = (dir: string): string[] =>
  readdirSync(dir, { withFileTypes: true, recursive: true })
    .filter((e) => e.isFile() && e.name.endsWith(".swift") && e.name !== "Package.swift")
    .map((e) => join(e.parentPath, e.name));

/** A finding as the fixtures' markers write it: `file:line: Type import M or import N`. */
const said = (root: string, f: Finding) =>
  `${relative(root, f.file)}:${f.line}: ${f.type} ${f.modules.map((m) => `${f.testable ? "@testable " : ""}import ${m}`).join(" or ")}`;

/** What a planted fixture's `// expect: Type import M` and `// expect +n: …` markers expect. */
function markers(root: string): string[] {
  const out: string[] = [];
  for (const file of swiftFiles(root)) {
    readFileSync(file, "utf8")
      .split("\n")
      .forEach((line, k) => {
        const m = /\/\/ expect(?: \+(\d+))?: (.+)$/.exec(line);
        if (m) out.push(`${relative(root, file)}:${k + 1 + Number(m[1] ?? 0)}: ${m[2]}`);
      });
  }
  return out.sort();
}

const fixturesIn = (kind: "clean" | "planted") => readdirSync(join(fixtures, kind)).sort();

describe("the CC-25 break", () => {
  test("FindView without import CCTokens fails, naming the file, the line, CCIcon and CCTokens", () => {
    const { code, err } = run(join(fixtures, "planted", "cc-25"));
    expect(code).toBe(1);
    expect(err).toContain(
      "fixtures/planted/cc-25/Sources/CCForMacUI/Find/FindView.swift:12: names CCIcon, declared in CCTokens, without importing it: import CCTokens; also on line 18",
    );
  });

  test("so does the app's own FindView.swift with that one line taken out", () => {
    const file = join(app, "Sources", "CCForMacUI", "Find", "FindView.swift");
    const source = readFileSync(file, "utf8");
    expect(source).toContain("\nimport CCTokens\n");
    const broken = source.replace("\nimport CCTokens\n", "\n");
    const findings = check(readPackage(app, new Map([[file, broken]])));
    expect(findings.length).toBeGreaterThan(0);
    expect(findings.map((f) => f.type)).toContain("CCIcon");
    const lines = broken.split("\n");
    for (const f of findings) {
      expect(f.file).toBe(file);
      expect(f.modules).toEqual(["CCTokens"]);
      expect(lines[f.line - 1]).toMatch(new RegExp(`\\b${f.type}\\b`));
    }
  });

  test("reads the app, every target on every platform, in well under five seconds", () => {
    const started = performance.now();
    const pkg = readPackage(app);
    check(pkg);
    expect(performance.now() - started).toBeLessThan(5000);
    const names = pkg.targets.map((t) => t.name);
    for (const macOnly of ["CCDesign", "CCForMacUI", "CCForMacUITests", "CCForMac", "RenderScreens"]) expect(names).toContain(macOnly);
  });
});

describe("what the guard lets through", () => {
  for (const name of fixturesIn("clean")) {
    test(name, () => {
      const root = join(fixtures, "clean", name);
      expect(check(readPackage(root)).map((f) => said(root, f))).toEqual([]);
      const { code, out, err } = run(root);
      expect(err).toBe("");
      expect(code).toBe(0);
      expect(out).toContain("import every module whose types they name");
    });
  }
});

describe("each planted missing import", () => {
  for (const name of fixturesIn("planted")) {
    test(name, () => {
      const root = join(fixtures, "planted", name);
      const expected = markers(root);
      expect(expected.length).toBeGreaterThan(0);
      expect(check(readPackage(root)).map((f) => said(root, f)).sort()).toEqual(expected);
      expect(run(root).code).toBe(1);
    });
  }
});

describe("each kind of type, declared one way and named another", () => {
  const kinds: Record<string, [string, string]> = {
    struct: ["public struct Named {}", "let value: Named? = nil"],
    class: ["open class Named {}", "final class Sub: Named {}"],
    "final class": ["public final class Named {}", "let value: Named? = nil"],
    enum: ["public enum Named { case one }", "let value = Named.one"],
    protocol: ["public protocol Named {}", "struct Conforms: Named {}"],
    actor: ["public actor Named {}", "let value: Named? = nil"],
    typealias: ["public typealias Named = Int", "let value: Named = 1"],
    package: ["package struct Named {}", "let value: Named? = nil"],
    "attributed": ["@available(macOS 13, *) @MainActor public struct Named {}", "let value: Named.Type? = nil"],
    "a backticked name": ["public struct `Named` {}", "let value: `Named`? = nil"],
  };
  for (const [kind, [declared, named]] of Object.entries(kinds)) {
    test(kind, () => {
      const files = { "Package.swift": manifest("Lib", "App: Lib"), "Sources/Lib/Lib.swift": `${declared}\n` };
      const without = folder({ ...files, "Sources/App/App.swift": `import Foundation\n${named}\n` });
      expect(check(readPackage(without)).map((f) => said(without, f))).toEqual(["Sources/App/App.swift:2: Named import Lib"]);
      const withIt = folder({ ...files, "Sources/App/App.swift": `import Lib\n${named}\n` });
      expect(check(readPackage(withIt))).toEqual([]);
    });
  }

  test("an internal, file-private or private type is no other module's to name", () => {
    for (const access of ["", "internal ", "fileprivate ", "private "]) {
      const root = folder({
        "Package.swift": manifest("Lib", "App: Lib"),
        "Sources/Lib/Lib.swift": `${access}struct Named {}\n`,
        "Sources/App/App.swift": "let value: Named? = nil\n",
      });
      expect(check(readPackage(root))).toEqual([]);
    }
  });
});

describe("reading Swift", () => {
  test("blanks comments and the text of strings, and keeps every offset and line", () => {
    const source = 'let a = "CCIcon" // CCIcon\n/* CCIcon /* nested */ CCIcon */ let b = 1\n';
    const code = lex(source);
    expect(code.length).toBe(source.length);
    expect(code.split("\n").length).toBe(source.split("\n").length);
    expect(code).not.toContain("CCIcon");
    expect(code).toContain("let b = 1");
  });

  test("keeps what an interpolation holds as code, strings inside it blanked", () => {
    expect(lex('"a \\(CCIcon.close) b"')).toContain("CCIcon.close");
    expect(lex('"a \\("CCIcon") b"')).not.toContain("CCIcon");
    expect(lex('"\\("x \\(CCIcon.close)")"')).toContain("CCIcon.close");
    expect(lex('#"\\#(CCIcon.close) \\(Text)"#')).toContain("CCIcon.close");
    expect(lex('#"\\#(CCIcon.close) \\(Text)"#')).not.toContain("Text");
  });

  test("reads raw, multi-line and escaped strings, and regex literals", () => {
    expect(lex('let a = #"a "quoted" CCIcon"#; let b = 1')).toContain("let b = 1");
    expect(lex('let a = """\n  CCIcon " "" \\"""\n  """\nlet b = 1')).not.toContain("CCIcon");
    expect(lex('let a = """\n  CCIcon " "" \\"""\n  """\nlet b = 1')).toContain("let b = 1");
    expect(lex('let a = "\\" CCIcon"; let b = 1')).not.toContain("CCIcon");
    expect(lex("let r = #/CCIcon/#; let b = 1")).not.toContain("CCIcon");
  });

  test("counts lines across comments and multi-line strings", () => {
    const list = tokens(lex('/*\n*/\nlet a = """\n\n"""\nlet CCIcon = 1'));
    expect(list.find((t) => t.text === "CCIcon")?.line).toBe(6);
  });

  test("a comment, a string or a brace that never closes is an error, not a pass", () => {
    for (const source of ["/* open", '"open', '"""\nopen', '"\\(open"', "struct A {", "}", "#/open"]) {
      expect(() => readSwift("A.swift", source)).toThrow(ParseError);
    }
  });

  test("lists the top-level types with their access, and not the nested ones", () => {
    const file = readSwift(
      "A.swift",
      [
        "public struct A { struct Inner {} }",
        "open class B {}",
        "package enum C {}",
        "enum D {}",
        "private protocol E {}",
        "@MainActor public final class F {}",
        "extension A { public struct G {} }",
        "let actor = 1",
        "actor H {}",
      ].join("\n"),
    );
    expect(file.declarations.map((d) => `${d.name} ${d.access}`)).toEqual([
      "A public",
      "B open",
      "C package",
      "D internal",
      "E file",
      "F public",
      "H internal",
    ]);
  });

  test("reads every form of an import", () => {
    const file = readSwift(
      "A.swift",
      "import A\n@testable import B\n@_exported import C\npublic import D\nimport struct E.Thing\n@preconcurrency import F.Sub\n",
    );
    expect(file.imports.map((i) => [i.module, i.testable, i.exported, i.scoped ?? null])).toEqual([
      ["A", false, false, null],
      ["B", true, false, null],
      ["C", false, true, null],
      ["D", false, false, null],
      ["E", false, false, "Thing"],
      ["F", false, false, null],
    ]);
  });
});

describe("reading the manifest", () => {
  test("reads every target, under #if too, with its folder and its dependencies", () => {
    const targets = readManifest(
      [
        "// .target(name: \"Ghost\") in a comment is not a target",
        "var targets: [Target] = [",
        '    .target(name: "A"),',
        '    .target(name: "B", dependencies: ["A", .target(name: "C"), .byName(name: "D"), .product(name: "E", package: "e")]),',
        '    .testTarget(name: "BTests", dependencies: ["B"]),',
        "]",
        "#if os(macOS)",
        'targets.append(.executableTarget(name: "App", dependencies: ["B"], path: "Sources/TheApp"))',
        'targets.append(.target(name: "C", publicHeadersPath: "headers"))',
        'targets.append(.target(name: "D", resources: [.copy("Resources/x.strings")]))',
        "#endif",
      ].join("\n"),
    );
    expect(targets.map((t) => [t.name, t.kind, t.path, t.dependencies.join(" "), t.publicHeadersPath])).toEqual([
      ["A", "target", "Sources/A", "", "include"],
      ["B", "target", "Sources/B", "A C D", "include"],
      ["BTests", "testTarget", "Tests/BTests", "B", "include"],
      ["App", "executableTarget", "Sources/TheApp", "B", "include"],
      ["C", "target", "Sources/C", "", "headers"],
      ["D", "target", "Sources/D", "", "include"],
    ]);
  });

  test("reads the app's manifest: every target, and each one's folder exists", () => {
    const pkg = readPackage(app);
    expect(pkg.targets.length).toBeGreaterThanOrEqual(17);
    expect(pkg.targets.find((t) => t.name === "CCForMacUI")?.dependencies).toContain("CCTokens");
  });
});

describe("what the guard cannot read is an error", () => {
  test("no folder, or more than one, is a usage error", () => {
    expect(run().code).toBe(2);
    expect(run("app", "more").code).toBe(2);
  });

  test("a folder with no manifest", () => {
    const root = folder({ "Sources/A/A.swift": "struct A {}\n" });
    const { code, err } = run(root);
    expect(code).toBe(2);
    expect(err).toContain("Package.swift: no such file");
  });

  test("a target whose folder is not there", () => {
    const { code, err } = run(folder({ "Package.swift": manifest("A", "B: A"), "Sources/A/A.swift": "struct A {}\n" }));
    expect(code).toBe(2);
    expect(err).toContain("the target B has no folder at Sources/B");
  });

  test("a Swift file in no target's folder, which a reading of the manifest missed", () => {
    const root = folder({ "Package.swift": manifest("A"), "Sources/A/A.swift": "struct A {}\n", "Sources/Stray/S.swift": "struct S {}\n" });
    const { code, err } = run(root);
    expect(code).toBe(2);
    expect(err).toContain("Sources/Stray/S.swift: in no target's folder");
  });

  test("a source it cannot lex", () => {
    const root = folder({ "Package.swift": manifest("A"), "Sources/A/A.swift": "let a = 1\n/* never closed\n" });
    const { code, err } = run(root);
    expect(code).toBe(2);
    expect(err).toContain("A.swift:2: a block comment that does not close");
  });
});
