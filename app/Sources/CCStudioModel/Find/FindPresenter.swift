import CCBoardView
import Foundation

/// ⌘K's panel at one moment (CC-24): the query, the matches the core found for it with the
/// sessions the Studio holds that answer it among them (CC-69), the boards it could not
/// search, and the one line that says why there is nothing to show. ``FindPresenter`` makes it
/// from a ``FindState``; the panel lays it out and decides nothing.
public struct FindScreen: Equatable, Sendable {
    /// The query, as the field shows it.
    public let query: String
    /// The field's placeholder.
    public let placeholder: String
    /// What the field is to VoiceOver.
    public let fieldLabel: String
    /// Over the rows of an empty query: what they are. Nil for any other query.
    public let caption: String?
    /// The matches, best first: at most ``Find/rows``.
    public let rows: [FindRow]
    /// The row Return opens: the first, until a person moves. Nil while there is none.
    public let selected: FindRow.Key?
    /// 'and 12 more', under the rows, while the core left some out, or the panel left out some
    /// of the core's or the sessions' to show at most ``Find/rows``. Nil when none was left out.
    public let more: String?
    /// While the core found nothing it could search: why the list is empty. Nil while there
    /// are rows, before the first answer, and while every board is one ``unread`` names.
    public let empty: String?
    /// One line per board the core could not search: 'pow/x has not been read yet'.
    public let unread: [String]
    /// One line per board searched in its last good read, as its reads since failed: 'pow/x
    /// cannot be reached: its matches are from its last good read'.
    public let stale: [String]
    /// One line while the core cannot be asked, or did not answer: the panel then asks nothing
    /// until it can. Nil while the core answers.
    public let notice: String?
    /// What VoiceOver says once an answer is shown: '3 matches'. Nil before the first answer.
    public let summary: String?
    // CC-73: the boards' own search, which only the person's choice asks (FindBoardSearch.swift).
    /// After the rows, while the field holds words and the core runs: the line that sends them
    /// to the boards' search. Nothing selects it but the person. Nil when there is no line.
    public var search: FindRow? = nil
    /// Under that line, once the boards answered: one line a board, what it found or why it
    /// could not, in its words.
    public var boardLines: [FindBoardLine] = []
    /// What the boards found, board by board in the order they were asked, each best first: each
    /// opens its task's page.
    public var boardRows: [FindRow] = []

    /// Every row Up and Down move through, in the panel's order: the rows, the search line and
    /// what the boards found.
    public var allRows: [FindRow] {
        rows + (search.map { [$0] } ?? []) + boardRows
    }

    /// The selected row's position among every row.
    public var selectedIndex: Int? {
        selected.flatMap { key in allRows.firstIndex { $0.key == key } }
    }
}

/// One match in the panel: a task, a zone, a plan, or a pending access request, with the
/// place inside the app it opens; or, under a task in Todo, the offer of its session's start
/// (CC-60), which opens the confirmation sheet; or a session the Studio holds, this Mac's or
/// an SSH host's (CC-69), which opens where the app shows it. The panel does nothing else with
/// it.
public struct FindRow: Equatable, Sendable, Identifiable {
    /// What a row is: one of the core's matches, or a session the app found in the Studio's
    /// state (CC-69).
    public enum Kind: Hashable, Sendable, CaseIterable {
        case task, zone, plan, request
        /// This Mac's session, or an SSH host's.
        case session
        /// CC-73: the line that sends the field's words to the boards' search.
        case search
        /// CC-73: a task a board's search found.
        case related

        /// The kind of one of the core's matches.
        public init(_ kind: Find.Kind) {
            switch kind {
            case .task: self = .task
            case .zone: self = .zone
            case .plan: self = .plan
            case .request: self = .request
            }
        }
    }

    /// What a match is, across answers: the selection stays on it while it is still found.
    public struct Key: Hashable, Sendable {
        public let board: String
        public let kind: Kind
        public let id: String
        /// The row offers the task's session's start, under the task's own row (CC-60).
        public let isOffer: Bool

        public init(board: String, kind: Kind, id: String, isOffer: Bool = false) {
            self.board = board
            self.kind = kind
            self.id = id
            self.isOffer = isOffer
        }
    }

