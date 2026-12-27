import AppKit
import CCForMacUI

/// Presses keys in a window of this process, as AppKit delivers a key a person presses:
/// each key down and up goes on this app's own event queue, comes off it, and goes through
/// `NSApp.sendEvent` to the key window, so that it is AppKit's current event while it is
/// handed on, as a key a person presses is. It reports which element has focus. It reaches
/// only this process's own windows: nothing here posts an event to the system, and nothing
/// can reach another app.
///
/// Every call that may stop the main run loop, activating the app, making the window key
/// and sending an event, runs in an activation of the loop of its own
/// (``CCScreenRenderer/nested(_:)``), so that a stop AppKit makes there ends that one.
@MainActor
struct WindowKeys {
    enum Key {
        case tab
        case `return`
        /// The space bar: it presses the button that has focus.
        case space
        case escape
        /// The V key: with Command, Paste.
        case v
        /// The W key: with Command, Close.
        case w
        /// The R key: with Command, the Studio reads its board again.
        case r
        /// The [ key: with Command, the Studio goes back from a page.
        case leftBracket

        var code: UInt16 {
            switch self {
            case .tab: 48
            case .return: 36
            case .space: 49
            case .escape: 53
            case .v: 9
            case .w: 13
            case .r: 15
            case .leftBracket: 33
            }
        }

        var characters: String {
            switch self {
            case .tab: "\t"
            case .return: "\r"
            case .space: " "
            case .escape: "\u{1B}"
            case .v: "v"
            case .w: "w"
            case .r: "r"
            case .leftBracket: "["
            }
        }
    }

    let window: NSWindow
    /// The keys pressed while the app had no key window, each of which went to no window: as
    /// another app kept the front, or a person at the Mac clicked one (CC-81).
    let lost = LostKeys()

