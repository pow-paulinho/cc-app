// The proof's analyser (CC-9). Three jobs, none of which keeps a value from a session:
//
//   bun analyze.ts debug --log <debug log> --run <run id> --hook <hook executable>
//       Reads one run's Claude Code debug log and writes, a JSON line each to stdout, the
//       "Hooks:" lines the reference documents under "Debug hooks": the event and what it
//       matched, how the run ended and how long it took, and whether the hook was the
//       proof's. For the person's own hooks it keeps only names: the plugin a hook came
//       from, and the file name of the program its command starts (no arguments, no path).
//   bun analyze.ts own-hooks
//       Lists, read-only, the hooks the person's own settings files configure, by event,
//       with the same names only, and the names of the plugins they enable.
//   bun analyze.ts report --results <results folder>
//       Writes report.md in the results folder from what run.sh, the listener and the
//       two jobs above recorded there, with each threshold of the proof met or not.

import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join } from "node:path";
import { LABELS, percentile } from "./shared.ts";

// ---------------------------------------------------------------------------------------
// Names only.

const INTERPRETERS = new Set(["sh", "bash", "zsh", "node", "bun", "deno", "python", "python3", "ruby", "perl", "npx", "bunx", "uv", "uvx", "env"]);
const PROGRAM_FILE = /\.(sh|bash|zsh|js|mjs|cjs|ts|py|rb|pl|swift|ps1)$/;

// Words as a shell splits them, quotes kept together with what they touch and then dropped:
// "${CLAUDE_PROJECT_DIR}"/hooks/x.sh is one word.
function tokens(command: string): string[] {
  return command.match(/(?:"[^"]*"|'[^']*'|[^\s"'])+/g)?.map((token) => token.replace(/["']/g, "")) ?? [];
}

// A word's file name, when it is safe to keep: a bare word with no path, such as jq or
// node, or the last part of a path when it is a script's file name. Anything else at a
// path is not named at all, since a path split at a space could end in a piece of a folder
// name, and a folder name can be a person's.
function fileName(token: string, bare: boolean): string | null {
  const name = bare && !token.includes("/") ? token : basename(token);
  if (!/^[A-Za-z0-9._+-]{1,64}$/.test(name)) return null;
  return token.includes("/") && !PROGRAM_FILE.test(name) ? null : name;
}

// The file name of the program a command starts, and of the script after an interpreter:
// "bash ~/.claude/hooks/notify.sh --loud" is "bash notify.sh". Never an argument's value.
export function commandName(command: string): string {
  const [first, ...rest] = tokens(command);
  if (first === undefined) return "(empty)";
  const program = fileName(first, true);
  if (program === null) return first.includes("/") ? "(a program at a path)" : "(unnamed)";
  if (!INTERPRETERS.has(program)) return program;
  const script = rest.find((token) => !token.startsWith("-") && PROGRAM_FILE.test(token));
  const scriptName = script === undefined ? null : fileName(script, false);
  return scriptName === null ? program : `${program} ${scriptName}`;
}

function safe(value: string | undefined, pattern = /^[A-Za-z0-9_:@./|-]{1,80}$/): string | null {
  return value !== undefined && pattern.test(value) ? value : null;
}

// ---------------------------------------------------------------------------------------
// The debug log.

// `Hooks: PostToolUse:Write [.claude/hooks/log-write.sh] finished with status 0 (31ms)`, as the
// reference gives it, after the log's own timestamp and level. The plugin a hook came from, if
// any, sits between the command and how the run ended.
const HOOK_LINE =
  /^(\S+)\s+\[[A-Z]+\]\s+.*?Hooks: ([A-Za-z]+)(?::(\S*))? \[(.*)\]\s*(.*?)\s*(finished with status (-?\d+)|completed with status (-?\d+)|timed out after (\d+)ms|cancelled|moved to the background|failed to start)(?:\s*\((\d+(?:\.\d+)?)ms\))?\s*$/;

export interface DebugHook {
  kind: "debug-hook";
  run: string;
  t: number | null;
  event: string;
  matched: string | null;
  ours: boolean;
  name: string | null;
  plugin: string | null;
  outcome: string;
  status: number | null;
  ms: number | null;
  window_ms: number | null;
}

function outcomeOf(text: string): string {
  if (text.startsWith("finished")) return "finished";
  if (text.startsWith("completed")) return "completed";
  if (text.startsWith("timed out")) return "timed out";
  return text;
}

function pluginOf(text: string): string | null {
  const cleaned = text.replace(/[()[\]]/g, " ").replace(/\b(from|plugin)\b/g, " ").trim();
  return cleaned === "" ? null : safe(cleaned.split(/\s+/)[0]);
}

