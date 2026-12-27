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

        // Offered again, the revoke goes through, and the older key goes. The core took the
        // boards with the new key: they are not handed to it again.
        core.answerRevoke(of: "ccm_old", PairRevoke.Result(status: .revoked, tenant: "pow", repo: "cc-app"))
        flow.perform(.revokeOldKeys)
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(board, typed: board, replaced: 1))
        #expect(store.values == ["pow/cc-app": "ccm_new"])
        #expect(core.calls.filter { $0 == "boards.set" }.count == 1)
    }

    /// boards.set failed as the new key was stored, and the board did not revoke the older
    /// key: the view says the core does not read the board with the new key. Revoke the
    /// older key hands the core the boards first, then revokes, and says what is true of the
    /// core: Paired, or Paired with why the core still did not take them.
    @Test(arguments: [false, true])
    func revokeTheOlderKeyAgainHandsTheCoreTheBoardsFirst(_ refusedAgain: Bool) async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        let noAnswer = "dash.commitcycle.com answered 503, and nothing was sent again."
        core.answerRevoke(of: "ccm_old", PairRevoke.Result(status: .failed, message: noAnswer))
        let refusal = "$.params.boards[1] names pow/cc-app twice."
        core.refuseBoardsSet(CoreProcess.Failure.refused(CoreError(code: .invalidParams, message: refusal)))
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .oldKeyLive = $0 { true } else { false } }
        #expect(flow.phase == .oldKeyLive(board, typed: board, message: noAnswer, unread: refusal))
        let live = try #require(flow.screen.notices.first)
        #expect(live.detail.hasPrefix("The new key is in this Mac's Keychain, but CC does not read the board with it yet: \(refusal)"))
        #expect(!live.detail.contains("This Mac reads the board"))

        if !refusedAgain { core.refuseBoardsSet(nil) }
        core.answerRevoke(of: "ccm_old", PairRevoke.Result(status: .revoked, tenant: "pow", repo: "cc-app"))
        flow.perform(.revokeOldKeys)
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        // The boards first, then the revoke: the core never holds a key the board revoked.
        #expect(core.calls.suffix(4) == ["boards.set", "pair.revoke ccm_old", "boards.set", "pair.revoke ccm_old"])
        #expect(store.values == ["pow/cc-app": "ccm_new"])
        let paired = try #require(flow.screen.notices.first)
        if refusedAgain {
            #expect(flow.phase == .paired(board, typed: board, replaced: 1, unread: refusal))
            #expect(paired.tone == .warning)
            #expect(!paired.detail.contains("CC reads the board with it"))
        } else {
            #expect(flow.phase == .paired(board, typed: board, replaced: 1))
            #expect(paired.tone == .success)
            #expect(paired.detail.hasPrefix("Its key is in this Mac's Keychain, and CC reads the board with it."))
        }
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

    @Test func theStudioIsToldOfANewKeyOnceItIsStoredAndBeforeTheCoreIsHandedIt() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        let flow = makeFlow(store)
        let core = core
        var told: [BoardName] = []
        var storedThen: [String: String] = [:]
        var callsThen: [String] = []
        flow.keyStored = { board in
            told.append(board)
            storedThen = store.values
            callsThen = core.calls
        }
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(told == [board])
        #expect(storedThen["pow/cc-app"] == "ccm_new")
        #expect(!callsThen.contains("boards.set"))
        #expect(core.calls.contains("boards.set"))

        // A key the store refuses is not one the Studio hears of.
        let refusing = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_new")])
        refusing.refuseSaves(true)
        let lost = makeFlow(refusing)
        var heard = 0
        lost.keyStored = { _ in heard += 1 }
        try await askForCode(lost)
        core.endWait(paired(key: "ccm_newer"))
        try await waitUntil(lost) { if case .lost = $0 { true } else { false } }
        #expect(heard == 0)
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
        // Cancel is busy until the core says the pairing ended canceled; then the field is back.
        guard case .canceling(_, _, _, let pairing, _) = flow.phase else {
            Issue.record("Cancel left \(flow.phase)")
            return
        }
        #expect(pairing == "pairing-1")
        try await waitUntil(flow) { $0 == .empty }
        #expect(core.calls.contains("pair.cancel pairing-1"))
        // A fixed wait, for nothing to happen in it: the field stays.
        try await Task.sleep(for: .milliseconds(100))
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

    /// CC-41: Confirm the code proposes the code's confirmation, with this Mac's service, to the
    /// Studio's confirmation sheet; signed out, the view offers no such button, and nothing is
    /// proposed.
    @Test func confirmTheCodeProposesItsConfirmationOnlySignedIn() async throws {
        let flow = makeFlow(MemoryKeyStore())
        var proposed: [ProposedWrite] = []
        flow.confirmCode = { proposed.append($0) }
        try await askForCode(flow)
        guard case .waiting(_, let code, _, _, _) = flow.phase else {
            Issue.record("no code: \(flow.phase)")
            return
        }
        flow.perform(.confirmCode)
        #expect(proposed.isEmpty)
        #expect(!flow.screen.actions.contains { $0.operation == .confirmCode })
        let person = SignedInPerson(
            base: "https://dash.commitcycle.com", email: "owner@example.com", memberships: [.init(organization: "pow", isOwner: true)],
            signedInAt: Date())
        flow.signedIn = person
        flow.perform(.confirmCode)
        #expect(
            proposed == [
                ProposedWrite(
                    board: board, admin: .approveCode(code, base: "https://dash.commitcycle.com"),
                    decider: .person(email: "owner@example.com", ownsOrganization: true))
            ])
        #expect(proposed.first?.authenticationReason.hasSuffix(" as owner@example.com") == true)
        #expect(proposed.first?.params?.action == .pairApprove)
        #expect(proposed.first?.params?.admin?.code == code)
        #expect(proposed.first?.params?.admin?.base == "https://dash.commitcycle.com")
        // The code stays shown: the key comes as the board hands it over.
        #expect(flow.screen.code?.code == code)
    }

    /// CC-41: a lost key's Open Machines opens the board's machines in the Studio.
    @Test func openMachinesOpensTheBoardsMachines() async throws {
        let flow = makeFlow(MemoryKeyStore())
        var opened: [Place] = []
        flow.open = { opened.append($0) }
        try await askForCode(flow)
        core.endWait(.success(lost("That pairing was already collected.", unconfirmed: false)))
        try await waitUntil(flow) { if case .lost = $0 { true } else { false } }
        flow.perform(.openMachines)
        #expect(opened == [.machines(board)])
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

    // MARK: - Cancel while the key may be on its way

    func lost(_ message: String, unconfirmed: Bool? = nil) -> PairWait.Result {
        PairWait.Result(pairing: "pairing-1", status: .lost, message: message, unconfirmed: unconfirmed)
    }

    @Test func cancelWhileThePollThatCarriesTheKeyIsOnItsWayStoresTheKey() async throws {
        let store = MemoryKeyStore()
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.cancelFindsAPollThatBrings(PairWait.Result(pairing: "pairing-1", status: .paired, tenant: "pow", repo: "cc-app", key: "ccm_new"))
        flow.perform(.cancelPairing)
        // Cancel is busy, and pressed again it does nothing, until the core answers.
        #expect(flow.screen.actions.map { "\($0.operation) \($0.label) busy \($0.busy)" } == ["cancelPairing Canceling… busy true"])
        #expect(flow.screen.code == nil)
        // The first press's pair.cancel reaches the core, which holds its answer. Waited for under
        // a deadline: a loaded machine took longer than the fixed wait below to send it (CC-71).
        try await until { core.calls.contains("pair.cancel pairing-1") }
        flow.perform(.cancelPairing)
        // A fixed wait, for nothing to happen in it: the second press asks nothing.
        try await Task.sleep(for: .milliseconds(100))
        guard case .canceling = flow.phase else {
            Issue.record("Cancel left \(flow.phase)")
            return
        }
        #expect(core.calls.filter { $0.hasPrefix("pair.cancel") } == ["pair.cancel pairing-1"])

        // The poll brought the key: it is stored, and the view says Paired.
        core.letGo("pair.cancel")
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(board, typed: board, replaced: 0))
        #expect(store.values == ["pow/cc-app": "ccm_new"])
    }

    @Test(arguments: [nil, true])
    func aLostAnswerAfterCancelIsShownWithTheMachineToRemove(_ unconfirmed: Bool?) async throws {
        let store = MemoryKeyStore()
        let flow = makeFlow(store)
        try await askForCode(flow)
        let message =
            unconfirmed == true
            ? "A poll of dash.commitcycle.com got no answer the core could read, so the board may have made a key that never arrived. Then the pairing was canceled."
            : "That pairing was already collected."
        core.cancelFindsAPollThatBrings(lost(message, unconfirmed: unconfirmed))
        flow.perform(.cancelPairing)
        core.letGo("pair.cancel")
        try await waitUntil(flow) { if case .lost = $0 { true } else { false } }
        let loss: KeyLoss = unconfirmed == true ? .unconfirmed(message) : .answerLost(message)
        #expect(flow.phase == .lost(board, loss, label: Self.label))
        #expect(flow.screen.notices.first?.detail.contains("“\(Self.label)”") == true)
        // It stays until the person acts on it: Cancel's answer does not take it away. A
        // fixed wait, for nothing to happen in it.
        try await Task.sleep(for: .milliseconds(100))
        #expect(flow.phase == .lost(board, loss, label: Self.label))
    }

    @Test func aLostAnswerTheBoardNeverConfirmedNamesTheMachineToRemoveIfListed() async throws {
        let flow = makeFlow(MemoryKeyStore())
        try await askForCode(flow)
        let message = "A poll of dash.commitcycle.com got no answer the core could read, so the board may have made a key that never arrived. Then the code expired before the board said whether it had."
        core.endWait(.success(lost(message, unconfirmed: true)))
        try await waitUntil(flow) { if case .lost = $0 { true } else { false } }
        #expect(flow.phase == .lost(board, .unconfirmed(message), label: Self.label))
        let detail = try #require(flow.screen.notices.first?.detail)
        #expect(detail.hasSuffix("If Machines lists “\(Self.label)” for pow/cc-app, revoke it there, then ask for a new code."))
    }

    // MARK: - One piece of work at a time

    /// The menu's Pair a board… and Unpair… while work is under way: the view stays as it
    /// stands, and nothing is canceled or revoked.
    @Test func theMenuLeavesWorkUnderWayAsItStands() async throws {
        let other = BoardName(tenant: "pow", repo: "commitcycle")!
        let store = MemoryKeyStore([
            (KeyEntry(board: board, base: Self.base), "ccm_old"), (KeyEntry(board: other, base: Self.base), "ccm_other"),
        ])
        let flow = makeFlow(store)
        func menuLeavesItAlone(_ name: String) {
            let before = flow.phase
            flow.showPairing()
            #expect(flow.phase == before, "Pair a board… during \(name)")
            flow.showUnpair(other)
            #expect(flow.phase == before, "Unpair… during \(name)")
        }

        // The code is shown.
        try await askForCode(flow)
        menuLeavesItAlone("the code")
        #expect(!core.calls.contains { $0.hasPrefix("pair.cancel") })

        // Cancel is on its way.
        core.cancelFindsAPollThatBrings(PairWait.Result(pairing: "pairing-1", status: .paired, tenant: "pow", repo: "cc-app", key: "ccm_new"))
        flow.perform(.cancelPairing)
        menuLeavesItAlone("Canceling")

        // The key is being stored: boards.set is held.
        core.hold("boards.set")
        core.hold("pair.revoke")
        core.letGo("pair.cancel")
        try await waitUntil(flow) { if case .storing = $0 { true } else { false } }
        menuLeavesItAlone("Storing")

        // The older key is being revoked.
        core.letGo("boards.set")
        try await waitUntil(flow) { if case .revokingOld = $0 { true } else { false } }
        menuLeavesItAlone("Revoking")
        core.letGo("pair.revoke")
        try await waitUntil(flow) { $0 == .paired(board, typed: board, replaced: 1) }

        // Another board is being unpaired.
        core.hold("pair.revoke")
        flow.showUnpair(other)
        flow.perform(.unpair)
        #expect(flow.phase == .unpairing(other))
        menuLeavesItAlone("Unpairing")
        core.letGo("pair.revoke")
        try await waitUntil(flow) { $0 == .unpaired(other) }
        #expect(store.values == ["pow/cc-app": "ccm_new"])
    }

    /// Unpair… while the key is stored and boards.set waits, as on a Keychain prompt: refused,
    /// and the view's Paired is true of the Keychain.
    @Test func unpairWhileTheKeyIsStoredIsRefusedAndPairedIsTrue() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.hold("boards.set")
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { _ in store.values["pow/cc-app"] == "ccm_new" }
        #expect(flow.phase == .storing(board, typed: board))
        #expect(flow.screen.progress == "Storing the key from pow/cc-app in this Mac's Keychain…")
        flow.showUnpair(board)
        flow.perform(.unpair)
        #expect(flow.phase == .storing(board, typed: board))
        core.letGo("boards.set")
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(board, typed: board, replaced: 1))
        #expect(store.values == ["pow/cc-app": "ccm_new"])
        #expect(core.calls.filter { $0.hasPrefix("pair.revoke") } == ["pair.revoke ccm_old"])
    }

    @Test func revokeTheOlderKeyPressedTwiceRevokesOnce() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        core.answerRevoke(of: "ccm_old", PairRevoke.Result(status: .failed, message: "No answer."))
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .oldKeyLive = $0 { true } else { false } }
        flow.perform(.revokeOldKeys)
        flow.perform(.revokeOldKeys)
        try await waitUntil(flow) { if case .oldKeyLive = $0 { true } else { false } }
        #expect(core.calls.filter { $0 == "pair.revoke ccm_old" }.count == 2)
    }

    /// pow/cc-app paired again, its older key in `store`: Return closes the window while the
    /// older key is revoked, and the board does not revoke it.
    func olderKeyStillLive(_ store: MemoryKeyStore) async throws -> PairingFlow {
        core.answerRevoke(of: "ccm_old", PairRevoke.Result(status: .failed, message: "dash.commitcycle.com did not answer within 10 s, and nothing was sent again."))
        let flow = makeFlow(store)
        var closes = 0
        flow.close = { closes += 1 }
        try await askForCode(flow)
        core.hold("pair.revoke")
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .revokingOld = $0 { true } else { false } }
        flow.perform(.close)
        #expect(closes == 1)
        core.letGo("pair.revoke")
        try await waitUntil(flow) { if case .oldKeyLive = $0 { true } else { false } }
        #expect(flow.screen.notices.first?.title == "The older key still opens pow/cc-app.")
        return flow
    }

    /// A pairing of pow/cc-app whose answer carrying the key was lost.
    func lostKey(_ store: MemoryKeyStore) async throws -> PairingFlow {
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(.success(lost("That pairing was already collected.")))
        try await waitUntil(flow) { if case .lost = $0 { true } else { false } }
        return flow
    }

    /// The menu's Pair a board… keeps what the person still has to act on: an older key the
    /// board did not revoke, and a key the board may have made that never arrived.
    @Test func pairABoardKeepsAnOlderKeyStillLiveAndALostKey() async throws {
        let flow = try await olderKeyStillLive(MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")]))
        let live = flow.phase
        flow.showPairing()
        #expect(flow.phase == live)

        // A lost key, likewise.
        let lostFlow = try await lostKey(MemoryKeyStore())
        let lost = lostFlow.phase
        lostFlow.showPairing()
        #expect(lostFlow.phase == lost)
    }

    /// CC-75: a sheet's offer to pair the board it made opens Pair a board with the board typed
    /// in, and asks for nothing: the person asks for a code. It keeps what the person still has
    /// to act on, as the menu's Pair a board… does.
    @Test func aSheetsOfferTypesTheBoardInAndAsksForNothing() async throws {
        let made = BoardName(tenant: "acme-labs", repo: "web")!
        let flow = makeFlow(MemoryKeyStore())
        flow.showPairing(made)
        #expect(flow.phase == .empty)
        #expect(flow.boardText == "acme-labs/web")
        #expect(core.calls.isEmpty)

        let live = try await olderKeyStillLive(MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")]))
        let phase = live.phase
        let typed = live.boardText
        live.showPairing(made)
        #expect(live.phase == phase)
        #expect(live.boardText == typed)
    }

    /// The menu's Unpair… for another board keeps them too, and unpairs nothing: the older
    /// key stays in the Keychain, and so does the notice that says so.
    @Test func unpairForAnotherBoardKeepsAnOlderKeyStillLiveAndALostKey() async throws {
        let other = BoardName(tenant: "pow", repo: "commitcycle")!
        let store = MemoryKeyStore([
            (KeyEntry(board: board, base: Self.base), "ccm_old"), (KeyEntry(board: other, base: Self.base), "ccm_other"),
        ])
        let flow = try await olderKeyStillLive(store)
        let live = flow.phase
        flow.showUnpair(other)
        #expect(flow.phase == live)
        // Unpair and Cancel are not offered: pressed, they do nothing.
        flow.perform(.unpair)
        flow.perform(.keepPaired)
        flow.showPairing()
        #expect(flow.phase == live)
        #expect(store.values == ["pow/cc-app": "ccm_new", "pow/cc-app#previous": "ccm_old", "pow/commitcycle": "ccm_other"])
        #expect(!core.calls.contains("pair.revoke ccm_other"))

        // A lost key, likewise.
        let lostStore = MemoryKeyStore([(KeyEntry(board: other, base: Self.base), "ccm_other")])
        let lostFlow = try await lostKey(lostStore)
        let lost = lostFlow.phase
        lostFlow.showUnpair(other)
        #expect(lostFlow.phase == lost)
        lostFlow.perform(.unpair)
        lostFlow.perform(.keepPaired)
        lostFlow.showPairing()
        #expect(lostFlow.phase == lost)
        #expect(lostStore.values == ["pow/commitcycle": "ccm_other"])
        #expect(!core.calls.contains("pair.revoke ccm_other"))
    }

    /// Neither view has a field: Pair another board takes the notice away and brings the
    /// field back, empty. The older key stays in the Keychain, and another board is paired.
    @Test func pairAnotherBoardLeavesALostKeyOrAnOlderKeyStillLive() async throws {
        let lostFlow = try await lostKey(MemoryKeyStore())
        #expect(lostFlow.screen.field == nil)
        lostFlow.perform(.pairAnother)
        #expect(lostFlow.phase == .empty && lostFlow.boardText.isEmpty)
        #expect(lostFlow.screen.field?.isEnabled == true)

        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        let flow = try await olderKeyStillLive(store)
        #expect(flow.screen.field == nil)
        flow.perform(.pairAnother)
        #expect(flow.phase == .empty && flow.boardText.isEmpty)
        let other = BoardName(tenant: "pow", repo: "commitcycle")!
        flow.boardText = "pow/commitcycle"
        flow.submit()
        try await waitUntil(flow) { if case .waiting(other, _, _, _, _) = $0 { true } else { false } }
        core.endWait(paired(key: "ccm_other", board: "pow/commitcycle"))
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(other, typed: other, replaced: 0))
        #expect(store.values == ["pow/cc-app": "ccm_new", "pow/cc-app#previous": "ccm_old", "pow/commitcycle": "ccm_other"])
    }

    // MARK: - A store that cannot list its keys

    @Test func aStoreThatCannotListKeepsNoNewKeyAndOverwritesNone() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        let flow = makeFlow(store)
        try await askForCode(flow)
        store.failListings([1])
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .lost = $0 { true } else { false } }
        let reason = "The Keychain did not list the keys it holds: The Keychain answered -25308: User interaction is not allowed."
        #expect(flow.phase == .lost(board, .notStored(reason), label: Self.label))
        #expect(flow.screen.notices.first?.title == "This Mac did not keep the key.")
        #expect(flow.screen.notices.first?.detail.hasPrefix("\(reason) The key still opens pow/cc-app:") == true)
        #expect(store.values == ["pow/cc-app": "ccm_old"])
        #expect(!core.calls.contains("boards.set") && !core.calls.contains { $0.hasPrefix("pair.revoke") })
    }

    /// keep() lists the store once: the older keys it revokes are those it listed and the
    /// one it moved aside, whatever a later listing says.
    @Test func theOlderKeysRevokedAreTheOnesListedBeforeTheNewKeyWasStored() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        let flow = makeFlow(store)
        try await askForCode(flow)
        store.failListings([2, 3])
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(board, typed: board, replaced: 1))
        #expect(store.values == ["pow/cc-app": "ccm_new"])
        #expect(core.calls.filter { $0.hasPrefix("pair.revoke") } == ["pair.revoke ccm_old"])
    }

    @Test func aStoreThatCannotListAsksForNoCode() {
        let store = MemoryKeyStore()
        let flow = makeFlow(store)
        flow.boardText = "pow/cc-app"
        store.failListings([1])
        flow.perform(.askForCode)
        #expect(flow.phase == .noCode(board, message: "The Keychain did not list this Mac's keys: The Keychain answered -25308: User interaction is not allowed."))
        #expect(core.calls.isEmpty)
    }

    @Test func aStoreThatCannotListUnpairsNothingAndSaysSo() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_current")])
        let flow = makeFlow(store)
        flow.showUnpair(board)
        store.failListings([1])
        flow.perform(.unpair)
        #expect(
            flow.phase
                == .unpairFailed(
                    board, message: "The Keychain did not list this Mac's keys, so nothing was revoked: The Keychain answered -25308: User interaction is not allowed."))
        #expect(flow.screen.notices.first?.title == "pow/cc-app is still paired.")
        #expect(store.values == ["pow/cc-app": "ccm_current"])
        #expect(core.calls.isEmpty)
    }

    @Test func aStoreThatCannotListRevokesNoOlderKeyAndSaysSo() async throws {
        let store = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_old")])
        core.answerRevoke(of: "ccm_old", PairRevoke.Result(status: .failed, message: "No answer."))
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .oldKeyLive = $0 { true } else { false } }
        store.failListings([1])
        flow.perform(.revokeOldKeys)
        let message = "The Keychain did not list this Mac's keys, so nothing was revoked: The Keychain answered -25308: User interaction is not allowed."
        #expect(flow.phase == .oldKeyLive(board, typed: board, message: message))
        #expect(core.calls.filter { $0.hasPrefix("pair.revoke") } == ["pair.revoke ccm_old"])
        #expect(store.values == ["pow/cc-app": "ccm_new", "pow/cc-app#previous": "ccm_old"])
    }

    // MARK: - The most boards CC reads

    /// Keys in use for 20 boards, pow/cc-app among them when `withThisOne`.
    func twentyBoards(withThisOne: Bool) -> MemoryKeyStore {
        var keys: [(KeyEntry, String)] = withThisOne ? [(KeyEntry(board: board, base: Self.base), "ccm_cc_app_key")] : []
        for index in keys.count..<PairingPhase.maxBoards {
            keys.append((KeyEntry(board: BoardName(tenant: "pow", repo: "board-\(index)")!, base: Self.base), "ccm_board_\(index)_key"))
        }
        return MemoryKeyStore(keys)
    }

    @Test func aTwentyFirstBoardIsRefusedBeforeACodeIsAskedFor() throws {
        let flow = makeFlow(twentyBoards(withThisOne: false))
        flow.boardText = "pow/cc-app"
        flow.perform(.askForCode)
        #expect(flow.phase == .boardLimit(board))
        #expect(core.calls.isEmpty)
        let notice = try #require(flow.screen.notices.first)
        #expect(notice.title == "This Mac holds keys for 20 boards.")
        #expect(notice.detail == "That is the most CC reads: unpair one in CC's menu, then ask for a code for pow/cc-app.")
        #expect(flow.screen.field?.isEnabled == true)
    }

    @Test func aBoardHeldAlreadyIsPairedAgainWithTwentyBoards() async throws {
        let store = twentyBoards(withThisOne: true)
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(board, typed: board, replaced: 1))
        #expect(store.values.count == 20 && store.values["pow/cc-app"] == "ccm_new")
    }

    /// The console can pair another board than the one typed: past the 20, its key is not kept.
    @Test func aTwentyFirstBoardTheConsoleChoseIsNotKept() async throws {
        let store = twentyBoards(withThisOne: true)
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new", board: "pow/website"))
        try await waitUntil(flow) { if case .lost = $0 { true } else { false } }
        let website = BoardName(tenant: "pow", repo: "website")!
        let reason = "This Mac holds keys for 20 boards, the most CC reads: unpair one in CC's menu first."
        #expect(flow.phase == .lost(website, .notStored(reason), label: Self.label))
        #expect(flow.screen.notices.first?.detail.contains("revoke “\(Self.label)”") == true)
        #expect(store.values.count == 20 && store.values["pow/website"] == nil)
        #expect(!core.calls.contains("boards.set"))
    }

    /// boards.set refused: the view says Paired with the core's words, never that CC reads it.
    @Test func aBoardsSetTheCoreRefusedIsShownWithItsWords() async throws {
        core.refuseBoardsSet(CoreProcess.Failure.refused(CoreError(code: .invalidParams, message: "$.params.boards has more than 20 items.")))
        let store = MemoryKeyStore()
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(flow.phase == .paired(board, typed: board, replaced: 0, unread: "$.params.boards has more than 20 items."))
        let notice = try #require(flow.screen.notices.first)
        #expect(notice.tone == .warning)
        #expect(!notice.detail.contains("CC reads the board with it"))
        #expect(notice.detail.contains("$.params.boards has more than 20 items."))
        #expect(store.values == ["pow/cc-app": "ccm_new"])
    }

    // MARK: - A name the app never writes

    /// An item named for the highest place among a board's older keys: no place is left
    /// for the key the new one replaces, and nothing overflows.
    @Test func noPlaceLeftForAnOlderKeyKeepsNoNewKey() async throws {
        let store = MemoryKeyStore([
            (KeyEntry(board: board, base: Self.base), "ccm_current"),
            (KeyEntry(board: board, generation: KeyEntry.maxGeneration, base: Self.base), "ccm_odd"),
        ])
        #expect(KeyEntry(account: "pow/cc-app#previous-9223372036854775807", base: Self.base) == nil)
        let flow = makeFlow(store)
        try await askForCode(flow)
        core.endWait(paired(key: "ccm_new"))
        try await waitUntil(flow) { if case .lost = $0 { true } else { false } }
        #expect(
            flow.phase
                == .lost(board, .notStored("This Mac holds too many older keys for pow/cc-app: unpair the board in CC's menu first."), label: Self.label))
        #expect(store.values == ["pow/cc-app": "ccm_current", "pow/cc-app#previous-1000": "ccm_odd"])
    }
}

