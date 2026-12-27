import Foundation

/// What Settings' controls and tabs ask of the app (CC-77). Each choice is kept in its store by
/// ``SettingsModel`` first, as the Studio and the onboarding keep theirs; the app then applies it.
public struct SettingsActions: Sendable {
    /// Applies an appearance Settings kept: to every window at once, and to the onboarding's
    /// choice, which draws it again.
    public var setAppearance: @MainActor @Sendable (Appearance) -> Void
    /// Shows the Island or takes it away, as Show the Island in CC's menu does: the panel shows
    /// or goes at once, and CC's menu checks it or not.
    public var showIsland: @MainActor @Sendable (Bool) -> Void
    /// Choose… on the Tools tab: the sessions page's open panel for claude, codex or cycle, over
    /// the Settings window, and the file checked and kept as the page keeps it.
    public var choose: @MainActor @Sendable (MacChoice) -> Void
    /// The Tools tab showed: the app looks for claude, codex and cycle again, as the Studio does
    /// as it opens and the onboarding's tools as they show.
    public var lookForPrograms: @MainActor @Sendable () -> Void
    /// The Account tab showed: signed in, the person's sessions are read again, as they were each
    /// time the Account window opened, and their projects are asked for while it shows (CC-75).
    public var accountShown: @MainActor @Sendable () -> Void
    /// The Account tab stopped showing, for another tab or as Settings closed: the person's
    /// projects are asked for no more, as when the Account window closed (CC-75).
    public var accountHidden: @MainActor @Sendable () -> Void
    /// The Notifications tab showed: the app reads again what System Settings allows, as it did
    /// each time the Notifications window opened.
    public var notificationsShown: @MainActor @Sendable () -> Void

    public init(
        setAppearance: @escaping @MainActor @Sendable (Appearance) -> Void,
        showIsland: @escaping @MainActor @Sendable (Bool) -> Void = { _ in },
        choose: @escaping @MainActor @Sendable (MacChoice) -> Void = { _ in },
        lookForPrograms: @escaping @MainActor @Sendable () -> Void = {},
        accountShown: @escaping @MainActor @Sendable () -> Void = {},
        accountHidden: @escaping @MainActor @Sendable () -> Void = {},
        notificationsShown: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        self.setAppearance = setAppearance
        self.showIsland = showIsland
        self.choose = choose
        self.lookForPrograms = lookForPrograms
        self.accountShown = accountShown
        self.accountHidden = accountHidden
        self.notificationsShown = notificationsShown
    }

    /// Actions that do nothing: the catalog's, whose controls go nowhere.
    public static let none = SettingsActions(setAppearance: { _ in })
}

/// Settings' model (CC-77): the tab shown, and the stores its tabs read and write, each the one
/// its setting had before it moved here, shared with every other place that shows it. General
/// keeps the appearance in the app's one ``AppearanceStore``, which the onboarding shares, and
/// Show the Island in the Island's ``IslandSettingsStore``, which CC's menu sets too. Account and
/// Notifications host their windows' own models, the app's account flow and notifier, which keep
/// what they kept. Tools shows this Mac as the Studio holds it, and a Choose… goes to the
/// sessions page's own, which keeps the file in ``MacSetupStore``.
///
/// The app tells the model of a change made elsewhere, the appearance chosen in the onboarding,
/// the Island turned off in CC's menu or a program found, and the view draws it again at once.
@MainActor
public final class SettingsModel {
    /// The tab shown: General until another is.
    public private(set) var tab: SettingsTab
    /// The appearance chosen: the app's one store, which the onboarding shares.
    public let appearance: AppearanceStore
    /// Whether the Island shows: the Island's own store, which CC's menu sets too.
    public let island: IslandSettingsStore
    /// The Account tab's view's model: the app's account flow, or a catalog fixture (CC-37).
    public let account: any AccountViewModel
    /// The Notifications tab's view's model: the app's, around its notifier, or a fixture (CC-7).
    public let notifications: any NotificationsViewModel
    /// This Mac as the Studio holds it: where claude, codex and cycle are.
    public private(set) var mac: MacSetup
    /// The onboarding's words, which name the appearances and introduce the tools.
    public let copy: OnboardingCopy
    /// Called after every change of the screen: the view's, to draw it again.
    public var onChange: (@MainActor () -> Void)?

    private let actions: SettingsActions
    /// Whether the Account tab shows in the Settings window: from its showing until another tab
    /// shows or the window closes (CC-75).
    private var accountShows = false

