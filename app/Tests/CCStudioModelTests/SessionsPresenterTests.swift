import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// The agent sessions page (CC-57): this Mac's sessions in a board's checkouts, those with a
/// task first, then the Leads, apart, marked No task; a session a Lead started says so, found
/// through herdr-core's parent terminal or through the processes' parents; a session in no
/// board's folder is on no board's list; herdr-core stopped is said in words; and the board's
/// checkout, claude, codex (CC-65) and cycle each have Choose…, a refused choice said in words.
/// Codex's sessions are listed beside Claude Code's, each with its engine, as a host's are
/// (CC-64), and one nothing reports says so (CC-65). Every row that leads somewhere opens a page
/// in the app: a task's, or another board's sessions.
@Suite @MainActor struct SessionsPresenterTests {
    static let context = StudioFixtures.model(StudioState()).context
    static let ccApp = SessionsFixtures.ccApp
    static let commitcycle = SessionsFixtures.commitcycle
    static let noBreak = "\u{00A0}"

    func screen(_ state: StudioState) -> StudioScreen {
        StudioPresenter.screen(state, appearance: .system, context: Self.context)
    }

    func page(named name: String) throws -> PageScreen {
        let state = try #require(SessionsFixtures.state(named: name), "no state \(name)")
        return try #require(screen(state).page)
    }

    func section(_ page: PageScreen, _ id: String) throws -> PageSection {
        try #require(page.sections.first { $0.id == id }, "no part \(id) in \(page.sections.map(\.id))")
    }

    func rows(_ section: PageSection) -> [PageRow] {
        section.blocks.flatMap { block -> [PageRow] in
            if case .rows(let rows) = block { return rows }
            return []
        }
    }

    func facts(_ section: PageSection) -> [String: String] {
        var facts: [String: String] = [:]
        for block in section.blocks {
            if case .facts(let list) = block { for fact in list { facts[fact.label] = fact.value } }
        }
        return facts
    }

    func texts(_ section: PageSection) -> [String] {
        section.blocks.compactMap { block in
            switch block {
            case .text(let text), .empty(let text), .more(let text), .subheading(let text): text
            default: nil
            }
        }
    }

    /// Every place the page leads to, from its rows, facts and buttons.
    func places(_ page: PageScreen) -> [Place] {
        var places: [Place] = []
        for block in page.sections.flatMap(\.blocks) {
            switch block {
            case .rows(let rows):
                places += rows.compactMap(\.place)
                places += rows.flatMap(\.links).map(\.place)
                for button in rows.flatMap(\.actions) { if case .open(let place) = button.action { places.append(place) } }
            case .facts(let facts): places += facts.compactMap(\.place)
            default: break
            }
        }
        return places
    }

    // MARK: - No session

    @Test func withNoSessionThePageSaysSoAndStillOffersTheCheckoutClaudeAndCycle() throws {
        let page = try page(named: "sessions-none")
        #expect(page.eyebrow == "pow/cc-app" && page.title == "Agent sessions")
        #expect(page.voiceOver == "pow/cc-app. Agent sessions")
        #expect(page.back == BackButton(text: "Back", voiceOver: "Back to pow/cc-app"))
        #expect(page.notice == nil && page.loading == nil && page.empty == nil)
        // CC-64: Machines comes last on every sessions page, with no host named here.
        #expect(page.sections.map(\.id) == ["sessions", "this-mac", "machines"])
        let sessions = try section(page, "sessions")
        #expect(sessions.title == "Sessions" && sessions.count == "0")
        #expect(texts(sessions) == ["No session on this Mac is in a checkout of pow/cc-app now."])
        let mac = try section(page, "this-mac")
        #expect(mac.title == "On this Mac")
        #expect(
            facts(mac) == [
                "Terminals": "herdr-core runs, and keeps no terminal running",
                "Hooks": "Listening for the sessions whose hooks tell CC of them",
                "Claude Code's list": "Read every 30 s with /Users/someone/.local/bin/claude",
            ])
        #expect(rows(mac).map(\.title) == ["Checkout on this Mac", "claude", "codex", "cycle"])
        #expect(rows(mac).allSatisfy { $0.place == nil && $0.actions.map(\.text) == ["Choose…"] })
        #expect(places(page).isEmpty)

