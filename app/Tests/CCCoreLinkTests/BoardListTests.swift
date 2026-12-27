import CCBoardView
import Foundation
import Testing
@testable import CCCoreLink

// The board's lists (CC-31): the typed call, the poll that asks for the lists the window
// shows with the filters chosen, and the lists through the real core and the stub board.

/// A core that answers board.list from a script: every answer names the filters it was asked
/// with, and its revision changes with them and with ``set(revision:)``.
final class ListedCore: CoreCalling, @unchecked Sendable {
    private let lock = NSLock()
    private var taken: [String] = []
    private var revision = "a"

    /// Every board.list taken, as its filters' query (or `-`) and the revision it held.
    var lists: [String] {
        lock.withLock { taken }
    }

    /// The lists' revision from now on, before the filters' part.
    func set(revision: String) {
        lock.withLock { self.revision = revision }
    }

    func call<Method: CoreMethod>(
        _ method: Method.Type, _ params: Method.Params?, timeout: Duration
    ) async throws -> Method.Result {
        let encoded = try JSONEncoder().encode(params)
        let json = try answer(Method.name, encoded)
        return try JSONDecoder().decode(Method.Result.self, from: Data(json.utf8))
    }

    private func answer(_ method: String, _ params: Data) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        switch method {
        case ReaderVisible.name:
            let said = try JSONDecoder().decode(ReaderVisible.Params.self, from: params)
            return #"{"visible":\#(said.visible)}"#
        case BoardsStatus.name:
            return #"{"boards":[{"board":"pow/cc-app","base":"https://dash.commitcycle.com","status":"ok"}]}"#
        case BoardView.name:
            return #"{"board":"pow/cc-app","revision":"0000000000000001","unchanged":true}"#
        case BoardList.name:
            let said = try JSONDecoder().decode(BoardList.Params.self, from: params)
            let query = said.filters?.query ?? "-"
            taken.append("\(query) \(said.revision ?? "-")")
            let current = String("\(revision)\(query)".unicodeScalars.map { String($0.value % 16, radix: 16) }.joined().prefix(16))
                .padding(toLength: 16, withPad: "0", startingAt: 0)
            if said.revision == current {
                return #"{"board":"pow/cc-app","revision":"\#(current)","unchanged":true}"#
            }
            let list = BoardList.Snapshot(board: said.board, status: .ok, filters: said.filters ?? .unfiltered)
            let encoded = String(decoding: try JSONEncoder().encode(list), as: UTF8.self)
            return #"{"board":"pow/cc-app","revision":"\#(current)","list":\#(encoded)}"#
        default:
            return "{}"
        }
    }
}

extension ChangeLog {
    /// The lists published, each by its filters' query (or `-`), in order.
    var lists: [String] {
        all.compactMap { change in
            if case .list(let list, _) = change { return list.filters.query ?? "-" }
            return nil
        }
    }
}

@Suite struct BoardListTests {
    let board = "pow/cc-app"

    @Test func theCallSendsTheFiltersAndTheRevisionAndLeavesOutNoFilters() throws {
        let some = BoardList.Params(board: board, revision: "0123456789abcdef", filters: BoardList.Filters(query: "page", noZone: true))
        let json = String(decoding: try JSONEncoder().encode(some), as: UTF8.self)
        #expect(json.contains(#""no_zone":true"#))
        #expect(json.contains(#""revision":"0123456789abcdef""#))
        let none = String(decoding: try JSONEncoder().encode(BoardList.Params(board: board)), as: UTF8.self)
        #expect(none == #"{"board":"pow\/cc-app"}"#)
    }

    @Test func theFiltersAreComparedAsTheCoreEchoesThem() {
        let typed = BoardList.Filters(query: "", zone: "core", noZone: true, owner: "", topic: "", plan: "", stuck: false)
        #expect(typed.normalized == BoardList.Filters(noZone: true))
        #expect(BoardList.Filters(query: "  page ", stuck: true).normalized == BoardList.Filters(query: "  page ", stuck: true))
        // Cut to what the core takes, never inside a character.
        let long = String(repeating: "é", count: 150) + String(repeating: "👍", count: 40)
        let cut = BoardList.Filters(query: long).normalized.query ?? ""
        #expect(cut.utf16.count <= BoardList.queryLength)
        #expect(cut.utf16.count == 200)
        #expect(cut.hasPrefix(String(repeating: "é", count: 150)))
    }

