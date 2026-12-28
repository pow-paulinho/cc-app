import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// ⌘K's search of the boards (CC-73): a line after the panel's rows sends the words in the field
/// to the boards' own search only when the person chooses it, never as they type and never
/// because it was selected for them; what each board found, or why it could not, in its words;
/// and each task found opens its page. Against a fake core whose answers wait for the test.
@Suite @MainActor struct FindBoardSearchTests {
    let app = "pow/cc-app"
    let commitcycle = "pow/commitcycle"
    let appBoard = BoardName(tenant: "pow", repo: "cc-app")!
    let context = FindFixtures.context

    func answer(_ matches: [Find.Match], paired: [String]? = nil) -> Find.Answer {
        Find.Answer(matches: matches, paired: paired ?? [app, commitcycle])
    }

    func task(_ id: String, _ title: String = "A task", on board: String = "pow/cc-app") -> Find.Match {
        Find.Match(board: board, kind: .task, id: id, title: title, state: "In Progress")
    }

    func related(_ id: String, _ title: String = "A related task", shared: [String] = [], why: String? = nil) -> PageView.RelatedTask {
        PageView.RelatedTask(taskId: id, title: title, state: "Done", why: why, shared: shared, via: [.words])
    }

    // MARK: - The presenter

    @Test func theLineComesAfterTheRowsOnlyWithWordsAndTheCoreAndNothingSelectsIt() throws {
        let running = StudioCore.running(version: "1")
        let found = answer([task("CC-1"), task("CC-2")])
        let state = FindState(query: "reader", answer: found, answeredQuery: "reader")
        let screen = FindPresenter.screen(state, core: running, context: context, searchesBoards: true)
        let line = try #require(screen.search)
        #expect(line.key == FindPresenter.searchKey && line.kind == .search)
        #expect(line.code == "Search" && line.title == "“reader” on pow/cc-app and pow/commitcycle")
        #expect(line.detail == "Sends your words" && line.kindLabel == "Search the boards")
        #expect(line.asks == [app, commitcycle])
        #expect(line.voiceOver == "Search pow/cc-app and pow/commitcycle for reader. Sends your words to each board's own search, by meaning, files and words")
        // After the rows, and never chosen for the person: the first match is.
        #expect(screen.allRows.map(\.key) == screen.rows.map(\.key) + [FindPresenter.searchKey])
        #expect(screen.selected == screen.rows.first?.key)
        // With no match, nothing is selected: Return sends nothing.
        let none = FindPresenter.screen(
            FindState(query: "reader", answer: answer([]), answeredQuery: "reader"), core: running, context: context, searchesBoards: true)
        #expect(none.search != nil && none.selected == nil)
        // No words, no core, no answer naming the boards, or a panel that cannot search: no line.
        for (state, core, searches) in [
            (FindState(query: "  ", answer: found, answeredQuery: "  "), running, true),
            (state, StudioCore.stopped, true),
            (FindState(query: "reader"), running, true),
            (FindState(query: "reader", answer: answer([], paired: []), answeredQuery: "reader"), running, true),
            (state, running, false),
        ] as [(FindState, StudioCore, Bool)] {
            #expect(FindPresenter.screen(state, core: core, context: context, searchesBoards: searches).search == nil)
        }
    }

    @Test func theLineNamesTheBoardsItSendsTo() throws {
        let boards = ["pow/a", "pow/b", "pow/c", "pow/d"]
        let titles = try (1...4).map { count in
            let found = answer([], paired: Array(boards.prefix(count)))
            let state = FindState(query: "x", answer: found, answeredQuery: "x")
            return try #require(FindPresenter.screen(state, core: .running(version: "1"), context: context, searchesBoards: true).search).title
        }
        #expect(titles == ["“x” on pow/a", "“x” on pow/a and pow/b", "“x” on pow/a, pow/b and pow/c", "“x” on 4 boards"])
    }

