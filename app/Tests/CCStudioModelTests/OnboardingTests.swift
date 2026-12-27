import Foundation
import Testing
@testable import CCStudioModel

/// The onboarding's step machine: six steps (CC-68), of which only the pair step waits, for a
/// board's key; Back keeps what was entered, Open CC writes the flag and hands over to the
/// Studio, a launch with a board paired opens the Studio instead, and Set up CC for Mac… starts
/// again at step 1.
@Suite @MainActor struct OnboardingTests {
    let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    let now = Date(timeIntervalSince1970: 1_796_000_000)

    /// Every phase a pairing can be in, for pow/cc-app.
    var everyPhase: [PairingPhase] {
        let code = "KX7P-M3QH"
        let expiry = now.addingTimeInterval(600)
        let label = "CC for Mac · Mac15,6 · 2026-12-12"
        return [
            .empty, .invalidBoard("pow"), .boardLimit(ccApp), .asking(ccApp), .noCode(ccApp, message: "No."),
            .waiting(ccApp, code: code, expiresAt: expiry, pairing: "pairing-1", label: label),
            .canceling(ccApp, code: code, expiresAt: expiry, pairing: "pairing-1", label: label),
            .storing(ccApp, typed: ccApp), .paired(ccApp, typed: ccApp, replaced: 0),
            .paired(ccApp, typed: ccApp, replaced: 1, unread: "The core refused the boards."),
            .revokingOld(ccApp, typed: ccApp), .oldKeyLive(ccApp, typed: ccApp, message: "No."),
            .gone(ccApp, message: "Gone."), .lost(ccApp, .coreStopped, label: label), .failed(ccApp, message: "No."),
            .confirmUnpair(ccApp), .unpairing(ccApp), .unpairFailed(ccApp, message: "No."), .unpaired(ccApp),
        ]
    }

    func model(
        pairing: any PairingViewModel = FixedPairing(), boards: [BoardName] = [],
        appearance: AppearanceStore = AppearanceStore(holding: .system), world: WorldStore? = nil, mac: MacSetup = MacSetup(),
        defaults: UserDefaults? = nil, actions: OnboardingActions = .none
    ) -> OnboardingModel {
        OnboardingModel(
            pairing: pairing, boards: boards, appearance: appearance, world: world, mac: mac,
            copy: try! OnboardingCopy(contentsOf: OnboardingCopy.file!), defaults: defaults, actions: actions)
    }