    public init(
        tab: SettingsTab = .general, appearance: AppearanceStore, island: IslandSettingsStore,
        account: any AccountViewModel, notifications: any NotificationsViewModel, mac: MacSetup = MacSetup(),
        copy: OnboardingCopy = .shared, actions: SettingsActions = .none
    ) {
        self.tab = tab
        self.appearance = appearance
        self.island = island
        self.account = account
        self.notifications = notifications
        self.mac = mac
        self.copy = copy
        self.actions = actions
    }

    public var screen: SettingsScreen {
        SettingsPresenter.screen(tab: tab, appearance: appearance.appearance, islandShown: island.isShown, mac: mac, copy: copy)
    }

    /// Shows a tab, or, with none, the tab shown last: a click on a tab, Settings… and ⌘,, and
    /// the rows of CC's menu that open a tab of their own. Each time a tab shows, it asks what
    /// its window asked each time it opened: Account the person's sessions, Notifications what
    /// System Settings allows, and Tools where the programs are. The Account tab, left for
    /// another, says it shows no more (CC-75).
    public func show(_ tab: SettingsTab? = nil) {
        let shown = tab ?? self.tab
        if shown != self.tab {
            self.tab = shown
            onChange?()
        }
        if shown != .account { accountLeft() }
        switch shown {
        case .general: break
        case .account:
            accountShows = true
            actions.accountShown()
        case .notifications: actions.notificationsShown()
        case .tools: actions.lookForPrograms()
        }
    }

    /// The Settings window closed: the tab it showed shows no more, and Settings opens at it
    /// again. The Account tab says so (CC-75).
    public func closed() {
        accountLeft()
    }

    /// The Account tab, shown until now, shows no more: its flow stops asking for the person's
    /// projects (CC-75).
    private func accountLeft() {
        guard accountShows else { return }
        accountShows = false
        actions.accountHidden()
    }

    /// Picks an appearance: kept in the store, then applied by the app to every window at once.
    public func choose(_ choice: Appearance) {
        appearance.appearance = choice
        actions.setAppearance(choice)
        onChange?()
    }

    /// Turns Show the Island on or off: kept in the Island's store, then the panel shows or goes
    /// at once, as it does from CC's menu.
    public func showIsland(_ shown: Bool) {
        guard shown != island.isShown else { return }
        island.isShown = shown
        actions.showIsland(shown)
        onChange?()
    }

    /// Choose… on the Tools tab: the sessions page's open panel, unless the core is checking a
    /// choice of the same.
    public func choose(_ choice: MacChoice) {
        guard mac.checking[choice] == nil else { return }
        actions.choose(choice)
    }

    /// What the Tools tab's rows' buttons do: Choose…, which comes to the model's own, and
    /// nothing else of the Studio's actions, whose rows these are.
    public var rowActions: StudioActions {
        StudioActions(
            open: { _ in }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in },
            choose: { [weak self] choice in self?.choose(choice) })
    }

    // MARK: - What the app tells Settings

    /// The appearance was chosen elsewhere, in the onboarding: the choice draws again.
    public func appearanceChanged() {
        onChange?()
    }

    /// Show the Island was turned on or off in CC's menu: the switch draws it again.
    public func islandChanged() {
        onChange?()
    }

    /// This Mac as the Studio holds it now: drawn again when it changed.
    public func macChanged(_ mac: MacSetup) {
        guard mac != self.mac else { return }
        self.mac = mac
        onChange?()
    }
}

/// Where a person chooses the appearance (CC-77): Settings' General tab, and the onboarding's
/// last step, which keeps its first choice. The Studio's sidebar and CC's menu offered it
/// before; neither does now. The app's log names the place a choice was made in.
public enum AppearancePlace: String, CaseIterable, Hashable, Sendable {
    case settings = "Settings"
    case onboarding = "the onboarding"
}

/// Tells each place a person chooses the appearance in of a choice made in another, so that it
/// draws its choice again at once, while the app applies the choice to every window. It only
/// tells: the store holds the choice, and the app applies it.
@MainActor
public final class AppearanceListeners {
    private var listeners: [AppearancePlace: @MainActor () -> Void] = [:]

    public init() {}

    /// Tells `place` of each choice made anywhere else, from now on.
    public func listen(as place: AppearancePlace, _ listener: @escaping @MainActor () -> Void) {
        listeners[place] = listener
    }

    /// A choice was made in `place`: every other place is told, in ``AppearancePlace``'s order.
    public func chosen(in place: AppearancePlace) {
        for other in AppearancePlace.allCases where other != place {
            listeners[other]?()
        }
    }
}
