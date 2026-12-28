import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// ⌘K's sessions (CC-69): this Mac's and the SSH hosts', as the Studio's state holds them, are
/// found by their name, their task's id and title, their folder and their branch, and set
/// among the core's tasks, zones and plans by the rank the core gives a task. Each row says who
/// the session is, its task, its state in the sessions page's words and where it runs, and opens
/// it where the app shows it: this Mac's its place, a host's its task's page, a Lead the board's
/// sessions page. With no session known, nothing is added, and the model asks the core nothing
/// but its find.
@Suite @MainActor struct FindSessionsTests {
    static let ccApp = StudioFixtures.ccApp
    static let commitcycle = StudioFixtures.commitcycle
    static let context = FindFixtures.context
    static let running = StudioCore.running(version: "1")
    /// The space between a number and its unit.
    static let nb = "\u{00A0}"
    let app = "pow/cc-app"
    let cc = "pow/commitcycle"

    // MARK: - Fixtures of the tests' own

    /// One of this Mac's sessions, its state taken `ago` seconds before the fixtures' clock.
    func mac(
        _ id: String, name: String? = nil, board: String? = "pow/cc-app", task: String? = nil, cwd: String, branch: String? = nil,
        startedBy: SessionsView.Starter = .you, state: SessionsView.State = .working, ago: TimeInterval = 4 * 60
    ) -> SessionsView.Session {
        SessionsView.Session(
            id: id, cwd: cwd, branch: branch, board: board, task: task, startedBy: startedBy, state: state, since: StudioFixtures.iso(-ago),
            name: name, heardFrom: .hooks)
    }

    /// One of a host's sessions, started `ago` seconds before the fixtures' clock.
    func host(
        _ pid: Int, engine: HostsView.Engine = .claude, board: String? = "pow/cc-app", task: String? = nil, cwd: String,
        branch: String? = nil, ago: TimeInterval = 9 * 60
    ) -> HostsView.Session {
        HostsView.Session(pid: pid, engine: engine, cwd: cwd, branch: branch, board: board, task: task, since: StudioFixtures.iso(-ago))
    }

    func answer(_ matches: [Find.Match] = [], leftOut: Int = 0, paired: [String] = ["pow/cc-app"]) -> Find.Answer {
        Find.Answer(matches: matches, leftOut: leftOut, paired: paired)
    }

    func task(_ id: String, _ title: String, on board: String = "pow/cc-app") -> Find.Match {
        Find.Match(board: board, kind: .task, id: id, title: title, state: "In Progress")
    }

    func screen(_ query: String, _ answer: Find.Answer, _ sessions: FindSessions, core: StudioCore = running) -> FindScreen {
        FindPresenter.screen(FindState(query: query, answer: answer, answeredQuery: query), core: core, context: Self.context, sessions: sessions)
    }

