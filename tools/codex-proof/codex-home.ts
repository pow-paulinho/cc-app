// Codex's home folder, read without changing it (CC-54): ~/.codex, or CODEX_HOME when the
// person sets it. Two jobs:
//
//   bun codex-home.ts snapshot --home <folder> --label <label>
//       Prints one JSON line: every file under the folder, each with its name as shown
//       here, a SHA-256 of its path within the folder, a SHA-256 of its content, and its
//       class. run.sh takes one before the first session, one after each set of runs, and
//       one after the last, and the report compares them. Links are not followed: a link's
//       hash is of the path it points to.
//   bun codex-home.ts own-notify --home <folder>
//       Prints whether the person's config.toml sets notify, and if so the file name of its
//       program only: a session given -c notify=[…] runs the proof's program in its place.
//
// A name is shown in full only at the top of the folder, where the names are Codex's own
// (config.toml, history.jsonl, log, sessions), with any id in it masked. Deeper down, a
// file is shown by the folder at the top and its extension (sessions/…/*.jsonl), since
// the names there hold session ids, dates and the names of the person's projects. The path
// hash matches a file before and after without naming it. Nothing is read but to hash it.

import { lstatSync, readdirSync, readFileSync, readlinkSync } from "node:fs";
import { basename, join } from "node:path";

export type FileClass = "settings" | "records";

export interface Entry {
  name: string;
  path_sha256: string;
  sha256: string | null;
  class: FileClass;
  type: "file" | "link" | "unreadable" | "special";
}

export interface Snapshot {
  kind: "snapshot";
  label: string;
  t: number;
  home: "present" | "absent" | "not a folder";
  files: Entry[];
}

// What the person sets, as Codex's source names it: the configuration files at the top of
// the folder (config.toml, managed_config.toml, requirements.toml, profiles' and others'
// *.toml), the instructions (AGENTS.md, AGENTS.override.md), hooks.json, and the folders of
// rules, prompts, skills, agents and themes. A hidden folder inside those (skills/.system)
// is Codex's own. Everything else is a record Codex keeps of its own work: sessions, logs,
// history, its state database, caches, sign-in.
const SETTINGS_FILES = new Set(["AGENTS.md", "AGENTS.override.md", "hooks.json"]);
const SETTINGS_FOLDERS = new Set(["rules", "prompts", "skills", "agents", "themes"]);

export function classOf(relative: string): FileClass {
  const [top = "", second, ...rest] = relative.split("/");
  if (second === undefined) return top.endsWith(".toml") || SETTINGS_FILES.has(top) ? "settings" : "records";
  if (!SETTINGS_FOLDERS.has(top)) return "records";
  return second.startsWith(".") && rest.length > 0 ? "records" : "settings";
}

const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi;
const HEX = /[0-9a-f]{16,}/gi;

function maskTop(name: string): string {
  if (!/^[A-Za-z0-9._ +-]{1,64}$/.test(name)) return "(unnamed)";
  return name.replace(UUID, "<id>").replace(HEX, "<hex>");
}

export function displayName(relative: string): string {
  const parts = relative.split("/");
  const top = maskTop(parts[0] ?? "");
  if (parts.length === 1) return top;
  const extension = /\.[A-Za-z0-9]{1,8}$/.exec(parts[parts.length - 1] ?? "")?.[0] ?? "";
  return `${top}/…/*${extension}`;
}

function sha256(data: string | Uint8Array): string {
  return new Bun.CryptoHasher("sha256").update(data).digest("hex");
}

async function fileHash(path: string): Promise<string | null> {
  try {
    const hasher = new Bun.CryptoHasher("sha256");
    const reader = Bun.file(path).stream().getReader();
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      hasher.update(value);
    }
    return hasher.digest("hex");
  } catch {
    return null;
  }
}

