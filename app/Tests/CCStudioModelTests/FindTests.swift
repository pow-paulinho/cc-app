import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// ⌘K's panel (CC-24, criteria 3 and 4): the presenter's rows and lines, and the model's keys,
/// its selection, and its asks of a fake core whose answers wait until the test gives them.
@Suite @MainActor struct FindTests {
    let app = "pow/cc-app"
    let commitcycle = "pow/commitcycle"
    let appBoard = BoardName(tenant: "pow", repo: "cc-app")!
    let commitcycleBoard = BoardName(tenant: "pow", repo: "commitcycle")!
    let context = FindFixtures.context

    func task(_ id: String, _ title: String = "A task", _ state: String = "In Progress", on board: String = "pow/cc-app") -> Find.Match {
        Find.Match(board: board, kind: .task, id: id, title: title, state: state)
    }

    func answer(
        _ matches: [Find.Match], leftOut: Int = 0, paired: [String]? = nil, unread: [Find.Board] = [], stale: [Find.Board] = []
    ) -> Find.Answer {
        Find.Answer(matches: matches, leftOut: leftOut, paired: paired ?? ["pow/cc-app"], unread: unread, stale: stale)
    }

    // MARK: - The presenter

    @Test func eachKindOpensItsPageInTheAppAndReadsAsOneLine() throws {
        let found = answer(
            [
                task("CC-24", "Find tasks", "In Progress"),
                Find.Match(board: app, kind: .zone, id: "core", title: "The core"),
                Find.Match(board: commitcycle, kind: .plan, id: "P-1", title: "CC for Mac"),
                Find.Match(board: commitcycle, kind: .request, id: "REQ-3", title: "The reader", taskId: "CC-3"),
                Find.Match(board: commitcycle, kind: .request, id: "REQ-4", title: "", taskId: "CC-9"),
            ], paired: [app, commitcycle])
        let rows = FindPresenter.rows(found)
        #expect(rows.map(\.place) == [
            .task(appBoard, "CC-24"), .zones(appBoard), .plan(commitcycleBoard, "P-1"), .requests(commitcycleBoard),
            .requests(commitcycleBoard),
        ])
        #expect(rows.allSatisfy { $0.place.isInApp })
        #expect(rows.map(\.kindLabel) == ["Task", "Zone", "Plan", "Access request", "Access request"])
        #expect(rows.map(\.code) == ["CC-24", "core", "P-1", "REQ-3", "REQ-4"])
        #expect(rows.map(\.title) == ["Find tasks", "The core", "CC for Mac", "The reader", "CC-9"])
        #expect(rows.map(\.detail) == ["In Progress", nil, nil, "Pending · CC-3", "Pending · CC-9"])
        // Two boards paired: each row names its board.
        #expect(rows.map(\.board) == [app, app, commitcycle, commitcycle, commitcycle])
        #expect(rows[0].voiceOver == "Task, CC-24, Find tasks, In Progress, on pow/cc-app")
        #expect(rows[1].voiceOver == "Zone, core, The core, on pow/cc-app")
        #expect(rows[3].voiceOver == "Access request, REQ-3, The reader, pending, for CC-3, on pow/commitcycle")

        // One board paired: no row names it.
        let one = FindPresenter.rows(answer([task("CC-24")]))
        #expect(one.map(\.board) == [nil])
        #expect(one[0].voiceOver == "Task, CC-24, A task, In Progress")
    }

    @Test func aBoardNotReadYetIsNamedAndNotCalledEmpty() {
        let unread = answer(
            [], paired: [app, "pow/website"], unread: [Find.Board(board: "pow/website", status: .unchecked)])
        let screen = FindPresenter.screen(FindState(query: "core", answer: unread, answeredQuery: "core"), core: .running(version: "1"), context: context)
        #expect(screen.unread == ["pow/website has not been read yet"])
        // pow/cc-app was searched, and holds nothing that matches: said of it alone.
        #expect(screen.empty == "No matches on pow/cc-app")

        // Every board unread: no 'No matches' at all, only why.
        let none = answer(
            [], paired: ["pow/website"], unread: [Find.Board(board: "pow/website", status: .unreachable)])
        let unreadOnly = FindPresenter.screen(FindState(query: "core", answer: none, answeredQuery: "core"), core: .running(version: "1"), context: context)
        #expect(unreadOnly.empty == nil)
        #expect(unreadOnly.unread == ["pow/website has not been read yet: it cannot be reached"])

        #expect(FindPresenter.unreadLine(Find.Board(board: "pow/x", status: .unchecked)) == "pow/x has not been read yet")
        #expect(FindPresenter.unreadLine(Find.Board(board: "pow/x", status: .notPaired)) == "pow/x is not paired any more: pair it again to search it")
        for status in BoardView.Status.allCases {
            #expect(FindPresenter.unreadLine(Find.Board(board: "pow/x", status: status)).hasPrefix("pow/x "))
        }
    }

    @Test func aBoardWhoseReadsFailNowIsSearchedAndSaysItsMatchesAreFromItsLastGoodRead() {
        let commitcycle = "pow/commitcycle"
        let stale = answer(
            [task("CC-24", on: app), task("CC-1513", on: commitcycle)], paired: [app, commitcycle],
            stale: [Find.Board(board: commitcycle, status: .unreachable)])
        let screen = FindPresenter.screen(FindState(query: "a", answer: stale, answeredQuery: "a"), core: .running(version: "1"), context: context)
        #expect(screen.stale == ["pow/commitcycle cannot be reached: its matches are from its last good read"])
        #expect(screen.unread.isEmpty)
        // Its matches are rows as any others: what it held at its last good read.
        #expect(screen.rows.map(\.code) == ["CC-24", "CC-1513"])
        #expect(screen.empty == nil)

        let lines: [(BoardView.Status, String)] = [
            (.unreachable, "pow/x cannot be reached"),
            (.paused, "pow/x asked this Mac to slow down"),
            (.wrongBoard, "pow/x is not a board at this address"),
            (.tooOld, "pow/x needs a newer CC"),
            (.outsidePerimeter, "Something stands between this Mac and pow/x"),
            (.rejected, "pow/x refused this Mac's read"),
        ]
        for (status, why) in lines {
            #expect(FindPresenter.staleLine(Find.Board(board: "pow/x", status: status)) == "\(why): its matches are from its last good read")
        }
        for status in BoardView.Status.allCases {
            #expect(FindPresenter.staleLine(Find.Board(board: "pow/x", status: status)).hasSuffix(": its matches are from its last good read"))
        }
        // Found nothing on it, or anywhere: still said, under 'No matches'.
        let none = FindPresenter.screen(
            FindState(query: "quokka", answer: answer([], paired: [commitcycle], stale: [Find.Board(board: commitcycle, status: .paused)]), answeredQuery: "quokka"),
            core: .running(version: "1"), context: context)
        #expect(none.empty == "No matches on pow/commitcycle")
        #expect(none.stale == ["pow/commitcycle asked this Mac to slow down: its matches are from its last good read"])
    }

    @Test func theLinesForNothingFoundLeftOutAndAnEmptyQuery() {
        let running = StudioCore.running(version: "1")
        func screen(_ query: String, _ found: Find.Answer) -> FindScreen {
            FindPresenter.screen(FindState(query: query, answer: found, answeredQuery: query), core: running, context: context)
        }
        #expect(screen("quokka", answer([], paired: [app, commitcycle])).empty == "No matches on 2 boards")
        #expect(screen("quokka", answer([])).empty == "No matches on pow/cc-app")
        #expect(screen("quokka", answer([], paired: [])).empty == "No board is paired with this Mac")
        #expect(screen("", answer([])).empty == "Nothing waits for you, and nothing is in progress")

        let many = screen("task", answer((1...50).map { task("CC-\($0)") }, leftOut: 1_234))
        #expect(many.more == "and 1,234 more")
        #expect(many.summary == "50 matches, and 1,234 more")
        #expect(many.empty == nil)
        #expect(many.caption == nil)
        #expect(many.selected == many.rows.first?.key)
        #expect(screen("cc-24", answer([task("CC-24")])).summary == "1 match")
        #expect(screen("cc-24", answer([task("CC-24")])).more == nil)

        let waiting = screen("  ", answer([task("CC-4", "The window", "In Review")]))
        #expect(waiting.caption == "Waiting for you, then in progress")

        // Before the first answer: nothing said at all.
        let before = FindPresenter.screen(FindState(query: "re"), core: running, context: context)
        #expect(before.rows.isEmpty && before.empty == nil && before.summary == nil && before.notice == nil)
        #expect(before.placeholder == "Find tasks, sessions, zones and plans")
        #expect(FindPresenter.keys == "↑ ↓ to choose · Return to open · Esc to close")
    }

    @Test func theCoreNotRunningIsOneLine() {
        let starting = FindPresenter.screen(FindState(), core: .starting, context: context)
        #expect(starting.notice == "CC's core is starting: find searches once it answers.")
        let stopped = FindPresenter.screen(FindState(query: "x"), core: .stopped, context: context)
        #expect(stopped.notice == "CC's core is not running, so find cannot search.")
        #expect(stopped.rows.isEmpty && stopped.empty == nil)
        let failed = FindPresenter.screen(FindState(query: "x", failed: true), core: .running(version: "1"), context: context)
        #expect(failed.notice == "CC's core did not answer: type again to search again.")
    }

    @Test func everyFixtureDrawsAndEachKindOfPlaceIsInTheApp() {
        #expect(FindFixtures.all.map(\.name) == [
            "matches", "waiting", "no-matches", "not-read-yet", "stale-board", "long-title", "core-stopped", "sessions", "sessions-leads",
            "sessions-codex", "board-search", "board-searching", "board-results",
        ])
        for fixture in FindFixtures.all {
            let screen = FindFixtures.screen(fixture)
            #expect(screen.rows.allSatisfy { $0.place.isInApp }, "\(fixture.name)")
        }
        #expect(FindFixtures.screen(FindFixtures.state(named: "not-read-yet")!).unread == ["pow/website has not been read yet"])
        #expect(FindFixtures.screen(FindFixtures.state(named: "stale-board")!).stale == [
            "pow/commitcycle cannot be reached: its matches are from its last good read"
        ])
        #expect(FindFixtures.screen(FindFixtures.state(named: "no-matches")!).empty == "No matches on 2 boards")
        #expect(FindFixtures.screen(FindFixtures.state(named: "matches")!).more == "and 12 more")
    }

    // MARK: - The model

    /// A core's find whose answers wait until the test gives them, oldest first.
    final class HeldCore: @unchecked Sendable {
        private let lock = NSLock()
        private var _asked: [String] = []
        private var waiting: [CheckedContinuation<Find.Answer, any Error>] = []

        var asked: [String] {
            lock.lock()
            defer { lock.unlock() }
            return _asked
        }

        var waitingCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return waiting.count
        }

        func ask(_ query: String, _ limit: Int) async throws -> Find.Answer {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                _asked.append(query)
                waiting.append(continuation)
                lock.unlock()
            }
        }

        /// Answers the oldest find waiting.
        func answer(_ result: Result<Find.Answer, any Error>) {
            lock.lock()
            let continuation = waiting.isEmpty ? nil : waiting.removeFirst()
            lock.unlock()
            continuation?.resume(with: result)
        }
    }

    struct Refused: Error {}

    /// The model, the core it asks, and what it opened and closed, in order.
    @MainActor final class Rig {
        let core = HeldCore()
        var coreState: StudioCore
        var did: [String] = []
        var changes = 0
        var model: FindModel!

        init(core state: StudioCore = .running(version: "1")) {
            coreState = state
            let core = core
            let actions = StudioActions(
                open: { [weak self] place in self?.did.append("open \(place)") }, readAgain: { _ in }, showPairing: {},
                setAppearance: { _ in })
            model = FindModel(
                ask: { query, limit in try await core.ask(query, limit) }, core: { [unowned self] in self.coreState },
                context: { FindFixtures.context }, actions: actions, close: { [weak self] in self?.did.append("close") })
            model.onChange = { [weak self] in self?.changes += 1 }
        }

        /// Waits until `condition` holds, letting the model's asks and answers run.
        func until(
            within limit: Duration = waitLimit, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
        ) async throws {
            let deadline = ContinuousClock.now + limit
            while !condition() {
                try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
                try await Task.sleep(for: .milliseconds(1))
            }
        }

        /// Answers the oldest find, and waits until the model has taken the answer in.
        func answer(_ found: Find.Answer) async throws {
            try await until { core.waitingCount > 0 }
            let before = model.state
            let asked = core.asked.count
            core.answer(.success(found))
            // Shown, or dropped and the latest asked in its place.
            try await until { model.state != before || core.asked.count > asked }
        }
    }

    @Test func upAndDownMoveTheSelectionAndStopAtTheEnds() async throws {
        let rig = Rig()
        rig.model.opened()
        try await rig.answer(answer([task("CC-1"), task("CC-2"), task("CC-3")]))
        let keys = rig.model.screen.rows.map(\.key)
        #expect(rig.model.screen.selected == keys[0])
        rig.model.move(.up)
        #expect(rig.model.screen.selected == keys[0])
        rig.model.move(.down)
        rig.model.move(.down)
        #expect(rig.model.screen.selected == keys[2])
        rig.model.move(.down)
        #expect(rig.model.screen.selected == keys[2])
        rig.model.move(.up)
        #expect(rig.model.screen.selected == keys[1])
        rig.model.select(keys[0])
        #expect(rig.model.screen.selected == keys[0])
        // A key that is no row selects nothing new.
        rig.model.select(FindRow.Key(board: app, kind: .task, id: "CC-99"))
        #expect(rig.model.screen.selected == keys[0])
    }

    @Test func returnClosesThePanelThenOpensTheSelectedPlaceThroughTheStudiosAction() async throws {
        let rig = Rig()
        rig.model.opened()
        try await rig.answer(answer([task("CC-1"), Find.Match(board: app, kind: .plan, id: "P-1", title: "CC for Mac")]))
        rig.model.move(.down)
        rig.model.openSelected()
        #expect(rig.did == ["close", "open \(Place.plan(appBoard, "P-1"))"])
        #expect(!rig.model.isOpen)
        // Closed, it keeps nothing: the next opening starts with an empty field.
        #expect(rig.model.state == FindState())
        rig.model.opened()
        #expect(rig.model.state.query == "")
        try await rig.until { rig.core.asked.count == 2 }
        #expect(rig.core.asked == ["", ""])

        // A click opens its row.
        try await rig.answer(answer([task("CC-1"), task("CC-2")]))
        rig.model.open(FindRow.Key(board: app, kind: .task, id: "CC-2"))
        #expect(rig.did.suffix(2) == ["close", "open \(Place.task(appBoard, "CC-2"))"])
    }

    @Test func escapeClosesAndOpensNothingAndReturnWithNoRowDoesNothing() async throws {
        let rig = Rig()
        rig.model.opened()
        try await rig.answer(answer([]))
        rig.model.openSelected()
        #expect(rig.did.isEmpty)
        rig.model.type("abc")
        try await rig.until { rig.core.waitingCount == 1 }
        rig.model.close()
        #expect(rig.did == ["close"])
        #expect(rig.model.state == FindState())
        // Its answer, when it comes, is dropped, and nothing more is asked.
        rig.core.answer(.success(answer([task("CC-1")])))
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.model.state == FindState())
        #expect(rig.core.asked == ["", "abc"])
        rig.model.close()
        #expect(rig.did == ["close"])
    }

    @Test func aNewQueryKeepsTheSelectionOnTheSameMatchWhileItIsStillFound() async throws {
        let rig = Rig()
        rig.model.opened()
        try await rig.answer(answer([task("CC-1"), task("CC-2"), task("CC-3")]))
        rig.model.move(.down)
        let second = FindRow.Key(board: app, kind: .task, id: "CC-2")
        #expect(rig.model.screen.selected == second)

        rig.model.type("c")
        try await rig.answer(answer([task("CC-3"), task("CC-2")]))
        #expect(rig.model.screen.rows.map(\.code) == ["CC-3", "CC-2"])
        #expect(rig.model.screen.selected == second)

        // The same id on another board, or another kind with that id, is another match.
        rig.model.type("cc")
        try await rig.answer(
            answer(
                [task("CC-3"), task("CC-2", on: commitcycle), Find.Match(board: app, kind: .plan, id: "CC-2", title: "x")],
                paired: [app, commitcycle]))
        #expect(rig.model.screen.selected == FindRow.Key(board: app, kind: .task, id: "CC-3"))
    }

    @Test func untilThePersonChoosesARowTheBestMatchIsSelectedAndAForgottenChoiceStaysForgotten() async throws {
        let rig = Rig()
        let plans = FindRow.Key(board: app, kind: .task, id: "CC-30")
        let zone = FindRow.Key(board: app, kind: .zone, id: "core")
        let reads = Find.Match(board: app, kind: .task, id: "CC-30", title: "Core reads plans", state: "In Review")
        rig.model.opened()
        // The empty query: CC-30, In Review, first.
        try await rig.answer(answer([reads, task("CC-24")]))
        #expect(rig.model.screen.selected == plans)

        // 'core': the zone by its id, then CC-30 by its title. Nobody chose CC-30: the zone is
        // selected, and Return opens it.
        rig.model.type("core")
        try await rig.answer(answer([Find.Match(board: app, kind: .zone, id: "core", title: "The core"), reads]))
        #expect(rig.model.screen.rows.map(\.code) == ["core", "CC-30"])
        #expect(rig.model.screen.selected == zone)
        rig.model.openSelected()
        #expect(rig.did == ["close", "open \(Place.zones(appBoard))"])

        // Chosen with Down, CC-30 stays selected while answers hold it, wherever it comes.
        rig.model.opened()
        try await rig.answer(answer([task("CC-24"), reads]))
        rig.model.move(.down)
        #expect(rig.model.screen.selected == plans)
        rig.model.type("co")
        try await rig.answer(answer([Find.Match(board: app, kind: .zone, id: "core", title: "The core"), reads]))
        #expect(rig.model.screen.selected == plans)

        // An answer without it: the first row, and the choice is forgotten. When CC-30 comes
        // back, second, the best match is selected, not it.
        rig.model.type("cor")
        try await rig.answer(answer([Find.Match(board: app, kind: .zone, id: "core", title: "The core")]))
        #expect(rig.model.screen.selected == zone)
        rig.model.type("core")
        try await rig.answer(answer([Find.Match(board: app, kind: .zone, id: "core", title: "The core"), reads]))
        #expect(rig.model.screen.selected == zone)
    }

    @Test func anAnswerToAnOlderQueryIsDroppedAndTypingAsksOncePerAnswer() async throws {
        let rig = Rig()
        rig.model.opened()
        try await rig.answer(answer([task("CC-1")]))
        // 'r', then 'e', 'a', 'd' while the core is asked 'r': nothing more is asked meanwhile.
        rig.model.type("r")
        try await rig.until { rig.core.asked == ["", "r"] }
        for query in ["re", "rea", "read"] { rig.model.type(query) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.core.asked == ["", "r"])
        // 'r' answers: dropped, as 'read' was typed since; then 'read', only, is asked.
        try await rig.answer(answer([task("CC-7", "Rows")]))
        try await rig.until { rig.core.asked == ["", "r", "read"] }
        #expect(rig.model.state.answeredQuery == "")
        #expect(rig.model.screen.rows.map(\.code) == ["CC-1"])
        #expect(rig.model.screen.query == "read")
        try await rig.answer(answer([task("CC-3", "The reader")]))
        #expect(rig.model.state.answeredQuery == "read")
        #expect(rig.model.screen.rows.map(\.code) == ["CC-3"])
        #expect(rig.core.asked == ["", "r", "read"])
        // The same query again asks nothing.
        rig.model.type("read")
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.core.asked.count == 3)
    }

    @Test func whileTheCoreIsNotRunningThePanelSaysSoAndAsksNothing() async throws {
        let rig = Rig(core: .stopped)
        rig.model.opened()
        rig.model.type("reader")
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.core.asked.isEmpty)
        #expect(rig.model.screen.notice == "CC's core is not running, so find cannot search.")
        #expect(rig.model.screen.rows.isEmpty)
        rig.coreState = .starting
        rig.model.studioChanged()
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.core.asked.isEmpty)
        // It answers: the panel asks what was typed.
        rig.coreState = .running(version: "1")
        rig.model.studioChanged()
        try await rig.until { rig.core.asked == ["reader"] }
        try await rig.answer(answer([task("CC-3", "The reader")]))
        #expect(rig.model.screen.notice == nil)
        #expect(rig.model.screen.rows.map(\.code) == ["CC-3"])
    }

    @Test func whatTheCoreReadsMeanwhileIsSearchedAgainOnceTheFindUnderWayAnswers() async throws {
        let rig = Rig()
        rig.model.opened()
        try await rig.answer(answer([]))
        rig.model.type("core")
        try await rig.until { rig.core.asked == ["", "core"] }
        // The Studio changed twice while 'core' was asked: one more find, once it answered.
        rig.model.studioChanged()
        rig.model.studioChanged()
        let website = Find.Board(board: "pow/website", status: .unchecked)
        try await rig.answer(answer([], paired: [app, "pow/website"], unread: [website]))
        #expect(rig.model.screen.unread == ["pow/website has not been read yet"])
        try await rig.until { rig.core.asked == ["", "core", "core"] }
        try await rig.answer(answer([task("CC-2", "The core", "Done", on: "pow/website")], paired: [app, "pow/website"]))
        #expect(rig.model.screen.unread == [])
        #expect(rig.model.screen.rows.map(\.code) == ["CC-2"])
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.core.asked.count == 3)
        // Closed, it asks nothing when the Studio changes.
        rig.model.close()
        rig.model.studioChanged()
        try await Task.sleep(for: .milliseconds(20))
        #expect(rig.core.asked.count == 3)
    }

    @Test func aFindTheCoreDoesNotAnswerIsOneLineAndTheNextQueryAsksAgain() async throws {
        let rig = Rig()
        rig.model.opened()
        try await rig.until { rig.core.waitingCount == 1 }
        rig.core.answer(.failure(Refused()))
        try await rig.until { rig.model.state.failed }
        #expect(rig.model.screen.notice == "CC's core did not answer: type again to search again.")
        rig.model.type("x")
        try await rig.answer(answer([task("CC-1")]))
        #expect(rig.model.screen.notice == nil)
        #expect(rig.core.asked == ["", "x"])
    }

    @Test func aQueryIsCutToWhatTheCoreTakesNeverInsideACharacter() {
        #expect(FindModel.cut(String(repeating: "a", count: 250)).utf16.count == 200)
        let flags = String(repeating: "🇧🇷", count: 60)
        let cut = FindModel.cut(flags)
        #expect(cut.utf16.count <= 200)
        #expect(cut.allSatisfy { $0 == "🇧🇷" })
        #expect(FindModel.cut("reader") == "reader")
    }
}
