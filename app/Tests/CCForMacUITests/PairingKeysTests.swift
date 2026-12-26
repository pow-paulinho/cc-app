import AppKit
import CCCoreLink
import CCForMacUI
import CCPairing
import CCStudioModel
import Foundation
import Testing
import os

/// The pairing view's keys, pressed with the key helper in a window the controller opens,
/// with the app's own flow and a core that records what it is asked. In ``WindowTests``,
/// whose tests run one at a time: each brings the app forward and takes the key window.
///
/// SwiftUI draws its buttons itself, and for each puts a proxy view of its own, over the
/// button, in AppKit's key view loop. AppKit cannot name a proxy, and this process's
/// accessibility tree holds none of SwiftUI's elements, so a stop Tab reaches is told by
/// where it lies, and named by what Space does there, as a person using the keyboard
/// presses it: asks for a code, confirms the code (CC-41), or takes the code back.
extension WindowTests {
    @Test func commandVPastesABoardReturnAsksForACodeAndTabMovesInOrder() async throws {
        let core = RecordingCore()
        let flow = PairingFlow(core: core, store: NoKeys(), base: "https://dash.commitcycle.com", label: { RecordingCore.label })
        // CC-41: a person signed in confirms the code in the app; the test records each proposal.
        let proposed = ProposedCodes()
        flow.signedIn = SignedInPerson(base: "https://dash.commitcycle.com", email: "owner@example.com", memberships: [.init(organization: "pow", isOwner: true)], signedInAt: Date())
        flow.confirmCode = { proposed.writes.append($0) }
        let controller = CCWindowController()
        let window = CCScreenRenderer.nested { controller.show(CCPairingPage.screen) { CCPairingView(model: flow) } }
        let pasteboard = PasteboardContents(of: .general)
        defer {
            core.endWaits()
            CCScreenRenderer.nested { controller.closeAll() }
            pasteboard.restore()
        }
        let keys = WindowKeys(window: window)
        let isKey = await keys.makeKey()
        try #require(isKey, "the pairing view's window never became key: \(keys.diagnosis)")

        // The board's field has focus when the view opens.
        _ = await poll(within: .seconds(3)) { keys.focus.element == "text field" }
        try #require(keys.focus.element == "text field", "\(keys.diagnosis)")
        #expect(keys.focus.text == "")

        // ⌘V pastes a board's name into it, from the pasteboard.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("pow/cc-app", forType: .string)
        await keys.press(.v, modifiers: .command)
        _ = await poll(within: .seconds(2)) { flow.boardText == "pow/cc-app" }
        #expect(flow.boardText == "pow/cc-app", "⌘V did not paste the board's name: \(keys.diagnosis)")
        #expect(keys.focus.text == "pow/cc-app", "\(keys.diagnosis)")

        let everyControl = try fullKeyboardAccess()
        if everyControl {
            // Tab moves from the field to the one button under it, and back to the field.
            await keys.press(.tab)
            let button = stop(keys.focus)
            #expect(keys.focus.element != "text field" && button != nil, "Tab did not leave the field: \(keys.diagnosis)")
            await keys.press(.tab)
            #expect(keys.focus.element == "text field" && keys.focus.text == "pow/cc-app", "\(keys.diagnosis)")
            // That button is Ask for a code: Space there asks the core for one.
            await keys.press(.tab)
            #expect(stop(keys.focus) == button, "Tab went elsewhere: \(keys.diagnosis)")
            await keys.press(.space)
            _ = await poll(within: .seconds(3)) { flow.screen.code != nil }
            #expect(core.labels == [RecordingCore.label], "Space on the button did not ask for a code: \(keys.diagnosis)")
            if core.labels == [RecordingCore.label] { report("Space on the button at \(describe(button)) asked for a code") }
            // Escape takes the code back, and the field is there to type in again.
            await keys.press(.escape)
            _ = await poll(within: .seconds(3)) { flow.screen.field?.isEnabled == true && !core.canceled.isEmpty }
            #expect(core.canceled == ["pairing-1"], "Escape did not take the code back: \(flow.phase)")
            #expect(flow.boardText == "pow/cc-app")
        }

        // Return asks for a code: the core is asked once more, with this Mac's label, and
        // the view shows the code the board gave.
        let asked = core.labels.count
        await keys.press(.return)
        _ = await poll(within: .seconds(3)) { flow.screen.code != nil }
        #expect(core.labels.count == asked + 1, "Return did not ask for a code once: \(keys.diagnosis)")
        #expect(core.labels.last == RecordingCore.label)
        #expect(flow.screen.code?.code == RecordingCore.code, "\(flow.phase)")

        // With the code shown, Tab moves between its two buttons, and only those, round and
        // round: Confirm the code, drawn first, and Cancel.
        if everyControl {
            var reached: [CGRect?] = []
            for _ in 0..<4 {
                await keys.press(.tab)
                reached.append(stop(keys.focus))
            }
            report("Tab reached \(reached.map(describe))")
            let places = Set(reached.compactMap { $0?.minX }).sorted()
            try #require(places.count == 2 && !reached.contains(nil), "Tab reached \(reached.map(describe)): \(keys.diagnosis)")
            #expect(zip(reached, reached.dropFirst()).allSatisfy { pair in pair.0 != pair.1 }, "Tab stayed on a button: \(reached.map(describe))")

            // The first, on the left, is Confirm the code: Space there proposes the code's
            // confirmation, which the Studio's sheet sends behind Touch ID.
            await tab(to: places[0], with: keys)
            await keys.press(.space)
            _ = await poll(within: .seconds(2)) { !proposed.writes.isEmpty }
            #expect(proposed.writes == [flow.codeConfirmation].compactMap { $0 }, "Space on the left button: \(proposed.writes)")
            #expect(flow.screen.code != nil, "\(flow.phase)")
            // The second, on the right, is Cancel: Space there takes the code back.
            await tab(to: places[1], with: keys)
            await keys.press(.space)
            _ = await poll(within: .seconds(2)) { core.canceled.count == 2 }
            #expect(core.canceled == ["pairing-1", "pairing-2"], "Space on the right button: \(flow.phase)")
            #expect(flow.screen.code == nil, "\(flow.phase)")
            if core.canceled.count == 2 && proposed.writes.count == 1 {
                report("Space on the left button proposed \(proposed.writes[0].authenticationReason), and on the right one canceled")
            }
        }
    }
}

