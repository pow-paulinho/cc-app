// Installs the pinned hc for the proof and checks it before anything runs it (CC-8): the
// archive's checksum against pins.json, then the executable's, its version, that
// `hc --licenses` prints the notices it ships with, and on macOS that Herdr's Developer ID
// signed it. It never runs hc update: the proof's hc changes only when pins.json does.
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";

export const PINS_PATH = join(dirname(import.meta.dir), "pins.json");

export type Pins = {
  version: string;
  generation: number;
  commit: string;
  manifest: string;
  targets: Record<string, { url: string; sha256: string; executable_sha256: string }>;
  license_sha256: string;
  notices_sha256: string;
  macos_signature: { identifier: string; team: string };
};

export function readPins(path = PINS_PATH): Pins {
  return JSON.parse(readFileSync(path, "utf8"));
}

/** The release target of this machine. */
export function thisTarget(): string {
  if (process.platform === "darwin" && process.arch === "arm64") return "macos-aarch64";
  if (process.platform === "linux" && process.arch === "x64") return "linux-x86_64";
  throw new Error(`no pinned hc for ${process.platform} ${process.arch}`);
}

export function sha256(path: string): string {
  return new Bun.CryptoHasher("sha256").update(readFileSync(path)).digest("hex");
}

export type Installed = {
  hc: string;
  dir: string;
  target: string;
  version: string;
  checks: Array<{ check: string; ok: boolean; detail: string }>;
};

function run(argv: string[], env: Record<string, string>): { status: number; stdout: string; stderr: string } {
  const out = Bun.spawnSync(argv, { env, stdin: "ignore", stdout: "pipe", stderr: "pipe", timeout: 120_000 });
  return { status: out.exitCode ?? -1, stdout: out.stdout.toString(), stderr: out.stderr.toString() };
}

/** The environment for curl: the system's, so that a proxy or CA set there still applies. */
function curlEnv(): Record<string, string> {
  const keep = ["PATH", "HOME", "HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "NO_PROXY", "no_proxy", "SSL_CERT_FILE", "CURL_CA_BUNDLE"];
  const env: Record<string, string> = {};
  for (const key of keep) if (process.env[key]) env[key] = process.env[key]!;
  return env;
}

/**
 * Installs into cacheDir/hc-<version>-<target>/ and checks it. With `archive`, uses that
 * file in place of a download; it must still match the pinned checksum.
 */
export function installHc(cacheDir: string, options: { archive?: string; offline?: boolean; pins?: Pins } = {}): Installed {
  const pins = options.pins ?? readPins();
  const target = thisTarget();
  const pin = pins.targets[target];
  if (!pin) throw new Error(`pins.json has no ${target}`);
  const dir = join(cacheDir, `hc-${pins.version}-${target}`);
  const hc = join(dir, "herdr-core");
  const checks: Installed["checks"] = [];
  const check = (name: string, ok: boolean, detail: string) => {
    checks.push({ check: name, ok, detail });
    if (!ok) throw new Error(`${name}: ${detail}`);
  };

  const installedOk =
    existsSync(hc) &&
    sha256(hc) === pin.executable_sha256 &&
    existsSync(join(dir, "LICENSE")) &&
    sha256(join(dir, "LICENSE")) === pins.license_sha256 &&
    existsSync(join(dir, "THIRD-PARTY-NOTICES")) &&
    sha256(join(dir, "THIRD-PARTY-NOTICES")) === pins.notices_sha256;

  if (!installedOk) {
    const work = mkdtempSync(join(tmpdir(), "cc-herdr-proof-"));
    try {
      let archive = options.archive;
      if (!archive) {
        archive = join(work, "hc.tar.gz");
        const got = run(
          ["/usr/bin/curl", "--fail", "--location", "--silent", "--show-error", "--proto", "=https", "--output", archive, pin.url],
          curlEnv(),
        );
        check("download", got.status === 0, got.status === 0 ? pin.url : got.stderr.trim());
      }
      const archiveSha = sha256(archive);
      check("archive checksum", archiveSha === pin.sha256, `${archiveSha}, pinned ${pin.sha256}`);
      const extract = join(work, "x");
      mkdirSync(extract);
      // Only the three files the app would ship: never Herdr Core.app.
      const untar = run(["/usr/bin/tar", "-xzf", archive, "-C", extract, "herdr-core", "LICENSE", "THIRD-PARTY-NOTICES"], {
        PATH: "/usr/bin:/bin",
      });
      check("extract", untar.status === 0, untar.stderr.trim() || "herdr-core, LICENSE, THIRD-PARTY-NOTICES");
      rmSync(dir, { recursive: true, force: true });
      mkdirSync(dirname(dir), { recursive: true });
      renameSync(extract, dir);
    } finally {
      rmSync(work, { recursive: true, force: true });
    }
  }

  check("executable checksum", sha256(hc) === pin.executable_sha256, sha256(hc));
  check("LICENSE checksum", sha256(join(dir, "LICENSE")) === pins.license_sha256, "Apache-2.0, as in the repository at the tag");
  check("notices checksum", sha256(join(dir, "THIRD-PARTY-NOTICES")) === pins.notices_sha256, "THIRD-PARTY-NOTICES");

  // Neither prints more than its answer, nor starts a core.
  const env = { PATH: "/usr/bin:/bin", HOME: dir };
  const version = run([hc, "--version"], env).stdout.trim();
  check("version", version === `hc ${pins.version}`, version);
  const licenses = run([hc, "--licenses"], env).stdout;
  const licensesSha = new Bun.CryptoHasher("sha256").update(licenses).digest("hex");
  check("hc --licenses", licensesSha === pins.notices_sha256, "prints THIRD-PARTY-NOTICES byte for byte");

  if (process.platform === "darwin") {
    const sig = pins.macos_signature;
    const requirement = `=identifier "${sig.identifier}" and anchor apple generic and certificate leaf[subject.OU] = "${sig.team}"`;
    const verify = run(["/usr/bin/codesign", "--verify", "--strict", "-R", requirement, hc], env);
    check("signature", verify.status === 0, verify.status === 0 ? `Developer ID, ${sig.identifier}, team ${sig.team}` : verify.stderr.trim());
  }

  if (!options.offline) {
    const got = run(["/usr/bin/curl", "--fail", "--location", "--silent", "--show-error", "--proto", "=https", pins.manifest], curlEnv());
    if (got.status === 0) {
      const listed = JSON.parse(got.stdout)?.targets?.[target]?.sha256;
      check("manifest", listed === pin.sha256, `the release's manifest lists ${listed}`);
    } else {
      checks.push({ check: "manifest", ok: true, detail: `not reached (${got.stderr.trim()}); the pinned checksum decides` });
    }
  }
  return { hc, dir, target, version: pins.version, checks };
}
