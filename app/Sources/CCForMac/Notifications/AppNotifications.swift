import AppKit
import CCForMacUI
import CCStudioModel
import os
import UserNotifications

/// What the app says of its notifications: that the window opened, and what System Settings
/// allows. Never a title, a body or a key.
@MainActor private let log = Logger(subsystem: "com.commitcycle.mac", category: "notifications")

/// CC's notifications (CC-7), and the Notifications window: the notifier on the Studio's
/// model, which the board reader feeds, so that it reads nothing of its own; macOS's
/// notification center behind it; the ledger of what it notified in Application Support;
/// and which kinds are off per board in the app's defaults. A click on a notification opens
/// its page in the Studio (``NotificationClicks``).
///
/// It asks whether CC may notify at the first notification, or as a kind is turned on, and
/// never while the onboarding is open: a launch with no board paired asks nothing.
@MainActor
final class AppNotifications {
    let notifier: Notifier
    /// The Notifications window's model.
    let window: NotificationsWindowModel
    private let windows: CCWindowController
    /// What makes it read again what System Settings allows: the app coming forward, a menu
    /// opening, CC's among them, and another app coming forward, System Settings left.
    private var rereads: [any NSObjectProtocol] = []

    /// The app's identifier, under which the ledger is kept in Application Support.
    static let bundleIdentifier = "com.commitcycle.mac"

    /// The address of the system's Notifications settings: a pane of the Mac's own, which
    /// System Settings opens. Not a web page, not a ``Place``, and never the console.
    static let systemSettings = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")

    /// Whether the app runs from its bundle: outside it, from `swift run`, macOS has no
    /// notification center for it, and asking for one ends the app.
    static var isBundled: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// Makes `clicks` macOS's delegate for CC's notifications. Called before the app finishes
    /// launching, so that the click that launched it is handed over.
    static func listen(_ clicks: NotificationClicks) {
        guard isBundled else { return }
        UNUserNotificationCenter.current().delegate = clicks
    }

    /// The notifications of the Studio's `model`. `mayAsk` says whether macOS may ask now.
    init(model: StudioModel, windows: CCWindowController, mayAsk: @escaping @MainActor () -> Bool) {
        self.windows = windows
        let center: any CCNotificationCenter
        if Self.isBundled {
            center = SystemNotificationCenter(center: UNUserNotificationCenter.current())
        } else {
            center = NoNotificationCenter()
        }
        // Kept in memory only if the Mac has no Application Support folder to keep it in.
        let store: any NotificationLedgerStore
        if let file = NotificationLedgerFile.application(bundleIdentifier: Self.bundleIdentifier) {
            store = file
        } else {
            store = NotificationLedgerMemory()
        }
        let notifier = Notifier(
            center: center, store: store, settings: NotificationSettingsStore(defaults: .standard), mayAsk: mayAsk)
        self.notifier = notifier
        window = NotificationsWindowModel(notifier: notifier, openSystemSettings: { AppNotifications.openSystemSettings() })
        notifier.watch(model)
        // What System Settings allows now, for the window and the menu: as the app comes
        // forward; as a menu opens, since opening the menu bar item's does not make CC the
        // active app; and as another app comes forward, which it does as System Settings is left.
        rereads = [
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak notifier] _ in
                MainActor.assumeIsolated { notifier?.rereadAuthorization() }
            },
            NotificationCenter.default.addObserver(
                forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
            ) { [weak notifier] _ in
                MainActor.assumeIsolated { notifier?.rereadAuthorization() }
            },
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak notifier] _ in
                MainActor.assumeIsolated { notifier?.rereadAuthorization() }
            },
        ]
    }

    /// Opens the Notifications window, or brings it forward: from CC's menu and from the
    /// Studio's This Mac card.
    func show() {
        let model = window
        windows.show(CCNotificationsPage.screen) { CCNotificationsView(model: model) }
        notifier.rereadAuthorization()
        log.notice("notifications: the window opened; System Settings has them \(self.notifier.authorization.rawValue, privacy: .public)")
    }

    /// Opens the system's Notifications settings, where a person turns CC's notifications on.
    static func openSystemSettings() {
        guard let url = systemSettings else { return }
        _ = NSWorkspace.shared.open(url)
    }
}
