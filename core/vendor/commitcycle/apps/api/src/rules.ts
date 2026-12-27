/**
 * The gate's pure rules: which moves exist, whether a spec may start, whether a
 * high-risk zone has its owner's say-so, and the topic taxonomy a task declares
 * (CC-1381).
 *
 * Split out of gate.ts so the console can run the same rules without loading
 * what the rest of the gate needs. gate.ts imports the closing check, the grant
 * signer and the audit renderer, and through them zod and picomatch — about
 * 127 kB the board view never runs. Nothing here imports a value: every import
 * is a type, erased at build, so `@commitcycle/api/rules` costs only these
 * functions (test/rules-export.test.ts holds that). gate.ts re-exports the
 * rules and store.ts the topics, so no existing import changes, and there is
 * still one declaration of each.
 */
import type { AccessRequest, Task, TaskState, ZoneRecord } from './store.js';

/**
 * The legal moves. Written as data rather than conditionals so that the shape of
 * the machine is inspectable — and so adding a state means editing this table and
 * the CHECK constraint together, which is deliberately awkward.
 */
export const TRANSITIONS: Record<TaskState, TaskState[]> = {
  Triage: ['Todo', 'Canceled'],
  Todo: ['In Progress', 'Canceled'],
  // Todo is the pause (CC-133). Work stops for reasons that are neither
  // "finished" nor "abandoned" — a priority moved, an approval lapsed, the
  // person left — and without this edge the only honest options were to lie
  // (submit unfinished work) or to cancel real effort. So the task goes back
  // to the state it was in before the gate, keeps its branch, and gives up its
  // grant. Access is re-earned on the way in, never remembered: the checks
  // re-run when it starts again, which is the same rule the rejection path
  // already lives by.
  'In Progress': ['In Review', 'Todo', 'Canceled'],
  // Rejection sends work back rather than stranding it — without this, a task
  // that fails review has nowhere to go and sits in In Review forever (D-14).
  //
  // No Canceled here, and that is the plan's rule (T5.7), not an omission: work
  // under review is somebody's finished effort, and dropping it from here would
  // skip the reviewer ever saying what was wrong with it. The path out is back
  // through In Progress — reject with a reason first, then cancel if it is truly
  // dead. This edge existed by mistake until CC-34 removed it.
  'In Review': ['Done', 'In Progress'],
  Done: [],
  Canceled: [],
};

/** D-45's topic taxonomy. One list — the playbooks, the console checklist
 *  and the interview's suggestions all read this, never a private copy.
 *
 *  `enforcement` is the eleventh, added by CC-413's close under D-60: the
 *  declarable set widens only when a discipline playbook is born with cited
 *  content, in the close that seeds the file, and never by editing a list.
 *  `.zones/playbooks/enforcement.md` exists first; this line follows it.
 *  Declared here, in the side-effect-free rules module, since CC-1381: the
 *  console's scope form reads it without loading zod. store.ts re-exports it.
 *  The "never a private copy" claim is enforced since CC-457, not promised:
 *  the interview's declarable set, the console's checklist (re-exported by
 *  apps/dashboard/src/lib/board.ts) and the close's feed prose in mcp-http.ts
 *  all read this constant, and test/one-topic-list.test.ts fails when a
 *  literal copy appears in any source tree it sweeps. */
export const TOPICS = [
  'product', 'design', 'backend', 'db', 'frontend',
  'qa', 'security', 'release', 'docs', 'changelog',
  'enforcement',
] as const;

export interface GateFailure {
  field: string;
  message: string;
}

/**
 * Is the spec complete enough to start?
 *
 * E14 turns on this: a task missing "what it must not do" cannot start. That
 * field is here because it prevents most of the damage — it is the one that makes
 * someone think about the blast radius before an agent starts moving.
 *
 * Messages are written for the person who has to fix them, not for a log.
 */
export function validateSpec(task: Task): GateFailure[] {
  const failures: GateFailure[] = [];

  if (!task.goal?.trim()) {
    failures.push({ field: 'goal', message: 'Say what this should do. One sentence is enough.' });
  }
  if (!task.non_goals?.trim()) {
    failures.push({
      field: 'non_goals',
      message:
        'Say what this must NOT do. This is the field that prevents most accidents — ' +
        'name the tempting adjacent change that is out of scope.',
    });
  }
  if (!Array.isArray(task.acceptance_criteria) || task.acceptance_criteria.length === 0) {
    failures.push({
      field: 'acceptance_criteria',
      message: 'Say how anyone would know this worked. It becomes the checklist at review.',
    });
  }
  if (!Array.isArray(task.affected_zones)) {
    failures.push({ field: 'affected_zones', message: 'Declare which risky areas this touches, or declare none.' });
  }
  return failures;
}

/**
 * Has an approval outlived its TTL?
 *
 * `ttl_hours` was being stored and never read, which meant every approval was
 * effectively permanent — the opposite of the just-in-time access the whole
 * design rests on. A null TTL still means "until the task closes", because the
 * grant it feeds expires on its own; a number means it also expires on its own,
 * sooner, and the owner chose when.
 */
export function approvalExpired(a: AccessRequest, now: Date): boolean {
  if (a.ttl_hours == null || !a.decided_at) return false;
  const until = Date.parse(a.decided_at) + a.ttl_hours * 3_600_000;
  return Number.isFinite(until) && now.getTime() > until;
}

