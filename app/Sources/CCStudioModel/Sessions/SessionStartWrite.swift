import CCBoardView
import CCSessions
import Foundation

// A scoped task's session, started on this Mac through the gate (CC-60), as the Studio proposes
// it: what the core is asked, what the confirmation sheet names, and what the Studio keeps of how
// each start ended. Nothing here starts anything: the sheet sends a start only once the person
// confirmed it behind Touch ID or the Mac's password, one at a time, and no start leads to
// another. Nothing is typed into a session, and no worktree is ever removed.
//
// CC-65: a start runs Claude Code's claude or Codex's codex, the one the app names; when it names
// both, the sheet lets the person choose, before Touch ID, between the two it names and no other.

/// A session's start, as the confirmation sheet shows it and the core is asked it.
public struct SessionStartWrite: Hashable, Sendable {
    /// git's fetch of origin's main that failed, so that nothing was made, and the origin/main the
    /// checkout already has, which the person may start from instead, confirmed again.
    public struct FetchFailure: Hashable, Sendable {
        /// The core's line: git's exit, and that nothing was made.
        public var message: String
        /// git's first lines, as it printed them.
        public var printed: String?
        /// The commit the checkout's origin/main is at.
        public var originMain: String

        public init(message: String, printed: String? = nil, originMain: String) {
            self.message = message
            self.printed = printed
            self.originMain = originMain
        }

        /// The failure an answer says: nil unless the fetch failed with the checkout's origin/main at hand.
        public init?(_ answer: SessionStart.Result?) {
            guard let answer, answer.status == .failed, answer.step == .fetch, let main = answer.originMain else { return nil }
            self.init(message: answer.message ?? "", printed: answer.printed, originMain: main)
        }
    }

    /// What the core is asked.
    public var params: SessionStart.Params
    /// The task's title, as the page read it: nil when it did not.
    public var title: String?
    /// Set once the fetch failed and the sheet waits again: the person may start from the
    /// origin/main the checkout already has, behind Touch ID again.
    public var fetchFailure: FetchFailure?
    /// CC-65: what the sheet lets the person choose to run, the claude and the codex the app names,
    /// when it names both; empty when it names one, which runs.
    public var engines: [SessionsView.Engine: String]

    public init(
        params: SessionStart.Params, title: String? = nil, fetchFailure: FetchFailure? = nil, engines: [SessionsView.Engine: String] = [:]
    ) {
        self.params = params
        self.title = title
        self.fetchFailure = fetchFailure
        self.engines = engines.count > 1 ? engines : [:]
    }

    /// CC-65: whether the sheet offers the engine: while the app names both claude and codex.
    public var choosesEngine: Bool { engines.count > 1 }

    /// CC-65: the start, to run `engine`'s program instead, as the app names it: nil unless the
    /// sheet offers that engine.
    public func running(_ engine: SessionsView.Engine) -> SessionStartWrite? {
        guard choosesEngine, let program = engines[engine] else { return nil }
        var write = self
        write.params.engine = engine
        write.params.program = program
        return write
    }

    public var task: String { params.task }

    /// The worktree the core cuts for the task, or starts again in.
    public var worktree: String { params.worktree }

    /// What the system's Touch ID prompt says CC is trying to do: a Codex session's start says so (CC-65).
    func authenticationReason(board: BoardName) -> String {
        let session = params.engine == .codex ? "a Codex session" : "a session"
        let again = params.engine == .codex ? "\(task)'s session again, with Codex," : "\(task)'s session again"
        return switch params.kind {
        case .start: "start \(session) for \(task) on \(board)"
        case .fromHeldMain: "start \(session) for \(task) on \(board) from the origin/main this checkout already has"
        case .again: "start \(again) on \(board)"
        }
    }
}

/// What a session's start needs on this Mac that the app does not have yet (CC-60): each the
/// sessions page chooses.
public enum SessionStartNeed: Hashable, Sendable, CaseIterable {
    /// The board's checkout on this Mac, as the core accepted it.
    case checkout
    /// What runs in the worktree: the claude the app names, or since CC-65 the codex, either.
    case agent
    /// The cycle the app names, which asks the gate.
    case cycle
}

extension MacSetup {
    /// What a start on `board` lacks, in that order: empty when the app has it all.
    public func startNeeds(_ board: BoardName) -> [SessionStartNeed] {
        var needs: [SessionStartNeed] = []
        if checkouts[board] == nil { needs.append(.checkout) }
        if startEngines.isEmpty { needs.append(.agent) }
        if programs[.cycle]?.path == nil { needs.append(.cycle) }
        return needs
    }

    /// CC-65: what a start may run, each engine's program as the app names it: the claude, the
    /// codex, or both.
    public var startEngines: [SessionsView.Engine: String] {
        var engines: [SessionsView.Engine: String] = [:]
        if let claude = programs[.claude]?.path { engines[.claude] = claude }
        if let codex = programs[.codex]?.path { engines[.codex] = codex }
        return engines
    }

    /// What the core is asked to start `task` on `board`: nil while the app lacks any of it. It
    /// runs `engine` when the app names its program (CC-65), else Claude Code's claude, else
    /// Codex's codex.
    public func startParams(
        _ board: BoardName, task: String, kind: SessionStart.Params.Kind, engine: SessionsView.Engine? = nil
    ) -> SessionStart.Params? {
        let engines = startEngines
        let order: [SessionsView.Engine] = (engine.map { [$0] } ?? []) + [.claude, .codex]
        guard let checkout = checkouts[board], let cycle = programs[.cycle]?.path,
            let chosen = order.first(where: { engines[$0] != nil }), let program = engines[chosen]
        else { return nil }
        return SessionStart.Params(
            board: board.description, task: task, checkout: checkout, engine: chosen, program: program, cycle: cycle, kind: kind)
    }
}

/// How a session's start ended, as the Studio keeps it for the task's page and its session's
/// (CC-60): the core's answer, or no answer.
public enum SessionStartEnding: Hashable, Sendable {
    /// The core answered: started, refused, or failed at a step.
    case answered(SessionStart.Result)
    /// No usable answer, in the core's words or the app's. `sent`: whether the core held it, so
    /// that the session may have started.
    case unanswered(message: String, sent: Bool)

    /// The answer, when the core gave one.
    public var answer: SessionStart.Result? {
        guard case .answered(let answer) = self else { return nil }
        return answer
    }
}

extension StudioState {
    /// How the last start of `task` on `board` ended, since the app started: nil when none did.
    public func sessionStart(_ board: BoardName, task: String) -> SessionStartEnding? {
        sessionStarts[board]?[task]
    }

    /// A start's write ended: what it says is kept for its task, in place of what the last said.
    /// A write that sent nothing keeps nothing.
    mutating func startEnded(_ board: BoardName, _ write: SessionStartWrite, _ outcome: WriteOutcome) {
        let ending: SessionStartEnding
        switch outcome {
        case .done(_, let made?):
            guard let answer = made.session else { return }
            ending = .answered(answer)
        case .failed(let message, let sent):
            guard sent else { return }
            ending = .unanswered(message: message, sent: sent)
        case .done, .refused, .changed, .made, .ran:
            return
        }
        sessionStarts[board, default: [:]][write.task] = ending
    }
}