export async function snapshot(home: string, label: string): Promise<Snapshot> {
  const files: Entry[] = [];
  let info;
  try {
    info = lstatSync(home);
  } catch {
    return { kind: "snapshot", label, t: Date.now(), home: "absent", files };
  }
  if (!info.isDirectory()) return { kind: "snapshot", label, t: Date.now(), home: "not a folder", files };
  const walk = async (relative: string): Promise<void> => {
    const folder = relative === "" ? home : join(home, relative);
    let names: string[];
    try {
      names = readdirSync(folder).sort();
    } catch {
      files.push(entry(relative, null, "unreadable"));
      return;
    }
    for (const name of names) {
      const path = relative === "" ? name : `${relative}/${name}`;
      const full = join(home, path);
      let stat;
      try {
        stat = lstatSync(full);
      } catch {
        files.push(entry(path, null, "unreadable"));
        continue;
      }
      if (stat.isSymbolicLink()) {
        let target = "";
        try {
          target = readlinkSync(full);
        } catch {
          // Unreadable: hashed as empty.
        }
        files.push(entry(path, sha256(target), "link"));
      } else if (stat.isDirectory()) {
        await walk(path);
      } else if (stat.isFile()) {
        const hash = await fileHash(full);
        files.push(entry(path, hash, hash === null ? "unreadable" : "file"));
      } else {
        files.push(entry(path, null, "special"));
      }
    }
  };
  await walk("");
  return { kind: "snapshot", label, t: Date.now(), home: "present", files };
}

function entry(relative: string, hash: string | null, type: Entry["type"]): Entry {
  return { name: displayName(relative || "."), path_sha256: sha256(relative), sha256: hash, class: classOf(relative), type };
}

export interface Change {
  name: string;
  path_sha256: string;
  class: FileClass;
  change: "added" | "changed" | "removed";
}

// What changed from one snapshot to the next, file by file, matched by path hash.
export function changes(before: Snapshot, after: Snapshot): { changes: Change[]; unchanged: number } {
  const was = new Map(before.files.map((file) => [file.path_sha256, file]));
  const is = new Map(after.files.map((file) => [file.path_sha256, file]));
  const found: Change[] = [];
  let unchanged = 0;
  for (const [key, file] of is) {
    const old = was.get(key);
    if (old === undefined) found.push({ name: file.name, path_sha256: key, class: file.class, change: "added" });
    else if (old.sha256 !== file.sha256 || old.type !== file.type) found.push({ name: file.name, path_sha256: key, class: file.class, change: "changed" });
    else unchanged += 1;
  }
  for (const [key, file] of was) {
    if (!is.has(key)) found.push({ name: file.name, path_sha256: key, class: file.class, change: "removed" });
  }
  return { changes: found, unchanged };
}

// The file name of a program, when it is safe to keep: never its folder, never an argument.
export function programName(program: unknown): string {
  if (typeof program !== "string" || program === "") return "(none)";
  const name = basename(program);
  return /^[A-Za-z0-9._+-]{1,64}$/.test(name) ? name : "(unnamed)";
}

export function ownNotify(home: string): Record<string, unknown> {
  const path = join(home, "config.toml");
  let text: string;
  try {
    text = readFileSync(path, "utf8");
  } catch {
    return { kind: "own-notify", config: "absent" };
  }
  let config: Record<string, unknown>;
  try {
    config = Bun.TOML.parse(text) as Record<string, unknown>;
  } catch {
    return { kind: "own-notify", config: "not readable as TOML" };
  }
  const notify = config.notify;
  if (!Array.isArray(notify) || notify.length === 0) return { kind: "own-notify", config: "present", notify: "not set" };
  return { kind: "own-notify", config: "present", notify: "set", program: programName(notify[0]), arguments: notify.length - 1 };
}

if (import.meta.main) {
  const argument = (name: string): string | undefined => {
    const at = process.argv.indexOf(`--${name}`);
    return at >= 0 ? process.argv[at + 1] : undefined;
  };
  const what = process.argv[2];
  const home = argument("home");
  if (home === undefined || (what !== "snapshot" && what !== "own-notify")) {
    console.error("usage: bun codex-home.ts snapshot --home <folder> --label <label> | own-notify --home <folder>");
    process.exit(64);
  }
  if (what === "snapshot") {
    const label = argument("label") ?? "";
    if (!/^[a-z0-9-]{1,40}$/.test(label)) {
      console.error("codex-home: --label takes a word");
      process.exit(64);
    }
    console.log(JSON.stringify(await snapshot(home, label)));
  } else {
    console.log(JSON.stringify(ownNotify(home)));
  }
}
