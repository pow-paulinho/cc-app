import CCBoardView
import CCSessions
import Foundation

/// The Island at one moment (CC-28): the small black panel at the top of the screen, joined to
/// the notch where the Mac has one (CC-78). Collapsed, it shows the CC mark and how many things
/// wait for the owner across the paired boards, in the wings beside the notch; opened, each
/// board with 'N waiting · M working' and its newest access request and hand-in, and since
/// CC-67 each question of the sessions the owner started. ``IslandPresenter`` makes it from the
/// same ``StudioState`` the menu and the Studio draw; the panel lays it out and decides nothing.
public struct IslandScreen: Equatable, Sendable {
    /// The Island collapsed: the mark, and what waits.
    public let collapsed: IslandCollapsed
    /// The Island opened: a part per board the Studio lists, in its order.
    public let boards: [IslandBoard]
    /// What the opened Island says while no board is paired. Nil while one is.
    public let empty: String?

    /// Every row of the opened Island, in reading order: what Up and Down move through.
    public var rows: [IslandRow] {
        boards.flatMap { [$0.header] + $0.latest }
    }
}

/// The Island collapsed: the CC mark, and how many things wait across the paired boards.
public struct IslandCollapsed: Equatable, Sendable {
    /// '7 waiting': nil while nothing waits, and until a board has been read.
    public let count: String?
    /// The count in the wing right of the notch (CC-78), which has room for three digits: '7',
    /// and past 999, '999+'. Nil exactly while ``count`` is: the Island is then the notch alone.
    public let glance: String?
    /// What VoiceOver reads for it: 'CC, 7 waiting', 'CC, nothing waiting', 'CC, not read yet'
    /// or 'CC, no board is paired'.
    public let voiceOver: String
}

/// One board in the opened Island: its row, why its counts may not be current, its newest
/// access request and hand-in, and its questions (CC-67).
public struct IslandBoard: Equatable, Sendable, Identifiable {
    public let board: BoardName
    /// The board's name, with 'N waiting · M working' once its counts are known, opening its
    /// room. VoiceOver reads it as the menu reads the board's row.
    public let header: IslandRow
    /// The menu's own line for why the counts may not be current: 'Cannot be reached · last
    /// good read at 14:02', 'Reading for the first time…'. Nil while the board reads as it should.
    public let status: String?
    /// The newest pending access request, the newest task In Review and each question of the
    /// sessions the owner started (CC-67), newest first: none while nothing waits.
    public let latest: [IslandRow]
    /// What waits on the board, as the menu counts it, its questions among it (CC-67), which the
    /// collapsed Island adds up: nil while the menu shows no counts for it.
    public let waiting: Int?

    public var id: BoardName { board }
}

/// A row of the opened Island, with the place inside the app it opens. The Island does
/// nothing else with it: it never decides.
public struct IslandRow: Equatable, Sendable, Identifiable {
    /// What a row is.
    public enum Kind: Hashable, Sendable {
        /// A board: its room.
        case board
        /// A pending access request: the board's access requests.
        case request
        /// A task handed in, In Review: its page.
        case handIn
        /// A session the owner started waits for them (CC-67): the session's place.
        case question
    }

    /// What a row is across screens: the keyboard's choice stays on it while it is shown.
    public struct Key: Hashable, Sendable {
        public let board: BoardName
        public let kind: Kind
        /// The request's or the task's id, or the session's for a question; empty for a board.
        public let id: String

        public init(board: BoardName, kind: Kind, id: String) {
            self.board = board
            self.kind = kind
            self.id = id
        }
    }

    public let key: Key
    /// The row's words: the board's name; a request's id and what it asks for; a task's id and
    /// title; who asks and what for (CC-67).
    public let title: String
    /// At the row's end: 'N waiting · M working' for a board, once its counts are known; how
    /// long ago a request was made, a task was updated in review, or a session began to wait.
    public let detail: String?
    /// What VoiceOver reads for the row.
    public let voiceOver: String
    /// Where a click or Return goes: a page inside the app, never the console.
    public let place: Place
    /// Under a question's words, 'Answer in its terminal' (CC-67); nil for every other row.
    public var note: String? = nil