    public let key: Key
    public let kind: Kind
    /// The kind, in words, for the icon's VoiceOver label: 'Task', 'Zone', 'Plan', 'Access
    /// request', 'Session'.
    public let kindLabel: String
    /// The match's id: CC-24, schema, P-1, REQ-3; a session's task's id, or 'No task'.
    public let code: String
    /// A task's or plan's title, a zone's name, or the title of the task a request is of; who a
    /// session is: its name, its task's session, or its folder.
    public let title: String
    /// A task's state; for a request, 'Pending · CC-3'; a session's state, in the sessions
    /// page's words. Nil for a zone and a plan.
    public let detail: String?
    /// The board, `tenant/repo`, while more than one board is paired. Nil with one.
    public let board: String?
    /// What VoiceOver reads for the row: '<kind>, <id>, <title>, <state>, on <board>'.
    public let voiceOver: String
    /// Where Return or a click goes: a page inside the app, never the console.
    public let place: Place
    /// What Return or a click does in place of opening ``place`` (CC-60): a session's start,
    /// proposed to the confirmation sheet, which sends nothing until the person confirms it.
    public var offer: StudioAction? = nil
    /// Under a session's title (CC-69): what runs it and where, and that a Lead started it:
    /// 'Claude Code on this Mac', 'Codex on build-box · Started by Lead, not by you'. Nil for
    /// the core's matches.
    public var runs: String? = nil
    /// CC-73: under a task a board's search found, why it is related, in the board's words: its
    /// reason, or the files the two share. Nil for any other row.
    public var why: String? = nil
    /// CC-73: the search line's boards, `tenant/repo`: Return or a click sends the field's words
    /// to their search in place of opening ``place``, the first board's room, and the panel
    /// stays open to show what each found. Nil for any other row.
    public var asks: [String]? = nil

    public var id: Key { key }
}

/// What a person did in the panel to the selection.
public enum FindMove: Sendable {
    case up, down
}

/// What the panel holds: the query typed, the last answer shown and the query it answered,
/// the row selected, and whether the core failed to answer. Nothing of it outlives the panel.
public struct FindState: Equatable, Sendable {
    /// What the field holds.
    public var query: String
    /// The last answer shown: it stays while the next query is asked.
    public var answer: Find.Answer?
    /// The query ``answer`` answered.
    public var answeredQuery: String?
    /// The row the person chose, with Up, Down or a click: Return opens it while it is found.
    /// Nil until they choose one, and again once an answer no longer holds it: the first row
    /// is selected then.
    public var selected: FindRow.Key?
    /// The core did not answer the latest query: an error, or its five seconds passed.
    public var failed: Bool
    /// CC-73: the boards' search the person chose for the words in the field, and what it
    /// brought; nil until they choose the line, and again once the words change.
    public var boardSearch: FindBoardSearch?

    public init(
        query: String = "", answer: Find.Answer? = nil, answeredQuery: String? = nil, selected: FindRow.Key? = nil,
        failed: Bool = false, boardSearch: FindBoardSearch? = nil
    ) {
        self.query = query
        self.answer = answer
        self.answeredQuery = answeredQuery
        self.selected = selected
        self.failed = failed
        self.boardSearch = boardSearch
    }
}

/// ⌘K's words: the panel's rows from the core's answer and the sessions the Studio holds, and
/// its lines when there is nothing to show. Each row opens a place inside the app through
/// ``StudioActions/open``, but the offer of a session's start (CC-60), which proposes it
/// through ``StudioActions/decide``.
public enum FindPresenter {
    public static let placeholder = "Find tasks, sessions, zones and plans"
    public static let fieldLabel = "Find"
    /// Over what an empty query lists.
    public static let waitingCaption = "Waiting for you, then in progress"
    /// What the panel's keys do, in its foot.
    public static let keys = "↑ ↓ to choose · Return to open · Esc to close"

