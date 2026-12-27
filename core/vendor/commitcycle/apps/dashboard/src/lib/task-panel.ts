// An excerpt of the console's apps/dashboard/src/lib/task-panel.ts (CC-85): the function that
// counts a task's spec for the gate, the "Spec for the gate: n/5" of the console's task panel,
// line for line as the console has it at the commit ../../../../PROVENANCE.json names. The rest
// of the file is the console's panel, which the core has no use for.
//
// One line is not the console's: the import of Task just below, which names the copy of the
// board's store.ts by its path here, not as the console imports it, from '@commitcycle/api'.
// core/test/board/vendor.test.ts holds the block after it to the hash PROVENANCE.json records of
// those lines of the console's file, and this whole file to its own.

import type { Task } from '../../../api/src/store.ts';

// task-panel.ts lines 200-209:
/** The five answers the gate reads; risky areas always count (none is an answer). */
export function specScoreOf(task: Task, gaps: ReadonlySet<string>): number {
  return [
    !gaps.has('goal'),
    !gaps.has('non_goals'),
    true,
    !gaps.has('acceptance_criteria'),
    Boolean(task.quality_gate),
  ].filter(Boolean).length;
}
