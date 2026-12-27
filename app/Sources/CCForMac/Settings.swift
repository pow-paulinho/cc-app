import AppKit
import CCForMacUI
import CCStudioModel
import Combine
import os

/// What the app says of Settings: the tab it opened at, and what its General tab shows, which
/// app/scripts/appearance-smoke.sh reads. Never an address, a path or a key.
@MainActor private let log = Logger(subsystem: "com.commitcycle.mac", category: "settings")

/// Settings (CC-77): one window, as Mac apps have it, of four tabs: General, the appearance and
/// Show the Island; Account, the Account window's view on the app's account flow; Notifications,
/// the Notifications window's on its notifier; and Tools, claude, codex and cycle as the sessions
/// page shows them. ⌘, opens it from any of the app's windows, and Settings… from CC's menu, at
/// the tab it showed last; CC's menu's account row and Notifications…, and the Studio's This Mac
/// card's Notifications…, open it at their tabs.
///
/// Each tab reads and writes what it did before Settings: the appearance the app's one store,
/// which the onboarding shares, applied to every window at once; Show the Island the Island's
/// store, through the Island, which CC's menu sets too; the account flow the Keychain; the
/// notifier the notifications' settings; and Choose… the sessions page's open panel, over this
/// window, which keeps the file as the page does. A change made elsewhere shows here at once.
///
/// It is a window of the app's own, opened through the window controller, and not SwiftUI's
/// Settings scene. The scene opens one way on macOS 13, a `showSettingsWindow:` action the
/// system refuses on 14 and later, and another there, `SettingsLink` or the `openSettings`
/// action, which only a SwiftUI view's environment holds: neither the AppKit windows' main menu
/// nor CC's menu's actions could open it on every version. Through the controller it opens one
/// way on all of them, brings the app forward as a menu bar app must, gives it the Edit menu its
/// fields need to paste and Close, and is drawn and walked by RenderScreens as every other window.
@MainActor
final class AppSettings {
    let model: SettingsModel
    private let windows: CCWindowController
    private var island: AnyCancellable?
    /// The Settings window's close, which the tab it showed hears of (CC-75's Account tab).
    private var closing: (any NSObjectProtocol)?

    init(
        appearance: AppAppearance, island: AppIsland, account: AppAccount, notifications: AppNotifications, studio: AppStudio,
        windows: CCWindowController
    ) {
        self.windows = windows
        let over: @MainActor @Sendable () -> NSWindow? = { [weak windows] in windows?.window(for: CCSettingsPage.screen) }
        let model = SettingsModel(
            appearance: appearance.store, island: island.store, account: account.flow, notifications: notifications.window,
            mac: studio.model.state.mac,
            actions: SettingsActions(
                setAppearance: { [weak appearance] in appearance?.applied($0, in: .settings) },
                showIsland: { [weak island] in island?.choose($0, in: AppearancePlace.settings.rawValue) },
                choose: { [weak studio] in studio?.choose($0, over: over) },
                lookForPrograms: { [weak studio] in studio?.lookForPrograms() },
                accountShown: { [weak account] in account?.shown() },
                accountHidden: { [weak account] in account?.hidden() },
                notificationsShown: { [weak notifications] in notifications?.shown() }))
        self.model = model
        // A choice made in the onboarding shows in General at once.
        appearance.listen(as: .settings) { [weak model] in model?.appearanceChanged() }
        // Show the Island turned on or off in CC's menu: the Island keeps it in the store before it
        // publishes, so General reads it as it hears.
        self.island = island.$isShown.sink { [weak model] _ in
            MainActor.assumeIsolated { model?.islandChanged() }
        }
        // This Mac as the Studio holds it: a program found, or a file chosen, shows in Tools.
        let shown = studio.model
        shown.observe { [weak model, weak shown] in
            guard let model, let shown else { return }
            model.macChanged(shown.state.mac)
        }
        // ⌘, from any of the app's windows: the main menu keeps Settings… while one is open.
        CCMainMenu.settings = CCMenuCommand { [weak self] in self?.show() }
    }

    /// Opens Settings at `tab`, or at the tab it showed last, or brings it forward there: the
    /// app comes forward with it.
    func show(_ tab: SettingsTab? = nil) {
        let model = model
        let window = windows.show(CCSettingsPage.screen) { CCSettingsView(model: model) }
        if closing == nil {
            // Posted on the main thread as the window closes, whoever closes it, as the Account
            // window's close was (CC-75).
            closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.closed() }
            }
        }
        model.show(tab)
        let general = model.screen.general
        let chosen = general.appearances.first(where: \.isSelected)?.appearance.rawValue ?? "none"
        log.notice(
            "settings: opened at \(model.tab.rawValue, privacy: .public); General shows \(chosen, privacy: .public) chosen and the Island \(general.island.isOn ? "shown" : "off", privacy: .public)")
    }

    /// The window closed: the tab it showed hears it, and the next one opens at that tab.
    private func closed() {
        if let closing { NotificationCenter.default.removeObserver(closing) }
        closing = nil
        model.closed()
        log.notice("settings: closed at \(self.model.tab.rawValue, privacy: .public)")
    }
}
