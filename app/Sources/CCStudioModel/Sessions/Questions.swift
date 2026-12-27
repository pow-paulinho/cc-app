import CCBoardView
import CCSessions
import Foundation

// What waits for the person includes the questions of the sessions they started (CC-67). A
// question is a session the core reports `waiting`, started by the person or from the app, in a
// checkout of a board this Mac has paired: the menu, the Island and the room count it with the
// board's access requests and hand-ins, the room and the Island list it, and a notification
// tells of it. Each opens the session's place. Nothing here answers one: the person answers in
// the session's terminal, and the app never types into a session.

extension StudioState {
    /// The questions on `board`, in the core's order, the newest state first: the sessions the
    /// core reports that wait for the person, for a permission, an answer, a plan, a form, a
    /// sign-in, Codex's (CC-65), or what it does not say, Claude Code's and Codex's alike, started
    /// by the person or from the app, in a checkout of the board while this Mac has it paired and
    /// its key works. Not a Lead's, nor one on an SSH machine (CC-64), nor one in no paired
    /// board's checkout. None while the core is not running: what it reported before may be over.
    public func questions(on board: BoardName) -> [SessionsView.Session] {
        guard core.isRunning, paired.contains(board), !isNotPaired(board) else { return [] }
        return sessions(on: board).filter(QuestionPresenter.isQuestion)
    }
}

/// A question in the room's waiting list (CC-67): who asks, what it waits for and since when,
/// and that it is answered in its terminal. It opens the session's place, and answers nothing.
public struct QuestionRow: Equatable, Sendable, Identifiable {
    /// The session's id, as the core reports it.
    public let id: String
    /// Who asks and what it waits for: 'CC-61's session asks a question'.
    public let text: String
    /// Since when it waits, as the room words a time: '2 min ago'. Nil when the core gave no time
    /// the app can read.
    public let detail: String?
    /// 'Answer in its terminal'.
    public let answer: String
    /// What VoiceOver reads: 'CC-61's session asks a question, 2 min ago. Answer in its terminal'.
    public let voiceOver: String
    /// Where a click or Return goes: the session's place, or the board's agent sessions for a
    /// session that has no task.
    public let place: Place
    /// The session's task, such as CC-61, which a world shows the question by: nil for a session
    /// on a branch that binds none.
    public let task: String?
}

extension Room {
    /// The question Back gives keyboard focus back to as the room shows again (CC-67): the first
    /// that opens `place`, a session's place, which no other row of the room opens. Nil for any
    /// other place: the board's agent sessions, which a question with no task opens too, is the
    /// room's own row, and takes focus as before. The window focuses a question by its session's
    /// id, as two questions can open one place.
    public func question(returningTo place: Place?) -> QuestionRow? {
        guard case .session? = place else { return nil }
        return waiting?.questions.first { $0.place == place }
    }
}

/// The words of a question, wherever it shows: the room's waiting list, the Island and its
/// notification (CC-67).
public enum QuestionPresenter {
    /// What a question's row says to do: the person answers in the session's terminal, and the
    /// app answers nothing.
    public static let answer = "Answer in its terminal"
    /// What the room says under its questions: the session holds them, and the board records none.
    public static let note = "In the session only. Not on the board's record."

    /// Whether a session is a question, wherever it is: it waits for the person, who started it,
    /// or the app did. A Lead's session is never one, nor a codex the app did not start, whose
    /// state nothing reports (CC-65).
    public static func isQuestion(_ session: SessionsView.Session) -> Bool {
        session.state == .waiting && (session.startedBy == .you || session.startedBy == .cc)
    }

    /// Who asks: the session's name, as Claude Code's list gives one; else its task's session,
    /// 'CC-61's session'; else its folder's name. A Codex session's (CC-65) names its engine, as
    /// Find does: 'CC-66's Codex session', or 'cc-app's Codex session' by its folder.
    public static func who(_ session: SessionsView.Session) -> String {
        if let name = session.name, !name.isEmpty { return name }
        let codex = session.engine == .codex
        if let task = session.task, !task.isEmpty { return codex ? "\(task)'s Codex session" : "\(task)'s session" }
        let folder = SessionsPresenter.agentName(session)
        return codex ? "\(folder)'s Codex session" : folder
    }

    /// What it waits for, after who asks: 'asks a question', 'asks for a permission', 'has a plan
    /// for you to approve', 'asks you to fill in a form', 'asks you to sign in', as Codex does
    /// (CC-65), or 'waits for you' while the core does not say.
    public static func what(_ wait: SessionsView.Wait?) -> String {
        switch wait {
        case .question: "asks a question"
        case .permission: "asks for a permission"
        case .plan: "has a plan for you to approve"
        case .form: "asks you to fill in a form"
        case .auth: "asks you to sign in"
        case nil: "waits for you"
        }
    }

    /// Who asks and what it waits for, in one line: 'CC-61's session asks a question'.
    public static func text(_ session: SessionsView.Session) -> String {
        "\(who(session)) \(what(session.waitingFor))"
    }

    /// Where a question opens: the session's place, by its task (CC-60); a session that has no
    /// task has no place of its own, and opens its board's agent sessions, which list it.
    public static func place(_ session: SessionsView.Session, board: BoardName) -> Place {
        guard let task = session.task, !task.isEmpty else { return .sessions(board) }
        return .session(board, task)
    }

    /// When it began to wait, as the core says: nil when the app cannot read it.
    static func since(_ session: SessionsView.Session) -> Date? {
        PairingPresenter.date(session.since)
    }

    /// A question in the room's waiting list: who asks and what for, since when, and Answer in its
    /// terminal. VoiceOver reads 'CC-61's session asks a question, 2 min ago. Answer in its
    /// terminal'.
    public static func row(_ session: SessionsView.Session, board: BoardName, context: StudioContext) -> QuestionRow {
        let ago = since(session).map { StudioPresenter.ago($0, context: context) }
        let text = text(session)
        return QuestionRow(
            id: session.id, text: text, detail: ago, answer: answer,
            voiceOver: "\([text, ago].compactMap { $0 }.joined(separator: ", ")). \(answer)", place: place(session, board: board),
            task: session.task.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// The questions on `board`, as the room lists them: the newest first, as the core lists them.
    public static func rows(_ state: StudioState, board: BoardName, context: StudioContext) -> [QuestionRow] {
        state.questions(on: board).map { row($0, board: board, context: context) }
    }

    /// A question in the Island: who asks and what for, since when, and Answer in its terminal
    /// under them. VoiceOver reads it as the room's row.
    static func islandRow(_ session: SessionsView.Session, board: BoardName, context: StudioContext) -> IslandRow {
        let row = row(session, board: board, context: context)
        return IslandRow(
            key: IslandRow.Key(board: board, kind: .question, id: session.id), title: row.text, detail: row.detail,
            voiceOver: row.voiceOver, place: row.place, note: row.answer)
    }
}

/// Whether the app asks the core for this Mac's sessions while the Studio's window is closed
/// (CC-67): every 5 seconds, naming no claude, while the Island shows or a paired board's
/// Questions notifications are on, so that the questions the hooks tell the core of are counted
/// and notified. Otherwise not at all; and never while no board is paired, as no session can then
/// be a question. With the window open the app asks as it always has.
public enum QuestionsPoll {
    public static func whileClosed(paired: [BoardName], islandShown: Bool, settings: NotificationSettings) -> Bool {
        guard !paired.isEmpty else { return false }
        return islandShown || paired.contains { settings.isOn(.questions, for: $0) }
    }
}