export function parseDebugLog(text: string, run: string, hook: string): { hooks: DebugHook[]; lines: number } {
  const lines = text.split("\n");
  const stamps = lines.map((line) => {
    const t = Date.parse(line.split(/\s/, 1)[0] ?? "");
    return Number.isNaN(t) ? null : t;
  });
  const hooks: DebugHook[] = [];
  lines.forEach((line, index) => {
    const match = HOOK_LINE.exec(line);
    if (match === null) return;
    const [, , event = "", matched, command = "", origin = "", outcome = "", finished, completed, timedOut, ms] = match;
    const ours = hook !== "" && command.includes(hook);
    const t = stamps[index] ?? null;
    // When the proof's own hook says nothing of its time, the nearest earlier line within
    // five seconds that names the event bounds it from above. Only times are read from it.
    let window: number | null = null;
    if (ours && ms === undefined && t !== null) {
      for (let back = index - 1; back >= 0; back--) {
        const then = stamps[back];
        if (then === null || then === undefined) continue;
        if (t - then > 5000) break;
        const earlier = lines[back] ?? "";
        if (earlier.includes(event) && !earlier.includes("Hooks: ")) {
          window = t - then;
          break;
        }
      }
    }
    hooks.push({
      kind: "debug-hook",
      run,
      t,
      event,
      matched: safe(matched),
      ours,
      name: ours ? null : commandName(command),
      plugin: ours ? null : pluginOf(origin),
      outcome: outcomeOf(outcome),
      status: finished !== undefined ? Number(finished) : completed !== undefined ? Number(completed) : null,
      ms: ms !== undefined ? Number(ms) : timedOut !== undefined ? Number(timedOut) : null,
      window_ms: window,
    });
  });
  return { hooks, lines: lines.length };
}

// ---------------------------------------------------------------------------------------
// The person's own hooks, from their settings files, read-only.

interface OwnHandler {
  type: string;
  name: string;
}

function handlerName(handler: Record<string, unknown>): OwnHandler {
  const type = typeof handler.type === "string" ? handler.type : "unknown";
  if (type === "command" && typeof handler.command === "string") return { type, name: commandName(handler.command) };
  if (type === "mcp_tool") {
    const server = safe(typeof handler.server === "string" ? handler.server : undefined);
    const tool = safe(typeof handler.tool === "string" ? handler.tool : undefined);
    return { type, name: server !== null && tool !== null ? `${server}/${tool}` : "(unnamed)" };
  }
  return { type, name: type };
}

export function ownHooks(sources: { source: string; path: string }[]): unknown {
  return {
    kind: "own-hooks",
    sources: sources.map(({ source, path }) => {
      if (!existsSync(path)) return { source, present: false };
      let settings: Record<string, unknown>;
      try {
        settings = JSON.parse(readFileSync(path, "utf8")) as Record<string, unknown>;
      } catch {
        return { source, present: true, readable: false };
      }
      const events: Record<string, { matcher: string; handlers: OwnHandler[] }[]> = {};
      const hooks = (settings.hooks ?? {}) as Record<string, unknown>;
      for (const [event, groups] of Object.entries(hooks)) {
        if (!/^[A-Za-z]{1,40}$/.test(event) || !Array.isArray(groups)) continue;
        events[event] = groups.map((group: Record<string, unknown>) => ({
          matcher:
            typeof group.matcher !== "string" || group.matcher === "" || group.matcher === "*"
              ? "(all)"
              : (safe(group.matcher, /^[A-Za-z0-9_|, -]{1,64}$/) ?? "(pattern)"),
          handlers: Array.isArray(group.hooks) ? group.hooks.map(handlerName) : [],
        }));
      }
      const enabled = (settings.enabledPlugins ?? {}) as Record<string, unknown>;
      return {
        source,
        present: true,
        readable: true,
        disable_all_hooks: settings.disableAllHooks === true,
        // In managed settings it blocks user, project, local and plugin hooks; whether it
        // blocks a --settings file too, the reference does not say, and the run shows.
        allow_managed_hooks_only: settings.allowManagedHooksOnly === true,
        events,
        plugins_enabled: Object.entries(enabled)
          .filter(([, on]) => on === true)
          .map(([name]) => safe(name) ?? "(unnamed)"),
      };
    }),
  };
}

function ownSources(): { source: string; path: string }[] {
  const config = process.env.CLAUDE_CONFIG_DIR ?? join(homedir(), ".claude");
  return [
    { source: "user settings", path: join(config, "settings.json") },
    { source: "managed settings", path: "/Library/Application Support/ClaudeCode/managed-settings.json" },
  ];
}

