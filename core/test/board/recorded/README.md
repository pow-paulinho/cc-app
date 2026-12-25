# Recorded board answers

Each file here is the body of one answer of `GET plans/<id>`, as the board gives it: the
plan's computed view and its revisions (pow/commitcycle `apps/api/src/routes/plans.ts`,
the route's `GET`). They were not written by hand. The board's own `planView`,
`normalizeBody`, `bodyHashes`, `diffPlans`, `impactOf`, `decide` and `proposalsFromHandIn`
(`apps/api/src/plans.ts` at 21aeb12) computed them from a plan, its tasks, their pull
requests and closes, the exit criteria a person checked and the proposals, so every field,
its shape and its words are the board's.

- `plan-draft.json`: P-7, a draft an agent made, at r2. The import put two tasks on its
  items without a person's confirmation (`unbound`), so finished work reads Stale; nobody
  checked an exit criterion; the plan and a phase name what they leave for later.
- `plan-active.json`: P-1, active at r3, its phases enforced. Phase 1 is complete, its
  exit criteria checked; phase 2 is the current one, one of its three exit criteria
  checked. r2 reworded an item whose work was Done (stale), and r3 removed one whose work
  was Todo, held (defer). Two proposals from a hand-in are open; three are decided. One
  task is unplanned work, and a canceled task is still on an item.
- `plan-closed.json`: P-2, closed as achieved, with the summary the person wrote; one item
  proved, one declared (its merge claimed, not verified by GitHub).

`core/protocol/fixtures/page.view/plan.result.json` is the page the core builds of
`plan-active.json`, and a test keeps the two in step.
