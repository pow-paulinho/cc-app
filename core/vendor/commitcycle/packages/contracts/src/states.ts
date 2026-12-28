/**
 * The task states — THE one list (audit 2026-10-23, finding 4).
 *
 * The five states plus Canceled are the data model (D-14), enforced by the
 * database's CHECK constraint, and there is no API to add to them (E21). The
 * board kept the list in `apps/api/src/store.ts`, and other layers typed their
 * own; a state spelled differently in one of them is a task that layer can
 * never see. It lives here, beside the other rules every layer imports, and
 * the board re-exports it as `STATES`.
 *
 * Order is the gate's walk: Triage → Todo → In Progress → In Review → Done,
 * with Canceled off the ladder at the end.
 */
export const TASK_STATES = ['Triage', 'Todo', 'In Progress', 'In Review', 'Done', 'Canceled'] as const;

export type TaskState = (typeof TASK_STATES)[number];
