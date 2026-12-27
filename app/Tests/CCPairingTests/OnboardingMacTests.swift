import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The onboarding's tools, repositories and world with the Studio's own links (CC-68), wired as
/// AppOnboarding wires them: this Mac as the Studio holds it, changed through the sessions page's
/// Choose… and its checks, here with an open panel over the onboarding; the world the Studio's
/// switcher sets, shown in the Studio as it is picked; and every change of the Studio's state
/// told to the onboarding. What is chosen is kept where the sessions page keeps it, so a second
/// run starts from it.
@MainActor @Suite struct OnboardingMacTests {
    static let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    static let home = "/Users/someone"

    /// Files on a fake Mac that change while the test runs: the programs this Mac user can run.
    final class ChangingFiles: @unchecked Sendable {
        private let lock = NSLock()
        private var programs: Set<String>

        init(_ programs: Set<String>) {
            self.programs = programs
        }

        func add(_ path: String) {
            lock.withLock { _ = programs.insert(path) }
        }

        var files: ProgramFiles {
            ProgramFiles { [self] path in lock.withLock { programs.contains(path) } ? nil : .notThere }
        }
    }

    /// The Studio's model and its sessions link, and the onboarding on them, as the app wires
    /// them; the panel answers what `panel` says for each choice.
    struct Wired {
        let link: SessionsLink
        let studio: StudioModel
        let onboarding: OnboardingModel
    }

