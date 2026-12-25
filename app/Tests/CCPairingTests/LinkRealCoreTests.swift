import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// A one-time link and Export through the real core, against the stub board (CC-36): the
/// link's key reaches the Keychain as a code's does, and the export the core reads is the
/// board's, whole.
@MainActor @Suite(.serialized) struct LinkRealCoreTests {
    nonisolated static var canRun: Bool { Fixtures.realCore != nil && StubBoard.executable != nil }
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    func supervisor(_ store: MemoryKeyStore) async throws -> CoreSupervisor {
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { try PairedBoards.credentials(in: store) })
        await supervisor.start()
        return supervisor
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aLinkFromTheConsoleGivesAKeyThatOpensTheBoardAndAUsedOneSaysSo() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let store = MemoryKeyStore()
        let supervisor = try await supervisor(store)
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        let flow = PairingFlow(core: supervisor, store: store, base: stub.base, label: { "CC for Mac · Mac15,6 · 2026-11-30" })
        struct Minted: Decodable { let ticket: String }
        let ticket = try JSONDecoder().decode(Minted.self, from: Data(try await stub.send(#"{"invite":{"board":"pow/cc-app"}}"#).utf8)).ticket

        flow.boardText = "cycle connect \(ticket)"
        flow.submit()
        try await waitUntil(flow, within: .seconds(20)) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(board, typed: board, replaced: 0))
        let key = try #require(store.values["pow/cc-app"])
        #expect(try await stub.opens(key))
        // The core reads the board with it.
        #expect(try await supervisor.call(BoardsStatus.self, nil).boards.map(\.board) == ["pow/cc-app"])

        flow.perform(.pairAnother)
        flow.boardText = ticket
        flow.submit()
        try await waitUntil(flow, within: .seconds(20)) { if case .ticketRefused = $0 { true } else { false } }
        guard case .ticketRefused(_, let used) = flow.phase else { return }
        #expect(used)
        #expect(store.values == ["pow/cc-app": key])
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func exportReadsTheBoardsExportWholeThroughTheCore() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let store = MemoryKeyStore([(KeyEntry(board: board, base: stub.base), stub.key)])
        let supervisor = try await supervisor(store)
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        let text = "# pow/cc-app\n\n" + String(repeating: "## CC-1 · The zones\n\nDone, with “quotes” and 🦊\n\n", count: 6_000)
        let command = String(decoding: try JSONEncoder().encode(["export": ["text": text]]), as: UTF8.self)
        #expect(try await stub.send(command) == #"{"ok":true}"#)
        let read = await BoardExporter.read(board, from: supervisor)
        let export = try read.get()
        #expect(export.filename == "cc-app-board.md" && export.data == Data(text.utf8))
        // A board the core holds no key for.
        let other = await BoardExporter.read(BoardName(tenant: "pow", repo: "other")!, from: supervisor)
        #expect((try? other.get()) == nil)
    }
}
