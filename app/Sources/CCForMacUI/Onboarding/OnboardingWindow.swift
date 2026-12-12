import AppKit
import CCStudioModel
import SwiftUI

/// The onboarding's window, opened through the window controller, and its keys. Return
/// presses the window's one primary button wherever the focus is: Continue, or Open CC on
/// the last step, unless the pairing view on the pair step offers a primary button of its
/// own that can be pressed, Ask for a code once a name is in the board's field or Open
/// Connect a machine, which then takes Return as it does in its own window. SwiftUI's
/// buttons answer Space, so Space presses the control that has focus, and picks an
/// appearance. ⌘W closes the window.
@MainActor
public final class CCOnboardingWindow {
    public let model: OnboardingModel
    private let windows: CCWindowController
    private var observer: (any NSObjectProtocol)?
    private var monitor: Any?
    /// Return went down while Continue took it: its key up goes no further either.
    private var tookReturn = false

    public init(model: OnboardingModel, windows: CCWindowController) {
        self.model = model
        self.windows = windows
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

    /// Return and Enter press Continue while it is the window's primary button and can be
    /// pressed, and go on as they came otherwise. ⌘W finds Close in the main menu, which
    /// closes the window. Every other key goes on as it came.
    private func key(_ event: NSEvent) -> NSEvent? {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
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
