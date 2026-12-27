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
/// with the key helper, the open panels its tools and repositories ask for (CC-68), and the
/// world and the appearance it picks. In ``WindowTests``, whose tests run one at a time: each
/// brings the app forward and takes the key window.
///
/// AppKit cannot name SwiftUI's buttons, and the proxy views SwiftUI puts in the key view
/// loop do not always lie over the button that has focus, so a stop Tab reaches is told by
/// what Space does there, as the Studio's walk tells its stops. Each walk starts with no
/// control focused, as the window opens, so that the first Tab goes to the first control.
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
        let walk = OnboardingWalk(keys: keys, model: model)

        // Step 1: Return presses Continue, its one control.
        #expect(model.step == .welcome)
        await keys.press(.return)
        #expect(model.step == .pair, "Return on the welcome")

        // Step 2: the board's field has focus, ⌘V pastes the board's name into it, and
        // Continue waits, saying why.
        _ = await poll(within: waitLimit) { keys.focus.element == "text field" }
        try #require(keys.focus.element == "text field", "\(keys.diagnosis)")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("pow/cc-app", forType: .string)
        await keys.press(.v, modifiers: .command)
        _ = await poll(within: waitLimit) { setUp.flow.boardText == "pow/cc-app" }
        #expect(setUp.flow.boardText == "pow/cc-app", "⌘V did not paste the board's name: \(keys.diagnosis)")
        #expect(!model.canContinue && model.footer.reason == .footerPairFirst)
        if everyControl {
            // Three stops from the field, Continue passed while it cannot be pressed: Ask
            // for a code under the field, then Back, then the field again.
            var left: [String] = []
            for _ in 0..<3 {
                await keys.press(.tab)
                left.append(keys.focus.element)
            }
            let roundOfThree = left.last == "text field" && !left.dropLast().contains("text field")
            #expect(roundOfThree, "Tab from the field went to \(left)")
            // The second is Back, and the welcome's one stop is Continue: what was typed stays.
            await walk.space(afterTabs: 2, in: "the pair step, a name typed", goesTo: .welcome)
            await walk.space(afterTabs: 2, fromNoFocus: true, in: "the welcome", goesTo: .pair)
            _ = await poll(within: waitLimit) { keys.focus.element == "text field" }
            #expect(keys.focus.element == "text field", "the field had no focus after Back and Continue: \(keys.diagnosis)")
            #expect(setUp.flow.boardText == "pow/cc-app", "Back and Continue lost the board's name")
        }
        // Return in the field asks for a code, as in the pairing window.
        await keys.press(.return)
        _ = await poll(within: waitLimit) { setUp.flow.screen.code != nil }
        #expect(setUp.core.started == 1, "Return in the field did not ask for a code: \(setUp.flow.phase)")
        #expect(model.step == .pair && !model.canContinue)
        // CC-41: signed in, the code is confirmed in the app, through the Studio's sheet.
        let confirmation = [setUp.flow.codeConfirmation].compactMap { $0 }
        if everyControl {
            // The code's first button is Confirm the code.
            await walk.space(afterTabs: 1, fromNoFocus: true, in: "the pair step, the code shown", pressing: "Confirm the code") {
                setUp.proposed.writes == confirmation
            }
        }
        // Return, while Continue waits for the key, is the pairing view's: it proposes the
        // code's confirmation.
        let proposed = setUp.proposed.writes.count
        await keys.press(.return)
        _ = await poll(within: waitLimit) { setUp.proposed.writes.count == proposed + 1 }
        #expect(
            setUp.proposed.writes.count == proposed + 1 && setUp.proposed.writes.last == confirmation.first, "\(setUp.proposed.writes)")
        #expect(model.step == .pair)

        // The code is confirmed, and the board hands over the key: it is stored, the view
        // says Paired, and Continue can be pressed.
        setUp.core.typeTheCode()
        _ = await poll(within: waitLimit) { model.canContinue }
        let board = BoardName(tenant: "pow", repo: "cc-app")!
        #expect(model.pairingPhase == .paired(board, typed: board, replaced: 0), "\(model.pairingPhase)")
        #expect(PairedBoards.boards(in: setUp.store) == [board])
        #expect(model.footer.nextEnabled && model.footer.nextIsPrimary && model.footer.reason == nil)
        if everyControl {
            // Pair another board, then Back, then Continue.
            await walk.space(afterTabs: 2, fromNoFocus: true, in: "the pair step, paired", goesTo: .welcome)
            await keys.press(.return)
            #expect(model.step == .pair, "Return on the welcome, the board paired")
            await walk.space(afterTabs: 3, fromNoFocus: true, in: "the pair step, paired", goesTo: .tools)
            // CC-68: step 3's stops are claude's Choose…, codex's (CC-65) and cycle's, then Back.
            await walk.space(afterTabs: 4, fromNoFocus: true, in: "the tools", goesTo: .pair)
        }
        // Return, once paired, presses Continue wherever the focus is.
        await keys.press(.return)
        #expect(model.step == .tools, "Return once paired")

        // Step 3, the tools (CC-68): Space on each Choose… asks for its program's open panel,
        // then Back, then Continue, which no program is needed for.
        if everyControl {
            await walk.space(afterTabs: 1, fromNoFocus: true, in: "the tools", pressing: "claude's Choose…") {
                setUp.asked.list == [.program(.claude)]
            }
            await walk.space(afterTabs: 2, fromNoFocus: true, in: "the tools", pressing: "codex's Choose…") {
                setUp.asked.list == [.program(.claude), .program(.codex)]
            }
            await walk.space(afterTabs: 3, fromNoFocus: true, in: "the tools", pressing: "cycle's Choose…") {
                setUp.asked.list == [.program(.claude), .program(.codex), .program(.cycle)]
            }
            await walk.space(afterTabs: 5, fromNoFocus: true, in: "the tools", goesTo: .repositories)
        } else {
            await keys.press(.return)
        }
        #expect(model.step == .repositories)

        // Step 4, the repositories (CC-68): pow/cc-app's Choose…, then Back, then Continue,
        // which no checkout is needed for.
        if everyControl {
            await walk.space(afterTabs: 1, fromNoFocus: true, in: "the repositories", pressing: "pow/cc-app's Choose…") {
                setUp.asked.list.last == .checkout(board)
            }
            await walk.space(afterTabs: 2, fromNoFocus: true, in: "the repositories", goesTo: .tools)
            await keys.press(.return)
            #expect(model.step == .repositories, "Return on the tools")
            await walk.space(afterTabs: 3, fromNoFocus: true, in: "the repositories", goesTo: .decisions)
        } else {
            await keys.press(.return)
        }
        #expect(model.step == .decisions)

        // Step 5: Back, then Continue.
        if everyControl {
            await walk.space(afterTabs: 2, fromNoFocus: true, in: "how decisions work", goesTo: .world)
        } else {
            await keys.press(.return)
        }
        #expect(model.step == .world)

        // Step 6 (CC-68): Rooms, Office, Orbit and Terminal, then System, Light and Dark, then
        // Back and Open CC. Space picks the world or the appearance that has focus: the world is
        // shown in the Studio, and the window shows the appearance at once. The tenth Tab passes
        // Back and Open CC, and comes round to Rooms.
        if everyControl {
            let worlds: [(tabs: Int, world: World)] = [(2, .office), (4, .terminal), (10, .rooms)]
            for (tabs, world) in worlds {
                await walk.space(afterTabs: tabs, fromNoFocus: true, in: "the world", pressing: world.rawValue) {
                    model.world.world == world && setUp.shown.list.last == world
                }
            }
            #expect(setUp.shown.list == [.office, .terminal, .rooms], "\(setUp.shown.list)")
            let picks: [(tabs: Int, appearance: Appearance)] = [(6, .light), (7, .dark), (5, .system)]
            for (tabs, appearance) in picks {
                await walk.space(afterTabs: tabs, fromNoFocus: true, in: "the world", pressing: "\(appearance.rawValue)") {
                    model.appearance.appearance == appearance && setUp.applied.list.last == appearance
                }
                #expect(NSApplication.shared.appearance?.name == appearance.nsAppearance?.name, "\(appearance)")
                #expect(CCTheme(window.effectiveAppearance) == theme(of: appearance), "\(appearance)")
            }
            #expect(setUp.applied.list == [.light, .dark, .system], "\(setUp.applied.list)")
            #expect(model.world.world == .rooms, "picking an appearance leaves the world")
            // The eighth stop is Back, and Return on step 5 comes back.
            await walk.space(afterTabs: 8, fromNoFocus: true, in: "the world", goesTo: .decisions)
            await keys.press(.return)
            #expect(model.step == .world, "Return on how decisions work")
        } else {
            model.choose(.office)
            model.choose(.dark)
            #expect(setUp.shown.list == [.office])
            #expect(CCTheme(window.effectiveAppearance) == .dark)
        }
        // Return presses Open CC wherever the focus is: the flag is written, and the app
        // closes the onboarding and opens the Studio.
        await keys.press(.return)
        _ = await poll(within: waitLimit) { setUp.onboarding.window == nil }
        #expect(setUp.finished.count == 1, "Return on the last step")
        #expect(setUp.defaults.bool(forKey: AppDefaults.onboardingFinished))
        #expect(setUp.onboarding.window == nil)
    }

    @Test func anAppearancePickedAppliesToEveryOpenWindowAtOnce() async throws {
        let setUp = try OnboardingUnderTest(step: .world)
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

    /// Caps Lock on, Return still presses Continue: the lock is no key a person holds down.
    @Test func returnPressesContinueWithCapsLockOn() async throws {
        let setUp = try OnboardingUnderTest()
        defer { setUp.end() }
        let keys = WindowKeys(window: setUp.window)
        let isKey = await keys.makeKey()
        try #require(isKey, "the onboarding's window never became key: \(keys.diagnosis)")
        await CCScreenRenderer.settle(for: .milliseconds(300))
        #expect(setUp.model.step == .welcome)
        await keys.press(.return, modifiers: .capsLock)
        #expect(setUp.model.step == .pair, "Return with Caps Lock on, on the welcome: \(keys.diagnosis)")
    }

    /// Caps Lock on, ⌘W still closes the onboarding, even as SwiftUI has just made its main
    /// menu again without Close: the window's own handler puts Close back for the key.
    @Test func commandWClosesTheOnboardingWithCapsLockOn() async throws {
        let setUp = try OnboardingUnderTest()
        let application = NSApplication.shared
        let menu = application.mainMenu
        defer {
            application.mainMenu = menu
            setUp.end()
        }
        let window = setUp.window
        let keys = WindowKeys(window: window)
        let isKey = await keys.makeKey()
        try #require(isKey, "the onboarding's window never became key: \(keys.diagnosis)")
        // The app may still be giving up the keys as the last test's window closed and the
        // app went back to the menu bar alone: once it has, the window is made key again.
        await CCScreenRenderer.settle(for: .seconds(1))
        let isStillKey = await keys.makeKey()
        try #require(isStillKey, "the onboarding's window did not become key again: \(keys.diagnosis)")
        application.mainMenu = swiftUIMainMenu()
        #expect(!CCMainMenu.hasClose(application.mainMenu))
        let before = keys.diagnosis
        await keys.press(.w, modifiers: [.command, .capsLock])
        _ = await poll(within: waitLimit) { setUp.onboarding.window == nil }
        #expect(
            setUp.onboarding.window == nil && !window.isVisible,
            "⌘W with Caps Lock on: before it, \(before); after it, \(keys.diagnosis); main menu \(CCMainMenu.describe(application.mainMenu))")
    }

    /// The world step with Dark under the pointer is drawn as the same step with nothing
    /// under it, but for the Dark card, which is on bg-elev-2: in both themes, the card a
    /// person points at shows it.
    @Test func theCardUnderThePointerIsDrawnOnItsHoverGroundInBothThemes() async throws {
        let entry = CCOnboardingPage.entry
        let pointed = try #require(entry.state(named: "world-hover"))
        let still = try #require(entry.state(named: "world-rooms"))
        for theme in CCTheme.allCases {
            let hover = try await pixels(of: pointed, in: theme)
            let rest = try await pixels(of: still, in: theme)
            try #require(hover.width == rest.width && hover.height == rest.height)
            var changed: [CCRGBA: Int] = [:]
            for y in 0..<hover.height {
                for x in 0..<hover.width {
                    let offset = (y * hover.width + x) * 4
                    if (0..<4).contains(where: { hover.bytes[offset + $0] != rest.bytes[offset + $0] }) {
                        changed[hover.color(x: x, y: y), default: 0] += 1
                    }
                }
            }
            let share = Double(changed.values.reduce(0, +)) / Double(hover.width * hover.height)
            #expect(share > 0.005 && share < 0.1, "\(theme): \(share * 100)% of the picture changed with Dark under the pointer")
            let ground = CCContrast.composite(CCColorToken.bgElev2.value[theme], over: CCColorToken.canvas.value[theme])
            let most = changed.max { $0.value < $1.value }?.key
            #expect(most.map { similar($0, ground) } == true, "\(theme): the card under the pointer is on \(String(describing: most)), not bg-elev-2, \(ground)")
        }
    }
}

