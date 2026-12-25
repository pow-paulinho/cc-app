import CCBoardView
import Foundation

// A task's mentions on its page (CC-42): what another task's agent told this one through the
// board, which nobody acknowledged. Each says from which task, when, by whom and the board's
// words, and opens the sending task's page. The app sends no mention and acknowledges none.

extension PagePresenter {
    /// The mentions waiting on a task, newest first; nil from a core that reads none.
    static func mentions(_ task: PageView.TaskPage, board: BoardName, context: StudioContext) -> PageSection? {
        guard let mentions = task.mentions else { return nil }
        let title = "Mentions"
        let lede =
            "What another task's agent told this one through \(board), not acknowledged yet. A mention blocks nothing, and a checkout it names is claimed by its sender, not checked by the board. CC acknowledges none: the task's agent does, with cycle ack."
        switch mentions {
        case .unread:
            return PageSection(id: "mentions", title: title, blocks: [.empty("Reading the mentions of \(task.id) from \(board)…")])
        case .failed(let message):
            let sentence = PairingPresenter.sentence(message)
            return PageSection(
                id: "mentions", title: title,
                blocks: [.empty("CC could not read the mentions: \(sentence.isEmpty ? "\(board) refused the read." : sentence)")])
        case .read(let read):
            guard !read.rows.isEmpty || read.leftOut > 0 else {
                return PageSection(id: "mentions", title: title, count: "0", blocks: [.empty("No mention waits on \(task.id).")])
            }
            var blocks: [PageBlock] = [
                .text(lede),
                .rows(read.rows.enumerated().map { index, mention in mentionRow(mention, index: index, board: board, context: context) }),
            ]
            if read.leftOut > 0 { blocks.append(.more("\(StudioPresenter.number(read.leftOut, context)) more not listed here")) }
            return PageSection(id: "mentions", title: title, count: StudioPresenter.number(read.total, context), blocks: blocks)
        }
    }

    /// One mention: the task that sent it over the board's words, when and by whom beneath;
    /// it opens the sending task's page, when the board's sentence named one.
    static func mentionRow(_ mention: PageView.Mention, index: Int, board: BoardName, context: StudioContext) -> PageRow {
        let ago = mention.at.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
        let line = [ago, mention.by.map { "Sent as \($0)" }].compactMap { $0 }.joined(separator: " · ")
        let heard = [
            mention.fromTask.map { "Mention from \($0)" } ?? "Mention", ago, mention.by.map { "sent as \($0)" },
        ].compactMap { $0 }.joined(separator: ", ")
        return PageRow(
            id: "mention-\(index)-\(mention.at ?? "")", eyebrow: mention.fromTask.map { "From \($0)" }, title: mention.words,
            lines: line.isEmpty ? [] : [line],
            voiceOver: "\(heard): \(mention.words)\(mention.fromTask.map { ". Opens \($0)" } ?? "")",
            place: mention.fromTask.map { .task(board, $0) })
    }
}
