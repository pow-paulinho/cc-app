import CCBoardView
import CCStudioModel
import Foundation

// The task page complete (CC-73) with fixture data: pull requests the board's repository links
// and one it does not, the files on their second page and the related tasks a page at a time;
// the board's overlaps for a task in Todo; and a history paged back past its newest events. No
// text holds an address: the link test fails on one.

extension PageFixtures {
    /// The task page's states besides, after the others (CC-73).
    public static let completeTaskStateNames = ["linked-prs", "overlaps", "long-history"]

    /// A state of ``completeTaskStateNames``; nil for any other.
    static func completeTaskState(_ kind: Kind, _ name: String) -> StudioState? {
        guard kind == .task, completeTaskStateNames.contains(name) else { return nil }
        let task = completeTaskPage(name)
        return opened(.task(board, task.id)) { page in
            page.task = task
        }
    }

    /// The task of a state of ``completeTaskStateNames``.
    public static func completeTaskPage(_ name: String) -> PageView.TaskPage {
        switch name {
        case "linked-prs": linkedTask()
        case "overlaps": overlappingTask()
        case "long-history": longHistoryTask()
        default: preconditionFailure("no task state \(name)")
        }
    }

    /// CC-14 In Review: two pull requests of the board's repository on github.com, each with its
    /// link there, and one whose address is not, which is text; its files on their second page,
    /// and its related tasks on their first of two.
    static func linkedTask() -> PageView.TaskPage {
        var task = task()
        task.state = "In Review"
        task.repo = "pow/cc-app"
        task.prs = .init(rows: [
            .init(number: 88, title: "CC-14: the Studio window's pages", state: .open, verified: true, linked: true),
            .init(number: 86, title: "CC-14: the room and its rows", state: .merged, verified: true, linked: true),
            .init(number: 85, title: "CC-14: a draft on a fork", state: .closed, verified: false),
        ])
        task.files = .init(rows: (100..<103).map(longFile), leftOut: 100, from: 100)
        task.related = .read(
            .init(
                rows: (0..<5).map { index in
                    PageView.RelatedTask(
                        taskId: "CC-\(30 + index)", title: "A task the board's search found related, number \(index + 1)",
                        state: index % 2 == 0 ? "Done" : "In Progress", shared: ["app/Sources/CCStudioModel/PagePresenter.swift"], via: [.files])
                }, leftOut: 5))
        return task
    }

    /// CC-74 in Todo: three files expected, nothing touched yet, and seven open tasks the board
    /// says expect or touched the same files, the first five of them.
    static func overlappingTask() -> PageView.TaskPage {
        var task = task()
        task.id = "CC-74"
        task.title = "Amend the ask, cancel as the person, and the scope's title and expected files"
        task.state = "Todo"
        task.branch = nil
        task.grant = .noGrant
        task.grantDetails = nil
        task.files = .init(rows: [])
        task.prs = .init(rows: [])
        task.note = nil
        task.history = .init(rows: [.init(at: iso(-3 * 3600), head: "Created", by: "owner@example.com")], more: false)
        task.expectedFiles = .init(rows: [
            "app/Sources/CCStudioModel/PagePresenter.swift", "core/src/board/page-view.ts", "core/src/protocol/messages.ts",
        ])
        let overlaps: [PageView.OverlapTask] = [
            overlap("CC-72", "The Board page: card flags on every card", "In Progress", ["core/src/board/page-view.ts", "core/src/protocol/messages.ts"], more: 1),
            overlap("CC-73", "The task page complete: its pull requests, its history and its overlaps", "In Progress", ["app/Sources/CCStudioModel/PagePresenter.swift"]),
            overlap("CC-70", "The plan page's steps", "In Review", ["core/src/protocol/messages.ts"], how: .touched),
            overlap("CC-69", "Sessions in ⌘K", "Todo", ["core/src/board/page-view.ts"]),
            overlap("CC-66", "Codex's sessions on this Mac", "In Progress", ["core/src/protocol/messages.ts"], how: .touched),
        ]
        task.overlaps = .read(.init(rows: overlaps, leftOut: 2))
        task.related = .read(.init(rows: []))
        task.mentions = .read(.init(rows: []))
        return task
    }

    static func overlap(
        _ id: String, _ title: String, _ state: String, _ paths: [String], more: Int = 0, how: PageView.OverlapTask.How = .expected
    ) -> PageView.OverlapTask {
        PageView.OverlapTask(taskId: id, title: title, state: state, paths: .init(rows: paths, leftOut: more), how: how)
    }

    /// CC-14 with little but its history: 200 events paged back from its newest, which are not
    /// listed, and older ones still on the board.
    static func longHistoryTask() -> PageView.TaskPage {
        let events: [PageView.HistoryLine] = (200..<400).map(longEvent)
        return PageView.TaskPage(
            id: "CC-14", title: "The Studio window: a room for each paired board, read-only", state: "In Progress", priority: .high,
            owner: "agent", createdAt: iso(-30 * 86_400), updatedAt: iso(-20 * 60),
            history: PageView.History(rows: events, more: true, newer: true), related: .read(.init(rows: [])))
    }
}