// ---------------------------------------------------------------------------------------
// The report.

interface Run {
  run: string;
  scenario: string;
  driver: string;
  listener: string;
  exit: number | null;
  seconds: number | null;
  ended_by: string;
  claude_version: string;
}

interface Field {
  name: string;
  type: string;
  size: number;
}

interface HookEvent {
  run: string | null;
  label: string | null;
  session: string | null;
  fields: Field[];
  t_recv: number;
  ms: { start_to_listener: number | null; start_to_code: number | null };
  event_matches_label: boolean | null;
  matcher_matches_label: boolean | null;
  cwd_in_scratch: boolean | null;
  branch: { derived: boolean; matches_scratch: boolean; git_ms: number } | null;
  transcript_exists: boolean | null;
}

interface Mark {
  what: string;
  run: string | null;
  t_mark: number | null;
  reaction_ms: number | null;
}

interface SelfTry {
  case: string;
  exit: number | null;
  stdout_bytes: number;
  stderr_bytes: number;
  wall_ms: number;
}

function jsonLines<T>(path: string): T[] {
  if (!existsSync(path)) return [];
  return readFileSync(path, "utf8")
    .split("\n")
    .filter((line) => line.trim() !== "")
    .flatMap((line) => {
      try {
        return [JSON.parse(line) as T];
      } catch {
        return [];
      }
    });
}

function ms(value: number | null | undefined): string {
  return value === null || value === undefined ? "–" : Math.abs(value) < 10 ? value.toFixed(1) : Math.round(value).toString();
}

function stats(values: number[]): string {
  return values.length === 0
    ? "– | – | –"
    : `${ms(percentile(values, 50))} | ${ms(percentile(values, 95))} | ${ms(percentile(values, 100))}`;
}

function table(header: string[], rows: string[][]): string {
  if (rows.length === 0) return "_None recorded._\n";
  return [
    `| ${header.join(" | ")} |`,
    `| ${header.map(() => ":-").join(" | ")} |`,
    ...rows.map((row) => `| ${row.join(" | ")} |`),
  ].join("\n") + "\n";
}

// The marks and the hooks they are paired with: the hook of that state, in the same run,
// nearest in time to the press and within 30 seconds of it.
export const MARK_LABELS: Record<string, readonly string[]> = {
  "session-shown": ["SessionStart"],
  "turn-ended": ["Stop", "StopFailure", "Interrupt"],
  "permission-shown": ["PermissionRequest"],
  "question-shown": ["PreToolUse:AskUserQuestion", "PreToolUse:ExitPlanMode", "Elicitation"],
  "session-gone": ["SessionEnd"],
};

// The hooks the proof proposes the app relies on (docs/proofs/claude-code-hooks.md): they
// fire when the state happens. Notification is left out, late by design.
export const RELIED_ON = [
  "SessionStart",
  "UserPromptSubmit",
  "Stop",
  "StopFailure",
  "Interrupt",
  "PermissionRequest",
  "PreToolUse:AskUserQuestion",
  "PreToolUse:ExitPlanMode",
  "Elicitation",
  "PostToolUse",
  "PostToolUseFailure",
  "SessionEnd",
];

// What each of the owner's scenarios shows, and so the hook its run must bring.
export const SCENARIO_HOOK: Record<string, string> = {
  permission: "PermissionRequest",
  question: "PreToolUse:AskUserQuestion",
  plan: "PreToolUse:ExitPlanMode",
  elicitation: "Elicitation",
  interrupt: "Interrupt",
};

const LIFECYCLE = ["SessionStart", "UserPromptSubmit", "Stop", "SessionEnd"];

type Verdict = "met" | "not met" | "not measured";