/// Where the control that has focus lies in the window. A proxy view of SwiftUI's lies
/// over the button it stands for.
@MainActor
func stop(_ focus: Focus) -> CGRect? {
    guard let view = focus.view, view.window != nil else { return nil }
    return view.convert(view.bounds, to: nil)
}

func describe(_ frame: CGRect?) -> String {
    frame.map { "(\(Int($0.minX)), \(Int($0.minY))) \(Int($0.width))x\(Int($0.height))" } ?? "nothing"
}

/// Presses Tab until the control that starts at `left` has focus, at most three times.
@MainActor
private func tab(to left: CGFloat, with keys: WindowKeys) async {
    for _ in 0..<3 where stop(keys.focus)?.minX != left {
        await keys.press(.tab)
    }
}

/// A line in the test log, for the run's record of what each key did.
private func report(_ line: String) {
    FileHandle.standardError.write(Data("PairingKeys: \(line)\n".utf8))
}

/// Whether Tab reaches every control, as Full Keyboard Access (Keyboard navigation in
/// System Settings) makes it, or only text. CI turns it on and sets
/// CC_FULL_KEYBOARD_ACCESS, which requires it; elsewhere, without it, the test says Tab
/// was not checked.
@MainActor
func fullKeyboardAccess() throws -> Bool {
    let isOn = NSApplication.shared.isFullKeyboardAccessEnabled
    if ProcessInfo.processInfo.environment["CC_FULL_KEYBOARD_ACCESS"] == "1" {
        try #require(isOn, "CC_FULL_KEYBOARD_ACCESS is set, and AppKit says Full Keyboard Access is off")
    }
    if !isOn {
        report("Full Keyboard Access is off, so Tab reaches only text: the Tab order and Space were not checked")
    }
    return isOn
}

/// The console pages the view asked to open, in order: this test opens none.
@MainActor
final class OpenedPages {
    var urls: [URL] = []
}

