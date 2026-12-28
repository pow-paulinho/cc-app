import CCBoardView
import Foundation

// The task page complete (CC-73): a pull request of the board's repository opens on github.com,
// through the one GitHub link; the task's files, its related tasks and its overlaps, and a file's
// tasks, show every row a page at a time; its history pages back to its first event and shows
// its newest again; and the board's overlaps for the task, each opening its task.

extension PagePresenter {
    // MARK: A page at a time

    /// Under a list the page shows a page of: where the page is among every row, '101–140 of 140
    /// files', with Previous and Next, which ask the core to show the page before or after; and
    /// how many rows of the page the core cut to fit its line. Nothing more for a list of one
    /// page that lost no row.
    static func window<Row>(
        _ rows: PageView.Rows<Row>, of list: PageView.Window, noun: String, place: Place, context: StudioContext
    ) -> [PageBlock] {
        let size = list.pageRows
        let start = rows.from ?? 0
        let total = rows.total
        let shown = rows.rows.count
        // What this page holds, but for the rows the core cut from it.
        let cut = min(size, total - start) - shown
        var blocks: [PageBlock] = cut > 0 ? [.more(cutLine(cut, of: noun, context: context))] : []
        guard total > size || start > 0 else { return blocks }
        let first = StudioPresenter.number(start + 1, context)
        let last = StudioPresenter.number(start + shown, context)
        let range = shown == 0 ? "None" : shown == 1 ? last : "\(first)–\(last)"
        blocks.append(
            .pager(
                PagePager(
                    label: "\(range) of \(StudioPresenter.number(total, context)) \(noun)",
                    showPrevious: start > 0 ? .showMore(place, .rows(list, from: max(start - size, 0))) : nil,
                    showNext: start + size < total ? .showMore(place, .rows(list, from: start + size)) : nil)))
        return blocks
    }

    // MARK: Pull requests

    /// A pull request's link on github.com: only when the core found its address to be that
    /// number's pull request of the board's repository, on github.com, through the one GitHub link.
    static func pullRequestLink(_ pr: PageView.PullRequest, of task: PageView.TaskPage, board: BoardName) -> [LinkRow] {
        githubLink(pr.number, linked: pr.linked == true, repo: task.repo, board: board).map { [$0] } ?? []
    }

    // MARK: History

    /// Over a task's events, once the page paged back past its newest: that newer events are not
    /// listed, and Show the newest events, which the core shows again with no read.
    static func newerEvents(_ task: PageView.TaskPage, board: BoardName) -> [PageBlock] {
        guard task.history.newer == true else { return [] }
        return [
            .more("Events newer than these are not listed here."),
            .button(PageButton(label: "Show the newest events", action: .showMore(.task(board, task.id), .newest))),
        ]
    }

    // MARK: Overlaps

    /// The board's overlaps for the task: the open tasks that expect the same files, or touched
    /// them, each opening its page, a page at a time; while the core reads them, that it does;
    /// and why not, in the board's words. Nil from a core before them.
    static func overlaps(_ task: PageView.TaskPage, board: BoardName, context: StudioContext) -> PageSection? {
        guard let overlaps = task.overlaps else { return nil }
        let blocks: [PageBlock]
        var count: String?
        switch overlaps {
        case .unread:
            blocks = [.empty("Looking for overlaps on \(board)…")]
        case .failed(let message):
            let sentence = PairingPresenter.sentence(message)
            blocks = [.empty("CC could not read the overlaps: \(sentence.isEmpty ? "\(board) refused the read." : sentence)")]
        case .read(let rows):
            if rows.rows.isEmpty {
                let expectsNone = task.expectedFiles.rows.isEmpty && task.expectedFiles.leftOut == 0
                blocks = [
                    .empty(
                        expectsNone
                            ? "\(task.id) expects no files, so no task overlaps it."
                            : "No other open task expects or touched the files \(task.id) expects.")
                ]
            } else {
                blocks =
                    [.rows(rows.rows.map { overlapRow($0, board: board, context: context) })]
                    + window(rows, of: .overlaps, noun: "overlapping tasks", place: .task(board, task.id), context: context)
                count = StudioPresenter.number(rows.total, context)
            }
        }
        return PageSection(id: "overlaps", title: "Overlaps", count: count, blocks: blocks)
    }

    /// An overlapping task: its id, its title, its state, and the files it meets, how.
    static func overlapRow(_ overlap: PageView.OverlapTask, board: BoardName, context: StudioContext) -> PageRow {
        let lines = [overlap.state.isEmpty ? nil : overlap.state, overlapLine(overlap, context: context)].compactMap { $0 }
        let title = overlap.title.isEmpty ? overlap.taskId : overlap.title
        return PageRow(
            id: "overlap-\(overlap.taskId)", eyebrow: overlap.taskId, title: title, lines: lines,
            voiceOver: ([overlap.taskId, title] + lines).joined(separator: ", "), place: .task(board, overlap.taskId))
    }

    /// 'Expects app/x.swift, app/y.swift and 3 more', or 'Touched …': the paths of the task's
    /// that the other task meets, as the board names them. Nil when it names none.
    static func overlapLine(_ overlap: PageView.OverlapTask, context: StudioContext) -> String? {
        let paths = overlap.paths.rows
        guard !paths.isEmpty else { return nil }
        let more = overlap.paths.leftOut > 0 ? " and \(StudioPresenter.number(overlap.paths.leftOut, context)) more" : ""
        return "\(overlap.how == .touched ? "Touched" : "Expects") \(paths.joined(separator: ", "))\(more)"
    }
}
