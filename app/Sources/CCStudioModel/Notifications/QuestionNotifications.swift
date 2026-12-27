import CCSessions
import Foundation

// The questions of the sessions the person started (CC-67), from this Mac's sessions as the core
// reports them, beside what the board's views announce.
//
// - A question notifies once per session and the `since` of its wait, keyed by the session's id
//   in the board's ledger, which keeps it across restarts: never again for the same wait.
// - A Lead's session never notifies, nor one on an SSH machine, nor one in no paired board's
//   checkout: none of them is a question (``QuestionPresenter/isQuestion(_:)``).
// - The core moves a session's `since` when its state changes, and when it learns the session
//   again after it starts. A session the ledger holds as waiting, with another `since`, notifies
//   again when the notifier has seen it since the core started: it stopped waiting and waits
//   again, between two reads. One not seen since is the same wait, which the core learned again:
//   it is recorded, and notifies nothing. A session seen doing anything but waiting is forgotten,
//   so that its next wait notifies.
// - Turned off for a board, the kind records each wait as seen and notifies none of them.

extension NotificationPresenter {
    /// What a decision reads of this Mac's sessions (CC-67): the sessions the core reported last,
    /// while it runs; the boards whose questions notify, those paired whose key works; and the
    /// sessions the notifier has seen since the core last started, by id.
    public struct Sessions: Equatable, Sendable {
        public var rows: [SessionsView.Session]
        public var boards: Set<BoardName>
        public var heard: Set<String>

        public init(rows: [SessionsView.Session], boards: Set<BoardName>, heard: Set<String> = []) {
            self.rows = rows
            self.boards = boards
            self.heard = heard
        }
    }

    /// '<who> asks a question', under '<board> · <task>', with 'Answer in its terminal'. Its
    /// identifier holds the board, the session's id and the `since` of its wait: ids and a time.
    /// It opens the session's place, or the board's agent sessions for a session with no task.
    public static func question(_ session: SessionsView.Session, board: BoardName) -> CCNotification {
        CCNotification(
            id: "question|\(board)|\(session.id)|\(session.since)", kind: .questions, board: board,
            title: QuestionPresenter.text(session), subtitle: session.task.map { "\(board) · \($0)" } ?? board.description,
            body: QuestionPresenter.answer, place: QuestionPresenter.place(session, board: board))
    }

    /// Each board's questions, newest first, as the core lists them: each wait not seen before
    /// notifies, unless it is one the core learned again or the kind is off; each is recorded as
    /// seen either way.
    static func readQuestions(_ sessions: Sessions, into decision: inout Decision, settings: NotificationSettings, now: Date) {
        let listed = Set(sessions.rows.map(\.id))
        for board in sessions.boards.sorted() {
            let questions = sessions.rows.filter { $0.board == board.description && QuestionPresenter.isQuestion($0) }
            var record = decision.ledger.boards[board.description] ?? NotificationLedger.Board()
            var seen = record.questions ?? [:]
            guard !questions.isEmpty || !seen.isEmpty else { continue }
            let on = settings.isOn(.questions, for: board)
            for question in questions where seen[question.id] != question.since {
                let again = seen[question.id] != nil && !sessions.heard.contains(question.id)
                seen[question.id] = question.since
                guard on, !again else { continue }
                decision.post.append(self.question(question, board: board))
            }
            // Kept: each wait under way, and the waits of sessions the core no longer lists, for 30
            // days from their `since`. A session listed that does not wait has stopped waiting.
            let waiting = Set(questions.map(\.id))
            record.questions = seen.filter { id, since in
                if waiting.contains(id) { return true }
                guard !listed.contains(id), let at = PairingPresenter.date(since) else { return false }
                return now.timeIntervalSince(at) < keptWhileUnnamed
            }
            decision.ledger.boards[board.description] = record
        }
    }
}
