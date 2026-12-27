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
        // CC-73: what the page holds, shown with no read.
        /// The task's newest events again, once its history no longer lists them.
        case newest
        /// A page of the task's files, its related tasks or its overlaps, or of a file's tasks:
        /// the one that holds the row ``Params/from`` names.
        case files, related, overlaps, tasks
    }

    /// What the core did.
    public enum Outcome: String, Codable, Sendable, CaseIterable {
        /// The read is owed, or under way.
        case reading
        /// There is nothing more to read: no older events, no task Done, or no task's page.
        case none
        /// The records were read.
        case full
        /// CC-73: the page shows what was asked, with no read.
        case shown
    }

    public struct Params: Codable, Sendable, Equatable {
        public var page: String
        /// Nil for the history.
        public var part: Part?
        /// CC-73: the row, from 0, whose page of a list to show.
        public var from: Int?

        public init(page: String, part: Part? = nil, from: Int? = nil) {
            self.page = page
            self.part = part
            self.from = from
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
    /// `.audits`, a Done task's audit records. CC-73: or to show its newest events again, or the
    /// page of a list that holds row `from`. Answers what the core did.
    @discardableResult
    public func morePage(_ page: String, part: PageMore.Part? = nil, from: Int? = nil, timeout: Duration = .seconds(5)) async throws
        -> PageMore.Outcome
    {
        try await call(PageMore.self, PageMore.Params(page: page, part: part, from: from), timeout: timeout).outcome
    }
}
