import CCBoardView
import Foundation

// ⌘K's method (CC-24), as core/PROTOCOL.md describes it under "Find". The answer's data is
// CCBoardView's.

/// Finds tasks, zones and plans in what the core's reader holds of every paired board. The
/// core reads nothing for it, writes nothing, and logs no query.
extension Find: CoreMethod {
    public static let name = "find"

    public struct Params: Codable, Sendable, Equatable {
        /// What was typed: at most ``Find/queryLength`` UTF-16 code units.
        public var query: String
        /// How many matches to answer, from 1 to ``Find/rows``: all 50 when nil.
        public var limit: Int?

        public init(query: String, limit: Int? = nil) {
            self.query = query
            self.limit = limit
        }
    }

    public typealias Result = Answer
}

extension CoreCalling {
    /// Finds `query` in what the core has read of every paired board: at most `limit`
    /// matches, all 50 when nil.
    public func find(_ query: String, limit: Int? = nil, timeout: Duration = .seconds(5)) async throws -> Find.Answer {
        try await call(Find.self, Find.Params(query: query, limit: limit), timeout: timeout)
    }
}
