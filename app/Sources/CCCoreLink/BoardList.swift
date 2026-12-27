import CCBoardView
import Foundation

// The board's lists' method (CC-31), as core/PROTOCOL.md describes it under "The board's
// lists". The answer's data is CCBoardView's.

/// A board's lists from what the core's reader holds of it: every column's rows and counts,
/// narrowed to the filters. The core reads nothing for it, writes nothing and logs nothing.
extension BoardList: CoreMethod {
    public static let name = "board.list"

    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String
        /// The revision the app holds: the core then answers without the lists if it is current.
        public var revision: String?
        /// What the lists narrow to: nil for none.
        public var filters: Filters?
        /// CC-72: the page of each column to list: nil for every first page.
        public var pages: Pages?

        public init(board: String, revision: String? = nil, filters: Filters? = nil, pages: Pages? = nil) {
            self.board = board
            self.revision = revision
            self.filters = filters
            self.pages = pages
        }
    }

    public typealias Result = Answer
}

extension CoreCalling {
    /// A board's lists, narrowed to `filters`, at the page of each column `pages` names (CC-72),
    /// and their revision; or only the revision, with `unchanged`, when `revision` is the one the
    /// app holds.
    public func boardList(
        _ board: String, filters: BoardList.Filters = .unfiltered, pages: BoardList.Pages = .first, holding revision: String? = nil,
        timeout: Duration = .seconds(5)
    ) async throws -> BoardList.Answer {
        let params = BoardList.Params(
            board: board, revision: revision, filters: filters == .unfiltered ? nil : filters, pages: pages == .first ? nil : pages)
        return try await call(BoardList.self, params, timeout: timeout)
    }
}
