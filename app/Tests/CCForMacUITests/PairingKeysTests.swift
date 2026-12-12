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
extension WindowTests {
    @Test func commandVPastesABoardReturnAsksForACodeAndTabMovesInOrder() async throws {
        let core = RecordingCore()
        let flow = PairingFlow(core: core, store: NoKeys(), base: "https://dash.commitcycle.com", label: { RecordingCore.label })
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

        // Tab moves through the view in order: from the field to Ask for a code, and back.
        let everyControl = try fullKeyboardAccess()
        if everyControl {
            await keys.press(.tab)
            #expect(label(keys.focus) == "button: Ask for a code", "\(keys.diagnosis)")
            await keys.press(.tab)
            #expect(label(keys.focus) == "text field: pow/cc-app", "\(keys.diagnosis)")
        }

        // Return asks for a code: the core is asked once, with this Mac's label, and the
        // view shows the code the board gave.
        #expect(core.labels.isEmpty)
        await keys.press(.return)
        _ = await poll(within: .seconds(3)) { flow.screen.code != nil }
        #expect(core.labels == [RecordingCore.label], "Return did not ask for a code once: \(keys.diagnosis)")
        #expect(flow.screen.code?.code == RecordingCore.code, "\(flow.phase)")

        // With the code shown, Tab moves between its two buttons, in the order they are
        // drawn, and reaches each.
        if everyControl {
            var reached: [String] = []
            for _ in 0..<4 {
                await keys.press(.tab)
                reached.append(label(keys.focus))
            }
            let buttons = reached.filter { $0.hasPrefix("button: ") }
            let order = ["button: Open Connect a machine", "button: Cancel"]
            #expect(Set(buttons) == Set(order), "Tab reached \(reached)")
            for (from, to) in zip(buttons, buttons.dropFirst()) {
                #expect(order.firstIndex(of: to) == order.firstIndex(of: from).map { ($0 + 1) % order.count }, "Tab reached \(reached)")
            }
        }
    }
}

/// Whether Tab reaches every control, as Full Keyboard Access (Keyboard navigation in
/// System Settings) makes it, or only text. CI turns it on and sets
/// CC_FULL_KEYBOARD_ACCESS, which requires it; elsewhere, without it, the test says Tab
/// was not checked.
@MainActor
private func fullKeyboardAccess() throws -> Bool {
    let isOn = NSApplication.shared.isFullKeyboardAccessEnabled
    if ProcessInfo.processInfo.environment["CC_FULL_KEYBOARD_ACCESS"] == "1" {
        try #require(isOn, "CC_FULL_KEYBOARD_ACCESS is set, and AppKit says Full Keyboard Access is off")
    }
    if !isOn {
        FileHandle.standardError.write(
            Data("PairingKeys: Full Keyboard Access is off, so Tab reaches only text: the Tab order was not checked\n".utf8))
    }
    return isOn
}

/// What has focus, as "element: words": a button by its title, or what VoiceOver reads of it.
@MainActor
private func label(_ focus: Focus) -> String {
    guard let button = focus.view as? NSButton else { return focus.description }
    let words = [button.title, button.attributedTitle.string, button.accessibilityLabel() ?? ""]
        .first { !$0.isEmpty } ?? ""
    return "button: \(words)"
}

/// A core that gives one code and waits until the test ends, recording the label of each
/// code it was asked for.
final class RecordingCore: PairingCore {
    static let label = "CC for Mac · Mac15,6 · 2026-12-12"
    static let code = "KX7P-M3QH"

    private struct State {
        var labels: [String] = []
        var ended = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var labels: [String] { state.withLock { $0.labels } }

    /// Ends every wait, as a cancel does, so that no pairing outlives the test.
    func endWaits() {
        state.withLock { $0.ended = true }
    }

    func pairStart(base: String, label: String, timeout: Duration) async throws -> PairStart.Result {
        state.withLock { $0.labels.append(label) }
        let expiry = ISO8601DateFormatter().string(from: Date().addingTimeInterval(600))
        return PairStart.Result(status: .waiting, pairing: "pairing-1", code: Self.code, expiresAt: expiry)
    }

    func pairWait(_ pairing: String, timeout: Duration) async throws -> PairWait.Result {
        while !state.withLock({ $0.ended }) {
            try await Task.sleep(for: .milliseconds(50))
        }
        return PairWait.Result(pairing: pairing, status: .canceled)
    }

    func pairCancel(_ pairing: String, timeout: Duration) async throws -> PairCancel.Result {
        endWaits()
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
                "empty", "not-a-board", "asking", "no-code", "code", "paired", "revoking-the-older-key",
                "older-key-still-live", "code-gone", "answer-lost", "key-lost-with-the-core", "key-not-stored",
                "pairing-stopped", "unpair", "unpairing", "unpair-failed", "unpaired", "core-not-running",
            ])
    }
}
