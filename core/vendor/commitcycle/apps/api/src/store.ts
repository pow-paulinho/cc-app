// An excerpt of the board's apps/api/src/store.ts (CC-85): the declarations of the types the
// board's rules.ts imports from it, line for line as the board has them at the commit
// ../../../PROVENANCE.json names, so that the copy of rules.ts beside this file type-checks in
// the core. The board's store.ts imports zod and the board's database, which the core has no
// use for: rules.ts imports only types from it, which bun erases, so nothing here runs.
//
// One line is not the board's: the import of TaskState just below, which names the copy of
// the board's contracts package by its path here, not by the package's name. Every block after
// it is the board's lines its comment names; core/test/board/vendor.test.ts holds each to the
// hash PROVENANCE.json records of those lines of the board's file, and this whole file to its
// own.

import type { TaskState } from '../../../packages/contracts/src/states.ts';

// store.ts lines 25-25:
export type { TaskState };

// store.ts lines 34-34:
export const PRIORITIES = ['urgent', 'high', 'medium', 'low', 'none'] as const;

// store.ts lines 40-40:
export type Priority = (typeof PRIORITIES)[number];

// store.ts lines 42-82:
export interface Task {
  id: string;
  tenant_id: string;
  repo_id: string;
  title: string;
  state: TaskState;
  goal: string | null;
  non_goals: string | null;
  affected_zones: Array<{ id: string; mode: 'read' | 'write' }>;
  acceptance_criteria: string[];
  /** The files the task expects to touch, declared at intake (CC-1155). A path ending in `/` is a folder. */
  expected_files?: string[];
  quality_gate: string;
  mode: 'standard' | 'spike';
  /** Advisory, both (D-45): zones enforce paths, topics advise disciplines.
   *  No gate logic reads these — they load playbooks, suggest gates, filter. */
  topics: string[];
  priority: Priority;
  /** Auto-triage's suggestion (CC-126), machine-authored JSON or null. Advice
   *  only: the gate never reads it, PUT cannot set it, scoping supersedes it. */
  triage_draft: string | null;
  branch: string | null;
  requested_by: string | null;
  owner: string | null;
  time_box: string | null;
  created_at: string;
  updated_at: string;
  /**
   * The work plan this task belongs to (CC-1388, D-68). Absent — not null —
   * on a task in no plan, so a board without plans answers byte-identically.
   * Written only through PUT /tasks/:id/plan and the plan routes, never through
   * the task-update path: a plan link moves proof, and proof is not a patch.
   */
  plan_id?: string;
  /** Its item's key in that plan; null is unplanned work inside the plan. */
  plan_item?: string | null;
  /** The hash of the item text this task answers to: it proves the CURRENT text only. */
  plan_item_hash?: string | null;
  /** A decision the plan's last change deferred to a person; start and renew refuse while it is set. */
  plan_hold?: string | null;
}

// store.ts lines 366-378:
export interface ZoneRecord {
  zone_id: string;
  name: string;
  risk: 'high' | 'medium' | 'low';
  owner: string;
  paths: string[];
  // The three the matcher actually branches on. It was `string`, which let the
  // interview's zone index take anything and pushed the mismatch to a cast at
  // the call site — a type that admits values the code cannot handle is worse
  // than no type.
  default_policy: 'deny' | 'read-only' | 'open';
  secrets: boolean;
}

// store.ts lines 417-430:
export interface AccessRequest {
  id: string;
  task_id: string;
  zone_id: string;
  mode: 'read' | 'write';
  reason: string;
  alternative: string;
  requested_by: string;
  state: 'pending' | 'approved' | 'denied';
  decided_by: string | null;
  decided_at: string | null;
  ttl_hours: number | null;
  created_at: string;
}