    func screen(named name: String) throws -> FindScreen {
        FindFixtures.screen(try #require(FindFixtures.state(named: name), "no state \(name)"))
    }

    /// A session named and bound to CC-14 on this Mac, and a host's bound to CC-5, with the titles
    /// the board's view gives both tasks.
    var two: FindSessions {
        FindSessions(
            mac: [
                mac(
                    "s-login", name: "Fix the login", task: "CC-14", cwd: "/Users/someone/code/login-fix", branch: "task/CC-14-the-studio-window")
            ],
            hosts: [
                FindSessions.Host(
                    host: "build-box",
                    sessions: [host(61207, task: "CC-5", cwd: "/home/someone/pairing", branch: "task/CC-5-pair-this-mac")])
            ],
            titles: [Self.ccApp: ["CC-14": "The Studio window: a room for each paired board", "CC-5": "Pair this Mac with a board"]])
    }

    // MARK: - What finds a session

    @Test func aSessionIsFoundByItsNameItsTasksIdAndTitleItsFolderAndItsBranch() {
        func found(_ query: String) -> [String] {
            screen(query, answer(), two).rows.map(\.key.id)
        }
        // Its name.
        #expect(found("fix the") == ["s-login"])
        #expect(found("LOGIN") == ["s-login"])
        // Its task's id, and the number of it, as the core finds a task.
        #expect(found("CC-14") == ["s-login"])
        #expect(found("cc-5") == ["build-box 61207"])
        #expect(found("5") == ["build-box 61207"])
        #expect(found("014") == ["s-login"])
        // Its task's title, as the board's view names it: a word of it.
        #expect(found("room") == ["s-login"])
        #expect(found("board") == ["s-login", "build-box 61207"])
        // Its folder: its name, and its path.
        #expect(found("login-fix") == ["s-login"])
        #expect(found("pairing") == ["build-box 61207"])
        #expect(found("someone") == ["s-login", "build-box 61207"])
        // Its branch.
        #expect(found("task/cc-14") == ["s-login"])
        #expect(found("pair-this") == ["build-box 61207"])
        // Case and diacritics do not count, as in the core's find.
        #expect(found("Fíx THE") == ["s-login"])
        // Nothing else: not the host's name, nor its state.
        #expect(found("build-box").isEmpty)
        #expect(found("working").isEmpty)
        #expect(found("quokka").isEmpty)

        // A task's title only when the board's view holds the task.
        var untitled = two
        untitled.titles = [:]
        #expect(screen("room", answer(), untitled).rows.isEmpty)
    }

    @Test func theRanksAreTheCoresRanks() {
        #expect(FindRank.fold(query: "  Café \t Reader\n") == "cafe reader")
        #expect(FindRank.title("the board reader", "reader") == .word)
        #expect(FindRank.title("reader routes", "reader") == .starts)
        #expect(FindRank.title("proofreader", "reader") == .anywhere)
        #expect(FindRank.title("proofreader and reader", "reader") == .word)
        #expect(FindRank.title("task/cc-14-the-studio", "cc-14") == .word)
        #expect(FindRank.title("the core", "reader") == nil)
        #expect(FindRank.isId("CC-024", "24", byNumber: true))
        #expect(!FindRank.isId("CC-024", "24", byNumber: false))
        #expect(!FindRank.isId("CC-124", "24", byNumber: true))
        #expect(FindRank.of(task("CC-24", "Find tasks"), "cc-24") == .exact)
        #expect(FindRank.of(task("CC-24", "Find tasks"), "24") == .exact)
        #expect(FindRank.of(task("CC-24", "Find tasks"), "find") == .starts)
        #expect(FindRank.of(Find.Match(board: app, kind: .zone, id: "core", title: "The core"), "core") == .exact)
        #expect(FindRank.of(Find.Match(board: app, kind: .zone, id: "core-app", title: "The app"), "core") == .anywhere)
        #expect(FindRank.of(Find.Match(board: app, kind: .plan, id: "P-1", title: "CC for Mac"), "mac") == .word)
        #expect(FindRank.of(task("CC-24", "Find tasks"), "") == nil)
    }

    // MARK: - Ranking beside the core's matches

    @Test func sessionsRankBesideTheCoresTasksZonesAndPlans() {
        // 'login', as the core answers it: a zone by its id, a task whose title starts with it, a
        // zone with a word of it, and a plan whose title holds it.
        let core = answer([
            Find.Match(board: app, kind: .zone, id: "login", title: "Sign-in"),
            task("CC-30", "Login with a passkey"),
            Find.Match(board: app, kind: .zone, id: "auth", title: "The login and its keys"),
            Find.Match(board: app, kind: .plan, id: "P-2", title: "Relogin flow"),
        ])
        let sessions = FindSessions(
            mac: [
                mac("starts", name: "login page fix", cwd: "/Users/someone/code/a"),
                mac("word", task: "CC-31", cwd: "/Users/someone/code/b", branch: "task/CC-31-fix-login"),
            ],
            hosts: [
                FindSessions.Host(host: "build-box", sessions: [host(7001, cwd: "/home/someone/relogin")]),
                FindSessions.Host(host: "mini", sessions: [host(7002, cwd: "/Users/someone/relogin-2")]),
            ])
        let rows = screen("login", core, sessions).rows
        // Each session after the core's matches that rank as well or better, before those that
        // rank worse; the core's first within a rank, then this Mac's, then each host's in
        // Machines' order.
        #expect(rows.map(\.code) == ["login", "CC-30", "No task", "auth", "CC-31", "P-2", "No task", "No task"])
        #expect(rows.map(\.key.id) == ["login", "CC-30", "starts", "auth", "word", "P-2", "build-box 7001", "mini 7002"])
        #expect(rows.map(\.kind) == [.zone, .task, .session, .zone, .session, .plan, .session, .session])

        // The hosts in the order the person named them.
        var swapped = sessions
        swapped.hosts.reverse()
        #expect(screen("login", core, swapped).rows.suffix(2).map(\.key.id) == ["mini 7002", "build-box 7001"])

        // A session of the task found by its id comes straight after it, before the titles.
        let byId = answer([task("CC-31", "Fix the login"), task("CC-2", "CC-31's follow-up")])
        #expect(screen("CC-31", byId, sessions).rows.map(\.key.id) == ["CC-31", "word", "CC-2"])
        #expect(screen("31", byId, sessions).rows.map(\.key.id) == ["CC-31", "word", "CC-2"])

        // The core's order is never broken, whatever rank the app works out for its rows: a
        // session goes before the first that ranks worse than it, and the rest follow as the
        // core gave them.
        let unordered = answer([
            Find.Match(board: app, kind: .plan, id: "P-9", title: "Relogin later"), task("CC-40", "Login again"),
        ])
        #expect(screen("login", unordered, sessions).rows.map(\.key.id) == ["starts", "word", "P-9", "CC-40", "build-box 7001", "mini 7002"])
    }

    @Test func thePanelShowsAtMostFiftyMatchesAndCountsTheRestWithTheCores() {
        let sessions = FindSessions(
            mac: [mac("starts", name: "login page fix", cwd: "/Users/someone/code/a")],
            hosts: [FindSessions.Host(host: "build-box", sessions: [host(7001, cwd: "/home/someone/relogin")])])
        // Fifty of the core's, each a word of a title: the session whose name starts with the
        // query comes first, the host's, holding it, after them all, and the last two go.
        let words = answer((1...50).map { task("CC-\($0)", "Fix the login \($0)") }, leftOut: 7)
        let screen = screen("login", words, sessions)
        #expect(screen.rows.count == 50)
        #expect(screen.rows.first?.key.id == "starts")
        #expect(screen.rows.last?.code == "CC-49")
        #expect(screen.more == "and 9 more")
        #expect(screen.summary == "50 matches, and 9 more")
        // Fewer: every match shown, sessions counted.
        let few = self.screen("login", answer([task("CC-30", "Login with a passkey")]), sessions)
        #expect(few.rows.count == 3 && few.more == nil && few.summary == "3 matches")
    }

    // MARK: - Each row's words and place

    @Test func eachRowSaysWhoTheSessionIsItsTaskItsStateAndWhereItRunsAndOpensItsPlace() throws {
        let nb = Self.nb
        let screen = try screen(named: "sessions")
        #expect(screen.query == "cc-14")
        // The task by its id; its session on this Mac by its task's id; then, by their branches
        // and folders, pow/commitcycle's two on this Mac and build-box's Codex session.
        #expect(screen.rows.map(\.kind) == [.task, .session, .session, .session, .session])
        #expect(screen.rows.map(\.code) == ["CC-14", "CC-14", "CC-1431", "CC-1428", "CC-1431"])
        let sessions = Array(screen.rows.dropFirst())
        #expect(sessions.map(\.title) == ["CC-14's session", "CC-1431's session", "CC-1428's session", "CC-1431's session"])
        #expect(sessions.map(\.detail) == [
            "Waiting 2\(nb)min for your permission", "Working for 6\(nb)min", "Turn ended 18\(nb)min ago", "Running for 25\(nb)min",
        ])
        #expect(sessions.map(\.runs) == [
            "Claude Code on this Mac · Started by Lead, not by you", "Claude Code on this Mac", "Claude Code on this Mac",
            "Codex on build-box",
        ])
        #expect(sessions.map(\.board) == [app, cc, cc, cc])
        #expect(sessions.map(\.kindLabel) == ["Session", "Session", "Session", "Session"])
        // This Mac's open their place (CC-60); a host's its task's page, as Machines' rows do.
        #expect(sessions.map(\.place) == [
            .session(Self.ccApp, "CC-14"), .session(Self.commitcycle, "CC-1431"), .session(Self.commitcycle, "CC-1428"),
            .task(Self.commitcycle, "CC-1431"),
        ])
        #expect(sessions.allSatisfy { $0.offer == nil && $0.place.isInApp })
        #expect(
            sessions[0].voiceOver
                == "Session, CC-14's session, CC-14, The Studio window: a room for each paired board, read-only, where every row opens its page in the console, Waiting 2\(nb)min for your permission, Claude Code on this Mac, on pow/cc-app. Started by Lead, not by you. Opens CC-14's session"
        )
        #expect(
            sessions[1].voiceOver
                == "Session, CC-1431's session, CC-1431, Show a zone's risk in the task drawer, Working for 6\(nb)min, Claude Code on this Mac, on pow/commitcycle. Opens CC-1431's session"
        )
        #expect(
            sessions[3].voiceOver
                == "Session, CC-1431's session, CC-1431, Show a zone's risk in the task drawer, Running for 25\(nb)min, Codex on build-box, on pow/commitcycle. Opens CC-1431"
        )
        // Each is told apart from the others, and from the core's matches.
        #expect(Set(screen.rows.map(\.key)).count == screen.rows.count)
        #expect(sessions.map(\.key) == [
            FindRow.Key(board: app, kind: .session, id: "0f6c7a52-2b2b-4c52-9a52-6d1e8b3f0c52"),
            FindRow.Key(board: cc, kind: .session, id: "c3d5e7f9-0a2b-4c6d-8e0f-1a3b5c7d9e1f"),
            FindRow.Key(board: cc, kind: .session, id: "e5f7a9b1-2c4d-4e6f-8a0b-3c5d7e9f1a2b"),
            FindRow.Key(board: cc, kind: .session, id: "build-box 60488"),
        ])
        #expect(screen.summary == "5 matches")
        #expect(screen.selected == screen.rows.first?.key)
    }

    @Test func aLeadsSessionAndAnotherBoardsAppearWithTheirWords() throws {
        let nb = Self.nb
        // 'main': the Leads on main, by their branch, beside a task and a plan.
        let screen = try screen(named: "sessions-leads")
        #expect(screen.rows.map(\.code) == ["CC-1443", "No task", "No task", "No task", "No task", "P-4"])
        let leads = Array(screen.rows.dropFirst().prefix(4))
        // Who: its name, else its folder's; No task where a task's id goes.
        #expect(leads.map(\.title) == ["cc-app", "Lead for P-1", "Triage the plan", "cc-app"])
        #expect(leads.map(\.detail) == ["Ended 7\(nb)min ago", "Working for 12\(nb)min", "Turn ended 3\(nb)h ago", "Running for 41\(nb)min"])
        #expect(leads.map(\.runs) == ["Claude Code on this Mac", "Claude Code on this Mac", "Claude Code on this Mac", "Claude Code on build-box"])
        // Another board's is on its board, and opens that board's page.
        #expect(leads.map(\.board) == [app, app, cc, app])
        // A Lead has no task, and no place of its own: it opens the sessions page that lists it.
        #expect(leads.map(\.place) == [.sessions(Self.ccApp), .sessions(Self.ccApp), .sessions(Self.commitcycle), .sessions(Self.ccApp)])
        #expect(
            leads[1].voiceOver
                == "Session, Lead for P-1, No task, Working for 12\(nb)min, Claude Code on this Mac, on pow/cc-app. Opens Agent sessions")
        #expect(
            leads[2].voiceOver
                == "Session, Triage the plan, No task, Turn ended 3\(nb)h ago, Claude Code on this Mac, on pow/commitcycle. Opens Agent sessions")
        #expect(
            leads[3].voiceOver
                == "Session, cc-app, No task, Running for 41\(nb)min, Claude Code on build-box, on pow/cc-app. Opens Agent sessions")

        // A session a Lead started says so, on this Mac and on a host, and opens its task.
        let started = self.screen("cc-5", answer(paired: [app, cc]), FindFixtures.sessions())
        let byLead = try #require(started.rows.first)
        #expect(byLead.key.id == "build-box 61207")
        #expect(byLead.runs == "Claude Code on build-box · Started by Lead, not by you")
        #expect(byLead.place == .task(Self.ccApp, "CC-5"))
        #expect(
            byLead.voiceOver
                == "Session, CC-5's session, CC-5, Pair this Mac with a board: a code the person types in the console, Running for 9\(nb)min, Claude Code on build-box, on pow/cc-app. Started by Lead, not by you. Opens CC-5"
        )

        // With one board paired, no row names it.
        let one = self.screen("main", answer(), FindFixtures.sessions())
        #expect(one.rows.map(\.board).allSatisfy { $0 == nil })
        #expect(one.rows.map(\.title) == ["cc-app", "Lead for P-1", "cc-app", "cc-app"])
        #expect(one.rows[1].voiceOver == "Session, Lead for P-1, No task, Working for 12\(nb)min, Claude Code on this Mac. Opens Agent sessions")
    }

    @Test func theRowsAreTheSessionsPagesWordsForTheSameSession() throws {
        // Every state and wait the sessions page words, in its own words.
        let context = Self.context
        for state in SessionsView.State.allCases {
            for wait in [nil] + SessionsView.Wait.allCases.map(Optional.some) where wait == nil || state == .waiting {
                let session = mac("s", task: "CC-14", cwd: "/Users/someone/code/x", state: state, ago: 90)
                var waiting = session
                waiting.waitingFor = wait
                let row = try #require(screen("cc-14", answer(), FindSessions(mac: [waiting])).rows.first)
                // A state nothing reports (CC-65) in its chip's words: the page's line says why, at
                // more length than the row holds.
                let words =
                    state == .notReported ? SessionsPresenter.stateChip(state).text : SessionsPresenter.stateWords(waiting, context: context)
                #expect(row.detail == words, "\(state)")
            }
        }
        let read = try #require(SessionsFixtures.buildBoxRead.sessions?.rows.first)
        #expect(SessionsPresenter.runningWords(read, context: context) == "Running for 9\(Self.nb)min")
        var unread = read
        unread.since = "not a time"
        #expect(SessionsPresenter.runningWords(unread, context: context) == "Running")
    }

    // MARK: - Codex's sessions on this Mac (CC-65)

    @Test func aCodexSessionOnThisMacSaysCodexAndOneCCDidNotStartIsNotReportedAsOnTheSessionsPage() throws {
        let nb = Self.nb
        let sessions = FindSessions(
            mac: [SessionsFixtures.codexSigningIn, SessionsFixtures.codexNotReported],
            titles: [Self.ccApp: ["CC-66": "The Mac check's tests"]])

        // A Codex session CC started for CC-66, waiting for the person to sign in: found by its task,
        // and run by Codex on this Mac, in the row and in what VoiceOver reads.
        let started = try #require(screen("cc-66", answer(), sessions).rows.first)
        #expect(started.key == FindRow.Key(board: app, kind: .session, id: "codex:52390"))
        #expect(started.code == "CC-66" && started.title == "CC-66's session")
        #expect(started.detail == "Waiting 30\(nb)s for you to sign in")
        #expect(started.runs == "Codex on this Mac")
        #expect(started.place == .session(Self.ccApp, "CC-66"))
        #expect(
            started.voiceOver
                == "Session, CC-66's session, CC-66, The Mac check's tests, Waiting 30\(nb)s for you to sign in, Codex on this Mac. Opens CC-66's session"
        )

        // A codex the person started on main, found by its branch: nothing reports its state, and the
        // row says so as the sessions page's chip does, 'Not reported', with no time.
        let found = screen("main", answer(), sessions)
        #expect(found.rows.map(\.key.id) == ["codex:50877"])
        let unreported = try #require(found.rows.first)
        #expect(unreported.code == "No task" && unreported.title == "cc-app")
        #expect(unreported.detail == "Not reported")
        #expect(unreported.runs == "Codex on this Mac")
        #expect(unreported.place == .sessions(Self.ccApp))
        #expect(unreported.voiceOver == "Session, cc-app, No task, Not reported, Codex on this Mac. Opens Agent sessions")
        // The sessions page's row for the same session: the same chip, and the same engine's name.
        let page = SessionsPresenter.row(
            SessionsFixtures.codexNotReported, board: Self.ccApp, boardView: nil, sessions: [:], context: Self.context)
        #expect(page.chip?.text == unreported.detail)
        #expect(page.lines == ["On main · Codex", SessionsPresenter.notReported])
    }

    @Test func thePanelsCodexStateFindsTheCodexTheSessionsPageListsBesideTheLeads() throws {
        let nb = Self.nb
        // 'main', with Codex's sessions on this Mac: the codex the person started there comes with
        // the Leads on main, in the order the core listed them, and Codex's others answer no 'main'.
        let screen = try screen(named: "sessions-codex")
        #expect(screen.rows.map(\.code) == ["CC-1443", "No task", "No task", "No task", "No task", "No task", "P-4"])
        let sessions = Array(screen.rows.dropFirst().prefix(5))
        #expect(sessions.map(\.key.id) == [
            "agent:bg7", SessionsFixtures.ccAppLead.id, "codex:50877", "f7a9b1c3-4d6e-4f8a-0b2c-5d7e9f1a3b5c", "build-box 60110",
        ])
        #expect(sessions.map(\.title) == ["cc-app", "Lead for P-1", "cc-app", "Triage the plan", "cc-app"])
        #expect(sessions.map(\.detail) == [
            "Ended 7\(nb)min ago", "Working for 12\(nb)min", "Not reported", "Turn ended 3\(nb)h ago", "Running for 41\(nb)min",
        ])
        #expect(sessions.map(\.runs) == [
            "Claude Code on this Mac", "Claude Code on this Mac", "Codex on this Mac", "Claude Code on this Mac", "Claude Code on build-box",
        ])
        #expect(sessions.map(\.board) == [app, app, app, cc, app])
        #expect(
            sessions[2].voiceOver == "Session, cc-app, No task, Not reported, Codex on this Mac, on pow/cc-app. Opens Agent sessions")
        #expect(screen.summary == "7 matches")
        // Without Codex's sessions, the Leads' state as it was: the panel's rows but the codex's.
        let leads = try self.screen(named: "sessions-leads")
        #expect(leads.rows == screen.rows.filter { $0.key.id != "codex:50877" })
    }

    // MARK: - Nothing added

    @Test func nothingIsAddedWhenNoSessionsAreKnown() throws {
        // No session known: every state of the panel is the core's alone.
        for fixture in FindFixtures.all {
            let none = FindPresenter.screen(
                fixture.state, core: fixture.core, context: Self.context, sessions: FindSessions(), searchesBoards: fixture.searchesBoards)
            let without = FindPresenter.screen(fixture.state, core: fixture.core, context: Self.context, searchesBoards: fixture.searchesBoards)
            #expect(none == without, "\(fixture.name)")
            if fixture.sessions.isEmpty { #expect(FindFixtures.screen(fixture) == without, "\(fixture.name)") }
        }
        #expect(FindSessions().isEmpty)
        #expect(FindSessions(StudioState(core: Self.running)).isEmpty)

        // Sessions known, none of which answers: the core's rows, as they were.
        let sessions = FindFixtures.sessions()
        let matches = try #require(FindFixtures.state(named: "matches"))
        #expect(
            FindPresenter.screen(matches.state, core: matches.core, context: Self.context, sessions: sessions)
                == FindPresenter.screen(matches.state, core: matches.core, context: Self.context))
        // An empty query lists what waits, and no session.
        let waiting = try #require(FindFixtures.state(named: "waiting"))
        #expect(
            FindPresenter.screen(waiting.state, core: waiting.core, context: Self.context, sessions: sessions)
                == FindPresenter.screen(waiting.state, core: waiting.core, context: Self.context))
        #expect(screen("   ", answer(paired: [app, cc]), sessions).rows.isEmpty)
        // A session in no board's folder, or on a board this Mac is not paired with, is no row.
        #expect(screen("scratch", answer(paired: [app, cc]), sessions).rows.isEmpty)
        #expect(screen("site", answer(paired: [app, cc]), sessions).rows.isEmpty)
        #expect(screen("notes", answer(paired: [app, cc]), sessions).rows.isEmpty)
        // pow/commitcycle's sessions are no rows while only pow/cc-app is paired.
        #expect(screen("cc-14", answer(paired: [app]), sessions).rows.map(\.key.id) == ["0f6c7a52-2b2b-4c52-9a52-6d1e8b3f0c52"])
        // While the core does not run, the sessions page reads none, and neither does find.
        #expect(screen("cc-14", answer(paired: [app, cc]), sessions, core: .stopped).rows.isEmpty)
        // Before the core's first answer, nothing: the sessions answer the query it answered.
        let before = FindPresenter.screen(FindState(query: "cc-14"), core: Self.running, context: Self.context, sessions: sessions)
        #expect(before.rows.isEmpty && before.summary == nil)
    }

    @Test func theStudiosStateGivesWhatTheSessionsPageShows() throws {
        let state = SessionsFixtures.machines(
            SessionsFixtures.page(SessionsFixtures.twoBoards, showing: Self.ccApp),
            [SessionsFixtures.buildBoxRead, SessionsFixtures.miniUnreachable])
        let sessions = FindSessions(state)
        #expect(sessions.mac == SessionsFixtures.twoBoards.sessions.rows)
        // A host whose last read did not answer gives none: its part on the sessions page says why.
        #expect(sessions.hosts.map(\.host) == ["build-box"])
        #expect(sessions.hosts.first?.sessions == SessionsFixtures.buildBoxRead.sessions?.rows)
        // The titles of the tasks the boards' views hold, and of no other.
        #expect(sessions.titles[Self.ccApp]?["CC-14"] == "The Studio window: a room for each paired board, read-only, where every row opens its page in the console")
        #expect(sessions.titles[Self.ccApp]?["CC-5"] == "Pair this Mac with a board: a code the person types in the console")
        #expect(sessions.titles[Self.commitcycle]?["CC-1431"] == "Show a zone's risk in the task drawer")
        #expect(sessions.titles[Self.ccApp]?["CC-64"] == nil)

        // The core stopped: none, as the sessions page reads none.
        var stopped = state
        stopped.coreChanged(.stopped)
        #expect(FindSessions(stopped).isEmpty)
        // Hosts named, but not read yet: none of theirs.
        let reading = SessionsFixtures.machines(
            SessionsFixtures.page(SessionsFixtures.none, showing: Self.ccApp), [], named: [SessionsFixtures.buildBox])
        #expect(FindSessions(reading).isEmpty)
        // A host removed from Machines: its last read is no longer the state's to give.
        var removed = state
        removed.machinesChanged(hosts: [], refusal: nil)
        #expect(FindSessions(removed).hosts.isEmpty)
    }

    // MARK: - The model

    /// What the panel opened, decided and closed, in order, and what it asked the core.
    final class Did: @unchecked Sendable {
        var things: [String] = []
        var asked: [String] = []
    }

    @Test func returnOnASessionOpensItsPlaceDecidesNothingAndTheCoreIsAskedOnlyItsFind() async throws {
        let did = Did()
        let actions = StudioActions(
            open: { place in did.things.append("open \(place)") }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in },
            decide: { _ in did.things.append("decide") })
        let answers = ["": FindFixtures.waiting, "cc-14": FindFixtures.sessionsByTask, "main": FindFixtures.sessionsOnMain]
        let model = FindModel(
            ask: { query, _ in
                await MainActor.run { did.asked.append(query) }
                return answers[query] ?? Find.Answer(matches: [], paired: ["pow/cc-app", "pow/commitcycle"])
            }, core: { Self.running }, context: { Self.context }, actions: actions, close: { did.things.append("close") },
            sessions: { FindFixtures.sessions() })
        model.opened()
        try await until { model.state.answeredQuery == "" }
        // What waits, and no session.
        #expect(model.screen.rows.allSatisfy { $0.kind != .session })
        model.type("cc-14")
        try await until { model.state.answeredQuery == "cc-14" }
        #expect(model.screen.rows.map(\.kind) == [.task, .session, .session, .session, .session])
        // Down onto the task's session, then Return: its place opens, and nothing is decided.
        model.move(.down)
        let session = try #require(model.screen.rows.dropFirst().first)
        #expect(model.screen.selected == session.key)
        model.openSelected()
        #expect(did.things == ["close", "open \(Place.session(Self.ccApp, "CC-14"))"])
        // A click on a host's session opens its task's page.
        model.opened()
        model.type("cc-14")
        try await until { model.state.answeredQuery == "cc-14" && model.screen.rows.count == 5 }
        let hosted = try #require(model.screen.rows.last)
        model.open(hosted.key)
        #expect(did.things.suffix(2) == ["close", "open \(Place.task(Self.commitcycle, "CC-1431"))"])
        // A Lead opens the board's sessions page.
        model.opened()
        model.type("main")
        try await until { model.state.answeredQuery == "main" }
        let lead = try #require(model.screen.rows.first { $0.title == "Lead for P-1" })
        model.open(lead.key)
        #expect(did.things.suffix(2) == ["close", "open \(Place.sessions(Self.ccApp))"])
        #expect(!did.things.contains("decide"))
        // The core was asked its find, once for each query, and nothing else.
        #expect(did.asked == ["", "cc-14", "", "cc-14", "", "main"])
    }

    @Test func theSessionChosenStaysChosenWhileTheNextAnswerStillFindsIt() async throws {
        let answers = [
            "cc-14": FindFixtures.sessionsByTask,
            "cc-143": Find.Answer(matches: [], paired: ["pow/cc-app", "pow/commitcycle"]),
        ]
        let model = FindModel(
            ask: { query, _ in answers[query] ?? Find.Answer(matches: [], paired: ["pow/cc-app", "pow/commitcycle"]) },
            core: { Self.running }, context: { Self.context }, actions: .none, close: {}, sessions: { FindFixtures.sessions() })
        model.opened()
        model.type("cc-14")
        try await until { model.state.answeredQuery == "cc-14" }
        // build-box's CC-1431, chosen with Down.
        for _ in 0..<4 { model.move(.down) }
        let hosted = FindRow.Key(board: cc, kind: .session, id: "build-box 60488")
        #expect(model.screen.selected == hosted)
        // 'cc-143': the core finds nothing, and the sessions of CC-1431 still answer, this Mac's
        // first: the choice stays on build-box's.
        model.type("cc-143")
        try await until { model.state.answeredQuery == "cc-143" }
        #expect(model.screen.rows.map(\.key.id) == ["c3d5e7f9-0a2b-4c6d-8e0f-1a3b5c7d9e1f", "build-box 60488"])
        #expect(model.screen.selected == hosted)
        // 'cc-1428': it no longer answers, and the first row is chosen.
        model.type("cc-1428")
        try await until { model.state.answeredQuery == "cc-1428" }
        #expect(model.state.selected == nil)
        #expect(model.screen.selected == model.screen.rows.first?.key)
    }

    @Test func theSessionsTheStudioGetsWhileThePanelIsOpenAreFoundAtOnce() async throws {
        let studio = StudioFixtures.model(SessionsFixtures.page(SessionsFixtures.none, showing: Self.ccApp))
        let model = FindModel(
            ask: { _, _ in Find.Answer(matches: [], paired: ["pow/cc-app", "pow/commitcycle"]) }, core: { studio.state.core },
            context: { studio.context }, actions: .none, close: {}, sessions: { FindSessions(studio.state) })
        studio.observe { [weak model] in model?.studioChanged() }
        model.opened()
        model.type("lead")
        try await until { model.state.answeredQuery == "lead" }
        #expect(model.screen.rows.isEmpty)
        #expect(model.screen.empty == "No matches on 2 boards")
        // The core reports this Mac's sessions: the Lead is found by its name.
        studio.receivedSessions(SessionsFixtures.twoBoards)
        #expect(model.screen.rows.map(\.title) == ["Lead for P-1"])
        #expect(model.screen.empty == nil)
    }
}