/// What the core is handed of the keys a store holds.
@Suite struct PairedBoardsTests {
    let base = "https://dash.commitcycle.com"

    @Test func theCoreGetsEachBoardsKeyInUseAndNeverAnOlderOne() throws {
        let cc = BoardName(tenant: "pow", repo: "cc-app")!
        let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!
        let store = MemoryKeyStore([
            (KeyEntry(board: commitcycle, base: base), "ccm_bbbbbbbb"),
            (KeyEntry(board: cc, base: base), "ccm_aaaaaaaa"),
            (KeyEntry(board: cc, generation: 1, base: base), "ccm_old"),
        ])
        let boards = try PairedBoards.credentials(in: store)
        #expect(boards.map { "\($0.tenant)/\($0.repo) \($0.key)" } == ["pow/cc-app ccm_aaaaaaaa", "pow/commitcycle ccm_bbbbbbbb"])
        #expect(PairedBoards.boards(in: store) == [cc, commitcycle])
    }

    /// The Studio lists the boards the core is handed a key for: never one with only an
    /// older key, and each once, as a store that lists a board twice would have it twice.
    @Test func theStudioListsEachBoardWithAKeyInUseOnce() {
        let cc = BoardName(tenant: "pow", repo: "cc-app")!
        let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!
        let older = BoardName(tenant: "pow", repo: "older")!
        let keys = MemoryKeyStore([
            (KeyEntry(board: commitcycle, base: base), "ccm_bbbbbbbb"),
            (KeyEntry(board: cc, base: base), "ccm_aaaaaaaa"),
            (KeyEntry(board: cc, generation: 1, base: base), "ccm_old"),
            (KeyEntry(board: older, generation: 1, base: base), "ccm_older"),
        ])
        #expect(PairedBoards.inUse(in: keys) == [cc, commitcycle])
        #expect(PairedBoards.inUse(in: TwiceListedKeyStore(keys, twice: cc)) == [cc, commitcycle])
        #expect(PairedBoards.boards(in: keys) == [cc, commitcycle, older])
    }

