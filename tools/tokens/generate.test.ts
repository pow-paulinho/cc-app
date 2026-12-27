import { describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { GENERATED, HUGEICONS, REPOSITORY, check, locked } from "./generate.ts";
import { parseXML } from "./lib/svg.ts";

// generate.ts --check against a copy of what it reads and writes, each case changing one
// byte: the copy as committed passes, and every change fails it for the reason it should.

const COPIED = [
  "vendor",
  "tools/tokens/skip.json",
  "tools/tokens/icons.txt",
  "tools/tokens/package.json",
  "tools/tokens/bun.lock",
  ...GENERATED,
];

function fixture(): string {
  const root = mkdtempSync(join(tmpdir(), "cc-tokens-"));
  for (const path of COPIED) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    cpSync(join(REPOSITORY, path), join(root, path), { recursive: true });
  }
  return root;
}

function withFixture(run: (root: string) => void): void {
  const root = fixture();
  try {
    run(root);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

const sha256 = (bytes: Uint8Array) => createHash("sha256").update(bytes).digest("hex");

/** Changes the byte at an offset (the middle, by default) and returns where it was. */
function flipByte(root: string, path: string, offset?: number): number {
  const bytes = new Uint8Array(readFileSync(join(root, path)));
  const at = offset ?? Math.floor(bytes.length / 2);
  bytes[at] = bytes[at]! ^ 0x01;
  writeFileSync(join(root, path), bytes);
  return at;
}

/**
 * Where to flip a byte of a JSON file: the first letter or digit at or past its middle inside a
 * string that is a value, not a key, so the file still parses and only what it holds changes.
 * The middle alone can fall between two tokens, as icons.json's did once copy-01 was in it.
 */
function insideAValue(root: string, path: string): number {
  const text = readFileSync(join(root, path), "latin1");
  const middle = Math.floor(text.length / 2);
  for (let open = text.indexOf('"'); open !== -1; ) {
    let close = open + 1;
    while (text[close] !== '"') close += text[close] === "\\" ? 2 : 1;
    const isKey = /^\s*:/.test(text.slice(close + 1, close + 16));
    if (!isKey && close > middle) {
      for (let at = Math.max(open + 1, middle); at < close; at++) {
        if (/[0-9A-Za-z]/.test(text[at]!) && text[at - 1] !== "\\") return at;
      }
    }
    open = text.indexOf('"', close + 1);
  }
  throw new Error(`${path} has no value past its middle`);
}

/** Replaces exactly one byte of a text file: `from` and `to` must differ in one byte. */
function replaceByte(root: string, path: string, from: string, to: string): void {
  expect(from.length).toBe(to.length);
  expect([...from].filter((c, i) => c !== to[i]).length).toBe(1);
  const text = readFileSync(join(root, path), "utf8");
  expect(text.split(from).length - 1).toBe(1);
  writeFileSync(join(root, path), text.replace(from, to));
}

/** Records a vendored file's new SHA-256, so the only problem left is what the change means. */
function rerecord(root: string, folder: string, file: string): void {
  const record = JSON.parse(readFileSync(join(root, folder, "PROVENANCE.json"), "utf8"));
  record.files[file].sha256 = sha256(new Uint8Array(readFileSync(join(root, folder, file))));
  writeFileSync(join(root, folder, "PROVENANCE.json"), `${JSON.stringify(record, null, 2)}\n`);
}

const UNREAD = "Generate it (teach generate.ts) or list it in tools/tokens/skip.json with a reason";
const TOKENS = "vendor/design-system/tokens.json";

test("the copy as committed passes", () => {
  withFixture((root) => expect(check(root, HUGEICONS)).toEqual([]));
});

describe("a generated Swift file that differs fails", () => {
  for (const path of ["Tokens.swift", "Type.swift", "Art.swift"].map((f) => `${GENERATED[0]}/${f}`).concat(`${GENERATED[1]}/Design.swift`)) {
    test(path, () => {
      withFixture((root) => {
        flipByte(root, path);
        expect(check(root, HUGEICONS)).toEqual([`${path} differs from what generate.ts writes now: run bun tools/tokens/generate.ts`]);
      });
    });
  }

  test("one that is missing, or one it does not write", () => {
    withFixture((root) => {
      rmSync(join(root, GENERATED[1], "Design.swift"));
      writeFileSync(join(root, GENERATED[0], "Extra.swift"), "// hand-written\n");
      expect(check(root, HUGEICONS)).toEqual([
        `${GENERATED[1]}/Design.swift is missing: run bun tools/tokens/generate.ts`,
        `${GENERATED[0]}/Extra.swift is not written by generate.ts: remove it`,
      ]);
    });
  });
});

describe("a vendored file whose SHA-256 differs from its record fails", () => {
  const files = [
    ["vendor/design-system", "tokens.json"],
    ["vendor/design-system", "fonts/PlusJakartaSans-Regular.ttf"],
    ["vendor/design-system", "fonts/OFL-PlusJakartaSans.txt"],
    ["vendor/design-system", "logos/commitcycle-logo.svg"],
    ["vendor/hugeicons", "icons.json"],
    ["vendor/hugeicons", "LICENSE.md"],
  ] as const;
  for (const [folder, file] of files) {
    test(`${folder}/${file}`, () => {
      withFixture((root) => {
        const before = sha256(new Uint8Array(readFileSync(join(root, folder, file))));
        // A byte in the middle: in a TTF, inside its tables; in a JSON file, inside a value, so
        // it still parses; in a text file, inside its text.
        const path = `${folder}/${file}`;
        flipByte(root, path, file.endsWith(".json") ? insideAValue(root, path) : undefined);
        const after = sha256(new Uint8Array(readFileSync(join(root, folder, file))));
        expect(check(root, HUGEICONS)).toContain(`${folder}/${file} has SHA-256 ${after}, but PROVENANCE.json records ${before}`);
      });
    });
  }

  test("a file vendored without a record, or recorded but gone", () => {
    withFixture((root) => {
      writeFileSync(join(root, "vendor/design-system/fonts/PlusJakartaSans-Bold.ttf"), "not a font");
      rmSync(join(root, "vendor/design-system/logos/commitcycle-logo-on-dark.svg"));
      const problems = check(root, HUGEICONS);
      expect(problems).toContain("vendor/design-system/fonts/PlusJakartaSans-Bold.ttf is vendored but not in PROVENANCE.json");
      expect(problems).toContain("vendor/design-system/logos/commitcycle-logo-on-dark.svg is in PROVENANCE.json but not vendored");
      expect(problems).toContain(
        "vendor/design-system/fonts/PlusJakartaSans-Bold.ttf is vendored, but no font of tokens.json is that file: remove it",
      );
    });
  });
});

describe("a token that is neither generated nor skipped fails", () => {
  // One byte of one token in each group, and of themes, fonts and typeStyles. The file's
  // record is updated, so what fails is the token, not the checksum.
  const cases: { kind: string; from: string; to: string; problem: string }[] = [
    {
      kind: "color",
      from: '"name": "primary",\n      "value": "#693DFF"',
      to: '"name": "primary",\n      "value": "#693DFG"',
      problem: "tokens.json: color/primary:",
    },
    {
      kind: "gradient",
      from: "linear-gradient(135deg, #693DFF",
      to: "linear-gradient(135dog, #693DFF",
      problem: "tokens.json: gradient/gradient-brand:",
    },
    { kind: "radius", from: '"value": "10px"', to: '"value": "10pz"', problem: "tokens.json: radius/radius-md:" },
    {
      kind: "shadow",
      from: '"value": "0 1px 2px rgba(10, 10, 10, 0.06)"',
      to: '"value": "0 1px 2pz rgba(10, 10, 10, 0.06)"',
      problem: "tokens.json: shadow/shadow-sm:",
    },
    { kind: "space", from: '"value": "16px"', to: '"value": "16pz"', problem: "tokens.json: space/space-4:" },
    { kind: "type", from: '"value": "15px"', to: '"value": "15pz"', problem: "tokens.json: type/fs-body:" },
    { kind: "motion", from: '"value": "120ms"', to: '"value": "120mz"', problem: "tokens.json: motion/dur-fast:" },
    { kind: "layer", from: '"value": "60"', to: '"value": "6O"', problem: "tokens.json: layer/z-menu:" },
    { kind: "themes", from: '"id": "dark"', to: '"id": "darl"', problem: "tokens.json: generate.ts draws the themes light and dark" },
    {
      kind: "fonts",
      from: '"file": "fonts/PlusJakartaSans-Medium.woff2"',
      to: '"file": "fonts/PlusJakartaSans-Mediun.woff2"',
      problem: "tokens.json: fonts/fonts/PlusJakartaSans-Mediun.woff2:",
    },
    {
      kind: "typeStyles",
      from: '"class": "t-h2",\n      "size": "fs-h2",\n      "lineHeight": "lh-snug"',
      to: '"class": "t-h2",\n      "size": "fs-h2",\n      "lineHeight": "lh-snuf"',
      problem: "tokens.json: typeStyles/t-h2: its lineHeight lh-snuf",
    },
    { kind: "a field", from: '"usage": "The default curve', to: '"usagf": "The default curve', problem: "has a field usagf" },
  ];
  for (const { kind, from, to, problem } of cases) {
    test(kind, () => {
      withFixture((root) => {
        replaceByte(root, TOKENS, from, to);
        rerecord(root, "vendor/design-system", "tokens.json");
        const problems = check(root, HUGEICONS);
        const found = problems.find((p) => p.startsWith(problem) || p.includes(problem));
        expect(found).toBeDefined();
        expect(found).toEndWith(`${UNREAD}.`);
        expect(problems.some((p) => p.includes("SHA-256"))).toBe(false);
      });
    });
  }

  // More than one byte: a value whose kind generate.ts cannot tell, or puts in no group.
  for (const { kind, value, problem } of [
    { kind: "a bare 0", value: "0", problem: '"0" alone could be a length or a number' },
    { kind: "a keyword", value: "transparent", problem: 'generate.ts cannot read "transparent"' },
    { kind: "a number in the color group", value: "0.4", problem: "the color group holds colours, and this is a number" },
  ]) {
    test(kind, () => {
      withFixture((root) => {
        const from = '"name": "primary-tint",\n      "value": "rgba(105, 61, 255, 0.05)"';
        const text = readFileSync(join(root, TOKENS), "utf8");
        expect(text.split(from).length - 1).toBe(1);
        writeFileSync(join(root, TOKENS), text.replace(from, `"name": "primary-tint",\n      "value": "${value}"`));
        rerecord(root, "vendor/design-system", "tokens.json");
        expect(check(root, HUGEICONS)).toContain(`tokens.json: color/primary-tint: ${problem}. ${UNREAD}.`);
      });
    });
  }

  test("a group generate.ts does not know", () => {
    withFixture((root) => {
      replaceByte(root, TOKENS, '"layer": [', '"layes": [');
      rerecord(root, "vendor/design-system", "tokens.json");
      expect(check(root, HUGEICONS)).toContain(`tokens.json has a group layes that generate.ts does not generate. ${UNREAD}.`);
    });
  });
});

describe("skip.json", () => {
  test("a skip that names no token fails", () => {
    withFixture((root) => {
      replaceByte(root, "tools/tokens/skip.json", '"token": "radius-2xl"', '"token": "radius-2xm"');
      expect(check(root, HUGEICONS)).toEqual(["skip.json lists token radius-2xm, which tokens.json does not have"]);
    });
  });

  test("a skip without a reason fails", () => {
    withFixture((root) => {
      const path = join(root, "tools/tokens/skip.json");
      const file = JSON.parse(readFileSync(path, "utf8"));
      file.skip[0].reason = "";
      writeFileSync(path, `${JSON.stringify(file, null, 2)}\n`);
      expect(check(root, HUGEICONS)).toContain(`skip.json: token ${file.skip[0].token} needs a reason of a few words`);
    });
  });
});

describe("reading SVG", () => {
  test("a comment or an XML declaration that never closes is an error, not a loop", () => {
    expect(() => parseXML('<svg>\n<!-- open <path d="M0 0"/></svg>')).toThrow("<!-- is never closed");
    expect(() => parseXML('  <?xml version="1.0"\n<svg></svg>')).toThrow("<?xml is never closed");
    expect(parseXML('<?xml version="1.0"?><!-- a -- b --><svg><!----></svg>').children.map((node) => node.name)).toEqual(["svg"]);
  });
});

describe("the icons", () => {
  test("an icon added to icons.txt fails until generate.ts vendors and writes it", () => {
    withFixture((root) => {
      writeFileSync(join(root, "tools/tokens/icons.txt"), `${readFileSync(join(root, "tools/tokens/icons.txt"), "utf8")}home-01\n`);
      expect(check(root, HUGEICONS)).toContain(
        "vendor/hugeicons/icons.json differs from @iconify-json/hugeicons 1.2.32 limited to icons.txt: run bun tools/tokens/generate.ts",
      );
    });
  });

  test("a name the set lacks fails", () => {
    withFixture((root) => {
      writeFileSync(join(root, "tools/tokens/icons.txt"), `${readFileSync(join(root, "tools/tokens/icons.txt"), "utf8")}terminal\n`);
      expect(check(root, HUGEICONS)).toContain("icons.txt: @iconify-json/hugeicons has no icon terminal");
    });
  });

  test("a pin that is not the recorded version fails", () => {
    withFixture((root) => {
      replaceByte(root, "tools/tokens/package.json", '"1.2.32"', '"1.2.33"');
      expect(check(root, HUGEICONS)).toContain(
        "vendor/hugeicons/PROVENANCE.json records @iconify-json/hugeicons 1.2.32, but tools/tokens/package.json pins 1.2.33",
      );
    });
  });

  test("bun.lock's integrity is the recorded one", () => {
    const lock = readFileSync(join(REPOSITORY, "tools/tokens/bun.lock"), "utf8");
    const record = JSON.parse(readFileSync(join(REPOSITORY, "vendor/hugeicons/PROVENANCE.json"), "utf8"));
    expect(locked(lock, "@iconify-json/hugeicons")).toEqual({ version: record.version, integrity: record.integrity });
  });
});
