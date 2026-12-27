// The Homebrew cask of a release (CC-59), on Linux: tools/release/cask.ts, which writes
// Casks/cc-for-mac.rb from a release's folder, build/release/<version>/.
//
// The cask of the recorded release folder is the expected file, tools/release/fixtures/cask/
// cc-for-mac.rb, byte for byte. Both are held to the rules of brew style that a text check can see,
// which stand in for brew style on Linux. brew style itself, from the Homebrew of 26 December 2026,
// whose cops are 7.0.22's, passed the expected file with no offence, and flagged each mistake
// planted below with the cop its check names. The cask's names are held to the code that makes
// them. And cask.ts refuses a folder that is not as the release left it, with exit code 64 and
// nothing written.
//
//   bun test ./tools/release
//
// The release folder is one app/scripts/release.sh made on the release's stand-ins, recorded by
// tools/release/record-fixtures.sh release. The expected file is written by hand.
import { afterAll, describe, expect, test } from "bun:test";
import { cpSync, existsSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { APP, caskFor, DESC, HOMEPAGE, MACOS, main, NAME, readRelease, Refusal, REPO_SHAPE, TOKEN, ZAP } from "./cask";

const root = join(import.meta.dir, "..", "..");
const recorded = join(import.meta.dir, "fixtures", "release", "0.1.0");
const expectedPath = join(import.meta.dir, "fixtures", "cask", "cc-for-mac.rb");
const expected = readFileSync(expectedPath, "utf8");
// The releases repository of the tests: example-owner is no one's.
const REPO = "example-owner/cc-for-mac-releases";
const source = (path: string) => readFileSync(join(root, path), "utf8");

// A folder of the test's own, removed at the end.
const work = mkdtempSync(join(tmpdir(), "cc-cask-test-"));
afterAll(() => rmSync(work, { recursive: true, force: true }));

// The stanzas a cask of CC for Mac uses, in the groups of Homebrew's Cask/StanzaOrder and
// Cask/StanzaGrouping (rubocops/cask/constants/stanza.rb): in this order, a group's stanzas with no
// line between them, and one empty line between groups. A stanza outside them is a problem until
// its group is added here from Homebrew's list.
const GROUPS = [["version", "sha256"], ["url", "name", "desc", "homepage"], ["livecheck"], ["auto_updates", "depends_on"], ["app"], ["zap"]];
const ORDER = GROUPS.flat();
const groupOf = (stanza: string) => GROUPS.findIndex((group) => group.includes(stanza));
// Layout/LineLength in Homebrew's .rubocop.yml: 118, but for the lines it allows longer.
const LONG_LINES_ALLOWED = [' url "', ' homepage "', ' name "', ' version "', ' "~/Library/Application Support/', '"~/Library/Caches/'];

type Stanza = { name: string; line: number; blanksBefore: number; body: string[] };

/** What brew style would say of a cask, as far as its text shows: each problem begins with its cop. */
function styleProblems(text: string): string[] {
  const problems: string[] = [];
  const lines = text.split("\n");
  if (!text.endsWith("end\n")) problems.push("Layout/TrailingEmptyLines: the cask ends with its end and one newline");
  if (lines.at(-1) !== "" || lines.at(-2) === "") problems.push("Layout/TrailingEmptyLines: one newline at the end, and no empty line");
  if (!/^cask "[a-z0-9]+(?:-[a-z0-9]+)*" do$/.test(lines[0])) problems.push(`the cask begins with cask "<token>" do, not ${lines[0]}`);
  lines.forEach((line, i) => {
    const at = `line ${i + 1}`;
    if (line.includes("\t")) problems.push(`Layout/IndentationStyle: ${at} holds a tab`);
    if (/ $/.test(line)) problems.push(`Layout/TrailingWhitespace: ${at}`);
    if (line === "" && lines[i - 1] === "" && i < lines.length - 1) problems.push(`Layout/EmptyLines: ${at} is a second empty line`);
    if (line.length > 118 && !LONG_LINES_ALLOWED.some((allowed) => line.includes(allowed))) {
      problems.push(`Layout/LineLength: ${at} is ${line.length} characters, and 118 is the most`);
    }
    if (/(?:^|[\s,([])'[^']*'/.test(line)) problems.push(`Style/StringLiterals: ${at} has a string in single quotes`);
  });

  // The stanzas, each with the lines of its block or array, between the cask's first line and its end.
  const stanzas: Stanza[] = [];
  let blanks = 0;
  let open: "block" | "array" | null = null;
  for (let i = 1; i < lines.length - 2; i++) {
    const line = lines[i];
    if (open !== null) {
      stanzas[stanzas.length - 1].body.push(line);
      if ((open === "block" && line === "  end") || (open === "array" && line === "  ]")) open = null;
      continue;
    }
    if (line === "") {
      blanks += 1;
      continue;
    }
    const stanza = /^ {2}([a-z_][a-z0-9_]*!?)(?: |$)/.exec(line);
    if (!stanza) {
      problems.push(`Layout/IndentationWidth: line ${i + 1} is not a stanza two spaces in: ${line}`);
      continue;
    }
    stanzas.push({ name: stanza[1], line: i + 1, blanksBefore: blanks, body: [line] });
    blanks = 0;
    if (line.endsWith(" do")) open = "block";
    else if (line.endsWith("[")) open = "array";
    else if (line.endsWith(",")) problems.push(`Layout/ArgumentAlignment: line ${i + 1} goes on to the next, which this cask never needs`);
  }
  if (open !== null) problems.push("the cask's last block or array is not closed");
  if (lines.at(-2) !== "end") problems.push("the cask's last line is end");

  stanzas.forEach((stanza, i) => {
    if (groupOf(stanza.name) === -1) {
      problems.push(`Cask/StanzaOrder: ${stanza.name}, on line ${stanza.line}, is no stanza this check knows the place of`);
      return;
    }
    const before = stanzas[i - 1];
    if (!before || groupOf(before.name) === -1) return;
    if (ORDER.indexOf(stanza.name) < ORDER.indexOf(before.name)) problems.push(`Cask/StanzaOrder: ${stanza.name} stanza out of order`);
    const same = groupOf(stanza.name) === groupOf(before.name);
    if (same && stanza.blanksBefore !== 0) problems.push(`Cask/StanzaGrouping: ${stanza.name} is in ${before.name}'s group, with no line between them`);
    if (!same && stanza.blanksBefore !== 1) problems.push(`Cask/StanzaGrouping: stanza groups should be separated by a single empty line, before ${stanza.name}`);
  });

  // Cask/Desc (rubocops/shared/desc_helper.rb).
  const desc = /^ {2}desc "(.*)"$/m.exec(text)?.[1];
  if (desc === undefined || desc === "") problems.push("Cask/Desc: the cask should have a desc");
  else {
    const token = /^cask "([^"]+)"/.exec(text)?.[1] ?? "";
    const named = new RegExp(`^(?:${token}|${token.replaceAll("-", " ")})\\b`, "i");
    if (/^\s|\s$/.test(desc)) problems.push("Cask/Desc: Description shouldn't have leading or trailing spaces.");
    if (/command ?line/i.test(desc)) problems.push('Cask/Desc: Description should use "command-line".');
    if (/^(?:the|an?)(?=\s)/i.test(desc)) problems.push("Cask/Desc: Description shouldn't start with an article.");
    if (/^[a-z]/.test(desc)) problems.push("Cask/Desc: Description should start with a capital letter.");
    if (named.test(desc)) problems.push("Cask/Desc: Description shouldn't start with the cask name.");
    const platform = /\b(macOS|Mac(?: ?OS(?: ?X)?)?|OS ?X)(?! virtual machines?)\b/i.exec(desc);
    if (platform && platform[1] !== "MAC") problems.push("Cask/Desc: Description shouldn't contain the platform.");
    if (/\.$/.test(desc) && !desc.endsWith("etc.")) problems.push("Cask/Desc: Description shouldn't end with a full stop.");
    if (/\p{So}/u.test(desc)) problems.push("Cask/Desc: Description shouldn't contain Unicode emojis or symbols.");
    if (desc.length > 80) problems.push(`Cask/Desc: Description is too long: ${desc.length} characters, and 80 is the most`);
  }

  // Cask/HomepageUrlStyling.
  const homepage = /^ {2}homepage "([^"]*)"$/m.exec(text)?.[1] ?? "";
  if (!homepage.startsWith("https://")) problems.push(`Cask/HomepageUrlStyling: the homepage ${homepage} is not https`);
  if (/^.+:\/\/[^/]+$/.test(homepage)) problems.push(`Cask/HomepageUrlStyling: '${homepage}' must have a slash after the domain.`);

  // Cask/ArrayAlphabetization and Style/TrailingCommaInArrayLiteral, for the zap's arrays.
  for (const stanza of stanzas.filter((s) => s.name === "zap")) {
    const elements = stanza.body.slice(1, -1);
    if (stanza.body.length === 1) {
      if (/\[.*,.*\]/.test(stanza.body[0])) problems.push("Cask/ArrayAlphabetization: Put each array element on its own line");
      continue;
    }
    if (elements.length === 1) problems.push("Cask/ArrayAlphabetization: Avoid single-element arrays by removing the []");
    const keys = elements.map((element) => element.trim().toLowerCase());
    if (keys.join("\n") !== [...keys].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0)).join("\n")) {
      problems.push("Cask/ArrayAlphabetization: The array elements should be ordered alphabetically");
    }
    for (const element of elements) {
      if (!/^ {4}"[^"]+",$/.test(element)) problems.push(`Style/TrailingCommaInArrayLiteral: ${element.trim()} is a string, four spaces in, with a comma after it`);
    }
  }

  // Homebrew/OSDependsOn: a release's name, not a comparison in a string.
  const macos = /^ {2}depends_on macos: (.*)$/m.exec(text)?.[1];
  if (macos !== undefined && !/^:[a-z_]+$/.test(macos)) problems.push(`Homebrew/OSDependsOn: Use depends_on macos: :<release>, not ${macos}`);
  return problems;
}

