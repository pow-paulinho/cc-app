// The proof's analyser (CC-54): writes report.md in a results folder from what run.sh, the
// listener, the session runner, the herdr-core runner and the snapshots of Codex's home
// recorded there, with each threshold of the proof met or not. None of what it reads holds
// a value from a session, and it adds none.
//
//   bun analyze.ts report --results <results folder>

import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { changes, type Change, type Snapshot } from "./codex-home.ts";
import { DOCUMENTED_FIELDS, percentile } from "./shared.ts";

interface Run {
  run: string;
  scenario: string;
  host: string;
  listener: string;
  notify: boolean;
  exit: number | null;
  seconds: number | null;
  ended_by: string;
  codex_version: string;
  stderr_bytes: number | null;
}

interface Field {
  name: string;
  type: string;
  size: number;
}

interface Receipt {
  kind: "notify";
  run: string | null;
  session: string | null;
  turn: string | null;
  type: string | null;
  client: string | null;
  parsed: boolean;
  fields: Field[];
  t_start: number | null;
  t_recv: number;
  ms: {
    start_to_listener: number | null;
    start_to_code: number | null;
    code_to_parsed?: number | null;
    parsed_to_sent?: number | null;
    sent_to_listener?: number | null;
  };
  cwd_in_scratch: boolean | null;
}

interface Thread {
  kind: "thread";
  run: string | null;
  session: string | null;
  t_recv: number;
}

interface ExecEvent {
  kind: "exec-event";
  run: string;
  n: number;
  type: string | null;
  item: string | null;
  t: number;
}

