import CCBoardView
import CCStudioModel
import Foundation

/// ⌘K's panel in each state the catalog draws (CC-24), with the fixture data a reviewer needs
/// to see each: matches of every kind on two boards, what waits for an empty query, a query
/// that finds nothing, a board not read yet, a board searched in its last good read, a long
/// title, and the core stopped. Foundation only: the catalog draws them, and the link test
/// walks them on Linux.
public enum FindFixtures {
    /// One state: its name, what the panel holds, and the core's state.
    public struct State: Sendable {
        public let name: String
        public let state: FindState
        public let core: StudioCore
    }

    static let commitcycle = StudioFixtures.commitcycle.description
    static let ccApp = StudioFixtures.ccApp.description
    static let website = "pow/website"
    static let running = StudioCore.running(version: StudioFixtures.version)

    static func task(_ board: String, _ id: String, _ title: String, _ state: String) -> Find.Match {
        Find.Match(board: board, kind: .task, id: id, title: title, state: state)
    }

    /// 'reader' on two boards: tasks whose title starts with it, a word of it, a zone and a plan.
    public static let matches = Find.Answer(
        matches: [
            task(commitcycle, "CC-1513", "Reader routes for the Mac: what the core reads, in one call", "In Progress"),
            task(ccApp, "CC-13", "The board reader: the core reads each paired board while a window shows it", "Done"),
            task(ccApp, "CC-21", "Read-only pages: a task, the access requests, the zones and the plans", "Done"),
            Find.Match(board: ccApp, kind: .zone, id: "reader", title: "The board reader"),
            Find.Match(board: commitcycle, kind: .plan, id: "P-3", title: "The board reader's budget"),
            task(commitcycle, "CC-1402", "The proofreader keeps a hand-in's headings", "Todo"),
        ],
        leftOut: 12, paired: [ccApp, commitcycle])

    /// An empty query: what waits for the owner, then what is in progress.
    public static let waiting = Find.Answer(
        matches: [
            task(ccApp, "CC-5", "Pair this Mac with a board: a code the person types in the console", "In Review"),
            task(commitcycle, "CC-1419", "Keep the board's filters in the address", "In Review"),
            Find.Match(board: commitcycle, kind: .request, id: "REQ-31", title: "Answer access requests from the review page", taskId: "CC-1428"),
            task(ccApp, "CC-24", "⌘K finds and opens tasks, zones and plans", "In Progress"),
            task(commitcycle, "CC-1440", "The gate's refusal names the field it checked", "In Progress"),
        ],
        paired: [ccApp, commitcycle])

    /// 'core' with pow/website paired but not read yet, and pow/cc-app read.
    public static let notReadYet = Find.Answer(
        matches: [
            Find.Match(board: ccApp, kind: .zone, id: "core", title: "The core"),
            task(ccApp, "CC-2", "The core: the app's only link to CC", "Done"),
        ],
        paired: [ccApp, website], unread: [Find.Board(board: website, status: .unchecked)])

    /// 'reader' with pow/commitcycle unreachable since its last good read: searched in that read.
    public static let stale = Find.Answer(
        matches: [
            task(commitcycle, "CC-1513", "Reader routes for the Mac: what the core reads, in one call", "In Progress"),
            task(ccApp, "CC-13", "The board reader: the core reads each paired board while a window shows it", "Done"),
        ],
        paired: [ccApp, commitcycle], stale: [Find.Board(board: commitcycle, status: .unreachable)])

    /// A title as long as the core sends, and an id as long.
    public static let long = Find.Answer(
        matches: [
            task(
                StudioFixtures.long.description, "CC-14099",
                "The companion keeps every board's grants, hand-ins and access requests in view while the owner works in another app, and says which ones need them",
                "In Progress")
        ],
        paired: [StudioFixtures.long.description])

    public static let all: [State] = [
        State(
            name: "matches", state: FindState(query: "reader", answer: matches, answeredQuery: "reader"), core: running),
        State(name: "waiting", state: FindState(answer: waiting, answeredQuery: ""), core: running),
        State(
            name: "no-matches",
            state: FindState(query: "quokka", answer: Find.Answer(matches: [], paired: [ccApp, commitcycle]), answeredQuery: "quokka"),
            core: running),
        State(
            name: "not-read-yet", state: FindState(query: "core", answer: notReadYet, answeredQuery: "core"), core: running),
        State(name: "stale-board", state: FindState(query: "reader", answer: stale, answeredQuery: "reader"), core: running),
        State(
            name: "long-title", state: FindState(query: "companion", answer: long, answeredQuery: "companion"), core: running),
        State(name: "core-stopped", state: FindState(query: "reader"), core: .stopped),
    ]

    /// The state of this name.
    public static func state(named name: String) -> State? {
        all.first { $0.name == name }
    }

    /// The fixtures' clock, locale, time zone and console.
    public static let context = StudioContext(
        now: StudioFixtures.now, locale: StudioFixtures.locale, timeZone: StudioFixtures.timeZone,
        links: StudioLinks(base: StudioFixtures.base)!)

    /// The screen of a state, at the fixtures' locale.
    public static func screen(_ state: State) -> FindScreen {
        FindPresenter.screen(state.state, core: state.core, context: context)
    }
}

/// The panel held in one fixture state: the catalog's. Up and Down move the selection as the
/// app's do; nothing is asked, and nothing opens.
@MainActor
public final class FindFixtureModel: FindViewModel {
    public var onChange: (@MainActor () -> Void)?
    private var state: FindState
    private let core: StudioCore

    public init(_ fixture: FindFixtures.State) {
        state = fixture.state
        core = fixture.core
    }

    public var screen: FindScreen {
        FindPresenter.screen(state, core: core, context: FindFixtures.context)
    }

    public func type(_ query: String) {
        state.query = query
        onChange?()
    }

    public func move(_ direction: FindMove) {
        let screen = screen
        guard !screen.rows.isEmpty else { return }
        let index = screen.selectedIndex ?? 0
        let next =
            switch direction {
            case .up: max(index - 1, 0)
            case .down: min(index + 1, screen.rows.count - 1)
            }
        state.selected = screen.rows[next].key
        onChange?()
    }

    public func select(_ row: FindRow.Key) {
        state.selected = row
        onChange?()
    }

    public func openSelected() {}
    public func open(_ row: FindRow.Key) {}
    public func close() {}
}
