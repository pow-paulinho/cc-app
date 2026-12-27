import CCBoardView
import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

/// The no-break space between a number and its unit in the Studio's times.
private let nb = "\u{00A0}"

/// The Terminal (CC-63): the world it adds; the sessions and events its screen holds, in the
/// sessions page's and the notifications' words; the grid ``TerminalLayout`` lays out of them,
/// what waits first, the table's rows and order across boards, its columns at each width, and
/// the events capped and counted; every key's intent; and the cc> line's commands. The states
/// are TerminalFixtures', at the catalog's pinned clock, locale and time zone.
@Suite @MainActor struct TerminalLayoutTests {
    let context = StudioContext(
        now: StudioFixtures.now, locale: StudioFixtures.locale, timeZone: StudioFixtures.timeZone,
        links: StudioLinks(base: StudioFixtures.base)!)
    let commitcycle = StudioFixtures.commitcycle
    let ccApp = StudioFixtures.ccApp
    let long = StudioFixtures.long

    /// How many characters of the world's type a line holds across: in a window at its smallest,
    /// 960 by 640, and at the catalog's wide size, 1440 by 960, where the panel is 698 and 1178
    /// points wide, inside the grid's margin and a line's inset, 24 points on each side, the type
    /// 13 points and 7.8 across. The catalog's tests check the same on the Mac
    /// (CCStudioTerminal.cells).
    static let narrow = 83
    static let wide = 144

    func state(_ name: String) throws -> StudioState {
        try #require(TerminalFixtures.state(named: name))
    }

    func screen(_ state: StudioState) -> WorldScreen {
        WorldPresenter.screen(state, context: context)
    }

    func layout(_ name: String, cells: Int = wide) throws -> TerminalLayout {
        TerminalLayout(screen(try state(name)), cells: cells)
    }

    /// The rows of a board's agent sessions page, opened over the world, as the Studio shows it.
    func pageRows(_ state: StudioState, _ board: BoardName) throws -> [PageRow] {
        var state = state
        state.open(.sessions(board))
        let page = try #require(StudioPresenter.screen(state, appearance: .system, context: context).page)
        return page.sections.flatMap { section in
            section.blocks.flatMap { block -> [PageRow] in
                if case .rows(let rows) = block { return rows }
                return []
            }
        }
    }

    // MARK: - The world

