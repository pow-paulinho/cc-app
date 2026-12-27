import CCBoardView
import CCFixtures
import CCSessions
import Foundation
import Testing

@testable import CCStudioModel

/// A session's start through the gate (CC-60), in words: the offer on a task's page and in ⌘K,
/// with what a start needs and without it; the confirmation sheet, waiting, started, refused in
/// cycle's words with the worktree kept, refused before anything ran, its fetch failed with the
/// origin/main held offered, and Start again; and the session's place with its terminal's slot.
/// Every place each leads to is a page in the app: a task's, the sessions page or the session's.
@Suite @MainActor struct SessionStartPresenterTests {
    static let context = StudioFixtures.model(StudioState()).context
    static let ccApp = SessionStartFixtures.ccApp
    static let task = SessionStartFixtures.task
    static let worktree = SessionStartFixtures.worktree

    func screen(_ state: StudioState) -> StudioScreen {
        StudioPresenter.screen(state, appearance: .system, context: Self.context)
    }

    func page(_ state: StudioState) throws -> PageScreen {
        try #require(screen(state).page)
    }

    func page(named name: String) throws -> PageScreen {
        try page(try #require(SessionStartFixtures.state(named: name), "no state \(name)"))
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

    func buttons(_ section: PageSection) -> [DecisionButton] {
        section.blocks.flatMap { block -> [DecisionButton] in
            if case .writes(let buttons) = block { return buttons }
            return []
        }
    }

    func facts(_ section: PageSection) -> [PageFact] {
        section.blocks.flatMap { block -> [PageFact] in
            if case .facts(let facts) = block { return facts }
            return []
        }
    }

    func value(_ label: String, in facts: [PageFact]) -> String? {
        facts.first { $0.label == label }?.value
    }

    func texts(_ section: PageSection) -> [String] {
        section.blocks.compactMap { block in
            if case .text(let text) = block { return text }
            return nil
        }
    }

    /// Every place a page leads to, from its rows, facts and buttons.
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

    /// The start a page's button proposes.
    func start(_ button: DecisionButton) throws -> SessionStartWrite {
        guard case .session(let session) = button.write.kind else {
            Issue.record("\(button.text) proposes \(button.write.kind)")
            throw CancellationError()
        }
        return session
    }

    // MARK: - The offer on a task's page

    @Test func aTaskInTodoOffersAStartThatOpensTheSheetWithWhatItRuns() throws {
        let page = try page(named: "session-offer-start")
        #expect(page.place == .task(Self.ccApp, Self.task))
        // After the task's facts, and the moves before it; the history stays last.
        let ids = page.sections.map(\.id)
        let at = try #require(ids.firstIndex(of: "session"))
        #expect(at == (ids.firstIndex(of: "moves") ?? 0) + 1, "\(ids)")
        #expect(ids.suffix(2) == ["audits", "history"] || ids.last == "history", "\(ids)")
        let part = try section(page, "session")
        #expect(part.title == "Session")
        #expect(
            texts(part) == [
                "Start claude for CC-60 in a worktree of its own, cut from origin/main beside the board's checkout. cycle start runs there first, and the gate decides."
            ])
        #expect(value("Worktree", in: facts(part)) == Self.worktree)
        let button = try #require(buttons(part).first)
        #expect(buttons(part).count == 1)
        #expect(button.text == "Start a session…" && button.emphasis == .primary)
        #expect(
            button.voiceOver
                == "Start a session for CC-60 in a worktree of its own. The sheet shows what runs, after Touch ID or your Mac's password")
        // The button proposes; the sheet sends, after Touch ID.
        let start = try start(button)
        #expect(button.write.board == Self.ccApp)
        #expect(start.params == SessionStartFixtures.params)
        #expect(start.title == SessionStartFixtures.title)
        #expect(button.write.authenticationReason == "start a session for CC-60 on pow/cc-app")
        // Still no header action: the page's own moves are as CC-38 and CC-40 left them.
        #expect(page.actions.map(\.text) == ["Edit the spec…", "Ask for access…"])
        #expect(places(page).allSatisfy { $0.isInApp })
    }

    @Test func withNoCheckoutClaudeOrCycleTheOfferSaysWhichAndOpensTheSessionsPage() throws {
        let page = try page(named: "session-offer-needs")
        let part = try section(page, "session")
        #expect(buttons(part).isEmpty)
        let row = try #require(rows(part).first { $0.id == "start-needs" })
        #expect(row.title == "Start a session…")
        // CC-65: claude or codex, either, between commas.
        #expect(row.lines == ["First choose the checkout of pow/cc-app, claude or codex, and cycle on this Mac, on Agent sessions."])
        #expect(row.place == .sessions(Self.ccApp))
        #expect(
            row.voiceOver
                == "Start a session for CC-60. First choose the checkout of pow/cc-app, claude or codex, and cycle on this Mac, on Agent sessions. Opens Agent sessions")
        // No worktree is named while there is no checkout to cut it beside.
        #expect(value("Worktree", in: facts(part)) == nil)

