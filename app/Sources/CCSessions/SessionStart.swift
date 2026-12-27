import Foundation

// A session's start through the gate (CC-60), as core/PROTOCOL.md describes it under "Starting a
// session": the data only, with no core. CCCoreLink makes it the `session.start` method, which
// only the confirmation sheet sends, once the person confirmed it behind Touch ID or the Mac's
// password; the Studio's model words the answer.

/// A scoped task's session, started in a worktree of its own: the core fetches origin's main in
/// the board's checkout, cuts the worktree beside it, runs `cycle start` there, and once the gate
/// starts the task runs claude in it through the app's herdr-core. To start again, it only runs
/// claude in the worktree it cut. Nothing is ever removed.
public enum SessionStart: Sendable {
    /// What the core is asked to start: the board and the task, the board's checkout on this Mac,
    /// and the claude and the cycle the app names, each an absolute path.
    public struct Params: Codable, Sendable, Hashable {
        /// A start, as the confirmation sheet sends it.
        public enum Kind: Sendable, Hashable, CaseIterable {
            /// From origin's main, fetched first.
            case start
            /// From the origin/main the checkout already has, as the person chose once a fetch
            /// failed, and confirmed again: the core fetches nothing (`skip_fetch`).
            case fromHeldMain
            /// claude alone, in the worktree the core cut for the task (`again`).
            case again
        }

        /// `tenant/repo`.
        public var board: String
        /// The task's id: CC-60.
        public var task: String
        /// The board's checkout on this Mac, as the core accepted it.
        public var checkout: String
        public var claude: String
        public var cycle: String
        public var kind: Kind

        public init(board: String, task: String, checkout: String, claude: String, cycle: String, kind: Kind = .start) {
            self.board = board
            self.task = task
            self.checkout = checkout
            self.claude = claude
            self.cycle = cycle
            self.kind = kind
        }

        /// The worktree the core cuts for the task, or starts again in.
        public var worktree: String { SessionStart.worktree(checkout: checkout, task: task) }

        enum CodingKeys: String, CodingKey {
            case board, task, checkout, claude, cycle, again
            case skipFetch = "skip_fetch"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            board = try container.decode(String.self, forKey: .board)
            task = try container.decode(String.self, forKey: .task)
            checkout = try container.decode(String.self, forKey: .checkout)
            claude = try container.decode(String.self, forKey: .claude)
            cycle = try container.decode(String.self, forKey: .cycle)
            // The core takes either flag only as true, and never both.
            let again = try container.decodeIfPresent(Bool.self, forKey: .again)
            let skipFetch = try container.decodeIfPresent(Bool.self, forKey: .skipFetch)
            switch (again, skipFetch) {
            case (nil, nil): kind = .start
            case (true?, nil): kind = .again
            case (nil, true?): kind = .fromHeldMain
            default:
                throw DecodingError.dataCorruptedError(
                    forKey: .again, in: container, debugDescription: "again and skip_fetch are each true alone, or absent")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(board, forKey: .board)
            try container.encode(task, forKey: .task)
            try container.encode(checkout, forKey: .checkout)
            try container.encode(claude, forKey: .claude)
            try container.encode(cycle, forKey: .cycle)
            switch kind {
            case .start: break
            case .fromHeldMain: try container.encode(true, forKey: .skipFetch)
            case .again: try container.encode(true, forKey: .again)
            }
        }
    }

    /// How a start ended: started, refused before anything ran or by the gate, or failed at a step.
    public struct Result: Codable, Sendable, Hashable {
        public var board: String
        public var task: String
        public var status: Status
        /// Refused or failed: where it stopped.
        public var step: Step?
        /// Refused at the core's own checks: why.
        public var reason: Refusal?
        /// Refused or failed: what happened, fit to show a person.
        public var message: String?
        /// The worktree: the one cut, started in, or kept; the one at the path a refusal names.
        public var worktree: String?
        /// Started: herdr-core's address of the terminal claude runs in.
        public var terminal: String?
        /// Started: the branch the gate's grant binds, as the worktree holds it.
        public var branch: String?
        /// What cycle, git or herdr-core printed, as it printed it.
        public var printed: String?
        /// A fetch that failed: the origin/main the checkout already has, which a start may be
        /// cut from instead once the person confirms it again.
        public var originMain: String?

        public init(
            board: String, task: String, status: Status, step: Step? = nil, reason: Refusal? = nil, message: String? = nil,
            worktree: String? = nil, terminal: String? = nil, branch: String? = nil, printed: String? = nil,
            originMain: String? = nil
        ) {
            self.board = board
            self.task = task
            self.status = status
            self.step = step
            self.reason = reason
            self.message = message
            self.worktree = worktree
            self.terminal = terminal
            self.branch = branch
            self.printed = printed
            self.originMain = originMain
        }

        enum CodingKeys: String, CodingKey {
            case board, task, status, step, reason, message, worktree, terminal, branch, printed
            case originMain = "origin_main"
        }
    }

    public enum Status: String, Codable, Sendable, CaseIterable {
        case started, refused, failed
    }

    /// Where a start stopped.
    public enum Step: String, Codable, Sendable, CaseIterable {
        /// The core's own checks, before anything ran.
        case check
        /// `git fetch origin main`, in the checkout: nothing was made.
        case fetch
        /// `git worktree add`: the worktree was not cut.
        case worktree
        /// `cycle start`, in the worktree: the gate did not start the task. The worktree is kept.
        case gate
        /// herdr-core did not run claude. The worktree is kept.
        case claude
    }

    /// Why the core refused a start before anything ran.
    public enum Refusal: String, Codable, Sendable, CaseIterable {
        /// Another start is under way: the core starts one at a time.
        case busy
        /// The claude named is not one the core runs.
        case claudePath = "claude_path"
        /// The checkout is not the board's checkout on this Mac any more.
        case checkout
        /// A session already works in the task's worktree.
        case holdsSession = "holds_session"
        /// Something is already at the worktree's path.
        case worktreeExists = "worktree_exists"
        /// To start again: nothing at the worktree's path is a folder.
        case noWorktree = "no_worktree"
        /// To start again: the worktree is not on the task's branch.
        case notTheTask = "not_the_task"
        /// The core has no cc-hook beside it.
        case noHook = "no_hook"
        /// The core's socket for its hooks is not listening.
        case hooks
        /// The app's herdr-core is not running.
        case herdr
    }

    /// Where the core cuts a task's worktree: beside the checkout, named after it and the task.
    /// `/Users/someone/code/cc-app` and CC-60 make `/Users/someone/code/cc-app-CC-60`.
    public static func worktree(checkout: String, task: String) -> String {
        var folder = checkout
        while folder.count > 1, folder.hasSuffix("/") { folder.removeLast() }
        return "\(folder)-\(task)"
    }
}