    /// Presses a key, then lets AppKit and SwiftUI answer it for `settling`. Each event goes on
    /// the front of this app's queue and is taken off it again before `NSApp.sendEvent` hands
    /// it on: AppKit reads its current event, the one last taken off the queue, as it handles
    /// some keys. A shorter `settling` presses the next key as quickly as a person who knows
    /// the window does. A key goes to the active app's key window, so an app that went to the
    /// back, or has no key window, is brought forward again first (``keepForward(before:)``).
    /// A key pressed while it still has none goes to no window: it is noted in ``lost`` and in
    /// the test log, for the test that fails to say so.
    func press(_ key: Key, modifiers: NSEvent.ModifierFlags = [], settling: Duration = .milliseconds(300)) async {
        let application = NSApplication.shared
        await keepForward(before: key)
        if !(application.isActive && application.keyWindow != nil) {
            let words: [(NSEvent.ModifierFlags, String)] = [
                (.command, "Command"), (.shift, "Shift"), (.option, "Option"), (.control, "Control"), (.capsLock, "Caps Lock"),
            ]
            let held = words.filter { modifiers.contains($0.0) }.map(\.1)
            let name = held.isEmpty ? "\(key)" : "\(key) with \(held.joined(separator: " and "))"
            lost.note(name)
            report("pressed \(name) while the app had no key window, so it went to none: \(diagnosis)")
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let name = type == .keyDown ? "key down" : "key up"
            guard
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: key.characters, charactersIgnoringModifiers: key.characters, isARepeat: false,
                    keyCode: key.code)
            else {
                report("AppKit made no \(name) event for \(key)")
                continue
            }
            application.postEvent(event, atStart: true)
            let mask: NSEvent.EventTypeMask = type == .keyDown ? .keyDown : .keyUp
            guard
                let taken = application.nextEvent(
                    matching: mask, until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true)
            else {
                report("the \(name) event for \(key) did not come off the queue")
                continue
            }
            CCScreenRenderer.nested { application.sendEvent(taken) }
        }
        await CCScreenRenderer.settle(for: settling)
    }

    /// Makes the window the key window of the active app, which key events go to, waiting up
    /// to `timeout`. The controller has asked the system to bring the app forward. Where the
    /// system keeps another app in front, as on a CI runner, where Finder stays active, or on
    /// a Mac someone is using, the older call that insists does, and AppKit's events are
    /// handed on for a second while it brings the app forward.
    ///
    /// The window can be key while the app is not active: AppKit keeps it key for when the
    /// app comes forward. Keys pressed then went nowhere, and each Tab left focus where it
    /// was (CC-44), so a key window of an app in the back is brought forward as well.
    ///
    /// And the window can be key in the active app for a moment only. The controller makes
    /// the app an accessory as its last window closes, and the system sends the app to the
    /// back a moment later: after the next window, opened at once as the next test or state
    /// opens it, took the keys. Each such window then had none, and every key it was given
    /// went nowhere: every other state of the Tab tests failed so (CC-45). So a window that
    /// is key at once is held for a second, AppKit's events handed on, and brought forward
    /// again if the app went to the back meanwhile. The system seldom brings the app forward
    /// on the controller's request alone, so half a second goes to that, not more.
    func makeKey(within timeout: Duration = waitLimit) async -> Bool {
        let application = NSApplication.shared
        if await poll(within: .milliseconds(500), until: { application.isActive && window.isKeyWindow }) {
            pump(for: .seconds(1))
            if application.isActive && window.isKeyWindow {
                report("key after the controller asked the system to bring the app forward, and still a second later")
                return true
            }
            report("key after the controller asked the system to bring the app forward, then in the back: \(diagnosis)")
        }
        let wasKey = window.isKeyWindow
        CCScreenRenderer.nested {
            application.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        pump(for: .seconds(1))
        let isKey = await poll(within: timeout, until: { application.isActive && window.isKeyWindow })
        let after = wasKey ? "activate(ignoringOtherApps:), key but in an app in the back before it" : "activate(ignoringOtherApps:)"
        report(isKey ? "key after \(after)" : "never key in the active app: \(diagnosis)")
        return isKey
    }

    /// Brings the app forward again before a key, where it went to the back after the window
    /// was made key: as the system sends it a moment after the controller made it an
    /// accessory, or as a person at the Mac clicks another app. A key of an app in the back
    /// goes to no window, as does a key of an active app with no key window (CC-81). The older
    /// call that insists gives the keys back to the window that had them, a sheet on it
    /// included; only where no window has them is this one made key. The test log says each
    /// time it was needed. A window that closed stays closed.
    private func keepForward(before key: Key) async {
        let application = NSApplication.shared
        guard window.isVisible, !(application.isActive && application.keyWindow != nil) else { return }
        report("before \(key), the app was in the back or had no key window: \(diagnosis)")
        CCScreenRenderer.nested { application.activate(ignoringOtherApps: true) }
        pump(for: .milliseconds(500))
        if application.keyWindow == nil {
            CCScreenRenderer.nested { window.makeKeyAndOrderFront(nil) }
            pump(for: .milliseconds(500))
        }
        // Two seconds, not `waitLimit`: this fails nothing, and runs before every key while the app
        // is in the back. The test's own wait after the key is the one that fails.
        let isForward = await poll(within: .seconds(2), until: { application.isActive && application.keyWindow != nil })
        report(
            isForward
                ? "before \(key), forward again, with the keys in \(application.keyWindow?.title ?? "none")"
                : "before \(key), still in the back: \(diagnosis)")
    }

    /// Hands AppKit's events on for a while without letting the main actor go: the run loop
    /// runs only inside this call, and each event is handed on in an activation of its own.
    private func pump(for duration: Duration) {
        let application = NSApplication.shared
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: duration)
        while clock.now < end {
            if let event = application.nextEvent(
                matching: .any, until: Date(timeIntervalSinceNow: 0.01), inMode: .default, dequeue: true)
            {
                CCScreenRenderer.nested { application.sendEvent(event) }
            }
        }
    }

    /// A line in the test log about how the window became key, for a run that needs reading.
    private func report(_ line: String) {
        FileHandle.standardError.write(Data("WindowKeys: \(window.title): \(line)\n".utf8))
    }

    /// The element that has focus: the window's first responder, or for text being edited,
    /// the text field it is in.
    var focus: Focus {
        guard let responder = window.firstResponder else { return Focus(element: "nothing", text: nil, view: nil) }
        if let editor = responder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSTextField {
            return Focus(element: "text field", text: editor.string, view: field)
        }
        switch responder {
        case let field as NSTextField: return Focus(element: "text field", text: field.stringValue, view: field)
        case let button as NSButton: return Focus(element: "button", text: button.title, view: button)
        case let table as NSTableView: return Focus(element: "table", text: nil, view: table)
        case is NSWindow: return Focus(element: "the window", text: nil, view: nil)
        case let view as NSView: return Focus(element: "view", text: nil, view: view)
        default: return Focus(element: String(describing: type(of: responder)), text: nil, view: nil)
        }
    }

    /// What the app and the window say about key status, for a test that fails.
    var diagnosis: String {
        let application = NSApplication.shared
        return "active: \(application.isActive), policy: \(application.activationPolicy().name), "
            + "key window: \(application.keyWindow?.title ?? "none"), this window key: \(window.isKeyWindow), "
            + "visible: \(window.isVisible), focus: \(focus), "
            + "default button: \(window.defaultButtonCell.map { "\"\(String(describing: $0.title))\"" } ?? "none")"
    }
}

/// The keys a ``WindowKeys`` pressed while the app had no key window, each with its modifiers:
/// each went to no window. A class, so that every copy of the keys notes in one list.
@MainActor
final class LostKeys {
    private(set) var keys: [String] = []

    nonisolated init() {}

    func note(_ key: String) {
        keys.append(key)
    }
}

/// The element that has focus in a window.
struct Focus: CustomStringConvertible {
    /// What it is: a text field, a button, a table.
    let element: String
    /// Its text: a field's contents, a button's title.
    let text: String?
    let view: NSView?

    var description: String {
        let kind = view.map { " (\(type(of: $0)))" } ?? ""
        return "\(element)\(kind)\(text.map { ": \"\($0)\"" } ?? "")"
    }
}

/// Lets AppKit and SwiftUI run until `condition` holds or `timeout` passes. True if it held.
@MainActor
func poll(within timeout: Duration, until condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let end = clock.now.advanced(by: timeout)
    while !condition() {
        if clock.now >= end { return false }
        await CCScreenRenderer.settle(for: .milliseconds(50))
    }
    return true
}
