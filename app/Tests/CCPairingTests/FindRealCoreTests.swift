import CCBoardView
import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// ⌘K through the real core, against the stub board (CC-24): the app's find panel model on
/// the Studio's model, as the app links them. Before the core has read pow/cc-app the panel
/// names it as not read yet; once the window opens and the core reads it, the panel searches
/// again by itself, an empty query lists what waits and what is in progress, a query finds
/// its tasks, zones and plans, and Return opens the match's page through the Studio's action.
/// The test starts processes, so it runs on its own.
@MainActor @Suite(.serialized) struct FindRealCoreTests {
    nonisolated static var canRun: Bool { Fixtures.realCore != nil && StubBoard.executable != nil }
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    /// What the Studio's action opened and how often the panel closed, in order.
    @MainActor final class Record {
        var did: [String] = []
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aBoardTheRealCoreReadAnswersFindWithItsTasksAndReturnOpensThePage() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }

        let link = StudioLink(
            reader: BoardViewPoller(core: supervisor, interval: .milliseconds(200), followInterval: .milliseconds(200)),
            handOvers: supervisor.handOvers)
        let record = Record()
        let studio = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(open: { record.did.append("open \($0)") }, showPairing: {}, setAppearance: { _ in }),
            state: StudioState(paired: [board], core: .running(version: "0.1.0")))
        link.feed(studio)
        let find = FindLink.model(asking: supervisor, studio: studio, close: { record.did.append("close") })

        // No window has opened, and the menu does not follow here: the core has read nothing,
        // and the panel names the board instead of saying nothing matches.
        find.opened()
        try await until { find.state.answer != nil }
        #expect(find.screen.unread == ["pow/cc-app has not been read yet"])
        #expect(find.screen.rows.isEmpty)
        #expect(find.screen.empty == nil)

        // The window opens and the core reads the board: the panel searches again by itself.
        // An empty query lists CC-4 In Review, the pending REQ-1, then CC-3 and CC-2 In
        // Progress, the most recently updated first.
        await link.events.opened()
        try await until { find.screen.rows.count == 4 }
        #expect(find.screen.unread == [])
        #expect(find.screen.caption == "Waiting for you, then in progress")
        #expect(find.screen.rows.map(\.code) == ["CC-4", "REQ-1", "CC-3", "CC-2"])
        #expect(find.screen.rows[1].title == "The reader")
        #expect(find.screen.rows[1].detail == "Pending · CC-3")

        // A zone by its id, first, then the task whose title has the word; once the window's
        // read has brought the zones in.
        find.type("core")
        try await until { find.state.answeredQuery == "core" && find.screen.rows.contains { $0.kind == .zone } }
        #expect(find.screen.rows.map(\.code) == ["core", "CC-2"])
        #expect(find.screen.rows.map(\.place) == [.zones(board), .task(board, "CC-2")])

        // A task by its number, and by a word of its title; Return opens it in the app.
        find.type("3")
        try await until { find.state.answeredQuery == "3" }
        #expect(find.screen.rows.map(\.code) == ["CC-3"])
        find.type("reader")
        try await until { find.state.answeredQuery == "reader" }
        #expect(find.screen.rows.map(\.code) == ["CC-3"])
        #expect(find.screen.rows.first?.voiceOver == "Task, CC-3, The reader, In Progress")
        find.openSelected()
        #expect(record.did == ["close", "open \(Place.task(board, "CC-3"))"])
        #expect(find.state == FindState())

        // A plan by its title.
        find.opened()
        find.type("cc for")
        try await until { find.state.answeredQuery == "cc for" }
        #expect(find.screen.rows.map(\.place) == [.plan(board, "P-1")])
        find.close()

        await link.events.closed()
    }

    /// The boards' search (CC-73): typing sends the board nothing, choosing the line sends the
    /// words to its search once, GET related?q=, and what it found shows in its words, each task
    /// opening its page in the app.
    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theLineSendsTheWordsToTheBoardsSearchOnlyWhenChosenAndATaskFoundOpensItsPage() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        let link = StudioLink(
            reader: BoardViewPoller(core: supervisor, interval: .milliseconds(200), followInterval: .milliseconds(200)),
            handOvers: supervisor.handOvers)
        let record = Record()
        let studio = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(open: { record.did.append("open \($0)") }, showPairing: {}, setAppearance: { _ in }),
            state: StudioState(paired: [board], core: .running(version: "0.1.0")))
        link.feed(studio)
        let find = FindLink.model(asking: supervisor, studio: studio, close: { record.did.append("close") })
        await link.events.opened()
        find.opened()
        try await until { find.screen.rows.count == 4 }
        let searched = { try await stub.requests().filter { $0.path.hasPrefix("/v1/pow/cc-app/related") } }

        // Typed: the line, after the core's match, and not chosen for the person.
        find.type("window")
        try await until { find.state.answeredQuery == "window" }
        let line = try #require(find.screen.search)
        #expect(line.title == "“window” on pow/cc-app" && line.detail == "Sends your words")
        #expect(find.screen.selected == find.screen.rows.first?.key && find.screen.selected != line.key)
        #expect(try await searched().isEmpty)

        // Chosen: one GET related?q= with the words, and what the board found, in its words.
        find.open(line.key)
        try await until { find.state.boardSearch?.answer != nil }
        #expect(find.screen.boardLines == [FindBoardLine(text: "pow/cc-app found 1 task, by meaning, files and words", failed: false)])
        #expect(find.screen.boardRows.map(\.place) == [.task(board, "CC-4")])
        #expect(find.screen.boardRows.first?.why == "Shares app/Sources/Studio.swift")
        #expect(try await searched().map(\.path) == ["/v1/pow/cc-app/related?q=window&limit=10"])
        #expect(record.did.isEmpty && find.isOpen)

        // Return opens the task found, in the app.
        #expect(find.screen.selected == find.screen.boardRows.first?.key)
        find.openSelected()
        #expect(record.did == ["close", "open \(Place.task(board, "CC-4"))"])
        #expect(try await searched().count == 1)
        #expect(try await stub.requests().allSatisfy { $0.method == "GET" })
        await link.events.closed()
    }
}
