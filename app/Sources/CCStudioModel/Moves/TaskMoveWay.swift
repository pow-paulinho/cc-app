import CCBoardView
import Foundation

// Hand in, close and send back in the task's own worktree (CC-62, CC-83). A close or a send-back
// proposed from a task's review page, and a hand-in from its page In Progress, goes as cycle
// when this Mac can: the board has a checkout chosen on this Mac, CC names a cycle, and the core
// finds the worktree of that checkout that has the task's branch checked out. Then, once the
// person confirmed it behind Touch ID or the Mac's password, the core runs `cycle verify
// --close`, `cycle start <task> --reason` or `cycle submit --note` there, once, on cycle's own
// login, and the sheet shows what cycle printed: a hand-in so takes the files the branch changed
// to the board with the note, as from the person's terminal. Otherwise the move goes to the board
// as it has since CC-40, and the sheet says why. Nothing here runs anything or asks the core:
// the desk asks for the worktree through ``WorktreeFinding``, and the writer runs what the person
// confirmed (CCPairing).

/// Where cycle would run a move: the cycle CC names, the board's checkout on this Mac, and the
/// task's branch, as its page names it.
public struct CyclePlace: Hashable, Sendable {
    /// The absolute path of the cycle CC names: found in a usual install place, or chosen.
    public var cycle: String
    /// The board's checkout on this Mac, as the core accepted it.
    public var checkout: String
    /// The task's branch, which the board binds.
    public var branch: String

    public init(cycle: String, checkout: String, branch: String) {
        self.cycle = cycle
        self.checkout = checkout
        self.branch = branch
    }

    /// The prefixes a task's branch has, as the board binds it (the core's binding.ts).
    static let prefixes = ["task/", "spike/", "fix/", "feat/"]

    /// Whether `branch` is a task's branch that binds `task`: a prefix, the task's id, then the
    /// end, a hyphen or a slash, with no space and at most 255 UTF-16 code units, as the core
    /// takes it (binding.ts, BRANCH_MAX).
    public static func binds(_ branch: String, task: String) -> Bool {
        guard branch.utf16.count <= 255,
            !branch.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
            let prefix = prefixes.first(where: { branch.hasPrefix($0) })
        else { return false }
        let rest = branch.dropFirst(prefix.count)
        guard isTaskId(task), rest.hasPrefix(task) else { return false }
        let after = rest.dropFirst(task.count)
        return after.isEmpty || after.hasPrefix("-") || after.hasPrefix("/")
    }

    /// `CC-14`: capitals, a hyphen, digits.
    static func isTaskId(_ id: String) -> Bool {
        let parts = id.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let letters = parts.first, let digits = parts.last, !letters.isEmpty, !digits.isEmpty else { return false }
        return letters.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) } && digits.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
    }
}

/// Why a close, a send-back or a hand-in goes to the board, as since CC-40, and is not run as cycle.
public enum BoardWhy: Hashable, Sendable {
    /// No checkout of the board is chosen on this Mac.
    case noCheckout
    /// CC names no cycle: none in the usual install places, and none chosen.
    case noCycle
    /// The task's page names no branch of its own that binds the task.
    case noBranch
    /// The core found no worktree to run cycle in, for this reason. `worktree`: the one git
    /// lists with the branch, when there is one; `names`: the board it names, when another.
    case notFound(WorktreeFind.Miss, place: CyclePlace, worktree: String?, names: String?)
    /// The core could not look: git, or the core itself, did not say.
    case unlooked(place: CyclePlace, message: String)
}

extension TaskMove {
    /// Which way a close, a send-back (CC-62) or a hand-in (CC-83) goes from this Mac.
    public enum Way: Hashable, Sendable {
        /// The core is looking for the task's worktree in the board's checkout: nothing can be
        /// confirmed until it answers.
        case looking(CyclePlace)
        /// As cycle, in the worktree that has the task's branch checked out.
        case cycle(CyclePlace, worktree: String)
        /// To the board, as since CC-40, and why.
        case board(BoardWhy)

        /// The way the core's answer sends a move it looked for in `place`: as cycle in the
        /// worktree it found, or to the board, saying why.
        public static func found(_ answer: WorktreeFind.Result, in place: CyclePlace) -> Way {
            switch answer.status {
            case .found:
                guard let worktree = answer.worktree, answer.branch == place.branch, answer.checkout == place.checkout else {
                    return .board(.unlooked(place: place, message: "The core answered for another checkout or branch."))
                }
                return .cycle(place, worktree: worktree)
            case .notFound:
                return .board(.notFound(answer.reason ?? .noWorktree, place: place, worktree: answer.worktree, names: answer.names))
            case .failed:
                return .board(.unlooked(place: place, message: answer.message ?? "git did not say why."))
            }
        }
    }

    /// The way a close, a send-back or a hand-in starts on, before the core looked (CC-62,
    /// CC-83): to the board, saying why, when no checkout of `board` is chosen on this Mac, CC
    /// names no cycle, or the task's page names no branch that binds it; otherwise, looking for
    /// its worktree. nil for any other move, which goes to the board as every move does.
    public static func way(for move: TaskMove, board: BoardName, mac: MacSetup) -> Way? {
        guard move.step == .close || move.step == .sendBack || move.step == .handIn else { return nil }
        guard let checkout = mac.checkouts[board] else { return .board(.noCheckout) }
        guard let cycle = mac.programs[.cycle]?.path else { return .board(.noCycle) }
        guard let branch = move.context.branch, CyclePlace.binds(branch, task: move.task) else { return .board(.noBranch) }
        return .looking(CyclePlace(cycle: cycle, checkout: checkout, branch: branch))
    }