/// A state of the onboarding as its window draws it, with cacheDisplay at the window's own
/// scale, in sRGB. The window is closed once it is drawn.
@MainActor
private func pixels(of state: CCCatalogState, in theme: CCTheme) async throws -> CCPixels {
    let size = CCOnboardingPage.screen.minimumSize
    let window = CCScreenRenderer.window(CCOnboardingPage.screen, theme: theme, size: size, content: state.view())
    defer { CCScreenRenderer.nested { window.close() } }
    await CCScreenRenderer.settle(for: .milliseconds(400))
    let view = try #require(window.contentView)
    view.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    let scale = Int(window.backingScaleFactor)
    let rep = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB))
    rep.size = size
    view.cacheDisplay(in: view.bounds, to: rep)
    let image = try #require(rep.cgImage)
    return try #require(CCPixels(image))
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

// MARK: - Tab, then Space

/// Presses Tab, then Space, in the onboarding's window, and checks what Space did there:
/// which control Tab reached. A line in the test log says each stop found.
@MainActor
struct OnboardingWalk {
    let keys: WindowKeys
    let model: OnboardingModel

    /// Presses Tab `tabs` times, from no control focused if `fromNoFocus`, then Space, and
    /// expects the button there, Back or Continue, to take the window to `step`.
    func space(afterTabs tabs: Int, fromNoFocus: Bool = false, in name: String, goesTo step: OnboardingStep) async {
        await space(afterTabs: tabs, fromNoFocus: fromNoFocus, in: name, pressing: "the button to the step \(step.name)") {
            model.step == step
        }
    }