/** The recorded release folder, copied where a test may change it: and the path of the copy. */
let copies = 0;
function copyOfRelease(version = "0.1.0"): string {
  copies += 1;
  const folder = join(work, `copy-${copies}`, version);
  cpSync(recorded, folder, { recursive: true });
  return folder;
}

/** The release folder's file, changed by a function of its text. */
function change(folder: string, file: string, edit: (text: string) => string) {
  const path = join(folder, file);
  writeFileSync(path, edit(readFileSync(path, "utf8")));
}

/** cask.ts refuses the folder, says why, and writes nothing where --out names. */
function refuses(folder: string, words: string | RegExp) {
  expect(() => readRelease(folder)).toThrow(Refusal);
  expect(() => readRelease(folder)).toThrow(words);
  const out = join(work, `refused-${copies}`, "Casks", "cc-for-mac.rb");
  const ran = main([folder, "--releases-repo", REPO, "--out", out]);
  expect(ran.code).toBe(64);
  expect(ran.out).toBe("");
  expect(ran.err).toStartWith("cask.ts: refused: ");
  expect(ran.err).toMatch(words);
  expect(existsSync(out)).toBe(false);
  expect(existsSync(`${out}.partial`)).toBe(false);
}

describe("the cask of the recorded release", () => {
  test("is the expected file, byte for byte", () => {
    expect(caskFor(readRelease(recorded), REPO)).toBe(expected);
    const ran = main([recorded, "--releases-repo", REPO]);
    expect(ran).toEqual({ code: 0, out: expected, err: "" });
  });

  test("the expected file names the recorded release's version and the SHA-256 of its zip", () => {
    const sums = readFileSync(join(recorded, "CC-for-Mac-0.1.0.zip.sha256"), "utf8");
    const digest = new Bun.CryptoHasher("sha256").update(readFileSync(join(recorded, "CC-for-Mac-0.1.0.zip"))).digest("hex");
    expect(sums).toBe(`${digest}  CC-for-Mac-0.1.0.zip\n`);
    expect(expected).toContain(`\n  version "0.1.0"\n  sha256 "${digest}"\n`);
  });

  test("the recorded folder is a release's, as release.sh left it, and only what a cask is written from", () => {
    const release = readRelease(recorded);
    expect(release).toMatchObject({ version: "0.1.0", build: "1", zip: "CC-for-Mac-0.1.0.zip" });
    expect(release.commit).toMatch(/^[0-9a-f]{40}$/);
    expect(readdirSync(recorded).sort()).toEqual(["CC-for-Mac-0.1.0.zip", "CC-for-Mac-0.1.0.zip.sha256", "report.md"]);
    // The report ends before its list of commands: the recorder keeps what cask.ts reads.
    expect(readFileSync(join(recorded, "report.md"), "utf8")).not.toContain("## Every command");
  });

  test("the cask of another version and another releases repository is the same cask, for them", () => {
    const sha = "0123456789abcdef".repeat(4);
    const other = caskFor({ version: "12.34.56", sha256: sha }, "Some-Owner/cc.releases_2");
    const expectedOther = expected
      .replace('version "0.1.0"', 'version "12.34.56"')
      .replace(/sha256 "[0-9a-f]{64}"/, `sha256 "${sha}"`)
      .replace("github.com/example-owner/cc-for-mac-releases/", "github.com/Some-Owner/cc.releases_2/");
    expect(other).toBe(expectedOther);
    expect(styleProblems(other)).toEqual([]);
  });
});

