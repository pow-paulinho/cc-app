// Renders the app's icons from the design system's own files, which never get
// drawn, traced or recoloured here.
//
//   bun run render.ts           writes every PNG into app/Resources/
//   bun run render.ts --check   fails if a vendored file or a committed PNG has drifted
//
// Render on Linux x64, as CI checks there: resvg's output is pinned by
// @resvg/resvg-js's version in bun.lock, and another platform's build may differ
// by a bit.
import { Resvg } from "@resvg/resvg-js";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

/** The isotype's small-size master: the brand's file for anything under 48 px. */
const MARK = "brand/favicon/favicon.svg";
/** The app icon with the brand's own corners, for platforms that do not mask icons. */
const APP_ICON = "brand/app-icon/commitcycle-app-icon-rounded.svg";

export type Output = {
  /** Path under app/Resources/. */
  file: string;
  /** Path under vendor/design-system/. */
  source: string;
  /** Width and height of the PNG, in pixels. */
  px: number;
  /** Places the source on macOS's icon grid before rendering. */
  onMacGrid?: boolean;
};

/** The menu bar item is 18 by 18 points: 18 px at 1x, 36 px at 2x. */
const menuBar: Output[] = [
  { file: "MenuBarIcon.png", source: MARK, px: 18 },
  { file: "MenuBarIcon@2x.png", source: MARK, px: 36 },
];

/** Every image iconutil expects in an iconset, each rendered at its own size. */
const appIcon: Output[] = [16, 32, 128, 256, 512].flatMap((points) => [
  { file: `AppIcon.iconset/icon_${points}x${points}.png`, source: APP_ICON, px: points, onMacGrid: true },
  { file: `AppIcon.iconset/icon_${points}x${points}@2x.png`, source: APP_ICON, px: points * 2, onMacGrid: true },
]);

export const outputs: Output[] = [...menuBar, ...appIcon];

/**
 * The brand's file, nested whole and unchanged, on macOS's 1024 icon grid: the tile
 * takes 824 of 1024 and is centred, which leaves the margin every Mac icon keeps.
 * Only the root's size changes, to place it.
 */
export function onMacGrid(svg: string): string {
  const root = /<svg\b[^>]*>/.exec(svg);
  if (!root) throw new Error("no <svg> root");
  const size = /\swidth="[^"]*"\s+height="[^"]*"/;
  if (!size.test(root[0])) throw new Error("the root has no width and height to replace");
  const placed = root[0].replace(size, ' x="100" y="100" width="824" height="824"');
  const nested = svg.slice(root.index).replace(root[0], placed);
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">${nested}</svg>`;
}

/** Renders one output from the vendored file, scaled from the vector to its own size. */
export function render(output: Output, vendor: string): Buffer {
  const svg = readFileSync(join(vendor, output.source), "utf8");
  const resvg = new Resvg(output.onMacGrid ? onMacGrid(svg) : svg, {
    fitTo: { mode: "width", value: output.px },
    font: { loadSystemFonts: false },
  });
  const image = resvg.render();
  if (image.width !== output.px || image.height !== output.px) {
    throw new Error(`${output.file}: rendered ${image.width}x${image.height}, wanted ${output.px}x${output.px}`);
  }
  return image.asPng();
}

const sha256 = (bytes: Buffer) => createHash("sha256").update(bytes).digest("hex");

/** Every way the copies and the PNGs disagree with the record and the renderer, or none. */
export function check(root: string): string[] {
  const vendor = join(root, "vendor/design-system");
  const resources = join(root, "app/Resources");
  const provenance = JSON.parse(readFileSync(join(vendor, "PROVENANCE.json"), "utf8"));
  const problems: string[] = [];
  const recorded = new Set(Object.keys(provenance.files));
  for (const source of new Set(outputs.map((o) => o.source))) {
    if (!recorded.has(source)) problems.push(`${source} is used but not in PROVENANCE.json`);
  }
  for (const [path, entry] of Object.entries<{ sha256: string }>(provenance.files)) {
    const file = join(vendor, path);
    if (!existsSync(file)) {
      problems.push(`vendor/design-system/${path} is missing`);
      continue;
    }
    const actual = sha256(readFileSync(file));
    if (actual !== entry.sha256) {
      problems.push(`vendor/design-system/${path} has SHA-256 ${actual}, but PROVENANCE.json records ${entry.sha256}`);
    }
  }
  if (problems.length > 0) return problems;
  for (const output of outputs) {
    const file = join(resources, output.file);
    if (!existsSync(file)) {
      problems.push(`app/Resources/${output.file} is missing: run bun run render.ts`);
    } else if (!render(output, vendor).equals(readFileSync(file))) {
      problems.push(`app/Resources/${output.file} differs from what render.ts draws now: run bun run render.ts`);
    }
  }
  return problems;
}

export function write(root: string): void {
  const vendor = join(root, "vendor/design-system");
  for (const output of outputs) {
    const file = join(root, "app/Resources", output.file);
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, render(output, vendor));
    console.log(`app/Resources/${output.file}  ${output.px}x${output.px} px`);
  }
}

if (import.meta.main) {
  const root = join(import.meta.dir, "..", "..");
  if (process.argv.includes("--check")) {
    const problems = check(root);
    for (const problem of problems) console.error(problem);
    if (problems.length > 0) process.exit(1);
    console.log(`${outputs.length} PNGs match their sources, and the sources match PROVENANCE.json.`);
  } else {
    write(root);
  }
}
