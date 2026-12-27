import CCBoardView
import CCStudioModel
import Foundation

/// The Office in each state the catalog draws (CC-55), through the app's own model and
/// presenters at the fixtures' clock: one board, three boards, a board whose read failed, a
/// board with nothing In Progress, a board with more tasks than its room holds, more boards than
/// the floor holds at the window's smallest, a board whose key stopped working, a board not read
/// yet, and two boards with the questions of the sessions the person started (CC-67). Foundation
/// only: the catalog draws them, and the tests on Linux lay them out.
public enum OfficeFixtures {
    /// Every state, by name, in the order the catalog draws them.
    public static let named: [(name: String, state: StudioState)] = [
        // pow/commitcycle alone: three tasks at work, two of them with a request, two In Review.
        ("one-board", office(StudioFixtures.read([StudioFixtures.commitcycleView()], showing: StudioFixtures.commitcycle))),
        // pow/commitcycle chosen, pow/cc-app, and a board whose names run to the reader's caps.
        ("three-boards", office(threeBoards)),
        // pow/commitcycle cannot be reached since its last good read, four minutes ago.
        ("read-failed", office(readFailed)),
        // pow/cc-app with no task In Progress, and one In Review.
        ("nothing-in-progress", office(StudioFixtures.read([idleView()], showing: StudioFixtures.ccApp))),
        // pow/commitcycle with 1,500 tasks: more at work and in review than its room holds.
        ("many-capped", office(manyCapped)),
        // Seven boards: more than the floor holds at the window's smallest.
        ("many-boards", office(StudioFixtures.read(manyBoards, showing: StudioFixtures.commitcycle))),
        // pow/commitcycle no longer takes this Mac's key.
        ("not-paired", office(notPaired)),
        // pow/cc-app, paired and not read yet.
        ("not-read-yet", office(StudioState(paired: [StudioFixtures.ccApp], core: .running(version: StudioFixtures.version)))),
        // CC-67: pow/cc-app chosen, beside pow/commitcycle, with two questions among what waits.
        ("questions", office(QuestionFixtures.twoBoards())),
    ]

    /// The state of a fixture, by name.
    public static func state(named name: String) -> StudioState? {
        named.first { $0.name == name }?.state
    }

    /// The fixtures' clock, locale, time zone and console.
    public static let context = StudioContext(
        now: StudioFixtures.now, locale: StudioFixtures.locale, timeZone: StudioFixtures.timeZone,
        links: StudioLinks(base: StudioFixtures.base)!)

    /// `state`, shown in the Office.
    static func office(_ state: StudioState) -> StudioState {
        var state = state
        state.show(.office)
        return state
    }

    static let threeBoards = StudioFixtures.read(
        [StudioFixtures.commitcycleView(), StudioFixtures.ccAppView(), StudioFixtures.longView()], showing: StudioFixtures.commitcycle)

    static let readFailed = StudioFixtures.read(
        [
            StudioFixtures.commitcycleView(
                status: .unreachable, message: "Could not reach dash.commitcycle.com: this Mac could not look up its address.",
                read: -4 * 60),
            StudioFixtures.ccAppView(),
        ], showing: StudioFixtures.commitcycle)

    static let manyCapped = StudioFixtures.read(
        [StudioFixtures.bigView(), StudioFixtures.ccAppView()], showing: StudioFixtures.commitcycle)

    static let notPaired = StudioFixtures.read(
        [
            StudioFixtures.commitcycleView(status: .notPaired, message: "pow/commitcycle no longer accepts this Mac's key.", read: -12 * 60),
            StudioFixtures.ccAppView(),
        ], showing: StudioFixtures.commitcycle)

    /// pow/cc-app as ``StudioFixtures/ccAppView()`` has it, with no task In Progress.
    static func idleView() -> BoardView.Snapshot {
        var view = StudioFixtures.ccAppView()
        view.counts = BoardView.Counts(triage: 0, todo: 4, inProgress: 0, inReview: 1, done: 15, canceled: 0)
        view.inProgress = BoardView.Rows(rows: [])
        return view
    }

    /// Four more boards of the same tenant, each with a task at work, every other one with a
    /// task In Review.
    static let others = ["docs", "website", "infra", "billing"].compactMap { BoardName(tenant: "pow", repo: $0) }

    /// pow/commitcycle, pow/cc-app, the board with the long names, and the four others.
    static var manyBoards: [BoardView.Snapshot] {
        [StudioFixtures.commitcycleView(), StudioFixtures.ccAppView(), StudioFixtures.longView()]
            + others.enumerated().map { index, board in quiet(board, index: index) }
    }

    /// A board with one task at work, under a grant, and a task In Review when `index` is odd.
    static func quiet(_ board: BoardName, index: Int) -> BoardView.Snapshot {
        let review = index % 2 == 1
        return BoardView.Snapshot(
            board: board.description, status: .ok, lastOkAt: StudioFixtures.iso(Double(-30 * (index + 1))),
            counts: BoardView.Counts(
                triage: index, todo: 6 + index, inProgress: 1, inReview: review ? 1 : 0, done: 40 + 7 * index, canceled: 0),
            inProgress: BoardView.Rows(rows: [
                BoardView.InProgressTask(
                    id: "CC-\(200 + index)", title: "Keep the \(board.repo) pages in step with the console",
                    grant: .granted(expires: StudioFixtures.iso(Double(3600 * (index + 1))), zones: BoardView.Rows(rows: [])))
            ]),
            inReview: BoardView.Rows(
                rows: review
                    ? [BoardView.ReviewTask(id: "CC-\(190 + index)", title: "Name the \(board.repo) owners", updatedAt: StudioFixtures.iso(-3600))]
                    : []),
            requests: BoardView.Rows(rows: []), zones: BoardView.Rows(rows: []))
    }
}