    @Test func theSixStepsGoWelcomePairToolsRepositoriesDecisionsWorld() {
        #expect(OnboardingStep.allCases.map(\.name) == ["welcome", "pair", "tools", "repositories", "decisions", "world"])
        #expect(OnboardingStep.allCases.map(\.rawValue) == [1, 2, 3, 4, 5, 6])
        let onboarding = model()
        #expect(onboarding.step == .welcome)
        #expect(
            onboarding.footer
                == OnboardingFooter(step: .welcome, back: nil, next: .footerContinue, nextEnabled: true, nextIsPrimary: true, reason: nil))
        #expect(onboarding.copy.step(.welcome) == "Step 1 of 6")
        #expect(onboarding.copy.step(.tools) == "Step 3 of 6")
        #expect(onboarding.copy.step(.repositories) == "Step 4 of 6")
        #expect(onboarding.copy.step(.world) == "Step 6 of 6")
    }

    @Test func continueOnThePairStepStaysDisabledUntilABoardsKeyIsCollected() {
        let onboarding = model()
        onboarding.next()
        #expect(onboarding.step == .pair)
        for phase in everyPhase where !phase.keyIsStored {
            onboarding.pairingChanged(phase)
            #expect(!onboarding.canContinue, "\(phase)")
            #expect(onboarding.footer.reason == .footerPairFirst, "\(phase)")
            #expect(onboarding.copy[.footerPairFirst] == "Pair a board to continue")
            // Nothing pressed moves it on: not Continue, not Return, not the appearance or the world.
            onboarding.next()
            onboarding.choose(.dark)
            onboarding.choose(.office)
            #expect(onboarding.step == .pair, "\(phase)")
        }
        // The board handed over its key, and the Keychain holds it: paired, revoking the
        // older key, or keeping an older one the board did not revoke.
        for phase in everyPhase where phase.keyIsStored {
            onboarding.pairingChanged(phase)
            #expect(onboarding.canContinue, "\(phase)")
            #expect(onboarding.footer.nextEnabled && onboarding.footer.reason == nil, "\(phase)")
        }
        #expect(everyPhase.filter(\.keyIsStored).count == 4)
        onboarding.next()
        #expect(onboarding.step == .tools)
    }

    @Test func aBoardTheKeychainHeldBeforeLetsAPersonContinueExceptWhileAKeyIsBeingStored() {
        // Set up CC for Mac… with a board paired: the pair step lets them through, unless
        // they started pairing another and its key is on its way into the Keychain.
        let onboarding = model(boards: [ccApp])
        onboarding.next()
        for phase in everyPhase {
            onboarding.pairingChanged(phase)
            let isStoring = if case .storing = phase { true } else { false }
            #expect(onboarding.canContinue == !isStoring, "\(phase)")
        }
        // The Keychain lost its last board: no key now.
        onboarding.pairingChanged(.unpaired(ccApp))
        onboarding.paired([])
        #expect(!onboarding.canContinue)
        onboarding.paired([ccApp])
        #expect(onboarding.canContinue)
    }

    @Test func returnPressesTheWindowsOnePrimaryButtonContinueOrThePairingViews() {
        let flow = FixedPairing()
        let views = PairingViews(flow)
        // The step's view of the flow, as the app makes it: without Close.
        let onboarding = model(pairing: views.view(leavingOut: [.close]))
        func show(_ phase: PairingPhase) {
            flow.phase = phase
            onboarding.pairingChanged(phase)
        }
        #expect(onboarding.continueIsPrimary && onboarding.returnPressesContinue, "Continue on the welcome")
        onboarding.next()

        // No board yet: the field is empty, Ask for a code waits for a name and Continue for a
        // key. Ask for a code is the primary button, disabled, and Continue is drawn plain.
        #expect(!onboarding.continueIsPrimary && !onboarding.returnPressesContinue)
        #expect(!onboarding.footer.nextIsPrimary && !onboarding.footer.nextEnabled)
        // A name typed: Ask for a code is the window's primary button, and Return asks.
        flow.boardText = "pow/cc-app"
        #expect(!onboarding.continueIsPrimary && !onboarding.returnPressesContinue)
        #expect(!onboarding.footer.nextIsPrimary)
        // The code shown, signed in: Confirm the code is (CC-41).
        flow.signedIn = true
        show(.waiting(ccApp, code: "KX7P-M3QH", expiresAt: now + 600, pairing: "pairing-1", label: "CC for Mac"))
        #expect(!onboarding.continueIsPrimary && !onboarding.returnPressesContinue)
        // Signed out, the view offers only Cancel: Continue is drawn as the primary button,
        // and Return presses nothing until the key comes.
        flow.signedIn = false
        show(.waiting(ccApp, code: "KX7P-M3QH", expiresAt: now + 600, pairing: "pairing-1", label: "CC for Mac"))
        #expect(onboarding.continueIsPrimary && !onboarding.returnPressesContinue && !onboarding.footer.nextEnabled)
        // Paired: the view offers Pair another board, and Return presses Continue.
        show(.paired(ccApp, typed: ccApp, replaced: 0))
        #expect(onboarding.pairing.screen.actions.map(\.operation) == [.pairAnother])
        #expect(onboarding.continueIsPrimary && onboarding.returnPressesContinue)
        #expect(onboarding.footer.nextIsPrimary && onboarding.footer.nextEnabled)
        // An older key the board kept: Revoke the older key is the primary, Continue can be pressed.
        show(.oldKeyLive(ccApp, typed: ccApp, message: "No."))
        #expect(onboarding.canContinue && !onboarding.continueIsPrimary && !onboarding.returnPressesContinue)
        // The key on its way into the Keychain: the view draws no primary button, and
        // Continue is the primary, waiting.
        show(.storing(ccApp, typed: ccApp))
        #expect(onboarding.continueIsPrimary && !onboarding.canContinue && !onboarding.returnPressesContinue)
        // A board held from before, and an empty field: Ask for a code cannot be pressed, and
        // Continue, which can, is the primary, which Return presses.
        show(.empty)
        onboarding.paired([ccApp])
        flow.boardText = ""
        #expect(onboarding.continueIsPrimary && onboarding.returnPressesContinue)
        flow.boardText = "pow/commitcycle"
        #expect(!onboarding.returnPressesContinue, "a name typed: Return asks for its code")
        // The other steps: Continue, then Open CC on the last.
        for step in OnboardingStep.allCases.dropFirst(2) {
            onboarding.next()
            #expect(onboarding.step == step && onboarding.returnPressesContinue, "\(step)")
        }
        #expect(onboarding.footer.next == .footerOpen)
    }

    @Test func backKeepsWhatWasEnteredTheBoardsNameIncluded() {
        let pairing = FixedPairing()
        let store = AppearanceStore(holding: .system)
        let onboarding = model(pairing: pairing, appearance: store)
        onboarding.back()
        #expect(onboarding.step == .welcome, "Back on the first step goes nowhere")
        onboarding.next()
        pairing.boardText = "pow/cc-app"
        onboarding.back()
        #expect(onboarding.step == .welcome)
        onboarding.next()
        #expect(onboarding.step == .pair)
        #expect(onboarding.pairing.boardText == "pow/cc-app")
        onboarding.pairingChanged(.paired(ccApp, typed: ccApp, replaced: 0))
        for _ in 0..<4 { onboarding.next() }
        #expect(onboarding.step == .world)
        #expect(
            onboarding.footer
                == OnboardingFooter(step: .world, back: .footerBack, next: .footerOpen, nextEnabled: true, nextIsPrimary: true, reason: nil))
        onboarding.choose(.dark)
        onboarding.choose(.orbit)
        for _ in 0..<4 { onboarding.back() }
        #expect(onboarding.step == .pair)
        #expect(onboarding.pairing.boardText == "pow/cc-app")
        #expect(onboarding.canContinue)
        for _ in 0..<4 { onboarding.next() }
        #expect(store.appearance == .dark && onboarding.world.world == .orbit)
        #expect(pairing.performed.isEmpty, "Back and Continue pressed nothing in the pairing view")
    }

    @Test func openCCWritesTheFlagThenHandsOverToTheStudio() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let finished = Finished()
        let actions = OnboardingActions(
            finish: { finished.flags.append(defaults.bool(forKey: AppDefaults.onboardingFinished)) }, setAppearance: { _ in })
        let onboarding = model(boards: [ccApp], defaults: defaults, actions: actions)
        #expect(!onboarding.isFinished)
        for _ in 1..<OnboardingStep.allCases.count {
            onboarding.next()
            #expect(finished.flags.isEmpty, "Continue finished nothing before the last step")
        }
        #expect(onboarding.step == .world)
        #expect(defaults.object(forKey: AppDefaults.onboardingFinished) == nil)
        onboarding.next()
        // The flag was written before the app was asked to open the Studio, once.
        #expect(finished.flags == [true])
        #expect(onboarding.isFinished)
        // That flag is all the onboarding wrote: no board, no step, no name.
        let keys = Set((defaults.persistentDomain(forName: suite) ?? [:]).keys)
        #expect(keys == [AppDefaults.onboardingFinished])
        #expect(keys.isSubset(of: AppDefaults.owned))
    }

    @Test func theAppearanceIsTheStoresAndTheAppAppliesIt() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let applied = Applied()
        let store = AppearanceStore(defaults: defaults)
        let onboarding = model(
            appearance: store, defaults: defaults,
            actions: OnboardingActions(finish: {}, setAppearance: { applied.list.append($0) }))
        var changes = 0
        onboarding.onChange = { changes += 1 }
        #expect(store.appearance == .system, "System until a person picks another")
        onboarding.choose(.light)
        onboarding.choose(.dark)
        #expect(applied.list == [.light, .dark])
        #expect(changes == 2)
        #expect(AppearanceStore(defaults: defaults).appearance == .dark, "the choice survives a restart")
        // Set in the Studio or in CC's menu, it draws again.
        onboarding.appearanceChanged()
        #expect(changes == 3)
        #expect(Set((defaults.persistentDomain(forName: suite) ?? [:]).keys) == [AppDefaults.appearance])
    }

    @Test func aLaunchWithABoardPairedOpensTheStudioAndWithNoneTheOnboarding() {
        #expect(LaunchWindow(boards: []) == .onboarding)
        #expect(LaunchWindow(boards: [ccApp]) == .studio)
        #expect(LaunchWindow(boards: [ccApp, BoardName(tenant: "pow", repo: "commitcycle")!]) == .studio)
    }

    @Test func setUpCCForMacOpensItAtStepOneFinishedOrNot() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let onboarding = model(boards: [ccApp], defaults: defaults)
        onboarding.next()
        onboarding.next()
        #expect(onboarding.step == .tools)
        onboarding.restart()
        #expect(onboarding.step == .welcome)
        for _ in OnboardingStep.allCases {
            onboarding.next()
        }
        #expect(onboarding.isFinished)
        onboarding.restart()
        #expect(onboarding.step == .welcome)
        #expect(onboarding.footer.back == nil)
        #expect(onboarding.isFinished, "starting again does not take the flag back")
    }

    @Test func eachChangeDrawsTheWindowAgainOnce() {
        let flow = FixedPairing()
        let onboarding = model(pairing: flow)
        var changes = 0
        onboarding.onChange = { changes += 1 }
        onboarding.next()
        #expect(changes == 1)
        // A name typed changes no phase, and the footer is drawn again: Ask for a code is now
        // the window's primary button, and Continue is not.
        flow.boardText = "pow/cc-app"
        onboarding.pairingChanged(.empty)
        #expect(changes == 2)
        #expect(!onboarding.footer.nextIsPrimary)
        onboarding.pairingChanged(.asking(ccApp))
        onboarding.paired([])
        #expect(changes == 3, "the same boards again is no change")
        onboarding.paired([ccApp])
        onboarding.back()
        onboarding.back()
        #expect(changes == 5, "Back on the first step is no change")
    }
}

