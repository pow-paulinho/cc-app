import AppKit
import SwiftUI

/// Opens the app's screens in windows, and keeps the app's activation policy in step with
/// them. The app delegate owns one.
///
/// Every screen opens one way: ``show(_:content:)`` makes the screen's window the first
/// time, with its SwiftUI view in an NSHostingView (``CCScreenWindow``), and brings it
/// forward every time. While any of these windows is open, the app uses the regular
/// activation policy, so it has a Dock icon, with the app icon from its bundle, an app menu
/// and the standard Edit shortcuts, and Close, Command-W, in its main menu whenever one of
/// them is key. Once the last one closes, the app is an accessory again: the menu bar item
/// and the core carry on, as they did before the window opened.
///
/// ```swift
/// windows.show(CCPairingPage.screen) { CCPairingView(model: pairing) }
/// ```
@MainActor
public final class CCWindowController {
    private var windows: [String: NSWindow] = [:]
    private var observers: [String: [any NSObjectProtocol]] = [:]

    public init() {}

    /// The ids of the screens whose windows are open, in order.
    public var openScreens: [String] { windows.keys.sorted() }

    /// The screen's window, while it is open.
    public func window(for screen: CCScreen) -> NSWindow? {
        windows[screen.id]
    }

    /// Shows a screen: makes its window the first time, from `content`, and brings the window
    /// forward every time. The app uses the regular activation policy from now until the last
    /// window closes.
    @discardableResult
    public func show<Content: View>(_ screen: CCScreen, @ViewBuilder content: () -> Content) -> NSWindow {
        let application = NSApplication.shared
        let window = windows[screen.id] ?? open(screen, content: content())
        if application.activationPolicy() != .regular {
            application.setActivationPolicy(.regular)
        }
        CCMainMenu.installIfMissing(in: application)
        CCMainMenu.addCloseIfMissing(in: application)
        window.makeKeyAndOrderFront(nil)
        Self.bringForward(application)
        return window
    }

    /// Shows a state of a catalog entry, its first when `state` is nil, with its fixture data.
    /// Nil when the entry has no such state.
    @discardableResult
    public func show(_ entry: CCCatalogEntry, state name: String? = nil) -> NSWindow? {
        let state: CCCatalogState?
        if let name {
            state = entry.state(named: name)
        } else {
            state = entry.states.first
        }
        guard let state else { return nil }
        return show(entry.screen) { state.view() }
    }

    /// Closes the screen's window, if it is open.
    public func close(_ screen: CCScreen) {
        windows[screen.id]?.close()
    }

    /// Closes every window this controller opened.
    public func closeAll() {
        for id in openScreens {
            windows[id]?.close()
        }
    }

    /// Brings the app forward: `activate()` on macOS 14 and later, which asks the system to
    /// make the app active, and `activate(ignoringOtherApps:)` on macOS 13.
    public static func bringForward(_ application: NSApplication) {
        if #available(macOS 14, *) {
            application.activate()
        } else {
            application.activate(ignoringOtherApps: true)
        }
    }

    private func open<Content: View>(_ screen: CCScreen, content: Content) -> NSWindow {
        let window = CCScreenWindow.make(screen, content: content)
        let id = screen.id
        windows[id] = window
        let center = NotificationCenter.default
        observers[id] = [
            // Posted on the main thread, as the window closes, whoever closes it: the close
            // button, Command-W, or `close(_:)`. No queue, so it runs before close() returns.
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.closed(id)
                }
            },
            // SwiftUI can make its main menu again while the app runs, without the Close it
            // was given: it is given Close again each time one of these windows is key.
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: nil) { _ in
                MainActor.assumeIsolated {
                    CCMainMenu.addCloseIfMissing(in: NSApplication.shared)
                }
            },
        ]
        return window
    }

    private func closed(_ id: String) {
        windows[id] = nil
        for observer in observers.removeValue(forKey: id) ?? [] {
            NotificationCenter.default.removeObserver(observer)
        }
        if windows.isEmpty {
            NSApplication.shared.setActivationPolicy(.accessory)
        }
    }
}

extension NSApplication.ActivationPolicy {
    /// The policy's name, for logs and test reports.
    public var name: String {
        switch self {
        case .regular: "regular"
        case .accessory: "accessory"
        case .prohibited: "prohibited"
        @unknown default: "unknown (\(rawValue))"
        }
    }
}
