import CCBoardView
import Foundation

/// This Mac's agent sessions as a world tables them (CC-63): every session in a paired board's
/// checkouts, each with its sessions page's words, or the page's line in their place while they
/// are not read. The sessions are the Mac's, as the core learned them: nothing here starts,
/// stops or types into one.
public struct WorldSessions: Equatable, Sendable {
    /// Board by board, in the sidebar's order, and on each board as its sessions page lists
    /// them: those with a task, then the Leads, each in the core's order, the newest state first.
    public var rows: [WorldSession] = []
    /// What stands in the rows' place while there are none: the sessions page's line while the
    /// core does not run or has not reported them, or that no session is in a paired board's
    /// checkout. Nil while there are rows.
    public var line: WorldSessionsLine? = nil
    /// '3 more sessions on this Mac are not listed here': those the core left out of what it
    /// reported, and those that have not ended in no paired board's checkout. Nil when none.
    public var more: String? = nil

    public init(rows: [WorldSession] = [], line: WorldSessionsLine? = nil, more: String? = nil) {
        self.rows = rows
        self.line = line
        self.more = more
    }
}

/// The line that stands in the sessions' place: its words, its tone when it is a warning, and
/// whether it says they are being read.
public struct WorldSessionsLine: Equatable, Sendable {
    public let text: String
    public let tone: StudioTone?
    public let isReading: Bool

    public init(text: String, tone: StudioTone? = nil, isReading: Bool = false) {
        self.text = text
        self.tone = tone
        self.isReading = isReading
    }
}

/// One session in a paired board's checkouts, in its sessions page's words, cut into what a
/// table's columns show: who it is, what it runs, its task, its state and since when, its
/// task's grant, and what it waits for.
public struct WorldSession: Equatable, Sendable, Identifiable {
    /// What a session is across screens: its board, and the core's id for it.
    public struct Key: Hashable, Sendable {
        public let board: BoardName
        public let id: String

        public init(board: BoardName, id: String) {
            self.board = board
            self.id = id
        }
    }

    public let key: Key
    /// Its name, as Claude Code's list gives one, or its folder's: the page's title for its row.
    public let agent: String
    /// 'Claude Code', or 'Codex' (CC-65), as the sessions page names it.
    public let engine: String
    /// Its task's id, such as CC-14: nil for a Lead, on a branch that binds no task.
    public let task: String?
    /// Its state, as the page's chip says it: 'Working', 'Needs you', 'Idle'.
    public let state: Chip
    /// How long its state has lasted, in the page's units: '4 min'. Nil when the core gave no
    /// time the app could read, and for a Codex session whose state nothing reports (CC-65).
    public let lasted: String?
    /// What it waits for, in the page's words for it: 'your permission', 'your answer'. Nil
    /// unless it waits on the person.
    public let waitingFor: String?
    /// When it began to wait, as the room words a time: '2 min ago'. Nil unless it waits.
    public let waitingSince: String?
    /// Its task's grant: '3h 12m left', 'Expired', 'No grant', 'Not read yet'. Nil for a Lead,
    /// and for a task the board's view does not hold In Progress.
    public let grant: String?
    /// The grant's tone, when it needs one: an expired grant's warning.
    public let grantTone: StudioTone?
    /// Whether it has not ended.
    public let isRunning: Bool
    /// What VoiceOver reads: its row's words on the sessions page, then, with more than one board
    /// paired, its board.
    public let voiceOver: String
    /// Where it opens: its board's agent sessions, the page that lists it, until a session has a
    /// page of its own.
    public let place: Place

    public var id: Key { key }
    public var board: BoardName { key.board }
    /// Whether it waits on the person: for a permission, an answer, a plan or a form.
    public var waitsOnPerson: Bool { waitingFor != nil }
}

/// What happened on the paired boards (CC-63): the boards' own events their views hold, which
/// the app's notifications announce, newest first across the boards.
public struct WorldEvents: Equatable, Sendable {
    /// Newest first, by the time the board wrote each; at one time, board by board in the
    /// sidebar's order, each board's in its view's order.
    public var rows: [WorldEvent] = []
    /// How many older events the boards' views no longer hold: they count them, and name none.
    public var leftOut = 0
    /// What stands in the rows' place while there are none. Nil while there are rows.
    public var empty: String? = nil

