// The moves of a task the core sends (CC-40), as the stub board answers them from a machine
// key on a board with accounts, as of pow/commitcycle@21aeb12:
//
//   POST tasks/<id>/transition   routes/tasks.ts:376-483 and the gate, gate.ts:528-760: the
//                                legal edges (rules.ts, TRANSITIONS), a reason where one is
//                                required, the spec and the branch on the way into In Progress,
//                                the grant issued there and handed back on the way out, a
//                                hand-in's note kept. Every refusal in the gate's own words.
//   POST tasks/<id>/grant/renew  routes/tasks.ts:506-546 and renewGrant, gate.ts:963-1072: only
//                                on a board with one member, only for work In Progress that
//                                holds a grant.
//
// What it leaves out: the owner's approvals and a plan's holds at the gate, and a race between
// two moves. A move to Done by transition is refused with 405: the core closes by the close.
// Whoever paired the key is who moves it, or `machine:stub` when nobody the board knows did.
//
// CC-74: a move with a person's session is theirs, in their name, as the board takes it from
// the console. And a cancel of a task on a plan's item that the rest of the item would stand
// for without it is a person's: from a machine key the gate refuses it with 403 about `plan`,
// before anything changes (gate.ts:543-548, plans.ts:803-812, `provedWithout`), on the plan's
// view the stub holds, each task on the item in the state the stub holds it in now.
//
// And a reviewer's two, which the board takes only from a person's session (CC-37), and which
// stubReview answers in the person's name:
//
//   PUT tasks/<id>/criteria/<n>  routes/tasks.ts:663-690: the criterion at its place from 1,
//                                checked, or checked no more.
//   POST tasks/<id>/close        routes/tasks.ts:124-260 and the closing gate, gate.ts:420-520
//                                and packages/contracts closing.ts:300-362: a pull request still
//                                open, no merge GitHub confirmed (a row the stub holds as
//                                verified), no recorded diff, the evidence a quality gate asks
//                                for, and files of the diff with no mutation event while others
//                                have one, which an override of at least four words lets through,
//                                recorded as an override signed with the person's address.
//
// What it leaves out of the close: the zones' checks, asking GitHub for a merge, reading a
// diff from GitHub, and a hand-in's count of its files.

import { type BoardFacts, type Queued, stubEvent, stubGrant, stubNote, type StubTask } from "./stub-board.ts";

/** rules.ts, TRANSITIONS. */
const TRANSITIONS: Record<string, string[]> = {
  Triage: ["Todo", "Canceled"],
  Todo: ["In Progress", "Canceled"],
  "In Progress": ["In Review", "Todo", "Canceled"],
  "In Review": ["Done", "In Progress"],
  Done: [],
  Canceled: [],
};
/** gate.ts:184, REASON_REQUIRED. */
const REASON_REQUIRED: [string, string][] = [
  ["Triage", "Canceled"],
  ["Todo", "Canceled"],
  ["In Progress", "Canceled"],
  ["In Review", "In Progress"],
  ["In Progress", "Todo"],
];
/** gate.ts:208, GRANT_LINE. */
const GRANT_LINE = /grant\s+(sha256\s*=|issued\s+for\b)/i;
/** The gate's default grant: eight hours. */
const GRANT_MS = 8 * 3_600_000;

/** solo.ts:58-68, `notSoloMessage`, for a board that counts its members. */
export function notSoloFor(members: number, act: string): string {
  return (
    `This board has ${members} members, so ${act} is not the way through here — there is somebody to ask, ` +
    "and cross-person approval is exactly what a board with more than one human is for (D-44). " +
    'The ordinary path still works: `cycle pause <task> --reason "..."` hands the grant back and ' +
    "`cycle start <task>` re-earns it at the gate."
  );
}

/** gate.ts:330, `branchSlug`. */
export function branchSlug(title: string): string {
  return title
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "")
    .slice(0, 40);
}

