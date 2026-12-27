import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

/// The onboarding in six steps (CC-68): Back and Continue take the steps in their order, and
/// only the pair step waits; the tools show claude, codex (CC-65) and cycle, and the repositories
/// each paired board's checkout, as each board's Agent sessions page shows them (CC-57), each with its
/// Choose…, and neither is needed to continue; the world is kept under its own key and shown in
/// the Studio, and the appearance under its own; and a second run starts from what those stores
/// kept, as the onboarding keeps nothing of its own but its finished flag.
@Suite @MainActor struct OnboardingSixStepsTests {
    let ccApp = OnboardingFixtures.ccApp
    let commitcycle = OnboardingFixtures.commitcycle
    let home = OnboardingFixtures.home
    /// Where the fixtures' Mac looks for claude, codex and cycle, as the sessions page lists them.
    let usualPlaces =
        "/Users/someone/.local/bin, /Users/someone/.claude/local, /opt/homebrew/bin, /usr/local/bin or /Users/someone/.bun/bin"

    func model(
        boards: [BoardName] = [OnboardingFixtures.ccApp], mac: MacSetup = MacSetup(),
        appearance: AppearanceStore = AppearanceStore(holding: .system), world: WorldStore? = nil,
        defaults: UserDefaults? = nil, actions: OnboardingActions = .none, step: OnboardingStep = .welcome
    ) -> OnboardingModel {
        OnboardingModel(
            pairing: FixedPairing(), boards: boards, appearance: appearance, world: world, mac: mac,
            copy: try! OnboardingCopy(contentsOf: OnboardingCopy.file!), defaults: defaults, actions: actions, step: step)
    }

