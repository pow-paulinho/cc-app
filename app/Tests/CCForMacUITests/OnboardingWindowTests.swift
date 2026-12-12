import AppKit
import CCCoreLink
import CCDesign
import CCForMacUI
import CCPairing
import CCStudioModel
import CCTokens
import Foundation
import Testing
import os

/// The onboarding's window with the app's own pairing flow, wired as the app wires them, and
/// a core that hands over a key once the test says its code was typed: its keys, pressed
/// with the key helper, and the appearance it applies. In ``WindowTests``, whose tests run
/// one at a time: each brings the app forward and takes the key window.
///
/// AppKit cannot name SwiftUI's buttons (see the pairing view's keys tests), so a stop Tab
/// reaches is told by where it lies: rows from the top of the window, each from the left.
extension WindowTests {
    @Test func theKeysAloneFinishEveryStepFromAnEmptyKeychainToOpenCC() async throws {
        let setUp = try OnboardingUnderTest()
        let pasteboard = PasteboardContents(of: .general)
        defer {
            setUp.end()
            pasteboard.restore()
        }
        let model = setUp.model
        let window = setUp.window
        #expect(!window.styleMask.contains(.resizable), "one size fits every step")
        #expect(window.contentLayoutRect.size == CCOnboardingPage.screen.minimumSize, "\(window.contentLayoutRect.size)")
        let keys = WindowKeys(window: window)
        let isKey = await keys.makeKey()
        try #require(isKey, "the onboarding's window never became key: \(keys.diagnosis)")
        await CCScreenRenderer.settle(for: .milliseconds(300))
        let everyControl = try fullKeyboardAccess()

        // Step 1: Continue is its one control, and Return presses it.
        #expect(model.step == .welcome)
        if everyControl {
            check(await tabRound(with: keys, stops: 1), rows: [1], in: "the welcome", keys: keys)
        }
        await keys.press(.return)
        #expect(model.step == .pair, "Return on the welcome")

        // Step 2: the board's field has focus, ⌘V pastes the board's name into it, and
        // Continue waits, saying why.
        _ = await poll(within: .seconds(3)) { keys.focus.element == "text field" }
        try #require(keys.focus.element == "text field", "\(keys.diagnosis)")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("pow/cc-app", forType: .string)
        await keys.press(.v, modifiers: .command)
        _ = await poll(within: .seconds(2)) { setUp.flow.boardText == "pow/cc-app" }
        #expect(setUp.flow.boardText == "pow/cc-app", "⌘V did not paste the board's name: \(keys.diagnosis)")
        #expect(!model.canContinue && model.footer.reason == .footerPairFirst)
        if everyControl {
            // The field, Ask for a code under it, and Back in the footer: Tab passes
            // Continue, which cannot be pressed yet.
            check(await tabRound(with: keys, stops: 3), rows: [1, 1, 1], in: "the pair step, a name typed", keys: keys)
            for _ in 0..<3 where keys.focus.element != "text field" {
                await keys.press(.tab)
            }
            #expect(keys.focus.element == "text field", "Tab did not come back to the field: \(keys.diagnosis)")
        }
        // Return in the field asks for a code, as in the pairing window.
        await keys.press(.return)
        _ = await poll(within: .seconds(3)) { setUp.flow.screen.code != nil }
        #expect(setUp.core.started == 1, "Return in the field did not ask for a code: \(setUp.flow.phase)")
        #expect(model.step == .pair && !model.canContinue)
        if everyControl {
            // The code's two buttons, Open Connect a machine and Cancel, then Back.
            check(await tabRound(with: keys, stops: 3), rows: [2, 1], in: "the pair step, the code shown", keys: keys)
        }
        // Return, while Continue waits for the key, is the pairing view's: it opens the
        // console's Connect a machine.
        await keys.press(.return)
        _ = await poll(within: .seconds(2)) { !setUp.opened.urls.isEmpty }
        #expect(setUp.opened.urls == [setUp.flow.consoleURL].compactMap { $0 }, "\(setUp.opened.urls)")
        #expect(model.step == .pair)

        // The code is typed in the console, and the board hands over the key: it is stored,
        // the view says Paired, and Continue can be pressed.
        setUp.core.typeTheCode()
        _ = await poll(within: .seconds(5)) { model.canContinue }
        let board = BoardName(tenant: "pow", repo: "cc-app")!
        #expect(model.pairingPhase == .paired(board, typed: board, replaced: 0), "\(model.pairingPhase)")
        #expect(PairedBoards.boards(in: setUp.store) == [board])
        #expect(model.footer.nextEnabled && model.footer.nextIsPrimary && model.footer.reason == nil)
        if everyControl {
            // Pair another board, then Back and Continue.
            check(await tabRound(with: keys, stops: 3), rows: [1, 2], in: "the pair step, paired", keys: keys)
        }
        await keys.press(.return)
        #expect(model.step == .decisions, "Return once paired")

        // Step 3: Back and Continue.
        if everyControl {
            check(await tabRound(with: keys, stops: 2), rows: [2], in: "how decisions work", keys: keys)
        }
        await keys.press(.return)
        #expect(model.step == .appearance)

        // Step 4: System, Light and Dark, then Back and Open CC. Space picks the appearance
        // that has focus, and the window shows it.
        if everyControl {
            let round = await tabRound(with: keys, stops: 5)
            check(round, rows: [3, 2], in: "the appearance", keys: keys)
            let cards = Array(readingOrder(round.stops.compactMap { $0 }).prefix(3))
            if cards.count == 3 {
                for appearance in [Appearance.dark, .light, .system] {
                    let card = cards[Appearance.allCases.firstIndex(of: appearance) ?? 0]
                    await tab(to: card, with: keys)
                    await keys.press(.space)
                    #expect(model.appearance.appearance == appearance, "Space on the card at \(describe(card))")
                    #expect(NSApplication.shared.appearance?.name == appearance.nsAppearance?.name)
                    #expect(CCTheme(window.effectiveAppearance) == theme(of: appearance), "\(appearance)")
                }
            }
        } else {
            model.choose(.dark)
        }
        // Return presses Open CC wherever the focus is: the flag is written, and the app
        // closes the onboarding and opens the Studio.
        await keys.press(.return)
        _ = await poll(within: .seconds(2)) { setUp.onboarding.window == nil }
        #expect(setUp.finished.count == 1, "Return on the last step")
        #expect(setUp.defaults.bool(forKey: AppDefaults.onboardingFinished))
        #expect(setUp.onboarding.window == nil)
    }

