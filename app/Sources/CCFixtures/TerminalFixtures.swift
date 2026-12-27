import CCBoardView
import CCStudioModel
import Foundation

/// The Terminal (CC-63) in each state the catalog draws, every one in the Terminal world: one
/// board, three boards, a board whose last read failed beside one whose key stopped working, no
/// session on this Mac, many sessions and many events, the core stopped, and the questions of the
/// sessions the person started, which wait on them above the table, beside a Lead's session that
/// waits, which only the table lists (CC-67). The sessions are CC-57's, and each board's events
/// what its view holds of what happened (CC-32). Foundation only: the catalog draws them, and the
/// tests lay them out on Linux.
public enum TerminalFixtures {
    public static let commitcycle = StudioFixtures.commitcycle
    public static let ccApp = StudioFixtures.ccApp
    public static let long = StudioFixtures.long

    /// Every state, by name, in the order the catalog draws them.
    public static let all: [(name: String, state: StudioState)] = [
        ("one-board", terminal([commitcycleView()], sessions: SessionsFixtures.twoBoards, showing: commitcycle)),
        (
            "three-boards",
            terminal([commitcycleView(), ccAppView(), StudioFixtures.longView()], sessions: SessionsFixtures.twoBoards, showing: commitcycle)
        ),
        ("read-failed", terminal([unreachableView(), ccAppView(), notPairedView()], sessions: SessionsFixtures.twoBoards, showing: ccApp)),
        ("no-session", terminal([commitcycleView(), ccAppView()], sessions: SessionsFixtures.none, showing: ccApp)),
        ("many-sessions", terminal([commitcycleView(), ccAppView(), StudioFixtures.longView()], sessions: many, showing: commitcycle)),
        ("core-stopped", coreStopped()),
        ("questions", questions()),
    ]

    /// The state of a fixture, by name.
    public static func state(named name: String) -> StudioState? {
        all.first { $0.name == name }?.state
    }

    /// Boards read by a running core, one of them chosen, this Mac's sessions as the core
    /// reported them, in the Terminal world.
    public static func terminal(_ views: [BoardView.Snapshot], sessions: SessionsView.Snapshot?, showing board: BoardName) -> StudioState {
        var state = StudioFixtures.read(views, showing: board)
        if let sessions { state.receiveSessions(sessions) }
        state.show(.terminal)
        return state
    }

    // MARK: - The boards

    /// pow/commitcycle as the Studio's fixtures read it, with what happened on it: seven events
    /// held, and four older ones it holds no more.
    public static func commitcycleView() -> BoardView.Snapshot {
        var view = StudioFixtures.commitcycleView()
        view.events = BoardView.Rows(rows: commitcycleEvents, leftOut: 4)
        return view
    }

    /// pow/cc-app as the Studio's fixtures read it, with three events.
    public static func ccAppView() -> BoardView.Snapshot {
        var view = StudioFixtures.ccAppView()
        view.events = BoardView.Rows(rows: ccAppEvents)
        return view
    }

    /// pow/commitcycle's events, newest first, as the core lists them: every kind the board
    /// writes, a decision with its zone and mode among them.
    public static let commitcycleEvents: [BoardView.Event] = [
        event(-12 * 60, .closed, "CC-1402", "Count the zones on the board page"),
        event(-25 * 60, .approved, "CC-1440", "The gate's refusal names the field it checked", zone: "Shared contracts", mode: .write),
        event(-64 * 60, .sentBack, "CC-1398", "Plans show their phases in order"),
        event(-2 * 3600, .paused, "CC-1377", "The audit trail names who closed a task"),
        event(-3 * 3600, .denied, "CC-1428", "Answer access requests from the review page", zone: "Database schema", mode: .write),
        event(-5 * 3600, .canceled, "CC-1366", nil),
        event(-7 * 3600, .closed, "CC-1359", "Grants say when they end, in the drawer"),
    ]

    /// pow/cc-app's events, newest first.
    public static let ccAppEvents: [BoardView.Event] = [
        event(-40 * 60, .closed, "CC-12", "The board reader: one view a board, kept current"),
        event(-90 * 60, .approved, "CC-14", "The Studio window", zone: nil, mode: nil),
        event(-4 * 3600, .closed, "CC-11", "The core speaks JSON lines"),
    ]