    /// The core refuses all of boards.set for one entry it cannot take: such an entry is
    /// left out, and named, and the others are handed over.
    @Test func anEntryTheCoreWouldRefuseIsLeftOutAndNamed() throws {
        func board(_ repo: String) -> BoardName { BoardName(tenant: "pow", repo: repo)! }
        let key = "ccm_" + String(repeating: "a", count: 32)
        let store = MemoryKeyStore([
            (KeyEntry(board: board("cc-app"), base: base), key),
            (KeyEntry(board: board("loopback"), base: "http://127.0.0.1:4100"), key),
            (KeyEntry(board: board("no-address"), base: ""), key),
            (KeyEntry(board: board("in-clear"), base: "http://dash.commitcycle.com"), key),
            (KeyEntry(board: board("with-a-path"), base: "https://dash.commitcycle.com/v1"), key),
            (KeyEntry(board: board("with-a-user"), base: "https://me@dash.commitcycle.com"), key),
            (KeyEntry(board: board("with-a-query"), base: "https://dash.commitcycle.com?x=1"), key),
            (KeyEntry(board: board("bad-port"), base: "https://dash.commitcycle.com:99999"), key),
            (KeyEntry(board: board("long-address"), base: "https://" + String(repeating: "d", count: 200) + ".com"), key),
            (KeyEntry(board: board("odd-host"), base: "https://dash<commitcycle.com"), key),
            (KeyEntry(board: board("number-last"), base: "https://dash.commitcycle.123"), key),
            (KeyEntry(board: board("past-255"), base: "https://10.0.0.999"), key),
            (KeyEntry(board: board("bad-punycode"), base: "https://xn--a.commitcycle.com"), key),
            (KeyEntry(board: board("short-key"), base: base), "ccm_abc"),
            (KeyEntry(board: board("not-a-key"), base: base), "a pasted note, not a key"),
        ])
        let skipped = Skips()
        let boards = try PairedBoards.credentials(in: store) { entry, _ in skipped.add(entry.board.repo) }
        #expect(boards.map(\.repo) == ["cc-app", "loopback"])
        #expect(skipped.all.sorted() == [
            "bad-port", "bad-punycode", "in-clear", "long-address", "no-address", "not-a-key", "number-last", "odd-host",
            "past-255", "short-key", "with-a-path", "with-a-query", "with-a-user",
        ])
    }

    /// A Keychain whose search list holds a board's item in two keychains lists it twice:
    /// the core, which refuses a list that names a board twice, is handed it once.
    @Test func aBoardTheStoreListsTwiceIsHandedOverOnceAndNamed() throws {
        let cc = BoardName(tenant: "pow", repo: "cc-app")!
        let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!
        let store = TwiceListedKeyStore(
            MemoryKeyStore([(KeyEntry(board: cc, base: base), "ccm_aaaaaaaa"), (KeyEntry(board: commitcycle, base: base), "ccm_bbbbbbbb")]),
            twice: cc)
        #expect(try store.entries().map(\.account) == ["pow/cc-app", "pow/commitcycle", "pow/cc-app"])
        let skipped = Skips()
        let boards = try PairedBoards.credentials(in: store) { entry, why in skipped.add("\(entry.account): \(why)") }
        #expect(boards.map { "\($0.tenant)/\($0.repo) \($0.key)" } == ["pow/cc-app ccm_aaaaaaaa", "pow/commitcycle ccm_bbbbbbbb"])
        #expect(skipped.all == ["pow/cc-app: the store lists the board twice"])
    }

    @Test func theCoreGetsAtMostTheBoardsItReads() throws {
        var keys: [(KeyEntry, String)] = []
        for index in 0..<(PairingPhase.maxBoards + 2) {
            let board = BoardName(tenant: "pow", repo: String(format: "board-%02d", index))!
            keys.append((KeyEntry(board: board, base: base), "ccm_" + String(format: "%032x", index)))
        }
        let skipped = Skips()
        let boards = try PairedBoards.credentials(in: MemoryKeyStore(keys)) { entry, _ in skipped.add(entry.board.repo) }
        #expect(boards.count == PairingPhase.maxBoards)
        #expect(skipped.all == ["board-20", "board-21"])
    }

    /// A list made from a store that could not list its keys would drop every board.
    @Test func aStoreThatCannotListGivesNoListAtAll() throws {
        let store = MemoryKeyStore([(KeyEntry(board: BoardName(tenant: "pow", repo: "cc-app")!, base: base), "ccm_aaaaaaaa")])
        store.failListings([1])
        #expect(throws: MemoryKeyStore.ListingFailed.self) { try PairedBoards.credentials(in: store) }
        #expect(try PairedBoards.credentials(in: store).count == 1)
    }
}

/// The entries a credentials list left out, by name.
final class Skips: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []

    var all: [String] { lock.locked { names } }

    func add(_ name: String) {
        lock.locked { names.append(name) }
    }
}
