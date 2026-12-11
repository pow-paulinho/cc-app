import { describe, expect, test } from "bun:test";
import { mkdtempSync, mkdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { type Rule, lex, rawNumbers, scan, scanSource } from "./guard.ts";

const here = import.meta.dir;
const guard = join(here, "guard.ts");

/** A new folder holding these files, by their paths in it. */
function folder(files: Record<string, string>): string {
  const root = mkdtempSync(join(tmpdir(), "no-raw-values-"));
  for (const [path, source] of Object.entries(files)) {
    mkdirSync(join(root, dirname(path)), { recursive: true });
    writeFileSync(join(root, path), source);
  }
  return root;
}

/** The rules a single line of Swift breaks, in an ordinary file of the app. */
const rules = (line: string, file = "app/Sources/CCForMac/View.swift") => scanSource(file, `${line}\n`).map((f) => f.rule);

// Each kind the guard fails on, with lines that must fail and lines that must not.
const kinds: Record<Exclude<Rule, "waiver">, { fails: string[]; passes: string[] }> = {
  colour: {
    fails: [
      "let brand = Color(red: 0.41, green: 0.24, blue: 1)",
      "let brand = Color(.sRGB, red: 0.41, green: 0.24, blue: 1, opacity: 1)",
      "let brand = NSColor(srgbRed: 0.41, green: 0.24, blue: 1, alpha: 1)",
      "let grey = NSColor(white: 0.5, alpha: 1)",
      'let brand = Color(hex: "#693DFF")',
      "let brand = 0x693DFF",
      "let brand = #colorLiteral(red: 0.41, green: 0.24, blue: 1, alpha: 1)",
      "Text(title).foregroundColor(.secondary)",
      "Text(title).foregroundStyle(Color.gray)",
      "view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor",
      ".shadow(color: .black, radius: CCLayer.scrimBlur)",
      'let tint = Color("Brand")',
      "let brand = CCRGBA(red: 105, green: 61, blue: 255, alpha: 1)",
      "let brand = Color.cc(CCRGBA(red: 0x69, green: 0x3D, blue: 0xFF, alpha: 1))",
      "RoundedRectangle(cornerRadius: CCRadius.radiusMd).strokeBorder(.red, lineWidth: 1)",
      "Text(title).overlay(.red)",
      "let fill = LinearGradient(colors: [.purple, .blue], startPoint: .top, endPoint: .bottom)",
      "let stops = Gradient(colors: [CCColor.primary, .blue])",
      "let red = Color(nsColor: .systemRed)",
      "let blue = Color(.systemBlue)",
      "let ink = NSColor(deviceCyan: 1, magenta: 0, yellow: 0, black: 0, alpha: 1)",
      "extension View { func alarming() -> some View { foregroundStyle(.red) } }",
      "Badge(text: label, color: .blue)",
    ],
    passes: [
      "Text(title).foregroundStyle(CCColor.textSecondary)",
      "let fill = NSColor.cc(.primary)",
      "let fill = Color(nsColor: .cc(token))",
      "let fill = Color(.sRGB, red: Double(color.red) / Double(UInt8.max), green: g, blue: b, opacity: color.alpha)",
      "let mask: UInt8 = 0xFF",
      "let clear = CCRGBA(red: 0, green: 0, blue: 0, alpha: 0)",
      "Badge(text: label, color: .primary)",
      "Divider().ccStroke(color: .secondary)",
      "let fill = LinearGradient(colors: [.cc(.primary), .cc(.secondary)], startPoint: .top, endPoint: .bottom)",
      "Text(title).background(Color.clear)",
      'Text("#496")',
    ],
  },
  "font-size": {
    fails: [
      "Text(title).font(.system(size: 13))",
      'Text(title).font(.custom("Plus Jakarta Sans", size: 15))',
      "let font = NSFont.systemFont(ofSize: 13)",
      'let font = NSFont(name: "PlusJakartaSans-Regular", size: 15)',
      "let bigger = font.withSize(20)",
      "Text(title).font(.headline)",
      "Text(title).font(Font.body)",
      "Text(title).font(.system(.title))",
      "let font = Font.system(.body, design: .monospaced)",
      "let style: Font = .system(.headline)",
      "let font = NSFont.preferredFont(forTextStyle: .body)",
      'Text(title).font(.custom("Plus Jakarta Sans", fixedSize: 13))',
    ],
    passes: [
      "Text(title).ccTextStyle(.body)",
      "let font = NSFont.systemFont(ofSize: size, weight: weight)",
      "let size = NSFont.systemFontSize",
    ],
  },
  spacing: {
    fails: [
      "Text(title).padding(12)",
      "Text(title).padding(.horizontal, 8)",
      "Text(title).padding(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))",
      "VStack(spacing: 8) { content }",
      "HStack(alignment: .top, spacing: CCSpace.space2 * 2) { content }",
      "Spacer(minLength: 16)",
      "stack.spacing = 6",
      "Text(title).lineSpacing(4)",
      "Text(title).padding(0x10)",
      "extension View { func card() -> some View { padding(12) } }",
      "VStack(spacing:\n    8) { content }",
      "CCCard(padding: 12)",
      "view.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16)",
      "Text(title).safeAreaPadding(12)",
      "style.lineSpacing = 4",
    ],
    passes: [
      "Text(title).padding(CCSpace.space4)",
      "Text(title).padding(.horizontal)",
      "VStack(spacing: 0) { content }",
      "VStack(spacing: CCSpace.space2) { content }",
      "func padding(_ length: CGFloat = 8) -> some View { self }",
    ],
  },
  "corner-radius": {
    fails: [
      "RoundedRectangle(cornerRadius: 6)",
      "RoundedRectangle(cornerRadius: 6, style: .continuous)",
      "Text(title).cornerRadius(10)",
      "view.layer?.cornerRadius = 10",
      "NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)",
      "UnevenRoundedRectangle(topLeadingRadius: 18)",
      "let path = CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil)",
      "extension View { func rounded() -> some View { cornerRadius(6) } }",
    ],
    passes: ["RoundedRectangle(cornerRadius: CCRadius.radiusMd)", "RoundedRectangle(cornerRadius: 0)"],
  },
  shadow: {
    fails: [
      "Text(title).shadow(radius: 4)",
      "Text(title).shadow(color: shade, radius: 8, x: 0, y: 4)",
      "Text(title).blur(radius: 6)",
      "view.layer?.shadowRadius = 4",
      "view.layer?.shadowOffset = CGSize(width: 0, height: 2)",
      "shadow.shadowBlurRadius = 6",
      "extension View { func lifted() -> some View { shadow(radius: 4) } }",
    ],
    passes: [
      "Text(title).ccShadow(.shadowMd, in: shape)",
      "Text(title).blur(radius: CCLayer.scrimBlur)",
      "view.layer?.shadowOpacity = 0",
    ],
  },
  duration: {
    fails: [
      "let fade = Animation.easeOut(duration: 0.2)",
      "let morph = Animation.timingCurve(0.77, 0, 0.175, 1, duration: 0.28)",
      "context.duration = 0.25",
      "let late = fade.delay(0.1)",
      "let bounce = Animation.spring(response: 0.3, dampingFraction: 0.8)",
      "let bounce = Animation.interpolatingSpring(stiffness: 100, damping: 10)",
      "let curve = Animation.timingCurve(0.77, 0, 0.175, 1)",
      "let spring = Spring(mass: 1, stiffness: 100, damping: 10)",
      "let curve = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)",
    ],
    passes: ["let fade = CCMotion.spec(.easeOut, .durFast, trigger: .pointer, settings: settings)", "public let duration: TimeInterval"],
  },
  animation: {
    fails: [
      "Text(title).animation(.default, value: open)",
      "withAnimation { open.toggle() }",
      "withTransaction(transaction) { open.toggle() }",
      "NSAnimationContext.runAnimationGroup { _ in }",
      "view.animator().alphaValue = 0",
      "extension View { func faded(_ on: Bool) -> some View { animation(.default, value: on) } }",
      "Text(title).transaction { $0.animation = .default }",
      "Text(title).phaseAnimator([false, true]) { view, phase in view }",
      "CATransaction.begin()",
    ],
    passes: [
      "Text(title).ccAnimation(.easeOut, .durFast, value: open)",
      "CCMotion.perform(.easeOut, .durFast, trigger: .current, settings: motion) { open.toggle() }",
      "func animation(for token: CCDurationToken) -> Double { .cc(token) }",
    ],
  },
  "kit-name": {
    fails: [
      "Text(title).foregroundStyle(CCColor.textMeta)",
      "let ground = Theme.night",
      "let wash = nightWash",
      'let token = "night-wash"',
      'let style = "text-meta"',
      'let style = "var(--night)"',
    ],
    passes: ['Text("Good night")', "let tonight = midnight", "let meta = metadata", 'Text("Night")'],
  },
};

describe("each kind of raw value", () => {
  for (const [kind, { fails, passes }] of Object.entries(kinds)) {
    for (const line of fails) {
      test(`${kind} fails: ${line}`, () => {
        expect(rules(line)).toEqual([kind as Rule]);
      });
    }
    for (const line of passes) {
      test(`${kind} passes: ${line}`, () => {
        expect(rules(line)).toEqual([]);
      });
    }
  }
});

describe("the planted fixture", () => {
  test("has one case of each kind, each found on its line", () => {
    const { findings } = scan(join(here, "fixtures", "planted"), here);
    expect(findings.map((f) => [f.line, f.rule])).toEqual([
      [7, "duration"],
      [11, "colour"],
      [12, "font-size"],
      [13, "spacing"],
      [14, "corner-radius"],
      [15, "shadow"],
      [16, "animation"],
      [17, "kit-name"],
      [18, "waiver"],
    ]);
    const kindsFound = new Set(findings.map((f) => f.rule));
    for (const kind of Object.keys(kinds)) expect(kindsFound.has(kind as Rule)).toBe(true);
  });

  test("fails the command", () => {
    const run = Bun.spawnSync(["bun", guard, join(here, "fixtures", "planted")]);
    expect(run.exitCode).toBe(1);
    expect(run.stderr.toString()).toContain("9 raw value(s)");
  });
});

describe("what the guard lets through", () => {
  test("tokens, comments, strings, waivers with a reason, Generated/ and the motion helper", () => {
    const run = Bun.spawnSync(["bun", guard, join(here, "fixtures", "clean")]);
    expect(run.stderr.toString()).toBe("");
    expect(run.exitCode).toBe(0);
    expect(scan(join(here, "fixtures", "clean"), here)).toEqual({ files: 2, findings: [] });
  });

  test("a waiver holds only on its own line, and only with a reason", () => {
    expect(rules("Text(title).padding(3) // no-raw-values: the system inset, measured")).toEqual([]);
    expect(rules("Text(title).padding(3) // no-raw-values: because")).toEqual(["spacing", "waiver"]);
    expect(scanSource("View.swift", "// no-raw-values: the line below, not this one\nText(title).padding(3)\n").map((f) => f.rule)).toEqual([
      "spacing",
    ]);
  });

  test("animation is allowed in the folder's CCDesign/Motion.swift only", () => {
    const root = folder({
      "CCDesign/Motion.swift": "withAnimation(motion, change)\n",
      "CCDesign/Shadow.swift": "withAnimation(motion, change)\n",
      "Feature/CCDesign/Motion.swift": "withAnimation(motion, change)\n",
      "NotCCDesign/Motion.swift": "withAnimation(motion, change)\n",
    });
    expect(scan(root, root).findings.map((f) => [f.file, f.rule])).toEqual([
      [join("CCDesign", "Shadow.swift"), "animation"],
      [join("Feature", "CCDesign", "Motion.swift"), "animation"],
      [join("NotCCDesign", "Motion.swift"), "animation"],
    ]);
  });

  test("only the two folders generate.ts writes are skipped", () => {
    const raw = "let padded = Text(title).padding(12)\n";
    const root = folder({
      "CCDesign/Generated/A.swift": raw,
      "CCTokens/Generated/B.swift": raw,
      "CCForMac/Generated/C.swift": raw,
      "Generated/D.swift": raw,
    });
    expect(scan(root, root)).toEqual({
      files: 2,
      findings: [
        expect.objectContaining({ file: join("CCForMac", "Generated", "C.swift"), rule: "spacing" }),
        expect.objectContaining({ file: join("Generated", "D.swift"), rule: "spacing" }),
      ],
    });
  });

  test("an empty folder is an error, not a pass", () => {
    const empty = folder({ "CCTokens/Generated/Raw.swift": "let x = Color(red: 1, green: 0, blue: 0)\n" });
    const run = Bun.spawnSync(["bun", guard, empty]);
    expect(run.exitCode).toBe(2);
  });

  test("a call to the timing of a Core Animation transaction is both an animation and a duration", () => {
    expect(rules("CATransaction.setAnimationDuration(0.3)")).toEqual(["animation", "duration"]);
  });
});

describe("reading Swift", () => {
  test("blanks comments and string contents, and keeps lines where they were", () => {
    const source = 'let a = 1 // padding(8)\n/* outer /* inner */ .padding(8) */\nlet s = "x\\(f("y")) z"\n';
    const { code, text, comments } = lex(source);
    expect(code.split("\n")).toHaveLength(source.split("\n").length);
    expect(code).not.toContain("padding");
    expect(code).toContain('let s = "');
    expect(text).toContain('"x\\(f("y")) z"');
    expect(comments[0]).toBe(" padding(8)");
  });

  test("reads raw and multi-line strings", () => {
    const source = 'let r = #"a "b" .padding(8)"#\nlet m = """\n.padding(8)\n"""\nText(r).padding(4)\n';
    expect(scanSource("View.swift", source).map((f) => [f.line, f.rule])).toEqual([[5, "spacing"]]);
  });

  test("reads strings inside interpolations whole, escaped quotes and parentheses too", () => {
    const source = [
      'let s = "a \\(f("x\\"y")) b"',
      "Text(t).padding(8)",
      'let r = "\\(g(#"q"#, "(", "\\(h(")"))")) )"',
      "Text(t).padding(4)",
      'let m = "\\(k("\\\\"))"',
      "Text(t).padding(2)",
      "",
    ].join("\n");
    expect(scanSource("View.swift", source).map((f) => [f.line, f.rule])).toEqual([
      [2, "spacing"],
      [4, "spacing"],
      [6, "spacing"],
    ]);
  });

  test("follows a call across lines", () => {
    const source = "let c = NSColor(\n    srgbRed: 0.41,\n    green: 0.24,\n    blue: 1,\n    alpha: 1\n)\n";
    expect(scanSource("View.swift", source).map((f) => [f.line, f.rule])).toEqual([[1, "colour"]]);
  });

  test("counts only numbers that are not zero, nor parts of names", () => {
    expect(rawNumbers("CCSpace.space4 * 2 + 0 + 0.0 + x1 + 1_000 + .5e3")).toEqual(["2", "1_000"]);
    expect(rawNumbers("0x10 + 0x0 + 0b1 + 0o7 + 0x_1")).toEqual(["0x10", "0b1", "0o7"]);
  });
});