export function report(results: string): { markdown: string; summary: string } {
  const runs = jsonLines<Run>(join(results, "runs.jsonl"));
  const events = jsonLines<HookEvent>(join(results, "events.jsonl")).filter((event) => event.label !== null);
  const marks = jsonLines<Mark>(join(results, "marks.jsonl"));
  interface DebugSummary {
    kind: "debug-summary";
    run: string;
    missing?: boolean;
    hook_lines?: number;
  }
  const debugLines = jsonLines<DebugHook | DebugSummary>(join(results, "hooks-debug.jsonl"));
  const debug = debugLines.filter((line): line is DebugHook => line.kind === "debug-hook");
  const summaries = debugLines.filter((line): line is DebugSummary => line.kind === "debug-summary");
  const selftest = jsonLines<SelfTry>(join(results, "selftest.jsonl"));
  const meta = existsSync(join(results, "meta.json"))
    ? (JSON.parse(readFileSync(join(results, "meta.json"), "utf8")) as Record<string, string>)
    : {};
  const own = existsSync(join(results, "own-hooks.json"))
    ? (JSON.parse(readFileSync(join(results, "own-hooks.json"), "utf8")) as {
        sources?: { source: string; present: boolean; readable?: boolean; events?: Record<string, { matcher: string; handlers: OwnHandler[] }[]>; plugins_enabled?: string[]; disable_all_hooks?: boolean; allow_managed_hooks_only?: boolean }[];
      })
    : {};

  const runById = new Map(runs.map((run) => [run.run, run]));
  const listening = runs.filter((run) => run.listener === "on");
  const automatedOn = listening.filter((run) => run.driver === "automated" && run.scenario === "auto");
  const stoppedRuns = runs.filter((run) => run.listener === "stopped");
  const eventsOf = (run: string): HookEvent[] => events.filter((event) => event.run === run);
  const arrived = (run: string, label: string): boolean => eventsOf(run).some((event) => event.label === label);
  const verdicts: [string, Verdict, string][] = [];

  // T1 — the lifecycle in every automated run.
  {
    const missing = LIFECYCLE.flatMap((label) =>
      automatedOn.filter((run) => !arrived(run.run, label)).map((run) => `${label} in ${run.run}`),
    );
    verdicts.push([
      "T1 SessionStart, UserPromptSubmit, Stop and SessionEnd arrive in every automated run with the listener on (at least 20)",
      automatedOn.length === 0 ? "not measured" : automatedOn.length >= 20 && missing.length === 0 ? "met" : "not met",
      `${automatedOn.length} runs; ${missing.length === 0 ? "none missing" : `missing: ${missing.join(", ")}`}`,
    ]);
  }
  // T2 — the three values on every hook relied on.
  {
    const relied = events.filter((event) => RELIED_ON.includes(event.label ?? ""));
    const lacking = relied.filter(
      (event) =>
        !["session_id", "cwd", "transcript_path"].every((name) =>
          event.fields.some((field) => field.name === name && field.type === "string" && field.size > 2),
        ),
    );
    verdicts.push([
      "T2 Every receipt of a hook the app relies on carries session_id, cwd and transcript_path",
      relied.length === 0 ? "not measured" : lacking.length === 0 ? "met" : "not met",
      `${relied.length - lacking.length} of ${relied.length} receipts`,
    ]);
  }
  // T3 — the branch from cwd.
  {
    const inScratch = events.filter((event) => event.cwd_in_scratch === true);
    const derived = inScratch.filter((event) => event.branch?.derived === true && event.branch.matches_scratch);
    verdicts.push([
      "T3 git derives the scratch folder's branch from cwd for every receipt whose cwd is the scratch folder",
      inScratch.length === 0 ? "not measured" : derived.length === inScratch.length ? "met" : "not met",
      `${derived.length} of ${inScratch.length}; git took ${stats(inScratch.flatMap((event) => (event.branch ? [event.branch.git_ms] : [])))} ms (p50 | p95 | max)`,
    ]);
  }
  // T4 — hook start to listener.
  {
    const latencies = events.flatMap((event) => (event.ms.start_to_listener === null ? [] : [event.ms.start_to_listener]));
    const p95 = percentile(latencies, 95);
    const max = percentile(latencies, 100);
    verdicts.push([
      "T4 From the hook process starting to the listener: p95 at most 100 ms and max at most 500 ms, over every receipt",
      latencies.length === 0 ? "not measured" : (p95 ?? Infinity) <= 100 && (max ?? Infinity) <= 500 ? "met" : "not met",
      `${latencies.length} receipts; p50 | p95 | max = ${stats(latencies)} ms`,
    ]);
  }
  // Pair the owner's marks with hooks.
  const calibrations = marks.flatMap((mark) => (mark.what === "calibration" && mark.reaction_ms !== null ? [mark.reaction_ms] : []));
  const reaction = percentile(calibrations, 50);
  const undone = new Set<Mark>();
  marks.forEach((mark, index) => {
    if (mark.what !== "undo") return;
    for (let back = index - 1; back >= 0; back--) {
      const earlier = marks[back];
      if (earlier !== undefined && earlier.what in MARK_LABELS && !undone.has(earlier)) {
        undone.add(earlier);
        break;
      }
    }
  });
  const paired: { what: string; run: string; raw: number; corrected: number | null }[] = [];
  let unpaired = 0;
  for (const mark of marks) {
    const labels = MARK_LABELS[mark.what];
    if (labels === undefined || undone.has(mark) || mark.run === null || mark.t_mark === null) continue;
    if (runById.get(mark.run)?.driver !== "owner") continue;
    const tMark = mark.t_mark;
    const candidates = eventsOf(mark.run).filter(
      (event) => labels.includes(event.label ?? "") && Math.abs(event.t_recv - tMark) <= 30_000,
    );
    if (candidates.length === 0) {
      unpaired += 1;
      continue;
    }
    const nearest = candidates.reduce((a, b) => (Math.abs(a.t_recv - tMark) <= Math.abs(b.t_recv - tMark) ? a : b));
    const raw = nearest.t_recv - tMark;
    paired.push({ what: mark.what, run: mark.run, raw, corrected: reaction === null ? null : raw + reaction });
  }
  // T5 — screen to listener.
  {
    const kinds = Object.keys(MARK_LABELS).filter((what) => paired.filter((pair) => pair.what === what).length >= 3);
    const failing = kinds.filter((what) => {
      const values = paired.filter((pair) => pair.what === what).flatMap((pair) => (pair.corrected === null ? [] : [pair.corrected]));
      return (percentile(values, 95) ?? Infinity) > 1000;
    });
    verdicts.push([
      "T5 From the state appearing on screen to the listener, less the owner's median reaction time: p95 at most 1000 ms for each kind of state marked at least 3 times",
      kinds.length === 0 || reaction === null ? "not measured" : failing.length === 0 ? "met" : "not met",
      reaction === null
        ? "no reaction time measured (c in the marker)"
        : `${kinds.length} kinds marked 3 times or more; median reaction ${ms(reaction)} ms${failing.length > 0 ? `; over: ${failing.join(", ")}` : ""}`,
    ]);
  }
  // T6 — the debug log's time for the proof's own hooks at start and stop.
  const ours = debug.filter((line) => line.ours);
  {
    const atEdges = ours.filter((line) => ["SessionStart", "Stop", "SessionEnd"].includes(line.event));
    const timed = atEdges.filter((line) => line.ms !== null || line.window_ms !== null);
    const over = timed.filter((line) => (line.ms ?? line.window_ms ?? 0) > 100);
    const stoppedTimed = timed.filter((line) => runById.get(line.run)?.listener === "stopped");
    verdicts.push([
      "T6 No debug-log time over 100 ms for the proof's hooks on SessionStart, Stop or SessionEnd, with the listener on and with it stopped",
      timed.length === 0 || stoppedTimed.length === 0 ? "not measured" : over.length === 0 ? "met" : "not met",
      `${timed.length} of ${atEdges.length} lines carry a time (${stoppedTimed.length} with the listener stopped); ${over.length} over 100 ms`,
    ]);
  }
  // T7 — the hook alone.
  {
    const bad = selftest.filter((one) => one.exit !== 0 || one.stdout_bytes !== 0 || one.stderr_bytes !== 0 || one.wall_ms > 2000);
    verdicts.push([
      "T7 The hook alone exits 0, prints nothing and is gone within 2 seconds in every self-test try: no socket, refused, listening, hung, stdin left open",
      selftest.length === 0 ? "not measured" : bad.length === 0 ? "met" : "not met",
      `${selftest.length - bad.length} of ${selftest.length} tries`,
    ]);
  }
  // T8 — each owner scenario brings its waiting hook.
  {
    const owned = runs.filter((run) => run.driver === "owner" && SCENARIO_HOOK[run.scenario] !== undefined);
    const missing = owned.filter((run) => !arrived(run.run, SCENARIO_HOOK[run.scenario] ?? ""));
    verdicts.push([
      "T8 Each of the owner's runs brings the hook of the state it shows: PermissionRequest, PreToolUse on AskUserQuestion and on ExitPlanMode, Elicitation, Interrupt",
      owned.length === 0 ? "not measured" : missing.length === 0 ? "met" : "not met",
      `${owned.length - missing.length} of ${owned.length} runs${missing.length > 0 ? `; missing in ${missing.map((run) => run.run).join(", ")}` : ""}`,
    ]);
  }

  const out: string[] = [];
  out.push("# Claude Code hooks proof: the owner's run (CC-9)\n");
  out.push("Written by `tools/hooks-proof/run.sh`. It holds field names, sizes, counts and times, never a value from a session.\n");
  out.push(
    table(
      ["", ""],
      [
        ["Commit", meta.commit ?? "–"],
        ["Started (UTC)", meta.started ?? "–"],
        ["macOS", meta.macos ?? "–"],
        ["Claude Code", [...new Set(runs.map((run) => run.claude_version))].join(", ") || (meta.claude_version ?? "–")],
        ["bun", meta.bun ?? "–"],
        ["Runs", `${runs.length}: ${runs.filter((run) => run.driver === "automated").length} automated (-p), ${runs.filter((run) => run.driver === "owner").length} driven by the owner; ${listening.length} with the listener on`],
      ],
    ),
  );
  out.push("## Thresholds\n");
  out.push(table(["Threshold", "Verdict", "Measured"], verdicts.map(([what, verdict, measured]) => [what, `**${verdict}**`, measured])));

  out.push("## Runs, and who drove each\n");
  out.push(
    table(
      ["Run", "Scenario", "Driven by", "Listener", "Exit", "Seconds", "Ended by", "Hooks received"],
      runs.map((run) => {
        const got = eventsOf(run.run);
        const counts = LABELS.filter((label) => got.some((event) => event.label === label)).map(
          (label) => `${label}×${got.filter((event) => event.label === label).length}`,
        );
        return [
          run.run,
          run.scenario,
          run.driver === "owner" ? "the owner" : "the harness (-p)",
          run.listener,
          String(run.exit ?? "–"),
          String(run.seconds ?? "–"),
          run.ended_by,
          counts.join(", ") || "none",
        ];
      }),
    ),
  );

  out.push("## Each hook: where it arrived, and the hook process start to the listener (ms)\n");
  out.push(
    table(
      ["Hook", "Receipts", "Runs it arrived in", "Label checked", "p50 | p95 | max", "Start-up p50"],
      LABELS.map((label) => {
        const got = events.filter((event) => event.label === label);
        const inRuns = new Set(got.map((event) => event.run));
        const checked = got.filter((event) => event.event_matches_label === true && event.matcher_matches_label !== false).length;
        return [
          label,
          String(got.length),
          `${inRuns.size} of ${listening.length}`,
          `${checked} of ${got.length}`,
          stats(got.flatMap((event) => (event.ms.start_to_listener === null ? [] : [event.ms.start_to_listener]))),
          ms(percentile(got.flatMap((event) => (event.ms.start_to_code === null ? [] : [event.ms.start_to_code])), 50)),
        ];
      }),
    ),
  );
  out.push(
    "\"Label checked\" counts the receipts whose hook_event_name, and the matcher's field where the group has one, matched the group that ran the hook. \"Start-up\" is the hook's own start, from its process starting to its first line of code.\n",
  );

  out.push("## The fields each hook received: names and sizes, never values\n");
  out.push("Size is the field's JSON in bytes. A field in fewer receipts than its hook is optional, or new.\n");
  for (const label of LABELS) {
    const got = events.filter((event) => event.label === label);
    if (got.length === 0) continue;
    const names = [...new Set(got.flatMap((event) => event.fields.map((field) => field.name)))].sort();
    out.push(`### ${label} (${got.length} receipts)\n`);
    out.push(
      table(
        ["Field", "Type", "In receipts", "Size min | median | max"],
        names.map((name) => {
          const found = got.flatMap((event) => event.fields.filter((field) => field.name === name));
          const sizes = found.map((field) => field.size);
          return [
            `\`${name}\``,
            [...new Set(found.map((field) => field.type))].join(", "),
            `${found.length} of ${got.length}`,
            `${percentile(sizes, 0)} | ${percentile(sizes, 50)} | ${percentile(sizes, 100)}`,
          ];
        }),
      ),
    );
  }

  out.push("## From the state appearing on screen to the listener (ms)\n");
  out.push(
    reaction === null
      ? "No reaction time was measured, so only the figure as pressed is given.\n"
      : `The owner's median reaction time, over ${calibrations.length} tries, is ${ms(reaction)} ms; "less reaction" adds it back, taking the state to have appeared that long before the press. A negative figure means the listener had the hook before the press.\n`,
  );
  out.push(
    table(
      ["State", "Paired marks", "As pressed p50 | p95 | max", "Less reaction p50 | p95 | max"],
      Object.keys(MARK_LABELS).map((what) => {
        const pairs = paired.filter((pair) => pair.what === what);
        return [
          `${what} (${(MARK_LABELS[what] ?? []).join(", ")})`,
          String(pairs.length),
          stats(pairs.map((pair) => pair.raw)),
          stats(pairs.flatMap((pair) => (pair.corrected === null ? [] : [pair.corrected]))),
        ];
      }),
    ),
  );
  out.push(`${unpaired} marks found no hook of their state within 30 seconds, and ${undone.size} were undone.\n`);

  out.push("## Notification, late by design\n");
  const gap = (from: string, to: string): number[] =>
    runs.flatMap((run) => {
      const got = eventsOf(run.run).sort((a, b) => a.t_recv - b.t_recv);
      return got
        .filter((event) => event.label === to)
        .flatMap((event) => {
          const before = got.filter((earlier) => earlier.label === from && earlier.t_recv <= event.t_recv).pop();
          return before === undefined ? [] : [(event.t_recv - before.t_recv) / 1000];
        });
    });
  out.push(
    table(
      ["From", "To", "Pairs", "Seconds p50 | p95 | max", "The reference says"],
      [
        ["PermissionRequest", "Notification:permission_prompt", gap("PermissionRequest", "Notification:permission_prompt"), "about 6 s, deferred by each key typed in the session"],
        ["Stop", "Notification:idle_prompt", gap("Stop", "Notification:idle_prompt"), "about 60 s, only with no typing since"],
        ["Elicitation", "Notification:elicitation_dialog", gap("Elicitation", "Notification:elicitation_dialog"), "about 6 s with no typing"],
      ].map(([from, to, values, says]) => {
        const seconds = values as number[];
        return [
          from as string,
          to as string,
          String(seconds.length),
          seconds.length === 0
            ? "– | – | –"
            : `${percentile(seconds, 50)?.toFixed(1)} | ${percentile(seconds, 95)?.toFixed(1)} | ${percentile(seconds, 100)?.toFixed(1)}`,
          says as string,
        ];
      }),
    ),
  );

  out.push("## Session, cwd, branch and transcript\n");
  {
    const sessionsPerRun = listening.map((run) => new Set(eventsOf(run.run).flatMap((event) => (event.session ? [event.session] : []))).size);
    const withCwd = events.filter((event) => event.cwd_in_scratch !== null);
    const withTranscript = events.filter((event) => event.transcript_exists !== null);
    out.push(
      table(
        ["Check", "Result"],
        [
          ["Runs whose hooks all carried one session id", `${sessionsPerRun.filter((count) => count === 1).length} of ${listening.length}`],
          ["Receipts whose cwd is the scratch folder", `${withCwd.filter((event) => event.cwd_in_scratch).length} of ${withCwd.length}`],
          ["Receipts from which git derived the scratch folder's branch", `${events.filter((event) => event.branch?.matches_scratch).length} of ${events.filter((event) => event.branch !== null).length}`],
          ["Receipts whose transcript_path existed when the listener looked", `${withTranscript.filter((event) => event.transcript_exists).length} of ${withTranscript.length}`],
        ],
      ),
    );
    out.push(
      table(
        ["Hook", "transcript_path existed"],
        LABELS.flatMap((label) => {
          const got = withTranscript.filter((event) => event.label === label);
          return got.length === 0 ? [] : [[label, `${got.filter((event) => event.transcript_exists).length} of ${got.length}`]];
        }),
      ),
    );
  }

  out.push("## The debug log: what the proof's hooks cost Claude Code\n");
  out.push(
    "Each row is one event's `Hooks:` lines for the proof's own hook, as Claude Code's debug log gives them. \"Window\" is used only when a line carries no time: the time from the nearest earlier line naming the event, an upper bound.\n",
  );
  out.push(
    table(
      ["Event", "Listener", "Lines", "Outcomes", "Time p50 | p95 | max", "Window p50 | p95 | max", "Over 100 ms"],
      [...new Set(ours.map((line) => line.event))].sort().flatMap((event) =>
        ["on", "stopped"].flatMap((state) => {
          const lines = ours.filter((line) => line.event === event && runById.get(line.run)?.listener === state);
          if (lines.length === 0) return [];
          const outcomes = [...new Set(lines.map((line) => line.outcome))]
            .map((outcome) => `${outcome} ×${lines.filter((line) => line.outcome === outcome).length}`)
            .join(", ");
          return [
            [
              event,
              state,
              String(lines.length),
              outcomes,
              stats(lines.flatMap((line) => (line.ms === null ? [] : [line.ms]))),
              stats(lines.flatMap((line) => (line.ms === null && line.window_ms !== null ? [line.window_ms] : []))),
              String(lines.filter((line) => (line.ms ?? line.window_ms ?? 0) > 100).length),
            ],
          ];
        }),
      ),
    ),
  );
  out.push(
    `${summaries.filter((line) => line.missing).length} runs left no debug log; ${summaries.filter((line) => !line.missing && (line.hook_lines ?? 0) === 0).length} left one with no \`Hooks:\` line.\n`,
  );

  out.push("## The person's own hooks that ran alongside (names only)\n");
  const theirs = debug.filter((line) => !line.ours);
  const keys = [...new Set(theirs.map((line) => `${line.event}\u0000${line.name ?? ""}\u0000${line.plugin ?? ""}`))].sort();
  out.push(
    table(
      ["Event", "Program", "Plugin", "Times", "Runs", "Time p50 | p95 | max"],
      keys.map((key) => {
        const [event = "", name = "", plugin = ""] = key.split("\u0000");
        const lines = theirs.filter((line) => line.event === event && (line.name ?? "") === name && (line.plugin ?? "") === plugin);
        return [
          event,
          name || "–",
          plugin || "–",
          String(lines.length),
          String(new Set(lines.map((line) => line.run)).size),
          stats(lines.flatMap((line) => (line.ms === null ? [] : [line.ms]))),
        ];
      }),
    ),
  );
  out.push("And what the person's own settings files configure, read without changing them:\n");
  const configured = (own.sources ?? []).flatMap((source) =>
    !source.present
      ? [[source.source, "no file", "", ""]]
      : source.readable === false
        ? [[source.source, "not readable", "", ""]]
        : [
            ...Object.entries(source.events ?? {}).flatMap(([event, groups]) =>
              groups.map((group) => [source.source, event, group.matcher, group.handlers.map((handler) => handler.name).join(", ")]),
            ),
            ...(source.disable_all_hooks ? [[source.source, "disableAllHooks is true", "", ""]] : []),
            ...(source.allow_managed_hooks_only ? [[source.source, "allowManagedHooksOnly is true", "", ""]] : []),
            ...((source.plugins_enabled ?? []).length > 0
              ? [[source.source, "plugins enabled", "", (source.plugins_enabled ?? []).join(", ")]]
              : []),
          ],
  );
  out.push(table(["Settings", "Event", "Matcher", "Names"], configured));

  out.push("## The hook on its own (self-test, no Claude Code)\n");
  out.push(
    table(
      ["Case", "Tries", "Exit 0", "Printed nothing", "Wall ms p50 | p95 | max"],
      [...new Set(selftest.map((one) => one.case))].map((which) => {
        const tries = selftest.filter((one) => one.case === which);
        return [
          which,
          String(tries.length),
          String(tries.filter((one) => one.exit === 0).length),
          String(tries.filter((one) => one.stdout_bytes === 0 && one.stderr_bytes === 0).length),
          stats(tries.map((one) => one.wall_ms)),
        ];
      }),
    ),
  );

  const met = verdicts.filter(([, verdict]) => verdict === "met").length;
  const notMet = verdicts.filter(([, verdict]) => verdict === "not met").length;
  const summary = `hooks-proof: ${meta.commit ?? "?"} Claude Code ${meta.claude_version ?? "?"}, ${runs.length} runs (${runs.filter((run) => run.driver === "owner").length} by the owner), thresholds met ${met}, not met ${notMet}, not measured ${verdicts.length - met - notMet}`;
  return { markdown: out.join("\n"), summary };
}