/// The three fixes CC-15's review found (CC-18): Continue and Open CC after every board was
/// unpaired, a reopen with no board, and the pair step with a board already paired. Each
/// drives the step machine and checks the step, Continue and the line the pair step shows.
extension OnboardingTests {
    var commitcycle: BoardName { BoardName(tenant: "pow", repo: "commitcycle")! }

    @Test func continueAndOpenCCGoBackToThePairStepOnceEveryBoardIsUnpairedWhichSaysWhy() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let finished = Finished()
        let actions = OnboardingActions(
            finish: { finished.flags.append(defaults.bool(forKey: AppDefaults.onboardingFinished)) }, setAppearance: { _ in })
        let onboarding = model(defaults: defaults, actions: actions)
        onboarding.next()
        onboarding.pairingChanged(.storing(ccApp, typed: ccApp))
        onboarding.paired([ccApp])
        onboarding.pairingChanged(.paired(ccApp, typed: ccApp, replaced: 0))
        #expect(onboarding.step == .pair && onboarding.canContinue)
        #expect(onboarding.boardsLine == nil, "the pairing view says Paired itself")
        onboarding.next()
        #expect(onboarding.step == .tools)

        // On step 3, pow/cc-app is unpaired in CC's menu: the flow says so, and the Keychain
        // holds no key in use. Continue can still be pressed, and takes the person back.
        onboarding.pairingChanged(.confirmUnpair(ccApp))
        onboarding.pairingChanged(.unpairing(ccApp))
        onboarding.pairingChanged(.unpaired(ccApp))
        onboarding.paired([])
        #expect(onboarding.step == .tools && onboarding.canContinue && onboarding.footer.nextEnabled)
        #expect(onboarding.boardsLine == nil, "the line is the pair step's")
        onboarding.next()
        #expect(onboarding.step == .pair, "Continue on step 3 with no board")
        #expect(!onboarding.canContinue && !onboarding.footer.nextEnabled)
        #expect(onboarding.footer.reason == .footerPairFirst)
        #expect(onboarding.boardsLine == .noLongerPaired)
        #expect(onboarding.copy.line(.noLongerPaired) == "This Mac is no longer paired with a board.")
        onboarding.next()
        #expect(onboarding.step == .pair, "Continue stays disabled until a key is collected")

