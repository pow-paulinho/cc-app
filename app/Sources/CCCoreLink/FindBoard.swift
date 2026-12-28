import CCBoardView
import Foundation

// ⌘K's search of the boards (CC-73), as core/PROTOCOL.md describes `find.board` under "Find".
// The answer's data is CCBoardView's.

/// Sends the person's words to the boards they chose, each board's own search, one request a
/// board: only because the person chose to. The core keeps neither the words nor what the
/// boards found, and logs no words.
extension FindBoard: CoreMethod {
    public static let name = "find.board"

    public struct Params: Codable, Sendable, Equatable {
        /// What the person typed: at most ``Find/queryLength`` UTF-16 code units, not empty.
        public var query: String
        /// `tenant/repo` of each board to search, at most 20.
        public var boards: [String]

        public init(query: String, boards: [String]) {
            self.query = query
            self.boards = boards
        }
    }

    public typealias Result = Answer
}

extension CoreCalling {
    /// Sends `query` to each of `boards`' own search: what each found, or why not. Each board's
    /// request waits for room under the board's budget, so the time is longer than find's.
    public func findBoards(_ query: String, on boards: [String], timeout: Duration = .seconds(20)) async throws -> FindBoard.Answer {
        try await call(FindBoard.self, FindBoard.Params(query: query, boards: boards), timeout: timeout)
    }
}
