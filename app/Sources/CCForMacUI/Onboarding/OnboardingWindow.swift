import AppKit
import CCStudioModel
import SwiftUI

/// The onboarding's window, opened through the window controller, and its keys. Return
/// presses the window's one primary button wherever the focus is: Continue, or Open CC on
/// the last step, unless the pairing view on the pair step offers a primary button of its
/// own that can be pressed, Ask for a code once a name is in the board's field or Open
/// Connect a machine, which then takes Return as it does in its own window. SwiftUI's
/// buttons answer Space, so Space presses the control that has focus: a Choose… of the tools
/// or the repositories, or a world or an appearance, which it picks (CC-68). ⌘W closes the
/// window.
///
/// As the pair step appears, the board's field has the focus, as in the pairing window.
@MainActor
public final class CCOnboardingWindow {
    public let model: OnboardingModel
    private let windows: CCWindowController
    private var observer: (any NSObjectProtocol)?
    private var monitor: Any?
    /// Return went down while Continue took it: its key up goes no further either.
    private var tookReturn = false
    /// A key went down since the step last changed.
    private var keyPressedOnThisStep = false

    public init(model: OnboardingModel, windows: CCWindowController) {
        self.model = model
        self.windows = windows
        model.onStepChange = { [weak self] step in
            guard let self else { return }
            self.keyPressedOnThisStep = false
            if step == .pair { self.focusTheBoardField() }
        }
    }

    /// The window, while it is open.
    public var window: NSWindow? {
        windows.window(for: CCOnboardingPage.screen)
    }

    /// Opens the window at the model's step, or brings it forward if it is open.
    @discardableResult
    public func show() -> NSWindow {
        let isNew = window == nil
        let model = model
        let shown = windows.show(CCOnboardingPage.screen) { CCOnboardingView(model: model) }
        if isNew {
            hear(shown)
        }
        return shown
    }

    /// Closes the window, if it is open.
    public func close() {
        window?.close()
    }

    private func hear(_ window: NSWindow) {
        // Posted on the main thread, with no queue, so it runs before the window has closed.
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.closed() }
        }
        // AppKit calls a local monitor on the main thread, as it hands each event on.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let key = KeyEvent(event)
            return MainActor.assumeIsolated {
                guard let self, let event = key.event, let window = self.window, event.window === window else { return key }
                return KeyEvent(self.key(event))
            }.event
        }
    }

    private func closed() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        tookReturn = false
    }

    /// Gives the board's field the focus once SwiftUI has drawn the pair step, unless
    /// something has it or a key was pressed first. The pairing view asks SwiftUI for the
    /// focus as it appears, as in its own window, but SwiftUI moves it only while the focus
    /// is already in the window's content. Here the step can come from no focus at all: the
    /// window has just opened, and Return, or a click, pressed Continue.
    private func focusTheBoardField() {
        Task { @MainActor [weak self] in
            for attempt in 0..<20 {
                try? await Task.sleep(for: .milliseconds(attempt == 0 ? 0 : 50))
                guard let self, self.model.step == .pair, !self.keyPressedOnThisStep, let window = self.window else {
                    return
                }
                // A field has the focus already, the board's or one the person clicked.
                if window.firstResponder is NSText { return }
                if let field = Self.editableField(in: window.contentView) {
                    window.makeFirstResponder(field)
                    return
                }
            }
        }
    }

    /// The first field in `view` a person can type in: on the pair step, the board's.
    private static func editableField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable, field.isEnabled, !field.isHidden { return field }
        for subview in view.subviews {
            if let field = editableField(in: subview) { return field }
        }
        return nil
    }

    /// Return and Enter press Continue while it is the window's primary button and can be
    /// pressed, and go on as they came otherwise. ⌘W finds Close in the main menu, which
    /// closes the window. Every other key goes on as it came.
    private func key(_ event: NSEvent) -> NSEvent? {
        if event.type == .keyDown { keyPressedOnThisStep = true }
        // Caps Lock changes no shortcut, as in the Studio's window.
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            CCMainMenu.addCloseIfMissing(in: NSApplication.shared)
            return event
        }
        let isReturn = event.keyCode == CCStudioWindow.returnKey || event.keyCode == CCStudioWindow.enterKey
        guard isReturn, modifiers.subtracting([.numericPad, .function]).isEmpty else { return event }
        if event.type == .keyUp {
            defer { tookReturn = false }
            return tookReturn ? nil : event
        }
        // A Return held down presses Continue once.
        if event.isARepeat, tookReturn { return nil }
        guard model.returnPressesContinue else { return event }
        tookReturn = true
        model.next()
        return nil
    }
}