    /// The panel. `core`: the core's state, which decides whether it can be asked. `mac`: what a
    /// session's start needs on this Mac, whose offer follows each task in Todo while the core
    /// runs (CC-60). `sessions`: the sessions the Studio holds, found among the core's matches
    /// while the core runs (CC-69). `searchesBoards`: the panel can send the field's words to the
    /// boards' search, after its rows, when the person chooses to (CC-73).
    public static func screen(
        _ state: FindState, core: StudioCore, context: StudioContext, mac: MacSetup? = nil, sessions: FindSessions = FindSessions(),
        searchesBoards: Bool = false
    ) -> FindScreen {
        let answer = state.answer
        let query = state.answeredQuery ?? state.query
        let running = core.isRunning
        let found = answer.map {
            Self.found($0, query: query, mac: running ? mac : nil, sessions: running ? sessions : FindSessions(), context: context)
        }
        let rows = found?.rows ?? []
        // CC-73: the line that sends the words to the boards, and what they found.
        let search = searchesBoards ? searchLine(state, core: core) : nil
        let boards = search == nil ? nil : state.boardSearch
        let boardRows = boards.map { Self.boardRows($0) } ?? []
        let every = rows + (search.map { [$0] } ?? []) + boardRows
        // Until the person chooses a row, the first: never the search line, which only their
        // choice sends.
        let selected =
            state.selected.flatMap { key in every.contains { $0.key == key } ? key : nil } ?? (rows.first ?? boardRows.first)?.key
        let isEmptyQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var screen = FindScreen(
            query: state.query, placeholder: placeholder, fieldLabel: fieldLabel,
            caption: answer != nil && isEmptyQuery && !rows.isEmpty ? waitingCaption : nil,
            rows: rows, selected: selected,
            more: found.flatMap { $0.leftOut > 0 ? "and \(StudioPresenter.number($0.leftOut, context)) more" : nil },
            empty: answer.flatMap { empty($0, emptyQuery: isEmptyQuery, rows: rows) },
            unread: answer?.unread.map(unreadLine) ?? [],
            stale: answer?.stale.map(staleLine) ?? [],
            notice: notice(core, failed: state.failed),
            summary: found.map { found in
                // CC-73: and what the boards found, once they answered.
                let said = boards.flatMap { boardSummary($0, context: context) }
                return [summary(found, context: context), said].compactMap { $0 }.joined(separator: ". ")
            })
        screen.search = search
        screen.boardLines = boards.map { boardLines($0, context: context) } ?? []
        screen.boardRows = boardRows
        return screen
    }

    /// The rows of an answer, in its order: a match on a board that is not `tenant/repo`, which
    /// the core never answers, has no place, and no row. With `mac`, each task in Todo is
    /// followed by the offer of its session's start (CC-60).
    public static func rows(_ answer: Find.Answer, mac: MacSetup? = nil) -> [FindRow] {
        matches(answer, mac: mac).flatMap(\.rows)
    }

    /// The panel's rows for an answer to `query`: the core's, with each offer under its task,
    /// and the sessions that answer the same query set among them (CC-69), at most
    /// ``Find/rows`` matches.
    public static func rows(
        _ answer: Find.Answer, query: String, mac: MacSetup?, sessions: FindSessions, context: StudioContext
    ) -> [FindRow] {
        found(answer, query: query, mac: mac, sessions: sessions, context: context).rows
    }

    /// What the panel shows of an answer: its rows, how many matches they are, and how many
    /// were left out, by the core and by the panel. With no session found, the core's count, as
    /// before CC-69.
    struct Found {
        let rows: [FindRow]
        let shown: Int
        let leftOut: Int
    }

    /// One of the core's matches, as rows: its own, and the offer of its session's start under
    /// a task in Todo.
    typealias Match = (match: Find.Match, rows: [FindRow])

    /// The core's matches that have a row, in its order.
    static func matches(_ answer: Find.Answer, mac: MacSetup?) -> [Match] {
        answer.matches.compactMap { match -> Match? in
            guard let row = row(match, showsBoard: answer.paired.count > 1) else { return nil }
            guard let mac, let offer = startOffer(match, under: row, mac: mac) else { return (match, [row]) }
            return (match, [row, offer])
        }
    }

