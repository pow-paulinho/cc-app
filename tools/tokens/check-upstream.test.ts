import { expect, test } from "bun:test";
import { execFileSync } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { compare, report } from "./check-upstream.ts";
import { REPOSITORY } from "./generate.ts";

// check-upstream.ts against a stand-in for pow/commitcycle: a repository that holds the
// vendored files where the record says the design system keeps them.

const git = (cwd: string, ...args: string[]) =>
  execFileSync("git", ["-c", "user.name=CC", "-c", "user.email=cc@example.invalid", ...args], { cwd }).toString().trim();

function standIn(): string {
  const checkout = mkdtempSync(join(tmpdir(), "cc-upstream-"));
  const record = JSON.parse(readFileSync(join(REPOSITORY, "vendor/design-system/PROVENANCE.json"), "utf8"));
  for (const [path, entry] of Object.entries(record.files as Record<string, { upstream: string }>)) {
    mkdirSync(dirname(join(checkout, entry.upstream)), { recursive: true });
    cpSync(join(REPOSITORY, "vendor/design-system", path), join(checkout, entry.upstream));
  }
  git(checkout, "init", "-q");
  git(checkout, "add", ".");
  git(checkout, "commit", "-q", "-m", "design system");
  return checkout;
}

test("reports every file the same at a commit that has them, and changes and losses after", () => {
  const checkout = standIn();
  try {
    const first = compare(checkout);
    expect(first.commit).toBe(git(checkout, "rev-parse", "HEAD"));
    expect(first.files.length).toBeGreaterThan(0);
    expect(first.files.every((file) => file.status === "same")).toBe(true);
    expect(report(first)).toContain(`All ${first.files.length} vendored files are the same`);

    writeFileSync(join(checkout, "design-system/tokens.json"), "{}\n");
    rmSync(join(checkout, "design-system/logos/commitcycle-logo.svg"));
    git(checkout, "commit", "-q", "-am", "change upstream");
    const second = compare(checkout);
    const status = Object.fromEntries(second.files.map((file) => [file.path, file.status]));
    expect(status["tokens.json"]).toBe("changed");
    expect(status["logos/commitcycle-logo.svg"]).toBe("missing");
    expect(status["fonts/PlusJakartaSans-Regular.ttf"]).toBe("same");
    expect(report(second)).toContain("2 of ");

    // Uncommitted changes are not compared, and are said to be there.
    writeFileSync(join(checkout, "design-system/fonts/OFL-PlusJakartaSans.txt"), "changed, not committed\n");
    const third = compare(checkout);
    expect(third.dirty).toBe(true);
    expect(third.files.find((file) => file.path === "fonts/OFL-PlusJakartaSans.txt")?.status).toBe("same");
  } finally {
    rmSync(checkout, { recursive: true, force: true });
  }
});

test("the command exits 1 when a file differs, and 0 when none does", () => {
  const checkout = standIn();
  try {
    const script = join(import.meta.dir, "check-upstream.ts");
    expect(Bun.spawnSync(["bun", script, checkout]).exitCode).toBe(0);
    writeFileSync(join(checkout, "design-system/tokens.json"), "{}\n");
    git(checkout, "commit", "-q", "-am", "change upstream");
    const run = Bun.spawnSync(["bun", script, checkout]);
    expect(run.exitCode).toBe(1);
    expect(run.stdout.toString()).toMatch(/^changed {1}tokens\.json$/m);
  } finally {
    rmSync(checkout, { recursive: true, force: true });
  }
});
