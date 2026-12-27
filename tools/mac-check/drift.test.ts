// CI's App on macOS job and tools/mac-check.sh are one list of steps (CC-22): each step of the
// job that runs a command runs one step of the script, `tools/mac-check.sh --step <name>`, under
// the script's title for it as its name, with the script's timeout, in the script's order. The
// job's only other steps are its plumbing: the checkout, the Core job's cores, bun for
// herdr-core's fetch (CC-52) and the uploads.
// This fails when a step is in one and not the other.
//
//   bun test ./tools/mac-check/drift.test.ts
import { describe, expect, test } from "bun:test";
import { join } from "node:path";

const root = join(import.meta.dir, "..", "..");

type Step = {
  name?: string;
  run?: string;
  uses?: string;
  if?: string;
  env?: Record<string, string>;
  "timeout-minutes"?: number;
};
type ScriptStep = { id: string; minutes: string; title: string };
type JobStep = { id: string; name?: string; minutes?: number; if?: string };

const workflow = Bun.YAML.parse(await Bun.file(join(root, ".github/workflows/ci.yml")).text()) as {
  jobs: Record<string, { env?: Record<string, string>; steps: Step[] }>;
};
const job = workflow.jobs["app-macos"];

const listing = Bun.spawnSync(["bash", join(root, "tools/mac-check.sh"), "--list"]);
const scriptSteps: ScriptStep[] = listing.stdout
  .toString()
  .trim()
  .split("\n")
  .map((line) => {
    const [id, minutes, title] = line.split("\t");
    return { id, minutes, title };
  });

// The job's own plumbing, which the script has no part in.
const plumbingRuns = ["mkdir -p core/dist && tar -xf cores.tar -C core/dist"];
const plumbingUses = /^(actions\/(checkout|download-artifact|upload-artifact)|oven-sh\/setup-bun)@/;
const runsStep = /^tools\/mac-check\.sh --step ([a-z0-9-]+)$/;

/** The job's steps that run the script, and every other step that is not its plumbing. */
function read(steps: Step[]): { runs: JobStep[]; strays: string[] } {
  const runs: JobStep[] = [];
  const strays: string[] = [];
  for (const step of steps) {
    if (step.uses !== undefined) {
      if (!plumbingUses.test(step.uses)) strays.push(`uses: ${step.uses}`);
      continue;
    }
    const run = (step.run ?? "").trim();
    const match = runsStep.exec(run);
    if (match) runs.push({ id: match[1], name: step.name, minutes: step["timeout-minutes"], if: step.if });
    else if (!plumbingRuns.includes(run)) strays.push(step.name ?? `run: ${run}`);
  }
  return { runs, strays };
}

/** Every way the job's steps and the script's differ, in words; none when they are one list. */
function drift(steps: Step[], script: ScriptStep[]): string[] {
  const { runs, strays } = read(steps);
  const differences = strays.map((name) => `the job runs a step that is not the script's: ${name}`);
  const inJob = runs.map((run) => run.id);
  const inScript = script.map((step) => step.id);
  for (const id of inJob) if (!inScript.includes(id)) differences.push(`${id} is in the job and not in the script`);
  for (const id of inScript) if (!inJob.includes(id)) differences.push(`${id} is in the script and not in the job`);
  if (differences.length === 0 && inJob.join(" ") !== inScript.join(" ")) {
    differences.push(`the job runs the steps in another order: ${inJob.join(" ")}`);
  }
  for (const run of runs) {
    const step = script.find((candidate) => candidate.id === run.id);
    if (!step) continue;
    if (run.name !== step.title) differences.push(`${run.id} is named "${run.name}" in the job, "${step.title}" in the script`);
    const minutes = step.minutes === "-" ? undefined : Number(step.minutes);
    if (run.minutes !== minutes) differences.push(`${run.id} times out after ${run.minutes} minutes in the job, ${minutes} in the script`);
  }
  return differences;
}

