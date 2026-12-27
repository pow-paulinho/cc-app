// A board's checkout on this Mac (CC-57): the core accepts a folder only when it is the top
// folder of a git checkout whose .zones/board.json names the board, read as a session's folder
// is, and says why it refuses any other. Real checkouts, made with /usr/bin/git.
import { afterAll, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { BoardClient } from "../../src/board/client.ts";
import { Registry } from "../../src/board/registry.ts";
import { Core } from "../../src/protocol/dispatch.ts";
import { MESSAGE_TYPES } from "../../src/protocol/messages.ts";
import { problems, rebuild } from "../../src/protocol/schema.ts";
import type { Runtime } from "../../src/runtime/index.ts";
import { checkCheckout } from "../../src/sessions/checkout.ts";
import { Programs } from "../../src/sessions/programs.ts";
import { LocalSessions } from "../../src/sessions/sessions.ts";
import { git, makeCheckouts } from "./git-fixtures.ts";

const CORE_DIR = join(import.meta.dir, "..", "..");
const root = mkdtempSync(join(tmpdir(), "cc-checkout-"));
const checkouts = makeCheckouts(join(root, "code"));
const programs = new Programs();
const resultSchema = MESSAGE_TYPES["checkout.check.result"]!;

afterAll(() => {
  programs.stop();
  rmSync(root, { recursive: true, force: true });
});

/** A repository on main whose .zones/board.json says `board`, as written. */
function repository(name: string, board: string): string {
  const folder = join(root, name);
  mkdirSync(join(folder, ".zones"), { recursive: true });
  git(folder, "init", "-q", "-b", "main");
  writeFileSync(join(folder, ".zones", "board.json"), board);
  git(folder, "add", ".");
  git(folder, "commit", "-q", "-m", "first");
  return folder;
}

describe("the checkout.check fixtures", () => {
  const folder = join(CORE_DIR, "protocol", "fixtures", "checkout.check");
  const files = readdirSync(folder).filter((file) => file.endsWith(".json"));

  test("the folder holds a refusal of each kind and a failure", () => {
    expect(files.sort()).toEqual([
      "failed.result.json",
      "no-board.result.json",
      "not-a-checkout.result.json",
      "not-a-folder.result.json",
      "not-top-level.result.json",
      "other-board.result.json",
    ]);
  });

  test.each(files)("%s decodes, and encodes again to the same JSON", (file) => {
    const value = JSON.parse(readFileSync(join(folder, file), "utf8"));
    expect(problems(resultSchema, value)).toEqual([]);
    expect(rebuild(resultSchema, value)).toEqual(value);
  });
});

describe("a folder is a board's checkout only at its top, naming that board", () => {
  test("a checkout's top folder whose board file names the board: ok, with git's name for it", async () => {
    expect(await checkCheckout(programs, "pow/cc-app", checkouts.main)).toEqual({
      board: "pow/cc-app",
      path: checkouts.main,
      status: "ok",
      checkout: checkouts.main,
    });
  });

  test("a worktree of it on a task branch is a checkout of the board too", async () => {
    expect(await checkCheckout(programs, "pow/cc-app", checkouts.task)).toMatchObject({ status: "ok", checkout: checkouts.task });
  });

  test("through a link, ok, with the checkout's own folder: git resolves the link", async () => {
    const link = join(root, "linked-checkout");
    symlinkSync(checkouts.main, link);
    expect(await checkCheckout(programs, "pow/cc-app", link)).toEqual({ board: "pow/cc-app", path: link, status: "ok", checkout: checkouts.main });
  });

  test("a folder inside a checkout: refused, naming the checkout's top folder", async () => {
    const inside = join(checkouts.main, "app", "Sources");
    mkdirSync(inside, { recursive: true });
    expect(await checkCheckout(programs, "pow/cc-app", inside)).toEqual({
      board: "pow/cc-app",
      path: inside,
      status: "refused",
      reason: "not_top_level",
      top: checkouts.main,
    });
  });

  test("a checkout whose board file names another board: refused, naming it", async () => {
    const other = repository("commitcycle", '{"tenant": "pow", "repo": "commitcycle"}\n');
    expect(await checkCheckout(programs, "pow/cc-app", other)).toEqual({
      board: "pow/cc-app",
      path: other,
      status: "refused",
      reason: "other_board",
      names: "pow/commitcycle",
    });
    expect(await checkCheckout(programs, "pow/commitcycle", other)).toMatchObject({ status: "ok", checkout: other });
  });

  test("a checkout with no board file, or one the core does not read: refused as naming no board", async () => {
    expect(await checkCheckout(programs, "pow/cc-app", checkouts.noBoard)).toEqual({
      board: "pow/cc-app",
      path: checkouts.noBoard,
      status: "refused",
      reason: "no_board",
    });
    const broken = repository("broken", "{not json");
    expect(await checkCheckout(programs, "pow/cc-app", broken)).toMatchObject({ status: "refused", reason: "no_board" });
    // A board file that is a link to one naming the board is not read.
    const linked = join(root, "linked-board");
    mkdirSync(join(linked, ".zones"), { recursive: true });
    git(linked, "init", "-q", "-b", "main");
    symlinkSync(join(checkouts.main, ".zones", "board.json"), join(linked, ".zones", "board.json"));
    expect(await checkCheckout(programs, "pow/cc-app", linked)).toMatchObject({ status: "refused", reason: "no_board" });
  });

  test("a folder in no checkout, and the inside of a .git: refused as no checkout", async () => {
    expect(await checkCheckout(programs, "pow/cc-app", checkouts.notRepo)).toEqual({
      board: "pow/cc-app",
      path: checkouts.notRepo,
      status: "refused",
      reason: "not_a_checkout",
    });
    expect(await checkCheckout(programs, "pow/cc-app", join(checkouts.main, ".git"))).toMatchObject({ status: "refused", reason: "not_a_checkout" });
  });

  test("nothing there, or a file: refused as no folder, and git is not run", async () => {
    const file = join(root, "notes.txt");
    writeFileSync(file, "x\n");
    for (const path of [join(root, "gone"), file]) {
      expect(await checkCheckout(programs, "pow/cc-app", path)).toEqual({ board: "pow/cc-app", path, status: "refused", reason: "not_a_folder" });
    }
  });

  test("when git cannot be run, it fails, saying so", async () => {
    const stopped = new Programs();
    stopped.stop();
    expect(await checkCheckout(stopped, "pow/cc-app", checkouts.main)).toEqual({
      board: "pow/cc-app",
      path: checkouts.main,
      status: "failed",
      message: "/usr/bin/git could not read the folder: not run",
    });
  });
});

describe("checkout.check through the core's dispatch", () => {
  const fetched: string[] = [];
  const runtime: Runtime = {
    fetch: (url) => {
      fetched.push(String(url));
      return Promise.reject(new Error("no network here"));
    },
    now: () => Date.now(),
    monotonic: () => performance.now(),
    sleep: (ms) => Bun.sleep(ms),
    log: () => {},
  };
  const client = new BoardClient(runtime);
  const home = join(root, "home");
  mkdirSync(home);
  const tmp = mkdtempSync("/tmp/ccc-");
  const sessions = new LocalSessions(runtime, { env: { HOME: home, TMPDIR: tmp } });
  const core = new Core(runtime, client, new Registry(client, runtime), undefined, undefined, undefined, undefined, undefined, undefined, undefined, sessions);
  afterAll(() => {
    core.abortAll();
    sessions.stop();
    rmSync(tmp, { recursive: true, force: true });
  });

  test("answers in the protocol's form, for a board the core holds no key for", async () => {
    const answer = await core.handle(JSON.stringify({ id: 1, method: "checkout.check", params: { board: "pow/cc-app", path: checkouts.main } }));
    expect(answer).toEqual({ id: 1, result: { board: "pow/cc-app", path: checkouts.main, status: "ok", checkout: checkouts.main } });
    expect(problems(resultSchema, answer)).toEqual([]);
    const inside = join(checkouts.task, "deep");
    mkdirSync(inside, { recursive: true });
    const refused = await core.handle(JSON.stringify({ id: 2, method: "checkout.check", params: { board: "pow/cc-app", path: inside } }));
    expect(refused).toEqual({ id: 2, result: { board: "pow/cc-app", path: inside, status: "refused", reason: "not_top_level", top: checkouts.task } });
    expect(problems(resultSchema, refused)).toEqual([]);
  });

  test("refuses a path that is not absolute or holds a line break, and a board that is not a board's id", async () => {
    for (const params of [
      { board: "pow/cc-app", path: "code/cc-app" },
      { board: "pow/cc-app", path: `${checkouts.main}\n/etc` },
      { board: "pow/cc-app", path: "" },
      { board: "cc-app", path: checkouts.main },
      { board: "pow/cc-app", path: checkouts.main, extra: 1 },
    ]) {
      expect(await core.handle(JSON.stringify({ id: 3, method: "checkout.check", params }))).toMatchObject({ id: 3, error: { code: "invalid_params" } });
    }
  });

  test("starts none of the sessions' sources, and asks the board nothing", () => {
    expect(sessions.socket).toBeUndefined();
    expect(sessions.herdrProcess).toBeUndefined();
    expect(readdirSync(tmp)).toEqual([]);
    expect(fetched).toEqual([]);
  });
});