    /// The core's matches and the sessions that answer the same query, as one list, best first
    /// (CC-69).
    ///
    /// A session ranks as the core ranks a task (``FindRank``): exact when its task's id is the
    /// query, or its number is, for a query of digits only; then as the core ranks a title, by
    /// the best of its name, its task's title, its folder's name and path, and its branch: it
    /// starts with the query, a word of it does, or it holds it. The core's answer is in its
    /// order, not ranked: each of its matches' rank is worked out again from its id and title,
    /// never better than the rank of the match before it, so that the core's order is never
    /// broken. Each session then comes after every match of the core's that ranks as well or
    /// better, and before the first that ranks worse: the core's rows come first within a rank,
    /// and stay in the core's order; the sessions within a rank are this Mac's first, then each
    /// host's in the order the person named them, each in the order the core listed them. A
    /// query of spaces only lists what waits, and no session.
    ///
    /// The whole list holds at most ``Find/rows`` matches, an offer going with its task: what
    /// it leaves out is counted with what the core left out, in 'and 12 more'.
    static func found(_ answer: Find.Answer, query: String, mac: MacSetup?, sessions: FindSessions, context: StudioContext) -> Found {
        let core = matches(answer, mac: mac)
        let q = FindRank.fold(query: query)
        let sessions = sessionRows(sessions, query: q, paired: answer.paired, showsBoard: answer.paired.count > 1, context: context)
        guard !sessions.isEmpty else {
            return Found(rows: core.flatMap(\.rows), shown: answer.matches.count, leftOut: answer.leftOut)
        }
        var ranked: [(rank: FindRank, rows: [FindRow])] = []
        var previous = FindRank.exact
        for match in core {
            previous = max(previous, FindRank.of(match.match, q) ?? previous)
            ranked.append((previous, match.rows))
        }
        var merged: [[FindRow]] = []
        var next = 0
        for session in sessions {
            while next < ranked.count, ranked[next].rank <= session.rank {
                merged.append(ranked[next].rows)
                next += 1
            }
            merged.append([session.row])
        }
        merged += ranked[next...].map(\.rows)
        let shown = min(merged.count, Find.rows)
        return Found(rows: merged.prefix(shown).flatMap { $0 }, shown: shown, leftOut: answer.leftOut + merged.count - shown)
    }

    /// Start a session…, under a task in Todo (CC-60): the confirmation sheet, or, while the app
    /// lacks what a start needs, the sessions page, saying which. Nil for any other match.
    static func startOffer(_ match: Find.Match, under row: FindRow, mac: MacSetup) -> FindRow? {
        guard match.kind == .task, match.state == "Todo", let board = BoardName(match.board) else { return nil }
        let write = SessionOfferPresenter.write(.start, board: board, task: match.id, title: match.title, mac: mac)
        let detail =
            write == nil
            ? "First choose \(SessionOfferPresenter.needsWords(mac.startNeeds(board), board: board))" : "In a worktree of its own"
        let spoken = write == nil ? "\(detail), on Agent sessions" : "\(detail), after \(WriteSheetPresenter.confirmation)"
        let on = row.board.map { ", on \($0)" } ?? ""
        var offer = FindRow(
            key: FindRow.Key(board: match.board, kind: .task, id: match.id, isOffer: true), kind: .task, kindLabel: kindLabel(.task),
            code: match.id, title: SessionOfferPresenter.start, detail: detail, board: row.board,
            voiceOver: "Start a session for \(match.id), \(row.title)\(on). \(spoken)", place: write == nil ? .sessions(board) : row.place)
        offer.offer = write.map { .decide($0) }
        return offer
    }

    /// One match: its kind, id, title and state, the board while more than one is paired, and
    /// the place inside the app it opens. A task opens its page, a plan its page, a zone the
    /// board's zone map and a request the board's access requests.
    public static func row(_ match: Find.Match, showsBoard: Bool) -> FindRow? {
        guard let board = BoardName(match.board) else { return nil }
        let place: Place
        let detail: String?
        let spokenDetail: String?
        var title = match.title
        switch match.kind {
        case .task:
            place = .task(board, match.id)
            detail = match.state.flatMap { $0.isEmpty ? nil : $0 }
            spokenDetail = detail
        case .zone:
            place = .zones(board)
            detail = nil
            spokenDetail = nil
        case .plan:
            place = .plan(board, match.id)
            detail = nil
            spokenDetail = nil
        case .request:
            place = .requests(board)
            let task = match.taskId ?? ""
            if title.isEmpty { title = task }
            detail = task.isEmpty ? "Pending" : "Pending · \(task)"
            spokenDetail = task.isEmpty ? "pending" : "pending, for \(task)"
        }
        let shownBoard = showsBoard ? match.board : nil
        let kind = FindRow.Kind(match.kind)
        let label = kindLabel(kind)
        let spoken = [label, match.id, title, spokenDetail, shownBoard.map { "on \($0)" }].compactMap { $0 }.filter { !$0.isEmpty }
        return FindRow(
            key: FindRow.Key(board: match.board, kind: kind, id: match.id), kind: kind, kindLabel: label,
            code: match.id, title: title, detail: detail, board: shownBoard, voiceOver: spoken.joined(separator: ", "),
            place: place)
    }

