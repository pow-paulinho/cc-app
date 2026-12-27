// The Homebrew cask of a release of CC for Mac (CC-59): Casks/cc-for-mac.rb, written from the
// release's folder, build/release/<version>/, as app/scripts/release.sh left it.
//
//   bun tools/release/cask.ts <release folder> --releases-repo <owner/name> [--out <file> | --check]
//
// It reads the folder's CC-for-Mac-<version>.zip, the SHA-256 beside it and report.md, and refuses
// a folder whose zip is not the one the SHA-256 file and the report both name, or whose report is
// not of a release that ended with every step passed. With --out it writes the cask to that file;
// with --check it writes nothing and says what it would write; with neither it prints the cask.
//
// The cask downloads the zip from the GitHub release v<version> of the releases repository the
// owner names, checks it against the release's SHA-256, and installs CC for Mac.app on Apple
// silicon with macOS 13 (Ventura) or later. The app has no update check of its own, and stays off
// the network (CC-2): auto_updates is false, so brew upgrade --cask brings each new release, which
// livecheck finds as the releases repository's latest GitHub release. The zap removes the app's
// preferences, caches and folders in Application Support, herdr-core's state among them, and never
// a Keychain item: the README says to unpair every board and sign out before uninstalling.
//
// It is written for the Homebrew of its day, 7.0.22, whose brew style passes it as it is. Two
// stanzas older casks wrote differently are written as that Homebrew reads them:
// - depends_on macos: :ventura. Homebrew 6.0 and later read a release's name as the oldest macOS
//   a cask runs on, and deprecate the older ">= :ventura"; before 6.0 the name alone meant that
//   release and no other, so the README asks for Homebrew 6 or later.
// - The url has no verified:. Homebrew 7.0.16 deprecated it and ignores it: a cask that still
//   names it warns everyone who installs or upgrades it, and does not load at all for anyone who
//   sets HOMEBREW_DEVELOPER.
//
// Exit codes: 0, written, checked or printed; 64, a refusal or a usage error, and nothing written;
// 1, the file could not be written.
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, renameSync, statSync, writeFileSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";

/** The cask's token, which names its file: Casks/cc-for-mac.rb. */
export const TOKEN = "cc-for-mac";
/** The app as make-app.sh names it, from app/Info.plist's CFBundleName. */
export const APP = "CC for Mac.app";
export const NAME = "CC for Mac";
/** Under 80 characters, and without the platform, an article or the cask's name, as brew style asks. */
export const DESC = "Menu bar app for CC boards and the agents working on them";
/** CC's own site. The zip is on github.com, which Homebrew no longer asks a cask to vouch for. */
export const HOMEPAGE = "https://commitcycle.com/";
/** The oldest macOS the app runs on: app/Info.plist's LSMinimumSystemVersion, 13.0, is Ventura. */
export const MACOS = "ventura";
/**
 * What brew uninstall --zap moves to the Trash: the app's own files, by its bundle identifier,
 * com.commitcycle.mac, and its name. tools/release/cask.test.ts holds each to the code that makes
 * it. Never a Keychain item: the machine keys and the person's session are the app's to revoke.
 */
export const ZAP = [
  // herdr-core's state and data (core/src/sessions/herdr.ts, herdrHome).
  "~/Library/Application Support/CC for Mac",
  // The notification ledger (NotificationLedgerFile.application).
  "~/Library/Application Support/com.commitcycle.mac",
  "~/Library/Caches/com.commitcycle.mac",
  // The app's defaults: UserDefaults.standard.
  "~/Library/Preferences/com.commitcycle.mac.plist",
];

/** A GitHub repository's owner/name, as GitHub allows them. */
export const REPO_SHAPE = /^[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}\/(?!\.{1,2}$)[A-Za-z0-9._-]{1,100}$/;
const VERSION_SHAPE = /^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/;

export class Refusal extends Error {}

export type Release = {
  folder: string;
  version: string;
  build: string;
  commit: string;
  zip: string;
  sha256: string;
};

function sha256Of(path: string): string {
  return createHash("sha256").update(readFileSync(path)).digest("hex");
}