        // Paired again: the view says Paired, and the line goes.
        onboarding.pairingChanged(.storing(ccApp, typed: ccApp))
        onboarding.paired([ccApp])
        #expect(onboarding.boardsLine == .pairedWith([ccApp]) && !onboarding.canContinue, "the key on its way")
        onboarding.pairingChanged(.paired(ccApp, typed: ccApp, replaced: 0))
        #expect(onboarding.canContinue && onboarding.boardsLine == nil)
        for _ in 0..<4 { onboarding.next() }
        #expect(onboarding.step == .world)

        // On step 6, unpaired again: Open CC goes back to the pair step, writes nothing and
        // opens no Studio.
        onboarding.pairingChanged(.unpaired(ccApp))
        onboarding.paired([])
        #expect(onboarding.canContinue && onboarding.footer.next == .footerOpen)
        onboarding.next()
        #expect(onboarding.step == .pair, "Open CC with no board")
        #expect(!onboarding.canContinue && onboarding.footer.reason == .footerPairFirst)
        #expect(onboarding.boardsLine == .noLongerPaired)
        #expect(finished.flags.isEmpty, "the Studio was not opened")
        #expect(!onboarding.isFinished && defaults.object(forKey: AppDefaults.onboardingFinished) == nil)

        // Back, then Continue: the step still says why while no board is paired.
        onboarding.back()
        onboarding.next()
        #expect(onboarding.step == .pair && onboarding.boardsLine == .noLongerPaired)
        // Set up CC for Mac… starts again: the pair step says nothing until it has a reason.
        onboarding.restart()
        #expect(onboarding.boardsLine == nil, "no line on the welcome")
        onboarding.next()
        #expect(onboarding.step == .pair && onboarding.boardsLine == nil && !onboarding.canContinue)
    }

    @Test func aBoardPairedLeavesContinueAndOpenCCAsTheyWere() {
        // Another board unpaired, one left: Continue goes on, and Open CC finishes.
        let finished = Finished()
        let onboarding = model(
            boards: [ccApp, commitcycle],
            actions: OnboardingActions(finish: { finished.flags.append(true) }, setAppearance: { _ in }))
        onboarding.next()
        onboarding.next()
        onboarding.pairingChanged(.unpaired(commitcycle))
        onboarding.paired([ccApp])
        for _ in 0..<3 { onboarding.next() }
        #expect(onboarding.step == .world)
        onboarding.next()
        #expect(finished.flags == [true])
        // A key just stored counts before the Keychain's list says so.
        let storing = model()
        storing.next()
        storing.pairingChanged(.paired(ccApp, typed: ccApp, replaced: 0))
        for _ in 0..<4 { storing.next() }
        #expect(storing.step == .world)
    }

    @Test func aReopenWithNoBoardOpensTheOnboardingAtStepTwoOnceFinishedAndAtStepOneBefore() throws {
        // The choice: the boards in use, and the onboarding's flag.
        #expect(ReopenWindow(boards: [], onboardingFinished: false) == .onboarding(.welcome))
        #expect(ReopenWindow(boards: [], onboardingFinished: true) == .onboarding(.pair))
        #expect(ReopenWindow(boards: [ccApp], onboardingFinished: false) == .studio)
        #expect(ReopenWindow(boards: [ccApp, commitcycle], onboardingFinished: true) == .studio)
        #expect(ReopenWindow(boards: [], onboardingFinished: true).name == "the onboarding at step 2")
        #expect(ReopenWindow(boards: [], onboardingFinished: false).name == "the onboarding at step 1")
        #expect(ReopenWindow(boards: [ccApp], onboardingFinished: true).name == "the Studio")
        // A launch keeps its own rule: the onboarding at step 1 while no board is paired.
        #expect(LaunchWindow(boards: []) == .onboarding)

        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Never finished: the welcome, as at launch, and the pair step says nothing of boards.
        let first = model(defaults: defaults)
        guard case .onboarding(let step) = ReopenWindow(boards: first.boards, onboardingFinished: first.isFinished) else {
            Issue.record("a reopen with no board opened the Studio")
            return
        }
        first.reopen(at: step)
        #expect(first.step == .welcome && first.canContinue && first.boardsLine == nil)
        first.next()
        #expect(first.step == .pair && !first.canContinue && first.boardsLine == nil)
        #expect(first.footer.reason == .footerPairFirst)

        // Finished before, every board unpaired since: the pair step, which says why.
        defaults.set(true, forKey: AppDefaults.onboardingFinished)
        let again = model(defaults: defaults)
        #expect(ReopenWindow(boards: again.boards, onboardingFinished: again.isFinished) == .onboarding(.pair))
        var changes = 0
        again.onChange = { changes += 1 }
        again.reopen(at: .pair)
        #expect(again.step == .pair && changes == 1)
        #expect(!again.canContinue && again.footer.reason == .footerPairFirst)
        #expect(again.boardsLine == .noLongerPaired)
        // At the pair step already, it is drawn again with its line.
        again.reopen(at: .pair)
        #expect(changes == 2 && again.boardsLine == .noLongerPaired)
        // A board paired there: the pairing view says Paired, and Continue can be pressed.
        again.pairingChanged(.paired(ccApp, typed: ccApp, replaced: 0))
        again.paired([ccApp])
        #expect(again.canContinue && again.boardsLine == nil)
    }

    @Test func thePairStepNamesTheBoardsAlreadyPairedEnablesContinueAndStillPairsAnother() {
        let flow = FixedPairing()
        let views = PairingViews(flow)
        let onboarding = model(pairing: views.view(leavingOut: [.close]), boards: [ccApp])
        func show(_ phase: PairingPhase) {
            flow.phase = phase
            onboarding.pairingChanged(phase)
        }
        #expect(onboarding.boardsLine == nil, "the welcome says nothing of boards")
        onboarding.next()
        #expect(onboarding.step == .pair)
        #expect(onboarding.boardsLine == .pairedWith([ccApp]))
        #expect(onboarding.copy.line(.pairedWith([ccApp])) == "This Mac is paired with pow/cc-app.")
        #expect(onboarding.canContinue && onboarding.footer.nextEnabled && onboarding.footer.reason == nil)
        #expect(onboarding.continueIsPrimary && onboarding.returnPressesContinue, "the field is empty")
        // The pairing view still pairs another board: its field, and Ask for a code once a
        // name is typed, which Return then presses.
        #expect(onboarding.pairing.screen.field != nil)
        #expect(onboarding.pairing.screen.actions.map(\.operation) == [.askForCode])
        flow.boardText = "pow/commitcycle"
        #expect(onboarding.pairing.screen.actions.first?.enabled == true)
        #expect(onboarding.canContinue && !onboarding.returnPressesContinue)
        onboarding.pairing.perform(.askForCode)
        #expect(flow.performed == [.askForCode])

        // Pairing the other board: the line stays while the code waits, and while the key is
        // stored Continue waits for it.
        show(.waiting(commitcycle, code: "KX7P-M3QH", expiresAt: now + 600, pairing: "pairing-2", label: "CC for Mac"))
        #expect(onboarding.boardsLine == .pairedWith([ccApp]) && onboarding.canContinue)
        show(.storing(commitcycle, typed: commitcycle))
        onboarding.paired([ccApp, commitcycle])
        #expect(onboarding.boardsLine == .pairedWith([ccApp, commitcycle]) && !onboarding.canContinue)
        // Paired: the view says so, with Pair another board, and the line steps aside.
        show(.paired(commitcycle, typed: commitcycle, replaced: 0))
        #expect(onboarding.boardsLine == nil && onboarding.canContinue)
        #expect(onboarding.pairing.screen.actions.map(\.operation) == [.pairAnother])
        // Pair another board: the field again, and the line names both boards.
        show(.empty)
        #expect(onboarding.boardsLine == .pairedWith([ccApp, commitcycle]) && onboarding.canContinue)
        #expect(
            onboarding.copy.line(.pairedWith([ccApp, commitcycle]))
                == "This Mac is paired with pow/cc-app and pow/commitcycle.")
        // More than two: how many.
        let three = [ccApp, commitcycle, BoardName(tenant: "acme", repo: "api")!]
        onboarding.paired(three)
        #expect(onboarding.boardsLine == .pairedWith(three))
        #expect(onboarding.copy.line(.pairedWith(three)) == "This Mac is paired with 3 boards.")
        onboarding.next()
        #expect(onboarding.step == .tools && onboarding.boardsLine == nil)
    }
}

