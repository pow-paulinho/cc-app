import CCBoardView
import Foundation

// A decision this Mac sent is not announced back to it (CC-37). CC-32 announces the board's
// decisions from its events feed; the event a write from this Mac produced is recorded as seen
// in the notification ledger, matched by its kind, its task and a window around when it was
// sent, and is not announced.

/// A decision this Mac sent, which the board did or may have done: the event it produces.
public struct SentWrite: Hashable, Sendable {
    public let board: BoardName
    /// The event the board writes for it: approved or denied.
    public let kind: BoardView.EventKind
    public let taskId: String
    /// When this Mac sent it, by the Mac's clock.
    public let at: Date

    public init(board: BoardName, kind: BoardView.EventKind, taskId: String, at: Date) {
        self.board = board
        self.kind = kind
        self.taskId = taskId
        self.at = at
    }

    /// The decision `write` sends, sent at `at`; nil for a task's write (CC-38), which is no
    /// decision.
    public init?(_ write: ProposedWrite, at: Date) {
        guard case .decide(let request, let decision) = write.kind else { return nil }
        self.init(board: write.board, kind: decision == .approved ? .approved : .denied, taskId: request.taskId, at: at)
    }

    /// Its key in the ledger: the kind and the task, as an event of the board's names them.
    public var key: String {
        NotificationPresenter.mineKey(kind: kind, taskId: taskId)
    }
}

extension NotificationPresenter {
    /// How far apart the board's time on an event and this Mac's time of the write that
    /// produced it may be: the write's own 10 seconds, and clocks that disagree.
    public static let echoWindow: TimeInterval = 5 * 60

    /// A decision's key among this Mac's own: 'approved|CC-3'.
    public static func mineKey(kind: BoardView.EventKind, taskId: String) -> String {
        "\(kind.rawValue)|\(taskId)"
    }
}

extension WriteOutcome {
    /// Whether the board did it, or may have: done, or failed after it left the Mac.
    public var mayHaveHappened: Bool {
        switch self {
        case .done: true
        case .refused: false
        case .failed(_, let sent): sent
        // CC-41: an owner's change the board made, or a credential it made.
        case .changed, .made: true
        // CC-62: cycle ended done, or ran and did not say.
        case .ran(let ran): ran.mayHaveHappened
        }
    }
}