/**
 * The release a folder holds, as app/scripts/release.sh wrote it: build/release/<version>/ with
 * CC-for-Mac-<version>.zip, CC-for-Mac-<version>.zip.sha256 and report.md. Throws a Refusal that
 * says why when the folder holds anything else.
 */
export function readRelease(folder: string): Release {
  const version = basename(resolve(folder));
  if (!VERSION_SHAPE.test(version)) {
    throw new Refusal(`${folder} is not a release's folder: its name is "${version}", and build/release/<version>/ is named for the version, such as 0.1.0`);
  }
  if (!existsSync(folder) || !statSync(folder).isDirectory()) {
    throw new Refusal(`there is no release's folder at ${folder}`);
  }
  const zip = `CC-for-Mac-${version}.zip`;
  const zipPath = join(folder, zip);
  if (!existsSync(zipPath) || statSync(zipPath).size === 0) {
    throw new Refusal(`${folder} holds no ${zip}: a release leaves its zip there only once every step passed`);
  }

  // The SHA-256 beside the zip, as shasum -a 256 -c reads it: one line, the digest and the zip's name.
  const sumsPath = join(folder, `${zip}.sha256`);
  if (!existsSync(sumsPath)) throw new Refusal(`${folder} holds no ${zip}.sha256, the zip's SHA-256`);
  const sums = readFileSync(sumsPath, "utf8").split("\n").filter((line) => line.trim() !== "");
  const sum = sums.length === 1 ? /^([0-9a-f]{64}) [ *](.+)$/.exec(sums[0]) : null;
  if (!sum) throw new Refusal(`${zip}.sha256 is not one line of a SHA-256 and the zip's name, as shasum -a 256 writes it`);
  if (sum[2] !== zip) throw new Refusal(`${zip}.sha256 names ${sum[2]}, and the zip is ${zip}`);
  const actual = sha256Of(zipPath);
  if (actual !== sum[1]) {
    throw new Refusal(`the zip's SHA-256 is ${actual}, and does not match the ${sum[1]} that ${zip}.sha256 names: ${folder} is not as the release left it`);
  }

  // report.md, as release.sh's write_report writes it: a release that ended with exit 0, of this
  // version, from a commit, and of this zip.
  const reportPath = join(folder, "report.md");
  if (!existsSync(reportPath)) throw new Refusal(`${folder} holds no report.md, the release's own record`);
  const report = readFileSync(reportPath, "utf8");
  const lines = report.split("\n");
  if (lines[0] !== "# A release of CC for Mac (CC-53)") {
    throw new Refusal(`${folder}/report.md is not a release's report: it does not begin with "# A release of CC for Mac (CC-53)"`);
  }
  const summary = /^`release (\S+) \(build ([0-9]+)\) · .* · exit ([0-9]+)`$/.exec(lines[2] ?? "");
  if (!summary) throw new Refusal(`${folder}/report.md lacks the line a release ends with`);
  if (summary[3] !== "0") throw new Refusal(`${folder}/report.md is of a release that ended with exit ${summary[3]}, not of one that released`);
  const versionLine = /^- Version: (\S+), build ([0-9]+) /m.exec(report);
  if (!versionLine || versionLine[1] !== version || summary[1] !== version) {
    throw new Refusal(`${folder}/report.md is of version ${versionLine?.[1] ?? summary[1]}, and the folder is ${version}'s`);
  }
  const commit = /^- Commit: ([0-9a-f]{40}), as origin\/main holds it$/m.exec(report);
  if (!commit) throw new Refusal(`${folder}/report.md names no commit the release was made from`);
  const zipLine = /^- The zip: (\S+), SHA-256 ([0-9a-f]{64})$/m.exec(report);
  if (!zipLine || zipLine[1] !== zip) throw new Refusal(`${folder}/report.md names no zip, or another one than ${zip}`);
  if (zipLine[2] !== actual) {
    throw new Refusal(`${folder}/report.md names the SHA-256 ${zipLine[2]}, and does not match the zip's, ${actual}`);
  }
  return { folder, version, build: versionLine[2], commit: commit[1], zip, sha256: actual };
}

