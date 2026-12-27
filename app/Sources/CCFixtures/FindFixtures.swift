import CCBoardView
import CCStudioModel
import Foundation

/// ⌘K's panel in each state the catalog draws (CC-24), with the fixture data a reviewer needs
/// to see each: matches of every kind on two boards, what waits for an empty query, a query
/// that finds nothing, a board not read yet, a board searched in its last good read, a long
/// title, and the core stopped; then sessions found beside the core's matches (CC-69), this
/// Mac's and the SSH hosts', by a task's id and by their branch; then the line that sends the
/// words to the boards' search, the search under way, and what three boards answered (CC-73).
/// Foundation only: the catalog draws them, and the link test walks them on Linux.
public enum FindFixtures {
    /// One state: its name, what the panel holds, the core's state, and the sessions the
    /// Studio holds (CC-69). CC-73: and whether it offers the line that sends the words to the
    /// boards' search, as the app's panel does.
    public struct State: Sendable {
        public let name: String
        public let state: FindState
        public let core: StudioCore
        public let sessions: FindSessions
        public let searchesBoards: Bool

        init(name: String, state: FindState, core: StudioCore, sessions: FindSessions = FindSessions(), searchesBoards: Bool = false) {
            self.name = name
            self.state = state
            self.core = core
            self.sessions = sessions
            self.searchesBoards = searchesBoards
        }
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

    // MARK: - Sessions (CC-69)

    /// The sessions the sessions page's fixtures hold: this Mac's on both boards, and those of
    /// build-box and, with `mini`, of someone@mini.local, both read.
    public static func sessions(mini: Bool = true) -> FindSessions {
        let hosts = [SessionsFixtures.buildBoxRead] + (mini ? [SessionsFixtures.miniRead] : [])
        return FindSessions(
            SessionsFixtures.machines(SessionsFixtures.page(SessionsFixtures.twoBoards, showing: StudioFixtures.ccApp), hosts))
    }

    /// 'cc-14': the task by its id, then its session on this Mac, which a Lead started and which
    /// waits for the person's permission; then, by their branches and folders, pow/commitcycle's
    /// CC-1431 and CC-1428 on this Mac, and a Codex session of CC-1431 on build-box.
    public static let sessionsByTask = Find.Answer(
        matches: [
            task(
                ccApp, "CC-14", "The Studio window: a room for each paired board, read-only, where every row opens its page in the console",
                "In Progress")
        ],
        paired: [ccApp, commitcycle])

    /// 'main': a task whose title starts with it, then the Leads on main by their branch, this
    /// Mac's, one ended, one named and one on pow/commitcycle, and build-box's; then a plan
    /// whose title has the word.
    public static let sessionsOnMain = Find.Answer(
        matches: [
            task(commitcycle, "CC-1443", "Main stays deployable: no branch reaches production", "In Review"),
            Find.Match(board: commitcycle, kind: .plan, id: "P-4", title: "Keep main green"),
        ],
        paired: [ccApp, commitcycle])

    /// The sessions of `sessions(mini: false)`, with Codex's on this Mac beside Claude Code's
    /// (CC-65): one CC started for CC-66, which waits for the person to sign in, one whose turn
    /// ended, and a codex the person started on pow/cc-app's main, whose state nothing reports.
    public static let codexSessions = FindSessions(
        SessionsFixtures.machines(SessionsFixtures.page(SessionsFixtures.withCodex, showing: StudioFixtures.ccApp), [SessionsFixtures.buildBoxRead]))

    // MARK: - The boards' search (CC-73)

    /// 'budget' on three boards: a plan and a task the core's find holds, then what the boards'
    /// own search found for the words once the person chose the line: pow/cc-app's, by meaning,
    /// files and words; pow/website's, whose search by meaning is off; and pow/commitcycle's
    /// refusal, in its words.
    public static let budget = Find.Answer(
        matches: [
            Find.Match(board: commitcycle, kind: .plan, id: "P-3", title: "The board reader's budget"),
            task(ccApp, "CC-45", "Keep the reader's reads under the board's budget", "Done"),
        ],
        paired: [ccApp, commitcycle, website])