/// The pairing views of one flow: each view hears every change, a view can leave a button
/// out, and what is typed in one is in the other.
extension OnboardingTests {
    @Test func theWindowHearsEachNewStepOnceBeforeTheViewDoes() {
        let onboarding = model()
        var heard: [String] = []
        onboarding.onStepChange = { heard.append($0.name) }
        onboarding.onChange = { heard.append("drawn") }
        onboarding.next()
        onboarding.back()
        onboarding.back()
        onboarding.restart()
        #expect(heard == ["pair", "drawn", "welcome", "drawn"])
    }
}

@Suite @MainActor struct PairingViewsTests {
    @Test func everyViewOfTheFlowHearsEachChangeThenTheApp() {
        let flow = FixedPairing()
        let views = PairingViews(flow)
        let heard = Heard()
        let menu = views.view()
        let onboarding = views.view(leavingOut: [.close])
        menu.onChange = { heard.list.append("menu") }
        onboarding.onChange = { heard.list.append("onboarding") }
        views.listen { heard.list.append("app") }
        flow.phase = .asking(BoardName(tenant: "pow", repo: "cc-app")!)
        #expect(heard.list == ["menu", "onboarding", "app"])
        #expect(menu.screen == flow.screen)
        #expect(onboarding.screen == flow.screen, "nothing to leave out while asking")
        #expect(views.count == 2)
    }

