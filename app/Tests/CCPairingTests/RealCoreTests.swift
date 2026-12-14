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
            boards: { try PairedBoards.credentials(in: store) })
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
        guard case .oldKeyLive(_, _, let message, nil) = rig.flow.phase else { return }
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

    /// As above, and the listing boards.set is made from fails as the new key is stored: the
    /// core still holds the older key. Revoke the older key hands it the new one first, so
    /// that Paired is true of the core: it reads the board, with the new key.
    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func revokingTheOlderKeyAgainHandsTheCoreTheNewKeyFirst() async throws {
        let rig = try await rig()
        defer { rig.stop() }
        let first = try await pair(rig)
        try await rig.stub.next("DELETE", "/v1/pair", status: 503)
        let code = try await askForCode(rig.flow)
        // 1: keep() lists the keys; 2: the listing boards.set is made from fails.
        rig.store.failListings([2])
        try await rig.stub.approve(code)
        try await waitUntil(rig.flow, within: .seconds(20)) { if case .oldKeyLive = $0 { true } else { false } }
        guard case .oldKeyLive(_, _, _, let unread) = rig.flow.phase else { return }
        #expect(unread == "The Keychain answered -25308: User interaction is not allowed.")
        #expect(rig.flow.screen.notices.first?.detail.contains("CC does not read the board with it yet") == true)

        rig.flow.perform(.revokeOldKeys)
        try await waitUntil(rig.flow, within: .seconds(20)) { $0 == .paired(board, typed: board, replaced: 1) }
        #expect(rig.flow.screen.notices.first?.tone == .success)
        let second = try #require(rig.store.values["pow/cc-app"])
        #expect(rig.store.values == ["pow/cc-app": second])
        #expect(try await !rig.stub.opens(first))
        #expect(try await rig.stub.opens(second))
        let check = try await rig.supervisor.call(BoardCheck.self, BoardCheck.Params(board: "pow/cc-app"), timeout: .seconds(15))
        #expect(check.status == .ok)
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
        #expect(rig.flow.screen.actions.map(\.label) == ["Open Connect a machine", "Ask for a new code", "Pair another board"])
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

    /// The core reads at most 20 boards: a 21st is refused before the board is asked for a
    /// code, and a 21st the console chose is not kept, so the core keeps reading the 20.
    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aTwentyFirstBoardIsNeverStoredAndTheCoreKeepsReadingTheTwenty() async throws {
        var keys: [(KeyEntry, String)] = [(KeyEntry(board: board, base: ""), "ccm_" + String(format: "%032x", 100))]
        for index in 1..<PairingPhase.maxBoards {
            keys.append((KeyEntry(board: BoardName(tenant: "pow", repo: "board-\(index)")!, base: ""), "ccm_" + String(format: "%032x", index)))
        }
        let rig = try await rig(keys)
        defer { rig.stop() }
        #expect(try await rig.supervisor.call(BoardsStatus.self, nil, timeout: .seconds(20)).boards.count == 20)

        let website = BoardName(tenant: "pow", repo: "website")!
        rig.flow.showPairing()
        rig.flow.boardText = "pow/website"
        rig.flow.perform(.askForCode)
        #expect(rig.flow.phase == .boardLimit(website))
        #expect(try await rig.stub.pairings().isEmpty)

        // Asked for pow/cc-app, which this Mac holds, the console pairs pow/website.
        let code = try await askForCode(rig.flow)
        try await rig.stub.approve(code, for: "pow/website")
        try await waitUntil(rig.flow, within: .seconds(20)) { if case .lost = $0 { true } else { false } }
        #expect(
            rig.flow.phase
                == .lost(website, .notStored("This Mac holds keys for 20 boards, the most CC reads: unpair one in CC's menu first."), label: Self.label))
        #expect(rig.store.values.count == 20 && rig.store.values["pow/website"] == nil)
        // The core reads the 20, and takes them again, as the next launch hands them over.
        #expect(try await rig.supervisor.call(BoardsStatus.self, nil).boards.count == 20)
        #expect(try await rig.supervisor.boardsChanged().count == 20)
    }

    /// Each hand-over of the boards, the core's start and a pairing's, says what the core then
    /// holds, or that it said nothing: the Studio waits for it before it calls a board unheld.
    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func eachHandOverOfTheBoardsSaysWhatTheCoreThenHolds() async throws {
        let rig = try await rig()
        defer { rig.stop() }
        var handOvers = rig.supervisor.handOvers.makeAsyncIterator()
        _ = try await rig.supervisor.call(Hello.self, Hello.Params(), timeout: .seconds(20))
        // The core started holding what the store held: nothing.
        let started = await handOvers.next()
        #expect(started == .some(.some([])))
        _ = try await pair(rig)
        let paired = await handOvers.next()
        #expect(paired == .some(.some(["pow/cc-app"])))
        // A hand-over the Keychain could not list sends nothing, and says so.
        rig.store.failListings([1])
        await #expect(throws: MemoryKeyStore.ListingFailed.self) { try await rig.supervisor.boardsChanged() }
        let failed = await handOvers.next()
        #expect(failed == .some(.none))
    }

    /// A Keychain item the core would refuse never stops it reading the others: one with no
    /// address, one whose host its URL parser refuses, one whose value is no machine key, and
    /// boards past the 20.
    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func anEntryTheCoreWouldRefuseIsLeftOutAndTheOthersAreRead() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        var keys: [(KeyEntry, String)] = [
            (KeyEntry(board: BoardName(tenant: "pow", repo: "a-without-address")!, base: ""), "ccm_" + String(repeating: "a", count: 32)),
            (
                KeyEntry(board: BoardName(tenant: "pow", repo: "a-with-an-odd-host")!, base: "https://dash.commitcycle.123"),
                "ccm_" + String(repeating: "b", count: 32)
            ),
            (KeyEntry(board: BoardName(tenant: "pow", repo: "a-without-a-key")!, base: stub.base), "not a machine key"),
        ]
        for index in 0...PairingPhase.maxBoards {
            let name = BoardName(tenant: "pow", repo: String(format: "board-%02d", index))!
            keys.append((KeyEntry(board: name, base: stub.base), "ccm_" + String(format: "%032x", index)))
        }
        let store = MemoryKeyStore(keys)
        let skipped = Skips()
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { try PairedBoards.credentials(in: store) { entry, _ in skipped.add(entry.board.repo) } })
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        await supervisor.start()
        let held = try await supervisor.call(BoardsStatus.self, nil, timeout: .seconds(20))
        #expect(held.boards.map(\.board) == (0..<PairingPhase.maxBoards).map { String(format: "pow/board-%02d", $0) })
        #expect(skipped.all.sorted() == ["a-with-an-odd-host", "a-without-a-key", "a-without-address", "board-20"])
    }

    /// A board the Keychain lists twice, from two keychains in its search list: the core is
    /// handed it once, starts, and reads every board.
    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aBoardTheStoreListsTwiceStopsNoBoard() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let store = TwiceListedKeyStore(
            MemoryKeyStore([
                (KeyEntry(board: board, base: stub.base), "ccm_" + String(repeating: "a", count: 32)),
                (KeyEntry(board: BoardName(tenant: "pow", repo: "commitcycle")!, base: stub.base), "ccm_" + String(repeating: "b", count: 32)),
            ]),
            twice: board)
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { try PairedBoards.credentials(in: store) })
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        await supervisor.start()
        let held = try await supervisor.call(BoardsStatus.self, nil, timeout: .seconds(20))
        #expect(held.boards.map(\.board) == ["pow/cc-app", "pow/commitcycle"])
        guard case .ready = await supervisor.state else {
            Issue.record("the core is not running: \(await supervisor.state)")
            return
        }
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
            (KeyEntry(board: cc, base: "https://dash.commitcycle.com"), "ccm_cc_app_key"),
            (KeyEntry(board: cc, generation: 1, base: "https://dash.commitcycle.com"), "ccm_older"),
        ])
        let supervisor = CoreSupervisor(
            executable: core, policy: CoreSupervisor.Policy(startTimeout: .seconds(5)),
            boards: { try PairedBoards.credentials(in: store) })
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
            "boards.set ccm_cc_app_key ",
            "boards.set ccm_cc_app_key ccm_commitcycle ",
            "boards.set ccm_cc_app_key ccm_commitcycle ",
        ])
    }

    /// A store that cannot list its keys: a core that starts is handed none, and a core
    /// that runs is handed nothing, and keeps the boards it holds.
    @Test func aFailedListingIsNeverHandedToTheCoreAsNoBoards() async throws {
        let log = try Fixtures.directory().appendingPathComponent("keys.txt")
        let core = try Fixtures.fakeCore(#"""
            while IFS= read -r line; do
              method=$(printf '%s\n' "$line" | sed -n 's/.*"method":"\([a-z.]*\)".*/\1/p')
              id=$(printf '%s\n' "$line" | sed -n 's/^{"id":\([0-9]*\),.*/\1/p')
              case "$method" in
                boards.set)
                  echo "boards.set $(printf '%s\n' "$line" | grep -o 'ccm_[a-z_]*' | tr '\n' ' ')" >> '\#(log.path)'
                  printf '{"id":%s,"result":{"boards":[]}}\n' "$id" ;;
                hello) printf '{"id":%s,"result":{"name":"stand-in","version":"1.0.0","protocol":1}}\n' "$id" ;;
              esac
            done
            """#)
        let store = MemoryKeyStore([(KeyEntry(board: BoardName(tenant: "pow", repo: "cc-app")!, base: "https://dash.commitcycle.com"), "ccm_cc_app_key")])
        let failures = Skips()
        let supervisor = CoreSupervisor(
            executable: core, policy: CoreSupervisor.Policy(startTimeout: .seconds(5)),
            boards: {
                do {
                    return try PairedBoards.credentials(in: store)
                } catch {
                    failures.add("\(error)")
                    throw error
                }
            })
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        // At the start, the listing fails: the core holds no boards, and the app is told why.
        store.failListings([1])
        await supervisor.start()
        _ = try await supervisor.call(Hello.self, Hello.Params(), timeout: .seconds(5))
        #expect(failures.all == ["The Keychain answered -25308: User interaction is not allowed."])

        // Later, it fails again: boards.set is not sent, and the error says why.
        _ = try await supervisor.boardsChanged()
        store.failListings([1])
        await #expect(throws: MemoryKeyStore.ListingFailed.self) { try await supervisor.boardsChanged() }
        _ = try await supervisor.boardsChanged()
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(lines == ["boards.set ", "boards.set ccm_cc_app_key ", "boards.set ccm_cc_app_key "])
    }
}