    /// Presses Tab `tabs` times, from no control focused if `fromNoFocus`, then Space, and
    /// expects `pressed` to hold once the control there, `what`, is pressed.
    func space(afterTabs tabs: Int, fromNoFocus: Bool = false, in name: String, pressing what: String, _ pressed: () -> Bool) async {
        if fromNoFocus {
            let window = keys.window
            CCScreenRenderer.nested { _ = window.makeFirstResponder(nil) }
            await CCScreenRenderer.settle(for: .milliseconds(100))
        }
        for _ in 0..<tabs {
            await keys.press(.tab)
        }
        await keys.press(.space)
        _ = await poll(within: waitLimit, until: pressed)
        let held = pressed()
        let taps = "Space after \(tabs) Tab\(tabs == 1 ? "" : "s")\(fromNoFocus ? " from no focus" : "")"
        #expect(held, "\(name): \(taps) did not press \(what): \(keys.diagnosis)")
        if held {
            FileHandle.standardError.write(Data("OnboardingKeys: \(name): \(taps) pressed \(what)\n".utf8))
        }
    }
}

// MARK: - The onboarding under test

/// The onboarding the tests open: the app's flow with a core that pairs pow/cc-app once the
/// test says its code was typed, a key store in memory, the flow's views, and a model whose
/// Open CC is recorded and closes the window, whose appearance is applied to the app, as the
/// app's are, and whose Choose… and world picked are recorded (CC-68). Its defaults are a suite
/// of its own, deleted at the end.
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
    let proposed: ProposedCodes
    let applied: AppliedAppearances
    let finished: FinishedRecord
    let asked: ChoicesAsked
    let shown: WorldsShown
    let defaults: UserDefaults
    private let suite: String

    init(step: OnboardingStep = .welcome) throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let core = PairingCoreThatPairs()
        let store = MemoryKeys()
        let controller = CCWindowController()
        let (proposed, applied, finished) = (ProposedCodes(), AppliedAppearances(), FinishedRecord())
        let (asked, shown) = (ChoicesAsked(), WorldsShown())
        let flow = PairingFlow(core: core, store: store, base: "https://dash.commitcycle.com", label: { RecordingCore.label })
        let views = PairingViews(flow)
        let model = OnboardingModel(
            pairing: views.view(leavingOut: [.close]), phase: flow.phase, boards: PairedBoards.inUse(in: store),
            appearance: AppearanceStore(holding: .system), defaults: defaults,
            actions: OnboardingActions(
                finish: {
                    finished.count += 1
                    controller.close(CCOnboardingPage.screen)
                },
                setAppearance: { appearance in
                    applied.list.append(appearance)
                    appearance.apply(to: NSApplication.shared)
                },
                showWorld: { shown.list.append($0) },
                choose: { asked.list.append($0) }),
            step: step)
        // CC-41: a person signed in confirms the code in the app; the test records each proposal.
        flow.signedIn = SignedInPerson(base: "https://dash.commitcycle.com", email: "owner@example.com", memberships: [.init(organization: "pow", isOwner: true)], signedInAt: Date())
        flow.confirmCode = { proposed.writes.append($0) }
        views.listen { [weak model] in model?.pairingChanged(flow.phase) }
        flow.keysChanged = { [weak model] in model?.paired(PairedBoards.inUse(in: store)) }
        let onboarding = CCOnboardingWindow(model: model, windows: controller)
        window = CCScreenRenderer.nested { onboarding.show() }
        self.suite = suite
        self.defaults = defaults
        self.core = core
        self.store = store
        self.controller = controller
        self.proposed = proposed
        self.applied = applied
        self.finished = finished
        self.asked = asked
        self.shown = shown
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

