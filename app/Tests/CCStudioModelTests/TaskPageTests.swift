import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// A task's page, complete (CC-35): each part the console's drawer shows, in its order and
/// its words, with its empty state; Copy prompt and Copy branch; the board's signals on the
/// room's rows and the menu's; and related tasks that open their pages in the app. A spike,
/// a held task, a task whose proof failed and a task with no facts are each read here; and
/// what the board saw beside the hand-in, with the criteria's states, the note whole, where
/// the task left main, its record and its next step in review (CC-51).
@Suite @MainActor struct TaskPageTests {
    static let context = StudioFixtures.model(StudioState()).context
    let board = StudioFixtures.ccApp

    func screen(_ name: String) throws -> PageScreen {
        let state = PageFixtures.state(.task, name)
        return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    /// The page of a task the core read as given.
    func page(_ task: PageView.TaskPage) throws -> PageScreen {
        var state = PageFixtures.state(.task, "content")
        let address = try #require(PageFixtures.place(.task).page)
        var read = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9))
        read.task = task
        state.receive(read)
        return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    func section(_ page: PageScreen, _ id: String) throws -> PageSection {
        try #require(page.sections.first { $0.id == id }, "no part \(id) in \(page.sections.map(\.id))")
    }

    func facts(_ section: PageSection) -> [PageFact] {
        section.blocks.flatMap { block -> [PageFact] in
            if case .facts(let facts) = block { return facts }
            return []
        }
    }

    func rows(_ section: PageSection) -> [PageRow] {
        section.blocks.flatMap { block -> [PageRow] in
            if case .rows(let rows) = block { return rows }
            return []
        }
    }

    func value(_ section: PageSection, _ label: String) -> String? {
        facts(section).first { $0.label == label }?.value
    }

    // MARK: - The parts, in the console's order