    /// The kind, in words.
    public static func kindLabel(_ kind: FindRow.Kind) -> String {
        switch kind {
        case .task: "Task"
        case .zone: "Zone"
        case .plan: "Plan"
        case .request: "Access request"
        case .session: "Session"
        // CC-73
        case .search: "Search the boards"
        case .related: "Found by a board's search"
        }
    }

    /// Why a board was not searched: it has not been read yet, and why when a read failed;
    /// or its key stopped working.
    public static func unreadLine(_ unread: Find.Board) -> String {
        let board = unread.board
        switch unread.status {
        case .unchecked, .ok, .updating: return "\(board) has not been read yet"
        case .notPaired: return "\(board) is not paired any more: pair it again to search it"
        case .unreachable: return "\(board) has not been read yet: it cannot be reached"
        case .paused: return "\(board) has not been read yet: it asked this Mac to slow down"
        case .wrongBoard: return "\(board) has not been read yet: there is no board at its address"
        case .tooOld: return "\(board) has not been read yet: it needs a newer CC"
        case .outsidePerimeter: return "\(board) has not been read yet: something stands between this Mac and the board"
        case .rejected: return "\(board) has not been read yet: it refused this Mac's read"
        }
    }

    /// The line of a board the core searched in its last good read, as its reads since
    /// failed: why, in the words of the Studio's line for the board, and that its matches are
    /// from that read.
    public static func staleLine(_ stale: Find.Board) -> String {
        let board = stale.board
        let why =
            switch stale.status {
            case .unreachable: "\(board) cannot be reached"
            case .paused: "\(board) asked this Mac to slow down"
            case .wrongBoard: "\(board) is not a board at this address"
            case .tooOld: "\(board) needs a newer CC"
            case .outsidePerimeter: "Something stands between this Mac and \(board)"
            case .rejected: "\(board) refused this Mac's read"
            // The core names only a board whose last read failed; for any other, the line still
            // says its matches are older.
            case .unchecked, .ok, .updating, .notPaired: "\(board) is not current"
            }
        return "\(why): its matches are from its last good read"
    }

    /// Why an answer holds no row, unless every board is one it could not search, whose lines
    /// say why.
    static func empty(_ answer: Find.Answer, emptyQuery: Bool, rows: [FindRow]) -> String? {
        guard rows.isEmpty else { return nil }
        if answer.paired.isEmpty { return StudioPresenter.emptyRoom.title }
        let unread = Set(answer.unread.map(\.board))
        let searched = answer.paired.filter { !unread.contains($0) }
        guard let first = searched.first else { return nil }
        if emptyQuery { return "Nothing waits for you, and nothing is in progress" }
        return searched.count == 1 ? "No matches on \(first)" : "No matches on \(searched.count) boards"
    }

    /// The core cannot be asked, or did not answer the latest query.
    static func notice(_ core: StudioCore, failed: Bool) -> String? {
        switch core {
        case .starting: return "CC's core is starting: find searches once it answers."
        case .stopped: return "CC's core is not running, so find cannot search."
        case .running: return failed ? "CC's core did not answer: type again to search again." : nil
        }
    }

    /// What VoiceOver says of an answer: the matches shown, sessions among them, and how many
    /// were left out.
    static func summary(_ found: Found, context: StudioContext) -> String {
        let shown = found.shown
        guard shown > 0 else { return "No matches" }
        let matches = "\(StudioPresenter.number(shown, context)) \(shown == 1 ? "match" : "matches")"
        return found.leftOut > 0 ? "\(matches), and \(StudioPresenter.number(found.leftOut, context)) more" : matches
    }
}
