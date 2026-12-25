// The herdr-core proof's own tests (CC-8): what it may run, the environment it gives hc,
// the replays, the screen comparison, the clocks and the stand-in harness. None of them
// runs hc; test.sh runs the proof end to end against the pinned hc.
import { afterAll, describe, expect, test } from "bun:test";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { timing } from "./lib/cases";
import { matchClock, readClocks } from "./lib/clocks";
import { attachCommand, checkCall, CONFIG, envCommand, type Scratch, scratchEnv, withJson } from "./lib/hc";
import { readPins } from "./lib/install";
import { COLS, expectedMarkers, MISSED, marker, PART_ONE_DRAWN, PART_TWO_DRAWN, RENDERERS, ROWS, replay } from "./lib/replays";
import { compareDumps, compareWithRead, parseDump, placeMarkers } from "./lib/screen";
import { Screen } from "./stand-in/vt";

const scratch: Scratch = {
  hc: "/opt/hc/herdr-core",
  session: "cc-for-mac",
  root: "/r",
  home: "/r/home",
  state: "/r/state",
  config: "/r/config",
  data: "/r/data",
  runtime: "/tmp/ccp-test",
  log: "/r/hc.log",
};

describe("the hc calls the proof may make", () => {
  test("it starts, lists, reads and stops", () => {
    for (const args of [
      ["run", "--bg", "--keep", "--no-parent", "--json", "--name", "a", "--cwd", "/r/home", "--", "/bin/sh", "/x/replay.sh"],
      ["get", "a", "--json"],
      ["read", "a", "--lines", "200"],
      ["ls", "--all", "--json"],
      ["kill", "t1"],
      ["rm", "t1"],
      ["server", "start", "--json"],
      ["server", "status", "--json"],
      ["server", "stop", "--json"],
      ["schema", "--json"],
      ["--version"],
      ["--licenses"],
    ]) {
      expect(() => checkCall(args)).not.toThrow();
    }
  });

  test("it never types, sends, interrupts or executes in a session", () => {
    for (const args of [
      ["send", "a", "hello"],
      ["keys", "a", "enter"],
      ["interrupt", "a"],
      ["exec", "ls"],
      ["attach", "a"],
      ["attach", "--observe", "a"],
      ["put", "a", "file"],
      ["update"],
      ["machine", "add", "vps"],
      ["server", "restart"],
      ["templates"],
    ]) {
      expect(() => checkCall(args)).toThrow();
    }
  });

  test("it never runs a template: the program follows -- by absolute path", () => {
    expect(() => checkCall(["run", "reviewer", "review src/x.rs"])).toThrow();
    expect(() => checkCall(["run", "--bg", "--", "claude"])).toThrow();
    expect(() => checkCall(["run", "--bg", "--", "./claude"])).toThrow();
    expect(() => checkCall(["run", "--bg"])).toThrow();
    expect(() => checkCall(["run", "--on", "vps", "--", "/bin/sh"])).toThrow();
    expect(() => checkCall(["run", "--parent", "t1", "--", "/bin/sh"])).toThrow();
  });

  test("--json stays among hc's own options", () => {
    expect(withJson(["run", "--bg", "--", "/bin/sh", "x"])).toEqual(["run", "--bg", "--json", "--", "/bin/sh", "x"]);
    expect(withJson(["get", "a"])).toEqual(["get", "a", "--json"]);
  });
});