    @Test func theTaskPageShowsEveryPartInTheConsolesOrderWithTheHistoryLast() throws {
        let content = try screen("content")
        // CC-40: the moves its state allows come after its details.
        #expect(content.sections.map(\.id) == [
            "details", "moves", "plan", "prs", "files", "expected-files", "criteria", "note", "goal", "non-goals", "grant", "mentions", "related",
            "history",
        ])
        // A task in Triage shows what auto-triage drafted after its plan, where the console's notice is.
        #expect(try screen("triage").sections.map(\.id).prefix(4) == ["details", "moves", "suggestion", "prs"])
        // Every state of the task page ends with its history, whatever it holds.
        for name in ["content", "long", "empty"] + PageFixtures.taskStateNames {
            #expect(try screen(name).sections.last?.id == "history", "\(name)")
        }
    }

    @Test func theDetailsSayWhoAskedWhoOwnsItWhenItsBranchItsPlanAndItsKind() throws {
        let details = try section(try screen("content"), "details")
        #expect(facts(details).map(\.label) == [
            "Requested by", "Owner", "Created", "Updated", "Branch", "Plan", "Kind", "Check at close", "Time box", "Triage draft",
        ])
        #expect(value(details, "Kind") == "Ordinary work (only the grant expires)")
        #expect(value(details, "Check at close") == "standard")
        #expect(value(details, "Time box") == "None")
        #expect(value(details, "Triage draft") == "No")
        // A task on no item is in its plan as unplanned work.
        var task = PageFixtures.task()
        task.planItem = nil
        #expect(value(try section(try page(task), "details"), "Plan") == "P-1 · unplanned work")
        // No check at close is the console's dash, in words.
        task.qualityGate = "none"
        #expect(value(try section(try page(task), "details"), "Check at close") == "None")
    }

    // MARK: - A spike

    @Test func aSpikeSaysItsKindItsTimeBoxAndTheFilesItExpects() throws {
        let page = try screen("spike")
        #expect(page.chips.map(\.text).prefix(2) == ["In Progress", "Spike"])
        #expect(page.chips[1].voiceOver == "Kind: Spike")
        let details = try section(page, "details")
        #expect(value(details, "Kind") == "Spike (7-day time box)")
        let timeBox = try #require(value(details, "Time box"))
        #expect(timeBox.hasPrefix("Ends ") && timeBox.hasSuffix(" · 96h left"), "\(timeBox)")
        // Not in a plan: no Plan fact and no Plan part.
        #expect(value(details, "Plan") == nil)
        #expect(!page.sections.contains { $0.id == "plan" })
        let expected = try section(page, "expected-files")
        #expect(expected.title == "Files expected" && expected.count == "3")
        #expect(rows(expected).map(\.title) == ["app/Sources/CCForMacUI/Island/**", "core/src/board/feed.ts", "core/test/board/feed.test.ts"])
        #expect(rows(expected).first?.voiceOver == "Expected: app/Sources/CCForMacUI/Island/**")
        // No pull request yet: the console's words.
        #expect(try section(page, "prs").blocks == [.empty("No pull request linked to CC-14.")])
        #expect(try section(page, "prs").count == nil)
        // Its related tasks are still being looked for.
        #expect(try section(page, "related").blocks == [.empty("Looking for related tasks on pow/cc-app…")])
        // A time box past its end says it ended.
        var ended = PageFixtures.completeTask("spike")
        ended.timeBox = StudioFixtures.iso(-3600)
        let endedBox = try #require(value(try section(try self.page(ended), "details"), "Time box"))
        #expect(endedBox.hasPrefix("Ended "), "\(endedBox)")
        // Words the board gave that are not a time are shown as they came.
        ended.timeBox = "7 days"
        #expect(value(try section(try self.page(ended), "details"), "Time box") == "7 days")
    }

    // MARK: - A held task

    @Test func aHeldTaskSaysItsPlanItsItemThatTheItemChangedAndTheHold() throws {
        let page = try screen("held")
        let details = try section(page, "details")
        #expect(value(details, "Plan") == "P-1 #12 · on hold")
        let plan = try section(page, "plan")
        #expect(plan.chip == Chip(text: "On hold", tone: .warning))
        #expect(facts(plan).map(\.label) == ["Plan", "Phase", "Item"])
        #expect(facts(plan).first?.place == .plan(board, "P-1"))
        #expect(facts(plan).first?.voiceOver == "Plan: P-1 · CC for Mac. Opens the plan")
        #expect(value(plan, "Phase") == "The Studio")
        #expect(value(plan, "Item") == "12 · The task page, complete: every part the console's drawer shows")
        #expect(plan.blocks.contains(.text("The plan changed this item after the task was bound to it: the text above is the new one.")))
        let hold = try #require(rows(plan).first)
        #expect(hold.title == "The plan's phase was reordered: the owner decides whether this item still comes first.")
        #expect(hold.lines == ["A person settles it; renewal is refused until then."])
        #expect(hold.chip?.text == "On hold" && hold.chip?.tone == .warning)
        #expect(hold.voiceOver.hasPrefix("On hold: The plan's phase was reordered"))
        // The related tasks could not be read: the page says why, and the rest stands.
        #expect(try section(page, "related").blocks == [
            .empty("CC could not read the related tasks: pow/cc-app answered related in a shape this app cannot read.")
        ])
        // A task in its plan as unplanned work: on no item.
        var unplanned = PageFixtures.task()
        unplanned.plan = PageView.TaskPlan(id: "P-2")
        unplanned.planId = "P-2"
        unplanned.planItem = nil
        let other = try section(try self.page(unplanned), "plan")
        #expect(facts(other).map(\.value) == ["P-2", "None: the task is in the plan as unplanned work"])
        #expect(other.chip == nil && rows(other).isEmpty)
    }

    // MARK: - A task whose proof failed

    @Test func aTaskWithFailedProofsShowsEachVerdictTheWholeTheRefusalAndTheSignals() throws {
        let page = try screen("failed-proofs")
        #expect(page.chips.map(\.text).prefix(2) == ["In Review", "Needs attention"])
        #expect(page.chips[1] == Chip(text: "Needs attention", tone: .warning, voiceOver: "Flag: needs attention"))
        // How we know it is done: a verdict on each criterion, by its number.
        let criteria = try section(page, "criteria")
        let checks = rows(criteria)
        #expect(checks.map(\.chip?.text) == ["Passed", "Failed", "Unclear"])
        #expect(checks.map(\.chip?.tone) == [.success, .danger, .warning])
        #expect(checks[0].lines.last == "Verifier: Passed — Drawn in light and dark. · 2 captures")
        #expect(checks[1].lines.last == "Verifier: Failed — Shift-Tab skips the chips.")
        #expect(checks[1].voiceOver.hasSuffix(". Verifier: Failed — Shift-Tab skips the chips."))
        // The proof's whole, under the criteria, in the console's words.
        let summary = try #require(criteria.blocks.last)
        guard case .more(let text) = summary else { Issue.record("no summary: \(summary)"); return }
        #expect(text.hasPrefix("Failed by verifier for agent on "), "\(text)")
        #expect(text.hasSuffix(": One of three criteria met; Tab order fails."), "\(text)")
        // The pull requests: one GitHub has not confirmed, and why the gate refused the merge.
        let prs = try section(page, "prs")
        #expect(prs.count == "2")
        let shown = rows(prs)
        #expect(shown.map(\.id) == ["pr-41", "pr-44", "attention"])
        #expect(shown[0].lines.isEmpty)
        #expect(shown[1].lines == ["Not verified: GitHub has not confirmed it"])
        #expect(shown[1].voiceOver == "Pull request 44, CC-14: Tab order on the room, Open, Not verified: GitHub has not confirmed it")
        #expect(shown[2].title == "The closing gate refused the merge: a criterion failed its proof.")
        #expect(shown[2].chip == Chip(text: "Needs attention", tone: .warning))
        // In review: no console button any more, as the app closes and sends back (CC-40).
        // Attention is said only while the task is in review.
        var done = PageFixtures.completeTask("failed-proofs")
        done.state = "Done"
        #expect(!rows(try section(try self.page(done), "prs")).contains { $0.id == "attention" })
    }

    @Test func everySignalHasTheConsolesWordAndATone() {
        #expect(BoardView.Signal.allCases.map(PagePresenter.signalText) == ["PR merged", "Needs attention", "No PR in 14 days", ".md diverges"])
        // CC-72: the console's colours, a merge in the brand's own.
        #expect(BoardView.Signal.allCases.map { PagePresenter.signalChip($0).tone } == [.primary, .warning, .warning, .warning])
        #expect(PageView.Verdict.allCases.map(PagePresenter.verdict) == ["Passed", "Failed", "Unclear"])
    }

    // MARK: - A task with no facts

    @Test func aTaskWithNoFactsShowsEachPartsEmptyStateAndNoneOfTheOptionalParts() throws {
        let page = try screen("empty")
        let ids = page.sections.map(\.id)
        #expect(!ids.contains("plan") && !ids.contains("suggestion"))
        #expect(ids.contains("expected-files") && ids.contains("related") && ids.contains("prs"))
        #expect(page.chips.map(\.text) == ["Triage"])
        #expect(try section(page, "expected-files").blocks == [.empty("The task named no files it expects to touch.")])
        #expect(try section(page, "related").blocks == [.empty("No related task on pow/cc-app.")])
        #expect(try section(page, "related").count == nil)
        let criteria = try section(page, "criteria")
        #expect(criteria.blocks == [.empty("The task has no criteria yet.")])
        let grant = try section(page, "grant")
        #expect(facts(grant) == [PageFact(label: "Grant", value: "No grant")])
        let details = try section(page, "details")
        #expect(value(details, "Triage draft") == "No" && value(details, "Time box") == "None")
        // Copy prompt still: a task with no branch has no Copy branch.
        #expect(page.copies.map(\.label) == ["Copy prompt for Claude Code"])
    }

    // MARK: - Triage

    @Test func aTaskInTriageShowsWhatAutoTriageDraftedAndThatNothingIsApplied() throws {
        let page = try screen("triage")
        let suggestion = try section(page, "suggestion")
        #expect(suggestion.title == "Suggested by auto-triage")
        #expect(suggestion.blocks.first == .text("Auto-triage drafted answers for this spec. Nothing is applied until you choose it in the scope form."))  // CC-74
        let headings = suggestion.blocks.compactMap { block -> String? in
            if case .subheading(let text) = block { return text }
            return nil
        }
        #expect(headings == ["Goal", "Non-goals", "Criteria"])
        #expect(rows(suggestion).count == 3)
        #expect(rows(suggestion).first?.voiceOver == "Suggested criterion 1: The menu shows at most three items per board.")
        #expect(value(try section(page, "details"), "Triage draft") == "Yes")
    }

    // MARK: - The grant

    @Test func theGrantSaysItsBranchItsHolderWhoIssuedItAndWhen() throws {
        let grant = try section(try screen("content"), "grant")
        #expect(facts(grant).map(\.label) == ["Grant", "Branch", "Holder", "Issued by", "Issued"])
        #expect(value(grant, "Branch") == "task/CC-14-the-studio-window")
        #expect(value(grant, "Holder") == "/Users/owner/code/cc-app (on task/CC-14-the-studio-window)")
        #expect(value(grant, "Issued by") == "owner@example.com")
        #expect(value(grant, "Issued") == "26\(StudioPresenter.noBreak)h ago")
    }

    // MARK: - Related tasks

    @Test func relatedTasksOpenTheirPagesInTheApp() throws {
        let related = try section(try screen("content"), "related")
        #expect(related.title == "Related tasks" && related.count == "2")
        let found = rows(related)
        #expect(found.map(\.place) == [.task(board, "CC-12"), .task(board, "CC-21")])
        #expect(found.allSatisfy { $0.place?.isInApp == true })
        #expect(found[0].eyebrow == "CC-12" && found[0].title == "The menu bar's list of tasks")
        #expect(found[0].lines == ["Done", "Shares app/Sources/CCStudioModel/StudioPresenter.swift", "The menu lists the same tasks."])
        #expect(found[0].voiceOver == "CC-12, The menu bar's list of tasks, Done, Shares app/Sources/CCStudioModel/StudioPresenter.swift, The menu lists the same tasks.")
        #expect(found[1].lines == ["Done"])
        // A failure in words the board did not give says the board refused.
        var task = PageFixtures.task()
        task.related = .failed("")
        #expect(try section(try page(task), "related").blocks == [.empty("CC could not read the related tasks: pow/cc-app refused the read.")])
    }

    // MARK: - Copy prompt and Copy branch

    @Test func copyPromptAndCopyBranchCopyTheConsolesText() throws {
        let content = try screen("content")
        #expect(content.copies.map(\.label) == ["Copy prompt for Claude Code", "Copy branch"])
        #expect(content.copies.map(\.copied) == ["Copied", "Copied"])
        #expect(content.copies[0].text == "Continue CC-14 (The Studio window: a room for each paired board, read-only). Run `cycle status`, finish against its acceptance criteria, then hand it in with `cycle submit`.")
        #expect(content.copies[1].text == "task/CC-14-the-studio-window")
        #expect(content.copies[1].voiceOver == "Copy branch name task/CC-14-the-studio-window")
        #expect(content.copies.map(\.action) == [.copy(content.copies[0].text), .copy("task/CC-14-the-studio-window")])
        let review = try screen("failed-proofs")
        #expect(review.copies[0].text == "Review CC-14 (The Studio window: a room for each paired board, read-only) against its acceptance criteria, then close it with `cycle verify CC-14 --close`.")
        let triage = try screen("triage")
        #expect(triage.copies.map(\.text) == ["Start CC-14 (Show the plan's items in the menu) with `cycle start CC-14` and work to its acceptance criteria."])
        // Pages that are not a task's, and a task not read yet, copy nothing.
        for kind in [PageFixtures.Kind.requests, .zones, .plans, .plan] {
            let page = try #require(StudioPresenter.screen(PageFixtures.state(kind, "content"), appearance: .system, context: Self.context).page)
            #expect(page.copies.isEmpty, "\(kind)")
        }
        for name in ["loading", "not-found", "not-paired"] {
            #expect(try screen(name).copies.isEmpty, "\(name)")
        }
    }

    @Test func aCopyPutsItsTextOnThePasteboardAndNothingElse() throws {
        let pasteboard = HeldPasteboard()
        let opened = OpenedPlaces()
        let actions = StudioActions(
            open: { opened.places.append($0) }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in },
            copy: { pasteboard.copy($0) })
        let content = try screen("content")
        for copy in content.copies { actions.perform(copy.action) }
        #expect(pasteboard.copied == content.copies.map(\.text))
        #expect(opened.places.isEmpty)
        // The model hands it on as the app gave it.
        let model = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system), actions: actions)
        model.actions.perform(.copy("task/CC-14-the-studio-window"))
        #expect(pasteboard.copied.last == "task/CC-14-the-studio-window")
        // With no pasteboard, nothing happens.
        StudioActions.none.perform(.copy("x"))
    }

    // MARK: - What the board saw beside the hand-in (CC-51)

    func subheadings(_ section: PageSection) -> [String] {
        section.blocks.compactMap { block -> String? in
            if case .subheading(let text) = block { return text }
            return nil
        }
    }

    func files(_ section: PageSection) -> [PageRow] {
        rows(section).filter { $0.id.hasPrefix("packet-file-") }
    }

    @Test func theReviewPageShowsWhatTheBoardSawAfterTheHandInInTheConsolesWords() throws {
        let page = try screen("review")
        let ids = page.sections.map(\.id)
        #expect(ids.firstIndex(of: "board-saw") == ids.firstIndex(of: "note").map { $0 + 1 }, "\(ids)")
        let saw = try section(page, "board-saw")
        #expect(saw.title == "What the board saw")
        #expect(saw.count == "1 asserted · 1 unwitnessed · 2 unwatched")
        #expect(saw.blocks.first == .more("The hook watched this task."))
        // An undeclared zone and a file only the agent named lead, as the core orders them.
        let shown = files(saw)
        #expect(shown.map(\.code) == [
            ["docs/studio.md"], ["tools/tokens/icons.txt"], ["app/Sources/CCForMacUI/Studio/StudioView.swift"],
            ["app/Sources/CCStudioModel/StudioPresenter.swift"], ["app/Package.swift"],
        ])
        #expect(shown[0].eyebrow == "A" && shown[0].title == "studio.md" && shown[0].lines.isEmpty)
        #expect(shown[0].tag == Chip(text: "No zone", tone: .neutral))
        #expect(shown[0].chip == Chip(text: "Asserted", tone: .info))
        #expect(shown[0].voiceOver == "docs/studio.md, status A, no zone, asserted")
        #expect(shown[1].tag == Chip(text: "brand · not declared", tone: .warning, voiceOver: "Zone brand, not declared"))
        #expect(shown[1].chip == Chip(text: "Observed", tone: .success))
        #expect(shown[1].lines == ["1 event"])
        #expect(shown[1].voiceOver == "tools/tokens/icons.txt, status M, zone brand, not declared, observed, 1 event")
        #expect(shown[2].tag == Chip(text: "app", tone: .neutral, voiceOver: "Zone app") && shown[2].lines == ["6 events"])
        // What nothing watched, counted.
        #expect(saw.blocks.contains(.more("Unwitnessed files: 1 · tool calls let through unwatched: 2")))
        // Then the claims, the amendments and the plan, each under the console's heading.
        #expect(subheadings(saw) == ["Claims for criteria the task does not have", "The ask was amended", "Plan"])
        let claim = try #require(rows(saw).first { $0.id == "claim-0" })
        #expect(claim.title == "4. The Island opens the room of its board.")
        #expect(claim.titleTone == .warning)
        #expect(claim.voiceOver == "A claim for criterion 4, which the task does not have: The Island opens the room of its board.")
        let amended = try #require(rows(saw).first { $0.id == "amended-0" })
        #expect(amended.title == "Ask amended — the goal was \"A window that shows each paired board.\"")
        #expect(amended.lines == ["By owner@example.com · 26\(StudioPresenter.noBreak)h ago"])
        #expect(amended.voiceOver == "\(amended.title), By owner@example.com · 26\(StudioPresenter.noBreak)h ago")
        // The plan is the page's own, read from the same plan context.
        let plan = try #require(rows(saw).first { $0.id == "packet-plan" })
        #expect(plan.title == "P-1 rev 3 · CC for Mac · 10: The Studio window")
        #expect(plan.voiceOver == "Plan: P-1 rev 3 · CC for Mac · 10: The Studio window")
        #expect(saw.blocks.last == .text("Decisions cited: D-12, D-69"))
        // Every row only reads: none opens a page, decides, links or offers a form.
        #expect(rows(saw).allSatisfy { $0.place == nil && $0.decisions.isEmpty && $0.links.isEmpty && $0.actions.isEmpty })
    }

    @Test func aCleanPacketReadsAllObservedAndFlagsNothing() throws {
        let saw = try section(try screen("review-merged"), "board-saw")
        #expect(saw.count == "3 files, all observed")
        #expect(saw.blocks.first == .more("The hook watched this task."))
        #expect(files(saw).map(\.chip?.text) == ["Observed", "Observed", "Observed"])
        #expect(files(saw).map(\.tag) == Array(repeating: Chip(text: "app", tone: .neutral, voiceOver: "Zone app"), count: 3))
        #expect(saw.blocks.contains(.more("Unwitnessed files: 0 · tool calls let through unwatched: 0")))
        #expect(subheadings(saw) == ["Plan"])
        #expect(!rows(saw).contains { $0.titleTone != nil })
        // One file: the console's singular.
        var one = PageFixtures.completeTask("review-merged")
        one.packet?.files.rows.removeLast(2)
        #expect(try section(try page(one), "board-saw").count == "1 file, all observed")
        // No diff at all: its words, and no rows.
        one.packet?.files.rows = []
        let none = try section(try page(one), "board-saw")
        #expect(none.count == "No diff recorded" && files(none).isEmpty)
    }

    @Test func aHookThatNeverWatchedAndMemoryModeSaySoAndNoZoneIsJudged() throws {
        let saw = try section(try screen("review-unwatched"), "board-saw")
        #expect(saw.count == "3 files, the hook never watched")
        #expect(saw.blocks.first == .more(
            "The hook never watched this task: no file can read observed from its own events. Memory mode: zones are placed, not judged."))
        // In memory mode a zone the task did not declare is placed, not flagged.
        #expect(files(saw).map(\.tag) == [
            Chip(text: "app", tone: .neutral, voiceOver: "Zone app"), Chip(text: "app", tone: .neutral, voiceOver: "Zone app"),
            Chip(text: "brand", tone: .neutral, voiceOver: "Zone brand"),
        ])
        #expect(files(saw).allSatisfy { $0.chip == Chip(text: "Asserted", tone: .info) && $0.lines.isEmpty })
        // A hook that watched, in memory mode: it says both, and judges no zone.
        var memory = PageFixtures.completeTask("review")
        memory.packet?.zonesJudged = false
        let placed = try section(try page(memory), "board-saw")
        #expect(placed.blocks.first == .more("The hook watched this task. Memory mode: zones are placed, not judged."))
        #expect(files(placed)[1].tag == Chip(text: "brand", tone: .neutral, voiceOver: "Zone brand"))
        #expect(files(placed)[1].voiceOver == "tools/tokens/icons.txt, status M, zone brand, observed, 1 event")
    }

    @Test func whatTheBoardSawSaysWhatItLeavesOut() throws {
        var task = PageFixtures.completeTask("review")
        task.packet?.files.leftOut = 95
        task.packet?.orphanClaims.leftOut = 2
        task.packet?.amended.leftOut = 3
        task.packet?.decisions.leftOut = 28
        let saw = try section(try page(task), "board-saw")
        #expect(saw.blocks.contains(.more("95 more files not listed here")))
        let more = saw.blocks.compactMap { block -> String? in
            if case .more(let text) = block, text.hasSuffix("more not listed here") { return text }
            return nil
        }
        #expect(more == ["2 more not listed here", "3 more not listed here", "28 more not listed here"])
        // Its counts are the board's, whatever the page shows of the files.
        #expect(saw.count == "1 asserted · 1 unwitnessed · 2 unwatched")
        task.packet?.asserted = 0
        task.packet?.unwitnessed = 0
        task.packet?.unwatched = 0
        #expect(try section(try page(task), "board-saw").count == "100 files, all observed")
    }

    @Test func withNoPacketThePageHasNoPartOfIt() throws {
        // A board older than the packet sends none, and no meta: the page shows nothing of them.
        var old = PageFixtures.completeTask("review")
        old.packet = nil
        old.baseSha = nil
        old.recordState = nil
        let shown = try self.page(old)
        #expect(!shown.sections.contains { $0.id == "board-saw" })
        #expect(try section(shown, "details").blocks.count == 1)
        let prs = try section(shown, "prs")
        #expect(prs.blocks == [.text("1 of 1 PRs still open. Review and merge before closing."), .rows(rows(prs))])
        // Nor does a task's page before review, whose pull requests read as they did.
        let content = try screen("content")
        #expect(!content.sections.contains { $0.id == "board-saw" })
        let open = try section(content, "prs")
        #expect(open.blocks == [.rows(rows(open))])
    }

    @Test func eachCriterionReadsCheckedDeclaredInTheHandInMetAtCloseOrNotCheckedYet() throws {
        let noBreak = StudioPresenter.noBreak
        // In review: one a person checked, two the hand-in declared by what it said of them.
        let review = try section(try screen("review"), "criteria")
        #expect(review.count == "1 of 3 checked · 2 declared")
        #expect(rows(review).map(\.mark) == [.checked, .declared, .declared])
        #expect(rows(review).map(\.lines) == [
            ["Checked by owner@example.com · 20\(noBreak)min ago", "Hand-in: RenderScreens draws 14 states at both sizes."],
            ["Hand-in: StudioTests walks every state."], ["Hand-in: A session test reads every file the app wrote."],
        ])
        #expect(rows(review)[1].voiceOver.hasPrefix("Criterion 2 of 3, declared in the hand-in: Tab reaches every control in reading order."))
        #expect(rows(review)[1].voiceOver.hasSuffix(" Hand-in: StudioTests walks every state."))
        // Declared in the hand-in note alone, which said nothing of it.
        let merged = try section(try screen("review-merged"), "criteria")
        #expect(merged.count == "2 of 3 checked · 1 declared")
        #expect(rows(merged)[2].lines == ["Declared in the hand-in note"] && rows(merged)[2].mark == .declared)
        #expect(rows(merged)[2].voiceOver == "Criterion 3 of 3, declared in the hand-in note: Nothing read from the board is written to disk.")
        // Or in the agent's last reply.
        let unwatched = rows(try section(try screen("review-unwatched"), "criteria"))
        #expect(unwatched.map(\.lines) == Array(repeating: ["Declared in the agent's last reply"], count: 3))
        // Or in the note its move into review carried, when the board holds no note.
        var moved = PageFixtures.completeTask("review-unwatched")
        moved.note = nil
        moved.history = .init(rows: [.init(at: StudioFixtures.iso(-3600), head: "In Progress → In Review", note: "handed in", by: "agent")], more: false)
        #expect(rows(try section(try page(moved), "criteria")).first?.lines == ["Declared in the note on the move"])
        // With none of them: not checked yet.
        moved.history = .init(rows: [], more: false)
        let none = try section(try page(moved), "criteria")
        #expect(none.count == "0 of 3 checked" && rows(none).map(\.mark) == [.open, .open, .open])
        #expect(rows(none)[0].lines == ["Not checked yet"])
        #expect(rows(none)[0].voiceOver == "Criterion 1 of 3, not checked yet: Each state of the room is drawn, light and dark, at both sizes.")
        // Under way, a reply declares only what it said of a criterion.
        var underWay = PageFixtures.completeTask("review-unwatched")
        underWay.state = "In Progress"
        #expect(rows(try section(try page(underWay), "criteria")).first?.lines == ["Not checked yet"])
        // Closed: checked, declared, and met at close, which counts among the checked.
        let done = try section(try screen("done"), "criteria")
        #expect(done.count == "2 of 3 checked · 1 declared")
        #expect(rows(done).map(\.mark) == [.checked, .declared, .checked])
        #expect(rows(done).map { $0.lines.first } == ["Checked by owner@example.com · 3\(noBreak)h ago", "Hand-in: StudioTests walks every state.", "Met at close"])
        #expect(rows(done)[2].voiceOver == "Criterion 3 of 3, met at close: Nothing read from the board is written to disk.")
    }

    @Test func aStructuredNoteKeepsItsFullTextAndFlagsWhatIsDifferentFromTheAsk() throws {
        let note = try section(try screen("review"), "note")
        #expect(subheadings(note) == ["Done", "Different from the ask", "Verification", "The full note"])
        let different = rows(note).filter { $0.id.hasPrefix("different-") }
        #expect(different.map(\.title) == ["The sidebar counts each board's tasks from the view, not from a page of its own."])
        #expect(different.map(\.titleTone) == [.warning])
        #expect(rows(note).filter { !$0.id.hasPrefix("different-") }.allSatisfy { $0.titleTone == nil })
        // The note whole, last, which the console's "See the full note" opens.
        let text = try #require(PageFixtures.completeTask("review").note?.text)
        #expect(text.hasPrefix("## Done\n- The room, its rows and its notices."))
        #expect(Array(note.blocks.suffix(2)) == [.subheading("The full note"), .text(text)])
        // A note with none of the headings is its text alone, as before.
        let reply = try section(try screen("review-unwatched"), "note")
        #expect(!subheadings(reply).contains("The full note"))
        #expect(reply.blocks.last == .text("The room and the sidebar are drawn in every state. swift test passes on Linux; the pictures wait for the Mac."))
        // A note whose whole text the page gave up to fit its line keeps its parts.
        var cut = PageFixtures.completeTask("review")
        cut.note?.text = nil
        #expect(subheadings(try section(try page(cut), "note")) == ["Done", "Different from the ask", "Verification"])
    }

    @Test func thePullRequestsSayWhereTheTaskLeftMainAndInReviewTheConsolesNextStep() throws {
        // Open: how many, and the console's next step, first; where the task left main after them.
        let review = try section(try screen("review"), "prs")
        #expect(review.blocks.first == .text("1 of 1 PRs still open. Review and merge before closing."))
        #expect(review.blocks.last == .more("Left main at 4f2a9c1"))
        #expect(rows(review).map(\.id) == ["pr-41"])
        // Every one on main, as GitHub confirmed: what is left is the task's gate.
        #expect(try section(try screen("review-merged"), "prs").blocks.first == .text(
            "The 2 PRs are on main. What is left is the standard: check the criteria against the evidence and close."))
        var one = PageFixtures.completeTask("review-merged")
        one.prs = .init(rows: [.init(number: 41, title: "CC-14: The Studio window", state: .merged, verified: true)])
        #expect(try section(try page(one), "prs").blocks.first == .text(
            "The PR is on main. What is left is the standard: check the criteria against the evidence and close."))
        // A merge GitHub has not confirmed is not on main, and only open and draft ones are open.
        one.prs = .init(rows: [
            .init(number: 41, title: "CC-14: The Studio window", state: .merged, verified: false),
            .init(number: 45, title: "CC-14: The sidebar", state: .draft),
        ])
        one.signals = []
        #expect(try section(try page(one), "prs").blocks.first == .text("1 of 2 PRs still open. Review and merge before closing."))
        // None linked: the console's words, with "review" for a task that names no gate.
        var none = PageFixtures.completeTask("review-unwatched")
        #expect(try section(try page(none), "prs").blocks == [
            .empty("No pull request is linked to this task. Check the branch before reviewing; what is left is the standard.")
        ])
        none.qualityGate = "none"
        #expect(try section(try page(none), "prs").blocks == [
            .empty("No pull request is linked to this task. Check the branch before reviewing; what is left is the review.")
        ])
        // Closed: no next step, and still where it left main.
        let done = try section(try screen("done"), "prs")
        #expect(done.blocks == [.rows(rows(done)), .more("Left main at 4f2a9c1")])
        // Where it left main comes before the closing gate's refusal, as the console's Code sets them.
        var refused = PageFixtures.completeTask("failed-proofs")
        refused.baseSha = "0123456789abcdef0123456789abcdef01234567"
        let refusal = try section(try page(refused), "prs")
        #expect(refusal.blocks.first == .text("1 of 2 PRs still open. Review and merge before closing."))
        let attention = try #require(rows(refusal).last)
        #expect(attention.id == "attention")
        #expect(Array(refusal.blocks.suffix(2)) == [.more("Left main at 0123456"), .rows([attention])])
    }

    @Test func theDetailsSayWhenTheTasksRecordDisagreesWithTheBoard() throws {
        let details = try section(try screen("review"), "details")
        #expect(details.blocks.first == .text(
            "The .md record says In Progress, the board says In Review. The record was not updated on the last move."))
        // A record that agrees, or none, says nothing.
        #expect(try section(try screen("review-merged"), "details").blocks.count == 1)
        #expect(try section(try screen("review-unwatched"), "details").blocks.count == 1)
        #expect(try section(try screen("done"), "details").blocks.count == 1)
    }

    // MARK: - Signals in the room and the menu

    @Test func roomRowsAndTheMenuShowTheBoardsSignals() {
        let merged = BoardView.ReviewTask(id: "CC-10", title: "The menu bar mark", updatedAt: StudioFixtures.iso(-3600), signals: [.merged])
        let row = StudioPresenter.reviewRow(merged, board: board, context: Self.context)
        #expect(row.flags == [Chip(text: "PR merged", tone: .primary, voiceOver: "Flag: every pull request merged")])
        #expect(row.voiceOver == "CC-10, The menu bar mark, In Review, every pull request merged, Updated 1\(StudioPresenter.noBreak)h ago")
        let quiet = BoardView.ReviewTask(id: "CC-11", title: "Signing", updatedAt: StudioFixtures.iso(-3600))
        #expect(StudioPresenter.reviewRow(quiet, board: board, context: Self.context).flags.isEmpty)
        // The menu: after the state.
        let flagged = MenuPresenter.taskRow(id: "CC-10", title: "The menu bar mark", state: "In Review", board: board, context: Self.context, signals: [.attention, .noPR])
        #expect(flagged.text == "CC-10 · The menu bar mark · In Review · Needs attention · No PR in 14 days")
        #expect(flagged.voiceOver == "CC-10, The menu bar mark, In Review, needs attention, no pull request in 14 days")
        // The Studio's fixtures carry them, to the room's rows and the menu's.
        let state = StudioFixtures.read([StudioFixtures.commitcycleView()], showing: StudioFixtures.commitcycle)
        let screen = StudioPresenter.screen(state, appearance: .system, context: Self.context)
        let review = screen.room?.waiting?.review ?? []
        #expect(review.map(\.flags.first?.text) == ["PR merged", "Needs attention"])
        let menu = MenuPresenter.screen(state, keyed: state.boards, context: Self.context)
        let texts = menu.sections.flatMap(\.rows).map(\.text)
        #expect(texts.contains("CC-1419 · Keep the board's filters in the address · In Review · PR merged"), "\(texts)")
        #expect(texts.contains("CC-1425 · Hand-in notes keep their headings in review · In Review · Needs attention"), "\(texts)")
    }
}

/// The places a test's actions were asked to open.
@MainActor final class OpenedPlaces {
    var places: [Place] = []
}
