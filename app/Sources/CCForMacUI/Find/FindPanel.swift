import AppKit
import CCStudioModel
import SwiftUI

/// ⌘K's panel (CC-24): a borderless window, with no title bar, that floats centred over the
/// Studio, or over the screen the pointer is on while the Studio is closed, with the find
/// card in it. Each opening starts with an empty field that has focus. Up and Down move the
/// selection, Return opens it, Escape closes the panel, and so does the panel losing the
/// keyboard, a click elsewhere. It appears and goes at once, with no animation at all, so
/// Reduce Motion has nothing to stop. The model decides everything; this only shows it and
/// hands it the keys.
@MainActor
public final class CCFindPanel {
    public let model: any FindViewModel
    /// The window the panel centres over while it is on screen: the Studio's.
    private let anchor: @MainActor () -> NSWindow?
    private var panel: CCFindWindow?
    private var monitor: Any?
    private var observer: (any NSObjectProtocol)?

    /// A panel that shows `model`, centred over `anchor`'s window while there is one.
    public init(model: any FindViewModel, over anchor: @escaping @MainActor () -> NSWindow?) {
        self.model = model
        self.anchor = anchor
    }

    /// Opens the panel with an empty field, or brings it to the front while it is open. The
    /// caller brings the app forward first, as Find… in CC's menu does.
    public func show() {
        if let panel, panel.isVisible {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = self.panel ?? Self.make()
        self.panel = panel
        model.opened()
        // A new card for each opening: its field takes focus as it appears, with no focus
        // outline until a key moves focus (CC-76).
        CCFocusVisibility.shared.windowOpened()
        panel.contentView = NSHostingView(rootView: CCFindView(model: model))
        place(panel)
        listen(to: panel)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Takes the panel off screen, if it is on it: the model's close comes here. Its card
    /// stays until the next opening replaces it: a click on a row closes the panel from
    /// inside the card's own button.
    public func hide() {
        stopListening()
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private static func make() -> CCFindWindow {
        let panel = CCFindWindow(
            contentRect: CGRect(origin: .zero, size: CCFindPage.size), styleMask: [.borderless], backing: .buffered,
            defer: false)
        // The title is not drawn: VoiceOver reads it.
        panel.title = CCFindPage.screen.title
        panel.identifier = NSUserInterfaceItemIdentifier(CCFindPage.screen.id)
        panel.isFloatingPanel = true
        panel.level = .floating
        // The card draws its own ground, border and shadow (shadow-lg), inside the panel's
        // margin: the panel itself is clear, and casts none.
        panel.isOpaque = false
        panel.backgroundColor = NSColor.clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        // The panel closes as it loses the keyboard, which it does as the app goes behind:
        // AppKit is not to hide it, and show it again as the app comes back.
        panel.hidesOnDeactivate = false
        // No animation as it appears or goes: at once, with Reduce Motion on or off.
        panel.animationBehavior = .none
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        return panel
    }

    /// Centres the panel over the Studio, or over the screen the pointer is on, inside that
    /// screen's visible part.
    private func place(_ panel: NSWindow) {
        let size = panel.frame.size
        let mouse = NSEvent.mouseLocation
        let pointerScreen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        let area: CGRect
        if let studio = anchor(), studio.isVisible, !studio.isMiniaturized {
            area = studio.frame
        } else {
            area = pointerScreen?.visibleFrame ?? CGRect(origin: .zero, size: size)
        }
        var origin = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        let middle = CGPoint(x: area.midX, y: area.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(middle) }) ?? pointerScreen
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
            origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        }
        panel.setFrameOrigin(origin)
    }

    private func listen(to panel: NSWindow) {
        stopListening()
        // Posted on the main thread, as the panel loses the keyboard: a click elsewhere, another
        // window or app brought forward. No queue, so it runs before the call that posted it returns.
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        // AppKit calls a local monitor on the main thread, as it hands each event on, before
        // the field sees it: the keys work whichever view of the panel has focus.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let key = KeyEvent(event)
            return MainActor.assumeIsolated {
                guard let self, let event = key.event, let panel = self.panel, event.window === panel else { return key }
                return KeyEvent(self.key(event, in: panel))
            }.event
        }
    }

    private func stopListening() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    /// Closes the panel through the model, which forgets the query, and takes it off screen.
    private func dismiss() {
        model.close()
        hide()
    }

    /// Up and Down move the selection, Return and Enter open it, Escape, ⌘W and ⌘K close the
    /// panel. Every other key goes on to the field as it came, and so does each of these while
    /// an input method is composing in the field: Return then ends the composition.
    private func key(_ event: NSEvent, in panel: NSWindow) -> NSEvent? {
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
        // Caps Lock changes nothing, and the arrows carry the numeric pad's and the function
        // keys' flags.
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let letter = event.charactersIgnoringModifiers?.lowercased()
        if modifiers == .command, letter == "w" || letter == "k" {
            dismiss()
            return nil
        }
        guard modifiers.isEmpty else { return event }
        switch event.keyCode {
        case Self.upKey: model.move(.up)
        case Self.downKey: model.move(.down)
        case CCStudioWindow.returnKey, CCStudioWindow.enterKey: model.openSelected()
        case CCStudioWindow.escapeKey: dismiss()
        default: return event
        }
        return nil
    }

    static let upKey: UInt16 = 126
    static let downKey: UInt16 = 125
}

/// The panel's window. A borderless window takes no keys unless it says it can: this one
/// takes them, for its field, and never becomes the main window, which stays the Studio.
final class CCFindWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
