import CCBoardView
import Foundation

/// Where a click in the app goes: a page inside the app, or, for what writes and the app does
/// not decide, the console. Every row and button of the Studio, the menu and the pages that
/// leads somewhere opens one of these, through one action, ``StudioActions/open``: the Studio
/// shows an in-app place, and only a ``ConsoleLink`` and a ``GitHubLink``, a pull request or a
/// commit on github.com (CC-36), leave the app, for the browser. The one decision the app
/// makes, Approve or Deny on a pending access request, is no place: it opens the confirmation
/// sheet through ``StudioActions/decide`` (CC-29).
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
    /// The console, for one of the few things that write.
    case console(ConsoleLink)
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
    /// The board's settings, read-only (CC-34).
    case settings(BoardName)
    /// The board's GitHub page and its proof queue (CC-36).
    case github(BoardName)
    /// A pull request or a commit of the board's repository, on github.com (CC-36).
    case githubLink(GitHubLink)

    /// The board the place belongs to. Nil only for Connect a machine with no board named.
    public var board: BoardName? {
        switch self {
        case .room(let board), .task(let board, _), .requests(let board), .zones(let board), .plans(let board),
            .plan(let board, _), .board(let board):
            board
        case .console(let link): link.board
        case .audit(let board, _), .files(let board, _), .file(let board, _): board
        case .owners(let board), .settings(let board): board
        case .github(let board): board
        case .githubLink(let link): link.board
        }
    }

    /// Whether the place is a page inside the app: everything but the console and github.com.
    public var isInApp: Bool {
        switch self {
        case .console, .githubLink: false
        default: true
        }
    }

    /// The page the core reads for the place: nil for a room, which the board's view draws,
    /// for the Board page, which the board's lists draw, and for the console and github.com.
    public var page: PageAddress? {
        switch self {
        case .room, .console, .board, .githubLink: nil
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

/// The console's pages the app still opens, each for something that writes, until its
/// server task lands on the board: deciding (CC-1486), pairing's Connect a machine
/// (CC-1487), and New task. A closed list: the link test pins its kinds, so a fourth fails
/// it. Only a console link makes a URL, through ``StudioLinks/url(_:)``. Deciding an access
/// request goes to the console only where the app cannot decide it (CC-29): its core is not
/// running, or the board refused a decision from this Mac, as a board with more than one
/// member does.
public enum ConsoleLink: Hashable, Sendable {
    /// What a decision is about: an access request, or a task in review.
    public enum Decision: Hashable, Sendable {
        /// Approve or deny an access request.
        case request(String)
        /// Close or send back a task in review: no task offers to renew in the console (CC-35).
        case task(String)
    }

    /// The three kinds of console link.
    public enum Kind: String, CaseIterable, Sendable {
        case decide
        case connectMachine
        case newTask
    }

    /// Deciding on the board: approve or deny a request; close or send back a task in review.
    case decide(BoardName, Decision)
    /// Pairing's Connect a machine, for a board, or for the one the console last showed.
    case connectMachine(BoardName?)
    /// New task: the board's intake.
    case newTask(BoardName)

    public var kind: Kind {
        switch self {
        case .decide: .decide
        case .connectMachine: .connectMachine
        case .newTask: .newTask
        }
    }

    public var board: BoardName? {
        switch self {
        case .decide(let board, _), .newTask(let board): board
        case .connectMachine(let board): board
        }
    }

    /// What the button that opens it says.
    public var label: String {
        switch self {
        case .decide: "Decide in the console"
        case .connectMachine: "Open Connect a machine"
        case .newTask: "New task in the console"
        }
    }

    /// What a console button's line says where there is no room for ``opens(_:)``.
    public static let opensShort = "Opens your browser"

    /// The line on or under its button, which says what pressing it does before it does it:
    /// 'Opens dash.commitcycle.com in your browser'.
    public static func opens(_ links: StudioLinks) -> String {
        "Opens \(links.host) in your browser"
    }
}

/// The console the app was built for, such as https://dash.commitcycle.com: the address its
/// ``ConsoleLink``s open. Nothing else in the app makes a URL.
public struct StudioLinks: Sendable, Equatable {
    /// The console's address.
    public let base: String
    /// Its host, as the console buttons' line names it: dash.commitcycle.com.
    public let host: String
    private let parts: URLComponents

    /// The console at `base`: nil unless it is an http or https address with a host.
    public init?(base: String) {
        guard let parts = URLComponents(string: base), let scheme = parts.scheme?.lowercased(),
            scheme == "https" || scheme == "http", let host = parts.host, !host.isEmpty
        else { return nil }
        self.base = base
        self.host = host
        self.parts = parts
    }

    /// The console's page for a link. `?board=` holds `tenant/repo` with its slash, as the
    /// console's `boardFromLink` reads it.
    /// - deciding on a request: `<base>/requests?board=<t>/<r>`;
    /// - deciding on a task: its drawer on the board, `<base>/board?board=<t>/<r>#<id>`;
    /// - Connect a machine: `<base>/settings?board=<t>/<r>#connect`, or `<base>/settings#connect`;
    /// - New task: the board's intake, `<base>/board?board=<t>/<r>#new`.
    public func url(_ link: ConsoleLink) -> URL {
        switch link {
        case .decide(let board, .request): page("/requests", board)
        case .decide(let board, .task(let id)): page("/board", board, fragment: id)
        case .connectMachine(let board): page("/settings", board, fragment: "connect")
        case .newTask(let board): page("/board", board, fragment: "new")
        }
    }

    private func page(_ path: String, _ board: BoardName?, fragment: String? = nil) -> URL {
        var link = parts
        link.path = path
        link.queryItems = board.map { [URLQueryItem(name: "board", value: $0.description)] }
        link.fragment = fragment
        // A path that starts with a slash, on an address with a host, always makes a URL:
        // URLComponents encodes whatever the query and the fragment hold.
        guard let url = link.url else { preconditionFailure("no link to \(path) on \(base)") }
        return url
    }
}