/** The cask, in Homebrew's own order and layout: brew style's rules, as far as a text can keep them. */
export function caskFor(release: Pick<Release, "version" | "sha256">, releasesRepo: string): string {
  if (!REPO_SHAPE.test(releasesRepo)) throw new Refusal(`the releases repository "${releasesRepo}" is not <owner>/<name>`);
  return [
    `cask "${TOKEN}" do`,
    `  version "${release.version}"`,
    `  sha256 "${release.sha256}"`,
    "",
    `  url "https://github.com/${releasesRepo}/releases/download/v#{version}/CC-for-Mac-#{version}.zip"`,
    `  name "${NAME}"`,
    `  desc "${DESC}"`,
    `  homepage "${HOMEPAGE}"`,
    "",
    "  livecheck do",
    "    url :url",
    "    strategy :github_latest",
    "  end",
    "",
    "  auto_updates false",
    "  depends_on arch: :arm64",
    `  depends_on macos: :${MACOS}`,
    "",
    `  app "${APP}"`,
    "",
    "  zap trash: [",
    ...ZAP.map((path) => `    "${path}",`),
    "  ]",
    "end",
    "",
  ].join("\n");
}

const USAGE = "usage: bun tools/release/cask.ts <release folder> --releases-repo <owner/name> [--out <file> | --check]";

/** The command, by its arguments: what it prints, and its exit code. */
export function main(args: string[]): { code: number; out: string; err: string } {
  let folder = "";
  let repo = "";
  let outFile = "";
  let check = false;
  const refuse = (why: string) => ({ code: 64, out: "", err: `cask.ts: refused: ${why}\n` });
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (arg === "--releases-repo" || arg === "--out") {
      const value = args[i + 1];
      if (value === undefined || value === "") return refuse(`${arg} needs a value\n${USAGE}`);
      if (arg === "--releases-repo") repo = value;
      else outFile = value;
      i += 1;
    } else if (arg === "--check") {
      check = true;
    } else if (arg === "-h" || arg === "--help") {
      return { code: 0, out: `${USAGE}\n`, err: "" };
    } else if (arg.startsWith("-") || folder !== "") {
      return refuse(`no such argument: ${arg}\n${USAGE}`);
    } else {
      folder = arg;
    }
  }
  if (folder === "") return refuse(`name the release's folder, build/release/<version>\n${USAGE}`);
  if (repo === "") return refuse(`--releases-repo <owner/name> names the repository whose GitHub release holds the zip: the owner chooses it, and none is assumed\n${USAGE}`);
  if (outFile !== "" && check) return refuse(`--out writes the cask and --check writes nothing: give one of them\n${USAGE}`);
  let release: Release;
  let text: string;
  try {
    release = readRelease(folder);
    text = caskFor(release, repo);
  } catch (error) {
    if (error instanceof Refusal) return refuse(error.message);
    throw error;
  }
  if (check) {
    return {
      code: 0,
      out: `${release.zip}, SHA-256 ${release.sha256}: version ${release.version}, build ${release.build}, released from ${release.commit}; the cask would download it from github.com/${repo}\n`,
      err: "",
    };
  }
  if (outFile === "") return { code: 0, out: text, err: "" };
  try {
    // Whole or not at all: a file of its own beside it, then renamed over it.
    mkdirSync(dirname(outFile), { recursive: true });
    const partial = `${outFile}.partial`;
    writeFileSync(partial, text);
    renameSync(partial, outFile);
  } catch (error) {
    return { code: 1, out: "", err: `cask.ts: failed: the cask could not be written to ${outFile}: ${(error as Error).message}\n` };
  }
  return { code: 0, out: `${outFile}: the cask of ${release.version}, SHA-256 ${release.sha256}, from github.com/${repo}\n`, err: "" };
}

if (import.meta.main) {
  const ran = main(process.argv.slice(2));
  if (ran.out) process.stdout.write(ran.out);
  if (ran.err) process.stderr.write(ran.err);
  process.exit(ran.code);
}