/** gate.ts:243, `isGitBranchName`. */
function isGitBranchName(name: string): boolean {
  if (!name || name.length > 255 || name === "@") return false;
  if (/[\x00-\x20\x7f~^:?*[\\]/.test(name)) return false;
  if (name.includes("..") || name.includes("@{") || name.includes("//")) return false;
  if (name.startsWith("/") || name.startsWith("-") || name.endsWith("/") || name.endsWith(".")) return false;
  return name.split("/").every((part) => !part.startsWith(".") && !part.endsWith(".lock"));
}

/** packages/contracts branch.ts, `taskIdFromBranch`. */
function taskIdFromBranch(branch: string): string | null {
  return /^(?:task|spike|fix|feat)\/([A-Z]+-\d+)(?:[-/]|$)/.exec(branch)?.[1] ?? null;
}

/** rules.ts:81, `validateSpec`. */
function specFailures(task: StubTask): { field: string; message: string }[] {
  const failures: { field: string; message: string }[] = [];
  if (!task.goal?.trim()) failures.push({ field: "goal", message: "Say what this should do. One sentence is enough." });
  if (!task.non_goals?.trim()) {
    failures.push({
      field: "non_goals",
      message:
        "Say what this must NOT do. This is the field that prevents most accidents — " +
        "name the tempting adjacent change that is out of scope.",
    });
  }
  if (task.acceptance_criteria.length === 0) {
    failures.push({ field: "acceptance_criteria", message: "Say how anyone would know this worked. It becomes the checklist at review." });
  }
  return failures;
}

const fail = (status: number, field: string, message: string): Queued => ({ status, body: { ok: false, failures: [{ field, message }] } });

/** routes.ts:346-361: an empty body is empty, a malformed one null. */
function bodyOf(text: string | undefined): Record<string, unknown> | null {
  if (text === undefined || text.trim() === "") return {};
  try {
    const parsed: unknown = JSON.parse(text);
    return typeof parsed === "object" && parsed !== null ? (parsed as Record<string, unknown>) : {};
  } catch {
    return null;
  }
}

/** The sentence the gate refuses a move off its edges with. */
function illegal(state: string, to: string): Queued {
  const legal = TRANSITIONS[state] ?? [];
  return fail(422, "state", legal.length ? `A task in "${state}" can only move to ${legal.join(" or ")} — not ${to}.` : `"${state}" is final. Nothing moves out of it.`);
}

/**
 * The answer to a move of a task: `rest` is the path under the board, split. Null for a path
 * that is not one of the two, which the stub refuses as it refuses every other write.
 */
export function stubMove(facts: BoardFacts, rest: string[], text: string | undefined, now: number, person: string | null = null): Queued | null {
  const id = rest[1] ?? "";
  const isTransition = rest.length === 3 && rest[0] === "tasks" && rest[2] === "transition";
  const isRenewal = rest.length === 4 && rest[0] === "tasks" && rest[2] === "grant" && rest[3] === "renew";
  if (!isTransition && !isRenewal) return null;
  const body = bodyOf(text);
  if (body === null) return { status: 400, body: { error: "body must be JSON" } };
  // CC-38's task.todo is stub-board.ts's to answer: a move to Todo is this file's only as a pause.
  if (isTransition && body.to === "Todo" && facts.tasks.find((task) => task.id === id)?.state !== "In Progress") return null;
  const actor = person ?? facts.pairer ?? "machine:stub";
  const at = new Date(now).toISOString();
  return isRenewal ? renew(facts, id, actor, now) : transition(facts, id, body, actor, at, now, person !== null);
}

function transition(
  facts: BoardFacts,
  id: string,
  body: Record<string, unknown>,
  actor: string,
  at: string,
  now: number,
  byPerson = false,
): Queued {
  const to = typeof body.to === "string" ? body.to : "";
  if (!to) return { status: 400, body: { error: '"to" is required' } };
  const task = facts.tasks.find((candidate) => candidate.id === id);
  if (!task) return fail(422, "task", `No task ${id}.`);
  if (!(TRANSITIONS[task.state] ?? []).includes(to)) return illegal(task.state, to);
  if (to === "Done") return { status: 405, body: { error: "method not allowed" } };
  // CC-74: an agent cannot make the rest of an item's work stand for it by canceling a task on it.
  if (to === "Canceled" && !byPerson && task.plan_id && task.plan_item) {
    const refused = provedWithout(facts, task);
    if (refused) return fail(403, "plan", refused);
  }
  const reason = typeof body.reason === "string" ? body.reason.trim() : "";
  if (REASON_REQUIRED.some(([from, dest]) => from === task.state && dest === to) && !reason) {
    return fail(
      422,
      "reason",
      to === "Canceled"
        ? "Say why this is being dropped. One line. It is the only thing anyone will find later when they ask what happened to it."
        : "Say what has to change before this can pass review. Sending work back without a reason is how a task bounces twice.",
    );
  }
  if (task.state === "In Review" && to === "In Progress" && GRANT_LINE.test(reason)) {
    return fail(
      422,
      "reason",
      'A send-back reason may not quote the grant line ("grant sha256=" or "grant issued for"). It is recorded on the same line ' +
        "as the grant this re-issues, and the enforcing gate reads the first one it finds. Say what has to change in other words.",
    );
  }
  const from = task.state;

  if (to === "In Progress") {
    const failures = specFailures(task);
    if (failures.length) return { status: 422, body: { ok: false, failures } };
    const asked = typeof body.branch === "string" && body.branch ? body.branch : undefined;
    const branch = asked ?? task.branch ?? `${task.mode === "spike" ? "spike" : "task"}/${task.id}-${branchSlug(task.title)}`;
    if (!isGitBranchName(branch)) {
      return fail(
        422,
        "branch",
        `"${branch.slice(0, 80)}" is not a branch name git would accept (no spaces, control characters, ` +
          '~ ^ : ? * [ \\, "..", "@{" or ".lock" parts). Pass the branch the work is on — or none, and the gate derives it.',
      );
    }
    const embedded = taskIdFromBranch(branch);
    if (embedded && embedded !== task.id) {
      return fail(
        422,
        "branch",
        `The branch "${branch}" names ${embedded}, and this transition is for ${task.id}. ` +
          "Every layer resolves the task from the branch, so a grant minted here would bind the wrong one. " +
          "Pass the branch that names this task — or none, and the gate derives it.",
      );
    }
    const expires = new Date(now + GRANT_MS).toISOString();
    const holder = typeof body.holder_path === "string" && body.holder_path ? { path: body.holder_path, branch } : undefined;
    const grant = stubGrant(`${task.tenant_id}/${task.repo_id}`, {
      task_id: task.id,
      branch,
      mode: task.mode,
      zones: task.affected_zones.map((zone) => ({ id: zone.id, mode: zone.mode })),
      issued_at: at,
      expires,
      issued_by: actor,
      ...(holder ? { holder } : {}),
    });
    facts.grants.set(task.id, grant);
    task.state = to;
    task.branch = branch;
    task.updated_at = at;
    facts.events.push(
      stubEvent({
        task_id: task.id,
        t: at,
        type: "gate_passed",
        actor,
        reason: [`${from} → In Progress`, from === "In Review" ? `sent back: ${reason}` : null, `grant issued for ${branch}, expires ${expires}`]
          .filter(Boolean)
          .join(" — "),
      }),
    );
    return { body: { ok: true, task: { ...task }, grant: { ...grant } } };
  }

  const abandoned = from === "In Progress" && (to === "Canceled" || to === "Todo") && task.branch;
  if (from === "In Progress") facts.grants.delete(task.id);
  task.state = to;
  task.updated_at = at;
  facts.events.push(
    stubEvent({
      task_id: task.id,
      t: at,
      type: to === "Canceled" ? "canceled" : "transition",
      actor,
      reason: [`${from} → ${to}`, reason || null, abandoned ? `work left on ${task.branch}, grant revoked` : null].filter(Boolean).join(" — "),
    }),
  );
  // routes/tasks.ts:451-456: a hand-in's note, kept once the gate said yes.
  const note = typeof body.note === "string" ? body.note.trim().slice(0, 20_000) : "";
  if (note && to === "In Review") facts.notes.push(stubNote({ task_id: task.id, body: note, at, author: actor }));
  const answer: Record<string, unknown> = { ok: true, task: { ...task } };
  if (typeof body.note === "string" && body.note.trim()) answer.note_kept = to === "In Review";
  return { body: { ...answer, solo: facts.members === 1, members: facts.members } };
}

/** search-text.ts:51, `clip`. */
function clip(text: string, max: number): string {
  const t = text.replace(/\s+/g, " ").trim();
  return t.length <= max ? t : `${t.slice(0, max - 1)}…`;
}

/**
 * plans.ts:803-812, `provedWithout`: the sentence a machine's cancel of `task` meets when the
 * rest of its item would stand for the item without it, or null. On the plan's view the stub
 * holds (facts.planViews), each task on the item in the state the stub holds it in now.
 */
export function provedWithout(facts: BoardFacts, task: StubTask): string | null {
  const view = facts.planViews.get(task.plan_id ?? "");
  const list = (value: unknown) => (Array.isArray(value) ? (value as Record<string, unknown>[]) : []);
  const item = list(view?.phases)
    .flatMap((phase) => list(phase.items))
    .find((candidate) => candidate.key === task.plan_item);
  if (!item) return null;
  const on = list(item.tasks).map((entry) => ({
    id: String(entry.task_id),
    state: facts.tasks.find((held) => held.id === entry.task_id)?.state ?? String(entry.state),
    current: entry.current === true,
  }));
  const mine = on.find((entry) => entry.id === task.id);
  if (!mine || mine.state === "Canceled" || item.state === "proved") return null;
  const others = on.filter((entry) => entry !== mine && entry.state !== "Canceled");
  const stands = (entry: (typeof on)[number]) => entry.current && (entry.state === "In Review" || entry.state === "Done");
  if (!others.length || !others.every(stands)) return null;
  return (
    `${String(item.ref)} ("${clip(String(item.text ?? ""), 80)}") is not proved, and without ${task.id} it would stand on ${others.map((entry) => entry.id).join(", ")} alone. ` +
    `Taking ${task.id} off the item or canceling it says that work satisfies the item as it reads now: a person decides that, not an agent.`
  );
}

function renew(facts: BoardFacts, id: string, actor: string, now: number): Queued {
  if (facts.members !== 1) return fail(422, "members", notSoloFor(facts.members, "renewing a grant in place"));
  const task = facts.tasks.find((candidate) => candidate.id === id);
  if (!task) return fail(422, "task", `No task ${id}.`);
  if (task.state !== "In Progress") {
    return fail(
      422,
      "state",
      `${id} is in "${task.state}", and only work that is running holds a grant to renew. ` +
        "Every way out of In Progress hands the grant back, so there is nothing here to extend — " +
        `start it again with \`cycle start ${id}\`, which re-runs the whole gate.`,
    );
  }
  const held = facts.grants.get(id);
  if (!held) {
    return fail(
      422,
      "grant",
      `${id} is In Progress but this board holds no grant for it, so there is nothing to re-issue. ` +
        "That is a board and a repository that disagree — `cycle doctor` reports it, and " +
        `\`cycle pause ${id} --reason "..."\` followed by \`cycle start ${id}\` settles it at the gate.`,
    );
  }
  const expires = new Date(now + GRANT_MS).toISOString();
  const renewed = { ...held, expires };
  facts.grants.set(id, renewed);
  facts.events.push(
    stubEvent({
      task_id: id,
      t: new Date(now).toISOString(),
      type: "gate_passed",
      actor,
      reason: `grant renewed — was ${held.expires}, now ${expires} — zones unchanged from issue: ${held.zones.map((z) => `${z.id}:${z.mode}`).join(",") || "none"}`,
    }),
  );
  return { body: { ok: true, grant: { ...renewed }, previous: held.expires, task: { ...task } } };
}

/**
 * The answer to a reviewer's check or close: `person` is the address of the person whose
 * session the request carried, null for a machine key, which the board refuses both. Null for
 * a path that is not one of the two.
 */
export function stubReview(
  facts: BoardFacts,
  method: string,
  rest: string[],
  text: string | undefined,
  person: string | null,
  now: number,
): Queued | null {
  const isCheck = method === "PUT" && rest.length === 4 && rest[0] === "tasks" && rest[2] === "criteria";
  const isClose = method === "POST" && rest.length === 3 && rest[0] === "tasks" && rest[2] === "close";
  if (!isCheck && !isClose) return null;
  const body = bodyOf(text);
  if (body === null) return { status: 400, body: { error: "body must be JSON" } };
  if (person === null) {
    return { status: 403, body: { error: isCheck ? "Checking a criterion is a reviewer’s act — sign in to do it." : "Closing is a reviewer’s act — sign in to do it." } };
  }
  const task = facts.tasks.find((candidate) => candidate.id === rest[1]);
  if (!task) return { status: 404, body: { error: "no such task" } };
  const at = new Date(now).toISOString();
  return isCheck ? check(facts, task, rest[3] ?? "", body, person, at) : close(facts, task, body, person, at);
}

function check(facts: BoardFacts, task: StubTask, place: string, body: Record<string, unknown>, person: string, at: string): Queued {
  const n = Number(place);
  const count = task.acceptance_criteria.length;
  if (!Number.isInteger(n) || n < 1 || n > count) {
    return { status: 404, body: { error: `criterion ${place} does not exist on ${task.id} (it has ${count})` } };
  }
  const held = facts.checks.findIndex((check) => check.task_id === task.id && check.idx === n - 1);
  if (held !== -1) facts.checks.splice(held, 1);
  // Checked unless it says false: routes/tasks.ts:677.
  if (body.checked !== false) facts.checks.push({ task_id: task.id, idx: n - 1, checked_by: person, checked_at: at, text_hash: null });
  return { body: { ok: true, checks: facts.checks.filter((check) => check.task_id === task.id).map((check) => ({ ...check })) } };
}

function close(facts: BoardFacts, task: StubTask, body: Record<string, unknown>, person: string, at: string): Queued {
  const id = task.id;
  const prs = facts.prs.filter((pr) => pr.task_id === id);
  const open = prs.filter((pr) => pr.state === "OPEN" || pr.state === "DRAFT");
  if (open.length) {
    return fail(422, "prs", `${open.map((pr) => `#${pr.number}`).join(", ")} ${open.length === 1 ? "is" : "are"} still open. Merge before closing.`);
  }
  if (!prs.some((pr) => pr.state === "MERGED" && pr.verified)) {
    return fail(
      422,
      "prs",
      `${id} has no merge GitHub confirmed on the board${prs.some((pr) => pr.state === "MERGED") ? " (a merge was reported, not verified)" : ""}. ` +
        `Close it from the branch with \`cycle verify ${id} --close\`, which checks the branch is in main.`,
    );
  }
  // The latest hand-in's recorded diff.
  const git = facts.files.filter((file) => file.task_id === id && file.source === "git");
  const handedIn = git.reduce((latest, file) => (file.recorded_at > latest ? file.recorded_at : latest), "");
  const files = git.filter((file) => file.recorded_at === handedIn);
  if (!files.length) {
    return fail(
      422,
      "manifest",
      `${id} has no diff on the board, and the board cannot read its pull requests from GitHub (no registered repository or no App). ` +
        `Close it from the branch with \`cycle verify ${id} --close\`.`,
    );
  }
  let override: { by: string; reason: string } | undefined;
  if (body.override !== undefined) {
    const given = typeof body.override === "object" && body.override !== null ? (body.override as Record<string, unknown>).reason : undefined;
    const reason = typeof given === "string" ? given.trim() : "";
    if (reason.split(/\s+/).filter(Boolean).length < 4) {
      return { status: 400, body: { error: '"override.reason" is required: at least four words a reader of the record can weigh' } };
    }
    override = { by: person, reason: reason.slice(0, 1000) };
  }
  const evidence = (Array.isArray(body.evidence) ? body.evidence : [body.evidence]).filter(
    (value): value is string => typeof value === "string" && /^https?:\/\//.test(value.trim()),
  );
  if (!(TRANSITIONS[task.state] ?? []).includes("Done")) return illegal(task.state, "Done");

  // The closing gate, as much of it as the stub holds.
  const failures: { field: string; message: string }[] = [];
  const warnings: { field: string; message: string }[] = [];
  if (task.quality_gate && task.quality_gate !== "none" && evidence.length === 0) {
    failures.push({
      field: "evidence",
      message: `This task's quality gate is "${task.quality_gate}" and nothing has been attached. A URL to the preview, or a capture. Three fields, not a report.`,
    });
  }
  // closing.ts:153-193: watched when the hook saw a tool mutate a file of this task.
  const isMutation = (event: { type: string; path: string | null }) => event.type === "mutation" && !!event.path;
  const watched = facts.events.some((event) => event.task_id === id && isMutation(event) && event.tool);
  const mutated = watched
    ? [
        ...new Set(
          facts.events
            .filter((event) => isMutation(event) && (event.task_id === id || files.some((file) => file.path === event.path)))
            .map((event) => event.path as string),
        ),
      ]
    : [];
  const unrecorded = files.filter((file) => !/^d/i.test(file.status) && !mutated.includes(file.path)).map((file) => file.path);
  if (unrecorded.length) {
    const list = `${unrecorded.slice(0, 3).join(", ")}${unrecorded.length > 3 ? ` and ${unrecorded.length - 3} more` : ""}`;
    if (mutated.length === 0) {
      warnings.push({
        field: "events",
        message:
          `Nothing observed this work: ${unrecorded.length} changed file(s) and no mutation events at all (${list}). ` +
          "That is what a hand-edited task looks like — but it is also what a task run with the hook switched off looks like, and from here they are the same.",
      });
    } else {
      const detail = `${unrecorded.length} changed file(s) have no mutation event, but ${mutated.length} other(s) do: ${list}. The hook was running and these files avoided it.`;
      if (override) warnings.push({ field: "events", message: `${detail} Overridden by ${override.by}: ${override.reason}` });
      else failures.push({ field: "events", message: detail });
    }
  }
  if (failures.length) return { status: 422, body: { ok: false, failures } };

  for (const warning of warnings) facts.events.push(stubEvent({ task_id: id, t: at, type: "close", actor: person, reason: `warning — ${warning.message}` }));
  if (override) facts.events.push(stubEvent({ task_id: id, t: at, type: "close", actor: override.by, reason: `override — ${override.reason}` }));
  facts.events.push(stubEvent({ task_id: id, t: at, type: "close", actor: person, reason: "In Review → Done" }));
  task.state = "Done";
  task.updated_at = at;
  const audit =
    `# ${id} — audit record\n\nClosed by ${person} against the hand-in's recorded diff, with ${evidence.length} link(s) of evidence.` +
    (override ? `\n\n## Overrides\n\n- ${override.by}: ${override.reason}` : "");
  facts.audits.push({ task_id: id, closed_at: at, closed_by: person, body: audit });
  return { body: { ok: true, task: { ...task }, audit, guard_rendered: false, audit_stored: true, ...(warnings.length ? { warnings } : {}) } };
}