    public init(rows: [WorldEvent] = [], leftOut: Int = 0, empty: String? = nil) {
        self.rows = rows
        self.leftOut = leftOut
        self.empty = empty
    }
}

/// One event of a board's, as its notification words it: what happened, to which task, and when.
public struct WorldEvent: Equatable, Sendable, Identifiable {
    /// What an event is across screens: its board, and what tells it from the board's others.
    public struct Key: Hashable, Sendable {
        public let board: BoardName
        public let id: String

        public init(board: BoardName, id: String) {
            self.board = board
            self.id = id
        }
    }

    public let key: Key
    /// The task it happened to, such as CC-14.
    public let task: String
    /// What happened, in its notification's title, its board left to the board's column:
    /// 'CC-1431 was closed', 'Access approved'.
    public let title: String
    /// Its notification's words under the title: the task's title, or what a decision was on:
    /// 'CC-7: write on The core'. Empty when the board's view holds none.
    public let detail: String
    /// When the board wrote it, as the room words a time: '12 min ago'. Nil when the app cannot
    /// read the time.
    public let ago: String?
    /// What VoiceOver reads: the notification's words, then when.
    public let voiceOver: String
    /// Where it opens: its notification's place, the task's page or the board's access requests.
    public let place: Place

    public var id: Key { key }
    public var board: BoardName { key.board }
}

extension WorldPresenter {
    // MARK: - The sessions (CC-63)

