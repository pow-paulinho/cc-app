import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The pairing flow against a scripted core and a key store in memory: what it stores,
/// when it says Paired, and what it keeps when the board does not revoke a key.
@MainActor @Suite struct FlowTests {
    nonisolated static let base = "https://dash.commitcycle.com"
    nonisolated static let label = "CC for Mac · Mac15,6 · 2026-11-30"
    let board = BoardName(tenant: "pow", repo: "cc-app")!
    let core = ScriptedPairingCore()

    func makeFlow(_ store: MemoryKeyStore) -> PairingFlow {
        PairingFlow(core: core, store: store, base: Self.base, label: { Self.label })
    }

    /// Asks for a code for pow/cc-app and waits until the flow shows it.
    func askForCode(_ flow: PairingFlow) async throws {
        flow.boardText = "pow/cc-app"
        flow.perform(.askForCode)
        try await waitUntil(flow) { if case .waiting = $0 { true } else { false } }
    }

    func paired(key: String, board: String = "pow/cc-app") -> Result<PairWait.Result, any Error> {
        let parts = board.split(separator: "/").map(String.init)
        return .success(PairWait.Result(pairing: "pairing-1", status: .paired, tenant: parts[0], repo: parts[1], key: key))
    }

    @Test func pairedIsSaidOnlyOnceTheKeyIsStoredAndTheCoreHasTheBoards() async throws {
        let store = MemoryKeyStore()
        let flow = makeFlow(store)
        var seen: [String] = []
        flow.onChange = {
            if case .paired = flow.phase {
                // Paired: the key is in the store, and the core was handed the boards.
                seen.append("paired, store \(store.values), core \(self.core.calls.last ?? "")")
            }
        }
        try await askForCode(flow)
        #expect(core.calls.first == "pair.start \(Self.label)")
        guard case .waiting(let shown, let code, _, let pairing, let label) = flow.phase else { return }
        #expect(shown == board && code == "KX7P-M3QH" && pairing == "pairing-1" && label == Self.label)
        #expect(flow.screen.code?.code == "KX7P-M3QH")

        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(board, typed: board, replaced: 0))
        #expect(store.values == ["pow/cc-app": "ccm_new"])
        #expect(seen == ["paired, store [\"pow/cc-app\": \"ccm_new\"], core boards.set"])
        #expect(!core.calls.contains { $0.hasPrefix("pair.revoke") })
    }

    @Test func theKeyIsStoredUnderTheBoardTheConsoleChose() async throws {
        let store = MemoryKeyStore()
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_other", board: "pow/commitcycle"))
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        let other = BoardName(tenant: "pow", repo: "commitcycle")!
        #expect(flow.phase == .paired(other, typed: board, replaced: 0))
        #expect(store.values == ["pow/commitcycle": "ccm_other"])
    }

    @Test func rePairingStoresTheNewKeyFirstThenRevokesTheOlderOne() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        let flow = makeFlow(store)
        var storeWhenRevoking: [String: String] = [:]
        flow.onChange = {
            if case .revokingOld = flow.phase { storeWhenRevoking = store.values }
        }
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(board, typed: board, replaced: 1))
        // The new key was in use before the older one was revoked; then the older one went.
        #expect(storeWhenRevoking == ["pow/cc-app": "ccm_new", "pow/cc-app#previous": "ccm_old"])
        #expect(store.values == ["pow/cc-app": "ccm_new"])
        #expect(core.calls.suffix(2) == ["boards.set", "pair.revoke ccm_old"])
    }

    @Test func anOlderKeyTheBoardDidNotRevokeIsKeptBesideTheNewOne() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        core.answerRevoke(
            of: "ccm_old", PairRevoke.Result(status: .failed, message: "dash.commitcycle.com answered 503, and nothing was sent again."))
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .oldKeyLive = $0 { true } else { false } }
        #expect(flow.phase == .oldKeyLive(board, typed: board, message: "dash.commitcycle.com answered 503, and nothing was sent again."))
        #expect(store.values == ["pow/cc-app": "ccm_new", "pow/cc-app#previous": "ccm_old"])
        #expect(flow.screen.notices.first?.title == "The older key still opens pow/cc-app.")

        // Offered again, the revoke goes through, and the older key goes.
        core.answerRevoke(of: "ccm_old", PairRevoke.Result(status: .revoked, tenant: "pow", repo: "cc-app"))
        flow.perform(.revokeOldKeys)
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(board, typed: board, replaced: 1))
        #expect(store.values == ["pow/cc-app": "ccm_new"])
    }

    @Test func aThirdPairingKeepsEveryKeyTheBoardStillHoldsOpen() async throws {
        let store = MemoryKeyStore([
            (KeyEntry(board: board, base: Self.base), "ccm_second"),
            (KeyEntry(board: board, generation: 1, base: Self.base), "ccm_first"),
        ])
        for key in ["ccm_first", "ccm_second"] {
            core.answerRevoke(of: key, PairRevoke.Result(status: .failed, message: "No answer."))
        }
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_third"))
        try await waitUntil(flow) { if case .oldKeyLive = $0 { true } else { false } }
        #expect(store.values == ["pow/cc-app": "ccm_third", "pow/cc-app#previous": "ccm_first", "pow/cc-app#previous-2": "ccm_second"])
    }

    @Test func aKeyTheStoreRefusesIsLostAndTheKeyInUseStays() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        store.refuseSaves(true)
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .lost = $0 { true } else { false } }
        #expect(flow.phase == .lost(board, .notStored("the store refused the key"), label: Self.label))
        #expect(store.values == ["pow/cc-app": "ccm_old"])
        #expect(!core.calls.contains { $0.hasPrefix("pair.revoke") })
    }

    @Test func a410IsShownWithTheBoardsWordsAndANewCodeIsOffered() async throws {
        let flow = makeFlow(MemoryKeyStore())
        try await askForCode(flow)
        core.endWait(.success(PairWait.Result(pairing: "pairing-1", status: .gone, message: "That pairing does not exist.")))
        try await waitUntil(flow) { if case .gone = $0 { true } else { false } }
        #expect(flow.phase == .gone(board, message: "That pairing does not exist."))
        #expect(flow.screen.actions.map(\.operation) == [.askForCode])
        #expect(flow.screen.actions.first?.enabled == true)
    }

    @Test(arguments: [
        PairWait.Result(pairing: "pairing-1", status: .lost, message: "That pairing was already collected."),
        nil,
    ])
    func aKeyThatNeverArrivedIsReportedWithTheMachineToRemove(_ outcome: PairWait.Result?) async throws {
        let flow = makeFlow(MemoryKeyStore())
        try await askForCode(flow)
        // Lost on the way, or with the core that held it.
        core.endWait(outcome.map { .success($0) } ?? .failure(CoreProcess.Failure.ended(status: 9)))
        try await waitUntil(flow) { if case .lost = $0 { true } else { false } }
        let loss: KeyLoss = outcome == nil ? .coreStopped : .answerLost("That pairing was already collected.")
        #expect(flow.phase == .lost(board, loss, label: Self.label))
        #expect(flow.screen.notices.first?.detail.contains("revoke") == true)
    }

    @Test func aCoreStartedAgainKnowsNoPairingAndTheKeyIsReportedLost() async throws {
        let flow = makeFlow(MemoryKeyStore())
        try await askForCode(flow)
        core.endWait(.failure(CoreProcess.Failure.refused(CoreError(code: .unknownPairing, message: "This core holds no pairing pairing-1."))))
        try await waitUntil(flow) { if case .lost = $0 { true } else { false } }
        #expect(flow.phase == .lost(board, .coreStopped, label: Self.label))
    }

    @Test func theWaitIsAskedAgainEachTimeItRunsOut() async throws {
        let store = MemoryKeyStore()
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(.failure(CoreProcess.Failure.refused(CoreError(code: .timeout, message: "pair.wait took longer than 30000 ms."))))
        core.endWait(.failure(CoreProcess.Failure.timedOut))
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(core.calls.filter { $0.hasPrefix("pair.wait") }.count == 3)
    }

    @Test func cancelStopsTheCoresWaitAndAKeyThatCameAnywayIsStillStored() async throws {
        let store = MemoryKeyStore()
        let flow = makeFlow(store)
        try await askForCode(flow)
        flow.perform(.cancelPairing)
        #expect(flow.phase == .empty)
        try await Task.sleep(for: .milliseconds(100))
        #expect(core.calls.contains("pair.cancel pairing-1"))
        #expect(flow.phase == .empty)

        // The board handed the key over just before the cancel: it is stored all the same.
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        flow.perform(.cancelPairing)
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(store.values == ["pow/cc-app": "ccm_new"])
    }

    @Test func noCodeFromTheBoardIsShownWithItsWords() async throws {
        core.answerStart(.success(PairStart.Result(status: .failed, message: "Too many attempts from here. Wait a minute and try again.")))
        let flow = makeFlow(MemoryKeyStore())
        flow.boardText = "pow/cc-app"
        flow.perform(.askForCode)
        try await waitUntil(flow) { if case .noCode = $0 { true } else { false } }
        #expect(flow.phase == .noCode(board, message: "Too many attempts from here. Wait a minute and try again."))

        core.answerStart(.failure(CoreSupervisor.Failure.failed("CC's core stopped (status 3).")))
        flow.perform(.askForCode)
        try await waitUntil(flow) { $0 == .noCode(board, message: "CC's core stopped (status 3).") }
    }

    @Test func aNameThatIsNotABoardsIsRefusedHereAndTheErrorGoesOnceItIsEdited() async throws {
        let flow = makeFlow(MemoryKeyStore())
        flow.boardText = "pow"
        flow.submit()
        #expect(flow.phase == .invalidBoard("pow"))
        #expect(core.calls.isEmpty)
        flow.boardText = "pow/"
        #expect(flow.phase == .empty)
        // Empty, there is nothing to ask for.
        flow.boardText = "  "
        flow.submit()
        #expect(flow.phase == .empty)
        #expect(core.calls.isEmpty)
    }

    @Test func withNoCoreNoCodeIsAskedFor() {
        let flow = makeFlow(MemoryKeyStore())
        flow.coreChanged(.notRunning("CC's core was stopped."))
        flow.boardText = "pow/cc-app"
        flow.submit()
        #expect(flow.phase == .empty)
        #expect(core.calls.isEmpty)
        flow.coreChanged(.running)
        #expect(flow.screen.actions.first?.enabled == true)
    }

    @Test func theConsoleLinkIsTheBoardsConnectAMachine() async throws {
        let flow = makeFlow(MemoryKeyStore())
        var opened: [URL] = []
        flow.openURL = { opened.append($0) }
        try await askForCode(flow)
        flow.perform(.openConsole)
        #expect(opened.map(\.absoluteString) == ["https://dash.commitcycle.com/settings?board=pow/cc-app#connect"])
    }

    // MARK: - Unpair

    @Test(arguments: [PairRevoke.Result.Status.revoked, .notHeld])
    func unpairDeletesTheKeyOnceTheBoardAnswered200Or401(_ status: PairRevoke.Result.Status) async throws {
        let store = MemoryKeyStore([
            (KeyEntry(board: board, base: Self.base), "ccm_current"),
            (KeyEntry(board: BoardName(tenant: "pow", repo: "commitcycle")!, base: Self.base), "ccm_other"),
        ])
        core.answerRevoke(of: "ccm_current", PairRevoke.Result(status: status, message: status == .notHeld ? "Not held." : nil))
        let flow = makeFlow(store)
        var changes = 0
        flow.keysChanged = { changes += 1 }
        flow.showUnpair(board)
        #expect(flow.phase == .confirmUnpair(board))
        #expect(core.calls.isEmpty)
        flow.perform(.unpair)
        try await waitUntil(flow) { $0 == .unpaired(board) }
        #expect(store.values == ["pow/commitcycle": "ccm_other"])
        #expect(core.calls == ["pair.revoke ccm_current", "boards.set"])
        #expect(changes == 1)
    }

    @Test func unpairKeepsTheKeyWithTheReasonOnAnyOtherAnswer() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_current")])
        core.answerRevoke(
            of: "ccm_current", PairRevoke.Result(status: .failed, message: "dash.commitcycle.com answered 503, and nothing was sent again."))
        let flow = makeFlow(store)
        flow.showUnpair(board)
        flow.perform(.unpair)
        try await waitUntil(flow) { if case .unpairFailed = $0 { true } else { false } }
        #expect(flow.phase == .unpairFailed(board, message: "dash.commitcycle.com answered 503, and nothing was sent again."))
        #expect(store.values == ["pow/cc-app": "ccm_current"])

        // Unpair is offered again, and this time the board answers.
        core.answerRevoke(of: "ccm_current", PairRevoke.Result(status: .revoked))
        flow.perform(.unpair)
        try await waitUntil(flow) { $0 == .unpaired(board) }
        #expect(store.values.isEmpty)
    }

    @Test func unpairRevokesTheOlderKeysTooAndKeepsEachTheBoardDidNotRevoke() async throws {
        let store = MemoryKeyStore([
            (KeyEntry(board: board, base: Self.base), "ccm_current"),
            (KeyEntry(board: board, generation: 1, base: Self.base), "ccm_old"),
        ])
        core.answerRevoke(of: "ccm_old", PairRevoke.Result(status: .failed, message: "No answer."))
        let flow = makeFlow(store)
        flow.showUnpair(board)
        flow.perform(.unpair)
        try await waitUntil(flow) { if case .unpairFailed = $0 { true } else { false } }
        #expect(core.calls == ["pair.revoke ccm_current", "pair.revoke ccm_old", "boards.set"])
        #expect(store.values == ["pow/cc-app#previous": "ccm_old"])
    }

    @Test func cancelLeavesTheKeyWhereItIs() {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_current")])
        let flow = makeFlow(store)
        var closed = false
        flow.close = { closed = true }
        flow.showUnpair(board)
        flow.perform(.keepPaired)
        #expect(closed)
        #expect(flow.phase == .empty)
        #expect(store.values == ["pow/cc-app": "ccm_current"])
        #expect(core.calls.isEmpty)
    }
}

/// What the core is handed of the keys a store holds.
@Suite struct PairedBoardsTests {
    @Test func theCoreGetsEachBoardsKeyInUseAndNeverAnOlderOne() throws {
        let cc = BoardName(tenant: "pow", repo: "cc-app")!
        let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!
        let store = MemoryKeyStore([
            (KeyEntry(board: commitcycle, base: "https://dash.commitcycle.com"), "ccm_b"),
            (KeyEntry(board: cc, base: "https://dash.commitcycle.com"), "ccm_a"),
            (KeyEntry(board: cc, generation: 1, base: "https://dash.commitcycle.com"), "ccm_old"),
        ])
        let boards = PairedBoards.credentials(in: store)
        #expect(boards.map { "\($0.tenant)/\($0.repo) \($0.key)" } == ["pow/cc-app ccm_a", "pow/commitcycle ccm_b"])
        #expect(PairedBoards.boards(in: store) == [cc, commitcycle])
    }
}