    public var kind: Kind { key.kind }
    public var id: Key { key }
}

/// What a person did to the Island's choice of row, from the keyboard.
public enum IslandMove: Sendable {
    case up, down
}

/// The Island, from the Studio's state. Each board's counts and status line are the menu's
/// own (``MenuPresenter/section(_:held:core:unheld:questions:context:)`` and
/// ``MenuPresenter/tally(_:questions:)``), so the menu and the Island never disagree.
public enum IslandPresenter {
    /// The panel's name, which VoiceOver reads.
    public static let title = "Island"
    /// The menu's setting that shows the Island or takes it away.
    public static let settingText = "Show the Island"
    /// The menu's row that opens it from the keyboard.
    public static let openText = "Open the Island"
    /// What VoiceOver says a click on the collapsed Island does.
    public static let openHint = "Opens the Island"
    /// What VoiceOver says a click on the band of the open Island does.
    public static let closeHint = "Closes the Island"

    /// The whole Island.
    public static func screen(_ state: StudioState, context: StudioContext) -> IslandScreen {
        let boards = state.boards.map { board in
            self.board(
                board, held: state.views[board], core: state.core, unheld: state.isUnheld(board),
                questions: state.questions(on: board), context: context)
        }
        return IslandScreen(
            collapsed: collapsed(boards, context: context), boards: boards,
            empty: boards.isEmpty ? StudioPresenter.emptyRoom.title : nil)
    }

    /// The Island collapsed: the total waiting across the boards whose counts the menu shows.
    /// A board whose key stopped working counts for nothing, as in the menu; one that cannot
    /// be reached counts its last good read, as the menu shows it.
    static func collapsed(_ boards: [IslandBoard], context: StudioContext) -> IslandCollapsed {
        guard !boards.isEmpty else { return IslandCollapsed(count: nil, glance: nil, voiceOver: "CC, no board is paired") }
        let counted = boards.compactMap(\.waiting)
        guard !counted.isEmpty else { return IslandCollapsed(count: nil, glance: nil, voiceOver: "CC, not read yet") }
        let total = counted.reduce(0, +)
        guard total > 0 else { return IslandCollapsed(count: nil, glance: nil, voiceOver: "CC, nothing waiting") }
        let count = "\(number(total, context)) waiting"
        let glance = total > glanceCap ? "\(number(glanceCap, context))+" : number(total, context)
        return IslandCollapsed(count: count, glance: glance, voiceOver: "CC, \(count)")
    }

    /// The most the wing beside the notch counts (CC-78): past it, it says '999+'. VoiceOver,
    /// and the open Island's boards, say the whole count.
    static let glanceCap = 999

    /// One board: its row, the menu's line for it, its newest request and hand-in, and its
    /// `questions` (CC-67), ``StudioState/questions(on:)``. `unheld`: the core holds no key for
    /// it, so nothing reads it.
    public static func board(
        _ board: BoardName, held: StudioState.Held?, core: StudioCore, unheld: Bool = false,
        questions: [SessionsView.Session] = [], context: StudioContext
    ) -> IslandBoard {
        let section = MenuPresenter.section(
            board, held: held, core: core, unheld: unheld, questions: questions.count, context: context)
        // The menu shows a board's counts, and its rows, exactly while it shows its parts:
        // never for a board whose key stopped working, nor one not read yet.
        let view = section.parts == nil ? nil : held?.view
        let tally = view.flatMap { MenuPresenter.tally($0, questions: questions.count) }
        let counts = tally.map { "\(number($0.waiting, context)) waiting · \(number($0.working, context)) working" }
        let header = IslandRow(
            key: IslandRow.Key(board: board, kind: .board, id: ""), title: board.description, detail: counts,
            voiceOver: section.header.voiceOver, place: .room(board))
        return IslandBoard(
            board: board, header: header, status: section.status,
            latest: view.map { latest($0, board: board, questions: questions, context: context) } ?? [], waiting: tally?.waiting)
    }