    @Test func anAppearancePickedAppliesToEveryOpenWindowAtOnce() async throws {
        let setUp = try OnboardingUnderTest(step: .appearance)
        defer { setUp.end() }
        // Another window of the app, open beside the onboarding.
        let other = try #require(CCScreenRenderer.nested { setUp.controller.show(CCSpecimen.entry) })
        await CCScreenRenderer.settle(for: .milliseconds(300))
        for appearance in [Appearance.dark, .light, .dark, .system] {
            // Picked, and read back before the run loop turns again.
            CCScreenRenderer.nested { setUp.model.choose(appearance) }
            #expect(CCTheme(setUp.window.effectiveAppearance) == theme(of: appearance), "the onboarding, \(appearance)")
            #expect(CCTheme(other.effectiveAppearance) == theme(of: appearance), "the specimen, \(appearance)")
            #expect(setUp.model.appearance.appearance == appearance)
        }
        #expect(setUp.applied.list == [.dark, .light, .dark, .system])
    }
}

/// The theme a window draws in for an appearance: System's is the Mac's.
@MainActor
private func theme(of appearance: Appearance) -> CCTheme {
    switch appearance {
    case .system: CCTheme(NSApplication.shared.effectiveAppearance)
    case .light: .light
    case .dark: .dark
    }
}

// MARK: - Tab, round the window

/// Where Tab took the focus, `stops` times, and where the Tab after that took it.
struct TabRound {
    var stops: [CGRect?] = []
    var end: CGRect?
}

/// Presses Tab `stops` times, and once more.
@MainActor
func tabRound(with keys: WindowKeys, stops: Int) async -> TabRound {
    var round = TabRound()
    for _ in 0..<stops {
        await keys.press(.tab)
        round.stops.append(stop(keys.focus))
    }
    await keys.press(.tab)
    round.end = stop(keys.focus)
    return round
}

/// Frames in reading order: rows from the top of the window, each from the left. A row is
/// the frames whose middles lie within a few points of each other.
func readingOrder(_ frames: [CGRect]) -> [CGRect] {
    frames.sorted { a, b in
        abs(a.midY - b.midY) > 4 ? a.midY > b.midY : a.minX < b.minX
    }
}