    func wire(
        defaults: UserDefaults, files: ProgramFiles, asked: Asked = Asked(), shown: ShownWorlds = ShownWorlds(),
        panel: @escaping @MainActor (MacChoice) -> String?
    ) -> Wired {
        let core = SessionsLinkTests.SessionsCore(view: SessionsFixturesForLink.view(terminals: 0))
        let link = SessionsLink(core: core, store: MacSetupStore(defaults: defaults), files: files, home: Self.home, interval: .seconds(60))
        let studio = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(defaults: defaults),
            world: WorldStore(defaults: defaults),
            actions: StudioActions(
                open: { _ in }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in }, showWorld: { shown.list.append($0) },
                choose: { link.choose($0) }),
            state: StudioState(paired: [Self.ccApp], core: .running(version: "0.1.0")))
        link.feed(studio)
        let flow = PairingFlow(
            core: ScriptedPairingCore(), store: MemoryKeyStore(), base: "https://dash.commitcycle.com", label: { "CC for Mac" })
        let onboarding = OnboardingModel(
            pairing: PairingViews(flow).view(leavingOut: [.close]), boards: [Self.ccApp], appearance: studio.appearance,
            world: studio.world, mac: studio.state.mac, defaults: defaults,
            actions: OnboardingActions(
                finish: {}, setAppearance: { _ in }, showWorld: { [weak studio] in studio?.actions.showWorld($0) },
                choose: { [weak link] choice in
                    link?.choose(choice) { choice in
                        asked.choices.append(choice)
                        return panel(choice)
                    }
                },
                lookForPrograms: { [weak link] in Task { await link?.lookForProgramsAgain() } }))
        studio.observe { [weak onboarding, weak studio] in
            guard let onboarding, let studio else { return }
            onboarding.macChanged(studio.state.mac)
            onboarding.worldChanged()
        }
        return Wired(link: link, studio: studio, onboarding: onboarding)
    }

    @Test func whatIsChosenInTheToolsAndTheRepositoriesIsCheckedKeptAndShownAsOnTheSessionsPage() async throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let files = ChangingFiles(["\(Self.home)/.local/bin/claude", "\(Self.home)/tools/cycle"])
        let asked = Asked()
        let wired = wire(defaults: defaults, files: files.files, asked: asked) { choice in
            switch choice {
            case .program(.cycle): "\(Self.home)/tools/cycle"
            case .checkout: "\(Self.home)/code/cc-app"
            default: nil
            }
        }
        let onboarding = wired.onboarding
        var changes = 0
        onboarding.onChange = { changes += 1 }
        // claude in the first usual place, codex and cycle in none, and no checkout: as the Studio
        // found them.
        #expect(onboarding.mac == wired.studio.state.mac)
        #expect(onboarding.tools.map(\.code) == [["\(Self.home)/.local/bin/claude"], [], []])
        #expect(onboarding.repositories.map(\.code) == [[]])

        // Choose… on cycle: the open panel, then the stat, and the page's row says Chosen by you.
        let cycle = try #require(onboarding.tools.last?.actions.first)
        onboarding.rowActions.perform(cycle.action)
        try await until { onboarding.tools.last?.code == ["\(Self.home)/tools/cycle"] }
        #expect(onboarding.tools.last?.lines.last == "Chosen by you")
        #expect(defaults.string(forKey: AppDefaults.cyclePath) == "\(Self.home)/tools/cycle")
        #expect(wired.studio.state.mac.programs[.cycle] == .chosen("\(Self.home)/tools/cycle"), "the sessions page shows it too")

        // Choose… on the board's checkout: the core checks it, and it is kept.
        let checkout = try #require(onboarding.repositories.first?.actions.first)
        onboarding.rowActions.perform(checkout.action)
        try await until { onboarding.repositories.first?.code == ["\(Self.home)/code/cc-app"] }
        #expect(defaults.dictionary(forKey: AppDefaults.checkouts) as? [String: String] == ["pow/cc-app": "\(Self.home)/code/cc-app"])

        // Choose… on claude, canceled: nothing changes.
        let claude = try #require(onboarding.tools.first?.actions.first)
        onboarding.rowActions.perform(claude.action)
        try await until { asked.choices.count == 3 }
        #expect(asked.choices == [.program(.cycle), .checkout(Self.ccApp), .program(.claude)])
        #expect(onboarding.tools.first?.code == ["\(Self.home)/.local/bin/claude"])
        #expect(changes >= 2, "each choice taken drew the steps again")
        // Every key written is the app's own, and none is the onboarding's.
        #expect(Set((defaults.persistentDomain(forName: suite) ?? [:]).keys) == [AppDefaults.cyclePath, AppDefaults.checkouts])
    }

    @Test func theToolsLookForClaudeCodexAndCycleAgainAsTheyShow() async throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let files = ChangingFiles([])
        let wired = wire(defaults: defaults, files: files.files) { _ in nil }
        let onboarding = wired.onboarding
        #expect(onboarding.tools.allSatisfy { $0.chip?.text == "Not found" })
        // Installed while the onboarding is open, on the welcome.
        files.add("/opt/homebrew/bin/claude")
        files.add("/usr/local/bin/codex")
        files.add("\(Self.home)/.bun/bin/cycle")
        onboarding.next()
        onboarding.next()
        #expect(onboarding.step == .tools)
        try await until { onboarding.tools.allSatisfy { $0.chip == nil } }
        #expect(onboarding.tools.map(\.code) == [["/opt/homebrew/bin/claude"], ["/usr/local/bin/codex"], ["\(Self.home)/.bun/bin/cycle"]])
        #expect(onboarding.tools.map { $0.lines.last } == [
            "Found in a usual install place", "Found in a usual install place", "Found in a usual install place",
        ])
        #expect(wired.studio.state.mac.programs[.claude] == .found("/opt/homebrew/bin/claude"), "the Studio's too")
        #expect(defaults.persistentDomain(forName: suite)?.isEmpty ?? true, "a program found is not kept: it is looked for")
    }

    @Test func aWorldPickedIsShownInTheStudioAndOneTheSwitcherShowsIsDrawnInTheStep() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shown = ShownWorlds()
        let wired = wire(defaults: defaults, files: ChangingFiles([]).files, shown: shown) { _ in nil }
        let (studio, onboarding) = (wired.studio, wired.onboarding)
        var changes = 0
        onboarding.onChange = { changes += 1 }
        #expect(studio.state.world == .rooms && onboarding.world.world == .rooms)
        onboarding.choose(.office)
        #expect(studio.state.world == .office, "the Studio shows it, so Open CC opens it there")
        #expect(shown.list == [.office], "the app heard it as from the switcher")
        #expect(defaults.string(forKey: AppDefaults.world) == "office")
        #expect(changes == 1, "picked once, drawn once")
        // The Studio's switcher, with the onboarding open.
        studio.actions.showWorld(.terminal)
        #expect(onboarding.world.world == .terminal && changes == 2)
        #expect(WorldStore(defaults: defaults).world == .terminal)
    }

    @Test func aSecondRunStartsFromWhatTheSessionsPageAndTheSwitcherKept() async throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let files = ChangingFiles(["\(Self.home)/tools/claude"])
        do {
            let first = wire(defaults: defaults, files: files.files) { choice in
                switch choice {
                case .program(.claude): "\(Self.home)/tools/claude"
                case .checkout: "\(Self.home)/code/cc-app"
                default: nil
                }
            }
            first.onboarding.choose(.program(.claude))
            first.onboarding.choose(.checkout(Self.ccApp))
            first.onboarding.choose(.orbit)
            first.onboarding.choose(.dark)
            try await until { first.onboarding.repositories.first?.code == ["\(Self.home)/code/cc-app"] }
            try await until { first.onboarding.tools.first?.code == ["\(Self.home)/tools/claude"] }
            await first.link.checksDone()
        }
        // The app launched again: every store reads the defaults afresh.
        let second = wire(defaults: defaults, files: files.files) { _ in nil }
        #expect(second.onboarding.tools.first?.code == ["\(Self.home)/tools/claude"])
        #expect(second.onboarding.tools.first?.lines.last == "Chosen by you")
        #expect(second.onboarding.repositories.first?.code == ["\(Self.home)/code/cc-app"])
        #expect(second.onboarding.world.world == .orbit && second.studio.state.world == .orbit)
        #expect(second.onboarding.appearance.appearance == .dark)
        #expect(second.onboarding.step == .welcome && !second.onboarding.isFinished, "Open CC was not pressed")
    }
}

/// The worlds the app heard the Studio show, in order.
@MainActor
final class ShownWorlds {
    var list: [World] = []
}
