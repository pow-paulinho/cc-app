// The board's rules the core runs (CC-85), as core/vendor/commitcycle/PROVENANCE.json records
// them: the commit they were copied at, and every file's sha256. A copy that changes without its
// record fails here, as does a file with no record, an excerpt whose lines are not the ones its
// record names, or a line of an excerpt that is neither the board's nor one its record says it
// adapted. The checks are proved to fail on a change of each kind, made in memory.

import { describe, expect, test } from "bun:test";
import { createHash } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import { join, relative } from "node:path";

const VENDOR = join(import.meta.dir, "../../vendor/commitcycle");
const RECORD = "PROVENANCE.json";

type Lines = { from: number; to: number; sha256: string };
type Adapted = { line: string; source: string; why: string };
type FileRecord = {
  path: string;
  copy: "whole" | "excerpt";
  sha256: string;
  source_sha256: string;
  last_changed: string;
  runs?: string;
  lines?: Lines[];
  adapted?: Adapted[];
  why?: string;
};
type Provenance = { what: string; repository: string; commit: string; files: FileRecord[] };

const sha256 = (text: string) => createHash("sha256").update(text).digest("hex");

/** Every file under `dir`, by its path from it, with its text. */
function filesUnder(dir: string): Map<string, string> {
  const files = new Map<string, string>();
  for (const entry of readdirSync(dir, { recursive: true, withFileTypes: true })) {
    if (!entry.isFile()) continue;
    const path = join(entry.parentPath, entry.name);
    files.set(relative(dir, path), readFileSync(path, "utf8"));
  }
  return files;
}

/**
 * The excerpt's blocks: each the lines after a comment `// <file> lines <from>-<to>:`, as many
 * as it names. What is left is the excerpt's own: comments, blank lines and adapted lines.
 */
function blocksOf(text: string, file: string): { blocks: Map<string, string>; rest: string[] } {
  const lines = text.split("\n");
  const blocks = new Map<string, string>();
  const rest: string[] = [];
  const marker = new RegExp(`^// ${file.replace(/[.]/g, "\\.")} lines (\\d+)-(\\d+):$`);
  for (let at = 0; at < lines.length; at += 1) {
    const line = lines[at] ?? "";
    const named = marker.exec(line);
    if (!named) {
      rest.push(line);
      continue;
    }
    const count = Number(named[2]) - Number(named[1]) + 1;
    const block = lines.slice(at + 1, at + 1 + count);
    blocks.set(`${named[1]}-${named[2]}`, `${block.join("\n")}\n`);
    at += count;
  }
  return { blocks, rest };
}

/** Every way the files break their record; empty when every file is what it records. */
function problems(files: ReadonlyMap<string, string>, record: Provenance): string[] {
  const found: string[] = [];
  if (!/^[0-9a-f]{40}$/.test(record.commit)) found.push(`the commit ${record.commit} is not a whole commit id`);
  if (record.repository !== "https://github.com/pow-paulinho/commitcycle") found.push(`the repository is ${record.repository}`);
  const recorded = new Set(record.files.map((file) => file.path));
  for (const path of files.keys()) {
    if (path !== RECORD && !recorded.has(path)) found.push(`${path} has no record`);
  }
  for (const file of record.files) {
    const text = files.get(file.path);
    if (text === undefined) {
      found.push(`${file.path} is recorded and missing`);
      continue;
    }
    if (sha256(text) !== file.sha256) found.push(`${file.path} is not the file its record hashes`);
    if (!/^[0-9a-f]{40}$/.test(file.last_changed)) found.push(`${file.path} names no whole commit it last changed in`);
    if (file.copy === "whole") {
      if (file.sha256 !== file.source_sha256) found.push(`${file.path} is a whole copy and not the board's file`);
      continue;
    }
    if (!file.why) found.push(`${file.path} is an excerpt and says not why`);
    const name = file.path.split("/").at(-1) ?? "";
    const { blocks, rest } = blocksOf(text, name);
    for (const lines of file.lines ?? []) {
      const block = blocks.get(`${lines.from}-${lines.to}`);
      if (block === undefined) found.push(`${file.path} holds no lines ${lines.from}-${lines.to}`);
      else if (sha256(block) !== lines.sha256) found.push(`${file.path} lines ${lines.from}-${lines.to} are not the board's`);
    }
    if (blocks.size !== (file.lines ?? []).length) found.push(`${file.path} holds lines its record does not name`);
    const adapted = new Set((file.adapted ?? []).map((one) => one.line));
    for (const one of file.adapted ?? []) {
      if (!one.why || !one.source) found.push(`${file.path} adapts a line and says not what from or why`);
      if (!rest.includes(one.line)) found.push(`${file.path} does not hold the line it records adapted: ${one.line}`);
    }
    for (const line of rest) {
      if (line === "" || line.startsWith("//") || adapted.has(line)) continue;
      found.push(`${file.path} holds a line neither the board's nor recorded as adapted: ${line}`);
    }
  }
  return found;
}