/// Tab reached as many controls as the rows hold, each once, in rows of these sizes from the
/// top, and went round them in reading order, from wherever the focus was before the first.
@MainActor
func check(_ round: TabRound, rows: [Int], in name: String, keys: WindowKeys) {
    let shown = round.stops.map(describe).joined(separator: ", ")
    let frames = round.stops.compactMap { $0 }
    guard frames.count == round.stops.count, frames.count == rows.reduce(0, +) else {
        Issue.record("\(name): Tab reached \(shown), not \(rows.reduce(0, +)) controls: \(keys.diagnosis)")
        return
    }
    let order = readingOrder(frames)
    var sizes: [Int] = []
    var rowY: CGFloat?
    for frame in order {
        if let y = rowY, abs(frame.midY - y) <= 4 {
            sizes[sizes.count - 1] += 1
        } else {
            sizes.append(1)
            rowY = frame.midY
        }
    }
    #expect(sizes == rows, "\(name): Tab reached \(shown), in rows of \(sizes)")
    #expect(round.end == frames.first, "\(name): the Tab after the last went to \(describe(round.end)), not back to the first")
    // From wherever the focus started: round the window in reading order.
    let turn = (0..<frames.count).first { offset in Array(frames[offset...] + frames[..<offset]) == order }
    #expect(turn != nil, "\(name): Tab reached \(shown), and reading order is \(order.map(describe).joined(separator: ", "))")
    if turn != nil {
        FileHandle.standardError.write(Data("OnboardingKeys: \(name): Tab went round \(shown)\n".utf8))
    }
}

/// Presses Tab until the control at `frame` has focus, at most six times.
@MainActor
func tab(to frame: CGRect, with keys: WindowKeys) async {
    for _ in 0..<6 where stop(keys.focus) != frame {
        await keys.press(.tab)
    }
}

// MARK: - The onboarding under test

/// The onboarding the tests open: the app's flow with a core that pairs pow/cc-app once the
/// test says its code was typed, a key store in memory, the flow's views, and a model whose
/// Open CC is recorded and closes the window, and whose appearance is applied to the app,
/// as the app's are. Its defaults are a suite of its own, deleted at the end.
@MainActor
final class OnboardingUnderTest {
    let core: PairingCoreThatPairs
    let store: MemoryKeys
    let flow: PairingFlow
    let views: PairingViews
    let model: OnboardingModel
    let controller: CCWindowController
    let onboarding: CCOnboardingWindow
    let window: NSWindow
    let opened: OpenedPages
    let applied: AppliedAppearances
    let finished: FinishedRecord
    let defaults: UserDefaults
    private let suite: String

    init(step: OnboardingStep = .welcome) throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let core = PairingCoreThatPairs()
        let store = MemoryKeys()
        let controller = CCWindowController()
        let (opened, applied, finished) = (OpenedPages(), AppliedAppearances(), FinishedRecord())
        let flow = PairingFlow(core: core, store: store, base: "https://dash.commitcycle.com", label: { RecordingCore.label })
        let views = PairingViews(flow)
        let model = OnboardingModel(
            pairing: views.view(leavingOut: [.close]), phase: flow.phase, boards: PairedBoards.boards(in: store),
            appearance: AppearanceStore(holding: .system), defaults: defaults,
            actions: OnboardingActions(
                finish: {
                    finished.count += 1
                    controller.close(CCOnboardingPage.screen)
                },
                setAppearance: { appearance in
                    applied.list.append(appearance)
                    appearance.apply(to: NSApplication.shared)
                }),
            step: step)
        flow.openURL = { opened.urls.append($0) }
        views.listen { [weak model] in model?.pairingChanged(flow.phase) }
        flow.keysChanged = { [weak model] in model?.paired(PairedBoards.boards(in: store)) }
        let onboarding = CCOnboardingWindow(model: model, windows: controller)
        window = CCScreenRenderer.nested { onboarding.show() }
        self.suite = suite
        self.defaults = defaults
        self.core = core
        self.store = store
        self.controller = controller
        self.opened = opened
        self.applied = applied
        self.finished = finished
        self.flow = flow
        self.views = views
        self.model = model
        self.onboarding = onboarding
    }

    /// Ends every pairing, closes every window, and puts the app's appearance and the
    /// defaults back.
    func end() {
        core.end()
        let controller = controller
        CCScreenRenderer.nested { controller.closeAll() }
        NSApplication.shared.appearance = nil
        defaults.removePersistentDomain(forName: suite)
    }
}

/// How many times Open CC asked the app to finish.
@MainActor
final class FinishedRecord {
    var count = 0
}

/// The appearances the app was asked to apply, in order.
@MainActor
final class AppliedAppearances {
    var list: [Appearance] = []
}

