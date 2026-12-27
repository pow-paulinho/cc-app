import AppKit
import CCStudioModel
import CCTerminal
import SwiftUI

/// The Studio's window, opened through the window controller, and the window's own events,
/// heard here and only here, once each: it opened, it came forward after being behind,
/// and it closed. The app hands them on to the board reader, which reads boards only while
/// the window shows them, one at a time and in the order they came. The window's keys are
/// here too: ⌘R reads the board shown again, ⌘[ and Escape go back from a page, ⌘K opens the
/// find panel over it (CC-24), and Return presses the control that has focus, as Space does,
/// so that a row opens its page.
///
/// ``show()`` is every way in: Open CC, a reopen from Finder or the Dock, a launch with a
/// board paired, and the end of the onboarding.
///
/// CC-61: while a session's terminal has the keyboard, Escape and Return are the person's keys
/// to the session, and go on as they came; the window keeps only its shortcuts with ⌘.
@MainActor
public final class CCStudioWindow {
    /// What the app does as the window opens, comes forward and closes. Each runs once the
    /// one before it has finished.
    public typealias Events = StudioWindowEvents

    public let model: any StudioViewModel
    /// ⌘K: opens the find panel over the window. Nil leaves ⌘K to the main menu.
    public var onFind: (@MainActor () -> Void)?
    private let windows: CCWindowController
    private let events: Events
    /// What a session's page shows in its terminal's slot (CC-61).
    private let terminal: StudioSessionTerminal
    private var observers: [any NSObjectProtocol] = []
    private var monitor: Any?
    /// The window went behind another window, or the app behind another app.
    private var isBehind = false
    /// The last event handed to the app, which the next waits for.
    private var delivered: Task<Void, Never>?

    /// A window of `model`'s, whose sessions' pages show their terminals as `terminal` says:
    /// the attach the core names, in the app (CC-61).
    public init(model: any StudioViewModel, windows: CCWindowController, events: Events, terminal: StudioSessionTerminal = .words) {
        self.model = model
        self.windows = windows
        self.events = events
        self.terminal = terminal
    }

    /// The window, while it is open.
    public var window: NSWindow? {
        windows.window(for: CCStudioPage.screen)
    }

    /// Opens the window, or brings it forward if it is open.
    @discardableResult
    public func show() -> NSWindow {
        let isNew = window == nil
        let model = model
        let terminal = terminal
        let shown = windows.show(CCStudioPage.screen) { CCStudioView(model: model).environment(\.studioSessionTerminal, terminal) }
        if isNew {
            hear(shown)
            deliver(events.opened)
        }
        return shown
    }

    /// Closes the window, if it is open.
    public func close() {
        window?.close()
    }

    /// Waits until the app has handled every event of the window so far.
    public func eventsHandled() async {
        await delivered?.value
    }

    private func deliver(_ event: @escaping @MainActor @Sendable () async -> Void) {
        let previous = delivered
        delivered = Task { @MainActor in
            await previous?.value
            await event()
        }
    }

    private func hear(_ window: NSWindow) {
        let center = NotificationCenter.default
        // Posted on the main thread. No queue, so each runs before the call that posted it returns.
        observers = [
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.isBehind = true }
            },
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.becameKey() }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.closed() }
            },
        ]
        // AppKit calls a local monitor on the main thread, as it hands each event on. A click
        // goes on as it came: the monitor only counts it, with each key pressed, so that focus
        // the Studio gives as a panel changes stops at the person's first move.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            let key = KeyEvent(event)
            return MainActor.assumeIsolated {
                guard let self, let event = key.event, let window = self.window, event.window === window else { return key }
                if event.type != .keyUp { CCStudioPage.inputs &+= 1 }
                guard event.type == .keyDown || event.type == .keyUp else { return key }
                return KeyEvent(self.key(event))
            }.event
        }
    }

    private func becameKey() {
        guard isBehind else { return }
        isBehind = false
        deliver(events.cameForward)
    }

    private func closed() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        isBehind = false
        deliver(events.closed)
    }

    /// ⌘R reads the board shown again. ⌘[ and Escape go back from a page, to the page under
    /// it or the room, as Back does. ⌘K opens the find panel. Return and Enter press the
    /// control that has focus, as Space does, but in a field being typed in. ⌘W finds Close
    /// in the main menu, which closes the window. Every other key goes on as it came. In a
    /// session's terminal (CC-61), Escape and Return go on as they came, to the session.
    private func key(_ event: NSEvent) -> NSEvent? {
        // Caps Lock changes no shortcut: ⌘R, ⌘[ and Return work with it on.
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        let letter = event.charactersIgnoringModifiers?.lowercased()
        // CC-61: in a session's terminal the person's keys are the session's, but for the
        // window's shortcuts with ⌘.
        let inTerminal = SessionTerminal.hasKeyboard(in: event.window)
        let isBack =
            (modifiers == .command && (letter == "[" || event.keyCode == Self.leftBracketKey))
            || (!inTerminal && modifiers.subtracting([.function]).isEmpty && event.keyCode == Self.escapeKey)
        if isBack, model.screen.page != nil {
            if event.type == .keyDown { model.back() }
            return nil
        }
        if modifiers == .command, letter == "r" {
            if event.type == .keyDown, let board = model.screen.room?.board {
                model.actions.readAgain(board)
            }
            return nil
        }
        if modifiers == .command, letter == "k", let onFind {
            if event.type == .keyDown { onFind() }
            return nil
        }
        if modifiers == .command, letter == "w" {
            CCMainMenu.addCloseIfMissing(in: NSApplication.shared)
            return event
        }
        let isReturn = event.keyCode == Self.returnKey || event.keyCode == Self.enterKey
        guard isReturn, !inTerminal, modifiers.subtracting([.numericPad, .function]).isEmpty else { return event }
        // A field being typed in, the Board page's search (CC-31): Return is the field's, and
        // a space there would be typed.
        if event.window?.firstResponder is NSText { return event }
        return NSEvent.keyEvent(
            with: event.type, location: event.locationInWindow, modifierFlags: [], timestamp: event.timestamp,
            windowNumber: event.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
            isARepeat: event.isARepeat, keyCode: Self.spaceKey) ?? event
    }

    static let escapeKey: UInt16 = 53
    static let leftBracketKey: UInt16 = 33
    static let returnKey: UInt16 = 36
    static let enterKey: UInt16 = 76
    static let spaceKey: UInt16 = 49
}

/// A key event on its way through a window's monitor, the Studio's or the onboarding's,
/// which AppKit runs on the main thread.
struct KeyEvent: @unchecked Sendable {
    let event: NSEvent?

    init(_ event: NSEvent?) {
        self.event = event
    }
}

extension Appearance {
    /// The appearance AppKit draws in: the Mac's for System, else Aqua or Dark Aqua.
    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// Draws every window of the app in this appearance, at once.
    @MainActor public func apply(to application: NSApplication) {
        application.appearance = nsAppearance
    }
}
