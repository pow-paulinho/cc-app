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
// What it leaves out: the owner's approvals and a plan's holds at the gate, the closing gate
// (a move to Done is refused with 405: the core sends none), and a race between two moves.
// Whoever paired the key is who moves it, or `machine:stub` when nobody the board knows did.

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

/**
 * The answer to a move of a task: `rest` is the path under the board, split. Null for a path
 * that is not one of the two, which the stub refuses as it refuses every other write.
 */
export function stubMove(facts: BoardFacts, rest: string[], text: string | undefined, now: number): Queued | null {
  const id = rest[1] ?? "";
  const isTransition = rest.length === 3 && rest[0] === "tasks" && rest[2] === "transition";
  const isRenewal = rest.length === 4 && rest[0] === "tasks" && rest[2] === "grant" && rest[3] === "renew";
  if (!isTransition && !isRenewal) return null;
  let body: Record<string, unknown> = {};
  // routes.ts:346-361: an empty body is empty, a malformed one refused.
  if (text !== undefined && text.trim() !== "") {
    try {
      const parsed: unknown = JSON.parse(text);
      body = typeof parsed === "object" && parsed !== null ? (parsed as Record<string, unknown>) : {};
    } catch {
      return { status: 400, body: { error: "body must be JSON" } };
    }
  }
  // CC-38's task.todo is stub-board.ts's to answer: a move to Todo is this file's only as a pause.
  if (isTransition && body.to === "Todo" && facts.tasks.find((task) => task.id === id)?.state !== "In Progress") return null;
  const actor = facts.pairer ?? "machine:stub";
  const at = new Date(now).toISOString();
  return isRenewal ? renew(facts, id, actor, now) : transition(facts, id, body, actor, at, now);
}

function transition(facts: BoardFacts, id: string, body: Record<string, unknown>, actor: string, at: string, now: number): Queued {
  const to = typeof body.to === "string" ? body.to : "";
  if (!to) return { status: 400, body: { error: '"to" is required' } };
  const task = facts.tasks.find((candidate) => candidate.id === id);
  if (!task) return fail(422, "task", `No task ${id}.`);
  const legal = TRANSITIONS[task.state] ?? [];
  if (!legal.includes(to)) {
    return fail(
      422,
      "state",
      legal.length ? `A task in "${task.state}" can only move to ${legal.join(" or ")} — not ${to}.` : `"${task.state}" is final. Nothing moves out of it.`,
    );
  }
  if (to === "Done") return { status: 405, body: { error: "method not allowed" } };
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
