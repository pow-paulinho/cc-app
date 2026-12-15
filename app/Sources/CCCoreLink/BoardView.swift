@_exported import CCBoardView
import Foundation

// The board reader's four methods, and a board's view, as core/PROTOCOL.md describes
// them under "The board reader" and "A board's view". The view's data is CCBoardView's,
// which links no core, so that CCStudioModel's presenters can draw it; it is exported
// here, so that every target that links CCCoreLink sees it as before.

/// Whether a window shows boards. The core reads boards only while one does.
public enum ReaderVisible: CoreMethod {
    public static let name = "reader.visible"

    public struct Params: Codable, Sendable, Equatable {
        public var visible: Bool
        /// The window came forward. True only with `visible`.
        public var forward: Bool?

        public init(visible: Bool, forward: Bool? = nil) {
            self.visible = visible
            self.forward = forward
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var visible: Bool

        public init(visible: Bool) {
            self.visible = visible
        }
    }
}

/// Whether the core keeps boards current while no window shows them, as the menu needs:
/// it follows each board's events feed. While a window shows boards it changes nothing.
public enum ReaderFollow: CoreMethod {
    public static let name = "reader.follow"

    public struct Params: Codable, Sendable, Equatable {
        public var follow: Bool

        public init(follow: Bool) {
            self.follow = follow
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var follow: Bool

        public init(follow: Bool) {
            self.follow = follow
        }
    }
}

/// Read a board now: ⌘R, or Retry. Never twice within 20 seconds for one board.
public enum BoardRefresh: CoreMethod {
    public static let name = "board.refresh"

    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String

        public init(board: String) {
            self.board = board
        }
    }

    public enum Outcome: String, Codable, Sendable, CaseIterable {
        /// A full read started, or one is under way.
        case reading
        /// The board's last full read started within 20 seconds: nothing more is read.
        case tooSoon = "too_soon"
        /// The board is paused until the `until` of its view.
        case paused
        /// The board no longer accepts the key, and is read again once it is paired again.
        case notPaired = "not_paired"
        /// No window shows boards: nothing more is read than following does.
        case hidden
    }

    public struct Result: Codable, Sendable, Equatable {
        public var board: String
        public var outcome: Outcome

        public init(board: String, outcome: Outcome) {
            self.board = board
            self.outcome = outcome
        }
    }
}

/// A board's view as a method: `board.view` answers the board's revision, and its view
/// unless the app holds that revision already. The view's types are CCBoardView's.
extension BoardView: CoreMethod {
    public static let name = "board.view"

    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String
        /// The revision the app holds: the core then answers without the view if it is current.
        public var revision: String?
        /// How many tasks In Progress the view lists, 30 to 150: 30 unless the room asked for more.
        public var inProgressRows: Int?
        /// How many tasks In Review the view lists, 30 to 150: 30 unless the room asked for more.
        public var inReviewRows: Int?

        public init(board: String, revision: String? = nil, rows: ListRows = ListRows()) {
            self.board = board
            self.revision = revision
            self.inProgressRows = rows.inProgress
            self.inReviewRows = rows.inReview
        }

        enum CodingKeys: String, CodingKey {
            case board, revision
            case inProgressRows = "in_progress_rows"
            case inReviewRows = "in_review_rows"
        }
    }

    /// The board's revision, and its view unless the app holds that revision already.
    public struct Result: Codable, Sendable, Equatable {
        public var board: String
        public var revision: String
        /// The view, when the app does not hold this revision.
        public var view: Snapshot?
        /// True when the app holds this revision already: the answer carries no view.
        public var unchanged: Bool?

        public init(board: String, revision: String, view: Snapshot? = nil, unchanged: Bool? = nil) {
            self.board = board
            self.revision = revision
            self.view = view
            self.unchanged = unchanged
        }
    }
}
