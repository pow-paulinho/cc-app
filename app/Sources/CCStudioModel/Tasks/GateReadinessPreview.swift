import CCBoardView
import Foundation

// The scope form's preview of the gate (CC-85), live as the person types: each change to the
// answers asks the core again (`gate.readiness`), which answers by the board's own rules from
// what it holds, and sends nothing to the board for it. The preview decides nothing and keeps
// nothing from being sent: the form's Save goes whatever it says.

/// The core's word on how near a task is to the gate with a form's answers: the app's is the
/// core's `gate.readiness` (CCForMac), the tests' a stand-in.
public protocol GateReadinessReading: Sendable {
    /// What the board's rules say of `task` on `board` with `answers`; nil when the core said
    /// nothing of it: it is not running, or it refused.
    func readiness(board: BoardName, task: String, answers: GateReadiness.Answers) async -> GateReadiness.Readiness?
}

/// How near a task is to the gate with the answers a form holds, kept as they change: one ask
/// of the core at a time, and, when the answers changed while it asked, one more with the newest
/// once it answers, so that what it shows is of the answers last typed.
@MainActor
public final class GateReadinessPreview {
    /// Where the preview is.
    public enum State: Equatable, Sendable {
        /// Nothing asked yet.
        case none
        /// The core's answer for the answers last asked.
        case said(GateReadiness.Readiness)
        /// The core said nothing: not running, or it refused.
        case unsaid
    }

    public private(set) var state: State = .none
    /// Called when ``state`` changes.
    public var onChange: (@MainActor () -> Void)?

    private let board: BoardName
    private let task: String
    private let reader: (any GateReadinessReading)?
    /// The answers ``state`` is of.
    private var asked: GateReadiness.Answers?
    /// The answers as they stand now.
    private var wanted: GateReadiness.Answers?
    private var asking = false
    private var closed = false

    /// The preview of `task` on `board`. Without a reader, it asks nothing, and stays at none.
    public init(board: BoardName, task: String, reader: (any GateReadinessReading)?) {
        self.board = board
        self.task = task
        self.reader = reader
    }

    /// The preview as the core answered it: for the catalog and the tests.
    public func hold(_ state: State) {
        self.state = state
    }

    /// The answers as they stand now: asked of the core, unless it is answering an earlier ask,
    /// which these follow once it has. The same answers again ask nothing.
    public func update(_ answers: GateReadiness.Answers) {
        guard !closed, reader != nil else { return }
        wanted = answers
        guard !asking, answers != asked else { return }
        ask(answers)
    }

    /// The form closed: an answer still to come is dropped, and nothing more is asked.
    public func close() {
        closed = true
    }

    private func ask(_ answers: GateReadiness.Answers) {
        guard let reader else { return }
        asking = true
        let board = board
        let task = task
        Task { [weak self] in
            let said = await reader.readiness(board: board, task: task, answers: answers)
            self?.take(said, for: answers)
        }
    }

    private func take(_ said: GateReadiness.Readiness?, for answers: GateReadiness.Answers) {
        asking = false
        guard !closed else { return }
        asked = answers
        let next: State = said.map(State.said) ?? .unsaid
        if next != state {
            state = next
            onChange?()
        }
        if let wanted, wanted != answers { ask(wanted) }
    }
}

/// What the scope form shows of how near its task is to the gate as the person types (CC-85).
public enum TaskFormReadiness: Equatable, Sendable {
    /// The core's answer for the answers as they stand.
    case said(GateReadinessSummary)
    /// The core said nothing of it: why, in a line.
    case unsaid(String)

    /// Beside the count, over the form's buttons: where it stands and what it lacks; with nothing
    /// to list, what the board decides or what the core has not read.
    public var line: String {
        switch self {
        case .said(let summary): summary.items.isEmpty ? summary.note ?? summary.headline : summary.brief
        case .unsaid(let line): line
        }
    }

    /// The count, where it stands and what it lacks, in a line: what VoiceOver says as it
    /// changes, politely.
    public var voiceOver: String {
        switch self {
        case .said(let summary):
            let said = summary.items.isEmpty ? [summary.headline, summary.note].compactMap { $0 } : [summary.brief]
            return ([summary.spokenScore] + said).joined(separator: ". ")
        case .unsaid(let line): return line
        }
    }
}
