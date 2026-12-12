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

        public init(view: BoardView.Snapshot, isStale: Bool = false) {
            self.view = view
            self.isStale = isStale
        }
    }

    /// The boards the Keychain holds a key for.
    public private(set) var paired: [BoardName]
    /// The last view of each board the reader has given one of.
    public private(set) var views: [BoardName: Held]
    public private(set) var core: StudioCore
    /// The board a person chose, if they chose one.
    public private(set) var selected: BoardName?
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

    /// The Keychain's boards, read again after a pairing or an unpairing.
    public mutating func pair(_ boards: [BoardName]) {
        paired = boards.sorted()
    }

    /// A board's view from the reader. A view with nothing read yet, a new core's after a
    /// restart, keeps the rows read before, still stale; the new core's first read
    /// replaces them.
    public mutating func receive(_ view: BoardView.Snapshot) {
        guard let board = BoardName(view.board) else { return }
        var incoming = view
        let held = views[board]
        if incoming.lastOkAt == nil, let old = held?.view, old.lastOkAt != nil {
            incoming.lastOkAt = old.lastOkAt
            incoming.counts = old.counts
            incoming.inProgress = old.inProgress
            incoming.inReview = old.inReview
            incoming.todo = old.todo
            incoming.requests = old.requests
            incoming.zones = old.zones
            incoming.plans = old.plans
            views[board] = Held(view: incoming, isStale: held?.isStale ?? false)
        } else {
            views[board] = Held(view: incoming, isStale: false)
        }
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
}