describe("CI's App on macOS job and tools/mac-check.sh", () => {
  test("the script lists its steps", () => {
    expect(listing.exitCode).toBe(0);
    expect(scriptSteps.length).toBe(25);
    for (const step of scriptSteps) {
      expect(step.id).toMatch(/^[a-z0-9-]+$/);
      expect(step.title.length).toBeGreaterThan(0);
    }
  });

  test("are one list: every step in both, in one order, under one name, with one timeout", () => {
    expect(drift(job.steps, scriptSteps)).toEqual([]);
  });

  test("the comparison fails when a step is in one and not the other", () => {
    const withoutSmoke = job.steps.filter((step) => step.run !== "tools/mac-check.sh --step smoke");
    expect(drift(withoutSmoke, scriptSteps)).toEqual(["smoke is in the script and not in the job"]);

    const withAnother = [...job.steps, { name: "Notarize the app", run: "xcrun notarytool submit CC-for-Mac.zip" }];
    expect(drift(withAnother, scriptSteps)).toEqual(["the job runs a step that is not the script's: Notarize the app"]);

    const withoutZip = scriptSteps.filter((step) => step.id !== "zip");
    expect(drift(job.steps, withoutZip)).toEqual(["zip is in the job and not in the script"]);

    const renamed = job.steps.map((step) => (step.run === "tools/mac-check.sh --step zip" ? { ...step, name: "Zip it" } : step));
    expect(drift(renamed, scriptSteps)).toEqual(['zip is named "Zip it" in the job, "Zip the app" in the script']);

    const swapped = [...job.steps];
    const make = swapped.findIndex((step) => step.run === "tools/mac-check.sh --step make-app");
    [swapped[make], swapped[make + 1]] = [swapped[make + 1], swapped[make]];
    expect(drift(swapped, scriptSteps)[0]).toStartWith("the job runs the steps in another order");
  });

  test("CI runs the steps that drive the desktop, on a runner of the job's own", () => {
    expect(job.env?.CC_MAC_CHECK_DEDICATED_USER).toBe("1");
  });

  test("CI takes the cores the Core job built, and the Core job builds both for darwin-arm64", () => {
    expect(job.env?.CC_MAC_CHECK_PREBUILT_CORES).toBe("1");
    const core = workflow.jobs.core.steps.map((step) => step.run ?? "").join("\n");
    expect(core).toContain("bun run build:darwin-arm64");
    expect(core).toContain("bun run build:stub:darwin-arm64");
    expect(core).toContain("cc-core-darwin-arm64");
    expect(core).toContain("cc-hook-darwin-arm64");
    expect(core).toContain("stub-board-darwin-arm64");
  });

  test("both Swift test steps hand the tests the stub board, the job's as the script does", () => {
    const linux = workflow.jobs["link-linux"].steps.find((step) => (step.run ?? "").includes("swift test"));
    expect(linux?.run).toContain('CC_STUB_BOARD_BIN="$GITHUB_WORKSPACE/core/dist/stub-board-linux-x64"');

    const mac = job.steps.find((step) => step.run === "tools/mac-check.sh --step swift-tests");
    expect(mac?.env).toEqual({
      CC_CORE_BIN: "${{ github.workspace }}/core/dist/cc-core-darwin-arm64",
      CC_STUB_BOARD_BIN: "${{ github.workspace }}/core/dist/stub-board-darwin-arm64",
    });
    const script = Bun.spawnSync(["bash", join(root, "tools/mac-check.sh"), "--dry-run", "--step", "swift-tests"]);
    expect(script.exitCode).toBe(0);
    const text = script.stdout.toString();
    expect(text).toContain('CC_CORE_BIN="$CORE" CC_STUB_BOARD_BIN="$STUB"');
    expect(text).toMatch(/^ {2}CORE=.*\/core\/dist\/cc-core-darwin-arm64$/m);
    expect(text).toMatch(/^ {2}STUB=.*\/core\/dist\/stub-board-darwin-arm64$/m);
  });

  test("each step runs as it ran before the script: after the first test step even when one before it failed, and the zip only when every step passed", () => {
    const { runs } = read(job.steps);
    const first = runs.findIndex((run) => run.id === "swift-tests");
    runs.forEach((run, index) => {
      if (index <= first || run.id === "zip") expect({ id: run.id, if: run.if }).toEqual({ id: run.id, if: undefined });
      else expect({ id: run.id, if: run.if }).toEqual({ id: run.id, if: "${{ !cancelled() }}" });
    });
  });
});
