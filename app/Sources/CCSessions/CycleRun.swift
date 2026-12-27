import Foundation

// Hand in, close and send back in the task's own worktree, as core/PROTOCOL.md describes it
// under "Hand in, close and send back in the task's own worktree" (CC-62, CC-83): the data only,
// with no core. CCCoreLink asks the core for it (`worktree.find`, `cycle.run`); the Studio's
// model decides which way a close, a send-back or a hand-in goes, and words cycle's answer.

/// The worktree of a board's checkout on this Mac that has a task's branch checked out, read
/// with git by the core. CCCoreLink makes this the `worktree.find` method.
public enum WorktreeFind: Sendable {
    /// The board, its checkout on this Mac, and the task's branch.
    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String
        /// The board's checkout, as `checkout.check` accepted it.
        public var checkout: String
        /// The task's branch, as the board binds it.
        public var branch: String

        public init(board: String, checkout: String, branch: String) {
            self.board = board
            self.checkout = checkout
            self.branch = branch
        }
    }

    /// What the core found: the worktree, why there is none, or why git could not say.
    public struct Result: Codable, Sendable, Equatable {
        public var board: String
        public var checkout: String
        public var branch: String
        public var status: Status
        /// With `found`: its top folder, as git names it. With `gone`, `noBoard` and
        /// `otherBoard`: the worktree git lists with the branch.
        public var worktree: String?
        /// With `notFound`: why.
        public var reason: Miss?
        /// With `otherBoard`: the board its `.zones/board.json` names.
        public var names: String?
        /// With `failed`: why, fit to show a person.
        public var message: String?

        public init(
            board: String, checkout: String, branch: String, status: Status, worktree: String? = nil, reason: Miss? = nil,
            names: String? = nil, message: String? = nil
        ) {
            self.board = board
            self.checkout = checkout
            self.branch = branch
            self.status = status
            self.worktree = worktree
            self.reason = reason
            self.names = names
            self.message = message
        }
    }

    public enum Status: String, Codable, Sendable, CaseIterable {
        case found
        case notFound = "not_found"
        case failed
    }

    /// Why the core found no worktree to run cycle in.
    public enum Miss: String, Codable, Sendable, CaseIterable {
        /// No worktree of the checkout has the branch checked out.
        case noWorktree = "no_worktree"
        /// More than one has, which git allows only when told to.
        case several
        /// git lists the worktree, but its folder is not there.
        case gone
        /// Its `.zones/board.json` names no board the core reads.
        case noBoard = "no_board"
        /// Its `.zones/board.json` names another board.
        case otherBoard = "other_board"
        /// The checkout is not there, or is no git checkout.
        case notACheckout = "not_a_checkout"
    }
}

/// A close, a send-back or a hand-in a person confirmed, run as cycle in the task's own
/// worktree, on the person's own cycle login. CCCoreLink makes this the `cycle.run` method.
public enum CycleRun: Sendable {
    /// The moves cycle makes there, by their names in `board.write`, in the core's order.
    public enum Action: String, Codable, Sendable, CaseIterable {
        /// `cycle verify --close`.
        case close = "task.close"
        /// `cycle start <task> --reason`.
        case sendBack = "task.send_back"
        /// `cycle submit --note` (CC-83).
        case handIn = "task.hand_in"
    }

    /// A close's fields, a send-back's or a hand-in's, as a move of `board.write` carries them.
    public struct Fields: Codable, Sendable, Equatable {
        public var task: String
        /// A close's links, each after its own `--evidence`.
        public var evidence: [String]?
        /// A close's override, once after `--override`.
        public var override: String?
        /// A send-back's reason, after `--reason`.
        public var reason: String?
        /// A hand-in's note, whole, after `--note` (CC-83).
        public var note: String?

        /// A close's.
        public static func close(task: String, evidence: [String], override: String?) -> Fields {
            Fields(task: task, evidence: evidence, override: override, reason: nil, note: nil)
        }

        /// A send-back's.
        public static func sendBack(task: String, reason: String) -> Fields {
            Fields(task: task, evidence: nil, override: nil, reason: reason, note: nil)
        }

