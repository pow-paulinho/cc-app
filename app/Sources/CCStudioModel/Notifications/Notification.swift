import Foundation

// Notifications (CC-7): a macOS notification when a paired board gets a new pending access
// request, when a task moves to In Review, and 15 minutes before the grant of a task In
// Progress ends. Every decision is here, Foundation only and tested on Linux; the app hands
// what to post to the user notification center, behind ``CCNotificationCenter``. A click
// opens the notification's page inside the app, through ``StudioActions/open``: never the
// console.
//
// CC-32 adds what happened on the board, from the board's own events in the feed the reader
// already follows: a request decided, and a task closed, sent back, paused or canceled; and
// a grant that expired, from the grant's own end, as the board writes no event for it.
//
// CC-67 adds the questions of the sessions the person started on this Mac, from the sessions
// the core reports: a session that waits for them, once per session and the time it began to
// wait. A click opens the session's place.

/// The kinds of notification, each turned on or off per board.
public enum NotificationKind: String, CaseIterable, Codable, Sendable {
    /// A new pending access request.
    case requests
    /// A task moved to In Review.
    case handIns = "hand_ins"
    /// The grant of a task In Progress ends within 15 minutes.
    case grants
    /// A session the person started on this Mac waits for them (CC-67).
    case questions
    /// An access request was approved or denied (CC-32).
    case decided
    /// A task in review was closed (CC-32).
    case closed
    /// A task in review was sent back (CC-32).
    case sentBack = "sent_back"
    /// A task in progress was paused (CC-32).
    case paused
    /// A task was canceled (CC-32).
    case canceled
    /// The grant of a task In Progress expired (CC-32).
    case expired
}

/// One notification, as the app posts it: its identifier, its words and the page a click
/// opens. It holds ids, titles, board names and times only: never a key, a token or a note's
/// body.
public struct CCNotification: Equatable, Sendable {
    /// The user notification center's identifier. A grant's is the same for every expiry of
    /// its task, so that a new expiry moves the one scheduled, and a cancel finds it.
    public let id: String
    /// Its kind; nil for the summary of what came while CC was closed.
    public let kind: NotificationKind?
    public let board: BoardName
    public let title: String
    /// The board, under the title, when the title does not name it.
    public let subtitle: String?
    public let body: String
    /// The page a click opens: always one inside the app.
    public let place: Place

    public init(
        id: String, kind: NotificationKind?, board: BoardName, title: String, subtitle: String? = nil, body: String = "",
        place: Place
    ) {
        self.id = id
        self.kind = kind
        self.board = board
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.place = place
    }

    /// The notification as one line: 'CC-123 is in review · Make the timing tests deterministic'.
    public var line: String {
        body.isEmpty ? title : "\(title) · \(body)"
    }

    /// What its userInfo carries: the place a click opens, as plain strings.
    public var payload: [String: String] {
        NotificationPayload.strings(place) ?? [:]
    }
}

/// The place a notification opens, as the plain strings its userInfo carries: the board, the
/// kind of page and, for a task or a task's session, the task's id. Only the places a
/// notification opens are written or read: a task's page, the board's access requests and the
/// board's room, and since CC-67 a task's session and the board's agent sessions. Never the
/// console, and never a URL.
public enum NotificationPayload {
    static let boardKey = "board"
    static let kindKey = "kind"
    static let idKey = "id"

    /// The strings for a place a notification opens; nil for any other.
    public static func strings(_ place: Place) -> [String: String]? {
        switch place {
        case .room(let board): [boardKey: board.description, kindKey: "room"]
        case .task(let board, let id): [boardKey: board.description, kindKey: "task", idKey: id]
        case .requests(let board): [boardKey: board.description, kindKey: "requests"]
        case .zones, .plans, .plan, .board, .audit, .files, .file: nil
        case .owners, .settings: nil
        case .github, .githubLink: nil
        case .members, .machines: nil
        // CC-67: a question opens its session's place, or the board's agent sessions.
        case .sessions(let board): [boardKey: board.description, kindKey: "sessions"]
        case .session(let board, let task): [boardKey: board.description, kindKey: "session", idKey: task]
        }
    }

    /// The place the strings name; nil unless they name one a notification opens.
    public static func place(_ strings: [String: String]) -> Place? {
        guard let name = strings[boardKey], let board = BoardName(name) else { return nil }
        switch strings[kindKey] {
        case "room": return .room(board)
        case "requests": return .requests(board)
        case "task":
            guard let id = strings[idKey], !id.isEmpty else { return nil }
            return .task(board, id)
        case "sessions": return .sessions(board)
        case "session":
            guard let id = strings[idKey], !id.isEmpty else { return nil }
            return .session(board, id)
        default: return nil
        }
    }

    /// The strings of a notification's userInfo, as the system hands it back: its string
    /// values under string keys, and nothing else.
    public static func strings(_ userInfo: [AnyHashable: Any]) -> [String: String] {
        var strings: [String: String] = [:]
        for case let (key as String, value as String) in userInfo {
            strings[key] = value
        }
        return strings
    }
}

/// Whether CC may show notifications, as System Settings has it.
public enum NotificationAuthorization: String, Sendable, Equatable {
    /// macOS has not asked yet.
    case notDetermined
    /// Turned off for CC in System Settings.
    case denied
    /// Allowed, in any form macOS allows.
    case allowed
}

/// The user notification center, behind a protocol: the app's wraps the system's, and the
/// tests' records what it is handed. It posts, schedules and cancels, asks permission and
/// says what System Settings allows; it decides nothing.
public protocol CCNotificationCenter: Sendable {
    /// Shows a notification now.
    func post(_ notification: CCNotification)
    /// Shows a notification at a time, in place of one scheduled under its identifier.
    func schedule(_ notification: CCNotification, at date: Date)
    /// Takes back the notifications scheduled under these identifiers that have not shown.
    func cancel(_ identifiers: [String])
    /// Takes back every notification of a board, those still to show and those shown, in
    /// Notification Center: the board was unpaired.
    func removeAll(of board: BoardName) async
    /// Asks the person whether CC may notify them: macOS asks once, and answers the same
    /// after. Answers whether it may.
    func requestAuthorization() async -> Bool
    /// What System Settings allows now.
    func authorization() async -> NotificationAuthorization
}
