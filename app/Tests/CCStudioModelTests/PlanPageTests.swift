import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// A plan's page, complete (CC-30): every part the console's Plans page shows, in its order,
/// each with what it says when it holds nothing, what VoiceOver reads of each row, and each
/// row that names a task opening that task's page in the app.
@Suite @MainActor struct PlanPageTests {
    static let context = StudioFixtures.model(StudioState()).context
    let board = StudioFixtures.ccApp
    let s = StudioPresenter.noBreak

    func screen(_ name: String) throws -> PageScreen {
        let state = PageFixtures.state(.plan, name)
        return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    /// The page of a plan a test changed.
    func screen(of plan: PageView.Plan) throws -> PageScreen {
        try #require(StudioPresenter.screen(PageFixtures.state(plan: plan), appearance: .system, context: Self.context).page)
    }

    func section(_ page: PageScreen, _ id: String) throws -> PageSection {
        try #require(page.sections.first { $0.id == id }, "no \(id) in \(page.sections.map(\.id))")
    }

    /// Every row of a part, in order.
    func rows(_ section: PageSection) -> [PageRow] {
        section.blocks.flatMap { block -> [PageRow] in
            if case .rows(let rows) = block { return rows }
            return []
        }
    }

    func texts(_ section: PageSection) -> [String] {
        section.blocks.compactMap { block in
            switch block {
            case .text(let text), .empty(let text), .more(let text), .subheading(let text): text
            default: nil
            }
        }
    }

    func task(_ id: String) -> Place { .task(board, id) }

    @Test func aPlansPageIsDrawnInEveryStateAndADraftAndAClosedPlanToo() {
        // CC-72: and at its second page, turned to with Next.
        #expect(PageFixtures.names(.plan) == PageFixtures.stateNames + ["draft", "closed", "next-page"])
        #expect(PageFixtures.named(.plan).map(\.name) == PageFixtures.names(.plan))
        // The access requests' page is drawn on a team board besides (CC-37).
        #expect(PageFixtures.names(.requests) == PageFixtures.stateNames + ["team-refused", "team-signed-in"])
        // The pages of CC-33 have their own states after the eight, which HistoryPagesTests
        // checks, and a task's page its own (CC-35), and those of the task page complete after
        // them (CC-73), and how near the task is to the gate last (CC-85).
        for kind in PageFixtures.Kind.allCases where kind != .plan && kind != .requests {
            let own = kind == .task ? PageFixtures.taskStateNames : []
            let complete = kind == .task ? PageFixtures.completeTaskStateNames + PageFixtures.gateTaskStateNames : []
            #expect(PageFixtures.names(kind) == PageFixtures.stateNames + own + PageFixtures.historyStateNames(kind) + complete, "\(kind)")
        }
        #expect(
            PageFixtures.names(.task)
                == PageFixtures.stateNames + PageFixtures.taskStateNames + PageFixtures.completeTaskStateNames + PageFixtures.gateTaskStateNames)
    }

    // MARK: An active plan

