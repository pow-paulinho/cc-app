import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

/// Settings (CC-77): one window of four tabs, General, Account, Notifications and Tools, in that
/// order. Each tab reads and writes the store its setting had before it moved here, and a choice
/// made in one place shows in every other at once. CC's menu offers Settings… and opens the
/// Account and Notifications tabs from its rows, and offers the appearance no more.
@Suite @MainActor struct SettingsTests {
    let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    let copy = try! OnboardingCopy(contentsOf: OnboardingCopy.file!)

    /// What the app was asked, in order, with what each store held as it was asked.
    @MainActor final class Asked {
        var calls: [String] = []
        /// The choices Choose… asked for.
        var chosen: [MacChoice] = []
    }

    func actions(_ asked: Asked, holding: @escaping @MainActor () -> String = { "" }) -> SettingsActions {
        SettingsActions(
            setAppearance: { asked.calls.append("appearance \($0.rawValue)\(holding())") },
            showIsland: { asked.calls.append("island \($0)\(holding())") },
            choose: { choice in
                asked.calls.append("choose")
                asked.chosen.append(choice)
            },
            lookForPrograms: { asked.calls.append("look for programs") },
            accountShown: { asked.calls.append("account shown") },
            accountHidden: { asked.calls.append("account hidden") },
            notificationsShown: { asked.calls.append("notifications shown") })
    }

    func model(
        tab: SettingsTab = .general, appearance: AppearanceStore = AppearanceStore(holding: .system),
        island: IslandSettingsStore = IslandSettingsStore(holding: true),
        account: any AccountViewModel = AccountFixtureModel(AccountFixtures.all[0]),
        notifications: any NotificationsViewModel = HeldNotifications(), mac: MacSetup = MacSetup(),
        actions: SettingsActions = .none
    ) -> SettingsModel {
        SettingsModel(
            tab: tab, appearance: appearance, island: island, account: account, notifications: notifications, mac: mac, copy: copy,
            actions: actions)
    }

    // MARK: - The tabs

    @Test func theTabsAreGeneralAccountNotificationsAndToolsInThatOrder() {
        #expect(SettingsTab.allCases == [.general, .account, .notifications, .tools])
        #expect(SettingsTab.allCases.map(\.title) == ["General", "Account", "Notifications", "Tools"])
        // Account and Notifications keep their windows' names, and Tools the onboarding's step's.
        #expect(SettingsTab.account.title == AccountPresenter.title)
        #expect(SettingsTab.notifications.title == NotificationsPresenter.title)
        #expect(SettingsTab.tools.title == copy[.toolsTitle])

        let settings = model()
        #expect(settings.tab == .general)
        let screen = settings.screen
        #expect(screen.title == "Settings" && screen.tab == .general)
        #expect(screen.tabs.map(\.tab) == SettingsTab.allCases)
        #expect(screen.tabs.map(\.title) == ["General", "Account", "Notifications", "Tools"])
        #expect(screen.tabs.map(\.voiceOver) == ["General, 1 of 4", "Account, 2 of 4", "Notifications, 3 of 4", "Tools, 4 of 4"])
        // Each tab shows selected while it shows, and only then.
        for tab in SettingsTab.allCases {
            let shown = model(tab: tab).screen
            #expect(shown.tab == tab)
            #expect(shown.tabs.filter(\.isSelected).map(\.tab) == [tab])
        }
    }

