import CCBoardView
import CCStudioModel
import Foundation

// CGRect's members and initializers come from CoreGraphics on macOS, and Xcode 27.3 does not
// see them through Foundation alone (CC-43). Linux has no CoreGraphics: there, Foundation
// declares CGRect whole.
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The Island in each state the catalog draws (CC-28), through the app's own presenter at the
/// fixtures' clock: collapsed and opened with one board, three boards and nothing waiting, the
/// first row chosen from the keyboard, the questions of the sessions the owner started (CC-67),
/// a board that cannot be reached, and no board paired, at a MacBook's notch; and closed with
/// nothing waiting, closed with a count and open on a display without one (CC-78). Foundation
/// only: the catalog draws them, and the tests walk them on Linux.
public enum IslandFixtures {
    /// One state: its name, what the Studio holds, the Island's own state, and the screen it is
    /// drawn at the top of.
    public struct State: Sendable {
        public let name: String
        public let studio: StudioState
        public let island: IslandState
        public let display: IslandDisplay

        init(name: String, studio: StudioState, island: IslandState, display: IslandDisplay = IslandFixtures.notched) {
            self.name = name
            self.studio = studio
            self.island = island
            self.display = display
        }
    }

    /// A 14-inch MacBook Pro's built-in display at its default size: a notch 188 points wide and
    /// 32 tall, the menu bar as tall beside it, and the Dock at the bottom.
    public static let notched = IslandDisplay(
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleFrame: CGRect(x: 0, y: 70, width: 1512, height: 880),
        notchSides: (left: 662, right: 662), safeTop: 32, menuBarHeight: 24)
    /// A display with no notch: the menu bar 25 points tall, and the Dock hidden.
    public static let flat = IslandDisplay(
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1055),
        menuBarHeight: 24)

    static let running = StudioCore.running(version: StudioFixtures.version)
    static let opened = IslandState(isOpen: true, openedBy: .click)

    /// pow/commitcycle alone: two access requests and two tasks In Review.
    static let oneBoard = StudioFixtures.read([StudioFixtures.commitcycleView()], showing: StudioFixtures.commitcycle)
    /// pow/commitcycle, pow/cc-app with a task In Review and no request, and a board whose names
    /// run to the reader's caps.
    static let threeBoards = StudioFixtures.read(
        [StudioFixtures.commitcycleView(), StudioFixtures.ccAppView(), StudioFixtures.longView()],
        showing: StudioFixtures.commitcycle)
    /// pow/cc-app with tasks In Progress and nothing waiting: no request, and no task In Review.
    static let nothingWaiting = StudioFixtures.read([quietView()], showing: StudioFixtures.ccApp)
    /// pow/commitcycle, and pow/cc-app with an access request, a hand-in and the questions of two
    /// sessions the owner started, beside sessions that are not questions (CC-67).
    static let withQuestions = QuestionFixtures.twoBoards()
    /// pow/commitcycle cannot be reached since its last good read, four minutes ago.
    static let boardOffline = StudioFixtures.read(
        [
            StudioFixtures.commitcycleView(
                status: .unreachable, message: "Could not reach dash.commitcycle.com: this Mac could not look up its address.",
                read: -4 * 60),
            StudioFixtures.ccAppView(),
        ], showing: StudioFixtures.commitcycle)

    public static let all: [State] = [
        State(name: "collapsed-one-board", studio: oneBoard, island: IslandState()),
        State(name: "collapsed-three-boards", studio: threeBoards, island: IslandState()),
        State(name: "collapsed-nothing-waiting", studio: nothingWaiting, island: IslandState()),
        State(name: "opened-one-board", studio: oneBoard, island: opened),
        State(name: "opened-three-boards", studio: threeBoards, island: opened),
        State(name: "opened-nothing-waiting", studio: nothingWaiting, island: opened),
        State(name: "opened-from-the-keyboard", studio: threeBoards, island: keyboard(threeBoards)),
        // CC-67
        State(name: "collapsed-with-questions", studio: withQuestions, island: IslandState()),
        State(name: "opened-with-questions", studio: withQuestions, island: opened),
        State(name: "opened-board-offline", studio: boardOffline, island: opened),
        State(name: "opened-no-board-paired", studio: StudioState(core: running), island: opened),
        // CC-78: on a display without a notch, the same shape hangs under the menu bar.
        State(name: "no-notch-collapsed-nothing-waiting", studio: nothingWaiting, island: IslandState(), display: flat),
        State(name: "no-notch-collapsed-one-board", studio: oneBoard, island: IslandState(), display: flat),
        State(name: "no-notch-opened-one-board", studio: oneBoard, island: opened, display: flat),
    ]

    /// The state of this name.
    public static func state(named name: String) -> State? {
        all.first { $0.name == name }
    }

    /// The fixtures' clock, locale, time zone and console.
    public static let context = StudioContext(
        now: StudioFixtures.now, locale: StudioFixtures.locale, timeZone: StudioFixtures.timeZone,
        links: StudioLinks(base: StudioFixtures.base)!)

    /// The Island a state shows, at the fixtures' clock and locale.
    public static func screen(_ state: State) -> IslandScreen {
        IslandPresenter.screen(state.studio, context: context)
    }

    /// Opened from the keyboard, its first row chosen.
    static func keyboard(_ studio: StudioState) -> IslandState {
        IslandState(
            isOpen: true, openedBy: .keyboard, selected: IslandPresenter.screen(studio, context: context).rows.first?.key)
    }

    /// pow/cc-app as ``StudioFixtures/ccAppView()`` has it, with its task In Review gone.
    static func quietView() -> BoardView.Snapshot {
        var view = StudioFixtures.ccAppView()
        view.counts = BoardView.Counts(triage: 0, todo: 4, inProgress: 2, inReview: 0, done: 14, canceled: 0)
        view.inReview = BoardView.Rows(rows: [])
        view.requests = BoardView.Rows(rows: [])
        return view
    }
}

/// The Island held in one fixture state: the catalog's. Nothing it is handed changes it, and
/// nothing opens.
@MainActor
public final class IslandFixtureModel: IslandViewModel {
    public let screen: IslandScreen
    public let state: IslandState
    public var onChange: (@MainActor () -> Void)?

    public init(_ fixture: IslandFixtures.State) {
        screen = IslandFixtures.screen(fixture)
        state = fixture.island
    }

    public func open(_ how: IslandOpening) {}
    public func toggle() {}
    public func close() {}
    public func pointerLeft() {}
    public func move(_ direction: IslandMove) {}
    public func openSelected() {}
    public func open(_ row: IslandRow.Key) {}
    public func studioChanged() {}
}