    public static let budgetFound = FindBoard.Answer(results: [
        .found(
            board: ccApp,
            rows: [
                PageView.RelatedTask(
                    taskId: "CC-13", title: "The board reader: the core reads each paired board while a window shows it", state: "Done",
                    why: "Its reads count against the same budget.", via: [.meaning, .words]),
                PageView.RelatedTask(
                    taskId: "CC-33", title: "The audit trail and the files' history", state: "Done", shared: ["core/src/board/pages.ts"],
                    via: [.files]),
                PageView.RelatedTask(taskId: "CC-35", title: "The task page: every part the console's drawer shows", state: "Done", via: [.meaning]),
            ], meaning: true),
        .failed(board: commitcycle, message: "pow/commitcycle is rate limited; reading it again in 60 s."),
        .found(
            board: website,
            rows: [PageView.RelatedTask(taskId: "CC-210", title: "The pricing page names each plan's read budget", state: "Todo", via: [.words])],
            meaning: false),
    ])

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
        State(
            name: "sessions", state: FindState(query: "cc-14", answer: sessionsByTask, answeredQuery: "cc-14"), core: running,
            sessions: sessions()),
        State(
            name: "sessions-leads", state: FindState(query: "main", answer: sessionsOnMain, answeredQuery: "main"), core: running,
            sessions: sessions(mini: false)),
        // CC-65: 'main' with Codex's sessions on this Mac: beside the Leads, the codex the person
        // started there, 'Not reported', 'Codex on this Mac'.
        State(
            name: "sessions-codex", state: FindState(query: "main", answer: sessionsOnMain, answeredQuery: "main"), core: running,
            sessions: codexSessions),
        // CC-73: the line after the rows that sends the words to the boards, as the app offers it;
        // chosen, while the boards are asked; and what they found.
        State(
            name: "board-search", state: FindState(query: "reader", answer: matches, answeredQuery: "reader"), core: running,
            searchesBoards: true),
        State(
            name: "board-searching",
            state: FindState(
                query: "budget", answer: budget, answeredQuery: "budget", selected: FindPresenter.searchKey,
                boardSearch: FindBoardSearch(query: "budget", boards: budget.paired)),
            core: running, searchesBoards: true),
        State(
            name: "board-results",
            state: FindState(
                query: "budget", answer: budget, answeredQuery: "budget", selected: FindRow.Key(board: ccApp, kind: .related, id: "CC-13"),
                boardSearch: FindBoardSearch(query: "budget", boards: budget.paired, answer: budgetFound)),
            core: running, searchesBoards: true),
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
        FindPresenter.screen(state.state, core: state.core, context: context, sessions: state.sessions, searchesBoards: state.searchesBoards)
    }
}

/// The panel held in one fixture state: the catalog's. Up and Down move the selection as the
/// app's do; nothing is asked, and nothing opens.
@MainActor
public final class FindFixtureModel: FindViewModel {
    public var onChange: (@MainActor () -> Void)?
    private var state: FindState
    private let core: StudioCore
    private let sessions: FindSessions
    private let searchesBoards: Bool

    public init(_ fixture: FindFixtures.State) {
        state = fixture.state
        core = fixture.core
        sessions = fixture.sessions
        searchesBoards = fixture.searchesBoards
    }

    public var screen: FindScreen {
        FindPresenter.screen(state, core: core, context: FindFixtures.context, sessions: sessions, searchesBoards: searchesBoards)
    }

    public func type(_ query: String) {
        state.query = query
        onChange?()
    }

    public func move(_ direction: FindMove) {
        let screen = screen
        let rows = screen.allRows
        guard !rows.isEmpty else { return }
        let index = screen.selectedIndex ?? 0
        let next =
            switch direction {
            case .up: max(index - 1, 0)
            case .down: min(index + 1, rows.count - 1)
            }
        state.selected = rows[next].key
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