    @Test func eachTabReadsAndWritesTheStoreItsSettingHadBeforeAndNoTwoTheSameKey() {
        #expect(SettingsTab.general.defaultsKeys == [AppDefaults.appearance, AppDefaults.showIsland])
        #expect(SettingsTab.account.defaultsKeys.isEmpty && SettingsTab.account.keepsInKeychain)
        #expect(SettingsTab.notifications.defaultsKeys == [AppDefaults.notifications])
        #expect(SettingsTab.tools.defaultsKeys == MacProgram.allCases.map(MacSetupStore.key(for:)))
        #expect(SettingsTab.allCases.filter(\.keepsInKeychain) == [.account])
        // No key is two tabs', each is one the app owned before, and the keys no tab holds stay
        // where they were: the world in the Studio's switcher, each board's checkout and the SSH
        // hosts on its sessions page, and the onboarding's own flag.
        let held = SettingsTab.allCases.flatMap(\.defaultsKeys)
        #expect(Set(held).count == held.count)
        #expect(Set(held).isSubset(of: AppDefaults.owned))
        #expect(
            Set(held).isDisjoint(with: [AppDefaults.world, AppDefaults.checkouts, AppDefaults.sshHosts, AppDefaults.onboardingFinished]))
    }

    // MARK: - General

    @Test func generalKeepsTheAppearanceInTheAppsOneStoreAndThenTheAppAppliesIt() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let appearance = AppearanceStore(defaults: defaults)
        let island = IslandSettingsStore(defaults: defaults)
        let asked = Asked()
        let settings = model(
            appearance: appearance, island: island, actions: actions(asked) { " (kept: \(appearance.appearance.rawValue))" })
        var changes = 0
        settings.onChange = { changes += 1 }

        // System, Light and Dark, in the onboarding's words, System chosen until a person picks another.
        let general = settings.screen.general
        #expect(general.title == "General" && general.lede == SettingsPresenter.generalLede)
        #expect(general.appearanceTitle == "Appearance" && general.appearanceTitle == copy[.appearanceTitle])
        #expect(general.appearances.map(\.appearance) == Appearance.allCases)
        #expect(general.appearances.map(\.label) == ["System", "Light", "Dark"])
        #expect(general.appearances.map(\.label) == Appearance.allCases.map { copy[OnboardingText.label(of: $0)] })
        #expect(general.appearances.map(\.detail) == ["Follows this Mac's setting", "Always light", "Always dark"])
        #expect(general.appearances.filter(\.isSelected).map(\.appearance) == [.system])
        // Nothing is written before a person chooses.
        #expect((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)

        settings.choose(.dark)
        // Kept under the key the appearance always had, before the app applies it.
        #expect(defaults.string(forKey: AppDefaults.appearance) == "dark")
        #expect(asked.calls == ["appearance dark (kept: dark)"])
        #expect(changes == 1)
        #expect(settings.screen.general.appearances.filter(\.isSelected).map(\.appearance) == [.dark])
        // A store made again from the defaults, as at the next launch, holds it.
        #expect(AppearanceStore(defaults: defaults).appearance == .dark)
        #expect(Set((defaults.persistentDomain(forName: suite) ?? [:]).keys) == [AppDefaults.appearance])
    }

    @Test func generalKeepsShowTheIslandInTheIslandsStoreWrittenOnlyWhileItIsOff() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let island = IslandSettingsStore(defaults: defaults)
        let asked = Asked()
        let settings = model(island: island, actions: actions(asked) { " (kept: \(island.isShown))" })
        var changes = 0
        settings.onChange = { changes += 1 }

        let shown = settings.screen.general
        #expect(shown.islandTitle == "The Island")
        #expect(
            shown.island
                == SettingsSwitch(
                    label: "Show the Island", detail: SettingsPresenter.islandDetail, isOn: true, voiceOver: "Show the Island"))
        #expect(shown.island.label == IslandPresenter.settingText)

        settings.showIsland(false)
        #expect(defaults.object(forKey: AppDefaults.showIsland) as? Bool == false)
        #expect(asked.calls == ["island false (kept: false)"])
        #expect(changes == 1 && !settings.screen.general.island.isOn)
        #expect(!IslandSettingsStore(defaults: defaults).isShown)

        // On again, the key goes, as CC's menu has it; the same choice again asks nothing.
        settings.showIsland(true)
        #expect(defaults.object(forKey: AppDefaults.showIsland) == nil)
        settings.showIsland(true)
        #expect(asked.calls == ["island false (kept: false)", "island true (kept: true)"])
        #expect(changes == 2 && settings.screen.general.island.isOn)
        #expect((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
    }

    // MARK: - Account and Notifications

    @Test func accountAndNotificationsHostTheirWindowsOwnModelsAndAskWhatTheyAskedAsTheyShow() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = AccountFixtureModel(AccountFixtures.all[0])
        // The app's Notifications window's model, around a notifier that keeps its settings in the
        // defaults, as the app's does.
        let notifier = Notifier(
            center: RecordingNotificationCenter(), store: NotificationLedgerMemory(),
            settings: NotificationSettingsStore(defaults: defaults))
        let notifications = NotificationsWindowModel(notifier: notifier, openSystemSettings: {})
        let asked = Asked()
        let settings = model(account: account, notifications: notifications, actions: actions(asked))
        var changes = 0
        settings.onChange = { changes += 1 }

        // The very models the windows had: the views host them as they are.
        #expect(settings.account === account)
        #expect(settings.notifications === notifications)

        // Each time a tab shows, it asks what its window asked each time it opened; the Account
        // tab, left, says so, as its window's close did (CC-75).
        settings.show(.account)
        #expect(settings.tab == .account && changes == 1)
        settings.show(.notifications)
        settings.show(.general)
        #expect(asked.calls == ["account shown", "account hidden", "notifications shown"])
        #expect(changes == 3)
        // With no tab named, as Settings… and ⌘, open it: the tab shown last, asked again.
        settings.show(.notifications)
        settings.show()
        #expect(settings.tab == .notifications)
        #expect(asked.calls == ["account shown", "account hidden", "notifications shown", "notifications shown", "notifications shown"])
        #expect(changes == 4)

        // A switch flipped on the hosted view goes to the notifier, which keeps it under the key
        // the notifications always had.
        settings.notifications.perform(.set(.handIns, on: false, ccApp))
        let kept = NotificationSettings(defaultsValue: defaults.object(forKey: AppDefaults.notifications))
        #expect(!kept.isOn(.handIns, for: ccApp) && kept.isOn(.requests, for: ccApp))
        // Showing the tabs wrote nothing else: the account's session is the Keychain's.
        #expect(Set((defaults.persistentDomain(forName: suite) ?? [:]).keys) == [AppDefaults.notifications])
    }

    @Test func theAccountTabAsksForThePersonsProjectsOnlyWhileItShows() {
        // CC-75: the account flow asks for the person's projects while its view shows, as it did
        // while the Account window was open, and no more once another tab shows or Settings
        // closes; Settings opens at the Account tab again, and it asks again.
        let asked = Asked()
        let settings = model(actions: actions(asked))
        settings.show(.account)
        settings.show(.account)
        #expect(asked.calls == ["account shown", "account shown"])
        settings.show(.tools)
        #expect(Array(asked.calls.suffix(2)) == ["account hidden", "look for programs"])
        // Closed at Tools, nothing more is said of the account.
        settings.closed()
        settings.show(.account)
        asked.calls = []
        settings.closed()
        settings.closed()
        #expect(asked.calls == ["account hidden"])
        #expect(settings.tab == .account)
        settings.show()
        #expect(asked.calls == ["account hidden", "account shown"])
    }

    // MARK: - Tools

    @Test func toolsShowsClaudeCodexAndCycleAsTheSessionsPageDoesWithItsChoose() {
        let asked = Asked()
        let settings = model(tab: .tools, mac: OnboardingFixtures.toolsNotFound, actions: actions(asked))
        var changes = 0
        settings.onChange = { changes += 1 }

        let tools = settings.screen.tools
        #expect(tools.title == "Tools" && tools.lede == copy[.toolsLede])
        // The sessions page's own rows, in its words.
        #expect(tools.rows == MacProgram.allCases.map { SessionsPresenter.programRow($0, mac: OnboardingFixtures.toolsNotFound) })
        #expect(tools.rows.map(\.title) == ["claude", "codex", "cycle"])
        #expect(tools.rows.map { $0.actions.map(\.text) } == [["Choose…"], ["Choose…"], ["Choose…"]])
        #expect(tools.rows.map { $0.actions.map(\.action) } == MacProgram.allCases.map { [.choose(.program($0))] })
        #expect(tools.rows.first?.lines.first?.hasPrefix("Not in ") == true)

        // Choose… goes to the sessions page's open panel, which keeps the file in MacSetupStore.
        settings.rowActions.choose(.program(.cycle))
        #expect(asked.calls == ["choose"] && asked.chosen == [.program(.cycle)])
        // A program found since shows at once; the same Mac again draws nothing.
        settings.macChanged(OnboardingFixtures.toolsFound)
        #expect(changes == 1)
        settings.macChanged(OnboardingFixtures.toolsFound)
        #expect(changes == 1)
        #expect(settings.screen.tools.rows.map { $0.lines.first } == Array(repeating: "Found in a usual install place", count: 3))

        // While the core checks a choice, its Choose… asks nothing more.
        var checking = OnboardingFixtures.toolsFound
        checking.checking[.program(.claude)] = "/Users/someone/bin/claude"
        settings.macChanged(checking)
        asked.calls = []
        settings.choose(.program(.claude))
        #expect(asked.calls.isEmpty)

        // The tab looks for the programs again each time it shows, as the Studio does as it opens.
        settings.show(.tools)
        #expect(asked.calls == ["look for programs"])
    }

    @Test func theToolsTabNamesTheChoicesTheSessionsPageKeeps() {
        // The open panel the app opens over Settings is the page's own, for each program.
        for program in MacProgram.allCases {
            let panel = SessionsPresenter.panel(.program(program), mac: OnboardingFixtures.toolsChosen)
            #expect(!panel.choosesFolder && panel.prompt == "Choose")
        }
        let chosen = model(tab: .tools, mac: OnboardingFixtures.toolsChosen).screen.tools.rows
        #expect(chosen.map { $0.lines.first } == Array(repeating: "Chosen by you", count: 3))
        let refused = model(tab: .tools, mac: OnboardingFixtures.toolsRefused).screen.tools.rows
        #expect(refused.last?.chip?.text == "Refused")
    }

    // MARK: - Everywhere at once

    /// The app's wiring, on Linux: Settings and the onboarding share the one store, and the
    /// listeners tell each of a choice made in the other, as AppAppearance tells them.
    @Test func aChoiceMadeInSettingsShowsInTheOnboardingAtOnceAndOneMadeThereShowsInSettings() {
        let store = AppearanceStore(holding: .system)
        let listeners = AppearanceListeners()
        let settings = model(
            appearance: store, actions: SettingsActions(setAppearance: { _ in listeners.chosen(in: .settings) }))
        let onboarding = OnboardingModel(
            pairing: FixedPairing(), appearance: store, copy: copy, defaults: nil,
            actions: OnboardingActions(finish: {}, setAppearance: { _ in listeners.chosen(in: .onboarding) }), step: .world)
        listeners.listen(as: .settings) { settings.appearanceChanged() }
        listeners.listen(as: .onboarding) { onboarding.appearanceChanged() }
        var drawn: [String] = []
        settings.onChange = { drawn.append("settings \(settings.screen.general.appearances.first { $0.isSelected }?.label ?? "")") }
        onboarding.onChange = { drawn.append("onboarding \(onboarding.appearance.appearance.label)") }

        settings.choose(.dark)
        // The onboarding draws Dark as soon as it is chosen, and Settings once, not again.
        #expect(drawn == ["onboarding Dark", "settings Dark"])
        drawn = []
        onboarding.choose(.light)
        #expect(drawn == ["settings Light", "onboarding Light"])
        #expect(store.appearance == .light)
        // The places the app's log names a choice by.
        #expect(AppearancePlace.allCases.map(\.rawValue) == ["Settings", "the onboarding"])
    }

    @Test func showTheIslandTurnedOffInCCsMenuShowsInSettingsAtOnce() {
        // The one store, which CC's menu sets through the Island, and Settings reads.
        let island = IslandSettingsStore(holding: true)
        let settings = model(island: island)
        var changes = 0
        settings.onChange = { changes += 1 }
        island.isShown = false
        settings.islandChanged()
        #expect(changes == 1 && !settings.screen.general.island.isOn)
    }

    // MARK: - CC's menu

    @Test func ccsMenuOffersSettingsAndOpensTheAccountAndNotificationsTabsFromItsRows() {
        let context = StudioFixtures.model(StudioState()).context
        var state = StudioState(paired: [ccApp], core: .running(version: "0.4.0"))
        let menu = MenuPresenter.screen(state, keyed: [ccApp], context: context)
        #expect(menu.settings == MenuRow(text: "Settings…", voiceOver: "Settings", action: .showSettings))
        #expect(menu.settings.action.settingsTab == nil && menu.settings.action.opensSettings)
        // Sign in… and Notifications… open their tabs.
        #expect(menu.account.action.settingsTab == .account && menu.account.action.opensSettings)
        #expect(menu.notifications.action.settingsTab == .notifications && menu.notifications.action.opensSettings)
        state.signedIn = WriteFixtures.person
        #expect(MenuPresenter.screen(state, keyed: [ccApp], context: context).account.action.settingsTab == .account)
        // None of them is a place, and no other row opens Settings.
        for row in [menu.settings, menu.account, menu.notifications] {
            #expect(row.action.place == nil, "\(row.text)")
        }
        let others = [menu.openStudio, menu.find, menu.openIsland, menu.pairBoard, menu.quit] + menu.unpair
            + menu.sections.flatMap { [$0.header] + $0.rows }
        for row in others {
            #expect(!row.action.opensSettings, "\(row.text) opens Settings")
        }
        #expect(!MenuAction.openNotificationSettings.opensSettings)
        // The menu offers the appearance no more: Settings' General tab does.
        #expect(!Mirror(reflecting: menu).children.contains { $0.label?.lowercased().contains("appearance") == true })
    }

    @Test func theStudiosSidebarOffersTheAppearanceNoMore() throws {
        // The Studio's screen holds the appearance chosen, as the app's one store holds it, and
        // nothing its sidebar would draw a control of it with: no title, and no choices.
        let studio = StudioFixtures.model(try #require(StudioFixtures.state(named: "counts")), appearance: AppearanceStore(holding: .dark))
        #expect(studio.screen.appearance == .dark)
        let fields = Mirror(reflecting: studio.screen).children.compactMap(\.label).filter { $0.lowercased().contains("appearance") }
        #expect(fields.allSatisfy { $0 == "appearance" }, "\(fields)")
    }
}

/// A Notifications window's model held in one screen, which records nothing: for the tabs whose
/// test does not flip a switch.
@MainActor final class HeldNotifications: NotificationsViewModel {
    var onChange: (@MainActor () -> Void)?
    var screen: NotificationsScreen {
        NotificationsPresenter.screen(boards: [], settings: NotificationSettings(), authorization: .allowed)
    }

    func perform(_ action: NotificationsAction) {}
}