    /// A suite of the defaults of its own, removed when `body` ends.
    func withDefaults(_ body: (UserDefaults, String) throws -> Void) throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults, suite)
    }

    // MARK: - The steps

    @Test func continueTakesTheSixStepsInOrderAndBackTakesThemBack() {
        let onboarding = model()
        var footers: [OnboardingFooter] = []
        for step in OnboardingStep.allCases {
            #expect(onboarding.step == step)
            footers.append(onboarding.footer)
            onboarding.next()
        }
        #expect(footers.map(\.step) == OnboardingStep.allCases)
        #expect(footers.map(\.back) == [nil, .footerBack, .footerBack, .footerBack, .footerBack, .footerBack])
        #expect(footers.map(\.next) == [.footerContinue, .footerContinue, .footerContinue, .footerContinue, .footerContinue, .footerOpen])
        #expect(footers.allSatisfy { $0.nextEnabled && $0.reason == nil }, "a board is paired: nothing waits")
        #expect(
            OnboardingStep.allCases.map { onboarding.copy.step($0) }
                == ["Step 1 of 6", "Step 2 of 6", "Step 3 of 6", "Step 4 of 6", "Step 5 of 6", "Step 6 of 6"])

        // Back, from the last step to the first, and Back on the first goes nowhere.
        let back = model(step: .world)
        var visited: [OnboardingStep] = [back.step]
        for _ in 0..<OnboardingStep.allCases.count {
            back.back()
            visited.append(back.step)
        }
        #expect(visited == [.world, .decisions, .repositories, .tools, .pair, .welcome, .welcome])
        #expect(OnboardingStep.tools.previous == .pair && OnboardingStep.tools.next == .repositories)
        #expect(OnboardingStep.repositories.next == .decisions && OnboardingStep.world.next == nil)
    }

    @Test func onlyThePairStepWaitsAndTheToolsAndTheRepositoriesLetAPersonContinueWithoutThem() throws {
        try withDefaults { defaults, suite in
            let finished = Finished()
            let actions = OnboardingActions(finish: { finished.flags.append(true) }, setAppearance: { _ in })
            // Nothing found, nothing chosen: no claude, no cycle, no checkout of either board.
            let onboarding = model(
                boards: [], mac: OnboardingFixtures.toolsNotFound, defaults: defaults, actions: actions)
            onboarding.next()
            #expect(onboarding.step == .pair && !onboarding.canContinue && onboarding.footer.reason == .footerPairFirst)
            onboarding.next()
            #expect(onboarding.step == .pair, "the pair step waits for a board's key")
            // The board's key is stored, and the Keychain holds it.
            onboarding.pairingChanged(.paired(ccApp, typed: ccApp, replaced: 0))
            onboarding.paired([ccApp])
            onboarding.next()
            #expect(onboarding.step == .tools)
            #expect(onboarding.tools.allSatisfy { $0.chip?.text == "Not found" }, "neither program is found")
            #expect(onboarding.canContinue && onboarding.footer.nextEnabled && onboarding.footer.reason == nil)
            onboarding.next()
            #expect(onboarding.step == .repositories)
            #expect(onboarding.repositories.map(\.code) == [[]], "no checkout chosen")
            #expect(onboarding.canContinue && onboarding.footer.nextEnabled && onboarding.footer.reason == nil)
            onboarding.next()
            #expect(onboarding.step == .decisions && onboarding.canContinue)
            onboarding.next()
            #expect(onboarding.step == .world && onboarding.canContinue)
            onboarding.next()
            #expect(finished.flags == [true], "Open CC with no tool and no checkout")
            #expect(Set((defaults.persistentDomain(forName: suite) ?? [:]).keys) == [AppDefaults.onboardingFinished])
            // The steps the machine passed on Continue say why none of it is needed, in its copy.
            #expect(onboarding.copy[.toolsLater].hasPrefix("None is needed to continue."))
            #expect(onboarding.copy[.repositoriesLater].hasPrefix("None is needed to continue."))
        }
    }

    // MARK: - The tools

    @Test func theToolsShowClaudeCodexAndCycleFoundNotFoundChosenAndRefusedAsTheSessionsPageDoes() {
        let claudeFor = "Lists this Mac's agent sessions, and starts a task's session."
        // CC-65: without claude, CC still starts Codex's sessions and lists them.
        let claudeWithout = "Without it, CC starts no Claude Code session, and lists only those whose hooks tell it of them."
        let codexFor = "Starts a task's session in Codex."
        let codexWithout = "Without it, CC starts no Codex session, and still lists those that run."
        let cycleFor = "Starts a task's session, and closes a task or sends it back in its own checkout."
        let cycleWithout = "Without it, CC starts no session, and closes or sends back a task on the board instead."

        // Found in the usual install places.
        let found = model(mac: OnboardingFixtures.toolsFound).tools
        #expect(found.map(\.id) == ["claude", "codex", "cycle"])
        #expect(found.map(\.title) == ["claude", "codex", "cycle"])
        #expect(found.map(\.lines) == [
            [claudeFor, claudeWithout, "Found in a usual install place"], [codexFor, codexWithout, "Found in a usual install place"],
            [cycleFor, cycleWithout, "Found in a usual install place"],
        ])
        #expect(found.map(\.code) == [["\(home)/.local/bin/claude"], ["/opt/homebrew/bin/codex"], ["/opt/homebrew/bin/cycle"]])
        #expect(found.map(\.chip) == [nil, nil, nil])
        #expect(
            found.first?.voiceOver
                == "claude: \(home)/.local/bin/claude. Found in a usual install place. \(claudeFor) \(claudeWithout)")
        #expect(found[1].voiceOver == "codex: /opt/homebrew/bin/codex. Found in a usual install place. \(codexFor) \(codexWithout)")

        // In none of them: where it was looked for, each with the page's chip, claude's a warning.
        let notFound = model(mac: OnboardingFixtures.toolsNotFound).tools
        #expect(notFound.map(\.lines) == [
            [claudeFor, claudeWithout, "Not in \(usualPlaces)"], [codexFor, codexWithout, "Not in \(usualPlaces)"],
            [cycleFor, cycleWithout, "Not in \(usualPlaces)"],
        ])
        #expect(notFound.map(\.code) == [[], [], []])
        #expect(notFound.map(\.chip) == [
            Chip(text: "Not found", tone: .warning), Chip(text: "Not found", tone: .neutral), Chip(text: "Not found", tone: .neutral),
        ])
        #expect(
            !notFound.contains { $0.lines.contains("Without it, CC lists only the Claude Code sessions whose hooks tell it of them.") },
            "the page's shorter line gives way to the onboarding's")
        #expect(
            notFound[1].lines.filter { $0 == codexWithout }.count == 1,
            "codex's line on the page is the onboarding's own, said once")

        // Chosen by the person, from a folder the app does not look in.
        let chosen = model(mac: OnboardingFixtures.toolsChosen).tools
        #expect(chosen.map { $0.lines.last } == ["Chosen by you", "Chosen by you", "Chosen by you"])
        #expect(chosen.map(\.code) == [["\(home)/.npm-global/bin/claude"], ["\(home)/.npm-global/bin/codex"], ["\(home)/tools/cycle"]])

        // A file chosen that is not cycle: the page's refusal, and its chip.
        let refused = model(mac: OnboardingFixtures.toolsRefused).tools
        #expect(refused.map(\.id) == ["claude", "codex", "cycle"])
        #expect(refused[2].lines == [
            cycleFor, cycleWithout, "Not in \(usualPlaces)",
            "Not taken: \(home)/Downloads/cycle-0.1.26.tar.gz is not named cycle. Choose the program named cycle.",
        ])
        #expect(refused[2].chip == Chip(text: "Refused", tone: .danger))

        // Every state: the page's own row, its lines after the onboarding's two, its path, chip and
        // Choose…, which opens the program's open panel.
        for mac in [OnboardingFixtures.toolsFound, OnboardingFixtures.toolsNotFound, OnboardingFixtures.toolsChosen, OnboardingFixtures.toolsRefused] {
            for (program, row) in zip(MacProgram.allCases, model(mac: mac).tools) {
                let page = SessionsPresenter.programRow(program, mac: mac, saysWithout: false)
                #expect(Array(row.lines.dropFirst(2)) == page.lines, "\(program)")
                #expect(row.code == page.code && row.chip == page.chip && row.actions == page.actions, "\(program)")
                #expect(row.voiceOver.hasPrefix(page.voiceOver), "\(program)")
                #expect(row.actions.map(\.text) == ["Choose…"] && row.actions.map(\.action) == [.choose(.program(program))])
            }
        }
        #expect(
            model(mac: OnboardingFixtures.toolsFound).tools.flatMap(\.actions).map(\.voiceOver)
                == ["Choose the claude CC names to the core", "Choose the codex CC starts Codex sessions with", "Choose the cycle CC names"])
    }

    @Test func eachToolSaysWhatItIsForAndWhatCannotBeDoneWithoutIt() {
        let copy = model().copy
        #expect(OnboardingText.tools.keys.sorted { $0.rawValue < $1.rawValue } == MacProgram.allCases.sorted { $0.rawValue < $1.rawValue })
        for (program, texts) in OnboardingText.tools {
            #expect(texts.count == 2, "\(program): what it is for, then what cannot be done without it")
            #expect(copy[texts[1]].hasPrefix("Without it, CC "), "\(program)")
        }
        // claude lists and starts sessions; cycle starts a task's session, and closes or sends back
        // in the task's checkout.
        #expect(copy[.toolsClaude].contains("Lists this Mac's agent sessions") && copy[.toolsClaude].contains("starts a task's session"))
        #expect(copy[.toolsCycle].contains("Starts a task's session") && copy[.toolsCycle].contains("closes a task or sends it back"))
        #expect(copy[.toolsCycleWithout].contains("on the board instead"))
        // CC-65: codex starts a task's session in Codex; without it, Codex's sessions are still listed.
        #expect(copy[.toolsCodex].contains("in Codex") && copy[.toolsCodexWithout].contains("starts no Codex session"))
        #expect(copy[.toolsClaudeWithout].contains("starts no Claude Code session"))
        // How the app finds them: a look in the usual places, or the person's choice, and no run.
        #expect(copy[.toolsLede].contains("usual install places") && copy[.toolsLede].contains("does not run it to find it"))
    }

    // MARK: - The repositories

    @Test func theRepositoriesShowEachPairedBoardsCheckoutNotChosenChosenCheckingAndRefused() {
        let boards = OnboardingFixtures.boards
        // Not chosen yet: the page's words, under each board's name.
        let notChosen = model(boards: boards, mac: OnboardingFixtures.repositoriesNotChosen).repositories
        #expect(notChosen.map(\.id) == ["pow/cc-app", "pow/commitcycle"])
        #expect(notChosen.map(\.title) == ["pow/cc-app", "pow/commitcycle"])
        #expect(notChosen.map(\.lines) == [
            ["Not chosen yet: the top folder of a checkout of pow/cc-app on this Mac."],
            ["Not chosen yet: the top folder of a checkout of pow/commitcycle on this Mac."],
        ])
        #expect(notChosen.map(\.code) == [[], []] && notChosen.map(\.chip) == [nil, nil])
        #expect(notChosen.map(\.voiceOver) == ["pow/cc-app: not chosen yet", "pow/commitcycle: not chosen yet"])

        // Chosen, and taken by the core.
        let chosen = model(boards: boards, mac: OnboardingFixtures.repositoriesChosen).repositories
        #expect(chosen.map(\.lines) == [[], []])
        #expect(chosen.map(\.code) == [["\(home)/code/cc-app"], ["\(home)/code/commitcycle"]])
        #expect(chosen.map(\.voiceOver) == ["pow/cc-app: \(home)/code/cc-app", "pow/commitcycle: \(home)/code/commitcycle"])

        // One being checked, and one refused.
        let checking = model(boards: boards, mac: OnboardingFixtures.repositoriesChecking).repositories
        #expect(checking[1].lines == ["Checking \(home)/code/commitcycle…"] && checking[1].chip == Chip(text: "Checking", tone: .info))
        let refused = model(boards: boards, mac: OnboardingFixtures.repositoriesRefused).repositories
        #expect(refused[1].chip == Chip(text: "Refused", tone: .danger))
        #expect(
            refused[1].lines == [
                "Not taken: \(home)/code/commitcycle/apps is inside the checkout \(home)/code/commitcycle, not its top folder. Choose \(home)/code/commitcycle."
            ])

        // Every state: the page's own row but for its title, and Choose…, which opens the board's.
        for mac in [
            OnboardingFixtures.repositoriesNotChosen, OnboardingFixtures.repositoriesChosen, OnboardingFixtures.repositoriesChecking,
            OnboardingFixtures.repositoriesRefused,
        ] {
            for (board, row) in zip(boards, model(boards: boards, mac: mac).repositories) {
                let page = SessionsPresenter.checkoutRow(board, mac: mac)
                #expect(row.lines == page.lines && row.code == page.code && row.chip == page.chip && row.actions == page.actions)
                #expect(row.actions.map(\.action) == [.choose(.checkout(board))])
                #expect(row.actions.map(\.voiceOver) == ["Choose the checkout of \(board) on this Mac"])
            }
        }
        // No board paired: no row, and the step's line says so.
        #expect(model(boards: [], mac: OnboardingFixtures.repositoriesChosen).repositories.isEmpty)
        #expect(model().copy[.repositoriesNone] == "No board is paired with this Mac.")
    }

    @Test func chooseOnARowAsksTheAppForTheOpenPanelOfThatChoiceUnlessTheCoreIsCheckingIt() {
        let asked = Chosen()
        let actions = OnboardingActions(finish: {}, setAppearance: { _ in }, choose: { asked.list.append($0) })
        let onboarding = model(boards: OnboardingFixtures.boards, mac: OnboardingFixtures.repositoriesChecking, actions: actions)
        let rows = onboarding.tools + onboarding.repositories
        for button in rows.flatMap(\.actions) {
            onboarding.rowActions.perform(button.action)
        }
        // pow/commitcycle's folder is being checked: its Choose… opens nothing, as on the page.
        #expect(asked.list == [.program(.claude), .program(.codex), .program(.cycle), .checkout(ccApp)])
        onboarding.choose(.checkout(commitcycle))
        #expect(asked.list.count == 4)
        // Checked: it opens again.
        var done = onboarding.mac
        done.checking = [:]
        onboarding.macChanged(done)
        onboarding.choose(.checkout(commitcycle))
        #expect(asked.list.last == .checkout(commitcycle))
        // The rows' other actions do nothing here.
        onboarding.rowActions.perform(StudioAction.open(.sessions(ccApp)))
        onboarding.rowActions.perform(StudioAction.readAgain(ccApp))
        #expect(asked.list.count == 5)
    }

    @Test func theToolsAndTheRepositoriesAreDrawnAgainWhenTheMacChanges() {
        let onboarding = model(mac: OnboardingFixtures.toolsNotFound, step: .tools)
        var changes = 0
        onboarding.onChange = { changes += 1 }
        onboarding.macChanged(OnboardingFixtures.toolsNotFound)
        #expect(changes == 0, "the same Mac is no change")
        onboarding.macChanged(OnboardingFixtures.toolsChosen)
        #expect(changes == 1)
        #expect(onboarding.mac == OnboardingFixtures.toolsChosen)
        #expect(onboarding.tools.map { $0.lines.last } == ["Chosen by you", "Chosen by you", "Chosen by you"])
        var chosen = OnboardingFixtures.toolsChosen
        chosen.checkouts[ccApp] = "\(home)/code/cc-app"
        onboarding.macChanged(chosen)
        #expect(changes == 2)
        #expect(onboarding.repositories.map(\.code) == [["\(home)/code/cc-app"]])
    }

    @Test func theAppLooksForTheProgramsAgainEachTimeTheToolsShow() {
        let looked = Heard()
        let actions = OnboardingActions(finish: {}, setAppearance: { _ in }, lookForPrograms: { looked.list.append("look") })
        let onboarding = model(actions: actions)
        onboarding.next()
        #expect(looked.list.isEmpty, "not on the welcome or the pair step")
        onboarding.next()
        #expect(onboarding.step == .tools && looked.list.count == 1)
        onboarding.next()
        onboarding.next()
        #expect(looked.list.count == 1, "not on the repositories or how decisions work")
        onboarding.back()
        onboarding.back()
        #expect(onboarding.step == .tools && looked.list.count == 2, "Back to the tools looks again")
    }

    // MARK: - The world and the appearance

    @Test func aWorldPickedIsKeptUnderItsOwnKeyAndShownInTheStudioAndTheAppearanceUnderItsOwn() throws {
        try withDefaults { defaults, suite in
            let shown = Shown()
            let applied = Applied()
            let finished = Finished()
            let actions = OnboardingActions(
                finish: { finished.flags.append(true) }, setAppearance: { applied.list.append($0) }, showWorld: { shown.list.append($0) })
            let onboarding = model(
                appearance: AppearanceStore(defaults: defaults), world: WorldStore(defaults: defaults), defaults: defaults,
                actions: actions, step: .world)
            var changes = 0
            onboarding.onChange = { changes += 1 }
            #expect(onboarding.world.world == .rooms && onboarding.appearance.appearance == .system, "Rooms and System until picked")
            func keys() -> Set<String> { Set((defaults.persistentDomain(forName: suite) ?? [:]).keys) }
            #expect(keys().isEmpty)

            onboarding.choose(.office)
            #expect(shown.list == [.office] && changes == 1)
            #expect(keys() == [AppDefaults.world], "the world under its own key, and nothing else")
            #expect(defaults.string(forKey: AppDefaults.world) == "office")
            #expect(WorldStore(defaults: defaults).world == .office, "kept for the Studio's next launch")

            onboarding.choose(.dark)
            #expect(applied.list == [.dark] && changes == 2)
            #expect(keys() == [AppDefaults.world, AppDefaults.appearance], "the appearance under its own")
            #expect(defaults.string(forKey: AppDefaults.world) == "office", "picking an appearance leaves the world")
            #expect(AppearanceStore(defaults: defaults).appearance == .dark)

            for world in World.allCases {
                onboarding.choose(world)
                #expect(WorldStore(defaults: defaults).world == world, "\(world)")
            }
            #expect(shown.list == [.office] + World.allCases)
            onboarding.choose(.orbit)
            onboarding.next()
            #expect(finished.flags == [true])
            #expect(keys() == [AppDefaults.world, AppDefaults.appearance, AppDefaults.onboardingFinished])
            #expect(keys().isSubset(of: AppDefaults.owned))
            #expect(defaults.string(forKey: AppDefaults.world) == "orbit" && AppearanceStore(defaults: defaults).appearance == .dark)
        }
    }

    @Test func theWorldStepNamesTheWorldsAsTheSwitcherDoesAndTheAppearancesAsTheirControlDoes() {
        let copy = model().copy
        #expect(World.allCases.map { copy[OnboardingText.label(of: $0)] } == ["Rooms", "Office", "Orbit", "Terminal"])
        #expect(World.allCases.map { copy[OnboardingText.label(of: $0)] } == World.allCases.map(\.name))
        #expect(copy[.worldChoices] == WorldSwitcher.title)
        // Each world's line is what VoiceOver reads for it in the switcher, after its name.
        for world in World.allCases {
            let line = copy[OnboardingText.detail(of: world)]
            #expect(world.voiceOver == "\(world.name), \(line.prefix(1).lowercased() + line.dropFirst())", "\(world)")
        }
        #expect(Appearance.allCases.map { copy[OnboardingText.label(of: $0)] } == Appearance.allCases.map(\.label))
    }

    @Test func aWorldChosenInTheStudiosSwitcherIsDrawnAgainOnce() {
        let store = WorldStore(holding: .rooms)
        let onboarding = model(world: store, step: .world)
        var changes = 0
        onboarding.onChange = { changes += 1 }
        // Any change of the Studio's state: the same world is no change.
        onboarding.worldChanged()
        #expect(changes == 0)
        // The Studio's switcher sets the store the onboarding shares.
        store.world = .terminal
        onboarding.worldChanged()
        onboarding.worldChanged()
        #expect(changes == 1)
        #expect(onboarding.world.world == .terminal)
        // Picked here, it is drawn once, and the Studio's change that follows is none.
        onboarding.choose(.office)
        onboarding.worldChanged()
        #expect(changes == 2)
    }

    // MARK: - A second run

    @Test func aSecondRunStartsFromWhatTheStoresKept() throws {
        try withDefaults { defaults, suite in
            // The first run: the world, the appearance, a program and a checkout chosen, each
            // kept by its own store; then Open CC.
            let first = model(
                appearance: AppearanceStore(defaults: defaults), world: WorldStore(defaults: defaults), defaults: defaults)
            for _ in 0..<5 { first.next() }
            #expect(first.step == .world)
            first.choose(.terminal)
            first.choose(.light)
            let store = MacSetupStore(defaults: defaults)
            store.setChosen("\(home)/tools/cycle", for: .cycle)
            store.setCheckout("\(home)/code/cc-app", for: ccApp)
            first.next()
            #expect(first.isFinished)

            // The second, from Set up CC for Mac… after a relaunch: every store read again.
            let kept = MacSetupStore(defaults: defaults)
            let mac = MacSetup(
                checkouts: kept.checkouts,
                programs: [
                    .claude: .notFound(searched: MacProgram.usualPlaces(home: home)),
                    .codex: .notFound(searched: MacProgram.usualPlaces(home: home)), .cycle: .chosen(try #require(kept.chosen(.cycle))),
                ])
            let second = model(
                mac: mac, appearance: AppearanceStore(defaults: defaults), world: WorldStore(defaults: defaults), defaults: defaults)
            #expect(second.step == .welcome && second.isFinished)
            #expect(second.world.world == .terminal && second.appearance.appearance == .light)
            #expect(second.tools.map { $0.lines.dropFirst(2).first } == ["Not in \(usualPlaces)", "Not in \(usualPlaces)", "Chosen by you"])
            #expect(second.tools.map(\.code) == [[], [], ["\(home)/tools/cycle"]])
            #expect(second.repositories.map(\.code) == [["\(home)/code/cc-app"]])
            // The onboarding wrote its flag alone; the rest is the stores' own.
            #expect(
                Set((defaults.persistentDomain(forName: suite) ?? [:]).keys)
                    == [AppDefaults.world, AppDefaults.appearance, AppDefaults.onboardingFinished, AppDefaults.cyclePath, AppDefaults.checkouts])
        }
    }
}

/// The choices the onboarding asked the app to open an open panel for, in order.
@MainActor final class Chosen {
    var list: [MacChoice] = []
}

/// The worlds the onboarding asked the app to show in the Studio, in order.
@MainActor final class Shown {
    var list: [World] = []
}
