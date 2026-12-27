import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// Settings (CC-77): one window, as Mac apps have it, which ⌘, and Settings… in CC's menu open,
/// and CC's menu's account row and Notifications… at their tabs. A row of four tabs under the
/// band, General, Account, Notifications and Tools, each a page under it: General's appearance
/// and Show the Island, the Account window's view and the Notifications window's, hosted as they
/// are, and claude, codex and cycle as each board's Agent sessions page shows them.
///
/// The window is the app's own, opened through the window controller as every other is, not
/// SwiftUI's Settings scene: one way to open it on macOS 13 and later, from CC's menu, the main
/// menu and the Studio alike, with the Edit menu its fields need to paste and the Dock icon every
/// open window gives the app.
public enum CCSettingsPage {
    /// The row of tabs' height, under the band: each tab's icon over its name, inside space-2 of
    /// the tab's own and space-2 more of the row's, room for the focus outline round a tab.
    public static let tabBar: CGFloat = CCSpace.space16 + CCSpace.space2

    /// As wide as the widest window it hosts, the Account window, and as tall as the tallest
    /// under the row of tabs and its line: every tab fits it at one size, so a person cannot
    /// resize it, as a Mac app's Settings window.
    public static let screen = CCScreen(
        id: "settings", title: SettingsPresenter.title,
        minimumSize: CGSize(
            width: max(CCAccountPage.screen.minimumSize.width, CCNotificationsPage.screen.minimumSize.width),
            height: max(CCAccountPage.screen.minimumSize.height, CCNotificationsPage.screen.minimumSize.height) + tabBar + 1),
        isResizable: false)

    /// Each tab, with fixture data, for RenderScreens: General with System chosen and the Island
    /// shown, and with Dark chosen and the Island off; Account signed out, and signed in with the
    /// person's projects (CC-75); Notifications with every kind on, and off in System Settings;
    /// and Tools with the programs found, in no usual place, and a file chosen that is not the
    /// program.
    public static let entry = CCCatalogEntry(screen: screen, states: CCSettingsStates.all, showsFocus: true)

    /// The widest the General and Tools pages' column gets: the window's width inside the page's
    /// margins, space-8 each side.
    static let column: CGFloat = screen.minimumSize.width - 2 * CCSpace.space8

    /// Each tab's icon, over its name.
    static func icon(_ tab: SettingsTab) -> CCIcon {
        switch tab {
        case .general: .settings01
        case .account: .user
        case .notifications: .notification01
        case .tools: .computerTerminal01
        }
    }
}

/// The catalog's states of Settings, a tab each, with fixture stores that write nothing and
/// controls that go nowhere.
enum CCSettingsStates {
    static let all: [CCCatalogState] = [
        CCCatalogState("general") { CCSettingsView(model: model(.general)) },
        CCCatalogState("general-dark-island-off") {
            CCSettingsView(model: model(.general, appearance: .dark, islandShown: false))
        },
        CCCatalogState("account-signed-out") { CCSettingsView(model: model(.account, account: "email")) },
        // Signed in, as the app's flow shows it since CC-75: the person's projects read, and their
        // sessions under them.
        CCCatalogState("account-signed-in") { CCSettingsView(model: model(.account, account: "projects")) },
        CCCatalogState("notifications") { CCSettingsView(model: model(.notifications, notifications: "kinds-on")) },
        CCCatalogState("notifications-off-in-system-settings") {
            CCSettingsView(model: model(.notifications, notifications: "permission-denied"))
        },
        CCCatalogState("tools-found") { CCSettingsView(model: model(.tools, mac: OnboardingFixtures.toolsFound)) },
        CCCatalogState("tools-not-found") { CCSettingsView(model: model(.tools, mac: OnboardingFixtures.toolsNotFound)) },
        CCCatalogState("tools-refused") { CCSettingsView(model: model(.tools, mac: OnboardingFixtures.toolsRefused)) },
    ]