    @Test func eachBoardsResultsAndFailuresAreShownInItsWords() throws {
        let fixture = try #require(FindFixtures.state(named: "board-results"))
        let screen = FindFixtures.screen(fixture)
        #expect(screen.boardLines == [
            FindBoardLine(text: "pow/cc-app found 3 tasks, by meaning, files and words", failed: false),
            FindBoardLine(text: "pow/commitcycle is rate limited; reading it again in 60 s.", failed: true),
            FindBoardLine(text: "pow/website found 1 task, by files and words: its search by meaning is off", failed: false),
        ])
        #expect(screen.boardRows.map(\.code) == ["CC-13", "CC-33", "CC-35", "CC-210"])
        #expect(screen.boardRows.map(\.place) == [
            .task(appBoard, "CC-13"), .task(appBoard, "CC-33"), .task(appBoard, "CC-35"), .task(BoardName(tenant: "pow", repo: "website")!, "CC-210"),
        ])
        #expect(screen.boardRows.allSatisfy { $0.kind == .related && $0.place.isInApp })
        #expect(screen.boardRows[0].why == "Its reads count against the same budget.")
        #expect(screen.boardRows[1].why == "Shares core/src/board/pages.ts")
        #expect(screen.boardRows[2].why == nil)
        // More than one board asked: each row names its board.
        #expect(screen.boardRows.map(\.board) == [app, app, app, "pow/website"])
        #expect(screen.boardRows[1].voiceOver == "Found by pow/cc-app's search, CC-33, The audit trail and the files' history, Done, Shares core/src/board/pages.ts")
        #expect(screen.summary == "2 matches. The boards' search found 4 tasks, and 1 board could not search")
        #expect(screen.selected == FindRow.Key(board: app, kind: .related, id: "CC-13"))

        // A refusal that does not name its board is said with it; one with no words says so.
        var search = FindBoardSearch(query: "x", boards: [app, commitcycle])
        search.answer = FindBoard.Answer(results: [
            .failed(board: app, message: "That key may not read this board"),
            .failed(board: commitcycle, message: ""),
        ])
        let state = FindState(query: "x", answer: answer([]), answeredQuery: "x", boardSearch: search)
        let failed = FindPresenter.screen(state, core: .running(version: "1"), context: context, searchesBoards: true)
        #expect(failed.boardLines == [
            FindBoardLine(text: "pow/cc-app could not search: That key may not read this board.", failed: true),
            FindBoardLine(text: "pow/commitcycle could not search.", failed: true),
        ])
        #expect(failed.boardRows.isEmpty)
        // A board that found nothing; one board asked: its rows name no board.
        search = FindBoardSearch(query: "x", boards: [app], answer: FindBoard.Answer(results: [.found(board: app, rows: [], meaning: true)]))
        let nothing = FindPresenter.screen(
            FindState(query: "x", answer: answer([]), answeredQuery: "x", boardSearch: search), core: .running(version: "1"), context: context,
            searchesBoards: true)
        #expect(nothing.boardLines == [FindBoardLine(text: "pow/cc-app found no task for these words", failed: false)])
        search.answer = FindBoard.Answer(results: [.found(board: app, rows: [related("CC-9"), related("CC-9")], meaning: true)])
        let once = FindPresenter.screen(
            FindState(query: "x", answer: answer([]), answeredQuery: "x", boardSearch: search), core: .running(version: "1"), context: context,
            searchesBoards: true)
        #expect(once.boardRows.map(\.code) == ["CC-9"] && once.boardRows.first?.board == nil)
        // The core gave no answer: its words, as one line.
        search = FindBoardSearch(query: "x", boards: [app], failure: FindBoardRefusal.noAnswer)
        let unanswered = FindPresenter.screen(
            FindState(query: "x", answer: answer([]), answeredQuery: "x", boardSearch: search), core: .running(version: "1"), context: context,
            searchesBoards: true)
        #expect(unanswered.boardLines == [FindBoardLine(text: FindBoardRefusal.noAnswer, failed: true)])
        #expect(unanswered.summary?.hasSuffix("The boards were not searched") == true)
    }

    @Test func theFixturesShowTheLineTheSearchUnderWayAndWhatCameBack() throws {
        let line = FindFixtures.screen(try #require(FindFixtures.state(named: "board-search")))
        #expect(line.search?.detail == "Sends your words" && line.selected == line.rows.first?.key)
        #expect(line.boardLines.isEmpty && line.boardRows.isEmpty)
        let searching = FindFixtures.screen(try #require(FindFixtures.state(named: "board-searching")))
        #expect(searching.search?.detail == "Searching…" && searching.selected == FindPresenter.searchKey)
        #expect(searching.search?.voiceOver == "Searching pow/cc-app, pow/commitcycle and pow/website for budget")
        #expect(searching.boardLines.isEmpty && searching.boardRows.isEmpty)
    }

    // MARK: - The model

    /// A core whose boards' searches wait until the test answers them, oldest first.
    final class HeldBoards: @unchecked Sendable {
        private let lock = NSLock()
        private var _asked: [(query: String, boards: [String])] = []
        private var waiting: [CheckedContinuation<FindBoard.Answer, any Error>] = []

        var asked: [(query: String, boards: [String])] {
            lock.lock()
            defer { lock.unlock() }
            return _asked
        }

        var waitingCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return waiting.count
        }

        func ask(_ query: String, _ boards: [String]) async throws -> FindBoard.Answer {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                _asked.append((query, boards))
                waiting.append(continuation)
                lock.unlock()
            }
        }

        func answer(_ result: Result<FindBoard.Answer, any Error>) {
            lock.lock()
            let continuation = waiting.isEmpty ? nil : waiting.removeFirst()
            lock.unlock()
            continuation?.resume(with: result)
        }
    }

    struct Broken: Error {}

    /// The panel's model, with a find that answers `found` at once and boards that wait.
    @MainActor final class Rig {
        let boards = HeldBoards()
        var did: [String] = []
        var model: FindModel!

        init(found: Find.Answer) {
            let boards = boards
            let actions = StudioActions(
                open: { [weak self] place in self?.did.append("open \(place)") }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in })
            model = FindModel(
                ask: { _, _ in found }, core: { .running(version: "1") }, context: { FindFixtures.context }, actions: actions,
                close: { [weak self] in self?.did.append("close") },
                askBoards: { query, names in try await boards.ask(query, names) })
        }

        func until(
            within limit: Duration = waitLimit, sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
        ) async throws {
            let deadline = ContinuousClock.now + limit
            while !condition() {
                try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
                try await Task.sleep(for: .milliseconds(1))
            }
        }

        /// Types `query`, and waits for the find's answer to it.
        func type(_ query: String) async throws {
            model.type(query)
            try await until { model.state.answeredQuery == query }
        }
    }

    @Test func typingNeverSendsTheWordsChoosingTheLineDoesOnceAndEachTaskFoundOpens() async throws {
        let rig = Rig(found: answer([task("CC-1"), task("CC-2")]))
        rig.model.opened()
        try await rig.until { rig.model.state.answer != nil }
        try await rig.type("budget")
        try await rig.type("budget reads")
        // Typed, moved over and selected: nothing sent.
        rig.model.move(.down)
        rig.model.move(.down)
        #expect(rig.model.screen.selected == FindPresenter.searchKey)
        rig.model.move(.down)
        #expect(rig.model.screen.selected == FindPresenter.searchKey)
        #expect(rig.boards.asked.isEmpty)

        // Chosen: the field's words go to the boards the line names, once, and the panel stays.
        rig.model.openSelected()
        try await rig.until { rig.boards.waitingCount == 1 }
        #expect(rig.boards.asked.map(\.query) == ["budget reads"] && rig.boards.asked.map(\.boards) == [[app, commitcycle]])
        #expect(rig.did.isEmpty && rig.model.isOpen)
        #expect(rig.model.screen.search?.detail == "Searching…")
        // Chosen again while the boards are asked: nothing more is sent.
        rig.model.open(FindPresenter.searchKey)
        #expect(rig.boards.asked.count == 1)

        rig.boards.answer(
            .success(
                FindBoard.Answer(results: [
                    .found(board: app, rows: [related("CC-13", "The board reader", why: "Its reads count against the same budget.")], meaning: true),
                    .failed(board: commitcycle, message: "pow/commitcycle answered 429."),
                ])))
        try await rig.until { rig.model.state.boardSearch?.answer != nil }
        let screen = rig.model.screen
        #expect(screen.search?.detail == "Sends your words")
        #expect(screen.boardLines == [
            FindBoardLine(text: "pow/cc-app found 1 task, by meaning, files and words", failed: false),
            FindBoardLine(text: "pow/commitcycle answered 429.", failed: true),
        ])
        // The line was chosen: the first task found is, in its place; Return opens its page in the app.
        #expect(screen.selected == FindRow.Key(board: app, kind: .related, id: "CC-13"))
        rig.model.move(.up)
        #expect(rig.model.screen.selected == FindPresenter.searchKey)
        rig.model.move(.down)
        rig.model.openSelected()
        #expect(rig.did == ["close", "open \(Place.task(appBoard, "CC-13"))"])
        #expect(rig.boards.asked.count == 1)
    }

    @Test func newWordsDropWhatTheBoardsFoundAndAnAnswerToOldWords() async throws {
        let rig = Rig(found: answer([task("CC-1")]))
        rig.model.opened()
        try await rig.type("budget")
        rig.model.open(FindPresenter.searchKey)
        try await rig.until { rig.boards.waitingCount == 1 }
        // New words while the boards are asked: the search is dropped, and its answer with it.
        try await rig.type("reader")
        #expect(rig.model.state.boardSearch == nil)
        #expect(rig.model.screen.search?.title == "“reader” on pow/cc-app and pow/commitcycle")
        #expect(rig.model.screen.search?.detail == "Sends your words")
        rig.boards.answer(.success(FindBoard.Answer(results: [.found(board: app, rows: [related("CC-13")], meaning: true)])))
        try await rig.until { rig.boards.waitingCount == 0 }
        await Task.yield()
        #expect(rig.model.state.boardSearch == nil && rig.model.screen.boardRows.isEmpty)
        // Answered, then new words: what the boards found goes, and the line is no longer chosen.
        rig.model.open(FindPresenter.searchKey)
        try await rig.until { rig.boards.waitingCount == 1 }
        rig.boards.answer(.success(FindBoard.Answer(results: [.found(board: app, rows: [related("CC-13")], meaning: true)])))
        try await rig.until { rig.model.state.boardSearch?.answer != nil }
        // A click chooses the line as Return does: the first task found is selected in its place.
        #expect(rig.model.screen.selected == FindRow.Key(board: app, kind: .related, id: "CC-13"))
        rig.model.select(FindPresenter.searchKey)
        try await rig.type("reader again")
        #expect(rig.model.state.boardSearch == nil && rig.model.screen.boardRows.isEmpty)
        #expect(rig.model.screen.selected == rig.model.screen.rows.first?.key)
        #expect(rig.boards.asked.map(\.query) == ["budget", "reader"])
        // Closed while asked: the answer is dropped, and the next opening starts empty.
        rig.model.open(FindPresenter.searchKey)
        try await rig.until { rig.boards.waitingCount == 1 }
        rig.model.close()
        rig.boards.answer(.success(FindBoard.Answer(results: [])))
        try await rig.until { rig.boards.waitingCount == 0 }
        await Task.yield()
        #expect(rig.model.state == FindState())
    }

    @Test func theCoresRefusalOrNoAnswerIsSaidAndChoosingAgainAsksAgain() async throws {
        let rig = Rig(found: answer([task("CC-1")]))
        rig.model.opened()
        try await rig.type("budget")
        rig.model.open(FindPresenter.searchKey)
        try await rig.until { rig.boards.waitingCount == 1 }
        rig.boards.answer(.failure(FindBoardRefusal(message: "This core holds no key for pow/other.")))
        try await rig.until { rig.model.state.boardSearch?.failure != nil }
        #expect(rig.model.screen.boardLines == [FindBoardLine(text: "This core holds no key for pow/other.", failed: true)])
        rig.model.open(FindPresenter.searchKey)
        try await rig.until { rig.boards.waitingCount == 1 }
        rig.boards.answer(.failure(Broken()))
        try await rig.until { rig.model.state.boardSearch?.failure != nil }
        #expect(rig.model.screen.boardLines == [FindBoardLine(text: FindBoardRefusal.noAnswer, failed: true)])
        #expect(rig.boards.asked.count == 2 && rig.did.isEmpty)
    }

    @Test func aPanelWithoutTheBoardsSearchHasNoLine() async throws {
        let actions = StudioActions(open: { _ in }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in })
        let model = FindModel(
            ask: { _, _ in Find.Answer(matches: [], paired: ["pow/cc-app"]) }, core: { .running(version: "1") }, context: { FindFixtures.context },
            actions: actions, close: {})
        model.opened()
        model.type("budget")
        let deadline = ContinuousClock.now + waitLimit
        while model.state.answeredQuery != "budget" {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(model.screen.search == nil && model.screen.allRows.isEmpty)
    }
}