interface HerdrSeen {
  kind: "herdr";
  run: string;
  t: number;
  live: boolean;
  status: string | null;
  status_kind: string | null;
  app: string | null;
  status_ms: number | null;
  turn: number | null;
  reported: boolean | null;
  records: { id: string; status: string | null; kind: string | null }[];
  exit_code: number | null;
  signal: number | null;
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

function jsonFile<T>(path: string): T | null {
  if (!existsSync(path)) return null;
  try {
    return JSON.parse(readFileSync(path, "utf8")) as T;
  } catch {
    return null;
  }
}

function ms(value: number | null | undefined): string {
  return value === null || value === undefined ? "–" : Math.abs(value) < 10 ? value.toFixed(1) : Math.round(value).toString();
}

// p50 / p95 / max, in a form that stays in one table cell.
function stats(values: number[], format: (value: number | null) => string = ms): string {
  return values.length === 0
    ? "– / – / –"
    : `${format(percentile(values, 50))} / ${format(percentile(values, 95))} / ${format(percentile(values, 100))}`;
}

function whole(value: number | null): string {
  return value === null ? "–" : String(Math.round(value));
}

function table(header: string[], rows: string[][]): string {
  if (rows.length === 0) return "_None recorded._\n";
  return (
    [`| ${header.join(" | ")} |`, `| ${header.map(() => ":-").join(" | ")} |`, ...rows.map((row) => `| ${row.join(" | ")} |`)].join("\n") +
    "\n"
  );
}

function counted(words: string[]): string {
  const counts = new Map<string, number>();
  for (const word of words) counts.set(word, (counts.get(word) ?? 0) + 1);
  return [...counts].map(([word, count]) => (count === 1 ? word : `${word} ×${count}`)).join(", ");
}

// The client each host's sessions should name, by the source.
const CLIENT_OF: Record<string, string> = { exec: "codex_exec", "herdr-core": "codex-tui" };

// The snapshots of Codex's home, in the order run.sh takes them, and the phases between.
export const PHASES: readonly { from: string; to: string; label: string; control: boolean; host: string }[] = [
  { from: "before", to: "after-control", label: "exec, no notify (control)", control: true, host: "exec" },
  { from: "after-control", to: "after-exec", label: "exec, with -c notify", control: false, host: "exec" },
  { from: "after-exec", to: "after-herdr-control", label: "TUI, no notify (control)", control: true, host: "herdr-core" },
  { from: "after-herdr-control", to: "after", label: "TUI, with -c notify", control: false, host: "herdr-core" },
];

type Verdict = "met" | "not met" | "not measured";

export function report(results: string): { markdown: string; summary: string } {
  const runs = jsonLines<Run>(join(results, "runs.jsonl"));
  const lines = jsonLines<Receipt | Thread>(join(results, "events.jsonl"));
  const receipts = lines.filter((line): line is Receipt => line.kind === "notify");
  const threads = lines.filter((line): line is Thread => line.kind === "thread");
  const execEvents = jsonLines<ExecEvent>(join(results, "exec-events.jsonl")).filter((line) => line.kind === "exec-event");
  const herdr = jsonLines<HerdrSeen>(join(results, "herdr.jsonl")).filter((line) => line.kind === "herdr");
  const selftest = jsonLines<SelfTry>(join(results, "selftest.jsonl"));
  const snapshots = jsonLines<Snapshot>(join(results, "codex-home.jsonl")).filter((line) => line.kind === "snapshot");
  const meta = jsonFile<Record<string, string>>(join(results, "meta.json")) ?? {};
  const own = jsonFile<Record<string, unknown>>(join(results, "own-notify.json"));
  const install = jsonFile<{ version?: string; checks?: { check: string; ok: boolean }[] }>(join(results, "herdr-install.json"));

  const receiptsOf = (run: string): Receipt[] => receipts.filter((receipt) => receipt.run === run);
  const eventsOf = (run: string): ExecEvent[] => execEvents.filter((event) => event.run === run);
  const seenOf = (run: string): HerdrSeen[] => herdr.filter((seen) => seen.run === run);
  const ofScenario = (scenario: string): Run[] => runs.filter((run) => run.scenario === scenario);
  const execRuns = ofScenario("exec");
  const verdicts: [string, Verdict, string][] = [];

  // T1 — one notify of the turn in every exec run.
  {
    const bad = execRuns.filter((run) => {
      const got = receiptsOf(run.run);
      return got.length !== 1 || got[0]?.type !== "agent-turn-complete";
    });
    verdicts.push([
      "T1 notify arrives exactly once, with type agent-turn-complete, in every exec run with the listener on (at least 10)",
      execRuns.length === 0 ? "not measured" : execRuns.length >= 10 && bad.length === 0 ? "met" : "not met",
      `${execRuns.length - bad.length} of ${execRuns.length} runs${bad.length > 0 ? `; not so in ${bad.map((run) => `${run.run} (${receiptsOf(run.run).length})`).join(", ")}` : ""}`,
    ]);
  }
  // T2 — the documented fields, with their types, and the client the source names.
  const hostOf = (run: string | null): string => runs.find((one) => one.run === run)?.host ?? "?";
  {
    const lacking = receipts.filter((receipt) => {
      const fieldsOk = DOCUMENTED_FIELDS.every((documented) => {
        const found = receipt.fields.find((field) => field.name === documented.name);
        return found === undefined ? documented.optional === true : documented.types.includes(found.type);
      });
      const expected = CLIENT_OF[hostOf(receipt.run)];
      return !receipt.parsed || !fieldsOk || (receipt.client !== null && receipt.client !== expected);
    });
    verdicts.push([
      "T2 Every receipt carries the documented fields with their documented types (type, thread-id, turn-id, cwd, input-messages, last-assistant-message; client when present names exec or the TUI)",
      receipts.length === 0 ? "not measured" : lacking.length === 0 ? "met" : "not met",
      `${receipts.length - lacking.length} of ${receipts.length} receipts`,
    ]);
  }
  // T3 — thread-id is the run's own session, cwd is the scratch folder.
  {
    const execReceipts = receipts.filter((receipt) => hostOf(receipt.run) === "exec");
    const sameThread = execReceipts.filter((receipt) => {
      const thread = threads.find((one) => one.run === receipt.run);
      return thread !== undefined && thread.session !== null && thread.session === receipt.session;
    });
    const inScratch = receipts.filter((receipt) => receipt.cwd_in_scratch === true);
    verdicts.push([
      "T3 Each exec receipt's thread-id is its own session's (the thread exec reported starting), and every receipt's cwd is the scratch folder",
      receipts.length === 0 ? "not measured" : sameThread.length === execReceipts.length && inScratch.length === receipts.length ? "met" : "not met",
      `thread: ${sameThread.length} of ${execReceipts.length}; cwd: ${inScratch.length} of ${receipts.length}`,
    ]);
  }
  // T4 — notify process start to listener.
  {
    const latencies = receipts.flatMap((receipt) => (receipt.ms.start_to_listener === null ? [] : [receipt.ms.start_to_listener]));
    verdicts.push([
      "T4 From the notify process starting to the listener: p95 at most 100 ms and max at most 500 ms, over every receipt",
      latencies.length === 0
        ? "not measured"
        : (percentile(latencies, 95) ?? Infinity) <= 100 && (percentile(latencies, 100) ?? Infinity) <= 500
          ? "met"
          : "not met",
      `${latencies.length} receipts; p50 / p95 / max = ${stats(latencies)} ms`,
    ]);
  }
  // T5 — exec's turn.completed to the listener.
  const execEnds = execRuns.flatMap((run) => {
    const got = receiptsOf(run.run);
    const completed = eventsOf(run.run).find((event) => event.type === "turn.completed");
    const receipt = got[0];
    if (got.length !== 1 || receipt === undefined || completed === undefined) return [];
    return [{ run: run.run, toListener: receipt.t_recv - completed.t, toStart: receipt.t_start === null ? null : receipt.t_start - completed.t }];
  });
  {
    const values = execEnds.map((end) => end.toListener);
    verdicts.push([
      "T5 From the turn's end (exec printing turn.completed) to the listener: p95 at most 1000 ms over at least 10 exec runs",
      values.length === 0 ? "not measured" : values.length >= 10 && (percentile(values, 95) ?? Infinity) <= 1000 ? "met" : "not met",
      `${values.length} runs; p50 / p95 / max = ${stats(values)} ms (negative: the listener had it first)`,
    ]);
  }
  // T6 — the notify program alone.
  {
    const bad = selftest.filter((one) => one.exit !== 0 || one.stdout_bytes !== 0 || one.stderr_bytes !== 0 || one.wall_ms > 2000);
    verdicts.push([
      "T6 The notify program alone exits 0, prints nothing and is gone within 2 seconds in every self-test try: no socket, refused, listening, hung, stdin left open, a long payload",
      selftest.length === 0 ? "not measured" : bad.length === 0 ? "met" : "not met",
      `${selftest.length - bad.length} of ${selftest.length} tries`,
    ]);
  }
  // T7 and T8 — Codex's home.
  const byLabel = new Map(snapshots.map((snapshot) => [snapshot.label, snapshot]));
  const phaseChanges = PHASES.map((phase) => {
    const from = byLabel.get(phase.from);
    const to = byLabel.get(phase.to);
    return { ...phase, measured: from !== undefined && to !== undefined, ...(from && to ? changes(from, to) : { changes: [] as Change[], unchanged: 0 }) };
  });
  const consecutive = snapshots.slice(1).flatMap((snapshot, index) => {
    const before = snapshots[index];
    return before === undefined ? [] : changes(before, snapshot).changes;
  });
  const first = snapshots[0];
  const last = snapshots[snapshots.length - 1];
  {
    const settings = consecutive.filter((change) => change.class === "settings");
    const homeChanged = first !== undefined && last !== undefined && first.home !== last.home;
    verdicts.push([
      "T7 No settings file under Codex's home is added, changed or removed, by hash, from before the first session to after the last",
      snapshots.length < 2 ? "not measured" : settings.length === 0 ? "met" : "not met",
      snapshots.length < 2
        ? "fewer than two snapshots"
        : `${first?.files.filter((file) => file.class === "settings").length ?? 0} settings files before; ${settings.length === 0 ? "none changed" : `changed: ${counted(settings.map((change) => `${change.name} ${change.change}`))}`}${homeChanged ? `; the folder went from ${first?.home} to ${last?.home}` : ""}`,
    ]);
  }
  {
    const pairs = [
      [phaseChanges[0], phaseChanges[1]],
      [phaseChanges[2], phaseChanges[3]],
    ] as const;
    const compared = pairs.filter(([control, withNotify]) => control?.measured && withNotify?.measured);
    const onlyWithNotify = compared.flatMap(([control, withNotify]) => {
      const seen = new Set((control?.changes ?? []).map((change) => change.name));
      return (withNotify?.changes ?? []).filter((change) => change.class === "records" && !seen.has(change.name)).map((change) => `${change.name} (${withNotify?.label})`);
    });
    verdicts.push([
      "T8 Every other file the runs given -c notify change, the control runs without it change too (by name, ids masked)",
      compared.length === 0 ? "not measured" : onlyWithNotify.length === 0 ? "met" : "not met",
      compared.length === 0 ? "no control runs" : `${compared.length} pairs of phases compared; ${onlyWithNotify.length === 0 ? "nothing changed only with -c notify" : `only with it: ${counted(onlyWithNotify)}`}`,
    ]);
  }
  // T9 — the listener stopped.
  {
    const stopped = ofScenario("stopped");
    const bad = stopped.filter((run) => run.exit !== 0 || !eventsOf(run.run).some((event) => event.type === "turn.completed"));
    verdicts.push([
      "T9 With the listener stopped, every exec run still completes its turn and exits 0",
      stopped.length === 0 ? "not measured" : bad.length === 0 ? "met" : "not met",
      `${stopped.length - bad.length} of ${stopped.length} runs`,
    ]);
  }
  // T10 — a TUI turn under herdr-core: working, then done, and notify within a second of done.
  const doneOf = (run: string): number | null => seenOf(run).find((seen) => seen.status === "done")?.status_ms ?? null;
  const herdrTurns = ofScenario("herdr-turn");
  const herdrEnds = herdrTurns.flatMap((run) => {
    const done = doneOf(run.run);
    const receipt = receiptsOf(run.run)[0];
    if (done === null || receipt === undefined) return [];
    return [{ run: run.run, toListener: receipt.t_recv - done, toStart: receipt.t_start === null ? null : receipt.t_start - done }];
  });
  {
    const bad = herdrTurns.filter((run) => {
      const seen = seenOf(run.run);
      const worked = seen.some((one) => one.status === "working" && one.app === "codex");
      const end = herdrEnds.find((one) => one.run === run.run);
      return !worked || end === undefined || receiptsOf(run.run).length !== 1 || end.toListener > 1000;
    });
    verdicts.push([
      "T10 Under herdr-core, every TUI turn run reports working and then done in its terminal state, and its one notify reaches the listener within 1000 ms of done",
      herdrTurns.length === 0 ? "not measured" : bad.length === 0 ? "met" : "not met",
      `${herdrTurns.length - bad.length} of ${herdrTurns.length} runs; done to the listener ${stats(herdrEnds.map((end) => end.toListener))} ms (p50 / p95 / max)`,
    ]);
  }
  // T11 — the wait for the person.
  const waits = ofScenario("herdr-wait").map((run) => {
    const seen = seenOf(run.run);
    const blocked = seen.find((one) => one.status === "blocked");
    const endT = seen[seen.length - 1]?.t ?? null;
    const during = blocked?.status_ms == null ? [] : receiptsOf(run.run).filter((receipt) => receipt.t_recv >= (blocked.status_ms ?? 0));
    return {
      run,
      blocked: blocked !== undefined,
      kind: blocked?.status_kind ?? null,
      heldSeconds: blocked?.status_ms != null && endT !== null ? (endT - blocked.status_ms) / 1000 : null,
      during: during.length,
      receipts: receiptsOf(run.run).length,
    };
  });
  {
    const bad = waits.filter((wait) => !wait.blocked || wait.kind !== "permission" || wait.during !== 0);
    verdicts.push([
      "T11 Every approval run shows the wait in herdr-core's terminal state (blocked, kind permission), and no notify arrives while Codex waits",
      waits.length === 0 ? "not measured" : bad.length === 0 ? "met" : "not met",
      `${waits.length - bad.length} of ${waits.length} runs; shown as blocked in ${waits.filter((wait) => wait.blocked).length}; notify during a wait: ${waits.reduce((sum, wait) => sum + wait.during, 0)}`,
    ]);
  }

  // ---------------------------------------------------------------------------------------
  // The report.

  const out: string[] = [];
  const versions = [...new Set(runs.map((run) => run.codex_version).filter((version) => version !== ""))];
  out.push("# Codex notify proof: the owner's run (CC-54)\n");
  out.push("Written by `tools/codex-proof/run.sh`. It holds field names, sizes, words, counts, times and hashes, never a value from a session.\n");
  out.push(
    table(
      ["", ""],
      [
        ["Commit", meta.commit ?? "–"],
        ["Started (UTC)", meta.started ?? "–"],
        ["macOS", meta.macos ?? "–"],
        ["Codex", versions.join(", ") || (meta.codex_version ?? "–")],
        ["bun", meta.bun ?? "–"],
        ["herdr-core", install?.version ? `${install.version}, ${install.checks?.filter((check) => check.ok).length ?? 0} checks passed` : (meta.herdr ?? "not run")],
        ["Codex's home", meta.codex_home ?? "–"],
        ["Other Codex processes at the start", meta.codex_processes ?? "–"],
        ["Runs", `${runs.length}: ${runs.filter((run) => run.host === "exec").length} with codex exec, ${runs.filter((run) => run.host === "herdr-core").length} of the TUI under herdr-core; ${runs.filter((run) => run.notify).length} given -c notify`],
        ["Stopped early", meta.stopped_early || "no"],
      ],
    ),
  );
  out.push("## Thresholds\n");
  out.push(table(["Threshold", "Verdict", "Measured"], verdicts.map(([what, verdict, measured]) => [what, `**${verdict}**`, measured])));

  out.push("## Runs\n");
  out.push(
    table(
      ["Run", "Scenario", "Host", "Codex", "-c notify", "Listener", "Exit", "Seconds", "Ended by", "Receipts", "What exec printed", "stderr bytes"],
      runs.map((run) => {
        const types = eventsOf(run.run).flatMap((event) => (event.type !== null && /^(turn\.|error)/.test(event.type) ? [event.type] : []));
        return [
          run.run,
          run.scenario,
          run.host,
          run.codex_version || "–",
          run.notify ? "yes" : "no",
          run.listener,
          String(run.exit ?? "–"),
          String(run.seconds ?? "–"),
          run.ended_by,
          String(receiptsOf(run.run).length),
          run.host === "exec" ? counted(types) || "nothing" : "–",
          run.stderr_bytes === null ? "–" : String(run.stderr_bytes),
        ];
      }),
    ),
  );

  out.push("## notify: where it arrived, and the notify process start to the listener (ms)\n");
  out.push(
    table(
      ["Scenario", "Runs", "Receipts", "Runs with exactly one", "type", "client", "p50 / p95 / max", "Start-up p50"],
      [...new Set(runs.map((run) => run.scenario))].map((scenario) => {
        const these = ofScenario(scenario);
        const got = these.flatMap((run) => receiptsOf(run.run));
        return [
          scenario,
          String(these.length),
          String(got.length),
          String(these.filter((run) => receiptsOf(run.run).length === 1).length),
          counted(got.map((receipt) => receipt.type ?? "(none)")) || "–",
          counted(got.map((receipt) => receipt.client ?? "(none)")) || "–",
          stats(got.flatMap((receipt) => (receipt.ms.start_to_listener === null ? [] : [receipt.ms.start_to_listener]))),
          ms(percentile(got.flatMap((receipt) => (receipt.ms.start_to_code === null ? [] : [receipt.ms.start_to_code])), 50)),
        ];
      }),
    ),
  );
  out.push("\"Start-up\" is the program's own start, from its process starting to its first line of code.\n");
  {
    const parts: [string, keyof Receipt["ms"]][] = [
      ["its process starting to its first line of code", "start_to_code"],
      ["its first line of code to the payload parsed", "code_to_parsed"],
      ["the payload parsed to its line sent", "parsed_to_sent"],
      ["its line sent to the listener", "sent_to_listener"],
      ["in all: its process starting to the listener", "start_to_listener"],
    ];
    out.push("Over every receipt, by part:\n");
    out.push(
      table(
        ["From", "Receipts", "p50 / p95 / max"],
        parts.map(([what, key]) => {
          const values = receipts.flatMap((receipt) => {
            const value = receipt.ms[key];
            return typeof value === "number" ? [value] : [];
          });
          return [what, String(values.length), stats(values)];
        }),
      ),
    );
  }

  out.push("## The payload's fields: names and sizes, never values\n");
  out.push("Size is the field's JSON in bytes. A field in fewer receipts than its host's is optional, or new; one the source does not document is marked.\n");
  for (const host of ["exec", "herdr-core"]) {
    const got = receipts.filter((receipt) => hostOf(receipt.run) === host);
    if (got.length === 0) continue;
    const names = [...new Set(got.flatMap((receipt) => receipt.fields.map((field) => field.name)))];
    out.push(`### ${host === "exec" ? "codex exec" : "The TUI under herdr-core"} (${got.length} receipts)\n`);
    out.push(
      table(
        ["Field", "Type", "In receipts", "Size min / median / max"],
        names.map((name) => {
          const found = got.flatMap((receipt) => receipt.fields.filter((field) => field.name === name));
          const sizes = found.map((field) => field.size);
          const documented = DOCUMENTED_FIELDS.some((field) => field.name === name);
          return [
            `\`${name}\`${documented ? "" : " (not in the source read)"}`,
            [...new Set(found.map((field) => field.type))].join(", "),
            `${found.length} of ${got.length}`,
            `${percentile(sizes, 0)} / ${percentile(sizes, 50)} / ${percentile(sizes, 100)}`,
          ];
        }),
      ),
    );
  }

  out.push("## From the turn's end to the listener (ms)\n");
  out.push(
    "For codex exec, the turn's end is the moment the session runner read `turn.completed` from exec's output; under herdr-core, the core's own time of the terminal state changing to done. A negative figure means the listener had the notify first.\n",
  );
  out.push(
    table(
      ["From", "To", "Runs", "p50 / p95 / max"],
      [
        ["exec printed turn.completed", "the listener", execEnds.map((end) => end.toListener)],
        ["exec printed turn.completed", "the notify process started", execEnds.flatMap((end) => (end.toStart === null ? [] : [end.toStart]))],
        ["herdr-core state done", "the listener", herdrEnds.map((end) => end.toListener)],
        ["herdr-core state done", "the notify process started", herdrEnds.flatMap((end) => (end.toStart === null ? [] : [end.toStart]))],
      ].map(([from, to, values]) => [from as string, to as string, String((values as number[]).length), stats(values as number[])]),
    ),
  );

  out.push("## Under herdr-core: what the terminal state says\n");
  out.push("Each run's root OSC 7501 states as herdr-core kept them, in order, with the kind of a blocked state; the turn counter goes up each time the state leaves working.\n");
  out.push(
    table(
      ["Run", "Scenario", "States, in order", "App", "Turns", "Reported", "Other records (start-up dialogs)", "How it ended"],
      runs
        .filter((run) => run.host === "herdr-core")
        .map((run) => {
          const seen = seenOf(run.run);
          const states: string[] = [];
          for (const one of seen) {
            const word = one.status === null ? "none" : one.status_kind ? `${one.status} (${one.status_kind})` : one.status;
            if (states[states.length - 1] !== word) states.push(word);
          }
          const lastSeen = seen[seen.length - 1];
          const records = [...new Set(seen.flatMap((one) => one.records.map((record) => `${record.id}: ${record.status ?? "–"}${record.kind ? ` (${record.kind})` : ""}`)))];
          return [
            run.run,
            run.scenario,
            states.join(" → ") || "nothing read",
            [...new Set(seen.flatMap((one) => (one.app === null ? [] : [one.app])))].join(", ") || "–",
            String(Math.max(0, ...seen.map((one) => one.turn ?? 0))),
            seen.some((one) => one.reported === true) ? "yes" : "no",
            records.join("; ") || "none",
            lastSeen === undefined ? "–" : lastSeen.live ? "still live" : `exit ${lastSeen.exit_code ?? "–"}, signal ${lastSeen.signal ?? "–"}`,
          ];
        }),
    ),
  );

  out.push("## The wait for the person\n");
  out.push(
    table(
      ["Run", "Shown as blocked", "Kind", "Held (s)", "notify during the wait", "notify in the run"],
      waits.map((wait) => [
        wait.run.run,
        wait.blocked ? "yes" : "no",
        wait.kind ?? "–",
        wait.heldSeconds === null ? "–" : wait.heldSeconds.toFixed(1),
        String(wait.during),
        String(wait.receipts),
      ]),
    ),
  );
  out.push(
    waits.length === 0
      ? "No approval run was made.\n"
      : `notify reported the wait in ${waits.filter((wait) => wait.during > 0).length} of ${waits.length} runs; herdr-core's terminal state showed it in ${waits.filter((wait) => wait.blocked).length} of ${waits.length}. Where nothing reports it, the app shows "Codex · not reported" for the wait.\n`,
  );

  out.push("## Turns that do not complete\n");
  out.push(
    table(
      ["Run", "Scenario", "Exit", "Ended by", "What exec printed last", "notify"],
      runs
        .filter((run) => run.scenario === "sigint" || run.scenario === "api-error")
        .map((run) => {
          const types = eventsOf(run.run).flatMap((event) => (event.type === null ? [] : [event.type]));
          return [run.run, run.scenario, String(run.exit ?? "–"), run.ended_by, types[types.length - 1] ?? "nothing", String(receiptsOf(run.run).length)];
        }),
    ),
  );

  out.push("## Codex's home, by hash\n");
  out.push("Names deeper than the top of the folder show only the folder at the top and the extension. Hashes are SHA-256.\n");
  out.push(
    table(
      ["Snapshot", "Folder", "Files", "Settings files"],
      snapshots.map((snapshot) => [snapshot.label, snapshot.home, String(snapshot.files.length), String(snapshot.files.filter((file) => file.class === "settings").length)]),
    ),
  );
  {
    const names = [...new Set(phaseChanges.flatMap((phase) => phase.changes.map((change) => `${change.class}\u0000${change.name}`)))].sort();
    out.push(
      table(
        ["Name", "Class", ...phaseChanges.map((phase) => phase.label)],
        names.map((key) => {
          const [fileClass = "", name = ""] = key.split("\u0000");
          return [
            `\`${name}\``,
            fileClass,
            ...phaseChanges.map((phase) =>
              !phase.measured
                ? "not run"
                : counted(phase.changes.filter((change) => change.name === name && change.class === fileClass).map((change) => change.change)) || "–",
            ),
          ];
        }),
      ),
    );
  }
  if (first !== undefined) {
    out.push("Each settings file before the first session, with its hash:\n");
    out.push(
      table(
        ["Name", "SHA-256 before", "SHA-256 after"],
        first.files
          .filter((file) => file.class === "settings")
          .map((file) => [`\`${file.name}\``, file.sha256 ?? file.type, last?.files.find((one) => one.path_sha256 === file.path_sha256)?.sha256 ?? "gone"]),
      ),
    );
  }

  out.push("## The person's own notify\n");
  if (own === null) out.push("Not read.\n");
  else if (own.config !== "present") out.push(`config.toml: ${String(own.config)}.\n`);
  else if (own.notify !== "set") out.push("config.toml sets no notify program.\n");
  else
    out.push(
      `config.toml sets a notify program, \`${String(own.program)}\` with ${String(own.arguments)} arguments: in the runs given -c notify, the proof's program ran in its place, and it ran as usual in the others.\n`,
    );

  out.push("## The notify program on its own (self-test, no Codex)\n");
  out.push(
    table(
      ["Case", "Tries", "Exit 0", "Printed nothing", "Wall ms p50 / p95 / max"],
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

  out.push("## The listener stopped\n");
  {
    const stopped = ofScenario("stopped");
    const seconds = (these: Run[]): number[] => these.flatMap((run) => (run.seconds === null ? [] : [run.seconds]));
    out.push(
      table(
        ["Runs", "Listener", "Exit 0", "Turn completed", "Seconds p50 / p95 / max"],
        [
          [execRuns, "on"],
          [stopped, "stopped"],
        ].map(([these, state]) => {
          const list = these as Run[];
          return [
            String(list.length),
            state as string,
            String(list.filter((run) => run.exit === 0).length),
            String(list.filter((run) => eventsOf(run.run).some((event) => event.type === "turn.completed")).length),
            stats(seconds(list), whole),
          ];
        }),
      ),
    );
  }

  const met = verdicts.filter(([, verdict]) => verdict === "met").length;
  const notMet = verdicts.filter(([, verdict]) => verdict === "not met").length;
  const summary = `codex-proof: ${meta.commit ?? "?"} Codex ${meta.codex_version ?? "?"}, ${runs.length} runs (${runs.filter((run) => run.host === "herdr-core").length} under herdr-core), thresholds met ${met}, not met ${notMet}, not measured ${verdicts.length - met - notMet}`;
  return { markdown: out.join("\n"), summary };
}

if (import.meta.main) {
  const at = process.argv.indexOf("--results");
  const results = at >= 0 ? process.argv[at + 1] : undefined;
  if (process.argv[2] !== "report" || results === undefined) {
    console.error("usage: bun analyze.ts report --results <folder>");
    process.exit(64);
  }
  const { markdown, summary } = report(results);
  writeFileSync(join(results, "report.md"), markdown);
  console.log(summary);
}
