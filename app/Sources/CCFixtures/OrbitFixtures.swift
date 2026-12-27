import CCBoardView
import CCStudioModel
import Foundation

/// Orbit (CC-56) in each state the catalog draws, every one in the Orbit world: one board, three
/// boards, a board whose last read failed beside one whose key stopped working, rings with
/// nothing on them, and rings with more than fit; twelve boards, more than the window has room
/// for; and two boards with the questions of the sessions the person started (CC-67), which no
/// ring draws and the top bar counts. Foundation only: the catalog draws them, and the tests
/// place them on Linux.
public enum OrbitFixtures {
    /// Every state, by name, in the order the catalog draws them.
    public static let all: [(name: String, state: StudioState)] = [
        ("one-board", orbit([StudioFixtures.commitcycleView()], showing: StudioFixtures.commitcycle)),
        (
            "three-boards",
            orbit([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView(), StudioFixtures.longView()], showing: StudioFixtures.commitcycle)
        ),
        ("read-failed", orbit([unreachableView(), StudioFixtures.ccAppView(), notPairedView()], showing: StudioFixtures.commitcycle)),
        ("empty-rings", orbit([emptyView(StudioFixtures.commitcycle), emptyView(StudioFixtures.ccApp)], showing: StudioFixtures.commitcycle)),
        (
            "crowded-rings",
            orbit([StudioFixtures.bigView(), StudioFixtures.ccAppView(), StudioFixtures.longView()], showing: StudioFixtures.commitcycle)
        ),
        ("twelve-boards", boards(12)),
        ("questions", questions()),
    ]

    /// The state of a fixture, by name.
    public static func state(named name: String) -> StudioState? {
        all.first { $0.name == name }?.state
    }

    /// Boards read by a running core, one of them chosen, in the Orbit world.
    public static func orbit(_ views: [BoardView.Snapshot], showing board: BoardName) -> StudioState {
        var state = StudioFixtures.read(views, showing: board)
        state.show(.orbit)
        return state
    }

    /// pow/commitcycle and pow/cc-app with the sessions, pow/cc-app chosen, two questions among
    /// what waits (CC-67), in the Orbit world.
    public static func questions() -> StudioState {
        var state = QuestionFixtures.twoBoards()
        state.show(.orbit)
        return state
    }

    /// `count` boards, pow/board-01 and on, each read as pow/cc-app is: the first chosen. Two
    /// digits, so that the sidebar, which lists boards by name, lists them in their order.
    public static func boards(_ count: Int) -> StudioState {
        let name = { (index: Int) in index < 10 ? "board-0\(index)" : "board-\(index)" }
        let views = (1...max(count, 1)).map { index in
            var view = StudioFixtures.ccAppView()
            view.board = "pow/\(name(index))"
            return view
        }
        return orbit(views, showing: BoardName(tenant: "pow", repo: name(1))!)
    }

    /// pow/commitcycle, which this Mac could not reach four minutes after its last good read.
    static func unreachableView() -> BoardView.Snapshot {
        StudioFixtures.commitcycleView(
            status: .unreachable, message: "Could not reach dash.commitcycle.com: this Mac could not look up its address.",
            read: -4 * 60)
    }

    /// The board whose names run to the reader's caps, which stopped taking this Mac's key.
    static func notPairedView() -> BoardView.Snapshot {
        var view = StudioFixtures.longView()
        view.status = .notPaired
        view.message = "\(StudioFixtures.long) no longer accepts this Mac's key."
        return view
    }

    /// A board read with nothing on any ring: no access request, no task In Review and no task
    /// In Progress.
    static func emptyView(_ board: BoardName) -> BoardView.Snapshot {
        var view = StudioFixtures.ccAppView()
        view.board = board.description
        view.counts = BoardView.Counts(triage: 0, todo: 4, inProgress: 0, inReview: 0, done: 13, canceled: 0)
        view.inProgress = BoardView.Rows(rows: [])
        view.inReview = BoardView.Rows(rows: [])
        view.requests = BoardView.Rows(rows: [])
        return view
    }
}
