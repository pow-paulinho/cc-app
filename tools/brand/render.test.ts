import { describe, expect, test } from "bun:test";
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { check, onMacGrid, outputs } from "./render";

const repository = join(import.meta.dir, "..", "..");

/** A copy of the vendored files and the committed PNGs, to plant changes in. */
function copy(): string {
  const root = mkdtempSync(join(tmpdir(), "cc-brand-"));
  cpSync(join(repository, "vendor/design-system"), join(root, "vendor/design-system"), { recursive: true });
  cpSync(join(repository, "app/Resources"), join(root, "app/Resources"), { recursive: true });
  return root;
}

function flipLastByte(file: string): void {
  const bytes = readFileSync(file);
  bytes[bytes.length - 1] ^= 0x01;
  writeFileSync(file, bytes);
}

describe("render.ts --check", () => {
  test("passes on the committed files", () => {
    const root = copy();
    try {
      expect(check(root)).toEqual([]);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("fails when a vendored file no longer has its recorded SHA-256", () => {
    const root = copy();
    try {
      flipLastByte(join(root, "vendor/design-system/brand/favicon/favicon.svg"));
      const problems = check(root);
      expect(problems).toHaveLength(1);
      expect(problems[0]).toContain("brand/favicon/favicon.svg has SHA-256");
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("fails when a committed PNG differs from what the script renders now", () => {
    const root = copy();
    try {
      flipLastByte(join(root, "app/Resources/MenuBarIcon@2x.png"));
      expect(check(root)).toEqual([
        "app/Resources/MenuBarIcon@2x.png differs from what render.ts draws now: run bun run render.ts",
      ]);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("fails when a PNG is missing", () => {
    const root = copy();
    try {
      rmSync(join(root, "app/Resources/AppIcon.iconset/icon_16x16.png"));
      expect(check(root)).toEqual(["app/Resources/AppIcon.iconset/icon_16x16.png is missing: run bun run render.ts"]);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });
});

describe("outputs", () => {
  test("the menu bar mark is 18 px at 1x and 36 px at 2x, from the small-size master", () => {
    const mark = outputs.filter((o) => o.file.startsWith("MenuBarIcon"));
    expect(mark.map((o) => [o.file, o.px, o.source])).toEqual([
      ["MenuBarIcon.png", 18, "brand/favicon/favicon.svg"],
      ["MenuBarIcon@2x.png", 36, "brand/favicon/favicon.svg"],
    ]);
  });

  test("the iconset holds the ten images iconutil expects, each rendered at its own size", () => {
    const icons = outputs.filter((o) => o.file.startsWith("AppIcon.iconset/"));
    expect(icons).toHaveLength(10);
    for (const icon of icons) {
      const [, points, retina] = /icon_(\d+)x\1(@2x)?\.png$/.exec(icon.file)!;
      expect(icon.px).toBe(Number(points) * (retina ? 2 : 1));
      expect(icon.source).toBe("brand/app-icon/commitcycle-app-icon-rounded.svg");
    }
  });
});

describe("onMacGrid", () => {
  test("nests the brand's file unchanged, placed at 824 of 1024 and centred", () => {
    const svg = readFileSync(join(repository, "vendor/design-system/brand/app-icon/commitcycle-app-icon-rounded.svg"), "utf8");
    const placed = onMacGrid(svg);
    expect(placed.startsWith('<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">')).toBe(true);
    expect(placed).toContain('<svg x="100" y="100" width="824" height="824" viewBox="-26 -26 261 261"');
    // Everything after the root's opening tag is the brand's, byte for byte.
    const body = svg.slice(svg.indexOf(">", svg.indexOf("<svg")) + 1);
    expect(placed).toContain(body);
  });
});