    @Test func anActivePlanShowsEveryPartInTheConsolesOrder() throws {
        let page = try screen("content")
        #expect(page.chips.map(\.text) == ["Active", "Phases enforced"])
        #expect(page.chips.last?.voiceOver == "Phases enforced: a task waits until the phases before it are complete")
        #expect(
            page.sections.map(\.title) == [
                "Details", "Goal", "Not in this plan", "On hold", "Proposals from finished work", "Phase 1 · The reader",
                "Phase 2 · The Studio", "Unplanned work", "Decided proposals", "Changes",
            ])
        let details = try section(page, "details")
        guard case .facts(let facts) = details.blocks.first else {
            Issue.record("no facts: \(details.blocks)")
            return
        }
        #expect(facts.map(\.label) == ["Owner", "Revision", "Items", "Current phase"])
        #expect(facts[1].value == "r3" && facts[1].voiceOver == "Revision: 3")
        #expect(facts[3].value == "Phase 2 · The Studio")
        let later = try section(page, "not-yet")
        #expect(rows(later).map(\.title) == ["Windows and Linux", "AI code review"])
        #expect(rows(later).map(\.voiceOver) == ["Not in this plan: Windows and Linux", "Not in this plan: AI code review"])
        // Not a closed plan: no summary.
        #expect(page.sections.allSatisfy { $0.id != "summary" })
    }

    @Test func theTasksOnHoldSayWhyAndOpenTheirPage() throws {
        let holds = try section(try screen("content"), "holds")
        #expect(holds.count == "1")
        #expect(texts(holds) == ["Start and renew refuse these until a person settles them."])
        let row = try #require(rows(holds).first)
        #expect(row.eyebrow == "CC-7" && row.title == "Notifications for a new request" && row.chip?.text == "Todo")
        #expect(row.lines == ["P-1 r3 removed item 13 (\"Notifications for a new request\") — notifications wait for the decisions"])
        #expect(row.place == task("CC-7"))
        #expect(
            row.voiceOver
                == "CC-7, Notifications for a new request, Todo. On hold: P-1 r3 removed item 13 (\"Notifications for a new request\") — notifications wait for the decisions")
    }

    @Test func theOpenProposalsSayTheirKindTheirTaskAndItemAndTheirLines() throws {
        let proposals = try section(try screen("content"), "proposals")
        #expect(proposals.count == "2")
        let shown = rows(proposals)
        #expect(shown.map(\.eyebrow) == ["#5 · CC-15 on P-1#11", "#4 · CC-14 on P-1#10"])
        #expect(shown.map(\.title) == ["Done beyond the ask", "Done differently"])
        // The list markers go, as the console drops them.
        #expect(shown[1].lines == ["The sidebar lists the boards by name, not by when they were paired.", "The room's counts link to the lists."])
        #expect(shown.map(\.place) == [task("CC-15"), task("CC-14")])
        #expect(shown[0].voiceOver == "Proposal 5, done beyond the ask, from CC-15 on P-1#11: The onboarding also offers to pair a second board. Opens CC-15")
        #expect(
            shown[1].voiceOver
                == "Proposal 4, done differently, from CC-14 on P-1#10: The sidebar lists the boards by name, not by when they were paired. The room's counts link to the lists. Opens CC-14")
    }

    @Test func aPhaseShowsItsItemsItsExitCriteriaWithWhoCheckedThemAndWhatItLeavesForLater() throws {
        let page = try screen("content")
        let reader = try section(page, "phase-reader")
        let studio = try section(page, "phase-studio")
        #expect(reader.chip?.text == "Complete" && studio.chip?.text == "Current")
        #expect(texts(studio) == ["A window with a room for each board, and its pages.", "Exit criteria", "Not in this phase"])
        let all = rows(studio)
        let items = Array(all.prefix(6))
        #expect(items.map(\.eyebrow) == ["P-1#10", "CC-14", "P-1#11", "CC-15", "CC-9", "P-1#12"])
        #expect(items.map(\.isIndented) == [false, true, false, true, true, false])
        #expect(items.filter { $0.place != nil }.map(\.place) == ["CC-14", "CC-15", "CC-9"].map(task))
        #expect(items[4].lines == ["Bound to an earlier text"])
        #expect(items[4].voiceOver.hasSuffix(", bound to an earlier text"))
        // An open item says no why, as the console hides it.
        #expect(items[5].lines.isEmpty && items[5].voiceOver == "Item P-1#12, Open: Every click opens inside the app")
        let exit = Array(all.dropFirst(6).prefix(3))
        #expect(exit.map(\.mark) == [.checked, .open, .open])
        #expect(exit.map(\.lines) == [["Checked by owner@example.com · 3\(s)days ago"], ["Not checked yet"], ["Not checked yet"]])
        #expect(exit[0].voiceOver == "Exit criterion 1 of 3, checked by owner@example.com · 3\(s)days ago: Every page is drawn light and dark, at both sizes")
        #expect(exit[1].voiceOver == "Exit criterion 2 of 3, not checked yet: VoiceOver reads every row of every page")
        #expect(exit.allSatisfy { $0.place == nil })
        let later = Array(all.dropFirst(9))
        #expect(later.map(\.title) == ["Deciding from the app", "A queue of tasks to start"])
        #expect(later.first?.voiceOver == "Not in this phase: Deciding from the app")
        // The phase before: both exit criteria checked, nothing left for later.
        #expect(rows(reader).filter { $0.mark != nil }.map(\.mark) == [.checked, .checked])
        #expect(!texts(reader).contains("Not in this phase"))
    }

    @Test func unplannedWorkAndTheDecidedProposalsAreListed() throws {
        let page = try screen("content")
        let unplanned = try section(page, "unplanned")
        #expect(texts(unplanned) == ["In the plan, on no item: work the plan did not foresee."])
        #expect(rows(unplanned).map(\.place) == [task("CC-19")])
        let decided = rows(try section(page, "decided"))
        #expect(decided.map(\.eyebrow) == ["#3", "#2"])
        #expect(decided.map(\.title) == ["Accepted by owner@example.com", "Rejected by owner@example.com"])
        #expect(decided.map(\.lines) == [["Became r2"], ["The zones have a page of their own."]])
        #expect(decided[1].voiceOver == "Proposal 2, rejected by owner@example.com. The zones have a page of their own.")
        #expect(decided.allSatisfy { $0.place == nil })
    }

    @Test func theChangesListEachRevisionNewestFirstAndWhatItDidToEachTask() throws {
        let changes = try section(try screen("content"), "changes")
        #expect(changes.count == "3")
        let shown = rows(changes)
        #expect(shown.map(\.title) == ["r3", "Decide later (start and renew wait)", "r2", "Keep it on the old text — stale, not proof of the new one", "r1"])
        #expect(shown.map(\.isIndented) == [false, true, false, true, false])
        #expect(shown[0].lines == ["owner@example.com · 2\(s)days ago", "Notifications wait for the decisions."])
        #expect(shown[0].voiceOver == "Revision 3, by owner@example.com, 2\(s)days ago. Notifications wait for the decisions.")
        #expect(shown[1].eyebrow == "CC-7" && shown[1].lines == ["Item removed"] && shown[1].place == task("CC-7"))
        #expect(shown[1].voiceOver == "CC-7: decide later (start and renew wait). Item removed. Opens CC-7")
        #expect(shown[3].eyebrow == "CC-9" && shown[3].lines == ["Item changed"] && shown[3].place == task("CC-9"))
        // The first revision touched nothing, and says nothing of it.
        #expect(shown[4].lines == ["owner@example.com · 24\(s)days ago"])
    }

    @Test func everyRowThatNamesATaskOpensThatTasksPageAndNoOtherRowOpensAnything() throws {
        for name in ["content", "long", "draft", "closed"] {
            let page = try screen(name)
            for section in page.sections {
                for row in rows(section) {
                    if let place = row.place {
                        guard case .task(let on, let id) = place else {
                            Issue.record("\(name) \(section.id) \(row.id) opens \(place)")
                            continue
                        }
                        #expect(on == board, "\(name) \(row.id)")
                        // The task it opens is the one the row names.
                        #expect(row.eyebrow?.contains(id) == true || row.title.contains(id), "\(name) \(row.id): \(row.eyebrow ?? "") opens \(id)")
                        #expect(row.voiceOver.contains(id), "\(name) \(row.id): \(row.voiceOver)")
                    } else {
                        // A row with no place names no task of its own: an item, an exit
                        // criterion, a line of not yet, a decided proposal, a revision.
                        let named = ["holds", "unplanned"].contains(section.id) || row.isIndented && section.id.hasPrefix("phase")
                        #expect(!named || row.id.hasSuffix("-more"), "\(name) \(section.id) \(row.id) opens nothing")
                    }
                }
            }
        }
    }

    @Test func everyRowSaysSomethingToVoiceOverAndEveryPartHasATitle() throws {
        for name in PageFixtures.names(.plan) {
            let page = try screen(name)
            for section in page.sections {
                #expect(!section.title.isEmpty, "\(name) \(section.id)")
                for row in rows(section) {
                    #expect(!row.voiceOver.isEmpty, "\(name) \(row.id)")
                    // VoiceOver reads the row's title, whatever else it says: a revision's 'r3' as 'Revision 3'.
                    let title = row.id == "rev-\(row.title.dropFirst())" ? "Revision \(row.title.dropFirst())" : row.title
                    #expect(row.voiceOver.lowercased().contains(title.lowercased()), "\(name) \(row.id): \(row.voiceOver)")
                    #expect(!row.voiceOver.contains(".."), "\(name) \(row.id): \(row.voiceOver)")
                }
            }
        }
    }

    // MARK: A draft

    @Test func aDraftSaysWhatADraftIsAndWhichWorkNoPersonHasConfirmed() throws {
        let page = try screen("draft")
        #expect(page.chips.map(\.text) == ["Draft"])
        #expect(page.sections.map(\.title) == ["Details", "Goal", "Not in this plan", "Phase 1 — The plan page", "Phase 2 — The history", "Unplanned work", "Changes"])
        let details = try section(page, "details")
        #expect(
            texts(details) == [
                "This plan is a draft: an agent made it, and a draft changes nothing until a person activates it. Activating it also confirms the work it already puts on its items, as this page shows them."
            ])
        let phase = rows(try section(page, "phase-page"))
        let work = phase.filter(\.isIndented)
        #expect(work.map(\.eyebrow) == ["CC-30", "CC-21"])
        #expect(work.map(\.lines) == [["Not confirmed by a person"], ["Not confirmed by a person"]])
        #expect(work[0].voiceOver == "CC-30, The plan page, complete, In Progress, not confirmed by a person")
        #expect(phase.filter { $0.mark != nil }.map(\.mark) == [.open, .open])
        // An unfiled item says no why, as the console hides it.
        let history = rows(try section(page, "phase-history"))
        #expect(history.map(\.chip?.text) == ["Unfiled", "Unfiled"] && history.allSatisfy(\.lines.isEmpty))
        #expect(texts(try section(page, "phase-history")) == ["Exit criteria", "No exit criteria: the phase is complete once its items are proved."])
        // Nothing waits on a person in a draft: no holds, no proposals, and no part saying so.
        #expect(page.sections.allSatisfy { !["holds", "proposals", "decided", "summary"].contains($0.id) })
        let changes = rows(try section(page, "changes"))
        #expect(changes.map(\.title) == ["r2", "r1"])
        #expect(changes[0].lines == ["machine:mac-mini · 30\(s)min ago", "A closed plan's outcome is its own item.", "No task was touched."])
    }

    @Test func aPlanJustMadeSaysWhatEachEmptyPartHolds() throws {
        let page = try screen("empty")
        #expect(page.sections.map(\.title) == ["Details", "Phases", "Unplanned work", "Changes"])
        #expect(texts(try section(page, "unplanned")) == ["No unplanned work: every task in the plan is on an item."])
        // Its first revision touched nothing, and says nothing of it.
        #expect(rows(try section(page, "changes")).map(\.lines) == [["machine:mac-mini · 1\(s)h ago"]])
    }

    @Test func anActivePlanWithNothingWaitingSaysSo() throws {
        var plan = PageFixtures.plan(named: "content")
        plan.holds = .init(rows: [])
        plan.proposals = .init(rows: [])
        plan.revisions = .init(rows: [])
        let sections = try screen(of: plan).sections
        let byId = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0) })
        #expect(byId["holds"]?.blocks == [.empty("No task is on hold.")] && byId["holds"]?.count == nil)
        #expect(byId["proposals"]?.blocks == [.empty("No proposal waits on a person.")])
        #expect(byId["changes"]?.blocks == [.empty("The board sent no revisions of this plan.")])
    }

    // MARK: A closed plan

    @Test func aClosedPlanShowsItsOutcomeAndTheSummaryThePersonWrote() throws {
        let page = try screen("closed")
        #expect(page.chips.map(\.text) == ["Closed · Achieved"])
        #expect(page.sections.map(\.title) == ["Details", "Goal", "Closing summary", "Phase 1 — The gate", "Unplanned work", "Decided proposals", "Changes"])
        let summary = try section(page, "summary")
        #expect(summary.blocks == [.text("Shipped to the first two boards.\nThe grant's renewal moved to P-3, with the decisions.")])
        #expect(summary.isProse)
        let phase = rows(try section(page, "phase-gate"))
        #expect(phase.filter { !$0.isIndented && $0.mark == nil }.map(\.chip?.text) == ["Proved", "Declared"])
        #expect(phase.filter { $0.mark != nil }.map(\.lines) == [["Checked by owner@example.com · 26\(s)days ago"]])
        let changes = rows(try section(page, "changes"))
        #expect(changes.map(\.title) == ["r2", "Keep it, as unplanned work", "r1"])
        #expect(changes[1].place == task("CC-6"))
        // A closed plan shows no holds or proposals when none are left.
        #expect(page.sections.allSatisfy { !["holds", "proposals"].contains($0.id) })
    }

    @Test func aClosedPlanWithNoSummarySaysNoneWasWritten() throws {
        var plan = PageFixtures.plan(named: "closed")
        plan.summary = nil
        let summary = try screen(of: plan).sections.first { $0.id == "summary" }
        #expect(summary?.blocks == [.empty("No summary was written as the plan closed.")])
    }

    // MARK: Long

    @Test func aLongPlanSaysWhatEachPartLeftOut() throws {
        let page = try screen("long")
        #expect(page.sections.map(\.id).filter { !$0.hasPrefix("phase-") } == ["details", "goal", "not-yet", "holds", "proposals", "unplanned", "decided", "changes"])
        #expect(try texts(section(page, "not-yet")) == ["4 more not listed here"])
        #expect(try section(page, "holds").count == "15" && texts(section(page, "holds")).last == "3 more not listed here")
        #expect(try section(page, "proposals").count == "15" && texts(section(page, "proposals")) == ["5 more not listed here"])
        #expect(try section(page, "decided").count == "15")
        let changes = try section(page, "changes")
        #expect(changes.count == "10" && texts(changes) == ["2 older revisions not listed here"])
        #expect(rows(changes).contains { $0.title == "4 more tasks touched" && $0.isIndented })
        #expect(rows(changes).filter { !$0.isIndented }.count == 8)
        // Every consequence a change can have is worded, as the console words it.
        let consequences = Set(rows(changes).filter { $0.isIndented && $0.place != nil }.map(\.title))
        #expect(consequences.count == PageView.Impact.Consequence.allCases.count, "\(consequences)")
        #expect(rows(changes).contains { $0.lines.contains("To #P-1#31") || $0.lines.contains { $0.hasPrefix("To #") } })
        #expect(rows(changes).contains { $0.lines.contains { $0.hasSuffix(" filed") } })
        let first = try section(page, "phase-phase-1")
        #expect(texts(first).contains("3 more not listed here"))
        let last = try section(page, "phase-phase-5")
        #expect(texts(last).contains("6 more exit criteria not listed here"))
        // A task an import put on an item, which no person confirmed, says so.
        #expect(rows(first).contains { $0.lines == ["Not confirmed by a person"] })
    }

    @Test func eachConsequenceAndEachKindOfProposalIsWordedAsTheConsoleWordsIt() throws {
        let page = try screen("long")
        let touched = Set(rows(try section(page, "changes")).filter { $0.isIndented && $0.place != nil }.map(\.title))
        #expect(
            touched == [
                "Cancel it", "Keep it, as unplanned work", "Move it to another item", "Keep it, against the new text",
                "Keep it on the old text — stale, not proof of the new one", "It already satisfies the new text",
                "File a task for the difference", "Decide later (start and renew wait)",
            ])
        let proposals = rows(try section(page, "proposals"))
        #expect(Set(proposals.map(\.title)) == ["Done differently", "Done beyond the ask", "Note"])
        // Each line of a proposal is a line of its row, its list marker dropped.
        #expect(proposals.allSatisfy { $0.lines.count == 3 && $0.lines.allSatisfy { !$0.hasPrefix("- ") } })
    }

    @Test func aProposalWithNoTaskSaysWhoMadeItAndOpensNothing() throws {
        var plan = PageFixtures.plan(named: "content")
        plan.proposals = .init(rows: [.init(n: 9, kind: .note, text: "- Rename the phase.\n\n  * Keep its items.", author: "owner@example.com")])
        let row = rows(try section(try screen(of: plan), "proposals")).first
        #expect(row?.eyebrow == "#9 · owner@example.com" && row?.title == "Note" && row?.place == nil)
        #expect(row?.lines == ["Rename the phase.", "Keep its items."])
        #expect(row?.voiceOver == "Proposal 9, note, from owner@example.com: Rename the phase. Keep its items.")
    }
}