        let studio = screen(try #require(SessionsFixtures.state(named: "sessions-none")))
        #expect(studio.thisMac.sessions == "No sessions · no terminals kept running")
        let room = SessionsPresenter.roomRow(Self.ccApp, state: try #require(SessionsFixtures.state(named: "sessions-none")), context: Self.context)
        #expect(room == LinkRow(text: "Agent sessions", voiceOver: "Agent sessions: none on this Mac in pow/cc-app's checkouts now", place: .sessions(Self.ccApp)))
    }

    // MARK: - Workers and Leads on two boards

    @Test func theSessionsWithATaskComeFirstThenTheLeadsApartEachMarkedNoTask() throws {
        let page = try page(named: "sessions-two-boards")
        #expect(page.sections.map(\.id) == ["with-a-task", "leads", "elsewhere", "this-mac", "machines"])
        let withTask = try section(page, "with-a-task")
        #expect(withTask.title == "With a task" && withTask.count == "2")
        let workers = rows(withTask)
        #expect(workers.map(\.title) == ["cc-15", "cc-14"])
        #expect(workers.map(\.place) == [.task(Self.ccApp, "CC-15"), .task(Self.ccApp, "CC-14")])
        #expect(workers.allSatisfy { $0.tag == nil })

        // Its agent, its engine, its task and the task's state on the board, its own state and
        // since when, the grant's time left, and that a Lead started it.
        let byProcess = workers[0]
        #expect(
            byProcess.lines == [
                "CC-15 · In Progress · Claude Code", "Working for 40\(Self.noBreak)s", "Grant not read yet", "Started by Lead, not by you",
            ])
        #expect(byProcess.code == ["/Users/someone/code/cc-app-wt/cc-15"])
        #expect(byProcess.chip == Chip(text: "Working", tone: .primary))
        #expect(
            byProcess.voiceOver
                == "cc-15, Working. CC-15, In Progress, Claude Code. Working for 40\(Self.noBreak)s. Grant not read yet. Started by Lead, not by you. Its Lead: Lead for P-1. In /Users/someone/code/cc-app-wt/cc-15"
        )
        let byTerminal = workers[1]
        #expect(
            byTerminal.lines == [
                "CC-14 · In Progress · Claude Code", "Waiting 2\(Self.noBreak)min for your permission", "Grant · 2h 40m left",
                "Started by Lead, not by you",
            ])
        #expect(byTerminal.chip == Chip(text: "Needs you", tone: .warning))

        let leads = try section(page, "leads")
        #expect(leads.title == "Leads" && leads.count == "2")
        let leadRows = rows(leads)
        #expect(leadRows.map(\.title) == ["cc-app", "Lead for P-1"])
        #expect(leadRows.allSatisfy { $0.tag == Chip(text: "No task", tone: .neutral) && $0.place == nil })
        #expect(leadRows[0].lines == ["On main · Claude Code", "Ended 7\(Self.noBreak)min ago"])
        #expect(leadRows[0].chip == Chip(text: "Ended", tone: .neutral))
        #expect(leadRows[1].lines == ["On main · Claude Code", "Working for 12\(Self.noBreak)min"])
        #expect(leadRows[1].voiceOver == "Lead for P-1, Working, No task. On main, Claude Code. Working for 12\(Self.noBreak)min. In /Users/someone/code/cc-app")
        // Nothing says what a session may write: the app cannot see whether a hook guards it.
        let words = page.sections.flatMap { section in self.rows(section).flatMap { [$0.title, $0.voiceOver] + $0.lines } }
        #expect(!words.contains { $0.contains("denied") || $0.contains("allowed") })
    }

    @Test func aSessionALeadStartedSaysSoWhetherHerdrCoresParentOrTheProcessesFoundIt() throws {
        // The core found one through the Lead's terminal in the app's herdr-core, and one through
        // the processes' parents: it says the same of both, and names the Lead.
        #expect(SessionsFixtures.byTerminal.terminal == "t4" && SessionsFixtures.byProcess.terminal == nil)
        let page = try page(named: "sessions-two-boards")
        let workers = rows(try section(page, "with-a-task"))
        for worker in workers {
            #expect(worker.lines.last == "Started by Lead, not by you", "\(worker.id)")
            #expect(worker.voiceOver.contains("Started by Lead, not by you. Its Lead: Lead for P-1."), "\(worker.voiceOver)")
        }
        // A session started through CC says so; one you started says nothing of it.
        let other = try self.page(named: "sessions-other-board")
        let theirs = rows(try section(other, "with-a-task"))
        #expect(theirs.map(\.title) == ["commitcycle-CC-1431", "commitcycle-CC-1428"])
        #expect(theirs[0].lines == ["CC-1431 · In Progress · Claude Code", "Working for 6\(Self.noBreak)min", "Grant · 3h 12m left"])
        #expect(theirs[1].lines == ["CC-1428 · In Progress · Claude Code", "Turn ended 18\(Self.noBreak)min ago", "Grant expired", "Started through CC"])
        #expect(theirs[1].chip == Chip(text: "Idle", tone: .neutral))
        // CC-60: one you started opens its task's page; one started through CC, its session's.
        #expect(theirs[0].place == .task(Self.commitcycle, "CC-1431"))
        #expect(theirs[1].place == .session(Self.commitcycle, "CC-1428"))
        #expect(rows(try section(other, "leads")).map(\.title) == ["Triage the plan"])
    }

    @Test func aSessionInNoBoardsFolderIsOnNoBoardsListAndTheOtherBoardsPageListsItsOwn() throws {
        let page = try page(named: "sessions-two-boards")
        let listed = ["with-a-task", "leads"].flatMap { id in (try? section(page, id)).map(rows) ?? [] }.map(\.id)
        #expect(!listed.contains("pid:47710"))
        let elsewhere = try section(page, "elsewhere")
        #expect(elsewhere.title == "Elsewhere on this Mac" && elsewhere.count == nil)
        let others = rows(elsewhere)
        #expect(others.map(\.title) == ["pow/commitcycle", "In no board's folder"])
        #expect(others[0].lines == ["3 sessions"] && others[0].place == .sessions(Self.commitcycle))
        #expect(others[0].voiceOver == "pow/commitcycle: 3 sessions in its checkouts")
        #expect(others[1].lines == ["1 session"] && others[1].code == ["/Users/someone/notes"] && others[1].place == nil)
        #expect(others[1].voiceOver == "In no board's folder: 1 session, in /Users/someone/notes")
        // pow/commitcycle's own page lists its three, and names pow/cc-app's three that have not
        // ended elsewhere, as pow/cc-app's room counts them.
        let other = try self.page(named: "sessions-other-board")
        #expect(self.rows(try section(other, "elsewhere")).map(\.lines) == [["3 sessions"], ["1 session"]])
    }

    @Test func aBoardThisMacIsNotPairedWithIsNamedAndOpensNothing() throws {
        var state = try #require(SessionsFixtures.state(named: "sessions-two-boards"))
        var view = SessionsFixtures.twoBoards
        view.sessions.rows.append(
            SessionsFixtures.session("elsewhere-1", cwd: "/Users/someone/code/acme", branch: "main", board: BoardName("acme/site"), state: .working, ago: 30))
        state.receiveSessions(view)
        let others = rows(try section(try #require(screen(state).page), "elsewhere"))
        #expect(others.map(\.title) == ["acme/site", "pow/commitcycle", "In no board's folder"])
        #expect(others[0].lines == ["1 session · not paired with this Mac"] && others[0].place == nil)
    }

    @Test func theSessionsTheCoreLeftOutAreSaidAfterTheLastList() throws {
        var state = try #require(SessionsFixtures.state(named: "sessions-two-boards"))
        for (left, words) in [(1, "1 more session on this Mac is not listed here"), (12, "12 more sessions on this Mac are not listed here")] {
            var view = SessionsFixtures.twoBoards
            view.sessions.leftOut = left
            state.receiveSessions(view)
            let page = try #require(screen(state).page)
            // Before This Mac, and Machines (CC-64).
            let last = try #require(page.sections.dropLast(2).last)
            #expect(last.id == "elsewhere" && texts(last) == [words])
        }
    }

    // MARK: - The room, This Mac, and herdr-core stopped

    @Test func theRoomAndThisMacNameTheSessionsAndCountTheTerminals() throws {
        let state = try #require(SessionsFixtures.state(named: "sessions-room"))
        let studio = screen(state)
        let room = try #require(studio.room)
        #expect(
            room.sessions
                == LinkRow(
                    text: "3 sessions · Agent sessions", voiceOver: "Agent sessions: 3 sessions on this Mac in pow/cc-app's checkouts, 1 needs you",
                    place: .sessions(Self.ccApp)))
        // Seven run on this Mac, one has ended; herdr-core keeps four terminals.
        #expect(studio.thisMac.sessions == "7 sessions · 4 terminals kept running when you close the window")
        // Every board has the row, read or not, and This Mac says nothing until the core reported.
        let unread = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: Self.ccApp)
        #expect(screen(unread).room?.sessions == LinkRow(text: "Agent sessions", voiceOver: "Agent sessions: this Mac's sessions in pow/cc-app's checkouts", place: .sessions(Self.ccApp)))
        #expect(screen(unread).thisMac.sessions == nil)
    }

    @Test func herdrCoreStoppedIsSaidOnThePageAndOnThisMacInWords() throws {
        let page = try page(named: "sessions-herdr-stopped")
        let why = "herdr-core did not start (exit 1): the app's herdr-core folder is not writable."
        #expect(page.notice == Notice(tone: .warning, text: "herdr-core is not running, so this Mac's terminals are not counted. \(why)", button: nil))
        #expect(facts(try section(page, "this-mac"))["Terminals"] == "herdr-core is not running: \(why)")
        // The sessions are still listed: the hooks and Claude Code's list tell of them.
        #expect(rows(try section(page, "with-a-task")).count == 2)
        let studio = screen(try #require(SessionsFixtures.state(named: "sessions-herdr-stopped")))
        #expect(studio.thisMac.sessions == "7 sessions · herdr-core is not running")
        var starting = SessionsFixtures.twoBoards
        starting.herdr = SessionsView.Herdr(status: .starting)
        var state = try #require(SessionsFixtures.state(named: "sessions-two-boards"))
        state.receiveSessions(starting)
        #expect(screen(state).thisMac.sessions == "7 sessions · herdr-core is starting")
        #expect(screen(state).page?.notice == nil)
    }

    @Test func whileTheCoreReadsOrIsStoppedThePageListsNoSessionAndKeepsItsChoices() throws {
        let reading = try page(named: "sessions-reading")
        #expect(reading.loading == RoomLoading(text: "Reading this Mac's sessions…", isBusy: true))
        #expect(reading.sections.map(\.id) == ["this-mac", "machines"])
        #expect(facts(try section(reading, "this-mac")).isEmpty)

        let stopped = try page(named: "sessions-core-stopped")
        #expect(stopped.notice == Notice(tone: .warning, text: "CC's core is not running, so this Mac's sessions are not read until it runs.", button: nil))
        #expect(stopped.sections.map(\.id) == ["this-mac", "machines"])
        #expect(rows(try section(stopped, "this-mac")).map(\.title) == ["Checkout on this Mac", "claude", "codex", "cycle"])
        let studio = screen(try #require(SessionsFixtures.state(named: "sessions-core-stopped")))
        #expect(studio.thisMac.sessions == nil)
        #expect(studio.room == nil || studio.room?.sessions?.text == "Agent sessions")
    }

    // MARK: - The checkout, claude and cycle

    @Test func theCheckoutClaudeAndCycleSayWhereTheyAreEachWithChoose() throws {
        let page = try page(named: "sessions-two-boards")
        let setup = rows(try section(page, "this-mac"))
        let checkout = setup[0]
        #expect(checkout.code == ["/Users/someone/code/cc-app"] && checkout.lines.isEmpty && checkout.chip == nil)
        #expect(checkout.voiceOver == "Checkout on this Mac: /Users/someone/code/cc-app")
        #expect(
            checkout.actions
                == [ActionButton(text: "Choose…", voiceOver: "Choose the checkout of pow/cc-app on this Mac", action: .choose(.checkout(Self.ccApp)))])
        #expect(setup[1].code == ["/Users/someone/.local/bin/claude"] && setup[1].lines == ["Found in a usual install place"])
        #expect(setup[1].voiceOver == "claude: /Users/someone/.local/bin/claude. Found in a usual install place")
        #expect(setup[1].actions.map(\.action) == [.choose(.program(.claude))])
        // CC-65: codex, between them; not found, it says what is left without it.
        #expect(setup[2].title == "codex" && setup[2].code.isEmpty && setup[2].chip == Chip(text: "Not found", tone: .neutral))
        #expect(setup[2].lines.last == "Without it, CC starts no Codex session, and still lists those that run.")
        #expect(
            setup[2].actions
                == [ActionButton(text: "Choose…", voiceOver: "Choose the codex CC starts Codex sessions with", action: .choose(.program(.codex)))])
        #expect(setup[3].code == ["/Users/someone/tools/cycle"] && setup[3].lines == ["Chosen by you"])
        #expect(setup[3].actions.map(\.action) == [.choose(.program(.cycle))])

        let checking = rows(try section(try self.page(named: "sessions-checking"), "this-mac"))[0]
        #expect(checking.lines == ["Checking /Users/someone/code/cc-app-wt/cc-14…"] && checking.chip == Chip(text: "Checking", tone: .info))
        #expect(checking.code == ["/Users/someone/code/cc-app"])

        let none = rows(try section(try self.page(named: "sessions-not-found"), "this-mac"))
        #expect(none[0].lines == ["Not chosen yet: the top folder of a checkout of pow/cc-app on this Mac."] && none[0].code.isEmpty)
        #expect(none[0].voiceOver == "Checkout on this Mac: not chosen yet")
        let places = "/Users/someone/.local/bin, /Users/someone/.claude/local, /opt/homebrew/bin, /usr/local/bin or /Users/someone/.bun/bin"
        #expect(none[1].lines == ["Not in \(places)", "Without it, CC lists only the Claude Code sessions whose hooks tell it of them."])
        #expect(none[1].chip == Chip(text: "Not found", tone: .warning) && none[1].code.isEmpty)
        #expect(none[2].lines == ["Not in \(places)", "Without it, CC starts no Codex session, and still lists those that run."])
        #expect(
            none[2].voiceOver
                == "codex: Not in \(places). Without it, CC starts no Codex session, and still lists those that run.")
        #expect(
            none[3].lines == [
                "Not in \(places)",
                "Not taken: /Users/someone/Downloads/cycle-0.1.26.tar.gz is not named cycle. Choose the program named cycle.",
            ])
        #expect(none[3].chip == Chip(text: "Refused", tone: .danger))
    }

    // MARK: - Codex (CC-65)

    /// Codex's sessions beside Claude Code's: with a task, bound as Claude Code's are, and on main
    /// among the Leads; each names Codex where Claude Code's name Claude Code, as a host's row does
    /// (CC-64), in its state's words and VoiceOver; the one CC did not start says its state is not
    /// reported, and guesses none.
    @Test func codexsSessionsAreListedBesideClaudeCodesEachWithItsEngineAndState() throws {
        let page = try page(named: "sessions-codex")
        #expect(page.sections.map(\.id) == ["with-a-task", "leads", "elsewhere", "this-mac", "machines"])
        let withTask = try section(page, "with-a-task")
        #expect(withTask.count == "4")
        let workers = rows(withTask)
        #expect(workers.map(\.title) == ["cc-app-CC-66", "cc-15", "cc-14", "cc-app-CC-65"])
        #expect(workers.map { $0.lines.first } == ["CC-66 · Codex", "CC-15 · In Progress · Claude Code", "CC-14 · In Progress · Claude Code", "CC-65 · Codex"])

        // Started through CC, waiting for the person to sign in, as herdr-core's terminal reports it.
        let signingIn = workers[0]
        #expect(signingIn.lines == ["CC-66 · Codex", "Waiting 30\(Self.noBreak)s for you to sign in", "Started through CC"])
        #expect(signingIn.chip == Chip(text: "Needs you", tone: .warning))
        #expect(signingIn.place == .session(Self.ccApp, "CC-66"))
        #expect(
            signingIn.voiceOver
                == "cc-app-CC-66, Needs you. CC-66, Codex. Waiting 30\(Self.noBreak)s for you to sign in. Started through CC. In /Users/someone/code/cc-app-CC-66")
        // Its turn ended, as Codex's notify told cc-hook.
        let turnEnded = workers[3]
        #expect(turnEnded.lines == ["CC-65 · Codex", "Turn ended 3\(Self.noBreak)min ago", "Started through CC"])
        #expect(turnEnded.chip == Chip(text: "Idle", tone: .neutral))
        #expect(turnEnded.place == .session(Self.ccApp, "CC-65"))

        // On main, started by the person: among the Leads, marked No task, its state not reported.
        let leads = try section(page, "leads")
        #expect(leads.count == "3" && rows(leads).map(\.title) == ["cc-app", "Lead for P-1", "cc-app"])
        let unreported = rows(leads)[2]
        #expect(unreported.id == "codex:50877")
        #expect(unreported.lines == ["On main · Codex", "Running: its state is not reported, as CC did not start it"])
        #expect(SessionsPresenter.notReported == "Running: its state is not reported, as CC did not start it")
        #expect(unreported.chip == Chip(text: "Not reported", tone: .neutral))
        #expect(unreported.tag == Chip(text: "No task", tone: .neutral) && unreported.place == nil)
        #expect(
            unreported.voiceOver
                == "cc-app, Not reported, No task. On main, Codex. Running: its state is not reported, as CC did not start it. In /Users/someone/code/cc-app")
        // No row guesses what nothing reports: no time, no wait.
        #expect(!unreported.lines.contains { $0.contains("min") || $0.contains("Waiting") || $0.contains("Working") })

        // This Mac names how many run of each, while Codex runs; and codex where the app found it.
        let studio = screen(try #require(SessionsFixtures.state(named: "sessions-codex")))
        #expect(studio.thisMac.sessions == "10 sessions: 7 Claude Code, 3 Codex · 6 terminals kept running when you close the window")
        let mac = rows(try section(page, "this-mac"))
        #expect(mac.map(\.title) == ["Checkout on this Mac", "claude", "codex", "cycle"])
        #expect(mac[2].code == ["/opt/homebrew/bin/codex"] && mac[2].lines == ["Found in a usual install place"] && mac[2].chip == nil)
        #expect(mac[2].voiceOver == "codex: /opt/homebrew/bin/codex. Found in a usual install place")
    }

    @Test func theEngineAndTheStatesAreWordedOnceForThisMacAndForAHost() throws {
        // One vocabulary (CC-64, CC-65): a host's rows and this Mac's name the engine alike.
        #expect(SessionsView.Engine.allCases.map(SessionsPresenter.engineName) == ["Claude Code", "Codex"])
        #expect(HostsView.Engine.codex == SessionsView.Engine.codex)
        #expect(SessionsView.Engine.allCases.map(SessionsPresenter.programName) == ["claude", "codex"])
        // Every state in words and on its chip; a wait for a sign-in in Codex's.
        #expect(
            SessionsView.State.allCases.map { SessionsPresenter.stateChip($0).text } == [
                "Started", "Working", "Needs you", "Idle", "Ended", "Not reported",
            ])
        #expect(SessionsPresenter.waitWords(.auth) == "for you to sign in")
        // Only Codex's: This Mac's line names the engines.
        var view = SessionsFixtures.none
        view.sessions = SessionsView.Sessions(rows: [SessionsFixtures.codexNotReported])
        var state = try #require(SessionsFixtures.state(named: "sessions-none"))
        state.receiveSessions(view)
        #expect(screen(state).thisMac.sessions == "1 Codex session · no terminals kept running")
        view.sessions = SessionsView.Sessions(rows: [SessionsFixtures.codexNotReported, SessionsFixtures.codexTurnEnded])
        state.receiveSessions(view)
        #expect(screen(state).thisMac.sessions == "2 Codex sessions · no terminals kept running")
        // Claude Code's alone: as CC-57 said it.
        #expect(screen(try #require(SessionsFixtures.state(named: "sessions-room"))).thisMac.sessions == "7 sessions · 4 terminals kept running when you close the window")
        // The open panel asks for codex by its name.
        let panel = SessionsPresenter.panel(.program(.codex), mac: SessionsFixtures.macWithCodex)
        #expect(panel.title == "codex" && panel.message == "Choose Codex's codex, the program named codex. CC looks at the file, and does not run it.")
        #expect(panel.opensIn == "/opt/homebrew/bin" && !panel.choosesFolder)
    }

    @Test func theCheckoutRefusesInWordsAFolderThatIsNotItsTopAndACheckoutOfAnotherBoard() throws {
        let inside = rows(try section(try page(named: "sessions-refused-inside"), "this-mac"))[0]
        #expect(
            inside.lines == [
                "Not taken: /Users/someone/code/cc-app/app is inside the checkout /Users/someone/code/cc-app, not its top folder. Choose /Users/someone/code/cc-app."
            ])
        #expect(inside.chip == Chip(text: "Refused", tone: .danger))
        // The checkout kept before stays.
        #expect(inside.code == ["/Users/someone/code/cc-app"])
        #expect(inside.voiceOver.hasPrefix("Checkout on this Mac: /Users/someone/code/cc-app. Not taken: /Users/someone/code/cc-app/app is inside"))

        let other = rows(try section(try page(named: "sessions-refused-other-board"), "this-mac"))[0]
        #expect(
            other.lines == [
                "Not taken: /Users/someone/code/commitcycle is a checkout of pow/commitcycle, not of pow/cc-app: its .zones/board.json names pow/commitcycle."
            ])

        // Every other refusal, and a check that could not be made, in words.
        func said(_ reason: CheckoutCheck.Refusal, path: String) -> String {
            SessionsPresenter.refusalWords(.checkout(CheckoutCheck.Result(board: "pow/cc-app", path: path, status: .refused, reason: reason)))
        }
        #expect(said(.notACheckout, path: "/Users/someone/Downloads") == "/Users/someone/Downloads is not a git checkout. Choose the top folder of a checkout of pow/cc-app.")
        #expect(said(.notAFolder, path: "/Users/someone/notes.txt") == "/Users/someone/notes.txt is not a folder. Choose the top folder of a checkout of pow/cc-app.")
        #expect(said(.noBoard, path: "/Users/someone/code/dotfiles") == "/Users/someone/code/dotfiles names no board: it has no .zones/board.json CC can read.")
        let failed = CheckoutCheck.Result(board: "pow/cc-app", path: "/Users/someone/code/cc-app", status: .failed, message: "git did not say where the checkout is within 5 s.")
        #expect(SessionsPresenter.refusalWords(.checkout(failed)) == "CC could not check /Users/someone/code/cc-app: git did not say where the checkout is within 5 s.")
        #expect(
            SessionsPresenter.refusalWords(.unchecked(path: "/Users/someone/code/cc-app", trouble: "CC's core has not started."))
                == "CC could not check /Users/someone/code/cc-app: CC's core has not started.")
        #expect(SessionsPresenter.refusalWords(.program(.claude, path: "/Applications", .notAFile)) == "/Applications is not a file. Choose the claude program itself.")
        #expect(SessionsPresenter.refusalWords(.program(.claude, path: "/tmp/claude", .notRunnable)) == "/tmp/claude is not a program this Mac user can run.")
        #expect(SessionsPresenter.refusalWords(.program(.claude, path: "/tmp/claude", .notThere)) == "Nothing is at /tmp/claude.")
    }

    @Test func theOpenPanelAsksForAFolderForACheckoutAndAFileForAProgramWhereTheLastOneWas() {
        let mac = SessionsFixtures.mac
        #expect(
            SessionsPresenter.panel(.checkout(Self.ccApp), mac: mac)
                == SessionsPresenter.Panel(
                    title: "Checkout on this Mac",
                    message: "Choose the top folder of a checkout of pow/cc-app on this Mac: the folder whose .zones/board.json names pow/cc-app.",
                    prompt: "Choose", choosesFolder: true, showsHidden: false, opensIn: "/Users/someone/code"))
        #expect(SessionsPresenter.panel(.checkout(Self.commitcycle), mac: mac).opensIn == nil)
        #expect(
            SessionsPresenter.panel(.program(.claude), mac: mac)
                == SessionsPresenter.Panel(
                    title: "claude", message: "Choose Claude Code's claude, the program named claude. CC looks at the file, and does not run it.",
                    prompt: "Choose", choosesFolder: false, showsHidden: true, opensIn: "/Users/someone/.local/bin"))
        let cycle = SessionsPresenter.panel(.program(.cycle), mac: SessionsFixtures.notFound)
        #expect(cycle.message == "Choose CC's cycle, the program named cycle. CC looks at the file, and does not run it.")
        #expect(cycle.opensIn == nil && !cycle.choosesFolder)
    }

    // MARK: - Places

    /// Every row of every state leads to a page in the app, a task's, a session's started through
    /// CC (CC-60) or another board's sessions, or nowhere; none to the console, and no web address.
    @Test func everyPlaceIsAPageInTheAppAndNoneIsTheConsoles() throws {
        for (name, state) in SessionsFixtures.named {
            let studio = screen(state)
            for place in (studio.page.map(places) ?? []) + [studio.room?.sessions?.place].compactMap({ $0 }) {
                #expect(place.isInApp && place.githubLink == nil, "\(name): \(place)")
                switch place {
                case .task, .sessions, .session: break
                default: Issue.record("\(name): \(place)")
                }
            }
            for block in studio.page?.sections.flatMap(\.blocks) ?? [] {
                guard case .rows(let rows) = block else { continue }
                for row in rows {
                    #expect(!row.voiceOver.isEmpty && row.voiceOver.contains(row.title), "\(name): \(row.id)")
                    // Nothing on the page starts, stops or types into a session: its buttons
                    // choose, or remove a host from Machines (CC-64).
                    for button in row.actions {
                        switch button.action {
                        case .choose, .hosts(.remove): break
                        default: Issue.record("\(name): \(row.id) has \(button.text)")
                        }
                    }
                    let words = ([row.title, row.voiceOver] + row.lines).joined(separator: " ")
                    for console in LinkTests.consoleWords { #expect(!words.contains(console), "\(name): \(words)") }
                    #expect(!words.contains("http"), "\(name): \(words)")
                }
            }
        }
    }
}