describe("brew style's rules, as far as a text check can see them", () => {
  test("the expected file breaks none", () => {
    expect(styleProblems(expected)).toEqual([]);
  });

  // Each mistake, planted in the expected file, is one brew style was given: the cop is the one it named.
  const planted: [string, string, (cask: string) => string][] = [
    ["Cask/Desc", "a desc that starts with an article", (c) => c.replace('desc "Menu bar app', 'desc "A menu bar app')],
    ["Cask/Desc", "a desc that names the platform", (c) => c.replace("for CC boards", "for CC boards on macOS")],
    ["Cask/Desc", "a desc that starts with the cask's name", (c) => c.replace('desc "Menu bar app for', 'desc "CC for Mac shows')],
    ["Cask/Desc", "a desc that ends with a full stop", (c) => c.replace('working on them"', 'working on them."')],
    ["Cask/HomepageUrlStyling", "a homepage with no slash after the domain", (c) => c.replace('"https://commitcycle.com/"', '"https://commitcycle.com"')],
    ["Cask/StanzaOrder", "homepage before url", (c) => c.replace('  homepage "https://commitcycle.com/"\n', "").replace('\n  url "', '\n  homepage "https://commitcycle.com/"\n  url "')],
    ["Cask/StanzaGrouping", "no empty line between livecheck and auto_updates", (c) => c.replace("  end\n\n  auto_updates", "  end\n  auto_updates")],
    ["Cask/ArrayAlphabetization", "a zap out of order", (c) => c.replace('    "~/Library/Application Support/CC for Mac",\n    "~/Library/Application Support/com.commitcycle.mac",\n', '    "~/Library/Application Support/com.commitcycle.mac",\n    "~/Library/Application Support/CC for Mac",\n')],
    ["Style/TrailingCommaInArrayLiteral", "no comma after the zap's last path", (c) => c.replace('.plist",\n  ]', '.plist"\n  ]')],
    ["Style/StringLiterals", "a string in single quotes", (c) => c.replace('app "CC for Mac.app"', "app 'CC for Mac.app'")],
    ["Homebrew/OSDependsOn", 'the older depends_on macos: ">= :ventura"', (c) => c.replace("depends_on macos: :ventura", 'depends_on macos: ">= :ventura"')],
  ];
  for (const [cop, mistake, plant] of planted) {
    test(`${cop}: ${mistake}`, () => {
      const cask = plant(expected);
      expect(cask).not.toBe(expected);
      const problems = styleProblems(cask);
      expect(problems.length).toBeGreaterThan(0);
      expect(problems.every((problem) => problem.startsWith(`${cop}:`))).toBe(true);
    });
  }

  test("and the mistakes no planted cask was given: layout, length, a stanza it does not know", () => {
    expect(styleProblems(expected.replace("  app ", "\tapp "))[0]).toStartWith("Layout/IndentationStyle:");
    expect(styleProblems(expected.replace("auto_updates false", "auto_updates false "))[0]).toStartWith("Layout/TrailingWhitespace:");
    expect(styleProblems(`${expected}\n`).some((p) => p.startsWith("Layout/TrailingEmptyLines:"))).toBe(true);
    expect(styleProblems(expected.replace("\n\n  app ", "\n\n\n  app ")).some((p) => p.startsWith("Layout/EmptyLines:"))).toBe(true);
    expect(styleProblems(expected.replace(DESC, "Menu bar app".padEnd(81, "s"))).some((p) => p.includes("too long"))).toBe(true);
    expect(styleProblems(expected.replace("  app ", '  uninstall quit: "com.commitcycle.mac"\n\n  app '))[0]).toStartWith("Cask/StanzaOrder:");
  });
});

