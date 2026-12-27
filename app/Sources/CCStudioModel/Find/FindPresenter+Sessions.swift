import CCBoardView
import CCSessions
import Foundation

// ⌘K's sessions (CC-69): this Mac's and the named SSH hosts', as the Studio's state holds them,
// matched in the app by their name, their task's id and title, their folder and their branch,
// and set among the core's matches by the rank the core gives a task. A session's row says who
// it is, its task, its state in the sessions page's words, and where it runs; Return or a click
// opens it where the app shows it. Nothing here starts, stops or answers a session, and nothing
// is sent to one.

extension FindPresenter {
    /// Where this Mac's sessions run, in a row: 'Claude Code on this Mac', and since CC-65 'Codex on
    /// this Mac', each in the sessions page's name for its engine.
    public static let thisMac = "this Mac"

    /// The sessions that answer the folded query `q`, best first, each with its rank: on a board
    /// of `paired`, the boards the core searched. Within a rank, this Mac's first, then each
    /// host's in the order the person named them in Machines, each in the order the core listed
    /// them. None for an empty query, which lists what waits for the person, not sessions.
    static func sessionRows(
        _ sessions: FindSessions, query q: String, paired: [String], showsBoard: Bool, context: StudioContext
    ) -> [(rank: FindRank, row: FindRow)] {
        guard !q.isEmpty, !sessions.isEmpty else { return [] }
        let paired = Set(paired)
        let mac = sessions.mac.map(FoundSession.Source.mac)
        let hosts = sessions.hosts.flatMap { host in host.sessions.map { FoundSession.Source.host(host.host, $0) } }
        let found = (mac + hosts).compactMap { FoundSession($0, in: sessions, paired: paired) }
        let ranked = found.enumerated().compactMap { order, session in session.rank(q).map { (rank: $0, order: order, session: session) } }
        return ranked.sorted { ($0.rank, $0.order) < ($1.rank, $1.order) }.map {
            (rank: $0.rank, row: $0.session.row(showsBoard: showsBoard, context: context))
        }
    }
}

/// A session as ⌘K matches it and words its row: this Mac's or a host's, on a board the core
/// searched. Its words are made only once it answers the query.
struct FoundSession {
    /// What the core reported of it: one of this Mac's sessions, or a host's, by the host's name.
    enum Source {
        case mac(SessionsView.Session)
        case host(String, HostsView.Session)
    }

    let source: Source
    let board: BoardName
    /// Its task's title, when the board's view holds the task.
    let title: String?

    /// The session, on a board of `paired`; nil off them, or in no board's folder.
    init?(_ source: Source, in sessions: FindSessions, paired: Set<String>) {
        let name: String? =
            switch source {
            case .mac(let session): session.board
            case .host(_, let session): session.board
            }
        guard let name, paired.contains(name), let board = BoardName(name) else { return nil }
        self.source = source
        self.board = board
        let task: String? =
            switch source {
            case .mac(let session): session.task
            case .host(_, let session): session.task
            }
        title = sessions.title(task, on: board)
    }

    /// What tells it from the board's other sessions in the panel: the core's id for this
    /// Mac's, '<host> <process>' for a host's, as the sessions page's rows are told apart.
    var id: String {
        switch source {
        case .mac(let session): session.id
        case .host(let host, let session): "\(host) \(session.pid)"
        }
    }

    /// The host it runs on: nil for this Mac.
    var host: String? {
        switch source {
        case .mac: nil
        case .host(let host, _): host
        }
    }

    /// Its name, as Claude Code's list gives one: this Mac's only.
    var name: String? {
        switch source {
        case .mac(let session): session.name
        case .host: nil
        }
    }

    /// Its task's id: nil for a Lead, on a branch that binds no task.
    var task: String? {
        switch source {
        case .mac(let session): session.task
        case .host(_, let session): session.task
        }
    }

    /// Its folder, on the machine it runs on.
    var cwd: String {
        switch source {
        case .mac(let session): session.cwd
        case .host(_, let session): session.cwd
        }
    }