/// The codes' confirmations the pairing view proposed, in order (CC-41).
@MainActor
final class ProposedCodes {
    var writes: [ProposedWrite] = []
}

/// A core that gives a code for each pairing asked for and waits until it is canceled or
/// the test ends, recording the label each code was asked for with, and each cancel.
final class RecordingCore: PairingCore {
    static let label = "CC for Mac · Mac15,6 · 2026-12-12"
    static let code = "KX7P-M3QH"

    private struct State {
        var labels: [String] = []
        var canceled: [String] = []
        var ended = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var labels: [String] { state.withLock { $0.labels } }
    /// The pairings canceled, in order.
    var canceled: [String] { state.withLock { $0.canceled } }

    /// Ends every wait, so that no pairing outlives the test.
    func endWaits() {
        state.withLock { $0.ended = true }
    }

    func pairStart(base: String, label: String, timeout: Duration) async throws -> PairStart.Result {
        let pairing = state.withLock { state in
            state.labels.append(label)
            return "pairing-\(state.labels.count)"
        }
        let expiry = ISO8601DateFormatter().string(from: Date().addingTimeInterval(600))
        return PairStart.Result(status: .waiting, pairing: pairing, code: Self.code, expiresAt: expiry)
    }

    func pairTicket(base: String, ticket: String, timeout: Duration) async throws -> PairTicket.Result {
        PairTicket.Result(status: .failed, message: "This test pairs with codes only.")
    }

    func pairWait(_ pairing: String, timeout: Duration) async throws -> PairWait.Result {
        while !state.withLock({ $0.ended || $0.canceled.contains(pairing) }) {
            try await Task.sleep(for: .milliseconds(50))
        }
        return PairWait.Result(pairing: pairing, status: .canceled)
    }

    func pairCancel(_ pairing: String, timeout: Duration) async throws -> PairCancel.Result {
        state.withLock { $0.canceled.append(pairing) }
        return PairCancel.Result(pairing: pairing, canceled: true)
    }

    func pairRevoke(base: String, key: String, timeout: Duration) async throws -> PairRevoke.Result {
        PairRevoke.Result(status: .failed, message: "This test revokes nothing.")
    }

    func boardsChanged(timeout: Duration) async throws -> [BoardState] {
        []
    }
}

/// A key store that holds no key and takes none: this test pairs nothing.
struct NoKeys: KeyStore {
    struct Refusal: Error {}

    func entries() throws -> [KeyEntry] { [] }
    func value(of entry: KeyEntry) throws -> String { throw Refusal() }
    func save(_ entry: KeyEntry, value: String) throws { throw Refusal() }
    func rename(_ entry: KeyEntry, to place: KeyEntry) throws { throw Refusal() }
    func delete(_ entry: KeyEntry) throws {}
}

/// What the pasteboard held before a test pasted, put back once it has.
@MainActor
struct PasteboardContents {
    private let pasteboard: NSPasteboard
    private let items: [[(NSPasteboard.PasteboardType, Data)]]

    init(of pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
        items = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }

    func restore() {
        pasteboard.clearContents()
        let restored = items.map { values in
            let item = NSPasteboardItem()
            for (type, data) in values { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { pasteboard.writeObjects(restored) }
    }
}

/// The pairing view is drawn in every state the task names, with the focus ring.
@Suite struct PairingCatalogTests {
    @Test func everyStateOfThePairingViewIsInTheCatalog() {
        #expect(CCCatalog.entry("pairing")?.screen == CCPairingPage.screen)
        #expect(CCPairingPage.entry.showsFocus)
        #expect(
            CCPairingPage.entry.states.map(\.name) == [
                "empty", "not-a-board", "twenty-boards", "asking", "no-code", "no-code-offline", "code", "code-signed-in",
                "canceling", "storing-the-key", "paired", "paired-core-did-not-take-it", "revoking-the-older-key", "older-key-still-live",
                "code-gone", "answer-lost", "answer-maybe-lost", "key-lost-with-the-core", "key-not-stored", "pairing-stopped",
                "unpair", "unpairing", "unpair-failed", "unpaired", "core-not-running", "link-pasted", "link-not-whole",
                "collecting-the-key", "link-used", "link-refused", "link-key-lost",
            ])
    }
}
