import CCBoardView
import Foundation

// The places of the audit trail and the files' history (CC-33): the query each page asks the
// core for, with the pages before it that Previous goes back to, which only the app keeps.

/// The audit trail as a page of the app asks for it: its search, its kind of event, notable
/// only, its order, and the page shown, with the cursors of the pages before it.
public struct AuditQuery: Hashable, Sendable {
    /// The search, by task id or title, as typed; empty for none.
    public var search: String
    /// Only the tasks with events of this kind.
    public var kind: PageView.AuditKind?
    /// Only the tasks with notable events.
    public var notableOnly: Bool
    public var sort: PageView.AuditSort
    /// The board's cursor of the page shown; nil for the first.
    public var cursor: String?
    /// The cursors of the pages before the one shown, the first page's nil, for Previous.
    public var earlier: [String?]

    /// The board's page size: the console's 25.
    public static let pageSize = 25

    public init(
        search: String = "", kind: PageView.AuditKind? = nil, notableOnly: Bool = false, sort: PageView.AuditSort = .notable,
        cursor: String? = nil, earlier: [String?] = []
    ) {
        self.search = search
        self.kind = kind
        self.notableOnly = notableOnly
        self.sort = sort
        self.cursor = cursor
        self.earlier = earlier
    }

    /// The query as the core takes it: each part at its default left out, so that one
    /// query has one form, and the search trimmed.
    public var page: PageView.AuditQuery {
        let search = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return PageView.AuditQuery(
            q: search.isEmpty ? nil : search.cut(toUTF16: PageSearch.searchAtMost), eventKind: kind, notable: notableOnly ? true : nil,
            sort: sort == .notable ? nil : sort, cursor: cursor)
    }

    /// The query the core read, at its first page: Previous has nothing to go back to.
    public init(_ query: PageView.AuditQuery) {
        self.init(
            search: query.q ?? "", kind: query.eventKind, notableOnly: query.notable == true, sort: query.sort ?? .notable,
            cursor: query.cursor)
    }

    /// Whether anything narrows the trail: a search, a kind, or notable only.
    public var isFiltered: Bool {
        page.q != nil || kind != nil || notableOnly
    }

    /// The same query from its first page: any change of what it asks starts there.
    public var first: AuditQuery {
        var query = self
        query.cursor = nil
        query.earlier = []
        return query
    }

    /// The page after this one, by the board's cursor.
    public func next(_ cursor: String) -> AuditQuery {
        var query = self
        query.earlier.append(self.cursor)
        query.cursor = cursor
        return query
    }

    /// The page before this one; nil on the first.
    public var previous: AuditQuery? {
        guard let before = earlier.last else { return nil }
        var query = self
        query.earlier.removeLast()
        query.cursor = before
        return query
    }

    /// The number of the first row of the page shown, from 1.
    public var start: Int { earlier.count * Self.pageSize + 1 }
}

/// The recently changed files as a page of the app asks for them: the page shown, with the
/// cursors of the pages before it.
public struct FilesQuery: Hashable, Sendable {
    /// The board's cursor of the page shown; nil for the first.
    public var cursor: String?
    /// The cursors of the pages before the one shown, the first page's nil, for Previous.
    public var earlier: [String?]

    /// The board's page size: the console's 50.
    public static let pageSize = 50

    public init(cursor: String? = nil, earlier: [String?] = []) {
        self.cursor = cursor
        self.earlier = earlier
    }

    /// The page after this one, by the board's cursor.
    public func next(_ cursor: String) -> FilesQuery {
        FilesQuery(cursor: cursor, earlier: earlier + [self.cursor])
    }

    /// The page before this one; nil on the first.
    public var previous: FilesQuery? {
        guard let before = earlier.last else { return nil }
        return FilesQuery(cursor: before, earlier: Array(earlier.dropLast()))
    }

    /// The number of the first row of the page shown, from 1.
    public var start: Int { earlier.count * Self.pageSize + 1 }
}

/// What a task's page reads more of, when a person asks (CC-33). CC-73: or shows of what it
/// holds, with no read.
public enum MoreOfPage: Hashable, Sendable {
    /// The next older page of its history: Show earlier events.
    case history
    /// A Done task's audit records: Show the audit record.
    case audits
    /// CC-73: its newest events again, once its history paged back past them: Show the newest events.
    case newest
    /// CC-73: the page of a list that holds row `from`, counted from 0: Previous and Next.
    case rows(PageView.Window, from: Int)
}
