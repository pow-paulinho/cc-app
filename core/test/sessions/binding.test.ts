// Branch, board and task from a session's folder (CC-52): a task branch binds its task on the
// board its checkout names, main is a Lead's (no task), and a folder of no board names none.
import { afterAll, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { BOARD_FILE_MAX, bindingOf, boardOf, taskIdFromBranch } from "../../src/sessions/binding.ts";
import { Programs } from "../../src/sessions/programs.ts";
import { git, makeCheckouts } from "./git-fixtures.ts";

const root = mkdtempSync(join(tmpdir(), "cc-binding-"));
const checkouts = makeCheckouts(root);
const programs = new Programs();

afterAll(() => {
  programs.stop();
  rmSync(root, { recursive: true, force: true });
});

describe("a session's folder names its branch, board and task", () => {
  test("a task branch: the task it binds, on the board its checkout names", async () => {
    expect(await bindingOf(programs, checkouts.task)).toEqual({
      checkout: checkouts.task,
      branch: "task/CC-52-the-app-keeps-its-own-herdr-core",
      board: "pow/cc-app",
      task: "CC-52",
    });
  });

  test("a folder inside the checkout reads as the checkout", async () => {
    const inside = join(checkouts.task, "deep", "er");
    mkdirSync(inside, { recursive: true });
    expect(await bindingOf(programs, inside)).toMatchObject({ checkout: checkouts.task, board: "pow/cc-app", task: "CC-52" });
  });

  test("main: the board, and no task, which makes a session there a Lead", async () => {
    expect(await bindingOf(programs, checkouts.main)).toEqual({ checkout: checkouts.main, branch: "main", board: "pow/cc-app" });
  });

  test("a repository that names no board: its branch, and neither board nor task", async () => {
    expect(await bindingOf(programs, checkouts.noBoard)).toEqual({ checkout: checkouts.noBoard, branch: "task/CC-7-no-board-here" });
  });

  test("a folder outside any repository, and one that is not there: nothing", async () => {
    expect(await bindingOf(programs, checkouts.notRepo)).toEqual({});
    expect(await bindingOf(programs, join(root, "gone"))).toEqual({});
  });

  test("a detached checkout: no branch, so no task", async () => {
    const detached = join(root, "detached");
    git(checkouts.main, "worktree", "add", "-q", "--detach", detached);
    expect(await bindingOf(programs, detached)).toEqual({ checkout: detached, board: "pow/cc-app" });
  });
});

describe("the board's file is the one file the core reads, and only as it should be", () => {
  const folder = (name: string, write: (zones: string) => void) => {
    const checkout = join(root, name);
    mkdirSync(join(checkout, ".zones"), { recursive: true });
    write(join(checkout, ".zones"));
    return checkout;
  };

  test("a link, a folder, a large file, a broken one or one with a board that is not a board's id names no board", () => {
    const secret = join(root, "secret.json");
    writeFileSync(secret, '{"tenant":"pow","repo":"cc-app"}');
    expect(boardOf(folder("linked", (zones) => symlinkSync(secret, join(zones, "board.json"))))).toBeUndefined();
    const linkedZones = join(root, "linked-zones");
    mkdirSync(linkedZones);
    symlinkSync(join(root, "linked", ".zones"), join(linkedZones, ".zones"));
    expect(boardOf(linkedZones)).toBeUndefined();
    expect(boardOf(folder("a-folder", (zones) => mkdirSync(join(zones, "board.json"))))).toBeUndefined();
    expect(
      boardOf(folder("large", (zones) => writeFileSync(join(zones, "board.json"), `{"tenant":"pow","repo":"cc-app","pad":"${"x".repeat(BOARD_FILE_MAX)}"}`))),
    ).toBeUndefined();
    expect(boardOf(folder("broken", (zones) => writeFileSync(join(zones, "board.json"), "{not json")))).toBeUndefined();
    expect(boardOf(folder("upper", (zones) => writeFileSync(join(zones, "board.json"), '{"tenant":"POW","repo":"cc-app"}')))).toBeUndefined();
    expect(boardOf(folder("slash", (zones) => writeFileSync(join(zones, "board.json"), '{"tenant":"pow/x","repo":"cc-app"}')))).toBeUndefined();
    expect(boardOf(folder("good", (zones) => writeFileSync(join(zones, "board.json"), '{"tenant":"pow","repo":"cc-app"}')))).toBe("pow/cc-app");
  });
});

describe("the board's own branch parser", () => {
  test("binds task/, spike/, fix/ and feat/ branches, and nothing that only starts like one", () => {
    expect(taskIdFromBranch("task/CC-52-the-app")).toBe("CC-52");
    expect(taskIdFromBranch("spike/CC-8")).toBe("CC-8");
    expect(taskIdFromBranch("fix/CC-12/again")).toBe("CC-12");
    expect(taskIdFromBranch("feat/WT-3-x")).toBe("WT-3");
    expect(taskIdFromBranch("task/CC-9x")).toBeNull();
    expect(taskIdFromBranch("main")).toBeNull();
    expect(taskIdFromBranch("tasks/CC-1")).toBeNull();
    expect(taskIdFromBranch("task/cc-1")).toBeNull();
    expect(taskIdFromBranch(undefined)).toBeNull();
  });
});
