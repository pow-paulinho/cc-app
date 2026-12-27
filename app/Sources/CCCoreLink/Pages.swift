import Foundation

// The app's pages, as core/PROTOCOL.md describes them under "Pages": a page of a task, a
// board's access requests, its zones, its plans or a plan, which the core reads with the
// board's key, through the reader's budget, and holds in memory while it is open. The
// page's data is CCBoardView's.

/// Opens a page of a board: the core reads it, and again when the reader sees it changed.
public enum PageOpen: CoreMethod {
    public static let name = "page.open"

    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String
        public var place: PageView.Place

        public init(board: String, place: PageView.Place) {
            self.board = board
            self.place = place
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        /// The core's name for the page.
        public var page: String

        public init(page: String) {
            self.page = page
        }
    }
}

/// A page as a method: `page.view` answers the page's revision, and what it holds unless
/// the app holds that revision already. A page the core no longer holds is `unknown_page`.
extension PageView: CoreMethod {
    public static let name = "page.view"

    public struct Params: Codable, Sendable, Equatable {
        public var page: String
        /// The revision the app holds: the core then answers without the page if it is current.
        public var revision: String?
        /// CC-72: the page of the page's list to show, from 0: its requests, zones, plans, or a
        /// plan's phases and items. Nil for the first.
        public var listPage: Int?

        public init(page: String, revision: String? = nil, listPage: Int? = nil) {
            self.page = page
            self.revision = revision
            self.listPage = listPage
        }

        enum CodingKeys: String, CodingKey {
            case page, revision
            case listPage = "list_page"
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var page: String
        public var revision: String
        /// The page, when the app does not hold this revision.
        public var view: Snapshot?
        /// True when the app holds this revision already: the answer carries no page.
        public var unchanged: Bool?

        public init(page: String, revision: String, view: Snapshot? = nil, unchanged: Bool? = nil) {
            self.page = page
            self.revision = revision
            self.view = view
            self.unchanged = unchanged
        }
    }
}

/// Lets go of a page: once nothing holds it, the core stops reading it and forgets it.
public enum PageClose: CoreMethod {
    public static let name = "page.close"

    public struct Params: Codable, Sendable, Equatable {
        public var page: String

        public init(page: String) {
            self.page = page
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var page: String
        /// Whether the core held the page.
        public var closed: Bool

        public init(page: String, closed: Bool) {
            self.page = page
            self.closed = closed
        }
    }
}
