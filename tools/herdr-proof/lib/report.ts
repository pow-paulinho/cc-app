// The proof's record (CC-8): results.json holds everything a run measured, and report.md
// says it in a page the owner sends back. A case not run yet is said to be waiting; a
// number is only ever one the run measured.
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { CASE_TITLES, CASES, type CaseName, type CaseResult, type RendererResult, THRESHOLD_MS } from "./cases";
import type { Installed } from "./install";
import { RENDERERS } from "./replays";

export type Run = {
  dir: string;
  started: string;
  commit: string;
  system: string;
  arch: string;
  harness: string[];
  stand_in: boolean;
  session: string;
  samples: number;
  threshold_ms: number;
  hc: Installed | null;
  baseline: Record<string, number | null>;
  protocol?: Record<string, unknown>;
  reach?: Record<string, unknown>;
  cases: Partial<Record<CaseName, CaseResult>>;
  notes: string[];
};

const yesNo = (v: boolean | null | undefined) => (v === true ? "yes" : v === false ? "**no**" : "not recorded");
const fmt = (v: number | null | undefined) => (v === null || v === undefined ? "none" : `${v.toFixed(1)} ms`);

function row(name: CaseName, renderer: string, r: RendererResult | undefined, status: string): string {
  if (!r || status === "pending") return `| ${CASE_TITLES[name]} | ${renderer} | waiting | waiting | waiting | waiting | waiting | waiting | waiting |`;
  const t = r.timing;
  return [
    "",
    CASE_TITLES[name],
    renderer,
    yesNo(r.survived.session),
    yesNo(r.survived.core),
    fmt(t?.median_ms),
    fmt(t?.max_ms),
    t ? yesNo(t.under_threshold) : "not recorded",
    r.match ? yesNo(r.match.matches) : "not recorded",
    r.match_read ? yesNo(r.match_read.matches) : "not recorded",
    "",
  ].join(" | ").trim();
}

export function summaryLine(run: Run): string {
  const recorded = CASES.filter((c) => run.cases[c]?.status === "done");
  const waiting = CASES.filter((c) => run.cases[c]?.status !== "done");
  const timings = recorded.flatMap((c) => RENDERERS.map((r) => run.cases[c]?.renderers[r]?.timing?.under_threshold ?? null));
  const under = timings.length === 0 ? "none recorded" : timings.every((t) => t === true) ? "yes" : timings.some((t) => t === false) ? "no" : "not all recorded";
  const failed = CASES.filter((c) => run.cases[c]?.status === "failed");
  return [
    `herdr-proof ${run.dir.split("/").pop()}:`,
    `recorded ${recorded.join(", ") || "none"};`,
    `waiting for ${waiting.join(", ") || "nothing"};`,
    failed.length ? `failed to run ${failed.join(", ")};` : "",
    `every reattach under ${THRESHOLD_MS} ms: ${under}`,
    run.stand_in ? "(the stand-in harness: not a result)" : "",
  ]
    .filter(Boolean)
    .join(" ");
}

