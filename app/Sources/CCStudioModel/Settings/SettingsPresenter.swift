import Foundation

// Settings (CC-77): one window, as Mac apps have it, which ⌘, and Settings… in CC's menu open.
// Four tabs, in this order: General, the appearance and Show the Island; Account, the Account
// window's view, hosted as it is (CC-37); Notifications, the Notifications window's, hosted as it
// is (CC-7); and Tools, claude, codex and cycle as each board's Agent sessions page shows them
// (CC-57, CC-65). Each tab reads and writes the store it did before it moved here, and a choice
// made in one place shows in every other at once. No setting is new, and none does anything else.

/// A tab of Settings, in the order the window shows them.
public enum SettingsTab: String, CaseIterable, Hashable, Sendable {
    case general
    case account
    case notifications
    case tools

    /// Its name, under its icon in the window's row of tabs, and over its page.
    public var title: String {
        switch self {
        case .general: "General"
        case .account: AccountPresenter.title
        case .notifications: NotificationsPresenter.title
        case .tools: "Tools"
        }
    }

    /// The keys of the app's defaults the tab reads and writes, each through the store its setting
    /// had before Settings: the appearance's (``AppearanceStore``) and the Island's
    /// (``IslandSettingsStore``); the notifier's settings (``NotificationSettingsStore``); and the
    /// programs the sessions page names (``MacSetupStore``). The Account tab keeps nothing there:
    /// the person's session is the Keychain's, as it was the Account window's
    /// (``keepsInKeychain``).
    public var defaultsKeys: [String] {
        switch self {
        case .general: [AppDefaults.appearance, AppDefaults.showIsland]
        case .account: []
        case .notifications: [AppDefaults.notifications]
        case .tools: [AppDefaults.claudePath, AppDefaults.codexPath, AppDefaults.cyclePath]
        }
    }

    /// Whether the tab keeps something in the Keychain: the Account tab, whose sign-in keeps the
    /// person's session there, an item of its own, as the Account window's did (CC-37).
    public var keepsInKeychain: Bool {
        self == .account
    }
}

/// Settings at one moment: its row of tabs, the tab shown, and what General and Tools show. The
/// Account and Notifications tabs draw their windows' own screens, from their own models.
public struct SettingsScreen: Equatable, Sendable {
    /// The window's title, which the Window menu, Mission Control and VoiceOver read.
    public let title: String
    /// The row of tabs, in ``SettingsTab``'s order, the one shown selected.
    public let tabs: [SettingsTabItem]
    /// The tab shown.
    public let tab: SettingsTab
    /// The General tab.
    public let general: SettingsGeneral
    /// The Tools tab.
    public let tools: SettingsTools
}

/// A tab in the window's row of tabs.
public struct SettingsTabItem: Equatable, Sendable, Identifiable {
    public let tab: SettingsTab
    public let title: String
    /// Whether it is the tab shown: drawn in colour on a raised ground, never in a heavier
    /// weight.
    public let isSelected: Bool
    /// What VoiceOver reads for it, with its place in the row: 'General, 1 of 4'.
    public let voiceOver: String

    public var id: SettingsTab { tab }
}

/// The General tab: the appearance of every window, System, Light or Dark, as the onboarding's
/// last step offers it; and Show the Island, as CC's menu offers it.
public struct SettingsGeneral: Equatable, Sendable {
    public let title: String
    public let lede: String
    /// The appearance's title, over its three choices: the onboarding's word.
    public let appearanceTitle: String
    /// System, Light and Dark, the one chosen selected.
    public let appearances: [SettingsChoice]
    /// The Island's title, over its switch.
    public let islandTitle: String
    /// Show the Island.
    public let island: SettingsSwitch
}

/// An appearance to choose, named and described in the onboarding's words, so that the two
/// places never say it differently.
public struct SettingsChoice: Equatable, Sendable, Identifiable {
    public let appearance: Appearance
    public let label: String
    public let detail: String
    public let isSelected: Bool

    public var id: Appearance { appearance }
}

/// A setting that is on or off: its name, what it does, and whether it is on.
public struct SettingsSwitch: Equatable, Sendable {
    public let label: String
    public let detail: String
    public let isOn: Bool
    /// What VoiceOver reads for the switch.
    public let voiceOver: String
}

/// The Tools tab: claude, codex and cycle, each where it is, found in a usual install place,
/// chosen, or looked for in vain, and why the last file chosen was refused, with Choose…: the
/// rows each board's Agent sessions page shows, in its words.
public struct SettingsTools: Equatable, Sendable {
    public let title: String
    public let lede: String
    public let rows: [PageRow]
}

/// Settings, from the stores its tabs read: the tab shown, the appearance chosen, whether the
/// Island shows, and this Mac as the Studio holds it.
public enum SettingsPresenter {
    /// The window's title.
    public static let title = "Settings"
    /// The row of CC's menu that opens it, with ⌘,.
    public static let menuText = "Settings…"
    /// The General tab's lede.
    public static let generalLede = "How CC looks in every window, and whether the Island shows at the top of the screen."
    /// The Island's title, over its switch.
    public static let islandTitle = "The Island"
    /// What Show the Island does, under its name.
    public static let islandDetail =
        "What waits on your boards, in a small panel at the top of the screen, around the notch where this Mac has one."

    /// Settings at `tab`. `copy`: the onboarding's words, which name and describe the
    /// appearances and introduce the tools as its steps do.
    public static func screen(
        tab: SettingsTab, appearance: Appearance, islandShown: Bool, mac: MacSetup, copy: OnboardingCopy
    ) -> SettingsScreen {
        let count = SettingsTab.allCases.count
        return SettingsScreen(
            title: title,
            tabs: SettingsTab.allCases.enumerated().map { index, item in
                SettingsTabItem(
                    tab: item, title: item.title, isSelected: item == tab, voiceOver: "\(item.title), \(index + 1) of \(count)")
            },
            tab: tab,
            general: SettingsGeneral(
                title: SettingsTab.general.title, lede: generalLede, appearanceTitle: copy[.appearanceTitle],
                appearances: Appearance.allCases.map { choice in
                    SettingsChoice(
                        appearance: choice, label: copy[OnboardingText.label(of: choice)],
                        detail: copy[OnboardingText.detail(of: choice)], isSelected: choice == appearance)
                },
                islandTitle: islandTitle,
                island: SettingsSwitch(
                    label: IslandPresenter.settingText, detail: islandDetail, isOn: islandShown,
                    voiceOver: IslandPresenter.settingText)),
            tools: SettingsTools(
                title: SettingsTab.tools.title, lede: copy[.toolsLede],
                rows: MacProgram.allCases.map { SessionsPresenter.programRow($0, mac: mac) }))
    }
}
