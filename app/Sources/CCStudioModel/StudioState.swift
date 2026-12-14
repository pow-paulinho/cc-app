import CCBoardView
import Foundation

/// The core, as the Studio shows it.
public enum StudioCore: Equatable, Sendable {
    /// Starting: at launch, or again after it stopped.
    case starting
    /// Answering, with its version from hello.
    case running(version: String)
    /// Stopped, and not started again.
    case stopped

    /// Whether a core answers.
    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

/// What the Studio holds: the boards paired with this Mac, the last view the core gave of
/// each, the core's state and the board shown. It reads nothing itself: the app hands it
/// the Keychain's boards, the board reader's views and the supervisor's states.
public struct StudioState: Equatable, Sendable {
    /// A board's last view.
    public struct Held: Equatable, Sendable {
        public var view: BoardView.Snapshot
        /// The rows are a core's that stopped: they stay until the new core's first read
        /// replaces them.
        public var isStale: Bool
        /// The core is reading the board again, and the view keeps the status of the read
        /// before, a failure, until this read settles.
        public var isReading: Bool

        public init(view: BoardView.Snapshot, isStale: Bool = false, isReading: Bool = false) {
            self.view = view
            self.isStale = isStale
            self.isReading = isReading
        }
    }

    /// The boards the Keychain holds a key for.
    public private(set) var paired: [BoardName]
    /// The last view of each board the reader has given one of.
    public private(set) var views: [BoardName: Held]
    public private(set) var core: StudioCore
    /// The board a person chose, if they chose one.
    public private(set) var selected: BoardName?
    /// The boards the core holds a key for, as the board reader last said: nil until it has.
    public private(set) var coreHolds: Set<BoardName>?
    /// Boards paired since the reader last said what the core holds, each with how many
    /// times more it must say so without them before they are called unheld.
    private var unconfirmed: [BoardName: Int] = [:]
    static let confirmations = 2
    /// The boards a person asked to read again, until the read the core started is over, or
    /// the core answered that it started none.
    public private(set) var asked: Set<BoardName> = []
    /// How many times a core has answered: from the second, a core started again.
    private var coreRuns = 0

    public init(paired: [BoardName] = [], views: [BoardName: Held] = [:], core: StudioCore = .starting, selected: BoardName? = nil) {
        self.paired = paired
        self.views = views
        self.core = core
        self.selected = selected
        if case .running = core { coreRuns = 1 }
    }

    /// Every board the Studio shows, in order: those paired, and any the reader still gives.
    public var boards: [BoardName] {
        Set(paired).union(views.keys).sorted()
    }

    /// The board whose room the window shows: the one chosen, or the first.
    public var shown: BoardName? {
        if let selected, boards.contains(selected) { return selected }
        return boards.first
    }

    /// The boards with a key in use, read again from the Keychain after a pairing or an
    /// unpairing. A board new to the list is handed to the core as it is paired, which the
    /// reader may not have seen yet: it is not called unheld until the reader has said twice
    /// more what the core holds.
    public mutating func pair(_ boards: [BoardName]) {
        for board in boards where !paired.contains(board) {
            unconfirmed[board] = Self.confirmations
        }
        paired = boards.sorted()
    }

    /// A board's view from the reader. A view with nothing read yet, a new core's after a
    /// restart, keeps the rows read before. They stay stale while the new core has said
    /// nothing of the board, unchecked or reading it: what it says next, a failure or its
    /// first read, takes the room's line. A read again over a status the room draws a line
    /// for keeps that status, its message and its time, which the core leaves out while it
    /// reads, until the read settles: all but a key the board no longer takes, which the
    /// core never reads again, so that a read over it is one with the new key a pairing
    /// again brought. Any view answers a person's ask to read the board.
    public mutating func receive(_ view: BoardView.Snapshot) {
        guard let board = BoardName(view.board) else { return }
        var incoming = view
        let held = views[board]
        asked.remove(board)
        let isReading = view.status == .updating && held.map { Self.keepsItsLine($0.view.status) } == true
        if isReading, let old = held?.view {
            incoming.status = old.status
            incoming.message = old.message
            incoming.until = old.until
        }
        if incoming.lastOkAt == nil, let old = held?.view, old.lastOkAt != nil {
            incoming.lastOkAt = old.lastOkAt
            incoming.counts = old.counts
            incoming.inProgress = old.inProgress
            incoming.inReview = old.inReview
            incoming.todo = old.todo
            incoming.requests = old.requests
            incoming.zones = old.zones
            incoming.plans = old.plans
        }
        let saidNothing = [.unchecked, .updating].contains(view.status)
        views[board] = Held(view: incoming, isStale: (held?.isStale ?? false) && saidNothing, isReading: isReading)
    }

    /// Whether a read again keeps a status's line until it settles: every status the room
    /// draws a line for, all but unchecked, ok and updating, save not paired.
    static func keepsItsLine(_ status: BoardView.Status) -> Bool {
        ![.unchecked, .ok, .updating, .notPaired].contains(status)
    }

    /// The core holds the board no more: it was unpaired.
    public mutating func remove(_ board: String) {
        guard let board = BoardName(board) else { return }
        views[board] = nil
    }

    /// The core's state. Once a core answers after another has, every room it read before
    /// is stale until the new core reads it.
    public mutating func coreChanged(_ state: StudioCore) {
        if state.isRunning, !core.isRunning {
            coreRuns += 1
            if coreRuns > 1 {
                for (board, held) in views where held.view.lastOkAt != nil {
                    views[board]?.isStale = true
                }
            }
        }
        core = state
    }

    /// Shows a board's room.
    public mutating func select(_ board: BoardName) {
        selected = board
    }

    /// The boards the core holds a key for, from the board reader: each round of its poll
    /// says them again.
    public mutating func coreHolds(_ boards: [String]) {
        let holds = Set(boards.compactMap { BoardName($0) })
        coreHolds = holds
        for (board, left) in unconfirmed {
            unconfirmed[board] = holds.contains(board) || left <= 1 ? nil : left - 1
        }
    }

    /// Whether nothing reads a board the Studio lists: a core runs and holds no key for it,
    /// as a key the Keychain would not give, or a boards.set that failed, leaves it. A board
    /// with a view is the core's, whatever the reader said of it first.
    public func isUnheld(_ board: BoardName) -> Bool {
        guard core.isRunning, views[board] == nil, let coreHolds else { return false }
        return !coreHolds.contains(board) && unconfirmed[board] == nil
    }

    /// A person asked to read a board again: ⌘R or Retry.
    public mutating func ask(_ board: BoardName) {
        asked.insert(board)
    }

    /// The ask is done: the read it started is over, or the core started none.
    public mutating func answered(_ board: BoardName) {
        asked.remove(board)
    }
}