// ---------------------------------------------------------------------------------------

if (import.meta.main) {
  const argument = (name: string): string | undefined => {
    const at = process.argv.indexOf(`--${name}`);
    return at >= 0 ? process.argv[at + 1] : undefined;
  };
  const what = process.argv[2];
  if (what === "debug") {
    const log = argument("log");
    const run = argument("run");
    const hook = argument("hook");
    if (log === undefined || run === undefined || hook === undefined) {
      console.error("usage: bun analyze.ts debug --log <file> --run <run id> --hook <hook executable>");
      process.exit(64);
    }
    if (!existsSync(log)) {
      console.log(JSON.stringify({ kind: "debug-summary", run, missing: true }));
    } else {
      const { hooks, lines } = parseDebugLog(readFileSync(log, "utf8"), run, hook);
      for (const line of hooks) console.log(JSON.stringify(line));
      console.log(
        JSON.stringify({
          kind: "debug-summary",
          run,
          missing: false,
          lines,
          hook_lines: hooks.length,
          ours: hooks.filter((line) => line.ours).length,
          theirs: hooks.filter((line) => !line.ours).length,
        }),
      );
    }
  } else if (what === "own-hooks") {
    console.log(JSON.stringify(ownHooks(ownSources()), null, 2));
  } else if (what === "report") {
    const results = argument("results");
    if (results === undefined) {
      console.error("usage: bun analyze.ts report --results <folder>");
      process.exit(64);
    }
    const { markdown, summary } = report(results);
    writeFileSync(join(results, "report.md"), markdown);
    console.log(summary);
  } else {
    console.error("usage: bun analyze.ts debug|own-hooks|report …");
    process.exit(64);
  }
}
