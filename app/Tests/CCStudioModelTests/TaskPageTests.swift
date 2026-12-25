import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// A task's page, complete (CC-35): each part the console's drawer shows, in its order and
/// its words, with its empty state; Copy prompt and Copy branch; the board's signals on the
/// room's rows and the menu's; and related tasks that open their pages in the app. A spike,
/// a held task, a task whose proof failed and a task with no facts are each read here.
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
            "details", "moves", "plan", "prs", "files", "expected-files", "criteria", "note", "goal", "non-goals", "grant", "related", "history",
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
        #expect(page.chips[1] == Chip(text: "Needs attention", tone: .warning, voiceOver: "Signal: Needs attention"))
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
        // In review: the console's one button, to close or send back.
        #expect(page.console?.place == .console(.decide(board, .task("CC-14"))))
        // Attention is said only while the task is in review.
        var done = PageFixtures.completeTask("failed-proofs")
        done.state = "Done"
        #expect(!rows(try section(try self.page(done), "prs")).contains { $0.id == "attention" })
    }

    @Test func everySignalHasTheConsolesWordAndATone() {
        #expect(BoardView.Signal.allCases.map(PagePresenter.signalText) == ["PR merged", "Needs attention", "No PR in 14 days"])
        #expect(BoardView.Signal.allCases.map { PagePresenter.signalChip($0).tone } == [.success, .warning, .warning])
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
        #expect(suggestion.blocks.first == .text("Auto-triage drafted answers for this spec. Nothing is applied until a person chooses it in the console."))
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

    // MARK: - Signals in the room and the menu

    @Test func roomRowsAndTheMenuShowTheBoardsSignals() {
        let merged = BoardView.ReviewTask(id: "CC-10", title: "The menu bar mark", updatedAt: StudioFixtures.iso(-3600), signals: [.merged])
        let row = StudioPresenter.reviewRow(merged, board: board, context: Self.context)
        #expect(row.flags == [Chip(text: "PR merged", tone: .success, voiceOver: "Signal: PR merged")])
        #expect(row.voiceOver == "CC-10, The menu bar mark, In Review, PR merged, Updated 1\(StudioPresenter.noBreak)h ago")
        let quiet = BoardView.ReviewTask(id: "CC-11", title: "Signing", updatedAt: StudioFixtures.iso(-3600))
        #expect(StudioPresenter.reviewRow(quiet, board: board, context: Self.context).flags.isEmpty)
        // The menu: after the state.
        let flagged = MenuPresenter.taskRow(id: "CC-10", title: "The menu bar mark", state: "In Review", board: board, context: Self.context, signals: [.attention, .noPR])
        #expect(flagged.text == "CC-10 · The menu bar mark · In Review · Needs attention · No PR in 14 days")
        #expect(flagged.voiceOver == "CC-10, The menu bar mark, In Review, Needs attention, No PR in 14 days")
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