    /// The board's newest pending access request, its newest task In Review and each of its
    /// questions (CC-67), newest first. A row with no time goes after one with a time; with the
    /// same time, or none, the request comes first, then the hand-in, then the questions in the
    /// core's order.
    static func latest(
        _ view: BoardView.Snapshot, board: BoardName, questions: [SessionsView.Session] = [], context: StudioContext
    ) -> [IslandRow] {
        var rows: [(row: IslandRow, at: Date?)] = []
        if let newest = newest(view.requests?.rows ?? [], at: { $0.createdAt }) {
            rows.append((request(newest.row, board: board, at: newest.at, context: context), newest.at))
        }
        if let newest = newest(view.inReview?.rows ?? [], at: { $0.updatedAt }) {
            rows.append((handIn(newest.row, board: board, at: newest.at, context: context), newest.at))
        }
        for question in questions {
            rows.append((QuestionPresenter.islandRow(question, board: board, context: context), QuestionPresenter.since(question)))
        }
        let order = rows.indices.sorted { first, second in
            switch (rows[first].at, rows[second].at) {
            case (let one?, let other?) where one != other: one > other
            case (.some, nil): true
            case (nil, .some): false
            default: first < second
            }
        }
        return order.map { rows[$0].row }
    }

    /// The newest of a list's rows by the time `at` reads: the core lists them newest first,
    /// so the first, unless a later row carries a later time, or the first carries none and
    /// another does.
    static func newest<Row>(_ rows: [Row], at time: (Row) -> String?) -> (row: Row, at: Date?)? {
        var best: (row: Row, at: Date?)?
        for row in rows {
            let at = time(row).flatMap(PairingPresenter.date)
            guard let current = best else {
                best = (row, at)
                continue
            }
            if let at, current.at.map({ at > $0 }) ?? true { best = (row, at) }
        }
        return best
    }

    /// A pending access request: 'REQ-12 · write to schema', with how long ago it was made. It
    /// opens the board's access requests, where it waits on a decision; VoiceOver reads
    /// 'Access request, REQ-12, write to schema, for CC-14, 30 min ago'.
    public static func request(
        _ request: BoardView.AccessRequest, board: BoardName, at: Date?, context: StudioContext
    ) -> IslandRow {
        let asks = "\(request.mode.rawValue) to \(request.zoneId)"
        let age = at.map { StudioPresenter.ago($0, context: context) }
        return IslandRow(
            key: IslandRow.Key(board: board, kind: .request, id: request.id), title: "\(request.id) · \(asks)", detail: age,
            voiceOver: ["Access request", request.id, asks, "for \(request.taskId)", age].compactMap { $0 }.joined(separator: ", "),
            place: .requests(board))
    }

    /// A task handed in, In Review: 'CC-12 · Its title', with how long ago it was last updated,
    /// which is when it was handed in unless it was changed in review since: the board's view
    /// carries no other time. It opens the task's page; VoiceOver reads 'Hand-in, CC-12, Its
    /// title, In Review, 2 h ago'.
    public static func handIn(_ task: BoardView.ReviewTask, board: BoardName, at: Date?, context: StudioContext) -> IslandRow {
        let age = at.map { StudioPresenter.ago($0, context: context) }
        return IslandRow(
            key: IslandRow.Key(board: board, kind: .handIn, id: task.id), title: "\(task.id) · \(MenuPresenter.cut(task.title))",
            detail: age, voiceOver: ["Hand-in", task.id, task.title, "In Review", age].compactMap { $0 }.joined(separator: ", "),
            place: .task(board, task.id))
    }

    static func number(_ value: Int, _ context: StudioContext) -> String {
        StudioPresenter.number(value, context)
    }
}