const record = JSON.parse(readFileSync(join(VENDOR, RECORD), "utf8")) as Provenance;
const files = filesUnder(VENDOR);

describe("the copy of the board's rules (CC-85)", () => {
  test("is every file its record names, as the record hashes it, and nothing else", () => {
    expect(problems(files, record)).toEqual([]);
    expect([...files.keys()].sort()).toEqual([
      "PROVENANCE.json",
      "apps/api/src/rules.ts",
      "apps/api/src/store.ts",
      "apps/dashboard/src/lib/task-panel.ts",
      "packages/contracts/src/states.ts",
    ]);
  });

  test("names the board's repository and the commit the files were copied at", () => {
    expect(record.repository).toBe("https://github.com/pow-paulinho/commitcycle");
    expect(record.commit).toBe("30efc168b0080585186f8698494d2bbd56a61b24");
    // The rules the gate runs: the board's rules.ts whole, byte for byte.
    const rules = record.files.find((file) => file.path === "apps/api/src/rules.ts");
    expect(rules?.copy).toBe("whole");
    expect(rules?.sha256).toBe("d0b0f50f75d787820a2b40172a69a584a0045ef6d7dc8bb0dd4b77e7521b578c");
  });

  test("fails on a copy that changed without its record", () => {
    const changed = new Map(files);
    const rules = changed.get("apps/api/src/rules.ts") ?? "";
    changed.set("apps/api/src/rules.ts", rules.replace("One sentence is enough.", "One sentence will do."));
    expect(problems(changed, record)).toEqual(["apps/api/src/rules.ts is not the file its record hashes"]);
  });

  test("fails on a file with no record, and on a record with no file", () => {
    const more = new Map(files).set("apps/api/src/gate.ts", "export {};\n");
    expect(problems(more, record)).toEqual(["apps/api/src/gate.ts has no record"]);
    const fewer = new Map(files);
    fewer.delete("packages/contracts/src/states.ts");
    expect(problems(fewer, record)).toEqual(["packages/contracts/src/states.ts is recorded and missing"]);
  });

  test("fails on an excerpt whose lines are not the board's, even with its own hash recorded again", () => {
    const store = files.get("apps/api/src/store.ts") ?? "";
    const changed = store.replace("  goal: string | null;", "  goal: string;");
    const rehashed: Provenance = {
      ...record,
      files: record.files.map((file) => (file.path === "apps/api/src/store.ts" ? { ...file, sha256: sha256(changed) } : file)),
    };
    expect(problems(new Map(files).set("apps/api/src/store.ts", changed), rehashed)).toEqual([
      "apps/api/src/store.ts lines 42-82 are not the board's",
    ]);
  });

  test("fails on a line of an excerpt that is neither the board's nor recorded as adapted", () => {
    const panel = files.get("apps/dashboard/src/lib/task-panel.ts") ?? "";
    const changed = `${panel}export const extra = 1;\n`;
    const rehashed: Provenance = {
      ...record,
      files: record.files.map((file) =>
        file.path === "apps/dashboard/src/lib/task-panel.ts" ? { ...file, sha256: sha256(changed) } : file,
      ),
    };
    expect(problems(new Map(files).set("apps/dashboard/src/lib/task-panel.ts", changed), rehashed)).toEqual([
      "apps/dashboard/src/lib/task-panel.ts holds a line neither the board's nor recorded as adapted: export const extra = 1;",
    ]);
  });

  test("the rules import only types, so the copy runs its own code and nothing besides", () => {
    for (const path of ["apps/api/src/rules.ts", "apps/api/src/store.ts", "apps/dashboard/src/lib/task-panel.ts"]) {
      const imports = (files.get(path) ?? "").split("\n").filter((line) => /^import\b/.test(line));
      expect(imports.length).toBeGreaterThan(0);
      for (const line of imports) expect(line).toStartWith("import type {");
    }
    const states = (files.get("packages/contracts/src/states.ts") ?? "").split("\n");
    expect(states.filter((line) => /^\s*(import|export .* from)\b/.test(line))).toEqual([]);
  });
});