    var branch: String? {
        switch source {
        case .mac(let session): session.branch
        case .host(_, let session): session.branch
        }
    }

    /// What it runs, in the sessions page's words: 'Claude Code', 'Codex'.
    var engine: String {
        switch source {
        case .mac(let session): SessionsPresenter.engineName(session.engine)
        case .host(_, let session): SessionsPresenter.engineName(session.engine)
        }
    }

    /// A Lead started it, not the person.
    var byLead: Bool {
        switch source {
        case .mac(let session): session.startedBy == .lead
        case .host(_, let session): session.startedBy == .lead
        }
    }

    /// Where Return or a click goes. This Mac's session opens its place, a task's session
    /// (CC-60); a host's its task's page, as Machines' rows do. A Lead, which has no task and no
    /// place of its own, opens the board's sessions page, which lists it.
    var place: Place {
        switch source {
        case .mac(let session): session.task.map { .session(board, $0) } ?? .sessions(board)
        case .host(_, let session): session.task.map { .task(board, $0) } ?? .sessions(board)
        }
    }

    /// Its state and since when, in the sessions page's words: 'Waiting 2 min for your
    /// permission', 'Turn ended 12 min ago'; a host's, 'Running for 9 min', as Machines' rows say.
    /// A codex CC did not start (CC-65) runs in a state nothing reports: 'Not reported', as its
    /// chip on the sessions page says, whose line says why at more length than the row holds.
    func state(_ context: StudioContext) -> String {
        switch source {
        case .mac(let session) where session.state == .notReported: SessionsPresenter.stateChip(session.state).text
        case .mac(let session): SessionsPresenter.stateWords(session, context: context)
        case .host(_, let session): SessionsPresenter.runningWords(session, context: context)
        }
    }

    /// Who it is: its name, else its task's session, else its folder.
    var who: String {
        if let name, !name.isEmpty { return name }
        if let task { return "\(task)'s session" }
        return SessionsPresenter.folderName(cwd)
    }

    /// How it answers the folded query `q`: by its task's id exactly, or by the number of it for
    /// a query of digits only, as the core finds a task; else as the core ranks a title, the
    /// best of its name, its task's title, its folder's name and path, and its branch. Nil when
    /// none holds the query.
    func rank(_ q: String) -> FindRank? {
        if let task, FindRank.isId(task, q, byNumber: true) { return .exact }
        let texts = [name, title, SessionsPresenter.folderName(cwd), cwd, branch].compactMap { $0 }
        return texts.compactMap { FindRank.title(FindRank.folded($0), q) }.min()
    }

    /// Its row: its task's id, or No task, where the core's rows have an id; who it is; its
    /// state; and, under who, what runs it and where, and that a Lead started it.
    func row(showsBoard: Bool, context: StudioContext) -> FindRow {
        let shownBoard = showsBoard ? board.description : nil
        let state = state(context)
        let runs = "\(engine) on \(host ?? FindPresenter.thisMac)"
        let taskWords = task.map { [$0, title].compactMap { $0 }.joined(separator: ", ") } ?? SessionsPresenter.noTask
        let heard = ["Session", who, taskWords, state, runs] + [shownBoard.map { "on \($0)" }].compactMap { $0 }
        let lead = byLead ? " \(SessionsPresenter.startedByLead)." : ""
        var row = FindRow(
            key: FindRow.Key(board: board.description, kind: .session, id: id), kind: .session,
            kindLabel: FindPresenter.kindLabel(.session), code: task ?? SessionsPresenter.noTask, title: who, detail: state,
            board: shownBoard, voiceOver: "\(heard.joined(separator: ", ")).\(lead) Opens \(opens)", place: place)
        row.runs = ([runs] + (byLead ? [SessionsPresenter.startedByLead] : [])).joined(separator: " · ")
        return row
    }

    /// What Return or a click opens, for VoiceOver: 'CC-14's session', 'CC-5', 'Agent sessions'.
    var opens: String {
        switch place {
        case .session(_, let task): "\(task)'s session"
        case .task(_, let task): task
        default: SessionsPresenter.title
        }
    }
}