    /// This Mac's sessions in the paired boards' checkouts, as their boards' sessions pages list
    /// and word them, or the page's line while the core does not run or has not reported them.
    static func sessions(_ state: StudioState, context: StudioContext) -> WorldSessions {
        guard state.core.isRunning else {
            return WorldSessions(line: WorldSessionsLine(text: coreStopped, tone: .warning))
        }
        guard let view = state.sessions else {
            return WorldSessions(line: WorldSessionsLine(text: reading, isReading: true))
        }
        let byId = Dictionary(view.sessions.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let several = state.boards.count > 1
        var rows: [WorldSession] = []
        for board in state.boards {
            let mine = state.sessions(on: board)
            let boardView = state.views[board]?.view
            // The page's order: those with a task, then the Leads, each in the core's order.
            for session in mine.filter({ $0.task != nil }) + mine.filter({ $0.task == nil }) {
                rows.append(self.session(session, board: board, boardView: boardView, sessions: byId, several: several, context: context))
            }
        }
        let paired = Set(state.boards.map(\.description))
        let elsewhere = view.sessions.rows.filter { $0.state != .ended && !paired.contains($0.board ?? "") }.count
        let unlisted = elsewhere + view.sessions.leftOut
        let more =
            unlisted == 0
            ? nil
            : unlisted == 1
                ? "1 more session on this Mac is not listed here"
                : "\(StudioPresenter.number(unlisted, context)) more sessions on this Mac are not listed here"
        guard !rows.isEmpty else {
            let none =
                state.boards.count == 1
                ? "No session on this Mac is in a checkout of \(state.boards[0]) now."
                : "No session on this Mac is in a checkout of a paired board now."
            return WorldSessions(line: WorldSessionsLine(text: none), more: more)
        }
        return WorldSessions(rows: rows, more: more)
    }

    /// What the sessions page says while the core does not run: the sessions are not read.
    static let coreStopped = "CC's core is not running, so this Mac's sessions are not read until it runs."
    /// What it says until the core reports them.
    static let reading = "Reading this Mac's sessions…"

    /// A session, in its row's words on its board's sessions page.
    static func session(
        _ session: SessionsView.Session, board: BoardName, boardView: BoardView.Snapshot?, sessions: [String: SessionsView.Session],
        several: Bool, context: StudioContext
    ) -> WorldSession {
        let since = PairingPresenter.date(session.since)
        let waits = session.state == .waiting
        let grant = session.task.flatMap { task in boardView?.inProgress?.rows.first { $0.id == task }?.grant }.map {
            grantWords($0, now: context.now)
        }
        let row = SessionsPresenter.row(session, board: board, boardView: boardView, sessions: sessions, context: context)
        return WorldSession(
            key: WorldSession.Key(board: board, id: session.id), agent: SessionsPresenter.agentName(session),
            engine: SessionsPresenter.engineName(session.engine), task: session.task, state: SessionsPresenter.stateChip(session.state),
            // CC-65: a state nothing reports has lasted no time the app can say.
            lasted: session.state == .notReported ? nil : since.map { SessionsPresenter.lasted($0, context: context) },
            waitingFor: waits ? waitingFor(session.waitingFor) : nil,
            waitingSince: waits ? since.map { StudioPresenter.ago($0, context: context) } : nil, grant: grant?.text,
            grantTone: grant?.tone, isRunning: session.state != .ended,
            voiceOver: several ? "\(row.voiceOver), on \(board)" : row.voiceOver,
            // A session CC started opens its own place (CC-60), as its row on the sessions page does;
            // any other, the board's sessions page, which lists it.
            place: session.task.flatMap { session.startedBy == .cc ? .session(board, $0) : nil } ?? .sessions(board))
    }

    /// What a session waits for, as the page words it after 'Waiting 2 min for': 'your
    /// permission', 'you to approve its plan'.
    static func waitingFor(_ wait: SessionsView.Wait?) -> String {
        let words = SessionsPresenter.waitWords(wait)
        return words.hasPrefix("for ") ? String(words.dropFirst("for ".count)) : words
    }

    /// A grant in a column of its own, headed 'Grant left', as the task page's Grant fact words
    /// it: '3h 12m left', 'Expired', 'No grant' or 'Not read yet'.
    static func grantWords(_ grant: BoardView.Grant, now: Date) -> (text: String, tone: StudioTone?) {
        let held = StudioPresenter.grant(grant, now: now)
        switch grant {
        case .unread: return ("Not read yet", nil)
        case .noGrant: return ("No grant", nil)
        case .granted:
            let text = held.tone == .warning ? "Expired" : held.text.replacingOccurrences(of: "Grant · ", with: "").uppercasedFirst
            return (text, held.tone)
        }
    }

    // MARK: - The events (CC-63)

    /// What happened on the paired boards, newest first: each board's own events its view holds,
    /// in its notification's words. A board whose key stopped working shows none of its view, as
    /// its room shows none.
    static func events(_ state: StudioState, context: StudioContext) -> WorldEvents {
        var found: [(at: Date?, event: WorldEvent)] = []
        var leftOut = 0
        var held = false
        for board in state.boards where !state.isNotPaired(board) {
            guard let list = state.views[board]?.view.events else { continue }
            held = true
            leftOut += list.leftOut
            for row in list.rows {
                let at = PairingPresenter.date(row.t)
                found.append((at, event(row, board: board, at: at, context: context)))
            }
        }
        // Newest first; at one time, or with none the app can read, in the order found. The sort
        // is stable: the boards' order, and each view's.
        let rows = found.enumerated().sorted { one, other in
            let a = one.element.at ?? .distantPast
            let b = other.element.at ?? .distantPast
            return a != b ? a > b : one.offset < other.offset
        }.map(\.element.event)
        guard rows.isEmpty else { return WorldEvents(rows: rows, leftOut: leftOut) }
        return WorldEvents(leftOut: leftOut, empty: held ? noEvents : eventsNotRead)
    }

    /// What the events say while every board's view holds a list of them, with nothing in it.
    static let noEvents = "Nothing has happened on a board since CC began to follow it"
    /// What they say while no board's view holds a list of them yet.
    static let eventsNotRead = "No events read yet"

    /// One event, in its notification's words.
    static func event(_ event: BoardView.Event, board: BoardName, at: Date?, context: StudioContext) -> WorldEvent {
        let notification = NotificationPresenter.event(board, event)
        let onBoard = " on \(board)"
        let title =
            notification.title.hasSuffix(onBoard) ? String(notification.title.dropLast(onBoard.count)) : notification.title
        let ago = at.map { StudioPresenter.ago($0, context: context) }
        let heard = [notification.title, notification.subtitle ?? "", notification.body, ago ?? ""].filter { !$0.isEmpty }
        return WorldEvent(
            key: WorldEvent.Key(board: board, id: NotificationPresenter.eventKey(event)), task: event.taskId, title: title,
            detail: notification.body, ago: ago, voiceOver: heard.joined(separator: ", "), place: notification.place)
    }
}