    /// Settings at a tab, holding an appearance and the Island's setting, the Account window in
    /// the fixture state named `account`, the Notifications window in the one named
    /// `notifications`, on a Mac set up as `mac` says. A name the fixtures lack draws their first.
    @MainActor static func model(
        _ tab: SettingsTab, appearance: Appearance = .system, islandShown: Bool = true, account: String = "email",
        notifications: String = "kinds-on", mac: MacSetup = OnboardingFixtures.toolsFound
    ) -> SettingsModel {
        let signIn = AccountFixtures.state(named: account) ?? AccountFixtures.all[0]
        let screen = (NotificationFixtures.state(named: notifications) ?? NotificationFixtures.all[0]).screen
        return SettingsModel(
            tab: tab, appearance: AppearanceStore(holding: appearance), island: IslandSettingsStore(holding: islandShown),
            account: AccountFixtureModel(signIn), notifications: CCNotificationsFixture(screen), mac: mac)
    }
}

/// Settings of a model: the app's, or a fixture of the catalog's. The row of tabs, then the tab
/// shown, each a focus section of its own, so that Tab goes from the last tab into the page and
/// from the page's last control back to the tabs. It draws them again each time the model says
/// it changed.
public struct CCSettingsView: View {
    @StateObject private var observer: SettingsObserver

    public init(model: SettingsModel) {
        _observer = StateObject(wrappedValue: SettingsObserver(model))
    }

    public var body: some View {
        let model = observer.model
        let screen = model.screen
        VStack(spacing: 0) {
            SettingsTabBar(tabs: screen.tabs) { model.show($0) }
                .focusSection()
            Rectangle().fill(CCColor.border).frame(height: 1)
            page(screen, of: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .focusSection()
        }
        .font(CCTextStyle.body.font)
        .foregroundStyle(CCColor.textPrimary)
        .background(CCColor.canvas)
    }

    @ViewBuilder private func page(_ screen: SettingsScreen, of model: SettingsModel) -> some View {
        switch screen.tab {
        case .general:
            SettingsGeneralPage(general: screen.general, choose: { model.choose($0) }, showIsland: { model.showIsland($0) })
        case .account:
            CCAccountView(model: model.account)
        case .notifications:
            CCNotificationsView(model: model.notifications)
        case .tools:
            SettingsToolsPage(tools: screen.tools, actions: model.rowActions)
        }
    }
}

/// Passes a model's changes on to SwiftUI.
@MainActor
final class SettingsObserver: ObservableObject {
    let model: SettingsModel

    init(_ model: SettingsModel) {
        self.model = model
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }
}

// MARK: - The row of tabs

/// The row of tabs under the band, as a Mac app's Settings shows its panes: each tab's icon over
/// its name, side by side in the middle. A click or Space shows a tab. VoiceOver reads each by
/// its name and its place in the row, the one shown selected.
struct SettingsTabBar: View {
    let tabs: [SettingsTabItem]
    let show: @MainActor (SettingsTab) -> Void

    var body: some View {
        HStack(spacing: CCSpace.space2) {
            ForEach(tabs) { item in
                SettingsTabButton(item: item) { show(item.tab) }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: CCSettingsPage.tabBar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SettingsPresenter.title)
    }
}

/// A tab: its icon over its name. The tab shown is in the brand's text colour on a raised card,
/// as the Studio's sidebar shows its board, and under the pointer a tab takes bg-hover: colour
/// and ground, never a heavier weight.
struct SettingsTabButton: View {
    let item: SettingsTabItem
    let show: () -> Void

    var body: some View {
        Button(action: show) {
            VStack(spacing: CCSpace.space1) {
                CCIconView(CCSettingsPage.icon(item.tab))
                    .frame(width: CCSpace.space5, height: CCSpace.space5)
                Text(item.title)
                    .ccTextStyle(.small, color: item.isSelected ? CCColor.primaryText : CCColor.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(item.isSelected ? CCColor.primaryText : CCColor.textSecondary)
            .frame(minWidth: CCSpace.space16)
            .padding(.horizontal, CCSpace.space2)
            .padding(.vertical, CCSpace.space2)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsTabStyle(isSelected: item.isSelected))
        .ccFocusRing(cornerRadius: CCRadius.radiusMd)
        .accessibilityLabel(item.voiceOver)
        .accessibilityAddTraits(item.isSelected ? .isSelected : [])
    }
}

/// A tab's ground: the tab shown on a raised card, bg-elev-1 in light and bg-elev-2 in dark,
/// inside the border, with shadow-sm; another under the pointer or pressed on bg-hover.
struct SettingsTabStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        SettingsTabBody(configuration: configuration, isSelected: isSelected)
    }
}

private struct SettingsTabBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusMd)
        configuration.label
            .background {
                if isSelected {
                    shape.fill(colorScheme == .dark ? CCColor.bgElev2 : CCColor.bgElev1).ccShadow(.shadowSm, in: shape)
                } else if isHovered || configuration.isPressed {
                    shape.fill(CCColor.bgHover)
                }
            }
            .overlay { shape.strokeBorder(isSelected ? CCColor.border : Color.clear) }
            .onHover { isHovered = $0 }
    }
}

