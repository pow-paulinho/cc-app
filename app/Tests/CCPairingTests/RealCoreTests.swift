import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The pairing flow through the real core, against the stub board: what a person sees when
/// the board answers 410, when the answer carrying the key is lost, and when the board does
/// not revoke a key. Every test starts processes, so they run one at a time.
@MainActor @Suite(.serialized) struct RealCoreTests {
    nonisolated static var canRun: Bool { Fixtures.realCore != nil && StubBoard.executable != nil }
    nonisolated static let label = "CC for Mac · Mac15,6 · 2026-11-30"
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    /// A core and a flow, around a key store in memory, against the stub board.
    struct Rig {
        let stub: StubBoard
        let store: MemoryKeyStore
        let supervisor: CoreSupervisor
        let flow: PairingFlow

        func stop() {
            _ = supervisor.stopAndWait(timeout: .seconds(1))
            stub.stop()
        }
    }

    func rig(_ keys: [(KeyEntry, String)] = []) async throws -> Rig {
        let stub = try await StubBoard.start()
        let store = MemoryKeyStore(keys.map { (KeyEntry(board: $0.0.board, generation: $0.0.generation, base: stub.base), $0.1) })
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { PairedBoards.credentials(in: store) })
        await supervisor.start()
        let flow = PairingFlow(core: supervisor, store: store, base: stub.base, label: { Self.label })
        return Rig(stub: stub, store: store, supervisor: supervisor, flow: flow)
    }

    /// Asks for a code for pow/cc-app, from the menu's Pair a board…, and gives back the
    /// code the board gave.
    func askForCode(_ flow: PairingFlow) async throws -> String {
        flow.showPairing()
        flow.boardText = "pow/cc-app"
        flow.perform(.askForCode)
        try await waitUntil(flow, within: .seconds(20)) { if case .waiting = $0 { true } else { false } }
        guard case .waiting(_, let code, _, _, _) = flow.phase else { throw CancellationError() }
        return code
    }

    /// Pairs pow/cc-app: the person types the code in the console.
    func pair(_ rig: Rig, replacing: Int = 0) async throws -> String {
        let code = try await askForCode(rig.flow)
        try await rig.stub.approve(code)
        try await waitUntil(rig.flow, within: .seconds(20)) { $0 == .paired(board, typed: board, replaced: replacing) }
        return try #require(rig.store.values["pow/cc-app"])
    }

    func isMachineKey(_ key: String) -> Bool {
        key.count == 36 && key.hasPrefix("ccm_") && key.dropFirst(4).allSatisfy { "0123456789abcdef".contains($0) }
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aCodeTypedInTheConsoleGivesAKeyAndPairingAgainRevokesTheOlderOne() async throws {
        let rig = try await rig()
        defer { rig.stop() }
        let first = try await pair(rig)
        #expect(isMachineKey(first))
        #expect(try await rig.stub.opens(first))
        #expect(try await rig.stub.pairings().first?.label == Self.label)
        // The core reads the board with it.
        let states = try await rig.supervisor.call(BoardsStatus.self, nil)
        #expect(states.boards.map(\.board) == ["pow/cc-app"])

        let second = try await pair(rig, replacing: 1)
        #expect(second != first)
        #expect(rig.store.values == ["pow/cc-app": second])
        #expect(try await rig.stub.opens(second))
        #expect(try await !rig.stub.opens(first))
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func anOlderKeyTheBoardDidNotRevokeIsKeptAndSaidToStillOpenTheBoard() async throws {
        let rig = try await rig()
        defer { rig.stop() }
        let first = try await pair(rig)
        try await rig.stub.next("DELETE", "/v1/pair", status: 503)
        let code = try await askForCode(rig.flow)
        try await rig.stub.approve(code)
        try await waitUntil(rig.flow, within: .seconds(20)) { if case .oldKeyLive = $0 { true } else { false } }
        guard case .oldKeyLive(_, _, let message) = rig.flow.phase else { return }
        #expect(message.contains("answered 503, and nothing was sent again"))
        #expect(rig.flow.screen.notices.first?.title == "The older key still opens pow/cc-app.")
        let second = try #require(rig.store.values["pow/cc-app"])
        #expect(rig.store.values == ["pow/cc-app": second, "pow/cc-app#previous": first])
        #expect(try await rig.stub.opens(first))

        // Revoked again, it goes.
        rig.flow.perform(.revokeOldKeys)
        try await waitUntil(rig.flow, within: .seconds(20)) { $0 == .paired(board, typed: board, replaced: 1) }
        #expect(rig.store.values == ["pow/cc-app": second])
        #expect(try await !rig.stub.opens(first))
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func a410ShowsTheBoardsWordsAndOffersANewCode() async throws {
        let rig = try await rig()
        defer { rig.stop() }
        // Expired.
        let code = try await askForCode(rig.flow)
        try await rig.stub.expire(code)
        try await waitUntil(rig.flow, within: .seconds(20)) { if case .gone = $0 { true } else { false } }
        #expect(rig.flow.phase == .gone(board, message: "That pairing expired — codes last 10 minutes. Run it again."))
        #expect(rig.flow.screen.notices.first?.detail == "That pairing expired — codes last 10 minutes. Run it again.")
        #expect(rig.flow.screen.actions.map(\.label) == ["Ask for a new code"])

        // Unknown to the board: the next poll is answered as the board answers a token it never made.
        _ = try await askForCode(rig.flow)
        try await rig.stub.next(
            "GET", "/v1/pair/", status: 410, body: #"{"ok":false,"failures":[{"field":"poll","message":"That pairing does not exist."}]}"#)
        try await waitUntil(rig.flow, within: .seconds(20)) { if case .gone = $0 { true } else { false } }
        #expect(rig.flow.phase == .gone(board, message: "That pairing does not exist."))
        #expect(rig.store.values.isEmpty)
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aLostAnswerIsReportedWithTheMachineToRemove() async throws {
        let rig = try await rig()
        defer { rig.stop() }
        let code = try await askForCode(rig.flow)
        try await rig.stub.dropCollect(code)
        try await rig.stub.approve(code)
        try await waitUntil(rig.flow, within: .seconds(20)) { if case .lost = $0 { true } else { false } }
        #expect(rig.flow.phase == .lost(board, .answerLost("That pairing was already collected."), label: Self.label))
        let notice = try #require(rig.flow.screen.notices.first)
        #expect(notice.title == "The key never reached this Mac.")
        #expect(notice.detail.contains("revoke “\(Self.label)”"))
        #expect(rig.flow.screen.actions.map(\.label) == ["Open Connect a machine", "Ask for a new code"])
        // The board made the key, and the Keychain never got it.
        #expect(try await rig.stub.pairings() == [.init(code: code, label: Self.label, board: "pow/cc-app", collected: true)])
        #expect(rig.store.values.isEmpty)
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func unpairDeletesTheKeyOnlyAfterA200OrA401() async throws {
        let unknown = "ccm_" + String(repeating: "0", count: 32)
        let other = BoardName(tenant: "pow", repo: "commitcycle")!
        let rig = try await rig([(KeyEntry(board: other, base: ""), unknown)])
        defer { rig.stop() }
        let key = try await pair(rig)

        // Any other answer keeps the key, with the board's reason.
        try await rig.stub.next("DELETE", "/v1/pair", status: 503)
        rig.flow.showUnpair(board)
        rig.flow.perform(.unpair)
        try await waitUntil(rig.flow, within: .seconds(20)) { if case .unpairFailed = $0 { true } else { false } }
        #expect(rig.store.values["pow/cc-app"] == key)
        #expect(try await rig.stub.opens(key))

        // A 200.
        rig.flow.perform(.unpair)
        try await waitUntil(rig.flow, within: .seconds(20)) { $0 == .unpaired(board) }
        #expect(rig.store.values["pow/cc-app"] == nil)
        #expect(try await !rig.stub.opens(key))

        // A 401: the board holds no such key open.
        rig.flow.showUnpair(other)
        rig.flow.perform(.unpair)
        try await waitUntil(rig.flow, within: .seconds(20)) { $0 == .unpaired(other) }
        #expect(rig.store.values.isEmpty)

        // The pairing module sent the board nothing but its three requests, and never MCP.
        let requests = try await rig.stub.requests()
        let pairing = requests.filter { $0.path.hasPrefix("/v1/pair") }
        #expect(pairing.allSatisfy { ["POST /v1/pair", "DELETE /v1/pair"].contains("\($0.method) \($0.path)") || ($0.method == "GET" && $0.path.hasPrefix("/v1/pair/pair_")) })
        #expect(requests.filter { $0.method != "GET" }.allSatisfy { $0.path == "/v1/pair" })
        #expect(!requests.contains { $0.path.hasPrefix("/v1/mcp") })
    }
}

/// The keys the core is handed: every stored key in use, at launch and again after each
/// restart of the core, read from the store each time.
@Suite(.serialized) struct RestartTests {
    @Test func afterARestartTheCoreGetsEveryStoredKeyAgain() async throws {
        let log = try Fixtures.directory().appendingPathComponent("keys.txt")
        let marker = try Fixtures.directory().appendingPathComponent("crashed")
        // A stand-in core that writes down the keys each boards.set hands it, and exits once,
        // on its first boards.status.
        let core = try Fixtures.fakeCore(#"""
            while IFS= read -r line; do
              method=$(printf '%s\n' "$line" | sed -n 's/.*"method":"\([a-z.]*\)".*/\1/p')
              id=$(printf '%s\n' "$line" | sed -n 's/^{"id":\([0-9]*\),.*/\1/p')
              case "$method" in
                boards.set)
                  echo "boards.set $(printf '%s\n' "$line" | grep -o 'ccm_[a-z_]*' | tr '\n' ' ')" >> '\#(log.path)'
                  printf '{"id":%s,"result":{"boards":[]}}\n' "$id" ;;
                hello) printf '{"id":%s,"result":{"name":"stand-in","version":"1.0.0","protocol":1}}\n' "$id" ;;
                boards.status)
                  if [ ! -e '\#(marker.path)' ]; then : > '\#(marker.path)'; exit 3; fi
                  printf '{"id":%s,"result":{"boards":[]}}\n' "$id" ;;
              esac
            done
            """#)
        let cc = BoardName(tenant: "pow", repo: "cc-app")!
        let store = MemoryKeyStore([
            (KeyEntry(board: cc, base: "https://dash.commitcycle.com"), "ccm_cc_app"),
            (KeyEntry(board: cc, generation: 1, base: "https://dash.commitcycle.com"), "ccm_older"),
        ])
        let supervisor = CoreSupervisor(
            executable: core, policy: CoreSupervisor.Policy(startTimeout: .seconds(5)),
            boards: { PairedBoards.credentials(in: store) })
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        await supervisor.start()
        _ = try await supervisor.call(Hello.self, Hello.Params(), timeout: .seconds(5))

        // A board paired while the core runs: the core is handed the boards again.
        try store.save(KeyEntry(board: BoardName(tenant: "pow", repo: "commitcycle")!, base: "https://dash.commitcycle.com"), value: "ccm_commitcycle")
        _ = try await supervisor.boardsChanged()

        // The core dies, and the next one gets every key again, from the store.
        await #expect(throws: CoreProcess.Failure.ended(status: 3)) {
            try await supervisor.call(BoardsStatus.self, nil, timeout: .seconds(5))
        }
        _ = try await supervisor.call(BoardsStatus.self, nil, timeout: .seconds(5))
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(lines == [
            "boards.set ccm_cc_app ",
            "boards.set ccm_cc_app ccm_commitcycle ",
            "boards.set ccm_cc_app ccm_commitcycle ",
        ])
    }
}
