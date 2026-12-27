import CCBoardView
import Foundation

/// Where a click in the app goes: a page inside the app, or a pull request or a commit of a
/// board's repository on github.com (CC-36). Every row and button of the Studio, the menu and
/// the pages that leads somewhere opens one of these, through one action,
/// ``StudioActions/open``: the Studio shows an in-app place, and only a ``GitHubLink`` leaves
/// the app, for the browser. No place opens the console (CC-41): the decisions the app makes
/// open the confirmation sheet through ``StudioActions/decide`` (CC-29), and the last console
/// page the app opened, pairing's Connect a machine, went once the app confirms a pairing code
/// itself.
public enum Place: Hashable, Sendable {
    /// A board's room in the Studio: its counts, its tasks In Progress and what waits.
    case room(BoardName)
    /// A task's page: its spec, grant, files, hand-in and history.
    case task(BoardName, String)
    /// The board's access requests.
    case requests(BoardName)
    /// The board's zone map.
    case zones(BoardName)
    /// The board's plans.
    case plans(BoardName)
    /// One plan: its phases, items and their tasks.
    case plan(BoardName, String)
    /// The board's lists (CC-31): every task by its state, with the console's filters. The
    /// board's own page, which the core answers from what it holds: no page of its reads.
    case board(BoardName)
    /// The board's audit trail: the tasks with history, by its query (CC-33).
    case audit(BoardName, AuditQuery = AuditQuery())
    /// The board's files changed most recently, by page (CC-33).
    case files(BoardName, FilesQuery = FilesQuery())
    /// One file's or folder's history: the tasks that changed it, and why (CC-33).
    case file(BoardName, String)
    /// The people who own the board's zones, and what waits on each (CC-34).
    case owners(BoardName)
    /// The board's settings (CC-34), which an owner signed in changes (CC-41).
    case settings(BoardName)
    /// The board's GitHub page and its proof queue (CC-36).
    case github(BoardName)
    /// A pull request or a commit of the board's repository, on github.com (CC-36).
    case githubLink(GitHubLink)
    // CC-41: an owner's administration, which a person's session reads.
    /// The members of the board's organization.
    case members(BoardName)
    /// The machines paired with the board, a pairing code confirmed, an invite ticket and a
    /// connector made.
    case machines(BoardName)
    /// This Mac's agent sessions in the board's checkouts, and the board's checkout on this Mac
    /// (CC-57): what the core learned on the Mac, not a page of the board's.
    case sessions(BoardName)
    /// A task's session on this Mac (CC-60): the task, the session's state, its branch, its
    /// worktree and the terminal it runs in. What the core learned on the Mac, not a page of the
    /// board's.
    case session(BoardName, String)

    /// The board the place belongs to.
    public var board: BoardName? {
        switch self {
        case .room(let board), .task(let board, _), .requests(let board), .zones(let board), .plans(let board),
            .plan(let board, _), .board(let board):
            board
        case .audit(let board, _), .files(let board, _), .file(let board, _): board
        case .owners(let board), .settings(let board): board
        case .github(let board): board
        case .githubLink(let link): link.board
        case .members(let board), .machines(let board): board
        case .sessions(let board): board
        case .session(let board, _): board
        }
    }

    /// Whether the place is a page inside the app: everything but github.com.
    public var isInApp: Bool {
        switch self {
        case .githubLink: false
        default: true
        }
    }

    /// The page the core reads for the place: nil for a room, which the board's view draws,
    /// for the Board page, which the board's lists draw, for github.com,
    /// for the members and the machines, which the person's session reads (CC-41), and for the
    /// agent sessions and a task's session, which the core learns on this Mac (CC-57, CC-60).
    public var page: PageAddress? {
        switch self {
        case .room, .board, .githubLink, .members, .machines: nil
        case .sessions, .session: nil
        case .task(let board, let id): PageAddress(board: board.description, place: .task(id))
        case .requests(let board): PageAddress(board: board.description, place: .requests)
        case .zones(let board): PageAddress(board: board.description, place: .zones)
        case .plans(let board): PageAddress(board: board.description, place: .plans)
        case .plan(let board, let id): PageAddress(board: board.description, place: .plan(id))
        case .audit(let board, let query): PageAddress(board: board.description, place: .audit(query.page))
        case .files(let board, let query): PageAddress(board: board.description, place: .files(cursor: query.cursor))
        case .file(let board, let path): PageAddress(board: board.description, place: .file(path))
        case .owners(let board): PageAddress(board: board.description, place: .owners)
        case .settings(let board): PageAddress(board: board.description, place: .settings)
        case .github(let board): PageAddress(board: board.description, place: .github)
        }
    }

    /// The place of a page the core read: nil for a board that is not `tenant/repo`.
    public init?(_ page: PageAddress) {
        guard let board = BoardName(page.board) else { return nil }
        switch page.place {
        case .task(let id): self = .task(board, id)
        case .requests: self = .requests(board)
        case .zones: self = .zones(board)
        case .plans: self = .plans(board)
        case .plan(let id): self = .plan(board, id)
        case .audit(let query): self = .audit(board, AuditQuery(query))
        case .files(let cursor): self = .files(board, FilesQuery(cursor: cursor))
        case .file(let path): self = .file(board, path)
        case .owners: self = .owners(board)
        case .settings: self = .settings(board)
        case .github: self = .github(board)
        }
    }

    /// The audit trail's or the recent files' page in place of another of the same on the
    /// same board: another search, filter, order or page of one list, which takes the
    /// list's place rather than going over it (CC-33).
    public func isSameList(as other: Place) -> Bool {
        switch (self, other) {
        case (.audit(let board, _), .audit(let other, _)), (.files(let board, _), .files(let other, _)): board == other
        default: false
        }
    }

    /// The place of the room's row that opens this one: the audit trail's or the recent
    /// files' first page, whatever search or page of it this shows; any other place itself
    /// (CC-33).
    public var roomRow: Place {
        switch self {
        case .audit(let board, _): .audit(board)
        case .files(let board, _): .files(board)
        default: self
        }
    }
}

/// The service the app was built for, such as https://dash.commitcycle.com: its address and
/// its host, which pairing names in words. It makes no URL: the app opens no console page
/// (CC-41).
public struct StudioLinks: Sendable, Equatable {
    /// The service's address.
    public let base: String
    /// Its host: dash.commitcycle.com.
    public let host: String

    /// The service at `base`: nil unless it is an http or https address with a host.
    public init?(base: String) {
        guard let parts = URLComponents(string: base), let scheme = parts.scheme?.lowercased(),
            scheme == "https" || scheme == "http", let host = parts.host, !host.isEmpty
        else { return nil }
        self.base = base
        self.host = host
    }
}
