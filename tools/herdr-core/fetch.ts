#!/usr/bin/env bun
// Fetches the herdr-core the app bundles (CC-52): hc 0.1.23 for this machine, from
// releases.herdr.dev, checked by the herdr-core proof's own installer against CC-8's pins
// (tools/herdr-proof/pins.json), which are the authority: the archive's SHA-256, then the
// executable's, its licence's and its notices', that it says it is 0.1.23, that
// `hc --licenses` prints the notices it ships with, and on macOS that Herdr's Developer ID
// signed it. Any other bytes are refused, and nothing of them is kept.
//
//   bun tools/herdr-core/fetch.ts [--archive <file>] [--offline] [--cache <folder>]
//
//   --archive <file>   take this archive in place of a download; it must match the pin
//   --offline          do not read the release's manifest, only the pins
//   --cache <folder>   where to put it; build/herdr-core/cache/ by default, which git ignores
//
// It writes <cache>/hc-<version>-<target>/ with herdr-core, LICENSE and THIRD-PARTY-NOTICES,
// and prints that folder last, alone on its line. On macOS on Apple silicon that is what
// app/scripts/make-app.sh puts in the bundle; on Linux it is the scratch core the core's
// tests start through CC_HC_BIN. A folder that is already there and still matches the pins
// is used as it is. It exits 0 once every check passed, 1 when one refused the files (it
// names the check and why, and removes the folder), and 64 on a usage error.
import { existsSync, rmSync } from "node:fs";
import { join, resolve } from "node:path";
import { installHc, readPins, thisTarget } from "../herdr-proof/lib/install.ts";

const ROOT = join(import.meta.dir, "..", "..");
export const DEFAULT_CACHE = join(ROOT, "build", "herdr-core", "cache");

/** The folder the installer writes for this machine's target under `cache`. */
export function installedFolder(cache: string): string {
  return join(cache, `hc-${readPins().version}-${thisTarget()}`);
}

type Options = { archive?: string; offline: boolean; cache: string };

function parse(args: string[]): Options | string {
  const options: Options = { offline: false, cache: DEFAULT_CACHE };
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg === "--offline") options.offline = true;
    else if (arg === "--archive" || arg === "--cache") {
      const value = args[++i];
      if (!value) return `${arg} needs a value`;
      if (arg === "--archive") options.archive = resolve(value);
      else options.cache = resolve(value);
    } else return `no such option: ${arg}`;
  }
  return options;
}

function main(args: string[]): number {
  const options = parse(args);
  if (typeof options === "string") {
    process.stderr.write(`fetch.ts: ${options}\nusage: bun tools/herdr-core/fetch.ts [--archive <file>] [--offline] [--cache <folder>]\n`);
    return 64;
  }
  let folder: string;
  try {
    folder = installedFolder(options.cache);
  } catch (error) {
    process.stderr.write(`fetch.ts: ${(error as Error).message}\n`);
    return 1;
  }
  try {
    const installed = installHc(options.cache, { archive: options.archive, offline: options.offline });
    for (const check of installed.checks) process.stdout.write(`${check.check}: ${check.detail}\n`);
    process.stdout.write(`${installed.dir}\n`);
    return 0;
  } catch (error) {
    // Whatever failed, nothing that did not pass every check stays where make-app.sh looks.
    if (existsSync(folder)) rmSync(folder, { recursive: true, force: true });
    process.stderr.write(`fetch.ts: refused: ${(error as Error).message}\n`);
    return 1;
  }
}

if (import.meta.main) process.exit(main(process.argv.slice(2)));
