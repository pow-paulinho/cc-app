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
            _ = accessibleControls(in: window)
            await CCScreenRenderer.settle(for: .milliseconds(300))
            await keys.press(.tab)
            #expect(control(keys.focus, in: window) == "button: Ask for a code", "\(keys.diagnosis)")
            await keys.press(.tab)
            #expect(control(keys.focus, in: window) == "text field: pow/cc-app", "\(keys.diagnosis)")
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
                reached.append(control(keys.focus, in: window))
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

/// What has focus, as "element: words": a text field and its text, or a button and its
/// words. AppKit names its own controls. SwiftUI draws its buttons itself and puts a proxy
/// view of its own in AppKit's key view loop for each, which AppKit cannot name: which
/// button a proxy stands for, accessibility says, as VoiceOver hears it. Each Tab's answer
/// goes in the log, with the way it was found, or with what each way saw.
@MainActor
private func control(_ focus: Focus, in window: NSWindow) -> String {
    if focus.element == "text field" { return "text field: \(focus.text ?? "")" }
    if let button = focus.view as? NSButton {
        let words = [button.title, button.attributedTitle.string, button.accessibilityLabel() ?? ""]
            .first { !$0.isEmpty } ?? ""
        return "button: \(words)"
    }
    guard let (element, way) = focusedElement(in: window, proxy: focus.view) else {
        let report = accessibilityReport(window: window, proxy: focus.view)
        FileHandle.standardError.write(Data("PairingKeys: no way named \(focus); \(report)\n".utf8))
        return focus.description
    }
    let named = "\(element.kind): \(element.words ?? "")"
    FileHandle.standardError.write(Data("PairingKeys: Tab reached \(named), by \(way)\n".utf8))
    return named
}

/// The control with keyboard focus, as accessibility gives it, and the way it was found:
/// the app's focused element, which VoiceOver asks for; the proxy's; the one control that
/// says it has focus; or the one control the proxy lies within, ring and all.
@MainActor
private func focusedElement(in window: NSWindow, proxy: NSView?) -> (AccessibleElement, String)? {
    func named(_ element: AccessibleElement?) -> AccessibleElement? {
        guard let element, element.isControl, element.words != nil else { return nil }
        return element
    }
    if let element = named(AccessibleElement(NSApplication.shared)?.focusedElement) {
        return (element, "the app's focused element")
    }
    if let element = named(proxy.flatMap { AccessibleElement($0) }?.focusedElement) {
        return (element, "the proxy's focused element")
    }
    let controls = accessibleControls(in: window)
    let focused = controls.filter { $0.isFocused }
    if focused.count == 1, let element = named(focused[0]) {
        return (element, "the one control that says it has focus")
    }
    if let frame = proxy?.frameOnScreen {
        let around = controls.filter { $0.frame.insetBy(dx: -8, dy: -8).contains(frame) }
        if around.count == 1, let element = named(around[0]) {
            return (element, "the control the proxy lies within")
        }
    }
    return nil
}

/// What each way saw, for a Tab none of them named.
@MainActor
private func accessibilityReport(window: NSWindow, proxy: NSView?) -> String {
    let controls = accessibleControls(in: window)
    let proxyLine = proxy.map { view in
        let ivars = ivarNames(of: type(of: view))
        return "proxy \(type(of: view)) at \(view.frameOnScreen.map { "\($0)" } ?? "no frame"), "
            + "an element: \(view.isAccessibilityElement()), its focused element: "
            + "\(AccessibleElement(view)?.focusedElement?.summary ?? "none"), its ivars: \(ivars)"
    }
    return [
        proxyLine ?? "no proxy",
        "the app's focused element: \(AccessibleElement(NSApplication.shared)?.focusedElement?.summary ?? "none")",
        "controls: \(controls.isEmpty ? "none" : controls.map { $0.summary }.joined(separator: "; "))",
    ].joined(separator: "; ")
}

/// The buttons and text fields in a window's accessibility tree. Asking for them the first
/// time is what has SwiftUI build its elements.
@MainActor
private func accessibleControls(in window: NSWindow) -> [AccessibleElement] {
    AccessibleElement(window.contentView)?.descendants.filter { $0.isControl } ?? []
}

/// The names of a class's instance variables, Swift's stored properties among them.
private func ivarNames(of type: AnyClass) -> [String] {
    var count: UInt32 = 0
    guard let list = class_copyIvarList(type, &count) else { return [] }
    defer { free(list) }
    return (0..<Int(count)).compactMap { ivar_getName(list[$0]).map { String(cString: $0) } }
}

extension NSView {
    /// The view's frame in screen coordinates, as accessibility gives frames.
    @MainActor fileprivate var frameOnScreen: NSRect? {
        guard let window, !bounds.isEmpty else { return nil }
        return window.convertToScreen(convert(bounds, to: nil))
    }
}

/// An element of the accessibility tree, AppKit's or SwiftUI's, read through the getters
/// every element answers, whichever protocol it declares. Only the main actor reads one.
private struct AccessibleElement {
    let object: NSObject

    init?(_ element: Any?) {
        guard let object = element as? NSObject else { return nil }
        self.object = object
    }

    private func value(_ getter: String, key: String? = nil) -> Any? {
        guard object.responds(to: NSSelectorFromString(getter)) else { return nil }
        return object.value(forKey: key ?? getter)
    }

    var role: String? { value("accessibilityRole") as? String }
    var isControl: Bool { role == NSAccessibility.Role.button.rawValue || role == NSAccessibility.Role.textField.rawValue }
    var kind: String {
        switch role ?? "" {
        case NSAccessibility.Role.button.rawValue: "button"
        case NSAccessibility.Role.textField.rawValue: "text field"
        case "": "element"
        case let other: other
        }
    }

    /// What VoiceOver reads of it: its label, its title, or its value.
    var words: String? {
        ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"]
            .compactMap { value($0) as? String }
            .first { !$0.isEmpty }
    }

    var isFocused: Bool { value("isAccessibilityFocused", key: "accessibilityFocused") as? Bool ?? false }
    var frame: NSRect { (value("accessibilityFrame") as? NSValue)?.rectValue ?? .zero }
    var focusedElement: AccessibleElement? { AccessibleElement(value("accessibilityFocusedUIElement")) }

    /// Every element under it, depth first, as far as a window's tree goes.
    var descendants: [AccessibleElement] {
        var found: [AccessibleElement] = []
        var stack: [(AccessibleElement, Int)] = [(self, 0)]
        while let (element, depth) = stack.popLast(), found.count < 2000 {
            let children = (element.value("accessibilityChildren") as? [Any] ?? []).compactMap { AccessibleElement($0) }
            found += children
            if depth < 40 { stack += children.reversed().map { ($0, depth + 1) } }
        }
        return found
    }

    var summary: String {
        "\(type(of: object)) \(kind) \"\(words ?? "")\" at \(frame), focused: \(isFocused)"
    }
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
