import CCBoardView
import Foundation

// More of a task's page (CC-33), as core/PROTOCOL.md describes `page.more` under "The audit
// trail and the files' history": the next older page of its history, or a Done task's audit
// records, each one GET the core reads in the board's line, under the board's budget.

/// Asks the core to read more of a task's page; it answers at once with what it did, and the
/// page's next `page.view` shows the read under way, then what it brought.
public enum PageMore: CoreMethod {
    public static let name = "page.more"

    /// What to read more of.
    public enum Part: String, Codable, Sendable, CaseIterable {
        /// The next older page of the task's history: the default.
        case history
        /// The records a Done task's close wrote.
        case audits
    }

    /// What the core did.
    public enum Outcome: String, Codable, Sendable, CaseIterable {
        /// The read is owed, or under way.
        case reading
        /// There is nothing more to read: no older events, no task Done, or no task's page.
        case none
        /// The page holds as much as it can, or the records were read.
        case full
    }

    public struct Params: Codable, Sendable, Equatable {
        public var page: String
        /// Nil for the history.
        public var part: Part?

        public init(page: String, part: Part? = nil) {
            self.page = page
            self.part = part
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var page: String
        public var outcome: Outcome

        public init(page: String, outcome: Outcome) {
            self.page = page
            self.outcome = outcome
        }
    }
}

extension CoreCalling {
    /// Asks the core to read more of a task's page: its history's next older page, or with
    /// `.audits`, a Done task's audit records. Answers what the core did.
    @discardableResult
    public func morePage(_ page: String, part: PageMore.Part? = nil, timeout: Duration = .seconds(5)) async throws -> PageMore.Outcome {
        try await call(PageMore.self, PageMore.Params(page: page, part: part), timeout: timeout).outcome
    }
}
