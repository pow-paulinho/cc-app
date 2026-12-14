import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The onboarding's pair step with the app's own flow, as the app wires them: the flow's
/// views, one for the menu's window and one for the step, the step's without Close, and
/// the onboarding told of every change of the flow and of the Keychain.
@MainActor @Suite struct OnboardingPairingTests {
    nonisolated static let base = "https://dash.commitcycle.com"
    nonisolated static let label = "CC for Mac · Mac15,6 · 2026-12-12"
    let board = BoardName(tenant: "pow", repo: "cc-app")!
    let core = ScriptedPairingCore()

    /// The flow, its two views and the onboarding, wired as AppOnboarding wires them.
    func wire(_ store: MemoryKeyStore) -> (flow: PairingFlow, menu: any PairingViewModel, onboarding: OnboardingModel) {
        let flow = PairingFlow(core: core, store: store, base: Self.base, label: { Self.label })
        let views = PairingViews(flow)
        let onboarding = OnboardingModel(
            pairing: views.view(leavingOut: [.close]), phase: flow.phase, boards: PairedBoards.inUse(in: store),
            appearance: AppearanceStore(holding: .system), copy: OnboardingCopy(words: [:]), defaults: nil, actions: .none)
        views.listen { [weak onboarding] in onboarding?.pairingChanged(flow.phase) }
        flow.keysChanged = { [weak onboarding] in onboarding?.paired(PairedBoards.inUse(in: store)) }
        return (flow, views.view(), onboarding)
    }

    @Test func continueIsEnabledOnlyOnceTheBoardsKeyIsInTheKeychain() async throws {
        let store = MemoryKeyStore()
        let (flow, _, onboarding) = wire(store)
        onboarding.next()
        #expect(onboarding.step == .pair)
        #expect(!onboarding.canContinue)

        // The board's name, typed in the step's view, and Return: a code.
        onboarding.pairing.boardText = "pow/cc-app"
        onboarding.pairing.perform(.askForCode)
        try await waitUntil(flow) { if case .waiting = $0 { true } else { false } }
        #expect(onboarding.pairingPhase == flow.phase)
        #expect(!onboarding.canContinue, "a code is no key")
        onboarding.next()
        #expect(onboarding.step == .pair)

        // The board hands over the key; while it goes into the Keychain and the core is
        // handed the boards, Continue still waits.
        core.hold("boards.set")
        core.endWait(.success(PairWait.Result(pairing: "pairing-1", status: .paired, tenant: "pow", repo: "cc-app", key: "ccm_new")))
        try await waitUntil(flow) { if case .storing = $0 { true } else { false } }
        try await waitUntilCalled("boards.set")
        #expect(store.values == ["pow/cc-app": "ccm_new"])
        #expect(onboarding.boards == [board], "the Keychain holds the key already")
        #expect(!onboarding.canContinue, "the pairing has not said Paired yet")
        core.letGo("boards.set")
        try await waitUntil(flow) { if case .paired = $0 { true } else { false } }
        #expect(onboarding.pairingPhase == .paired(board, typed: board, replaced: 0))
        #expect(onboarding.canContinue)
        // The step's view offers Pair another board, and no Close, which would close the
        // menu's pairing window: Return then presses Continue.
        #expect(onboarding.pairing.screen.actions.map(\.operation) == [.pairAnother])
        onboarding.next()
        #expect(onboarding.step == .decisions)
    }

    /// A board with only an older key, its key in use gone, is no board paired: the core
    /// reads it with none and the Studio lists none. A launch opens the onboarding, and its
    /// step 2 waits for a pairing, as from an empty Keychain. A key in use opens the Studio.
    @Test func aBoardWithOnlyAnOlderKeyIsNoBoardPaired() {
        let older = MemoryKeyStore([(KeyEntry(board: board, generation: 1, base: Self.base), "ccm_old")])
        #expect(PairedBoards.boards(in: older) == [board], "the menu still lists it, to unpair")
        #expect(LaunchWindow(boards: PairedBoards.inUse(in: older)) == .onboarding)
        let (_, _, onboarding) = wire(older)
        onboarding.next()
        #expect(onboarding.step == .pair)
        #expect(onboarding.boards.isEmpty)
        #expect(!onboarding.canContinue)
        let inUse = MemoryKeyStore([(KeyEntry(board: board, base: Self.base), "ccm_new")])
        #expect(LaunchWindow(boards: PairedBoards.inUse(in: inUse)) == .studio)
    }

    @Test func aPairingStartedInTheMenusWindowShowsInTheStep() async throws {
        let store = MemoryKeyStore()
        let (flow, menu, onboarding) = wire(store)
        onboarding.next()
        var drawn = 0
        onboarding.pairing.onChange = { drawn += 1 }
        menu.boardText = "pow/cc-app"
        #expect(onboarding.pairing.boardText == "pow/cc-app")
        menu.perform(.askForCode)
        try await waitUntil(flow) { if case .waiting = $0 { true } else { false } }
        #expect(onboarding.pairing.screen.code?.code == "KX7P-M3QH")
        #expect(onboarding.pairing.screen == menu.screen, "the code's view offers no Close to leave out")
        #expect(drawn >= 2, "the step's view was told of each change")
        // Cancel in the step takes the code back for both.
        onboarding.pairing.perform(.cancelPairing)
        try await waitUntil(flow) { $0 == .empty }
        #expect(menu.screen.field != nil && onboarding.pairing.screen.field != nil)
        #expect(onboarding.pairing.boardText == "pow/cc-app", "the name stays to ask again")
    }

    @Test func backAndContinueKeepTheBoardsNameAndThePairing() async throws {
        let store = MemoryKeyStore()
        let (flow, _, onboarding) = wire(store)
        onboarding.next()
        onboarding.pairing.boardText = "pow/cc-app"
        onboarding.back()
        onboarding.next()
        #expect(onboarding.pairing.boardText == "pow/cc-app")
        #expect(flow.boardText == "pow/cc-app")
        onboarding.pairing.perform(.askForCode)
        try await waitUntil(flow) { if case .waiting = $0 { true } else { false } }
        onboarding.back()
        onboarding.next()
        #expect(onboarding.pairing.screen.code?.code == "KX7P-M3QH", "going back did not end the pairing")
        core.endWait(.success(PairWait.Result(pairing: "pairing-1", status: .canceled)))
        try await waitUntil(flow) { $0 == .empty }
    }

    /// Waits until the core was called with this method.
    func waitUntilCalled(_ method: String, within limit: Duration = .seconds(5)) async throws {
        let deadline = ContinuousClock.now + limit
        while !core.calls.contains(method) {
            try #require(ContinuousClock.now < deadline, "the core was never called with \(method): \(core.calls)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