/// The choices whose open panel the onboarding asked the app for, in order (CC-68).
@MainActor
final class ChoicesAsked {
    var list: [MacChoice] = []
}

/// The worlds the onboarding asked the app to show in the Studio, in order (CC-68).
@MainActor
final class WorldsShown {
    var list: [World] = []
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

    func pairTicket(base: String, ticket: String, timeout: Duration) async throws -> PairTicket.Result {
        PairTicket.Result(status: .failed, message: "This test pairs with codes only.")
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

/// The onboarding's catalog entry: each step, the pair step in the pairing view's states, with
/// a board paired before and with every board unpaired since (CC-18), the tools and the
/// repositories in each state, and each world chosen (CC-68), at the window's one size.
@Suite struct OnboardingCatalogTests {
    @Test func everyStepAndStateOfTheOnboardingIsInTheCatalogAtTheWindowsOneSize() {
        #expect(CCCatalog.entry("onboarding")?.screen == CCOnboardingPage.screen)
        #expect(CCOnboardingPage.entry.showsFocus)
        #expect(!CCOnboardingPage.screen.isResizable)
        #expect(CCOnboardingPage.screen.title == "Set up CC for Mac")
        #expect(
            CCOnboardingPage.entry.states.map(\.name) == [
                "welcome", "pair-empty", "pair-asking", "pair-code", "pair-storing-the-key", "pair-paired", "pair-failed",
                "pair-already-paired", "pair-no-board-any-more", "tools-found", "tools-not-found", "tools-chosen", "tools-refused",
                "repositories-not-chosen", "repositories-chosen", "repositories-checking", "repositories-refused", "decisions",
                "world-rooms", "world-office", "world-orbit", "world-terminal", "world-hover",
            ])
        let pictures = CCCatalog.pictures.filter { $0.screen == "onboarding" }
        #expect(pictures.count == CCOnboardingPage.entry.states.count * 2)
        #expect(pictures.allSatisfy { $0.points == CCOnboardingPage.screen.minimumSize })
        #expect(pictures.prefix(2).map(\.file) == ["onboarding-welcome-light-minimum.png", "onboarding-welcome-dark-minimum.png"])
    }
}