describe("written as the Homebrew of its day reads it", () => {
  test("depends_on macos names Ventura, which Homebrew 6.0 and later read as the oldest macOS it runs on", () => {
    expect(expected).toContain("\n  depends_on macos: :ventura\n");
    expect(expected).not.toMatch(/depends_on macos: "/);
  });

  test("the url names no verified:, which Homebrew 7.0.16 deprecated: every load of such a cask warns", () => {
    expect(expected).not.toContain("verified:");
    expect(expected).toContain(
      '\n  url "https://github.com/example-owner/cc-for-mac-releases/releases/download/v#{version}/CC-for-Mac-#{version}.zip"\n',
    );
  });

  test("auto_updates false, and livecheck reads the releases repository's latest GitHub release", () => {
    expect(expected).toContain("\n  auto_updates false\n");
    expect(expected).toContain("\n  livecheck do\n    url :url\n    strategy :github_latest\n  end\n");
    // github_latest takes the version from the tag: v0.1.0, as publish names it, is 0.1.0.
    expect(expected).toContain("/releases/download/v#{version}/");
  });
});

describe("the cask's names are the app's own", () => {
  const plist = source("app/Info.plist");
  const value = (key: string) => new RegExp(`<key>${key}</key>\\s*<string>([^<]*)</string>`).exec(plist)?.[1];
  const bundle = value("CFBundleIdentifier");

  test("the app, its name and the token: app/Info.plist's CFBundleName, as make-app.sh names the bundle", () => {
    expect(value("CFBundleName")).toBe(NAME);
    expect(APP).toBe(`${NAME}.app`);
    expect(source("app/scripts/make-app.sh")).toContain(`/${APP}"`);
    expect(TOKEN).toBe(NAME.toLowerCase().replaceAll(" ", "-"));
    expect(expected).toContain(`\n  app "${APP}"\n`);
  });

  test("Apple silicon only: make-app.sh builds for arm64 and nothing else", () => {
    const makeApp = source("app/scripts/make-app.sh");
    expect(makeApp).toContain("--arch arm64");
    expect(makeApp).not.toMatch(/--arch (?!arm64)/);
    expect(expected).toContain("\n  depends_on arch: :arm64\n");
  });

  test("macOS 13 or later: app/Info.plist's LSMinimumSystemVersion is the release depends_on names", () => {
    // Homebrew's names for the releases (macos_version.rb), from Ventura on.
    const releases: Record<string, string> = { "13": "ventura", "14": "sonoma", "15": "sequoia", "26": "tahoe", "27": "golden_gate" };
    const minimum = value("LSMinimumSystemVersion");
    expect(minimum).toBe("13.0");
    expect(MACOS).toBe(releases[(minimum ?? "").split(".")[0]]);
  });

  test("the zap's paths are each named for the app, by its bundle identifier or its name, under ~/Library", () => {
    expect(bundle).toBe("com.commitcycle.mac");
    for (const path of ZAP) {
      expect(path.startsWith("~/Library/")).toBe(true);
      expect(path.includes(`/${bundle}`) || path.endsWith(`/${NAME}`)).toBe(true);
    }
    expect(expected).toContain(`\n  zap trash: [\n${ZAP.map((path) => `    "${path}",\n`).join("")}  ]\n`);
  });

  test("herdr-core's state and data: the folder core/src/sessions/herdr.ts keeps them in, by the app's name", () => {
    expect(source("core/src/sessions/herdr.ts")).toContain(`return join(home, "Library", "Application Support", "${NAME}", "herdr");`);
    expect(ZAP).toContain(`~/Library/Application Support/${NAME}`);
  });

  test("the notification ledger: <Application Support>/<bundle identifier>/, as the app opens it", () => {
    expect(source("app/Sources/CCStudioModel/Notifications/NotificationLedger.swift")).toContain(
      "let folder = support.appendingPathComponent(bundleIdentifier, isDirectory: true)",
    );
    expect(source("app/Sources/CCForMac/Notifications/AppNotifications.swift")).toContain(`static let bundleIdentifier = "${bundle}"`);
    expect(ZAP).toContain(`~/Library/Application Support/${bundle}`);
  });

  test("the defaults: the app's are UserDefaults.standard, which macOS keeps in its bundle identifier's plist", () => {
    const app = ["CCForMac/CCForMacApp.swift", "CCForMac/Studio.swift", "CCForMac/Onboarding.swift"].map((file) => source(`app/Sources/${file}`)).join("\n");
    expect(app).toContain("defaults: .standard");
    expect(app).not.toContain("suiteName");
    expect(ZAP).toContain(`~/Library/Preferences/${bundle}.plist`);
  });

  test("the caches: the folder tools/check-no-keys.sh reads as the app's", () => {
    const check = source("tools/check-no-keys.sh");
    expect(check).toContain('for root in "$library/Application Support" "$library/Caches"; do');
    expect(check).toContain("-name 'com.commitcycle.mac*'");
    expect(ZAP).toContain(`~/Library/Caches/${bundle}`);
  });

  test("never a Keychain item: the machine keys and the session stay, for the app to revoke", () => {
    const services = [
      /static let service = "([^"]+)"/.exec(source("app/Sources/CCForMac/Keychain.swift"))?.[1],
      /static let service = "([^"]+)"/.exec(source("app/Sources/CCForMac/Account.swift"))?.[1],
    ];
    expect(services).toEqual(["com.commitcycle.mac.machine-key", "com.commitcycle.mac.session"]);
    for (const service of services) expect(expected).not.toContain(service as string);
    expect(expected).not.toMatch(/Keychain|security |delete:|uninstall/i);
  });

  test("the homepage is CC's own site, and the zip comes from the releases repository's GitHub release", () => {
    expect(HOMEPAGE).toBe("https://commitcycle.com/");
    expect(expected).toContain(`\n  homepage "${HOMEPAGE}"\n`);
    expect(expected).toContain(`\n  name "${NAME}"\n  desc "${DESC}"\n`);
  });
});