        /// A hand-in's (CC-83).
        public static func handIn(task: String, note: String) -> Fields {
            Fields(task: task, evidence: nil, override: nil, reason: nil, note: note)
        }
    }

    /// Where cycle runs, and what: the board, the cycle the app names, the board's checkout, the
    /// task's branch, the worktree that has it, and the move.
    public struct Params: Codable, Sendable, Equatable {
        public var board: String
        public var cycle: String
        public var checkout: String
        public var branch: String
        public var worktree: String
        public var action: Action
        public var fields: Fields

        public init(board: String, cycle: String, checkout: String, branch: String, worktree: String, action: Action, fields: Fields) {
            self.board = board
            self.cycle = cycle
            self.checkout = checkout
            self.branch = branch
            self.worktree = worktree
            self.action = action
            self.fields = fields
        }
    }

    /// Whether cycle was set going: `running`, with the run's id, which ``CycleWait`` asks
    /// about; or `failed`, with why it was not.
    public struct Result: Codable, Sendable, Equatable {
        public var board: String
        public var action: Action
        public var status: Status
        public var task: String
        public var worktree: String
        /// With `running`: the run, by the core's id for it.
        public var run: String?
        /// With `failed`: false, as cycle was not set going.
        public var ran: Bool?
        /// With `failed`: why, fit to show a person.
        public var message: String?

        public init(
            board: String, action: Action, status: Status, task: String, worktree: String, run: String? = nil, ran: Bool? = nil,
            message: String? = nil
        ) {
            self.board = board
            self.action = action
            self.status = status
            self.task = task
            self.worktree = worktree
            self.run = run
            self.ran = ran
            self.message = message
        }
    }

    public enum Status: String, Codable, Sendable, CaseIterable {
        /// cycle is set going: its end comes from ``CycleWait``.
        case running
        /// cycle was not set going.
        case failed
    }
}

/// How a run of cycle ended, asked of the core again each time its wait runs out, as a
/// pairing's end is. CCCoreLink makes this the `cycle.wait` method.
public enum CycleWait: Sendable {
    /// The run, by the core's id for it.
    public struct Params: Codable, Sendable, Equatable {
        public var run: String

        public init(run: String) {
            self.run = run
        }
    }

    /// How cycle ended: with 0, with another exit, or not on its own, with what it printed; or
    /// that the core holds no such run.
    public struct Result: Codable, Sendable, Equatable {
        public var run: String
        public var status: Status
        /// What the run was of: with every status but `unknown`.
        public var board: String?
        public var action: CycleRun.Action?
        public var task: String?
        public var worktree: String?
        /// With `refused`: cycle's exit, 1 to 255.
        public var exit: Int?
        /// What cycle printed on its standard output, and on its standard error, each whole
        /// but for a key, and at most 32,000 characters.
        public var stdout: String?
        public var stderr: String?
        /// cycle printed more than the answer carries.
        public var cut: Bool?
        /// With `failed`: whether cycle ran, so that it may have done the move.
        public var ran: Bool?
        /// With `failed`: why, fit to show a person.
        public var message: String?

        public init(
            run: String, status: Status, board: String? = nil, action: CycleRun.Action? = nil, task: String? = nil,
            worktree: String? = nil, exit: Int? = nil, stdout: String? = nil, stderr: String? = nil, cut: Bool? = nil, ran: Bool? = nil,
            message: String? = nil
        ) {
            self.run = run
            self.status = status
            self.board = board
            self.action = action
            self.task = task
            self.worktree = worktree
            self.exit = exit
            self.stdout = stdout
            self.stderr = stderr
            self.cut = cut
            self.ran = ran
            self.message = message
        }
    }

    public enum Status: String, Codable, Sendable, CaseIterable {
        /// cycle ended with 0.
        case done
        /// cycle ended with another exit: it refused, before asking the board or as the board did.
        case refused
        /// cycle could not be started, or did not end on its own.
        case failed
        /// The core holds no such run: it started again since, or an answer took the run's end.
        case unknown
    }
}
