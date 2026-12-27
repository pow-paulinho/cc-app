import CCBoardView
import CCStudioModel
import Foundation

// CC-72: the pages a list turned past its first shows: a plan longer than a page, at its second.

extension PageFixtures {
    /// The page of `kind` its list's second page shows, read as the content state is: a plan's
    /// second page of phases and items.
    static func nextPage(_ address: PageAddress, kind: Kind) -> PageView.Snapshot {
        var read = snapshot(address, kind: kind, facts: .content)
        if kind == .plan { read.plan = nextPagePlan() }
        return read
    }

    /// P-1 with seventy-five items, at its second page: the first held the reader's twenty, the
    /// studio's thirty and the first ten of the pages' twenty-five, so this one goes on from
    /// the pages' eleventh item, as the core pages a plan (core/src/board/page-view.ts,
    /// planPages).
    static func nextPagePlan() -> PageView.Plan {
        var plan = plan()
        let states: [PageView.ItemState] = [.proved, .inProgress, .inReview, .open]
        let items: [PageView.Item] = (11...25).map { item in
            let state = states[item % states.count]
            return PageView.Item(
                key: "pages-\(item)", ref: "P-1#\(30 + item)", text: "Page \(item) of the console inside the app, read-only", state: state,
                tasks: state == .open ? .init(rows: []) : .init(rows: [.init(taskId: "CC-\(100 + item)", title: "Page \(item) in the window", state: "In Progress")]))
        }
        let pages = PageView.Phase(
            key: "pages", heading: "Phase 3 · Every page", goal: "Each page of the console, drawn in the window.",
            exit: .init(rows: [.init(text: "Every list shows every row, a page at a time", hash: "5f0c8f1d2e3a4b5c6d7e8f9a0b1c2d3e")]),
            items: PageView.Rows(rows: items, leftOut: 10, from: 10))
        plan.counts = BoardView.PlanCounts(
            unfiled: 0, open: 15, inProgress: 12, inReview: 8, stale: 0, declared: 0, proved: 40, items: 75, unplanned: 1, holds: 1,
            proposals: 2)
        plan.currentPhase = "pages"
        plan.phases = PageView.Rows(rows: [pages], leftOut: 2)
        plan.itemPages = PageView.ItemPages(at: 1, of: 2, from: 60, items: 75)
        return plan
    }
}