    /// Whether the move runs as cycle in the task's own worktree.
    public var runsCycle: Bool {
        if case .cycle = way { return true }
        return false
    }

    /// Whether the way is settled: not while the core looks for the worktree.
    public var isSettled: Bool {
        if case .looking = way { return false }
        return true
    }

    /// The worktree cycle runs in, on the cycle way.
    public var worktree: String? {
        if case .cycle(_, let worktree) = way { return worktree }
        return nil
    }

    /// What the system's Touch ID prompt says CC is trying to do on the cycle way, after "CC is
    /// trying to": the move, the command, and where it runs. nil on any other way.
    public func cycleAuthenticationReason(board: BoardName) -> String? {
        guard let worktree else { return nil }
        let doing =
            switch step {
            case .close: "close"
            case .handIn: "hand in"
            default: "send back"
            }
        return "\(doing) \(task) of \(board) by running \(cycleCommand) in \(worktree)"
    }

    /// cycle's command, as it is named in words: `cycle verify --close`, `cycle start CC-14
    /// --reason`, `cycle submit --note`.
    public var cycleCommand: String {
        switch step {
        case .close: "cycle verify --close"
        case .handIn: "cycle submit --note"
        default: "cycle start \(task) --reason"
        }
    }

    /// The move's action and typed fields as cycle takes them, trimmed, as a move of the board
    /// carries them; nil for any move but a close, a send-back and a hand-in.
    var cycleMove: (action: CycleRun.Action, fields: CycleRun.Fields)? {
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        switch step {
        case .close:
            let override = trimmed(override)
            return (.close, .close(task: task, evidence: Self.links(evidence), override: override.isEmpty ? nil : override))
        case .sendBack:
            return (.sendBack, .sendBack(task: task, reason: trimmed(reason)))
        case .handIn:
            return (.handIn, .handIn(task: task, note: trimmed(note)))
        default:
            return nil
        }
    }

    /// What the core is asked to run on the cycle way; nil on any other way, and for any other move.
    public func cycleRun(board: BoardName) -> CycleRun.Params? {
        guard case .cycle(let place, let worktree) = way, let move = cycleMove else { return nil }
        return CycleRun.Params(
            board: board.description, cycle: place.cycle, checkout: place.checkout, branch: place.branch, worktree: worktree,
            action: move.action, fields: move.fields)
    }

    /// cycle's arguments after its own path, each its own, as the core passes them: what the
    /// sheet shows the command runs.
    public var cycleArguments: [String] {
        guard let move = cycleMove else { return [] }
        switch move.action {
        case .close:
            var arguments = ["verify", "--close"]
            for link in move.fields.evidence ?? [] { arguments += ["--evidence", link] }
            if let override = move.fields.override { arguments += ["--override", override] }
            return arguments
        case .sendBack:
            return ["start", task, "--reason", move.fields.reason ?? ""]
        case .handIn:
            // The note whole, its lines and all: one argument (CC-83).
            return ["submit", "--note", move.fields.note ?? ""]
        }
    }
}

extension ProposedWrite {
    /// What the core is asked to run as cycle, when the write is a close, a send-back or a
    /// hand-in that goes in the task's own worktree (CC-62, CC-83); nil for any other write.
    public var cycleRun: CycleRun.Params? {
        guard case .move(let move) = kind else { return nil }
        return move.cycleRun(board: board)
    }
}

/// Asks the core for a task's worktree: CCPairing's, through the core, in the app; a stand-in in
/// the tests on Linux. Nothing but a look: git lists the worktrees, and writes nothing.
public protocol WorktreeFinding: Sendable {
    /// The worktree of `place`'s checkout that has its branch checked out, for `board`: the
    /// core's answer, or a failure in the core's words or the app's when it gave none.
    func find(board: BoardName, place: CyclePlace) async -> WorktreeFind.Result
}

/// How a close, a send-back or a hand-in run as cycle ended (CC-62, CC-83), as the sheet says it.
public struct CycleRan: Hashable, Sendable {
    public enum End: Hashable, Sendable {
        /// cycle ended with 0.
        case done
        /// cycle ended with another exit: it refused, before asking the board or as the board did.
        case refused(exit: Int)
        /// cycle did not run, `ran` false; or did not end on its own, or CC lost track of it,
        /// `ran` true, so that it may have done the move. `message` says which.
        case failed(message: String, ran: Bool)
    }

    public var end: End
    /// What cycle printed on its standard output, and on its standard error, as it printed them.
    public var stdout: String
    public var stderr: String
    /// cycle printed more than CC was handed.
    public var cut: Bool

    public init(end: End, stdout: String = "", stderr: String = "", cut: Bool = false) {
        self.end = end
        self.stdout = stdout
        self.stderr = stderr
        self.cut = cut
    }

    /// Whether the board may have the move now: cycle ended done, or it ran and did not say.
    public var mayHaveHappened: Bool {
        switch end {
        case .done: true
        case .refused: false
        case .failed(_, let ran): ran
        }
    }

    /// What cycle printed, as the sheet shows it: its standard output, then its standard error,
    /// each as printed but for blank lines at either end, which say nothing.
    public var printed: String {
        [stdout, stderr].map(Self.trimmedLines).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// A text without the blank lines, and the line breaks, at its start and its end.
    static func trimmedLines(_ text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}