    /// One of a board's events, written `ago` seconds before the fixtures' clock.
    static func event(
        _ ago: TimeInterval, _ kind: BoardView.EventKind, _ task: String, _ title: String?, zone: String? = nil,
        mode: BoardView.Mode? = nil
    ) -> BoardView.Event {
        BoardView.Event(t: StudioFixtures.iso(ago), kind: kind, taskId: task, taskTitle: title, zoneName: zone, mode: mode)
    }

    /// pow/commitcycle, which this Mac could not reach four minutes after its last good read:
    /// its rows and events are that read's.
    static func unreachableView() -> BoardView.Snapshot {
        var view = StudioFixtures.commitcycleView(
            status: .unreachable, message: "Could not reach dash.commitcycle.com: this Mac could not look up its address.",
            read: -4 * 60)
        view.events = BoardView.Rows(rows: commitcycleEvents, leftOut: 4)
        return view
    }

    /// The board whose names run to the reader's caps, which stopped taking this Mac's key.
    static func notPairedView() -> BoardView.Snapshot {
        var view = StudioFixtures.longView()
        view.status = .notPaired
        view.message = "\(long) no longer accepts this Mac's key."
        return view
    }

    // MARK: - The sessions

    /// Twenty-four sessions on three boards, eight on each: workers at every state, waiting on
    /// every kind of thing, and a Lead on each board; and two the core left out.
    public static let many: SessionsView.Snapshot = {
        let home = SessionsFixtures.home
        let states: [(SessionsView.State, SessionsView.Wait?)] = [
            (.working, nil), (.waiting, .permission), (.working, nil), (.turnEnded, nil), (.waiting, .question), (.started, nil),
            (.waiting, .plan), (.ended, nil),
        ]
        let boards: [(board: BoardName, folder: String, tasks: [String?])] = [
            (commitcycle, "commitcycle", ["CC-1431", "CC-1428", "CC-1440", "CC-1419", "CC-1425", "CC-1450", nil, "CC-1452"]),
            (ccApp, "cc-app", ["CC-14", "CC-15", "CC-5", "CC-16", "CC-17", "CC-18", nil, "CC-19"]),
            (long, "commitcycle-desktop-companion", ["CC-14099", "CC-14102", "CC-14077", "CC-14110", "CC-14111", "CC-14112", nil, "CC-14113"]),
        ]
        var rows: [SessionsView.Session] = []
        for (index, (state, wait)) in states.enumerated() {
            for (number, entry) in boards.enumerated() {
                let task = entry.tasks[index]
                let folder = task.map { "\(home)/code/\(entry.folder)-wt/\($0.lowercased())" } ?? "\(home)/code/\(entry.folder)"
                rows.append(
                    SessionsFixtures.session(
                        "\(entry.folder)-\(index)", cwd: folder, branch: task.map { "task/\($0)" } ?? "main", board: entry.board, task: task,
                        state: state, waitingFor: wait, ago: TimeInterval((index * 3 + number + 1) * 70), pid: 60_000 + index * 10 + number,
                        name: task == nil ? "Lead for \(entry.folder)" : nil))
            }
        }
        var view = SessionsFixtures.twoBoards
        view.sessions = SessionsView.Sessions(rows: rows, leftOut: 2)
        return view
    }()

    /// pow/commitcycle and pow/cc-app, with their events, pow/cc-app chosen with an access request
    /// pending, and the sessions of CC-67's fixtures: two questions, which wait on the person with
    /// the requests and the tasks In Review, and a Lead's session that waits, which is none: the
    /// table lists it, and what waits on the person does not.
    static func questions() -> StudioState {
        var view = ccAppView()
        view.requests = QuestionFixtures.ccAppView().requests
        return terminal([commitcycleView(), view], sessions: QuestionFixtures.view, showing: ccApp)
    }

    /// The core stopped after the boards and the sessions were read: neither is read until it
    /// runs again.
    static func coreStopped() -> StudioState {
        var state = terminal([commitcycleView(), ccAppView()], sessions: SessionsFixtures.twoBoards, showing: commitcycle)
        state.coreChanged(.stopped)
        return state
    }
}
