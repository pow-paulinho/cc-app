// The check on the private folder the proof's socket lives in (CC-54). It is apart from
// shared.ts so that the notify program, which never checks it, does not load node:fs to
// start.

import { lstatSync } from "node:fs";

// The private folder must be a real folder, this user's, that nobody else can enter: the
// socket in it accepts whoever can reach it, and what crosses it holds thread ids and
// paths. Answers why not, or null when it is fit.
export function privateFolderProblem(path: string): string | null {
  let info;
  try {
    info = lstatSync(path);
  } catch {
    return `${path} does not exist`;
  }
  if (info.isSymbolicLink()) return `${path} is a symbolic link`;
  if (!info.isDirectory()) return `${path} is not a folder`;
  const uid = process.getuid?.();
  if (uid !== undefined && info.uid !== uid) return `${path} belongs to another user`;
  if ((info.mode & 0o777) !== 0o700) {
    return `${path} has mode ${(info.mode & 0o777).toString(8)}, not 700`;
  }
  return null;
}

// run.sh checks the folder with this before it uses it: `bun folder.ts <path>` prints why
// it is not fit, and exits 1, or prints nothing and exits 0.
if (import.meta.main) {
  const problem = privateFolderProblem(process.argv[2] ?? "");
  if (problem !== null) {
    console.log(problem);
    process.exit(1);
  }
}