    @Test func thePollAsksForTheListsShownAtOnceWithTheRevisionItHoldsAndAgainAsTheFiltersChange() async throws {
        let core = ListedCore()
        let poller = BoardViewPoller(core: core, interval: .milliseconds(20))
        let log = ChangeLog(poller)
        await poller.windowOpened()
        // Shown: asked for at once, and published.
        await poller.show(list: BoardList.Address(board: board))
        try await log.waitForChanges(within: .seconds(5)) { _ in log.lists.count >= 1 }
        #expect(log.lists == ["-"])
        // Rounds ask with the revision held, and publish nothing more.
        try await log.waitForChanges(within: .seconds(5)) { _ in core.lists.filter { $0.hasPrefix("- ") && !$0.hasSuffix(" -") }.count >= 3 }
        #expect(log.lists == ["-"])
        // The filters change: asked for at once, with no revision, and published.
        await poller.show(list: BoardList.Address(board: board, filters: BoardList.Filters(query: "page")))
        #expect(core.lists.contains("page -"))
        try await log.waitForChanges(within: .seconds(5)) { _ in log.lists.count >= 2 }
        #expect(log.lists == ["-", "page"])
        // The lists change on the board: published.
        core.set(revision: "b")
        try await log.waitForChanges(within: .seconds(5)) { _ in log.lists.count >= 3 }
        #expect(log.lists.last == "page")

        // No Board page on top: the poll asks for no lists.
        await poller.show(list: nil)
        try await Task.sleep(for: .milliseconds(60))
        let asked = core.lists.count
        try await Task.sleep(for: .milliseconds(150))
        #expect(core.lists.count == asked)

        // Shown again, then the window closes: no lists asked for while it is closed, and the
        // window that opens again publishes them again.
        await poller.show(list: BoardList.Address(board: board))
        await poller.windowClosed()
        let closed = core.lists.count
        try await Task.sleep(for: .milliseconds(150))
        #expect(core.lists.count == closed)
        let published = log.lists.count
        await poller.windowOpened()
        try await log.waitForChanges(within: .seconds(5)) { _ in log.lists.count > published }
        #expect(log.lists.last == "-")
        await poller.windowClosed()
    }
}

extension BoardReaderTests {
    /// The board's lists through the real core, from what it read of the stub board, with no
    /// request of their own to the board.
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theBoardsListsComeThroughTheRealCoreFromWhatItRead() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let supervisor = try makeSupervisor(stub)
        await supervisor.start()

        // Not read yet: the board's status, and nothing listed.
        let before = try await supervisor.boardList(stub.board, timeout: .seconds(20))
        #expect(before.list?.columns == nil)
        #expect(try await supervisor.readerVisible(true) == true)
        _ = try await waitForView(supervisor, stub.board) { $0.isRead }

        let answer = try await supervisor.boardList(stub.board)
        let list = try #require(answer.list)
        #expect(list.total == 5)
        #expect(list.stats == BoardList.Stats(open: 4, inReview: 1, inProgress: 2, todo: 1, triage: 0))
        #expect(list.columns?.inProgress.rows.map(\.id) == ["CC-3", "CC-2"])
        #expect(list.columns?.todo.rows.first?.priority == .high)
        #expect(list.columns?.done.rows.map(\.id) == ["CC-1"])
        #expect(list.columns?.canceled.rows.isEmpty == true)
        #expect(list.options?.owners.rows == ["owner"])

        // Narrowed in the core; asked again with the revision held, unchanged.
        let narrowed = try await supervisor.boardList(stub.board, filters: BoardList.Filters(query: "the re"))
        #expect(narrowed.list?.shown == 1)
        #expect(narrowed.list?.columns?.inProgress.rows.map(\.id) == ["CC-3"])
        let again = try await supervisor.boardList(stub.board, filters: BoardList.Filters(query: "the re"), holding: narrowed.revision)
        #expect(again == BoardList.Answer(board: "pow/cc-app", revision: narrowed.revision, unchanged: true))
        await #expect(
            throws: CoreProcess.Failure.refused(
                CoreError(code: .invalidParams, message: "$.params.filters names a zone and no_zone: a task cannot both declare one and none."))
        ) { try await supervisor.boardList(stub.board, filters: BoardList.Filters(zone: "core", noZone: true)) }
        await #expect(
            throws: CoreProcess.Failure.refused(CoreError(code: .unknownBoard, message: "This core holds no key for pow/other."))
        ) { try await supervisor.boardList("pow/other") }

        // Nothing here wrote to the board: the core's own tests pin that the lists ask it nothing.
        #expect(try await stub.requests().allSatisfy { $0.method == "GET" })
        #expect(try await supervisor.readerVisible(false) == false)
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }
}
