import CCBoardView
import Foundation

// The room's ways to the audit trail and the files' history (CC-33): one line each, under
// the zone map and the plans, once the board has been read.

extension StudioPresenter {
    /// 'Audit trail', which opens its page: on a board read at least once, whose key works.
    public static func auditLink(_ view: BoardView.Snapshot) -> LinkRow? {
        guard isReadable(view), let board = BoardName(view.board) else { return nil }
        return LinkRow(text: "Audit trail", voiceOver: "Audit trail. Every block, escalation and close the gate recorded", place: .audit(board))
    }

    /// 'File history', which opens the files changed most recently: on a board read at least
    /// once, whose key works.
    public static func filesLink(_ view: BoardView.Snapshot) -> LinkRow? {
        guard isReadable(view), let board = BoardName(view.board) else { return nil }
        return LinkRow(text: "File history", voiceOver: "File history. Which tasks changed a file, and why", place: .files(board))
    }

    /// A board read at least once, whose key still works.
    static func isReadable(_ view: BoardView.Snapshot) -> Bool {
        view.lastOkAt != nil && view.status != .notPaired
    }
}