// MARK: - General

/// The General tab: System, Light and Dark, each a card as the onboarding's last step draws
/// them, the one chosen on the brand's soft ground with a tick; then Show the Island, its
/// switch on a card. A choice applies to every window at once.
struct SettingsGeneralPage: View {
    let general: SettingsGeneral
    let choose: @MainActor (Appearance) -> Void
    let showIsland: @MainActor (Bool) -> Void

    var body: some View {
        CCPage(general.title, lede: general.lede) {
            VStack(alignment: .leading, spacing: CCSpace.space6) {
                OnboardingChoices(title: general.appearanceTitle) {
                    ForEach(general.appearances) { choice in
                        OnboardingChoiceCard(label: choice.label, detail: choice.detail, isSelected: choice.isSelected, showsHover: false) {
                            choose(choice.appearance)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: CCSpace.space3) {
                    CCSectionTitle(general.islandTitle).accessibilityAddTraits(.isHeader)
                    SettingsSwitchCard(item: general.island, flip: showIsland)
                }
            }
            .frame(maxWidth: CCSettingsPage.column, alignment: .leading)
        }
    }
}

/// A setting that is on or off, on a card: its name and what it does, and the app's own switch,
/// the Notifications window's (CC-45). VoiceOver reads the switch by its name, with what it does
/// as its hint.
struct SettingsSwitchCard: View {
    let item: SettingsSwitch
    let flip: @MainActor (Bool) -> Void
    /// What the switch shows: the screen's, and a flip at once, until the screen follows it.
    @State private var isOn: Bool

    init(item: SettingsSwitch, flip: @escaping @MainActor (Bool) -> Void) {
        self.item = item
        self.flip = flip
        _isOn = State(initialValue: item.isOn)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusCard)
        HStack(alignment: .center, spacing: CCSpace.space4) {
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text(item.label).ccTextStyle(.body, color: CCColor.textPrimary)
                Text(item.detail)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The switch carries the words for VoiceOver.
            .accessibilityHidden(true)
            NotificationsSwitch(isOn: $isOn, label: item.voiceOver, hint: item.detail)
        }
        .padding(CCSpace.space5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { shape.fill(CCColor.bgElev1) }
        .overlay { shape.strokeBorder(CCColor.border) }
        // A flip hands the choice on; a change of the screen's, made in CC's menu, brings the
        // switch along.
        .onChange(of: isOn) { on in
            if on != item.isOn { flip(on) }
        }
        .onChange(of: item.isOn) { on in
            isOn = on
        }
    }
}

// MARK: - Tools

/// The Tools tab: claude, codex and cycle, each row as each board's Agent sessions page draws it,
/// in a card: where the program is, found, chosen or looked for in vain, why the last file chosen
/// was refused, and Choose…, which opens the page's open panel over the window. The rows scroll,
/// a Choose… brought into sight as Tab reaches it.
struct SettingsToolsPage: View {
    let tools: SettingsTools
    let actions: StudioActions

    var body: some View {
        CCPage(tools.title, lede: tools.lede) {
            ScrollView {
                StudioCard {
                    ForEach(Array(tools.rows.enumerated()), id: \.element.id) { index, row in
                        StudioPageRow(row: row, isFirst: index == 0, actions: actions)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(tools.title)
                .frame(maxWidth: CCSettingsPage.column, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .ccScrollsToFocus()
        }
    }
}