    @Test func typedInOneViewTheBoardsNameIsInTheOther() {
        let flow = FixedPairing()
        let views = PairingViews(flow)
        let menu = views.view()
        let onboarding = views.view(leavingOut: [.close])
        onboarding.boardText = "pow/cc-app"
        #expect(flow.boardText == "pow/cc-app")
        #expect(menu.boardText == "pow/cc-app")
        onboarding.perform(.askForCode)
        #expect(flow.performed == [.askForCode])
    }

    @Test func aViewThatLeavesCloseOutNeitherDrawsNorPressesIt() {
        let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
        let flow = FixedPairing()
        flow.phase = .paired(ccApp, typed: ccApp, replaced: 0)
        let views = PairingViews(flow)
        let menu = views.view()
        let onboarding = views.view(leavingOut: [.close])
        #expect(menu.screen.actions.map(\.operation) == [.close, .pairAnother])
        #expect(onboarding.screen.actions.map(\.operation) == [.pairAnother])
        #expect(onboarding.screen.notices == menu.screen.notices)
        #expect(onboarding.screen.title == menu.screen.title && onboarding.screen.lede == menu.screen.lede)
        onboarding.perform(.close)
        #expect(flow.performed.isEmpty)
        menu.perform(.close)
        #expect(flow.performed == [.close])
    }