    @Test func theTerminalIsTheFourthWorldAndEveryFixtureShowsIt() throws {
        #expect(World.allCases == [.rooms, .office, .orbit, .terminal])
        #expect(World.terminal.rawValue == "terminal")
        #expect(World.terminal.name == "Terminal")
        #expect(World.terminal.voiceOver == "Terminal, every board's sessions in one table")
        #expect(
            TerminalFixtures.all.map(\.name) == [
                "one-board", "three-boards", "read-failed", "no-session", "many-sessions", "core-stopped", "questions",
            ])
        for (name, state) in TerminalFixtures.all {
            #expect(state.world == .terminal, "\(name)")
            let studio = StudioPresenter.screen(state, appearance: .system, context: context)
            #expect(studio.world?.world == .terminal && studio.room == nil && studio.page == nil, "\(name)")
            #expect(studio.worlds?.options.last?.world == .terminal, "\(name)")
            #expect(studio.worlds?.options.last?.isSelected == true, "\(name)")
        }
    }

    @Test func theWorldStoreKeepsTheTerminal() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorldStore(defaults: defaults)
        store.world = .terminal
        #expect(defaults.string(forKey: AppDefaults.world) == "terminal")
        #expect(WorldStore(defaults: defaults).world == .terminal)
    }

    // MARK: - The sessions it tables

    @Test func theTableListsEveryBoardsSessionsBoardByBoardInTheSidebarsOrder() throws {
        let state = try state("three-boards")
        let rows = screen(state).sessions.rows
        #expect(state.boards == [long, ccApp, commitcycle])
        // pow/cc-app's, then pow/commitcycle's, as the sidebar lists the boards: on each, those
        // with a task, then the Leads, each in the core's order. The long board has none.
        #expect(
            rows.map(\.key.id) == [
                SessionsFixtures.byProcess.id, SessionsFixtures.byTerminal.id, "agent:bg7", SessionsFixtures.ccAppLead.id,
                "c3d5e7f9-0a2b-4c6d-8e0f-1a3b5c7d9e1f", "e5f7a9b1-2c4d-4e6f-8a0b-3c5d7e9f1a2b", "f7a9b1c3-4d6e-4f8a-0b2c-5d7e9f1a3b5c",
            ])
        #expect(rows.map(\.board) == [ccApp, ccApp, ccApp, ccApp, commitcycle, commitcycle, commitcycle])
        #expect(
            rows.map(\.agent) == ["cc-15", "cc-14", "cc-app", "Lead for P-1", "commitcycle-CC-1431", "commitcycle-CC-1428", "Triage the plan"])
        #expect(rows.map(\.engine) == Array(repeating: "Claude Code", count: 7))
        #expect(rows.map(\.task) == ["CC-15", "CC-14", nil, nil, "CC-1431", "CC-1428", nil])
        #expect(rows.map(\.state.text) == ["Working", "Needs you", "Ended", "Working", "Working", "Idle", "Idle"])
        #expect(rows.map(\.lasted) == ["40\(nb)s", "2\(nb)min", "7\(nb)min", "12\(nb)min", "6\(nb)min", "18\(nb)min", "3\(nb)h"])
        #expect(rows.map(\.waitingFor) == [nil, "your permission", nil, nil, nil, nil, nil])
        #expect(rows.map(\.waitingSince) == [nil, "2\(nb)min ago", nil, nil, nil, nil, nil])
        #expect(rows.map(\.waitsOnPerson) == [false, true, false, false, false, false, false])
        #expect(rows.map(\.isRunning) == [true, true, false, true, true, true, true])
        // The grant of the task's row In Progress on its board, as the task page words it: none
        // for a Lead.
        #expect(rows.map(\.grant) == ["Not read yet", "2h 40m left", nil, nil, "3h 12m left", "Expired", nil])
        #expect(rows.map(\.grantTone) == [nil, nil, nil, nil, nil, .warning, nil])
        // Each opens its board's agent sessions, the page that lists it, but CC-1428's, which CC
        // started: its own place, as its row on the sessions page does (CC-60).
        #expect(rows.map(\.place) == rows.map { $0.task == "CC-1428" ? Place.session($0.board, "CC-1428") : Place.sessions($0.board) })
        // The session in no board's folder is not listed, and is counted.
        #expect(screen(state).sessions.more == "1 more session on this Mac is not listed here")
        #expect(screen(state).sessions.line == nil)
    }

    /// CC-65: Codex's sessions in the table beside Claude Code's, each with its engine, in the
    /// sessions page's words; one nothing reports says so, and no time.
    @Test func codexsSessionsAreTabledWithTheirEngineAndOneNothingReportsSaysSo() throws {
        let state = TerminalFixtures.terminal([TerminalFixtures.ccAppView()], sessions: SessionsFixtures.withCodex, showing: ccApp)
        let rows = screen(state).sessions.rows
        #expect(
            rows.map(\.key.id) == [
                "codex:52390", SessionsFixtures.byProcess.id, SessionsFixtures.byTerminal.id, "codex:52114", "agent:bg7",
                SessionsFixtures.ccAppLead.id, "codex:50877",
            ])
        #expect(rows.map(\.engine) == ["Codex", "Claude Code", "Claude Code", "Codex", "Claude Code", "Claude Code", "Codex"])
        #expect(rows.map(\.state.text) == ["Needs you", "Working", "Needs you", "Idle", "Ended", "Working", "Not reported"])
        #expect(rows.map(\.lasted) == ["30\(nb)s", "40\(nb)s", "2\(nb)min", "3\(nb)min", "7\(nb)min", "12\(nb)min", nil])
        #expect(rows[0].waitingFor == "you to sign in" && rows[0].waitsOnPerson)
        #expect(rows[6].task == nil && rows[6].isRunning && !rows[6].waitsOnPerson)
        // Those CC started open their own place; the one the person started, the sessions page.
        #expect(rows[0].place == .session(ccApp, "CC-66") && rows[3].place == .session(ccApp, "CC-65"))
        #expect(rows[6].place == .sessions(ccApp))
        // Each reads as its row on the sessions page.
        let page = try pageRows(state, ccApp)
        for row in rows {
            let pageRow = try #require(page.first { $0.id == row.key.id }, "\(row.key.id)")
            #expect(row.voiceOver == pageRow.voiceOver && row.state == pageRow.chip, "\(row.key.id)")
        }
        #expect(rows[6].voiceOver.contains("On main, Codex. \(SessionsPresenter.notReported)."))
        // The table's columns name the engine, and its cells say Codex.
        let grid = TerminalLayout(screen(state), cells: Self.wide)
        #expect(grid.columns.map(\.column).contains(.engine) && grid.sessions.lines.count == 7)
        #expect(grid.sessions.lines[6].help.contains("Codex") && grid.sessions.lines[6].help.contains("Not reported"))
        #expect(TerminalLayout.text(of: rows[6], in: .state) == "Not reported" && TerminalLayout.text(of: rows[6], in: .engine) == "Codex")
        #expect(TerminalLayout.text(of: rows[0], in: .state) == "Needs you 30\(nb)s")
    }

    @Test func eachSessionsWordsAreItsRowsOnItsBoardsSessionsPage() throws {
        var compared = 0
        for name in ["one-board", "three-boards", "read-failed", "many-sessions"] {
            let state = try state(name)
            let several = state.boards.count > 1
            for row in screen(state).sessions.rows {
                let page = try #require(try pageRows(state, row.board).first { $0.id == row.key.id }, "\(name), \(row.key.id)")
                #expect(row.agent == page.title, "\(name), \(row.key.id)")
                #expect(row.state == page.chip, "\(name), \(row.key.id)")
                #expect(row.voiceOver == (several ? "\(page.voiceOver), on \(row.board)" : page.voiceOver), "\(name), \(row.key.id)")
                compared += 1
            }
        }
        #expect(compared == 3 + 7 + 7 + 24)
    }

    @Test func aSessionWaitsForWhatItsPageSaysItWaitsFor() {
        #expect(WorldPresenter.waitingFor(.permission) == "your permission")
        #expect(WorldPresenter.waitingFor(.question) == "your answer")
        #expect(WorldPresenter.waitingFor(.plan) == "you to approve its plan")
        #expect(WorldPresenter.waitingFor(.form) == "you to fill in a form")
        #expect(WorldPresenter.waitingFor(nil) == "you")
        for wait in [SessionsView.Wait.permission, .question, .plan, .form] {
            #expect("for \(WorldPresenter.waitingFor(wait))" == SessionsPresenter.waitWords(wait))
        }
    }

    @Test func aGrantReadsAsTheTaskPagesGrantFact() {
        let now = StudioFixtures.now
        let iso = StudioFixtures.iso
        let words: [(BoardView.Grant, String, StudioTone?)] = [
            (.unread, "Not read yet", nil), (.noGrant, "No grant", nil),
            (.granted(expires: iso(3 * 3600 + 12 * 60), zones: BoardView.Rows(rows: [])), "3h 12m left", nil),
            (.granted(expires: iso(-60), zones: BoardView.Rows(rows: [])), "Expired", .warning),
            (.granted(expires: nil, zones: BoardView.Rows(rows: [])), "No expiry", nil),
        ]
        for (grant, text, tone) in words {
            let found = WorldPresenter.grantWords(grant, now: now)
            #expect(found.text == text)
            #expect(found.tone == tone, "\(text)")
        }
    }

    @Test func whileTheSessionsAreNotReadTheTableSaysWhyAsTheirPageDoes() throws {
        let stopped = screen(try state("core-stopped")).sessions
        #expect(stopped.rows.isEmpty && stopped.more == nil)
        #expect(
            stopped.line
                == WorldSessionsLine(text: "CC's core is not running, so this Mac's sessions are not read until it runs.", tone: .warning))
        let reading = screen(TerminalFixtures.terminal([TerminalFixtures.ccAppView()], sessions: nil, showing: ccApp)).sessions
        #expect(reading.line == WorldSessionsLine(text: "Reading this Mac's sessions…", isReading: true))
        let none = screen(try state("no-session")).sessions
        #expect(none.rows.isEmpty && none.more == nil)
        #expect(none.line == WorldSessionsLine(text: "No session on this Mac is in a checkout of a paired board now."))
        let one = screen(TerminalFixtures.terminal([TerminalFixtures.ccAppView()], sessions: SessionsFixtures.none, showing: ccApp))
        #expect(one.sessions.line == WorldSessionsLine(text: "No session on this Mac is in a checkout of pow/cc-app now."))
        // The grid: the line in the rows' place, in its tone, busy while the sessions are read,
        // and no count of sessions in the top bar.
        let grid = try layout("core-stopped")
        #expect(grid.sessions.lines.isEmpty && grid.sessions.count == nil)
        #expect(
            grid.sessions.empty
                == TerminalLayout.Note(text: "CC's core is not running, so this Mac's sessions are not read until it runs.", ink: .warning))
        #expect(grid.running == nil)
        let busy = TerminalLayout(
            screen(TerminalFixtures.terminal([TerminalFixtures.ccAppView()], sessions: nil, showing: ccApp)), cells: Self.wide)
        #expect(busy.sessions.empty == TerminalLayout.Note(text: "Reading this Mac's sessions…", isBusy: true))
        #expect(busy.running == nil)
        let empty = try layout("no-session")
        #expect(empty.sessions.empty == TerminalLayout.Note(text: "No session on this Mac is in a checkout of a paired board now."))
        #expect(empty.running == "No sessions running")
    }

    @Test func theSessionsTheTableLeavesOutAreCounted() throws {
        // On pow/commitcycle alone, pow/cc-app's three that have not ended are on a board this
        // Mac is not paired with, and one is in no board's folder.
        #expect(screen(try state("one-board")).sessions.more == "4 more sessions on this Mac are not listed here")
        // Twenty-four listed, and two the core left out.
        let many = screen(try state("many-sessions")).sessions
        #expect(many.rows.count == 24)
        #expect(many.more == "2 more sessions on this Mac are not listed here")
        #expect(try layout("many-sessions").sessions.more == TerminalLayout.Note(text: "2 more sessions on this Mac are not listed here"))
    }

    // MARK: - The events it lists

    @Test func theEventsAreEveryBoardsNewestFirstInTheirNotificationsWords() throws {
        let events = screen(try state("three-boards")).events
        #expect(
            events.rows.map(\.task) == ["CC-1402", "CC-1440", "CC-12", "CC-1398", "CC-14", "CC-1377", "CC-1428", "CC-11", "CC-1366", "CC-1359"])
        #expect(
            events.rows.map(\.board) == [
                commitcycle, commitcycle, ccApp, commitcycle, ccApp, commitcycle, commitcycle, ccApp, commitcycle, commitcycle,
            ])
        #expect(events.leftOut == 4)
        #expect(events.empty == nil)
        #expect(
            events.rows.map(\.ago).prefix(4) == ["12\(nb)min ago", "25\(nb)min ago", "40\(nb)min ago", "1\(nb)h ago"])
        let closed = events.rows[0]
        #expect(closed.title == "CC-1402 was closed")
        #expect(closed.detail == "Count the zones on the board page")
        #expect(closed.voiceOver == "CC-1402 was closed, pow/commitcycle, Count the zones on the board page, 12\(nb)min ago")
        #expect(closed.place == .task(commitcycle, "CC-1402"))
        // A decision names its board in its notification's title: the grid has a column for it.
        let approved = events.rows[1]
        let notification = NotificationPresenter.event(commitcycle, TerminalFixtures.commitcycleEvents[1])
        #expect(notification.title == "Access approved on pow/commitcycle")
        #expect(approved.title == "Access approved")
        #expect(approved.detail == notification.body)
        #expect(approved.detail == "CC-1440: write on Shared contracts")
        #expect(approved.voiceOver == "Access approved on pow/commitcycle, CC-1440: write on Shared contracts, 25\(nb)min ago")
        #expect(approved.place == notification.place)
        #expect(approved.key == WorldEvent.Key(board: commitcycle, id: NotificationPresenter.eventKey(TerminalFixtures.commitcycleEvents[1])))
        // A task whose title the view holds none of.
        #expect(events.rows[8].title == "CC-1366 was canceled" && events.rows[8].detail == "")
    }

    @Test func aBoardWhoseKeyStoppedWorkingShowsNoneOfItsEvents() throws {
        var gone = TerminalFixtures.ccAppView()
        gone.status = .notPaired
        let state = TerminalFixtures.terminal(
            [TerminalFixtures.commitcycleView(), gone], sessions: SessionsFixtures.twoBoards, showing: commitcycle)
        let events = screen(state).events
        #expect(events.rows.count == 7 && events.rows.allSatisfy { $0.board == commitcycle })
        #expect(events.leftOut == 4)
    }

    @Test func withNoEventsHeldTheEventsSayWhy() {
        let unread = screen(TerminalFixtures.terminal([StudioFixtures.ccAppView()], sessions: SessionsFixtures.none, showing: ccApp))
        #expect(unread.events == WorldEvents(empty: "No events read yet"))
        var quiet = StudioFixtures.ccAppView()
        quiet.events = BoardView.Rows(rows: [])
        let none = screen(TerminalFixtures.terminal([quiet], sessions: SessionsFixtures.none, showing: ccApp))
        #expect(none.events == WorldEvents(empty: "Nothing has happened on a board since CC began to follow it"))
        let grid = TerminalLayout(none, cells: Self.wide)
        #expect(grid.events.lines.isEmpty && grid.events.count == nil && grid.events.more == nil)
        #expect(grid.events.empty == TerminalLayout.Note(text: "Nothing has happened on a board since CC began to follow it"))
    }

    // MARK: - The grid: what waits first

    @Test func whatWaitsComesFirstTheRequestsThenTheTasksInReviewAndALeadsSessionIsNoneOfIt() throws {
        let world = screen(try state("three-boards"))
        let grid = TerminalLayout(world, cells: Self.wide)
        let waiting = grid.waiting
        #expect(waiting.title == "Waiting on you")
        #expect(
            waiting.lines.map(\.stop) == [
                .waiting(WorldItem.Key(board: long, kind: .request, id: "REQ-1204")),
                .waiting(WorldItem.Key(board: commitcycle, kind: .request, id: "REQ-88")),
                .waiting(WorldItem.Key(board: commitcycle, kind: .request, id: "REQ-91")),
                .waiting(WorldItem.Key(board: long, kind: .review, id: "CC-14077")),
                .waiting(WorldItem.Key(board: ccApp, kind: .review, id: "CC-5")),
                .waiting(WorldItem.Key(board: commitcycle, kind: .review, id: "CC-1419")),
                .waiting(WorldItem.Key(board: commitcycle, kind: .review, id: "CC-1425")),
            ])
        // Three requests and four tasks In Review, as the top bar, the sidebar and the Island count
        // them.
        #expect(waiting.count == "7" && grid.summary == "7 waiting")
        #expect(waiting.voiceOver == "Waiting on you, 7")
        #expect(waiting.more == nil && waiting.empty == nil)
        #expect(waiting.lines.map { $0.cells.first?.text } == ["Request", "Request", "Request", "Review", "Review", "Review", "Review"])
        let warning = TerminalLayout.Ink.chip(.warning)
        let info = TerminalLayout.Ink.chip(.info)
        #expect(waiting.lines.map { $0.cells.first?.ink } == [warning, warning, warning, info, info, info, info])
        // A request's line is its world item's: its words, VoiceOver's and its place.
        let request = waiting.lines[1]
        let item = world.waiting.requests[1]
        #expect(request.cells.map(\.text) == ["Request", "pow/commitcycle", "CC-1431", "REQ-88 · write to schema", "30\(nb)min ago"])
        #expect(request.voiceOver == item.voiceOver && request.place == item.place && request.task == "CC-1431")
        // The one session that waits is a Lead's, which is no question (CC-67): the table lists it,
        // with its state and what it waits for, as its sessions page does, and nothing above the
        // table does; the running line counts no session as needing the person.
        let lead = WorldSession.Key(board: ccApp, id: SessionsFixtures.byTerminal.id)
        #expect(!waiting.lines.contains { $0.stop == .waitingSession(lead) })
        let row = try #require(grid.sessions.lines.first { $0.stop == .session(lead) })
        #expect(row.cells.map(\.text).contains("Needs you 2\(nb)min") && row.cells.last?.text == "your permission")
        #expect(grid.running == "6 sessions running")
        let review = waiting.lines[5]
        #expect(
            review.cells.map(\.text) == ["Review", "pow/commitcycle", "CC-1419", "Keep the board's filters in the address", "Updated 2\(nb)h ago"])
        #expect(review.place == .task(commitcycle, "CC-1419"))
    }

    @Test func whatWaitsIsCappedAndWhatItLeavesOutCounted() throws {
        let grid = try layout("many-sessions")
        // Three requests, nine questions and four tasks In Review: the first eight listed.
        #expect(grid.waiting.lines.count == TerminalLayout.waitingShown)
        #expect(grid.waiting.count == "16")
        #expect(grid.waiting.more == TerminalLayout.Note(text: "8 more not listed here"))
        #expect(
            grid.waiting.lines.map { TerminalLayout.kind(of: $0.stop) } == ["Request", "Request", "Request"] + Array(repeating: "Session", count: 5))
        // What the boards' views left out counts too: pow/commitcycle at the reader's caps, 27
        // requests and 64 tasks In Review, of which its view holds fewer.
        let bigView = try #require(StudioFixtures.state(named: "1500-tasks")?.views[commitcycle]?.view)
        let big = screen(TerminalFixtures.terminal([bigView], sessions: SessionsFixtures.none, showing: commitcycle))
        #expect(big.waiting.total == 27 + 64)
        let bigGrid = TerminalLayout(big, cells: Self.wide)
        #expect(bigGrid.waiting.lines.count == TerminalLayout.waitingShown)
        #expect(bigGrid.waiting.count == "91")
        #expect(bigGrid.waiting.more == TerminalLayout.Note(text: "83 more not listed here"))
        // Nothing waits: the world's words for it.
        var quietView = StudioFixtures.ccAppView()
        quietView.inReview = BoardView.Rows(rows: [])
        quietView.counts = BoardView.Counts(triage: 0, todo: 4, inProgress: 2, inReview: 0, done: 13, canceled: 0)
        let quiet = TerminalLayout(
            screen(TerminalFixtures.terminal([quietView], sessions: SessionsFixtures.none, showing: ccApp)), cells: Self.wide)
        #expect(quiet.waiting.lines.isEmpty && quiet.waiting.count == nil && quiet.waiting.more == nil)
        #expect(quiet.waiting.empty == TerminalLayout.Note(text: "Nothing waiting"))
    }

    /// CC-67: the top bar counts the questions of the sessions the person started as the Island
    /// does, and Waiting on you lists what it counts: the requests, each question in the room's
    /// words for it, VoiceOver's and its place, the session's, then the tasks In Review. A Lead's
    /// session that waits is none: the table lists it, as its sessions page does, and nothing
    /// above the table does.
    @Test func aQuestionWaitsInTheRoomsWordsAndALeadsSessionInTheTableAlone() throws {
        let state = try state("questions")
        let world = screen(state)
        let grid = TerminalLayout(world, cells: Self.wide)
        #expect(grid.summary == "8 waiting")
        #expect(grid.summary == IslandPresenter.screen(state, context: context).collapsed.count)
        #expect(grid.parts == "3 requests · 3 in review · 2 questions")
        #expect(grid.summaryVoiceOver == "8 waiting, 3 requests, 3 in review, 2 questions")
        let key = { (session: SessionsView.Session) in WorldSession.Key(board: self.ccApp, id: session.id) }
        #expect(
            grid.waiting.lines.map(\.stop) == [
                .waiting(WorldItem.Key(board: ccApp, kind: .request, id: "REQ-12")),
                .waiting(WorldItem.Key(board: commitcycle, kind: .request, id: "REQ-88")),
                .waiting(WorldItem.Key(board: commitcycle, kind: .request, id: "REQ-91")),
                .waitingSession(key(QuestionFixtures.permission)), .waitingSession(key(QuestionFixtures.question)),
                .waiting(WorldItem.Key(board: ccApp, kind: .review, id: "CC-5")),
                .waiting(WorldItem.Key(board: commitcycle, kind: .review, id: "CC-1419")),
                .waiting(WorldItem.Key(board: commitcycle, kind: .review, id: "CC-1425")),
            ])
        // The eight the top bar counts, each listed.
        #expect(grid.waiting.count == "8" && grid.waiting.more == nil)
        // The questions: the room's words, VoiceOver's with the board, and the session's place.
        let questions = world.waiting.questions
        let permission = grid.waiting.lines[3]
        #expect(permission.cells.map(\.text) == ["Session", "pow/cc-app", "CC-65", "Codex sessions asks for a permission", "40\(nb)s ago"])
        #expect(permission.voiceOver == "Codex sessions asks for a permission, 40\(nb)s ago, on pow/cc-app. Answer in its terminal")
        #expect(permission.voiceOver == questions[0].voiceOver && permission.place == .session(ccApp, "CC-65"))
        #expect(permission.task == "CC-65" && permission.board == ccApp)
        let question = grid.waiting.lines[4]
        #expect(question.cells.map(\.text) == ["Session", "pow/cc-app", "CC-61", "CC-61's session asks a question", "3\(nb)min ago"])
        #expect(question.voiceOver == questions[1].voiceOver && question.place == .session(ccApp, "CC-61"))
        #expect(question.task == "CC-61")
        let warning = TerminalLayout.Ink.chip(.warning)
        let info = TerminalLayout.Ink.chip(.info)
        #expect(grid.waiting.lines.map { $0.cells.first?.ink } == [warning, warning, warning, warning, warning, info, info, info])
        // The Lead's session: in the table alone, its row's words on its sessions page, its state
        // and what it waits for, and the page that lists it.
        let lead = key(QuestionFixtures.leads)
        #expect(!grid.waiting.lines.contains { $0.stop == .waitingSession(lead) })
        let row = try #require(world.sessions.rows.first { $0.key == lead })
        let line = try #require(grid.sessions.lines.first { $0.stop == .session(lead) })
        #expect(line.voiceOver == row.voiceOver && line.place == .sessions(ccApp))
        #expect(line.cells.map(\.text).contains("Needs you 2\(nb)min") && line.cells.last?.text == "your permission")
        // Two of the four sessions running need the person: the questions.
        #expect(grid.running == "4 sessions running · 2 need you")
        // The table lists the sessions as before: the question's row opens its board's sessions.
        #expect(grid.sessions.lines.map(\.place) == world.sessions.rows.map(\.place))
        // Back from a question's session gives focus back to its line; from the board's sessions,
        // to the first line that opens them, the Lead's session's row.
        #expect(grid.stop(returningTo: .session(ccApp, "CC-61")) == .waitingSession(key(QuestionFixtures.question)))
        #expect(grid.stop(returningTo: .sessions(ccApp)) == .session(lead))
    }

    @Test func manySessionsWaitingAreQuestionsTheTopBarCountsAsTheIslandDoes() throws {
        let state = try state("many-sessions")
        let grid = TerminalLayout(screen(state), cells: Self.wide)
        // Three requests, four tasks In Review, and nine sessions the person started that wait.
        #expect(grid.summary == "16 waiting")
        #expect(grid.summary == IslandPresenter.screen(state, context: context).collapsed.count)
        #expect(grid.parts == "3 requests · 4 in review · 9 questions")
        // The list counts each once: sixteen, as before; the running line counts the nine.
        #expect(grid.waiting.count == "16")
        #expect(grid.running == "21 sessions running · 9 need you")
        // The first, on the long board, which the sidebar lists first: the room's words for it.
        let first = try #require(grid.waiting.lines.first { TerminalLayout.kind(of: $0.stop) == "Session" })
        #expect(first.voiceOver.hasPrefix("CC-14102's session asks for a permission, "))
        #expect(first.voiceOver.hasSuffix(", on \(long). Answer in its terminal"))
        #expect(first.place == .session(long, "CC-14102") && first.task == "CC-14102")
    }

    // MARK: - The grid: the table

    @Test func theTablesRowsAreTheSessionsInOrderAndOpenTheirPlaces() throws {
        let world = screen(try state("three-boards"))
        let grid = TerminalLayout(world, cells: Self.wide)
        #expect(grid.sessions.title == "Sessions")
        #expect(grid.sessions.count == "7")
        #expect(grid.sessions.lines.map(\.stop) == world.sessions.rows.map { .session($0.key) })
        #expect(grid.sessions.lines.map(\.place) == world.sessions.rows.map(\.place))
        #expect(grid.sessions.lines.map(\.voiceOver) == world.sessions.rows.map(\.voiceOver))
        #expect(grid.sessions.lines.map(\.task) == world.sessions.rows.map(\.task))
        #expect(grid.sessions.more == TerminalLayout.Note(text: "1 more session on this Mac is not listed here"))
        // The session waiting, a Lead's, is no question (CC-67): the running line counts no
        // session as needing the person.
        #expect(grid.running == "6 sessions running")
        // The top bar sums up what waits as the sidebar, the menu and the Island count it: the
        // requests, the tasks In Review and the questions (CC-67), none here.
        #expect(grid.summary == "7 waiting")
        #expect(grid.parts == "3 requests · 4 in review")
        #expect(grid.summaryVoiceOver == world.waiting.voiceOver)
    }

    @Test func wideTheTableHasEveryColumnInTheGoalsOrderEachWhole() throws {
        let grid = try layout("three-boards", cells: Self.wide)
        #expect(grid.columns.map(\.column) == [.board, .agent, .engine, .task, .state, .grant, .waiting])
        #expect(grid.columns.map(\.width) == [15, 19, 11, 7, 15, 12, 15])
        #expect(grid.header.map(\.text) == ["Board", "Agent", "Engine", "Task", "State", "Grant left", "Waiting for"])
        #expect(grid.header.allSatisfy { $0.ink == .secondary })
        let key = WorldSession.Key(board: ccApp, id: SessionsFixtures.byTerminal.id)
        let waiting = try #require(grid.sessions.lines.first { $0.stop == .session(key) })
        #expect(
            waiting.cells.map(\.text) == ["pow/cc-app", "cc-14", "Claude Code", "CC-14", "Needs you 2\(nb)min", "2h 40m left", "your permission"])
        #expect(waiting.cells.map(\.ink) == [.secondary, .primary, .secondary, .primary, .chip(.warning), .secondary, .warning])
        #expect(waiting.cells.map(\.width) == grid.columns.map(\.width))
        // A Lead names no task; an expired grant is in the warning tone; an idle session's state
        // is in the secondary colour, a working one's on the brand's chip.
        let lead = grid.sessions.lines[3]
        #expect(lead.cells[3] == TerminalLayout.Cell(text: "No task", width: 7, ink: .secondary))
        #expect(lead.cells[4].ink == .chip(.primary))
        let expired = grid.sessions.lines[5]
        #expect(expired.cells[5] == TerminalLayout.Cell(text: "Expired", width: 12, ink: .warning))
        #expect(expired.cells[4] == TerminalLayout.Cell(text: "Idle 18\(nb)min", width: 15, ink: .secondary))
    }

    @Test func narrowTheTableLeavesOutTheColumnsLeastNeededAndCutsLongNamesInTheMiddle() throws {
        // At the window's smallest, three boards: the engine is left out, and what is left goes
        // to the agents' names before the boards', each cut in the middle to keep its end.
        let three = try layout("three-boards", cells: Self.narrow)
        #expect(three.columns.map(\.column) == [.board, .agent, .task, .state, .grant, .waiting])
        #expect(three.columns.map(\.width) == [10, 14, 7, 15, 12, 15])
        #expect(three.columns.map(\.width).reduce(0, +) + TerminalLayout.gap * 5 == Self.narrow)
        let first = three.sessions.lines[4]
        #expect(first.cells.map(\.text) == ["pow/c…ycle", "commitc…C-1431", "CC-1431", "Working 6\(nb)min", "3h 12m left", ""])
        // The pointer shows its words whole.
        #expect(first.help == "pow/commitcycle · commitcycle-CC-1431 · Claude Code · CC-1431 · Working 6\(nb)min · 3h 12m left")
        // One board: every row names it, so its column goes first, and the rest are whole.
        let one = try layout("one-board", cells: Self.narrow)
        #expect(one.columns.map(\.column) == [.agent, .engine, .task, .state, .grant, .waiting])
        #expect(one.sessions.lines.map { $0.cells[0].text } == ["commitcycle-CC-1431", "commitcycle-CC-1428", "Triage the plan"])
        #expect(try layout("one-board", cells: Self.wide).columns.map(\.column) == TerminalLayout.Column.allCases)
        // Narrower still, the grant, the waiting and then the board go, the most needed last.
        let sixty = try layout("three-boards", cells: 60)
        #expect(sixty.columns.map(\.column) == [.board, .agent, .task, .state])
        let least = try layout("three-boards", cells: 10)
        #expect(least.cells == TerminalLayout.leastCells)
        #expect(least.columns.map(\.column) == [.agent, .task, .state])
        // Every line's cells lie in the columns, and none runs past the grid, at any width.
        for name in TerminalFixtures.all.map(\.name) {
            for cells in [TerminalLayout.leastCells, 60, Self.narrow, 120, Self.wide] {
                let grid = try layout(name, cells: cells)
                for line in grid.lines {
                    let used = line.cells.map(\.width).reduce(0, +) + TerminalLayout.gap * max(line.cells.count - 1, 0)
                    #expect(used <= cells, "\(name) at \(cells): \(line.stop) takes \(used)")
                    for cell in line.cells {
                        #expect(cell.text.count <= cell.width, "\(name) at \(cells): '\(cell.text)' runs past \(cell.width)")
                    }
                }
            }
        }
    }

    @Test func wordsThatRunOverAreCutWithAnEllipsis() {
        #expect(TerminalLayout.cut("pow/commitcycle", to: 20) == "pow/commitcycle")
        #expect(TerminalLayout.cut("pow/commitcycle", to: 15) == "pow/commitcycle")
        #expect(TerminalLayout.cut("pow/commitcycle", to: 10) == "pow/commi…")
        #expect(TerminalLayout.cut("pow/commitcycle", to: 10, keepingEnd: true) == "pow/c…ycle")
        #expect(TerminalLayout.cut("commitcycle-CC-1431", to: 13, keepingEnd: true) == "commit…C-1431")
        #expect(TerminalLayout.cut("abc", to: 1) == "…")
        #expect(TerminalLayout.cut("abc", to: 0) == "")
    }

    // MARK: - The grid: the events

    @Test func theEventsAreCappedAndWhatTheyLeaveOutCounted() throws {
        let world = screen(try state("three-boards"))
        let events = TerminalLayout(world, cells: Self.wide).events
        #expect(events.title == "Latest events")
        // Ten held and four the boards' views no longer hold: the five newest listed.
        #expect(events.lines.count == TerminalLayout.eventsShown)
        #expect(events.lines.map(\.stop) == world.events.rows.prefix(5).map { .event($0.key) })
        #expect(events.count == "14")
        #expect(events.more == TerminalLayout.Note(text: "9 more not listed here"))
        let closed = ["12\(nb)min ago", "pow/commitcycle", "CC-1402 was closed", "Count the zones on the board page"]
        #expect(events.lines[0].cells.map(\.text) == closed)
        #expect(events.lines[1].cells.map(\.text) == ["25\(nb)min ago", "pow/commitcycle", "Access approved", "CC-1440: write on Shared contracts"])
        #expect(events.lines.map(\.place) == world.events.rows.prefix(5).map(\.place))
        #expect(events.lines.map(\.voiceOver) == world.events.rows.prefix(5).map(\.voiceOver))
        #expect(events.lines.map(\.task) == ["CC-1402", "CC-1440", "CC-12", "CC-1398", "CC-14"])
        // With one board, its column goes first; at the window's smallest, what is left goes to
        // the detail, which is cut where it runs over.
        let one = try layout("one-board", cells: Self.wide).events
        #expect(one.lines[0].cells.map(\.text) == closed)
        #expect(one.count == "11" && one.more == TerminalLayout.Note(text: "6 more not listed here"))
        let small = try layout("one-board", cells: Self.narrow).events
        #expect(small.lines[0].cells.map(\.text) == ["12\(nb)min ago", "pow/commitcycle", "CC-1402 was closed", "Count the zones on the board p…"])
        #expect(small.lines[0].help == "12\(nb)min ago · pow/commitcycle · CC-1402 was closed · Count the zones on the board page")
    }

    // MARK: - The keys

    @Test func theFooterListsAKeyForEachAction() throws {
        let grid = try layout("one-board")
        #expect(grid.keys == TerminalLayout.Key.allCases)
        #expect(grid.keys.map(\.label) == ["↑↓", "⏎", "t", "b", "r", "s", "c"])
        #expect(grid.keys.map(\.action) == ["move", "open", "task", "board", "requests", "sessions", "cc>"])
        #expect(grid.keys.map(\.letter) == [nil, nil, "t", "b", "r", "s", "c"])
        #expect(
            grid.keysVoiceOver
                == "Keys: Up and down arrows move from line to line, Return opens the line, t opens its task, b opens its board's Board page, "
                + "r opens its board's access requests, s opens its board's agent sessions, c goes to the command line")
    }

    @Test func aMacWhoseSwiftUIGivesNoLetterListsTheArrowsAndReturnAlone() {
        let keys = TerminalLayout.Key.allCases.filter { $0.letter == nil }
        #expect(keys == [.move, .open])
        #expect(TerminalLayout.voiceOver(of: keys) == "Keys: Up and down arrows move from line to line, Return opens the line")
    }

    @Test func voiceOverOffersEachLettersPageAsAnActionOfTheLine() throws {
        let grid = try layout("three-boards")
        let session = try #require(grid.sessions.lines.first { $0.task == "CC-14" })
        #expect(
            grid.actions(on: session.stop) == [
                TerminalLayout.Action(name: "Open its task", intent: .open(.task(ccApp, "CC-14"))),
                TerminalLayout.Action(name: "Open its board's Board page", intent: .open(.board(ccApp))),
                TerminalLayout.Action(name: "Open its board's access requests", intent: .open(.requests(ccApp))),
                TerminalLayout.Action(name: "Open its board's agent sessions", intent: .open(.sessions(ccApp))),
            ])
        // A Lead names no task: no action opens one.
        let lead = try #require(grid.sessions.lines.first { $0.task == nil })
        let boardsPages = ["Open its board's Board page", "Open its board's access requests", "Open its board's agent sessions"]
        #expect(grid.actions(on: lead.stop).map(\.name) == boardsPages)
        #expect(grid.actions(on: .command).isEmpty)
        #expect(TerminalLayout.Key.allCases.map(\.actionName) == [nil, nil, "Open its task"] + boardsPages + [nil])
    }

    @Test func aLetterIsTheKeyInEitherCaseAndWithNoCommandControlOrOption() {
        #expect(TerminalLayout.key(pressed: "t", holdingCommandControlOrOption: false) == .task)
        // Caps Lock or Shift gives the capital: the same key.
        #expect(TerminalLayout.key(pressed: "T", holdingCommandControlOrOption: false) == .task)
        #expect(TerminalLayout.key(pressed: "b", holdingCommandControlOrOption: false) == .board)
        #expect(TerminalLayout.key(pressed: "r", holdingCommandControlOrOption: false) == .requests)
        #expect(TerminalLayout.key(pressed: "s", holdingCommandControlOrOption: false) == .sessions)
        #expect(TerminalLayout.key(pressed: "C", holdingCommandControlOrOption: false) == .command)
        // ⌘R, ⌃B and the like are the window's or the system's; other letters, and more than one
        // character, are no key of the Terminal's.
        #expect(TerminalLayout.key(pressed: "r", holdingCommandControlOrOption: true) == nil)
        #expect(TerminalLayout.key(pressed: "x", holdingCommandControlOrOption: false) == nil)
        #expect(TerminalLayout.key(pressed: "tb", holdingCommandControlOrOption: false) == nil)
        #expect(TerminalLayout.key(pressed: "", holdingCommandControlOrOption: false) == nil)
        #expect(TerminalLayout.key(pressed: "\r", holdingCommandControlOrOption: false) == nil)
    }

    @Test func everyKeyOnEveryKindOfLineIsAnIntentToOpenAPlaceOrNothing() throws {
        let grid = try layout("three-boards")
        let request = try #require(grid.waiting.lines.first)
        let session = try #require(grid.sessions.lines.first { $0.task == "CC-14" })
        let lead = try #require(grid.sessions.lines.first { $0.task == nil })
        let event = try #require(grid.events.lines.first)
        // Return opens the line's own place.
        #expect(grid.intent(for: .open, on: request.stop) == .open(.requests(long)))
        #expect(grid.intent(for: .open, on: session.stop) == .open(.sessions(ccApp)))
        #expect(grid.intent(for: .open, on: event.stop) == .open(.task(commitcycle, "CC-1402")))
        // t opens the task the line names, b, r and s its board's pages.
        #expect(grid.intent(for: .task, on: request.stop) == .open(.task(long, "CC-14099")))
        #expect(grid.intent(for: .task, on: session.stop) == .open(.task(ccApp, "CC-14")))
        #expect(grid.intent(for: .task, on: event.stop) == .open(.task(commitcycle, "CC-1402")))
        #expect(grid.intent(for: .board, on: session.stop) == .open(.board(ccApp)))
        #expect(grid.intent(for: .requests, on: session.stop) == .open(.requests(ccApp)))
        #expect(grid.intent(for: .sessions, on: event.stop) == .open(.sessions(commitcycle)))
        // A Lead names no task: t does nothing there.
        #expect(grid.intent(for: .task, on: lead.stop) == nil)
        #expect(grid.intent(for: .board, on: lead.stop) == .open(.board(ccApp)))
        // The arrows and c only move focus; off a line, no key emits.
        for line in grid.lines {
            #expect(grid.intent(for: .move, on: line.stop) == nil)
            #expect(grid.intent(for: .command, on: line.stop) == nil)
            for key in TerminalLayout.Key.allCases {
                guard let intent = grid.intent(for: key, on: line.stop) else { continue }
                guard case .open(let place) = intent else {
                    Issue.record("\(key) on \(line.stop) shows a world")
                    continue
                }
                #expect(place.isInApp && place.board == line.board, "\(key) on \(line.stop)")
            }
        }
        for key in TerminalLayout.Key.allCases {
            #expect(grid.intent(for: key, on: .command) == nil)
        }
    }

    @Test func theArrowsGoLineByLineFromWhatWaitsToTheEvents() throws {
        let grid = try layout("one-board")
        let stops = grid.lines.map(\.stop)
        #expect(grid.stops == stops + [.command])
        #expect(stops.count == 4 + 3 + 5)
        #expect(grid.stop(from: stops[0], moving: .up) == nil)
        #expect(grid.stop(from: stops[0], moving: .down) == stops[1])
        // From the last thing waiting to the table's first row, and from its last to the events.
        #expect(grid.stop(from: stops[3], moving: .down) == grid.sessions.lines.first?.stop)
        #expect(grid.stop(from: stops[6], moving: .down) == grid.events.lines.first?.stop)
        #expect(grid.stop(from: stops[7], moving: .up) == grid.sessions.lines.last?.stop)
        #expect(grid.stop(from: stops[11], moving: .down) == nil)
        #expect(grid.stop(from: stops[5], moving: .left) == nil && grid.stop(from: stops[5], moving: .right) == nil)
        #expect(grid.stop(from: .command, moving: .up) == nil)
    }

    @Test func backReturnsFocusToTheLineThatOpenedThePage() throws {
        let grid = try layout("three-boards")
        // The first line that opens the place pressed.
        #expect(grid.stop(returningTo: .requests(commitcycle)) == .waiting(WorldItem.Key(board: commitcycle, kind: .request, id: "REQ-88")))
        // The board's sessions: the table's first row that opens them, as no line waiting does.
        #expect(grid.stop(returningTo: .sessions(ccApp)) == .session(WorldSession.Key(board: ccApp, id: SessionsFixtures.byProcess.id)))
        #expect(
            grid.stop(returningTo: .task(commitcycle, "CC-1419")) == .waiting(WorldItem.Key(board: commitcycle, kind: .review, id: "CC-1419")))
        // Else the first whose letter opens it: t on pow/cc-app's CC-15 session, b on the first line of a board.
        #expect(grid.stop(returningTo: .task(ccApp, "CC-15")) == .session(WorldSession.Key(board: ccApp, id: SessionsFixtures.byProcess.id)))
        #expect(grid.stop(returningTo: .board(long)) == .waiting(WorldItem.Key(board: long, kind: .request, id: "REQ-1204")))
        #expect(grid.stop(returningTo: .zones(ccApp)) == nil)
    }

    // MARK: - The cc> line

    func answer(_ line: String, in name: String = "three-boards") throws -> TerminalAnswer? {
        TerminalCommand.answer(line, in: screen(try state(name)))
    }

    @Test func openOpensATaskOnTheBoardThatHoldsIt() throws {
        // CC-1431 is In Progress on pow/commitcycle alone.
        #expect(
            try answer("open CC-1431") == TerminalAnswer(words: "Opening CC-1431 on pow/commitcycle", intent: .open(.task(commitcycle, "CC-1431"))))
        // In any case, with any spaces.
        #expect(try answer("  OPEN   cc-1431 ")?.intent == .open(.task(commitcycle, "CC-1431")))
        // A session's task, and an event's.
        #expect(try answer("open CC-15")?.intent == .open(.task(ccApp, "CC-15")))
        #expect(try answer("open CC-1402")?.intent == .open(.task(commitcycle, "CC-1402")))
        // Its board named after on.
        #expect(try answer("open CC-99 on pow/cc-app")?.intent == .open(.task(ccApp, "CC-99")))
        #expect(try answer("open CC-99 on commitcycle")?.intent == .open(.task(commitcycle, "CC-99")))
        // With one board paired, on it: its page says whether the board has the task.
        #expect(
            try answer("open CC-99", in: "one-board")
                == TerminalAnswer(words: "Opening CC-99 on pow/commitcycle", intent: .open(.task(commitcycle, "CC-99"))))
    }

    @Test func openSaysWhatItCannotOpenAndEmitsNothing() throws {
        let refusals: [(String, String)] = [
            ("open", "Say which task: open CC-14."),
            ("open banana", "banana is not a task's id, such as CC-14."),
            ("open CC-", "CC- is not a task's id, such as CC-14."),
            ("open -14", "-14 is not a task's id, such as CC-14."),
            ("open CC-14-2", "CC-14-2 is not a task's id, such as CC-14."),
            // The examples name the board chosen in the sidebar.
            ("open CC-99", "CC-99 is in no list CC holds. Say its board: open CC-99 on pow/commitcycle."),
            ("open CC-14 now", "open takes a task, and its board after on: open CC-14 on pow/commitcycle."),
            ("open CC-14 on", "open takes a task, and its board after on: open CC-14 on pow/commitcycle."),
            ("open CC-14 on pow/nowhere", "No board named pow/nowhere is paired with this Mac."),
        ]
        for (line, words) in refusals {
            #expect(try answer(line) == TerminalAnswer(words: words, isRefusal: true), "\(line)")
        }
        // A task named on two boards: CC-14 is In Progress on pow/cc-app, and an event of
        // pow/commitcycle names one too.
        var both = TerminalFixtures.commitcycleView()
        both.events = BoardView.Rows(rows: [
            BoardView.Event(t: StudioFixtures.iso(-60), kind: .closed, taskId: "CC-14", taskTitle: "Another", zoneName: nil, mode: nil)
        ])
        let state = TerminalFixtures.terminal([both, TerminalFixtures.ccAppView()], sessions: SessionsFixtures.none, showing: ccApp)
        #expect(
            TerminalCommand.answer("open CC-14", in: screen(state))
                == TerminalAnswer(words: "CC-14 is on pow/cc-app and pow/commitcycle. Say which: open CC-14 on pow/cc-app.", isRefusal: true))
    }

    @Test func boardOpensABoardsBoardPageByItsNameOrItsRepo() throws {
        #expect(try answer("board pow/cc-app") == TerminalAnswer(words: "Opening pow/cc-app's Board page", intent: .open(.board(ccApp))))
        #expect(try answer("board POW/CommitCycle")?.intent == .open(.board(commitcycle)))
        #expect(try answer("board cc-app")?.intent == .open(.board(ccApp)))
        let refusals: [(String, String)] = [
            ("board", "Say which board: board pow/commitcycle."),
            ("board pow/cc-app now", "board takes one board's name: board pow/commitcycle."),
            ("board pow/elsewhere", "No board named pow/elsewhere is paired with this Mac."),
        ]
        for (line, words) in refusals {
            #expect(try answer(line) == TerminalAnswer(words: words, isRefusal: true), "\(line)")
        }
        // A repo two paired boards share names neither.
        var other = TerminalFixtures.ccAppView()
        other.board = "someone/cc-app"
        let state = TerminalFixtures.terminal([TerminalFixtures.ccAppView(), other], sessions: SessionsFixtures.none, showing: ccApp)
        #expect(
            TerminalCommand.answer("board cc-app", in: screen(state))
                == TerminalAnswer(words: "cc-app is the name of pow/cc-app and someone/cc-app. Say which: board pow/cc-app.", isRefusal: true))
    }

    @Test func worldShowsAWorldByItsName() throws {
        #expect(try answer("world office") == TerminalAnswer(words: "Showing Office", intent: .show(.office)))
        #expect(try answer("world Rooms")?.intent == .show(.rooms))
        #expect(try answer("WORLD orbit")?.intent == .show(.orbit))
        #expect(try answer("world terminal")?.intent == .show(.terminal))
        let refusals: [(String, String)] = [
            ("world", "Say which world: rooms, office, orbit or terminal."),
            ("world mars", "No world is named mars. The worlds: rooms, office, orbit or terminal."),
            ("world office now", "world takes one world's name: rooms, office, orbit or terminal."),
        ]
        for (line, words) in refusals {
            #expect(try answer(line) == TerminalAnswer(words: words, isRefusal: true), "\(line)")
        }
    }

    @Test func helpListsTheCommandsInWordsAndEmitsNothing() throws {
        let help = try #require(try answer("help"))
        #expect(help.intent == nil && !help.isRefusal)
        #expect(
            help.words == [
                "open <task>   opens a task's page: open CC-1431",
                "board <name>  opens a board's Board page: board pow/commitcycle",
                "world <name>  shows a world: rooms, office, orbit or terminal",
                "help          lists these commands",
            ].joined(separator: "\n"))
        #expect(try answer("HELP")?.words == help.words)
        #expect(try answer("help me") == TerminalAnswer(words: "help takes no more words: type help.", isRefusal: true))
    }

    @Test func anUnknownCommandSaysSoAndEmitsNothingAndAnEmptyLineDoesNothing() throws {
        for line in ["run make", "send hello", "cd ~", "ls", "?", "exit"] {
            let answer = try #require(try answer(line), "\(line)")
            let first = String(line.split(separator: " ")[0])
            #expect(answer == TerminalAnswer(words: "\(first) is not a command. Type help for the commands.", isRefusal: true), "\(line)")
            #expect(answer.intent == nil)
        }
        #expect(try answer("") == nil)
        #expect(try answer("   ") == nil)
    }

    @Test func theLineAnsweredShowsOverItsAnswerAfterThePrompt() {
        #expect(TerminalCommand.prompt == "cc>")
        #expect(TerminalCommand.echo("  open   CC-14 ") == "cc> open CC-14")
        #expect(TerminalCommand.echo("help") == "cc> help")
        #expect(TerminalCommand.label == "Command line")
        #expect(TerminalCommand.placeholder == "Type help for the commands")
        #expect(TerminalCommand.hint == "Opens a task, a board or a world: open, board, world or help")
    }

    @Test func everyAnswerThatEmitsOpensAPlaceInTheAppOrShowsAWorld() throws {
        let lines = [
            "open CC-1431", "open CC-15", "open CC-99 on pow/cc-app", "board pow/cc-app", "board cc-app", "world office", "world rooms",
            "world orbit", "world terminal",
        ]
        for line in lines {
            let intent = try #require(try answer(line)?.intent, "\(line)")
            switch intent {
            case .open(let place): #expect(place.isInApp, "\(line)")
            case .show(let world): #expect(World.allCases.contains(world), "\(line)")
            }
        }
    }
}
