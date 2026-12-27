import AppKit
import CCPairing
import CCStudioModel
import SwiftUI

/// CC's menu: what ``MenuPresenter`` makes of the Studio's one state, and what each of its
/// rows does. It reads nothing itself: the Studio's model is fed by the board reader's
/// poll, which follows every board while no window is open, and the menu shows that model.
@MainActor
final class AppMenu: ObservableObject {
    @Published private(set) var screen: MenuScreen
    private let studio: AppStudio
    private let pairing: AppPairing
    private let notifications: AppNotifications
    private let island: AppIsland
    private let account: AppAccount
    private var keyed: [BoardName]

    init(
        core: CoreModel, studio: AppStudio, pairing: AppPairing, notifications: AppNotifications, island: AppIsland,
        account: AppAccount
    ) {
        self.studio = studio
        self.pairing = pairing
        self.notifications = notifications
        self.island = island
        self.account = account
        keyed = core.boards
        screen = studio.model.menu(keyed: core.boards, notificationsDenied: notifications.notifier.authorization == .denied)
        studio.model.observe { [weak self] in self?.update() }
        // System Settings turned CC's notifications off or on: the menu says so.
        notifications.notifier.observe { [weak self] in self?.update() }
        core.boardsChanged = { [weak self] boards in
            self?.keyed = boards
            self?.update()
        }
    }

    private func update() {
        let next = studio.model.menu(keyed: keyed, notificationsDenied: notifications.notifier.authorization == .denied)
        if next != screen { screen = next }
    }

    /// Does what a row does. A place opens through the Studio's own action, the one route
    /// every place takes: the Studio comes forward at its page.
    func perform(_ action: MenuAction) {
        switch action {
        case .openStudio: studio.show()
        case .find: studio.find()
        case .openIsland: island.openFromTheKeyboard()
        case .open(let place): studio.open(place)
        case .showPairing: pairing.showPairing()
        case .unpair(let board): pairing.showUnpair(board)
        case .showNotifications: notifications.show()
        case .openNotificationSettings: AppNotifications.openSystemSettings()
        case .showAccount: account.show()
        case .quit: NSApplication.shared.terminate(nil)
        case .compose(let kind): studio.compose(kind)
        }
    }
}

/// The menu of CC's menu bar item: Open CC first; a section per board, its row opening the
/// board, its parts and what stops them being current, its rows and its Board page; Pair a
/// board… and Unpair; the core's state, Set up CC for Mac…, Notifications…, with a line while
/// System Settings has them off, Show the Island and Appearance; and Quit CC. macOS draws it
/// and moves through it with the keyboard and VoiceOver; every word comes from the
/// presenter, tested on Linux.
struct CoreMenu: View {
    @ObservedObject var core: CoreModel
    @ObservedObject var menu: AppMenu
    let onboarding: AppOnboarding
    @ObservedObject var appearance: AppAppearance
    @ObservedObject var island: AppIsland

    var body: some View {
        let screen = menu.screen
        let copy = onboarding.model.copy
        row(screen.openStudio)
        // Find…: the find panel over the Studio, the app brought forward first (CC-24). ⌘K
        // works while the menu is open; it is no shortcut outside the app.
        row(screen.find)
            .keyboardShortcut("k")
        // Open the Island, while it shows (CC-28): its shortcut works wherever the keyboard is.
        if island.isShown {
            row(screen.openIsland)
                .keyboardShortcut("i", modifiers: [.command, .option, .control])
        }
        Divider()
        if let empty = screen.empty {
            Text(empty)
        }
        ForEach(screen.sections) { section in
            row(section.header)
            if let parts = section.parts {
                Text(parts)
            }
            if let status = section.status {
                Text(status)
            }
            ForEach(Array(section.rows.enumerated()), id: \.offset) { _, item in
                row(item)
            }
            // The board's Board page, every column with the console's filters (CC-31).
            if let board = section.boardPage {
                row(board)
            }
            // New task…: the Studio, forward, with the form (CC-38).
            if let newTask = section.newTask {
                row(newTask)
            }
            Divider()
        }
        row(screen.pairBoard)
        if !screen.unpair.isEmpty {
            Menu(screen.unpairTitle) {
                ForEach(Array(screen.unpair.enumerated()), id: \.offset) { _, item in
                    row(item)
                }
            }
        }
        Divider()
        Text(core.status)
        // Sign in…, or who is signed in: the Account window (CC-37).
        row(screen.account)
        Button(copy[.menuSetUp]) { onboarding.showFromTheStart() }
        row(screen.notifications)
        if let off = screen.notificationsOff {
            row(off)
        }
        // Checked while the Island shows; turned off, the panel goes at once.
        Toggle(screen.showIsland, isOn: $island.choice)
        // A submenu of the three appearances, the one chosen checked.
        Picker(copy[.menuAppearance], selection: $appearance.choice) {
            ForEach(Appearance.allCases, id: \.self) { choice in
                Text(copy[OnboardingText.label(of: choice)]).tag(choice)
            }
        }
        .pickerStyle(.menu)
        Divider()
        row(screen.quit)
            .keyboardShortcut("q")
    }

    private func row(_ row: MenuRow) -> some View {
        Button(row.text) { menu.perform(row.action) }
            .accessibilityLabel(row.voiceOver)
    }
}