    @Test func aViewNoLongerDrawnIsNoLongerTold() {
        let flow = FixedPairing()
        let views = PairingViews(flow)
        let heard = Heard()
        var window: (any PairingViewModel)? = views.view()
        window?.onChange = { heard.list.append("window") }
        flow.phase = .invalidBoard("pow")
        window = nil
        flow.phase = .empty
        #expect(heard.list == ["window"])
        #expect(views.count == 0)
    }

    /// The menu's pairing window and the onboarding's pair step, both open, each see the
    /// flow's announcement change, as a view does; a person hears it once, and hears it
    /// again when a later change says it again.
    @Test func twoViewsOfTheFlowSayEachAnnouncementOnce() throws {
        let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
        let flow = FixedPairing()
        let views = PairingViews(flow)
        let heard = Heard()
        let post: @MainActor (String, Bool) -> Void = { text, _ in heard.list.append(text) }
        let menu = views.view()
        let onboarding = views.view(leavingOut: [.close])
        for view in [menu, onboarding] {
            view.onChange = { [unowned view] in
                view.announce(view.screen.announcement, asAlert: view.screen.announcesAFailure, through: post)
            }
        }
        let storing = "Storing the key from pow/cc-app in this Mac's Keychain."
        flow.phase = .storing(ccApp, typed: ccApp)
        #expect(heard.list == [storing])
        flow.phase = .failed(ccApp, message: "No.")
        let failure = try #require(flow.screen.announcement)
        flow.phase = .storing(ccApp, typed: ccApp)
        #expect(heard.list == [storing, failure, storing])
    }
}

/// A pairing view's model in a phase the test sets, which records every press.
@MainActor final class FixedPairing: PairingViewModel {
    var phase: PairingPhase = .empty {
        didSet { onChange?() }
    }
    var boardText = ""
    var performed: [PairingOperation] = []
    var onChange: (@MainActor () -> Void)?
    /// Whether a person is signed in, who confirms the code in the app (CC-41).
    var signedIn = false

    var screen: PairingScreen {
        PairingPresenter.screen(
            phase: phase, boardText: boardText, core: .running, now: Date(timeIntervalSince1970: 1_796_000_000), signedIn: signedIn)
    }

    func perform(_ operation: PairingOperation) {
        performed.append(operation)
    }
}

/// What the app was told the onboarding finished with: the flag, as it stood.
@MainActor final class Finished {
    var flags: [Bool] = []
}

/// Who heard a change, in order.
@MainActor final class Heard {
    var list: [String] = []
}