/**
 * High-risk zones need their owner's say-so before the grant opens them.
 *
 * An *approved* access request counts as that say-so, which is what makes the
 * escalation path land somewhere. Without one, the gate refuses and names the
 * owner — a block that does not say who can unblock it is a dead end — and,
 * since CC-586, the prefilled `cycle request-access` line that files the
 * request, because a block that names no command never turns into one.
 */
export function checkApprovals(
  task: Task,
  zones: ZoneRecord[],
  approvals: AccessRequest[],
  now: Date = new Date(),
): GateFailure[] {
  return checkZoneApprovals(task.id, task.affected_zones, zones, approvals, now, `${task.tenant_id}/${task.repo_id}`);
}

/**
 * The same rule, asked about an arbitrary list of zones rather than a task's
 * declaration (CC-667).
 *
 * Split out because the renewal below has to ask it about the zones the *grant*
 * holds, not the ones the task currently declares — `cycle scope` can widen the
 * declaration after the approval it was approved under, which is the same trap
 * CC-562 named for Layer 3. Two implementations of "does this still have its
 * owner's say-so" is two answers waiting to disagree, so there is one, and
 * `checkApprovals` is the task-shaped door onto it.
 */
export function checkZoneApprovals(
  taskId: string,
  wanted: ReadonlyArray<{ id: string; mode: string }>,
  zones: ZoneRecord[],
  approvals: AccessRequest[],
  now: Date = new Date(),
  /** `<tenant>/<repo>`, so a pending request can be found where it waits. */
  board?: string,
): GateFailure[] {
  const byId = new Map(zones.map((z) => [z.zone_id, z]));
  const failures: GateFailure[] = [];

  for (const declared of wanted) {
    const zone = byId.get(declared.id);
    if (!zone) {
      failures.push({
        field: 'affected_zones',
        message: `"${declared.id}" is not a zone in this repository. Run \`cycle sync\` if the zone map changed.`,
      });
      continue;
    }
    if (zone.risk !== 'high' || declared.mode !== 'write') continue;

    // Four conditions, and every one of them has been wrong at some point:
    //   task_id   an approval anywhere in the repo used to open the zone for
    //             every task, forever — the standing permission this replaces.
    //   mode      an approved READ must never satisfy a write (E5).
    //   state     denied and pending are not approved.
    //   TTL       an approval the owner time-boxed has to actually run out.
    const approved = approvals.some(
      (a) =>
        a.task_id === taskId &&
        a.zone_id === declared.id &&
        a.mode === 'write' &&
        a.state === 'approved' &&
        !approvalExpired(a, now),
    );
    if (!approved) {
      /* The block that turns into a request (CC-586). This refusal used to
         stop at naming the owner, and the lived result was a dead end: no
         request was ever filed, and the owner's console sat on the empty state
         whose own copy warns about exactly that. It now ends with the
         ready-made command, prefilled with the task and zone it just refused,
         so the block becomes a request in one paste. Composed HERE and not in
         a renderer: the CLI, the console and the MCP all show the gate's words
         verbatim, and the gate is the one place the loop guarantees every
         high-risk task passes through. Never filed automatically — a silent
         request is a silent write. One command per refused zone, not a
         combined form: `cycle request-access` files exactly one zone per run
         (one --zone, one access-request row), so only a per-zone line is
         actually pasteable. */
      /* Unless it already is one (CC-764): then the refusal names the request
         that is waiting, and where its owner answers it, instead of sending
         the agent to file a duplicate. */
      const waiting = pendingRequest(approvals, taskId, declared.id);
      failures.push({
        field: 'affected_zones',
        message: waiting
          ? `"${zone.name}" is high risk and needs ${zone.owner} to approve write access before this can start. ` +
            `${waiting.id} already asks for it and is waiting on ${zone.owner} — do not file another. ` +
            `The owner answers it in the console, under Access requests${board ? ` on ${board}` : ''}.`
          : `"${zone.name}" is high risk and needs ${zone.owner} to approve write access before this can start. ` +
            `File the request: \`cycle request-access ${taskId} --zone ${declared.id} --mode write --reason "..." --alternative "..."\``,
      });
    }
  }
  return failures;
}

/**
 * The request already asking for this zone, while it waits on its owner (CC-764).
 *
 * Both refusals ended in "file the request", whether or not one was filed: on
 * kilo the gate kept refusing CC-759 with that command while REQ-1 sat pending,
 * and an agent that does what the refusal says files a duplicate the owner then
 * has to answer twice. Only a WRITE request counts, as it is the only one that
 * would satisfy the refusal once approved.
 */
export function pendingRequest(requests: AccessRequest[], taskId: string, zoneId: string): AccessRequest | undefined {
  return requests.find((a) =>
    a.task_id === taskId && a.zone_id === zoneId && a.mode === 'write' && a.state === 'pending');
}

/* ---- topic coherence (D-45 job 3, CC-119) --------------------------------
   The advisory mapping: which check a discipline usually wants. One copy, here,
   for the close's warning (gate.ts, topicCoherence) and the console's scoping
   hint (apps/dashboard/src/lib/topics.ts). Advisory only: kept OUT of
   packages/contracts on purpose, because advice never joins the gate's law. */
export const SUGGESTED_GATE: Record<string, string> = {
  design: 'visual review',
  frontend: 'visual review',
  qa: 'regression suite',
  security: 'QA sign-off',
};

export const GATE_RANK: Record<string, number> = {
  'none': 0,
  'visual review': 1,
  'API contract check': 2,
  'regression suite': 3,
  'QA sign-off': 4,
};
