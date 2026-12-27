// The herdr-core fetch's tests (CC-52), on Linux with the Linux target's pin. One test
// downloads the release from releases.herdr.dev; the others refuse files that are not the
// pinned ones, and need no network.
//
//   bun test ./tools/herdr-core
import { afterAll, describe, expect, test } from "bun:test";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { readPins, sha256, thisTarget } from "../herdr-proof/lib/install.ts";

const FETCH = join(import.meta.dir, "fetch.ts");
const pins = readPins();
const target = thisTarget();
const pin = pins.targets[target]!;
const scratch = mkdtempSync(join(tmpdir(), "cc-herdr-fetch-"));

afterAll(() => rmSync(scratch, { recursive: true, force: true }));

function fetch(args: string[], env: Record<string, string> = {}) {
  const out = Bun.spawnSync([process.execPath, FETCH, ...args], {
    env: { PATH: "/usr/bin:/bin", HOME: scratch, ...proxyEnv(), ...env },
    stdout: "pipe",
    stderr: "pipe",
    timeout: 180_000,
  });
  return { status: out.exitCode, stdout: out.stdout.toString(), stderr: out.stderr.toString() };
}

/** The machine's proxy and CA settings, so that the download goes the way curl's would. */
function proxyEnv(): Record<string, string> {
  const env: Record<string, string> = {};
  for (const key of ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "NO_PROXY", "no_proxy", "SSL_CERT_FILE", "CURL_CA_BUNDLE"]) {
    if (process.env[key]) env[key] = process.env[key]!;
  }
  return env;
}

const folderIn = (cache: string) => join(cache, `hc-${pins.version}-${target}`);

describe("tools/herdr-core/fetch.ts", () => {
  test("refuses an option it does not know, as a usage error", () => {
    const out = fetch(["--pins", "/tmp/other.json"]);
    expect(out.status).toBe(64);
    expect(out.stderr).toContain("no such option: --pins");
  });

  test("refuses an archive that is not the pinned one, and keeps nothing of it", () => {
    const cache = join(scratch, "wrong-archive");
    const archive = join(scratch, "wrong.tar.gz");
    writeFileSync(archive, "not herdr-core");
    const out = fetch(["--archive", archive, "--offline", "--cache", cache]);
    expect(out.status).toBe(1);
    expect(out.stderr).toContain("refused: archive checksum");
    expect(out.stderr).toContain(`pinned ${pin.sha256}`);
    expect(existsSync(folderIn(cache))).toBe(false);
  });

  test("removes a folder already there whose executable is not the pinned one, when it cannot be replaced", () => {
    const cache = join(scratch, "tampered");
    const folder = folderIn(cache);
    mkdirSync(folder, { recursive: true });
    writeFileSync(join(folder, "herdr-core"), "#!/bin/sh\necho hc 0.1.23\n", { mode: 0o755 });
    const archive = join(scratch, "also-wrong.tar.gz");
    writeFileSync(archive, "still not herdr-core");
    const out = fetch(["--archive", archive, "--offline", "--cache", cache]);
    expect(out.status).toBe(1);
    expect(out.stderr).toContain("refused: archive checksum");
    expect(existsSync(folder)).toBe(false);
  });

  const cache = join(scratch, "fetched");

  test(`downloads hc ${pins.version} for ${target} from releases.herdr.dev, and checks both SHA-256s against the pins`, () => {
    const out = fetch(["--cache", cache]);
    expect(out.stderr).toBe("");
    expect(out.status).toBe(0);
    const lines = out.stdout.trim().split("\n");
    expect(lines.at(-1)).toBe(folderIn(cache));
    expect(lines).toContain(`archive checksum: ${pin.sha256}, pinned ${pin.sha256}`);
    expect(lines).toContain(`executable checksum: ${pin.executable_sha256}`);
    expect(lines).toContain(`version: hc ${pins.version}`);
    const folder = folderIn(cache);
    expect(sha256(join(folder, "herdr-core"))).toBe(pin.executable_sha256);
    expect(sha256(join(folder, "LICENSE"))).toBe(pins.license_sha256);
    expect(sha256(join(folder, "THIRD-PARTY-NOTICES"))).toBe(pins.notices_sha256);
    const version = Bun.spawnSync([join(folder, "herdr-core"), "--version"], { env: { PATH: "/usr/bin:/bin", HOME: scratch } });
    expect(version.stdout.toString().trim()).toBe(`hc ${pins.version}`);
  });

  test("uses the folder it fetched, without the network, while it still matches the pins", () => {
    // A proxy nobody answers: any download would fail.
    const out = fetch(["--offline", "--cache", cache], { HTTPS_PROXY: "http://127.0.0.1:9", https_proxy: "http://127.0.0.1:9" });
    expect(out.status).toBe(0);
    expect(out.stdout).not.toContain("download:");
    expect(out.stdout.trim().split("\n").at(-1)).toBe(folderIn(cache));
  });

  test("takes a copy of the pinned archive in place of a download, and refuses it with one byte changed", () => {
    // The release archive, downloaded once more into the scratch folder by curl alone.
    const archive = join(scratch, "release.tar.gz");
    const got = Bun.spawnSync(
      ["/usr/bin/curl", "--fail", "--location", "--silent", "--show-error", "--proto", "=https", "--output", archive, pin.url],
      { env: { PATH: "/usr/bin:/bin", ...proxyEnv() } },
    );
    expect(got.exitCode).toBe(0);
    const fromArchive = join(scratch, "from-archive");
    expect(fetch(["--archive", archive, "--offline", "--cache", fromArchive]).status).toBe(0);
    expect(sha256(join(folderIn(fromArchive), "herdr-core"))).toBe(pin.executable_sha256);

    const changed = join(scratch, "changed.tar.gz");
    copyFileSync(archive, changed);
    const bytes = readFileSync(changed);
    bytes[bytes.length - 1] ^= 0xff;
    writeFileSync(changed, bytes);
    const refused = join(scratch, "changed");
    const out = fetch(["--archive", changed, "--offline", "--cache", refused]);
    expect(out.status).toBe(1);
    expect(out.stderr).toContain("refused: archive checksum");
    expect(existsSync(folderIn(refused))).toBe(false);
  });
});