        // Each missing alone is named alone: claude, while codex is not found either (CC-65).
        var claudeOnly = SessionStartFixtures.mac
        claudeOnly.programs[.claude] = .notFound(searched: [])
        var line = try #require(rows(try section(try self.page(SessionStartFixtures.taskPage(state: "Todo", mac: claudeOnly)), "session")).first)
        #expect(line.lines == ["First choose claude or codex on this Mac, on Agent sessions."])
        // With codex found, a start lacks nothing: it runs codex.
        var codexOnly = claudeOnly
        codexOnly.programs[.codex] = .found("/opt/homebrew/bin/codex")
        #expect(codexOnly.startNeeds(Self.ccApp).isEmpty)
        #expect(codexOnly.startParams(Self.ccApp, task: Self.task, kind: .start)?.engine == .codex)
        var both = claudeOnly
        both.programs[.cycle] = .notFound(searched: [])
        both.checkouts = [:]
        #expect(SessionOfferPresenter.needsWords(both.startNeeds(Self.ccApp), board: Self.ccApp) == "the checkout of pow/cc-app, claude or codex, and cycle")
        both.checkouts = SessionStartFixtures.mac.checkouts
        #expect(SessionOfferPresenter.needsWords(both.startNeeds(Self.ccApp), board: Self.ccApp) == "claude or codex, and cycle")
        var noCycle = SessionStartFixtures.mac
        noCycle.programs[.cycle] = .notFound(searched: [])
        line = try #require(rows(try section(try self.page(SessionStartFixtures.taskPage(state: "Todo", mac: noCycle)), "session")).first)
        #expect(line.lines == ["First choose cycle on this Mac, on Agent sessions."])
        var noCheckout = SessionStartFixtures.mac
        noCheckout.checkouts = [:]
        line = try #require(rows(try section(try self.page(SessionStartFixtures.taskPage(state: "Todo", mac: noCheckout)), "session")).first)
        #expect(line.lines == ["First choose the checkout of pow/cc-app on this Mac, on Agent sessions."])
    }

    @Test func aTaskInProgressWithNoSessionInItsWorktreeOffersStartAgain() throws {
        let page = try page(named: "session-offer-again")
        let part = try section(page, "session")
        #expect(
            texts(part) == [
                "No session works in CC-60's worktree now. Start again runs claude alone there: nothing is fetched, cut or asked of the gate again."
            ])
        let button = try #require(buttons(part).first)
        #expect(button.text == "Start again…")
        #expect(button.voiceOver == "Start CC-60's session again: claude alone, in its worktree, after Touch ID or your Mac's password")
        let start = try start(button)
        #expect(start.params.kind == .again)
        #expect(button.write.authenticationReason == "start CC-60's session again on pow/cc-app")
    }

    @Test func aSessionWorkingInTheWorktreeIsShownAndOpensItsPlaceInsteadOfAnOffer() throws {
        let page = try page(SessionStartFixtures.taskPage(state: "In Progress", sessions: SessionStartFixtures.working))
        let part = try section(page, "session")
        #expect(buttons(part).isEmpty)
        let row = try #require(rows(part).first)
        #expect(row.title == "cc-app-CC-60")
        #expect(row.lines == ["Working · 4 min"] || row.lines.first?.hasPrefix("Working") == true, "\(row.lines)")
        #expect(row.code == [Self.worktree])
        #expect(row.place == .session(Self.ccApp, Self.task))
        #expect(row.voiceOver.hasSuffix("Opens CC-60's session"))
    }

    @Test func noOfferInTriageOrInReviewOrWhileTheCoreIsStopped() throws {
        for state in ["Triage", "In Review", "Done"] {
            let page = try page(SessionStartFixtures.taskPage(state: state))
            #expect(!page.sections.contains { $0.id == "session" }, "\(state)")
        }
        // In Progress with no checkout chosen, no worktree of CC's is known: nothing to start again.
        var noCheckout = SessionStartFixtures.mac
        noCheckout.checkouts = [:]
        let inProgress = try page(SessionStartFixtures.taskPage(state: "In Progress", mac: noCheckout))
        #expect(!inProgress.sections.contains { $0.id == "session" })
        var stopped = SessionStartFixtures.taskPage(state: "Todo")
        stopped.coreChanged(.stopped)
        if let page = screen(stopped).page {
            #expect(!page.sections.contains { $0.id == "session" })
        }
    }

    @Test func aRefusedStartIsSaidOnTheTaskPageInCyclesWordsAndTheOfferStays() throws {
        let page = try page(SessionStartFixtures.taskPage(state: "Todo", ending: .answered(SessionStartFixtures.refusedGate)))
        let part = try section(page, "session")
        let row = try #require(rows(part).first { $0.id == "last-start" })
        #expect(row.eyebrow == "Last start")
        #expect(row.title == "The gate did not start CC-60. The worktree is kept at \(Self.worktree). In cycle's words:")
        #expect(row.code.first == "CC-60 was not started:")
        #expect(row.code.contains("  acceptance_criteria — the task names no acceptance criterion the gate can check"))
        #expect(row.chip == Chip(text: "Refused", tone: .danger))
        #expect(row.place == nil)
        // The start stays offered: the core refuses it again, in words, while the worktree is there.
        #expect(buttons(part).first?.text == "Start a session…")
    }

    // MARK: - ⌘K

    @Test func findOffersAStartUnderATaskInTodo() throws {
        let todo = Find.Match(board: Self.ccApp.description, kind: .task, id: Self.task, title: SessionStartFixtures.title, state: "Todo")
        let review = Find.Match(board: Self.ccApp.description, kind: .task, id: "CC-5", title: "Review", state: "In Review")
        let answer = Find.Answer(matches: [todo, review], paired: [Self.ccApp.description])
        let rows = FindPresenter.rows(answer, mac: SessionStartFixtures.mac)
        #expect(rows.map(\.title) == [SessionStartFixtures.title, "Start a session…", "Review"])
        let offer = rows[1]
        #expect(offer.key == FindRow.Key(board: Self.ccApp.description, kind: .task, id: Self.task, isOffer: true))
        #expect(offer.key != rows[0].key)
        #expect(offer.detail == "In a worktree of its own")
        #expect(
            offer.voiceOver
                == "Start a session for CC-60, \(SessionStartFixtures.title). In a worktree of its own, after Touch ID or your Mac's password")
        guard case .decide(let write) = offer.offer, case .session(let session) = write.kind else {
            Issue.record("the offer proposes nothing")
            return
        }
        #expect(session.params == SessionStartFixtures.params)
        #expect(offer.place.isInApp)

        // Missing what a start needs: it opens the sessions page, saying which.
        let lacking = FindPresenter.rows(answer, mac: SessionsFixtures.notFound)[1]
        #expect(lacking.offer == nil)
        #expect(lacking.place == .sessions(Self.ccApp))
        #expect(lacking.detail == "First choose the checkout of pow/cc-app, claude or codex, and cycle")
        // Without the Mac's setup, as while the core is stopped, no offer.
        #expect(FindPresenter.rows(answer).count == 2)
    }

    @Test func choosingTheOfferInFindProposesTheStartAndOpensNothing() async throws {
        let todo = Find.Match(board: Self.ccApp.description, kind: .task, id: Self.task, title: SessionStartFixtures.title, state: "Todo")
        let found = Find.Answer(matches: [todo], paired: [Self.ccApp.description])
        final class Did: @unchecked Sendable {
            var things: [String] = []
            var proposed: [ProposedWrite] = []
        }
        let did = Did()
        let actions = StudioActions(
            open: { place in did.things.append("open \(place)") }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in },
            decide: { write in
                did.things.append("decide")
                did.proposed.append(write)
            })
        let model = FindModel(
            ask: { _, _ in found }, core: { .running(version: "1") }, context: { Self.context }, actions: actions,
            close: { did.things.append("close") }, mac: { SessionStartFixtures.mac })
        model.opened()
        try await until { model.screen.rows.count >= 2 }
        let offer = try #require(model.screen.rows.first { $0.key.isOffer })
        model.open(offer.key)
        #expect(did.things == ["close", "decide"])
        #expect(did.proposed == [SessionStartFixtures.start])
    }

    // MARK: - The sheet

    func sheet(_ name: String) throws -> WriteSheet {
        try #require(SessionStartFixtures.sheet(named: name), "no sheet \(name)").screen
    }

    @Test func theSheetNamesTheBoardTheTaskTheWorktreeAndTheProgramsBeforeTouchID() throws {
        let sheet = try sheet("session-start")
        #expect(sheet.title == "Start a session for CC-60?")
        #expect(
            sheet.lede
                == "CC runs this on this Mac once, after Touch ID or your Mac's password. Nothing runs before, and nothing is typed into the session: you type in its terminal.")
        #expect(sheet.facts.map(\.label) == ["Board", "Task", "Worktree", "Checkout", "Runs", "claude", "cycle", "Prompt", "The worktree"])
        #expect(value("Board", in: sheet.facts) == "pow/cc-app")
        #expect(value("Task", in: sheet.facts) == "CC-60 · \(SessionStartFixtures.title)")
        #expect(value("Worktree", in: sheet.facts) == "\(Self.worktree), cut from origin/main once git fetches it")
        #expect(value("Checkout", in: sheet.facts) == SessionStartFixtures.checkout)
        #expect(value("claude", in: sheet.facts) == "/Users/someone/.local/bin/claude")
        #expect(value("cycle", in: sheet.facts) == "/Users/someone/tools/cycle")
        #expect(value("Prompt", in: sheet.facts) == "None: claude starts waiting for you, and CC never types into it")
        #expect(value("The worktree", in: sheet.facts) == "Kept whatever happens: CC never removes a worktree")
        #expect(
            value("Runs", in: sheet.facts)
                == "git fetch origin main and git worktree add in the checkout; cycle start CC-60 in the worktree, where the gate decides; then claude there, in a terminal of CC's herdr-core")
        #expect(sheet.confirm == "Start" && sheet.cancel == "Cancel" && sheet.canConfirm && !sheet.isBusy && sheet.canCancel)
        #expect(sheet.status == nil && sheet.opens == nil && sheet.voiceOver.isEmpty)
        #expect(sheet.facts.allSatisfy { $0.place == nil })
    }

    @Test func theSheetSaysWhereTheStartIs() throws {
        let waiting = try sheet("session-start-authenticating")
        #expect(waiting.status == WriteSheetStatus(tone: .busy, text: "Waiting for Touch ID or your Mac's password…", detail: nil))
        #expect(waiting.isBusy && waiting.canCancel)
        let sending = try sheet("session-start-sending")
        #expect(sending.status?.text == "Starting CC-60's session on this Mac: git, then the gate, then claude…")
        #expect(sending.isBusy && !sending.canCancel)
    }

    @Test func aStartedSessionSaysWhereClaudeRunsAndOpensItsPlace() throws {
        let sheet = try sheet("session-start-started")
        #expect(sheet.status?.tone == .success)
        #expect(sheet.status?.text == "CC-60's session started.")
        #expect(
            sheet.status?.detail
                == "claude runs in herdr-core's terminal t3, on \(SessionStartFixtures.branch). You can type here; CC for Mac never does.")
        #expect(sheet.confirm == nil && sheet.cancel == "Close")
        #expect(sheet.opens == WriteSheetOpen(text: "Open the session", voiceOver: "Open CC-60's session", place: .session(Self.ccApp, Self.task)))
        #expect(sheet.voiceOver.hasPrefix("CC-60's session started."))
    }

    @Test func aGateRefusalIsShownInCyclesWordsAsPrintedAndNamesTheWorktreeKept() throws {
        let sheet = try sheet("session-start-refused-gate")
        #expect(sheet.status?.tone == .danger)
        #expect(sheet.status?.text == "The gate did not start CC-60. The worktree is kept at \(Self.worktree). In cycle's words:")
        // As cycle printed them: only the blank lines around them go.
        #expect(sheet.status?.detail == SessionStartSheetPresenter.printed(SessionStartFixtures.gateWords))
        #expect(sheet.status?.detail?.hasPrefix("CC-60 was not started:\n\n  acceptance_criteria — ") == true)
        #expect(sheet.status?.detail?.hasSuffix("re-run it: `cycle start CC-60`.") == true)
        #expect(sheet.opens == nil && sheet.confirm == nil)
    }

    @Test func aRefusalBeforeAnythingRanSaysSoInTheCoresWords() throws {
        let sheet = try sheet("session-start-worktree-exists")
        #expect(sheet.status?.text == "CC started nothing.")
        #expect(
            sheet.status?.detail
                == "Something is already at CC-60's worktree. CC cuts a session's worktree only where nothing is, and never removes one.")
        #expect(sheet.opens == nil)
        let claude = try self.sheet("session-start-claude-failed")
        #expect(
            claude.status?.text
                == "The gate started CC-60, but herdr-core did not run claude. The worktree is kept at \(Self.worktree). Start again runs claude there.")
        #expect(claude.status?.detail == "herdr-core refused: spawn_failed")
        let unanswered = try self.sheet("session-start-no-answer")
        #expect(unanswered.status?.text == "No answer came back from CC's core: the session may have started. Agent sessions shows it if it did.")
    }

    @Test func aFailedFetchOffersTheOriginMainHeldInGitsWords() throws {
        let sheet = try sheet("session-start-fetch-failed")
        #expect(sheet.title == "Start CC-60 from the origin/main this checkout already has?")
        #expect(sheet.confirm == "Start from the origin/main this checkout already has")
        #expect(sheet.status?.tone == .warning)
        #expect(sheet.status?.text == "git could not fetch origin's main, so nothing was made. In git's words:")
        #expect(
            sheet.status?.detail
                == "git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.")
        #expect(
            value("Worktree", in: sheet.facts)
                == "\(Self.worktree), cut from the origin/main this checkout already has (6d5df08): git fetches nothing")
        #expect(SessionStartFixtures.fromHeldMain.authenticationReason.hasSuffix("from the origin/main this checkout already has"))
        // Touch ID cancelled on it: git's words stay.
        let cancelled = SessionStartSheetPresenter.sheet(
            SessionStartFixtures.fromHeldMain, state: .ready(note: "Touch ID was cancelled, so nothing was sent."))
        #expect(
            cancelled.status?.text
                == "Touch ID was cancelled, so nothing was sent. git could not fetch origin's main, so nothing was made. In git's words:")
        #expect(cancelled.status?.detail?.hasPrefix("git@github.com") == true)
    }

    @Test func startAgainRunsClaudeAloneAndSaysSo() throws {
        let sheet = try sheet("session-again")
        #expect(sheet.title == "Start CC-60's session again?")
        #expect(sheet.confirm == "Start again")
        #expect(sheet.facts.map(\.label) == ["Board", "Task", "Worktree", "Runs", "claude", "Prompt", "The worktree"])
        #expect(value("Runs", in: sheet.facts) == "claude in the worktree, in a terminal of CC's herdr-core")
        #expect(
            value("Worktree", in: sheet.facts) == "\(Self.worktree), which CC cut for CC-60: nothing is fetched, cut or asked of the gate")
        let sending = SessionStartSheetPresenter.sheet(SessionStartFixtures.again, state: .sending)
        #expect(sending.status?.text == "Starting claude in CC-60's worktree…")
    }

    // MARK: - The session's place

    @Test func theSessionsPlaceNamesTheBoardTheTaskItsStateGrantSessionBranchWorktreeAndTerminal() throws {
        let page = try page(named: "session-place-started")
        #expect(page.place == .session(Self.ccApp, Self.task))
        #expect(page.eyebrow == "CC-60 · Session" && page.title == SessionStartFixtures.title)
        #expect(page.voiceOver == "CC-60 · Session. \(SessionStartFixtures.title)")
        #expect(page.back == BackButton(text: "Back", voiceOver: "Back to CC-60"))
        #expect(page.notice == nil && page.loading == nil)
        #expect(page.chips.map(\.text) == ["In Progress", "Working"])
        let part = try section(page, "session")
        let facts = facts(part)
        // CC-65: and the session's engine.
        #expect(facts.map(\.label) == ["Board", "Task", "Task state", "Grant", "Session", "Engine", "Branch", "Worktree", "Terminal"])
        #expect(value("Engine", in: facts) == "Claude Code")
        #expect(value("Board", in: facts) == "pow/cc-app")
        #expect(value("Task", in: facts) == "CC-60 · \(SessionStartFixtures.title)")
        #expect(facts.first { $0.label == "Task" }?.place == .task(Self.ccApp, Self.task))
        #expect(value("Task state", in: facts) == "In Progress")
        #expect(value("Grant", in: facts) == "3h 12m left")
        #expect(value("Session", in: facts)?.hasPrefix("Working") == true)
        #expect(value("Branch", in: facts) == SessionStartFixtures.branch)
        #expect(value("Worktree", in: facts) == Self.worktree)
        #expect(value("Terminal", in: facts) == "t3, in CC's herdr-core")
        // A session works there: nothing to start.
        #expect(buttons(part).isEmpty)
        #expect(!page.sections.contains { $0.id == "last-start" })
        // The terminal's slot, which CC-61 fills with the terminal itself.
        let slot = try #require(page.terminal)
        #expect(slot.terminal == "t3" && slot.live == "t3")
        #expect(slot.typing == "You can type here; CC for Mac never does.")
        #expect(
            slot.text
                == "claude runs in herdr-core's terminal t3, which CC started for it. The session runs on in herdr-core when you leave this page or quit CC for Mac.")
        #expect(slot.voiceOver == "Terminal. \(slot.text) You can type here; CC for Mac never does.")
        #expect(places(page).allSatisfy { $0.isInApp })
    }

    @Test func justStartedAndNotHeardOfYetThePagesSaySoAndOfferNoSecondStart() throws {
        // The sheet's Open the session, before the board is read again or claude is heard of.
        let place = try page(named: "session-place-just-started")
        let part = try section(place, "session")
        #expect(value("Session", in: facts(part)) == "Started: Agent sessions lists it once claude tells CC of it")
        #expect(value("Terminal", in: facts(part)) == "t3, in CC's herdr-core")
        #expect(value("Branch", in: facts(part)) == SessionStartFixtures.branch)
        #expect(buttons(part).isEmpty && rows(part).isEmpty)
        #expect(!place.sections.contains { $0.id == "last-start" })
        #expect(place.terminal?.terminal == "t3")
        // CC-61: the core attaches no terminal it lists no session in: claude is not heard of yet.
        #expect(place.terminal?.live == nil)
        #expect(
            place.terminal?.text
                == "claude runs in herdr-core's terminal t3, which CC started for it. Its terminal shows here once Agent sessions lists it.")
        // Its task's page: the session's place, and no second start.
        let task = try page(SessionStartFixtures.taskPage(state: "Todo", ending: .answered(SessionStartFixtures.started)))
        let session = try section(task, "session")
        #expect(buttons(session).isEmpty)
        let row = try #require(rows(session).first)
        #expect(row.title == "Started through CC")
        #expect(row.lines == ["claude runs in herdr-core's terminal t3. Agent sessions lists it once claude tells CC of it."])
        #expect(row.code == [Self.worktree])
        #expect(row.place == .session(Self.ccApp, Self.task))
        #expect(row.voiceOver.hasSuffix("Opens CC-60's session"))
        // Once the core reports it working, the row is the session's own.
        let heard = try page(
            SessionStartFixtures.taskPage(state: "Todo", sessions: SessionStartFixtures.working, ending: .answered(SessionStartFixtures.started)))
        #expect(rows(try section(heard, "session")).first?.title == "cc-app-CC-60")
    }

    @Test func theSessionsPlaceAfterARefusalShowsCyclesWordsAndOffersTheStartAgain() throws {
        let page = try page(named: "session-place-refused")
        #expect(page.chips.map(\.text) == ["Todo"])
        let part = try section(page, "session")
        #expect(value("Session", in: facts(part)) == "None works in the worktree now")
        #expect(value("Terminal", in: facts(part)) == "None yet")
        #expect(value("Grant", in: facts(part)) == "None: CC-60 is not In Progress")
        #expect(buttons(part).first?.text == "Start a session…")
        let last = try section(page, "last-start")
        let row = try #require(rows(last).first)
        #expect(row.title.hasPrefix("The gate did not start CC-60. The worktree is kept at"))
        #expect(row.code.first == "CC-60 was not started:")
        #expect(page.terminal?.terminal == nil && page.terminal?.live == nil)
        #expect(page.terminal?.text == "The session's terminal will be here once a session runs in the worktree.")
    }

    @Test func theSessionsPlaceOnceItEndedOffersStartAgain() throws {
        let page = try page(named: "session-place-ended")
        let part = try section(page, "session")
        #expect(value("Session", in: facts(part))?.hasPrefix("Ended") == true, "\(facts(part))")
        #expect(buttons(part).first?.text == "Start again…")
        #expect(page.chips.map(\.text) == ["In Progress", "Ended"])
        // CC-61: an ended session's terminal is not attached.
        #expect(page.terminal?.terminal == "t3" && page.terminal?.live == nil)
        #expect(page.terminal?.text == "The session has ended. A session's terminal shows here while it runs in the worktree.")
    }

    @Test func withTheCoreStoppedThePlaceSaysSoAndOffersNothing() throws {
        let page = try page(named: "session-place-core-stopped")
        #expect(page.notice?.text == "CC's core is not running, so this Mac's sessions are not read until it runs.")
        let part = try section(page, "session")
        #expect(value("Session", in: facts(part)) == "Not read while CC's core is stopped")
        #expect(buttons(part).isEmpty && rows(part).isEmpty)
        #expect(page.chips.map(\.text) == ["In Progress"])
        // CC-61: no terminal is attached while the core lists no session.
        #expect(page.terminal?.live == nil)
    }

    @Test func theSessionsPlaceWithNoCheckoutSaysToChooseIt() throws {
        var mac = SessionStartFixtures.mac
        mac.checkouts = [:]
        let page = try page(SessionStartFixtures.place(state: "Todo", sessions: SessionsFixtures.none, mac: mac))
        let part = try section(page, "session")
        let worktree = try #require(facts(part).first { $0.label == "Worktree" })
        #expect(worktree.value == "None yet: choose the checkout of pow/cc-app on this Mac")
        #expect(worktree.place == .sessions(Self.ccApp))
        #expect(rows(part).first?.place == .sessions(Self.ccApp))
    }

    @Test func theHeaderBeforeTheTaskIsReadNamesTheTask() {
        let header = SessionPlacePresenter.header("CC-60", title: nil)
        #expect(header.eyebrow == "Session" && header.title == "CC-60" && header.what == "CC-60's session")
    }

    // MARK: - Codex (CC-65)

    @Test func theSheetOffersTheEngineOnlyWhileTheAppNamesBothClaudeAndCodex() throws {
        // claude alone named: no choice, as CC-60's sheet was.
        #expect(SessionStartSheetPresenter.sheet(SessionStartFixtures.start, state: .ready(note: nil)).engines.isEmpty)
        #expect(SessionStartSheetPresenter.sheet(SessionStartFixtures.again, state: .ready(note: nil)).engines.isEmpty)
        // Both named: Claude Code, then Codex, the one the start runs chosen.
        let sheet = SessionStartSheetPresenter.sheet(SessionStartFixtures.startEngines, state: .ready(note: nil))
        #expect(SessionStartSheetPresenter.engineLabel == "Engine")
        #expect(sheet.engines.map(\.engine) == [.claude, .codex] && sheet.engines.map(\.text) == ["Claude Code", "Codex"])
        #expect(sheet.engines.map(\.isSelected) == [true, false] && sheet.engines.allSatisfy { $0.isEnabled })
        #expect(
            sheet.engines.map(\.voiceOver) == [
                "Run Claude Code, with \(SessionStartFixtures.claude), chosen", "Run Codex, with \(SessionStartFixtures.codex)",
            ])
        let codex = SessionStartSheetPresenter.sheet(SessionStartFixtures.startCodex, state: .ready(note: nil))
        #expect(codex.engines.map(\.isSelected) == [false, true])
        // Not while Touch ID is asked or the start is on its way.
        for state in [WriteConfirmationState.authenticating, .sending] {
            #expect(SessionStartSheetPresenter.sheet(SessionStartFixtures.startEngines, state: state).engines.allSatisfy { !$0.isEnabled })
        }
        // Start again offers the same choice.
        let again = SessionStartSheetPresenter.sheet(SessionStartFixtures.againCodex, state: .ready(note: nil))
        #expect(again.engines.map(\.text) == ["Claude Code", "Codex"] && again.engines.map(\.isSelected) == [false, true])

        // codex alone named: the start runs it, and offers no choice.
        var codexOnly = SessionStartFixtures.mac
        codexOnly.programs[.claude] = .notFound(searched: [])
        codexOnly.programs[.codex] = .found(SessionStartFixtures.codex)
        let write = try #require(SessionOfferPresenter.write(.start, board: Self.ccApp, task: Self.task, title: nil, mac: codexOnly))
        guard case .session(let session) = write.kind else {
            Issue.record("the offer proposes no start")
            return
        }
        #expect(session.params.engine == .codex && session.params.program == SessionStartFixtures.codex && !session.choosesEngine)
        #expect(SessionStartSheetPresenter.sheet(write, state: .ready(note: nil)).engines.isEmpty)
        // The write offers no program but the two the app named.
        #expect(session.running(.claude) == nil)
        guard case .session(let both) = SessionStartFixtures.startEngines.kind else {
            Issue.record("the fixture proposes no start")
            return
        }
        #expect(both.running(.codex)?.params.program == SessionStartFixtures.codex)
    }

    @Test func aCodexStartsSheetNamesCodexWhatItsCommandLineSetsAndNoPrompt() throws {
        let sheet = SessionStartSheetPresenter.sheet(SessionStartFixtures.startCodex, state: .ready(note: nil))
        #expect(sheet.title == "Start a session for CC-60?" && sheet.confirm == "Start")
        #expect(
            sheet.facts.map(\.label) == ["Board", "Task", "Worktree", "Checkout", "Runs", "codex", "cycle", "Prompt", "Settings", "The worktree"])
        #expect(
            value("Runs", in: sheet.facts)
                == "git fetch origin main and git worktree add in the checkout; cycle start CC-60 in the worktree, where the gate decides; then codex there, in a terminal of CC's herdr-core")
        #expect(value("codex", in: sheet.facts) == SessionStartFixtures.codex)
        #expect(value("Prompt", in: sheet.facts) == "None: codex starts waiting for you, and CC never types into it")
        #expect(
            value("Settings", in: sheet.facts)
                == "Set on codex's command line, for this session alone: notify runs CC's cc-hook, history.persistence is none, and it looks for no update. CC writes nothing to ~/.codex, where Codex keeps its own records, and your own settings apply.")
        #expect(SessionStartFixtures.startCodex.authenticationReason == "start a Codex session for CC-60 on pow/cc-app")
        #expect(SessionStartFixtures.againCodex.authenticationReason == "start CC-60's session again, with Codex, on pow/cc-app")
        // Claude Code's sheet says what CC-60's said.
        #expect(SessionStartFixtures.startEngines.authenticationReason == "start a session for CC-60 on pow/cc-app")
        #expect(!SessionStartSheetPresenter.sheet(SessionStartFixtures.startEngines, state: .ready(note: nil)).facts.contains { $0.label == "Settings" })

        let again = SessionStartSheetPresenter.sheet(SessionStartFixtures.againCodex, state: .ready(note: nil))
        #expect(again.facts.map(\.label) == ["Board", "Task", "Worktree", "Runs", "codex", "Prompt", "Settings", "The worktree"])
        #expect(value("Runs", in: again.facts) == "codex in the worktree, in a terminal of CC's herdr-core")
        #expect(
            SessionStartSheetPresenter.sheet(SessionStartFixtures.startCodex, state: .sending).status?.text
                == "Starting CC-60's session on this Mac: git, then the gate, then codex…")
        #expect(SessionStartSheetPresenter.sheet(SessionStartFixtures.againCodex, state: .sending).status?.text == "Starting codex in CC-60's worktree…")

        // How it ended: started, in codex's words; herdr-core not running codex.
        let started = SessionStartSheetPresenter.ended(SessionStartFixtures.startedCodex)
        #expect(started.tone == .success && started.text == "CC-60's session started.")
        #expect(started.detail == "codex runs in herdr-core's terminal t5, on \(SessionStartFixtures.branch). You can type here; CC for Mac never does.")
        var failed = SessionStartFixtures.claudeFailed
        failed.step = .codex
        #expect(
            SessionStartSheetPresenter.ended(failed).text
                == "The gate started CC-60, but herdr-core did not run codex. The worktree is kept at \(Self.worktree). Start again runs codex there.")
    }

    @Test func aTaskWhoseMacNamesBothOffersEitherAndStartsAgainWithWhatRanLast() throws {
        let page = try page(named: "session-offer-engines")
        let part = try section(page, "session")
        #expect(
            texts(part) == [
                "Start claude or codex for CC-60 in a worktree of its own, cut from origin/main beside the board's checkout. cycle start runs there first, and the gate decides."
            ])
        let offered = try start(try #require(buttons(part).first))
        #expect(offered.params.engine == .claude && offered.engines == SessionStartFixtures.engines && offered.choosesEngine)

        // In Progress, its last session Codex's: Start again runs codex, and offers claude too.
        var ended = SessionStartFixtures.codexSession
        ended.state = .ended
        var view = SessionsFixtures.none
        view.sessions = SessionsView.Sessions(rows: [ended])
        let again = try section(try self.page(SessionStartFixtures.taskPage(state: "In Progress", sessions: view, mac: SessionStartFixtures.macWithCodex)), "session")
        #expect(
            texts(again) == [
                "No session works in CC-60's worktree now. Start again runs claude or codex alone there: nothing is fetched, cut or asked of the gate again."
            ])
        let button = try #require(buttons(again).first)
        #expect(button.text == "Start again…")
        #expect(button.voiceOver == "Start CC-60's session again: claude or codex alone, in its worktree, after Touch ID or your Mac's password")
        let write = try start(button)
        #expect(write.params.kind == .again && write.params.engine == .codex && write.choosesEngine)
        // Its last session Claude Code's: claude, as before.
        let claude = try section(try self.page(SessionStartFixtures.taskPage(state: "In Progress", sessions: SessionStartFixtures.ended, mac: SessionStartFixtures.macWithCodex)), "session")
        #expect(try start(try #require(buttons(claude).first)).params.engine == .claude)
    }

    @Test func aCodexSessionsPlaceNamesItsEngineItsStateAndTheTerminalCodexRunsIn() throws {
        let page = try page(named: "session-place-codex")
        #expect(page.chips.map(\.text) == ["In Progress", "Needs you"])
        #expect(page.chips.map(\.voiceOver) == ["Task: In Progress", "Session: Needs you"])
        let placeFacts = facts(try section(page, "session"))
        #expect(placeFacts.map(\.label) == ["Board", "Task", "Task state", "Grant", "Session", "Engine", "Branch", "Worktree", "Terminal"])
        #expect(value("Engine", in: placeFacts) == "Codex")
        #expect(value("Session", in: placeFacts) == "Waiting 1\u{00A0}min for you to sign in")
        #expect(value("Terminal", in: placeFacts) == "t5, in CC's herdr-core")
        // Its terminal is attached as Claude Code's is (CC-61): the person types in it, and CC never does.
        let slot = try #require(page.terminal)
        #expect(slot.terminal == "t5" && slot.live == "t5")
        #expect(
            slot.text
                == "codex runs in herdr-core's terminal t5, which CC started for it. The session runs on in herdr-core when you leave this page or quit CC for Mac.")
        #expect(slot.voiceOver == "Terminal. \(slot.text) You can type here; CC for Mac never does.")

        // Started and not heard of yet: herdr-core lists its terminal, not claude's hooks.
        let unheard = try self.page(
            SessionStartFixtures.place(
                state: "In Progress", sessions: SessionsFixtures.none, mac: SessionStartFixtures.macWithCodex,
                ending: .answered(SessionStartFixtures.startedCodex)))
        let unheardFacts = facts(try section(unheard, "session"))
        #expect(value("Session", in: unheardFacts) == "Started: Agent sessions lists it once herdr-core lists its terminal")
        #expect(value("Engine", in: unheardFacts) == "Codex")
        // No terminal is attached that the core lists no session in.
        #expect(unheard.terminal?.terminal == "t5" && unheard.terminal?.live == nil)
        #expect(
            unheard.terminal?.text
                == "codex runs in herdr-core's terminal t5, which CC started for it. Its terminal shows here once Agent sessions lists it.")
        let task = try self.page(
            SessionStartFixtures.taskPage(
                state: "In Progress", sessions: SessionsFixtures.none, mac: SessionStartFixtures.macWithCodex,
                ending: .answered(SessionStartFixtures.startedCodex)))
        let row = try #require(rows(try section(task, "session")).first)
        #expect(row.lines == ["codex runs in herdr-core's terminal t5. Agent sessions lists it once herdr-core lists its terminal."])
        // On the task's page, working, it reads as on the sessions page.
        let working = try self.page(
            SessionStartFixtures.taskPage(state: "In Progress", sessions: SessionStartFixtures.workingCodex, mac: SessionStartFixtures.macWithCodex))
        let session = try #require(rows(try section(working, "session")).first)
        #expect(session.lines == ["Waiting 1\u{00A0}min for you to sign in"] && session.chip?.text == "Needs you")
    }

    /// No place any of them leads to is the console's: each is a page in the app, a task's, the
    /// sessions page or the session's. On a task's page, its Session part's.
    @Test func everyPlaceIsAPageInTheAppAndNoneIsTheConsoles() throws {
        for (name, state) in SessionStartFixtures.named {
            guard var page = screen(state).page else { continue }
            if case .task = page.place {
                page = PageScreen(
                    place: page.place, back: page.back, eyebrow: page.eyebrow, title: page.title, voiceOver: page.voiceOver, lastRead: nil,
                    chips: [], notice: nil, loading: nil, empty: nil, sections: page.sections.filter { $0.id == "session" })
                #expect(!page.sections.isEmpty, "\(name)")
            }
            for place in places(page) {
                #expect(place.isInApp, "\(name): \(place)")
                switch place {
                case .task, .sessions, .session: break
                default: Issue.record("\(name): \(place)")
                }
            }
        }
    }
}
