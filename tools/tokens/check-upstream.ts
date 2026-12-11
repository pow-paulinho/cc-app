#!/usr/bin/env bun
// Compares vendor/design-system with a checkout of pow/commitcycle, file by file: is each
// vendored file still what the design system has at the checkout's commit?
//
//   bun tools/tokens/check-upstream.ts <path to a pow/commitcycle checkout>
//
// It reads the files at the checkout's HEAD, not its working tree, and changes nothing.
// It exits 1 when any file has changed or gone upstream, so it can gate a re-vendor; CI
// never runs it, as CI never fetches pow/commitcycle.

import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { REPOSITORY } from "./generate.ts";

export type Status = "same" | "changed" | "missing";

export type Comparison = {
  /** The checkout's HEAD. */
  commit: string;
  /** Whether the checkout has changes it has not committed, which this ignores. */
  dirty: boolean;
  /** The commit vendor/design-system records. */
  vendored: string;
  files: { path: string; upstream: string; status: Status }[];
};

const sha256 = (bytes: Uint8Array) => createHash("sha256").update(bytes).digest("hex");

/** Git, reading only: --no-optional-locks keeps `status` from refreshing the checkout's index. */
function git(checkout: string, args: string[]): Buffer {
  return execFileSync("git", ["--no-optional-locks", "-C", checkout, ...args], {
    stdio: ["ignore", "pipe", "pipe"],
    maxBuffer: 64 * 1024 * 1024,
  });
}

export function compare(checkout: string, root = REPOSITORY): Comparison {
  const record = JSON.parse(readFileSync(join(root, "vendor/design-system/PROVENANCE.json"), "utf8")) as {
    commit: string;
    files: Record<string, { upstream: string; sha256: string }>;
  };
  const commit = git(checkout, ["rev-parse", "HEAD"]).toString().trim();
  const dirty = git(checkout, ["status", "--porcelain", "--untracked-files=no"]).toString().trim() !== "";
  const files = Object.entries(record.files)
    .sort(([a], [b]) => a.localeCompare(b, "en"))
    .map(([path, entry]) => {
      const vendored = sha256(new Uint8Array(readFileSync(join(root, "vendor/design-system", path))));
      let status: Status;
      try {
        status = sha256(new Uint8Array(git(checkout, ["show", `HEAD:${entry.upstream}`]))) === vendored ? "same" : "changed";
      } catch {
        status = "missing";
      }
      return { path, upstream: entry.upstream, status };
    });
  return { commit, dirty, vendored: record.commit, files };
}

export function report(comparison: Comparison): string {
  const { commit, dirty, vendored, files } = comparison;
  const lines = [
    `pow/commitcycle checkout at ${commit}${dirty ? " (its uncommitted changes are not compared)" : ""}`,
    `vendor/design-system was copied from ${vendored}${vendored === commit ? ", the same commit" : ""}`,
    "",
    ...files.map(({ status, path, upstream }) => `${status.padEnd(8)}${path}${upstream === `design-system/${path}` ? "" : ` (upstream ${upstream})`}`),
    "",
  ];
  const same = files.filter((file) => file.status === "same").length;
  lines.push(
    same === files.length
      ? `All ${files.length} vendored files are the same at ${commit.slice(0, 12)}.`
      : `${files.length - same} of ${files.length} vendored files differ at ${commit.slice(0, 12)}: re-vendor them with their new SHA-256 and commit, then run bun tools/tokens/generate.ts.`,
  );
  return lines.join("\n");
}

if (import.meta.main) {
  const checkout = process.argv[2];
  if (!checkout) {
    console.error("usage: bun tools/tokens/check-upstream.ts <path to a pow/commitcycle checkout>");
    process.exit(2);
  }
  const comparison = compare(checkout);
  console.log(report(comparison));
  process.exit(comparison.files.every((file) => file.status === "same") ? 0 : 1);
}
