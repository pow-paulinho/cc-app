// The release's versions and refusals (CC-53), on Linux: app/scripts/release.sh and
// app/scripts/version.sh, run in checkouts of their own (app/scripts/release/fixture.sh), with
// CC-3's stand-ins and the release's own for every Mac command.
//
// The versions agree: CFBundleShortVersionString is core/package.json's version, which the core
// answers hello with, and CFBundleVersion is the count of commits at HEAD, which only grows. And
// release.sh refuses, with exit code 64 and nothing built, signed or written: a tree with changes
// not committed, a HEAD that is not origin/main, versions that disagree, a core-risk-* set, and a
// Mac check report that failed, skipped a step, names another commit, ran without --app-steps or on
// a dirty tree. A passing report at HEAD is the one it takes.
//
//   bun test ./tools/release
//
// The Mac check reports are ones tools/mac-check.sh itself wrote, on its own test's stand-ins,
// recorded by tools/release/record-fixtures.sh; a test below fails when tools/mac-check.sh's steps
// are no longer theirs, and names the script to record them.
import { afterAll, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const root = join(import.meta.dir, "..", "..");
const fixtures = join(import.meta.dir, "fixtures", "mac-check");
const bash = Bun.which("bash") ?? "/bin/bash";
const python = Bun.which("python3") ?? "python3";
const git = Bun.which("git") ?? "git";
const pkg = JSON.parse(readFileSync(join(root, "core/package.json"), "utf8")) as { version: string };
// The herdr-core the app carries (CC-52), as CC-8's pins name it.
const herdr = JSON.parse(readFileSync(join(root, "tools/herdr-proof/pins.json"), "utf8")) as { version: string };
// The steps tools/mac-check.sh runs, as --list names them: a passing Mac check holds a row for each.
const steps = Bun.spawnSync([bash, join(root, "tools/mac-check.sh"), "--list"])
  .stdout.toString()
  .trim()
  .split("\n")
  .map((line) => {
    const [id, , title] = line.split("\t");
    return { id, title };
  });

// Every test that runs a script may wait on a busy machine: none has bun's 5 seconds alone.
const LONG = 120_000;

// A folder of the test's own, removed at the end.
const work = mkdtempSync(join(tmpdir(), "cc-release-test-"));
afterAll(() => rmSync(work, { recursive: true, force: true }), LONG);

type Ran = { status: number; out: string };
function run(cmd: string[], cwd: string, env: Record<string, string> = {}): Ran {
  const ran = Bun.spawnSync(cmd, { cwd, env: { PATH: "/usr/bin:/bin", ...env }, stdout: "pipe", stderr: "pipe", timeout: LONG });
  return { status: ran.exitCode ?? -1, out: ran.stdout.toString() + ran.stderr.toString() };
}

let fixtureCount = 0;
class Fixture {
  readonly folder: string;
  readonly tree: string;
  readonly home: string;
  readonly bin: string;
  readonly state: string;
  constructor() {
    fixtureCount += 1;
    this.folder = join(work, `case-${fixtureCount}`);
    const made = run([bash, join(root, "app/scripts/release/fixture.sh"), this.folder], root);
    if (made.status !== 0) throw new Error(`fixture.sh failed: ${made.out}`);
    this.home = join(this.folder, "home");
    this.tree = join(this.home, "cc-app");
    this.bin = join(this.folder, "bin");
    this.state = join(this.folder, "state");
  }
  /** The fixture's own git: none of this machine's configuration. */
  git(...args: string[]): Ran {
    return run([git, "-C", this.tree, "-c", "user.name=test", "-c", "user.email=test@example.com", ...args], this.tree, {
      HOME: this.home,
      GIT_CONFIG_NOSYSTEM: "1",
      GIT_CONFIG_GLOBAL: "/dev/null",
    });
  }
  head(): string {
    return this.git("rev-parse", "HEAD").out.trim();
  }
  write(path: string, text: string): void {
    mkdirSync(join(this.tree, path, ".."), { recursive: true });
    writeFileSync(join(this.tree, path), text);
  }
  read(path: string): string {
    return readFileSync(join(this.tree, path), "utf8");
  }
  /** What changed, committed on main and pushed, so main as origin holds it has it too. */
  commitAndPush(subject: string): void {
    for (const args of [["add", "-A"], ["commit", "-q", "-m", subject], ["push", "-q", "origin", "main"]]) {
      const ran = this.git(...args);
      if (ran.status !== 0) throw new Error(`git ${args.join(" ")}: ${ran.out}`);
    }
  }
  /** A script of the checkout, in an environment of its own with the stand-ins first on PATH. */
  script(script: string, args: string[], env: Record<string, string> = {}, cwd = this.tree): Ran {
    return run([bash, script, ...args], cwd, {
      PATH: `${this.bin}:/usr/bin:/bin`,
      HOME: this.home,
      STANDIN_STATE: this.state,
      STANDIN_PYTHON: python,
      ...env,
    });
  }
  release(args: string[], env: Record<string, string> = {}): Ran {
    return this.script("app/scripts/release.sh", args, env);
  }
  calls(): string {
    return readFileSync(join(this.state, "calls.log"), "utf8");
  }
  /** A recorded Mac check report, at this checkout's HEAD unless another commit is asked for. */
  macCheck(name: string, atHead = true): string {
    let text = readFileSync(join(fixtures, `${name}.md`), "utf8");
    const recorded = /^- Commit: ([0-9a-f]{40}) on /m.exec(text)?.[1];
    if (!recorded) throw new Error(`${name}.md names no commit`);
    if (atHead) {
      const head = this.head();
      text = text.replaceAll(recorded, head).replaceAll(recorded.slice(0, 7), head.slice(0, 7));
    }
    const path = join(this.folder, `${name}.md`);
    writeFileSync(path, text);
    return path;
  }
}

/** Nothing built, signed or written: what every refusal before the build leaves. */
function expectNothingDone(fixture: Fixture): void {
  const calls = fixture.calls();
  expect(calls).not.toMatch(/^bun run build/m);
  expect(calls).not.toMatch(/^swift build/m);
  expect(calls).not.toMatch(/^codesign .* --sign /m);
  expect(calls).not.toMatch(/^xcrun notarytool submit/m);
  expect(existsSync(join(fixture.tree, "build/release"))).toBe(false);
}
function expectRefused(ran: Ran, says: string): void {
  if (ran.status !== 64) console.log(ran.out);
  expect(ran.status).toBe(64);
  expect(ran.out).toContain(says);
}
function plistVersions(path: string): { short?: string; build?: string } {
  const ran = run(
    [
      python,
      "-I",
      "-c",
      'import json, plistlib, sys; p = plistlib.load(open(sys.argv[1], "rb")); print(json.dumps({"short": p.get("CFBundleShortVersionString"), "build": p.get("CFBundleVersion")}))',
      path,
    ],
    root,
  );
  return JSON.parse(ran.out) as { short?: string; build?: string };
}

describe("the version, from one source", () => {
  test("core/package.json's version is <major>.<minor>.<patch>, which CFBundleShortVersionString can carry", () => {
    expect(pkg.version).toMatch(/^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/);
  });

  test("app/Info.plist, the template, carries no version of its own", () => {
    const template = readFileSync(join(root, "app/Info.plist"), "utf8");
    expect(template).not.toContain("<key>CFBundleShortVersionString</key>");
    expect(template).not.toContain("<key>CFBundleVersion</key>");
  });

  test("make-app.sh writes both with version.sh, after it copies the template and before it signs", () => {
    const makeApp = readFileSync(join(root, "app/scripts/make-app.sh"), "utf8");
    const copied = makeApp.indexOf('cp "$package/Info.plist" "$app/Contents/Info.plist"');
    const written = makeApp.indexOf('"$package/scripts/version.sh" --write "$app/Contents/Info.plist"');
    const signed = makeApp.indexOf("codesign ");
    expect(copied).toBeGreaterThan(-1);
    expect(written).toBeGreaterThan(copied);
    expect(signed).toBeGreaterThan(written);
  });

  test(
    "the core answers hello with core/package.json's version",
    () => {
      const dispatch = readFileSync(join(root, "core/src/protocol/dispatch.ts"), "utf8");
      expect(dispatch).toMatch(/^import pkg from "\.\.\/\.\.\/package\.json"/m);
      expect(dispatch).toContain("export const VERSION: string = pkg.version;");
      // And the compiled core, when one is here: CC_CORE_BIN, or core/dist/cc-core.
      const compiled = process.env.CC_CORE_BIN ?? join(root, "core/dist/cc-core");
      if (existsSync(compiled)) {
        const answered = Bun.spawnSync([compiled], {
          stdin: Buffer.from('{"id":1,"method":"hello"}\n'),
          env: { PATH: "/usr/bin:/bin", HOME: work },
          timeout: LONG,
        });
        const hello = JSON.parse(answered.stdout.toString().split("\n")[0]) as { result: { version: string } };
        expect(hello.result.version).toBe(pkg.version);
      }
    },
    LONG,
  );

  test(
    "version.sh gives core/package.json's version and the count of commits at HEAD, in this checkout",
    () => {
      const ran = run([bash, "app/scripts/version.sh"], root, { PATH: process.env.PATH ?? "/usr/bin:/bin" });
      expect(ran.status).toBe(0);
      const shallow = run([git, "rev-parse", "--is-shallow-repository"], root, { PATH: process.env.PATH ?? "/usr/bin:/bin" }).out.trim();
      const count = shallow === "false" ? run([git, "rev-list", "--count", "HEAD"], root).out.trim() : "0";
      expect(ran.out.split("\n")).toContain(`${pkg.version} ${count}`);
    },
    LONG,
  );

  test(
    "version.sh --write puts both into an Info.plist, as make-app.sh asks it to",
    () => {
      const fixture = new Fixture();
      const plist = join(fixture.folder, "Info.plist");
      writeFileSync(plist, readFileSync(join(root, "app/Info.plist")));
      const ran = fixture.script("app/scripts/version.sh", ["--write", plist]);
      expect(ran.status).toBe(0);
      expect(plistVersions(plist)).toEqual({ short: pkg.version, build: "1" });
      expect(fixture.calls()).toContain(`plutil -replace CFBundleShortVersionString -string ${pkg.version} ${plist}`);
    },
    LONG,
  );

  test(
    "CFBundleVersion only grows: each commit on main adds one, and a merge adds the branch's and its own",
    () => {
      const fixture = new Fixture();
      const build = () => Number(fixture.script("app/scripts/version.sh", []).out.trim().split(" ")[1]);
      const builds = [build()];
      fixture.write("notes/one.txt", "one\n");
      fixture.commitAndPush("one more commit");
      builds.push(build());
      expect(fixture.git("switch", "-q", "-c", "task/branch").status).toBe(0);
      fixture.write("notes/two.txt", "two\n");
      fixture.git("add", "-A");
      fixture.git("commit", "-q", "-m", "a task's commit");
      fixture.git("switch", "-q", "main");
      expect(fixture.git("merge", "-q", "--no-ff", "-m", "the merge", "task/branch").status).toBe(0);
      builds.push(build());
      expect(builds).toEqual([1, 2, 4]);
    },
    LONG,
  );

  test(
    "in a shallow clone version.sh says so and gives 0, which no release has, and release.sh refuses it",
    () => {
      const fixture = new Fixture();
      fixture.write("notes/one.txt", "one\n");
      fixture.commitAndPush("a second commit");
      const shallow = join(fixture.folder, "shallow");
      expect(run([git, "clone", "-q", "--depth", "1", `file://${join(fixture.folder, "origin.git")}`, shallow], root, { HOME: fixture.home }).status).toBe(0);
      const version = fixture.script("app/scripts/version.sh", [], {}, shallow);
      expect(version.status).toBe(0);
      expect(version.out).toContain(`${pkg.version} 0`);
      expect(version.out).toContain("this is a shallow clone");
      const released = fixture.script("app/scripts/release.sh", ["--no-mac-check"], {}, shallow);
      expectRefused(released, "this is a shallow clone, whose count of commits is short");
    },
    LONG,
  );

  test(
    "out of a git checkout version.sh says so and gives 0",
    () => {
      const folder = join(work, "no-git");
      mkdirSync(join(folder, "app/scripts"), { recursive: true });
      mkdirSync(join(folder, "core"), { recursive: true });
      writeFileSync(join(folder, "app/scripts/version.sh"), readFileSync(join(root, "app/scripts/version.sh")));
      writeFileSync(join(folder, "core/package.json"), readFileSync(join(root, "core/package.json")));
      const ran = run([bash, "app/scripts/version.sh"], folder, { GIT_CEILING_DIRECTORIES: work });
      expect(ran.status).toBe(0);
      expect(ran.out).toContain(`${pkg.version} 0`);
      expect(ran.out).toContain("is not a git checkout of its own");
    },
    LONG,
  );

  test(
    "a version CFBundleShortVersionString cannot carry: version.sh fails, and release.sh refuses",
    () => {
      const fixture = new Fixture();
      fixture.write("core/package.json", fixture.read("core/package.json").replace(`"version": "${pkg.version}"`, '"version": "0.2.0-beta.1"'));
      fixture.commitAndPush("a pre-release version");
      const version = fixture.script("app/scripts/version.sh", []);
      expect(version.status).toBe(1);
      expect(version.out).toContain("CFBundleShortVersionString takes three numbers");
      const released = fixture.release(["--no-mac-check"]);
      expectRefused(released, "app/scripts/version.sh gives no version a release can carry");
      expectNothingDone(fixture);
    },
    LONG,
  );

  test(
    "a release carries the one version everywhere: the core's hello, the app's Info.plist and the report, beside the pinned herdr-core",
    () => {
      const fixture = new Fixture();
      const released = fixture.release(["--mac-check", fixture.macCheck("passing")]);
      if (released.status !== 0) console.log(released.out);
      expect(released.status).toBe(0);
      const folder = join(fixture.tree, `build/release/${pkg.version}`);
      expect(plistVersions(join(folder, "signing/CC for Mac.app/Contents/Info.plist"))).toEqual({ short: pkg.version, build: "1" });
      expect(plistVersions(join(folder, "app/CC for Mac.app/Contents/Info.plist"))).toEqual({ short: pkg.version, build: "1" });
      const report = readFileSync(join(folder, "report.md"), "utf8");
      expect(report).toContain(`- Version: ${pkg.version}, build 1 (CFBundleShortVersionString and CFBundleVersion)`);
      expect(report).toContain(`passed: the core answers hello as cc-core ${pkg.version}, and cc-hook prints nothing and exits 0`);
      expect(report).toContain(`- herdr-core: hc ${herdr.version}, as tools/herdr-proof/pins.json pins it, fetched and checked by tools/herdr-core/fetch.ts`);
      expect(readdirSync(join(folder, "signing/CC for Mac.app/Contents/MacOS")).sort()).toEqual(["CCForMac", "cc-core", "cc-hook", "herdr-core"]);
      expect(report).toContain(`- The Mac check: tools/mac-check.sh --app-steps at ${fixture.head()}, ${steps.length} steps, each passed: mac-check.md`);
      expect(readdirSync(folder).sort()).toEqual(
        [`CC-for-Mac-${pkg.version}.zip`, `CC-for-Mac-${pkg.version}.zip.sha256`, "app", "mac-check.md", "release.log", "report.md", "signing"].sort(),
      );
      expect(released.out.trim().split("\n").at(-1)).toMatch(
        new RegExp(
          `^release ${pkg.version.replaceAll(".", "\\.")} \\(build 1\\) · [0-9a-f]{7} · .* · Mac check ${steps.length} passed · core: core-allow-jit · herdr-core ${herdr.version.replaceAll(".", "\\.")} · .* · exit 0$`,
        ),
      );
    },
    LONG,
  );
});

describe("release.sh refuses, with exit code 64 and nothing built, signed or written", () => {
  test(
    "a tree with a change not committed, or a file git does not track",
    () => {
      const fixture = new Fixture();
      fixture.write("core/package.json", `${fixture.read("core/package.json")}\n`);
      expectRefused(fixture.release(["--no-mac-check"]), "the tree has changes that are not committed");
      expectNothingDone(fixture);
      fixture.git("checkout", "-q", "--", "core/package.json");
      fixture.write("notes.txt", "a file git does not track\n");
      expectRefused(fixture.release(["--no-mac-check"]), "the tree has changes that are not committed");
      expectNothingDone(fixture);
    },
    LONG,
  );

  test(
    "a HEAD that is not origin/main: a commit main does not have, or main ahead of HEAD",
    () => {
      const fixture = new Fixture();
      fixture.write("notes/ahead.txt", "ahead\n");
      fixture.git("add", "-A");
      fixture.git("commit", "-q", "-m", "a commit main does not have");
      expectRefused(fixture.release(["--no-mac-check"]), "and origin/main is");
      expectNothingDone(fixture);
      // Main moves on, from another clone, and HEAD is behind it.
      fixture.git("reset", "-q", "--hard", "origin/main");
      const other = join(fixture.folder, "other");
      run([git, "clone", "-q", join(fixture.folder, "origin.git"), other], root, { HOME: fixture.home });
      writeFileSync(join(other, "later.txt"), "later\n");
      const env = { HOME: fixture.home, GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null" };
      run([git, "-C", other, "add", "-A"], other, env);
      run([git, "-C", other, "-c", "user.name=test", "-c", "user.email=test@example.com", "commit", "-q", "-m", "main moves on"], other, env);
      expect(run([git, "-C", other, "push", "-q", "origin", "main"], other, env).status).toBe(0);
      const ran = fixture.release(["--no-mac-check"]);
      expectRefused(ran, "and origin/main is");
      expect(fixture.calls()).toMatch(/^git fetch origin main$/m);
      expectNothingDone(fixture);
    },
    LONG,
  );

  test(
    "versions that disagree: a template that carries a version of its own",
    () => {
      const fixture = new Fixture();
      fixture.write(
        "app/Info.plist",
        fixture.read("app/Info.plist").replace("\t<key>CFBundlePackageType</key>", "\t<key>CFBundleShortVersionString</key>\n\t<string>0.0.9</string>\n\t<key>CFBundlePackageType</key>"),
      );
      fixture.commitAndPush("a template with a version of its own");
      expectRefused(fixture.release(["--no-mac-check"]), "versions that disagree: app/Info.plist carries a version of its own");
      expectNothingDone(fixture);
    },
    LONG,
  );

  test(
    "versions that disagree: a build no greater than an earlier release's",
    () => {
      const fixture = new Fixture();
      const earlier = join(fixture.tree, "build/release/0.0.9");
      mkdirSync(earlier, { recursive: true });
      writeFileSync(join(earlier, "report.md"), "# A release of CC for Mac (CC-53)\n\n- Version: 0.0.9, build 5 (CFBundleShortVersionString and CFBundleVersion)\n");
      writeFileSync(join(earlier, "CC-for-Mac-0.0.9.zip"), "an earlier release\n");
      const ran = fixture.release(["--no-mac-check"]);
      expectRefused(ran, "versions that disagree: CFBundleVersion only grows, and build/release/0.0.9 released 0.0.9 as build 5, while HEAD's build is 1");
      expect(fixture.calls()).not.toMatch(/^bun run build/m);
      expect(existsSync(join(fixture.tree, `build/release/${pkg.version}`))).toBe(false);
    },
    LONG,
  );

  test(
    "versions that disagree: a core that answers hello with another version, once built",
    () => {
      const fixture = new Fixture();
      const ran = fixture.release(["--no-mac-check"], { STANDIN_CORE_VERSION: "0.2.0" });
      expectRefused(ran, `versions that disagree: core/package.json says ${pkg.version}, and the core built from it answers hello with 0.2.0`);
      expect(fixture.calls()).not.toMatch(/^codesign .* --sign /m);
      expect(existsSync(join(fixture.tree, `build/release/${pkg.version}/CC-for-Mac-${pkg.version}.zip`))).toBe(false);
    },
    LONG,
  );

  for (const set of ["core-risk-library-validation", "core-risk-dyld-environment", "core-risk-bun-docs"]) {
    test(
      `app/entitlements/core.set naming ${set}`,
      () => {
        const fixture = new Fixture();
        fixture.write("app/entitlements/core.set", fixture.read("app/entitlements/core.set").replace(/^core-allow-jit$/m, set));
        fixture.commitAndPush(`core.set names ${set}`);
        expectRefused(fixture.release(["--no-mac-check"]), `names ${set}, a set that holds an entitlement`);
        expectNothingDone(fixture);
      },
      LONG,
    );
  }

  test("core.set as this repository holds it names core-allow-jit, until CC-3's run measures the set", () => {
    const lines = readFileSync(join(root, "app/entitlements/core.set"), "utf8")
      .split("\n")
      .filter((line) => line.trim() !== "" && !line.trim().startsWith("#"));
    expect(lines).toEqual(["core-allow-jit"]);
    expect(existsSync(join(root, "app/entitlements/core-allow-jit.plist"))).toBe(true);
  });

  const reports: [string, string, boolean][] = [
    ["failed", "the Mac check failed a step: check-no-keys", true],
    ["skipped", "the Mac check skipped a step, and a skip is not a pass: zip", true],
    ["passing", "the Mac check names another commit", false],
    ["no-app-steps", "the Mac check is a run without --app-steps", true],
    ["dirty", "the Mac check ran on a tree with changes not committed", true],
  ];
  for (const [name, says, atHead] of reports) {
    test(
      `a Mac check report: ${atHead ? name : "passing, at another commit"}`,
      () => {
        const fixture = new Fixture();
        expectRefused(fixture.release(["--mac-check", fixture.macCheck(name, atHead)]), says);
        expectNothingDone(fixture);
      },
      LONG,
    );
  }

  test(
    "no Mac check at all, unless --no-mac-check says to go on without one",
    () => {
      const fixture = new Fixture();
      expectRefused(fixture.release([]), "the release has no Mac check: give --mac-check <report.md>");
      expectNothingDone(fixture);
    },
    LONG,
  );
});

describe("the recorded Mac check reports", () => {
  const rows = (name: string) =>
    readFileSync(join(fixtures, `${name}.md`), "utf8")
      .split("\n")
      .flatMap((line) => {
        const row = /^\| (\d+) \| `([^`]+)`: (.*?) \| (passed|failed|skipped) \| /.exec(line);
        return row ? [{ n: Number(row[1]), id: row[2], title: row[3].replaceAll("\\|", "|"), result: row[4] }] : [];
      });

  for (const name of ["passing", "failed", "skipped", "no-app-steps", "dirty"]) {
    test(`${name}.md holds the steps tools/mac-check.sh --list names, in order (else: tools/release/record-fixtures.sh)`, () => {
      expect(rows(name).map(({ n, id, title }) => ({ n, id, title }))).toEqual(steps.map(({ id, title }, i) => ({ n: i + 1, id, title })));
    });
  }

  test("each says what it was recorded to say", () => {
    const text = (name: string) => readFileSync(join(fixtures, `${name}.md`), "utf8");
    const results = (name: string) => rows(name).map((row) => row.result);
    expect(results("passing").every((result) => result === "passed")).toBe(true);
    expect(text("passing")).toContain("- The steps that drive the desktop: run, as the run was given --app-steps");
    expect(text("passing")).toContain("- Exit code 0: every step passed.");
    expect(results("failed")).toContain("failed");
    expect(results("skipped")).toContain("skipped");
    expect(results("skipped")).not.toContain("failed");
    expect(text("no-app-steps")).toContain("- The steps that drive the desktop: skipped, as the run was not given --app-steps");
    expect(text("dirty")).toMatch(/^- Commit: [0-9a-f]{40} on .*, with changes not committed$/m);
  });
});