describe("the environment hc gets", () => {
  const saved = { ...process.env };
  afterAll(() => {
    for (const key of Object.keys(process.env)) if (!(key in saved)) delete process.env[key];
    Object.assign(process.env, saved);
  });

  test("nothing of the caller's reaches it: no HC_* of the person's, no BUN_*, no PATH", () => {
    Object.assign(process.env, {
      HC_SOCKET: "/run/user/501/herdr-core/default.sock",
      HC_SESSION: "default",
      HC_TERMINAL_ID: "t9",
      HC_TERMINAL_SOCKET: "/run/user/501/herdr-core/default.sock",
      BUN_OPTIONS: "--preload /tmp/x.ts",
      CLAUDE_CODE_SESSION: "x",
      PATH: "/opt/evil/bin:/usr/bin",
    });
    const env = scratchEnv(scratch);
    expect(Object.keys(env).sort()).toEqual(
      ["HC_SESSION", "HOME", "LANG", "LOGNAME", "PATH", "SHELL", "TERM", "USER", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_RUNTIME_DIR", "XDG_STATE_HOME"].sort(),
    );
    expect(env.HC_SESSION).toBe("cc-for-mac");
    expect(env.HOME).toBe("/r/home");
    expect(env.SHELL).toBe("/bin/sh");
    expect(env.PATH).toBe("/usr/bin:/bin:/usr/sbin:/sbin");
    expect(env.XDG_RUNTIME_DIR).toBe("/tmp/ccp-test");
  });

  test("the harness's command clears whatever environment the harness passes on", () => {
    const command = attachCommand(scratch, "window-classic");
    expect(command.slice(0, 2)).toEqual(["/usr/bin/env", "-i"]);
    expect(command.slice(-4)).toEqual(["-c", 'sleep 86399 | exec "$0" attach --observe "$1"', "/opt/hc/herdr-core", "window-classic"]);
    expect(command).toContain("HC_SESSION=cc-for-mac");
    expect(envCommand(scratch, ["/bin/sh", "app.sh"]).slice(0, 2)).toEqual(["/usr/bin/env", "-i"]);
  });

  test("the scratch core types nothing on its own and starts plain shells", () => {
    expect(CONFIG).toContain("notes = false");
    expect(CONFIG).toContain('shell = ["/bin/sh"]');
    expect(CONFIG).toContain('headless = "120x40"');
  });
});

describe("the replays", () => {
  for (const renderer of RENDERERS) {
    test(`${renderer}: the markers end up where the renderer puts them`, () => {
      const { one, two } = replay(renderer);
      const screen = new Screen(COLS, ROWS);
      screen.write(one);
      expect(screen.text().join("\n")).toContain(PART_ONE_DRAWN);
      expect(screen.text().join("\n")).not.toContain(marker(1));
      screen.write(two);
      const shown = screen.text().join("\n");
      expect(shown).toContain(PART_TWO_DRAWN);
      const expected = expectedMarkers(renderer);
      for (let n = 1; n <= MISSED; n++) expect(shown.includes(marker(n))).toBe(expected[marker(n)] === "screen");
    });
  }

  test("the fullscreen renderer draws on the alternate screen, the classic one on the main screen", () => {
    expect(replay("fullscreen").one).toContain("\x1b[?1049h");
    expect(replay("classic").one).not.toContain("\x1b[?1049h");
    expect(replay("classic").two).not.toContain("\x1b[?1049");
  });

  test("a replay only writes: it asks the terminal nothing", () => {
    for (const renderer of RENDERERS) {
      const { one, two } = replay(renderer);
      // DA1 and DA2, DSR, window reports, the keyboard protocol's query, OSC colour queries.
      expect(one + two).not.toMatch(/\x1b\[(?:[>=]?0?c|[56]n|1[48]t|\?u)|\x1b\]1[0-2];\?/);
    }
  });
});

describe("screens", () => {
  test("a dump is rows, then the cursor", () => {
    const dump = parseDump("one  \ntwo\n\ncursor 2 4\n");
    expect(dump.rows).toEqual(["one  ", "two", ""]);
    expect(dump.cursor).toEqual({ row: 2, col: 4 });
  });

  test("trailing spaces and empty rows at the bottom do not count; text and the cursor do", () => {
    const a = parseDump("one\ntwo\ncursor 1 1");
    expect(compareDumps(a, parseDump("one   \ntwo\n\n\ncursor 1 1")).matches).toBe(true);
    expect(compareDumps(a, parseDump("one\nTwo\ncursor 1 1")).differences).toEqual(['row 2: before "two", after "Two"']);
    expect(compareDumps(a, parseDump("one\ntwo\ncursor 2 1")).differences).toEqual(["cursor: before 1,1, after 2,1"]);
    expect(compareWithRead(a, "one\ntwo").matches).toBe(true);
    // A view that fills the second cell of a wide character still matches hc read.
    expect(compareWithRead(parseDump("日 本  ✅ x\ncursor 0 0"), "日本 ✅x").matches).toBe(true);
    expect(compareWithRead(parseDump("日本 ✅ y\ncursor 0 0"), "日本 ✅x").matches).toBe(false);
  });

  test("markers are on the screen, in history only, or lost", () => {
    const screen = parseDump("missed-02\ncursor 1 1");
    expect(placeMarkers(["missed-01", "missed-02", "missed-03"], screen, "missed-01\nmissed-02")).toEqual({
      "missed-01": "history",
      "missed-02": "screen",
      "missed-03": "lost",
    });
  });
});

describe("clocks and the threshold", () => {
  test("the harness's time is matched to the clock it falls under", () => {
    const start = { uptime_raw: 1_000n, monotonic: 900_000_000_000n };
    expect(matchClock(start, 2_000n)).toEqual({ clock: "uptime_raw", ns: 1_000n });
    expect(matchClock(start, 900_000_500_000n)?.clock).toBe("monotonic");
    expect(matchClock(start, 500n)).toBeNull();
    expect(Object.keys(readClocks()).length).toBeGreaterThan(1);
  });

  test("every sample must come in under the threshold, not only the median", () => {
    const at = (ms: number) => ({ readyNs: ms * 1e6 }) as any;
    expect(timing([at(10), at(20), at(30)], 5).under_threshold).toBe(true);
    expect(timing([at(10), at(20), at(1200)], 5).under_threshold).toBe(false);
    expect(timing([at(10), { readyNs: null } as any], 5).under_threshold).toBeNull();
    expect(timing([at(505)], 5).da1_suspect).toBe(true);
  });
});

describe("pins", () => {
  test("the proof runs herdr-core 0.1.23, pinned by checksum, protocol generation 1", () => {
    const pins = readPins();
    expect(pins.version).toBe("0.1.23");
    expect(pins.generation).toBe(1);
    expect(pins.targets["macos-aarch64"].sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(pins.targets["macos-aarch64"].url).toBe("https://releases.herdr.dev/core/0.1.23/herdr-core-macos-aarch64.tar.gz");
    expect(pins.macos_signature.team).toBe("2W9652Q7QR");
  });
});

describe("the stand-in harness", () => {
  const dir = mkdtempSync(join(tmpdir(), "cc-herdr-proof-test-"));
  afterAll(() => rmSync(dir, { recursive: true, force: true }));

  const harness = (dump: string, ready: string, ...command: string[]) =>
    Bun.spawn(
      [process.execPath, join(import.meta.dir, "stand-in", "term-harness.ts"), "attach", "--command", ...command, "--dump-screen", dump, "--ready-file", ready, "--cols", "40", "--rows", "6"],
      { stdout: "pipe", stderr: "pipe" },
    );

  test("it writes the screen and the ready time at the first frame after output, and exits with its program's status", async () => {
    const dump = join(dir, "screen.txt");
    const ready = join(dir, "ready");
    const before = readClocks();
    const child = harness(dump, ready, "/bin/sh", "-c", 'printf "\\033[2J\\033[3;5Hdrawn 日本 ✅"; sleep 0.3; exit 3');
    expect(await child.exited).toBe(3);
    const at = BigInt(readFileSync(ready, "utf8").trim());
    expect(matchClock(before, at)).not.toBeNull();
    const shown = parseDump(readFileSync(dump, "utf8"));
    expect(shown.rows.length).toBe(6);
    expect(shown.rows[2]).toBe("    drawn 日本 ✅");
    // Counted from 0, as the terminal proof's harness counts.
    expect(shown.cursor).toEqual({ row: 2, col: 17 });
  });

  test("a cursor waiting at the end of a full row is at the width", async () => {
    const dump = join(dir, "full.txt");
    const child = harness(dump, join(dir, "full.ready"), "/bin/sh", "-c", `printf '%s' ${"x".repeat(40)}; sleep 0.3`);
    expect(await child.exited).toBe(0);
    expect(parseDump(readFileSync(dump, "utf8")).cursor).toEqual({ row: 0, col: 40 });
  });

  test("it answers DA1, and the first frame after output is taken even when it shows nothing", async () => {
    const dump = join(dir, "da1.txt");
    const answer = join(dir, "answer");
    // Like hc attach in a terminal: an invisible query first, the screen only after the answer.
    const script = `printf "\\033[c"; IFS= read -r -d c reply; printf '%s' "$reply" > ${answer}; sleep 0.1; printf drawn; sleep 0.3`;
    const child = harness(dump, join(dir, "da1.ready"), "/bin/bash", "-c", script);
    expect(await child.exited).toBe(0);
    expect(readFileSync(answer, "utf8")).toBe("\x1b[?62;22");
    expect(readFileSync(dump, "utf8")).not.toContain("drawn");
  });

  test("SIGTERM closes it with 143", async () => {
    const child = harness(join(dir, "term.txt"), join(dir, "term.ready"), "/bin/sh", "-c", "printf up; exec sleep 30");
    await Bun.sleep(300);
    child.kill("SIGTERM");
    expect(await child.exited).toBe(143);
  });
});