export function writeReport(run: Run): string {
  writeFileSync(join(run.dir, "results.json"), `${JSON.stringify(run, null, 2)}\n`);
  const lines: string[] = [];
  lines.push(`# herdr-core proof: ${run.commit}, ${run.started}`, "");
  if (run.stand_in) {
    lines.push("**This run used the stand-in harness, not the terminal proof's: it tests the scripts and is not a result.**", "");
  }
  lines.push(
    `- Machine: ${run.system}, ${run.arch}`,
    `- Harness: \`${run.harness.join(" ")}\``,
    `- hc: ${run.hc ? `${run.hc.version} (${run.hc.target}), checked: ${run.hc.checks.map((c) => `${c.check} ${c.ok ? "ok" : "FAILED"}`).join("; ")}` : "not installed"}`,
    `- Scratch core: HC_SESSION=${run.session}, in the run's own directories; every attach is an observer`,
    `- Threshold, written before the run: every reattach draws its screen in under ${run.threshold_ms} ms; ${run.samples} reattaches a case and renderer`,
    `- The harness alone, drawing the same screen from a local program (median): fullscreen ${fmt(run.baseline.fullscreen)}, classic ${fmt(run.baseline.classic)}`,
    "",
    "## Cases",
    "",
    "| Case | Renderer | Session's process survived | Core survived | Reattach, median | Reattach, slowest | Under the threshold | Screen matches the one before | Screen matches hc read |",
    "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
  );
  for (const name of CASES) {
    const c = run.cases[name];
    for (const renderer of RENDERERS) lines.push(row(name, renderer, c?.renderers[renderer], c?.status ?? "pending"));
  }
  lines.push("");

  for (const name of CASES) {
    const c = run.cases[name];
    if (!c) continue;
    lines.push(`### ${CASE_TITLES[name]}`, "");
    if (c.status === "pending") lines.push("Prepared; waits for the resume after it is done by hand.", "");
    if (c.error) lines.push(`Failed to run: ${c.error}`, "");
    for (const renderer of RENDERERS) {
      const r = c.renderers[renderer];
      if (!r) continue;
      lines.push(`- ${renderer}: ${r.survived.detail}.`);
      if (r.timing) {
        lines.push(`  Reattach times: ${r.timing.samples_ms.map((v) => `${v} ms`).join(", ") || "none"}.`);
        if (r.timing.da1_suspect) lines.push("  A time near 500 ms: hc attach waits that long when the terminal does not answer its DA1 query (ESC [ c).");
      }
      const clocks = new Set(r.samples.map((s) => s.clock ?? "none"));
      if (r.samples.length) lines.push(`  The harness's ready time matched the clock: ${[...clocks].join(", ")}.`);
      for (const s of r.samples) if (s.error) lines.push(`  An attach failed: ${s.error}`);
      if (r.samples.some((s) => s.blank)) lines.push("  **A reattach drew a blank screen.**");
      if (r.match && !r.match.matches) lines.push(`  Differences from the screen before: ${r.match.differences.slice(0, 6).join("; ")}`);
      if (r.match_read && !r.match_read.matches) lines.push(`  Differences from hc read: ${r.match_read.differences.slice(0, 6).join("; ")}`);
      if (r.match_read?.matches && r.match_read.differences.length) lines.push(`  Matches hc read but for ${r.match_read.differences[0]}.`);
      if (r.after_state) lines.push(`  After: ${JSON.stringify(r.after_state)}`);
      if (r.error) lines.push(`  ${r.error}`);
    }
    for (const note of c.notes) lines.push(`- ${note}`);
    lines.push("");
  }

  const window = run.cases.window;
  if (window?.status === "done") {
    lines.push("## What a reattach does not replay", "");
    lines.push(
      "In the window case each session played a second part while nothing was attached: missed-01 to missed-45 written into its transcript, a spinner, a bell, a notification (OSC 9) and a new title. The reattach after it:",
      "",
    );
    for (const renderer of RENDERERS) {
      const m = window.renderers[renderer]?.missed;
      if (!m) continue;
      const count = (place: string) => Object.values(m.found).filter((p) => p === place).length;
      lines.push(
        `- ${renderer}: ${count("screen")} markers on the repainted screen, ${count("history")} only in the history hc read --lines gives, ${count("lost")} nowhere. ${m.agrees ? "As expected from how the renderer draws." : "**Not what was expected** from how the renderer draws."} The repaint ${m.repaint_matches_read.matches ? "matches" : "does not match"} hc read. Title kept: ${JSON.stringify(m.title)}; status: ${JSON.stringify(m.status)}.`,
      );
    }
    lines.push("", "The bell and the notification leave nothing a reattach can show.", "");
  }

  if (run.reach) {
    const r = run.reach;
    lines.push(
      "## Reach from other processes",
      "",
      `- A program inside a session listed the core's sessions: ${yesNo(r.inside_listed as boolean)}.`,
      `- Another process of the same user, knowing only the socket's path, listed them: ${yesNo(r.outside_listed as boolean)}.`,
      `- hello answered with no password or check: ${yesNo(r.hello_answered as boolean)}; it offers ${(r.input_methods_offered as string[]).join(", ") || "none of the input methods"}.`,
      `- Modes: socket ${r.socket_mode}, its directory ${r.socket_dir_mode}, the state directory ${r.state_dir_mode}.`,
      "- Nothing was sent to any session: the probe lists and says hello only.",
      "",
      "What the program inside saw:",
      "",
      "```",
      String(r.inside).trim(),
      "```",
      "",
    );
  }

  if (run.protocol) {
    const p = run.protocol;
    lines.push(
      "## Protocol",
      "",
      `- hello: version ${p.version}, generation ${p.generation}; generation 2 ${p.wrong_generation}.`,
      `- hc schema against the guard's table: ${p.schema_check}.`,
      `- hc schema --json sha256: ${p.schema_sha256}.`,
      "",
    );
  }

  if (run.notes.length) lines.push("## Notes", "", ...run.notes.map((n) => `- ${n}`), "");
  const waiting = CASES.filter((c) => run.cases[c]?.status !== "done");
  if (waiting.length) lines.push("## Waiting", "", `Not recorded yet: ${waiting.map((c) => CASE_TITLES[c]).join(", ")}.`, "");
  lines.push("```", summaryLine(run), "```", "");
  const text = lines.join("\n");
  writeFileSync(join(run.dir, "report.md"), text);
  return text;
}