/// A key store in memory, which takes the key the core hands over.
final class MemoryKeys: KeyStore {
    private let items = OSAllocatedUnfairLock(initialState: [String: (entry: KeyEntry, value: String)]())

    struct Missing: Error {}

    func entries() throws -> [KeyEntry] {
        items.withLock { $0.values.map(\.entry).sorted { $0.account < $1.account } }
    }

    func value(of entry: KeyEntry) throws -> String {
        guard let value = items.withLock({ $0[entry.account]?.value }) else { throw Missing() }
        return value
    }

    func save(_ entry: KeyEntry, value: String) throws {
        items.withLock { $0[entry.account] = (entry, value) }
    }

    func rename(_ entry: KeyEntry, to place: KeyEntry) throws {
        try items.withLock { items in
            guard let item = items.removeValue(forKey: entry.account) else { throw Missing() }
            items[place.account] = (place, item.value)
        }
    }

    func delete(_ entry: KeyEntry) throws {
        _ = items.withLock { $0.removeValue(forKey: entry.account) }
    }
}

/// A core that gives a code for each pairing asked for, and hands over a key for
/// pow/cc-app once the test says the code was typed; a pairing canceled, or the test's
/// end, ends its wait as canceled.
final class PairingCoreThatPairs: PairingCore {
    private struct State {
        var started = 0
        var typed = false
        var canceled: Set<String> = []
        var ended = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// How many codes were asked for.
    var started: Int { state.withLock { $0.started } }

    /// The person types the code in the console: the board hands over the key.
    func typeTheCode() {
        state.withLock { $0.typed = true }
    }

    /// Ends every wait, so that no pairing outlives the test.
    func end() {
        state.withLock { $0.ended = true }
    }

    func pairStart(base: String, label: String, timeout: Duration) async throws -> PairStart.Result {
        let pairing = state.withLock { state in
            state.started += 1
            return "pairing-\(state.started)"
        }
        let expiry = ISO8601DateFormatter().string(from: Date().addingTimeInterval(600))
        return PairStart.Result(status: .waiting, pairing: pairing, code: RecordingCore.code, expiresAt: expiry)
    }

    func pairWait(_ pairing: String, timeout: Duration) async throws -> PairWait.Result {
        while true {
            let (typed, over) = state.withLock { ($0.typed, $0.ended || $0.canceled.contains(pairing)) }
            if over { return PairWait.Result(pairing: pairing, status: .canceled) }
            if typed {
                return PairWait.Result(pairing: pairing, status: .paired, tenant: "pow", repo: "cc-app", key: "ccm_onboarding-test")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func pairCancel(_ pairing: String, timeout: Duration) async throws -> PairCancel.Result {
        state.withLock { _ = $0.canceled.insert(pairing) }
        return PairCancel.Result(pairing: pairing, canceled: true)
    }

    func pairRevoke(base: String, key: String, timeout: Duration) async throws -> PairRevoke.Result {
        PairRevoke.Result(status: .revoked, tenant: "pow", repo: "cc-app")
    }

    func boardsChanged(timeout: Duration) async throws -> [BoardState] {
        []
    }
}

/// The onboarding's catalog entry: each step, the pair step in the pairing view's states, and
/// each appearance chosen, at the window's one size.
@Suite struct OnboardingCatalogTests {
    @Test func everyStepAndStateOfTheOnboardingIsInTheCatalogAtTheWindowsOneSize() {
        #expect(CCCatalog.entry("onboarding")?.screen == CCOnboardingPage.screen)
        #expect(CCOnboardingPage.entry.showsFocus)
        #expect(!CCOnboardingPage.screen.isResizable)
        #expect(CCOnboardingPage.screen.title == "Set up CC for Mac")
        #expect(
            CCOnboardingPage.entry.states.map(\.name) == [
                "welcome", "pair-empty", "pair-asking", "pair-code", "pair-storing-the-key", "pair-paired", "pair-failed",
                "decisions", "appearance-system", "appearance-light", "appearance-dark",
            ])
        let pictures = CCCatalog.pictures.filter { $0.screen == "onboarding" }
        #expect(pictures.count == CCOnboardingPage.entry.states.count * 2)
        #expect(pictures.allSatisfy { $0.points == CCOnboardingPage.screen.minimumSize })
        #expect(pictures.prefix(2).map(\.file) == ["onboarding-welcome-light-minimum.png", "onboarding-welcome-dark-minimum.png"])
    }
}