describe("cask.ts refuses a folder that is not as the release left it, with exit code 64 and nothing written", () => {
  test("a zip whose SHA-256 does not match the checksum beside it", () => {
    const folder = copyOfRelease();
    change(folder, "CC-for-Mac-0.1.0.zip", (zip) => `${zip}changed`);
    refuses(folder, /does not match the [0-9a-f]{64} that CC-for-Mac-0\.1\.0\.zip\.sha256 names/);
  });

  test("a checksum that names another file, or is not one line of shasum's", () => {
    const another = copyOfRelease();
    change(another, "CC-for-Mac-0.1.0.zip.sha256", (sums) => sums.replace("CC-for-Mac-0.1.0.zip", "CC-for-Mac-0.0.9.zip"));
    refuses(another, "names CC-for-Mac-0.0.9.zip, and the zip is CC-for-Mac-0.1.0.zip");
    const twoLines = copyOfRelease();
    change(twoLines, "CC-for-Mac-0.1.0.zip.sha256", (sums) => `${sums}${sums}`);
    refuses(twoLines, "is not one line of a SHA-256 and the zip's name");
    const missing = copyOfRelease();
    rmSync(join(missing, "CC-for-Mac-0.1.0.zip.sha256"));
    refuses(missing, "holds no CC-for-Mac-0.1.0.zip.sha256");
  });

  test("no zip, or an empty one", () => {
    const none = copyOfRelease();
    rmSync(join(none, "CC-for-Mac-0.1.0.zip"));
    refuses(none, "holds no CC-for-Mac-0.1.0.zip");
    const empty = copyOfRelease();
    writeFileSync(join(empty, "CC-for-Mac-0.1.0.zip"), "");
    refuses(empty, "holds no CC-for-Mac-0.1.0.zip");
  });

  test("a report of a release that did not release, of another version, or of another zip", () => {
    const failed = copyOfRelease();
    change(failed, "report.md", (report) => report.replace(/ · exit 0`/, " · exit 1`"));
    refuses(failed, "is of a release that ended with exit 1");
    const none = copyOfRelease();
    rmSync(join(none, "report.md"));
    refuses(none, "holds no report.md");
    const notOne = copyOfRelease();
    change(notOne, "report.md", (report) => report.replace("# A release of CC for Mac (CC-53)", "# A Mac check of CC for Mac"));
    refuses(notOne, "is not a release's report");
    const sha = copyOfRelease();
    change(sha, "report.md", (report) => report.replace(/^(- The zip: \S+, SHA-256 )[0-9a-f]{64}$/m, `$1${"0".repeat(64)}`));
    refuses(sha, `names the SHA-256 ${"0".repeat(64)}, and does not match the zip's`);
    const noCommit = copyOfRelease();
    change(noCommit, "report.md", (report) => report.replace(/^- Commit: .*$/m, "- Commit: none"));
    refuses(noCommit, "names no commit the release was made from");
  });

  test("a folder named for another version than its report's, or for none", () => {
    const folder = copyOfRelease("0.1.1");
    renameSync(join(folder, "CC-for-Mac-0.1.0.zip"), join(folder, "CC-for-Mac-0.1.1.zip"));
    change(folder, "CC-for-Mac-0.1.0.zip.sha256", (sums) => sums.replace("CC-for-Mac-0.1.0.zip", "CC-for-Mac-0.1.1.zip"));
    renameSync(join(folder, "CC-for-Mac-0.1.0.zip.sha256"), join(folder, "CC-for-Mac-0.1.1.zip.sha256"));
    refuses(folder, "report.md is of version 0.1.0, and the folder is 0.1.1's");
    const unnamed = copyOfRelease("latest");
    refuses(unnamed, `is not a release's folder: its name is "latest"`);
    refuses(join(work, "nothing", "0.1.0"), "there is no release's folder at");
  });
});

describe("cask.ts, the command", () => {
  const cask = join(import.meta.dir, "cask.ts");
  const run = (...args: string[]) => {
    const ran = Bun.spawnSync([process.execPath, cask, ...args], { cwd: work, stdout: "pipe", stderr: "pipe" });
    return { code: ran.exitCode, out: ran.stdout.toString(), err: ran.stderr.toString() };
  };

  test("prints the cask, and exits 0", () => {
    expect(run(recorded, "--releases-repo", REPO)).toEqual({ code: 0, out: expected, err: "" });
  });

  test("--out writes it whole, and says so; --check writes nothing and says what it would write", () => {
    const out = join(work, "written", "Casks", "cc-for-mac.rb");
    const wrote = run(recorded, "--releases-repo", REPO, "--out", out);
    expect(wrote.code).toBe(0);
    expect(wrote.out).toBe(`${out}: the cask of 0.1.0, SHA-256 ${readRelease(recorded).sha256}, from github.com/${REPO}\n`);
    expect(readFileSync(out, "utf8")).toBe(expected);
    expect(readdirSync(join(work, "written", "Casks"))).toEqual(["cc-for-mac.rb"]);
    const checked = run(recorded, "--releases-repo", REPO, "--check");
    expect(checked.code).toBe(0);
    expect(checked.out).toMatch(/^CC-for-Mac-0\.1\.0\.zip, SHA-256 [0-9a-f]{64}: version 0\.1\.0, build 1, released from [0-9a-f]{40}; the cask would download it from github\.com\/example-owner\/cc-for-mac-releases\n$/);
  });

  test("refuses, with exit code 64, what it was not asked properly, and names no repository of its own", () => {
    const noRepo = run(recorded);
    expect(noRepo.code).toBe(64);
    expect(noRepo.out).toBe("");
    expect(noRepo.err).toContain("cask.ts: refused: --releases-repo <owner/name> names the repository whose GitHub release holds the zip: the owner chooses it, and none is assumed");
    expect(run("--releases-repo", REPO).err).toContain("name the release's folder");
    expect(run(recorded, "--releases-repo", REPO, "--sparkle").err).toContain("no such argument: --sparkle");
    expect(run(recorded, "--releases-repo", REPO, "--out", join(work, "x.rb"), "--check").err).toContain("--out writes the cask and --check writes nothing");
    expect(existsSync(join(work, "x.rb"))).toBe(false);
    for (const bad of ["example-owner", "example-owner/", "/releases", "https://github.com/example-owner/releases", "example-owner/releases/extra", "-owner/releases", "example-owner/..", "own er/releases"]) {
      const ran = run(recorded, "--releases-repo", bad);
      expect(ran.code).toBe(64);
      expect(ran.err).toContain(`the releases repository "${bad}" is not <owner>/<name>`);
    }
  });

  test("exits 1 when the cask cannot be written", () => {
    const blocker = join(work, "a-file");
    writeFileSync(blocker, "");
    const ran = run(recorded, "--releases-repo", REPO, "--out", join(blocker, "Casks", "cc-for-mac.rb"));
    expect(ran.code).toBe(1);
    expect(ran.err).toStartWith("cask.ts: failed: the cask could not be written to ");
  });

  test("an owner/name is what GitHub allows: letters, digits and single hyphens, then a repository's name", () => {
    for (const good of ["example-owner/cc-for-mac-releases", "a/b", "Owner-1/repo.name_x", "o/homebrew-tap"]) expect(REPO_SHAPE.test(good)).toBe(true);
    for (const bad of ["owner--name/repo", "owner-/repo", `${"o".repeat(40)}/repo`, "owner/.", "owner/re po", "owner/repo/"]) expect(REPO_SHAPE.test(bad)).toBe(false);
  });
});
