import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// A plan's writes in the app (CC-39): the steps each page offers as the plan's state allows,
/// each through the one confirmation; the forms, which send what the person wrote; the editor,
/// which shows what a change does before anything is sent; a person's step without a person
/// signed in, which says so and sends nothing; and the board's refusal, word for word.
@Suite @MainActor struct PlanWriteTests {
    typealias Authenticator = WriteConfirmationTests.Authenticator
    typealias Sender = WriteConfirmationTests.Sender

    static let context = StudioFixtures.model(StudioState()).context
    let board = StudioFixtures.ccApp

    /// The plan reader's stand-in: it answers what the test gives it, and records each call.
    final class Reader: PlanReading, @unchecked Sendable {
        private let lock = NSLock()
        private var bodies: [String] = []
        private var previews: [(BoardPreview.Action, BoardPreview.Fields)] = []
        let read: PlanBodyRead.Answer
        let answer: BoardPreview.Answer

        init(read: PlanBodyRead.Answer, answer: BoardPreview.Answer) {
            self.read = read
            self.answer = answer
        }

        var asked: [String] { lock.withLock { bodies } }
        var previewed: [(BoardPreview.Action, BoardPreview.Fields)] { lock.withLock { previews } }

        func body(board: BoardName, plan: String) async -> PlanBodyRead.Answer {
            lock.withLock { bodies.append(plan) }
            return read
        }

        func preview(board: BoardName, action: BoardPreview.Action, fields: BoardPreview.Fields) async -> BoardPreview.Answer {
            lock.withLock { previews.append((action, fields)) }
            return answer
        }
    }

    /// What a form or the editor proposed to the confirmation, and the callback that tells it how it ended.
    @MainActor final class Proposals {
        var writes: [ProposedWrite] = []
        var closed: [@MainActor (WriteOutcome?) -> Void] = []

        func propose(_ write: ProposedWrite, _ ended: @escaping @MainActor (WriteOutcome?) -> Void) -> Bool {
            writes.append(write)
            closed.append(ended)
            return true
        }
    }

    func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
            await Task.yield()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func page(_ kind: PageFixtures.Kind, _ name: String) throws -> PageScreen {
        try #require(StudioPresenter.screen(PageFixtures.state(kind, name), appearance: .system, context: Self.context).page)
    }

    // MARK: The steps a page offers

    @Test func eachPlanPageOffersTheStepsItsStateAllowsAndAClosedPlanNone() throws {
        let active = try #require(try page(.plan, "content").plan)
        #expect(active.steps.map(\.text) == ["Change the plan…", "Close…", "Propose a change…", "Link a task…"])
        #expect(active.steps.map(\.isPerson) == [true, true, false, false])
        #expect(active.steps.filter(\.isPrimary).map(\.text) == ["Change the plan…"])
        let draft = try #require(try page(.plan, "draft").plan)
        #expect(draft.steps.map(\.text) == ["Activate…", "Change the plan…", "Propose a change…", "Link a task…"])
        #expect(draft.steps.map(\.isPerson) == [true, false, false, false])
        guard case .confirm(let activate) = draft.steps[0].step, case .plan(let write) = activate.kind else {
            Issue.record("Activate is not a write: \(draft.steps[0].step)")
            return
        }
        #expect(write.fields == .activate(PlanActivate(plan: "P-1", baseRev: 2)))
        #expect(try page(.plan, "closed").plan == nil)
        // The plans' page: a new plan from Markdown, a draft made with the machine key.
        let plans = try #require(try page(.plans, "content").plan)
        #expect(plans.steps.map(\.text) == ["New plan from Markdown…"])
        #expect(plans.steps[0].step == .form(.newPlan(StudioFixtures.commitcycle)))
        #expect(plans.note == nil)
        // Every other page: none.
        for kind in [PageFixtures.Kind.task, .requests, .zones] {
            #expect(try page(kind, "content").plan == nil, "\(kind)")
        }
    }

    @Test func aPersonsStepsSayOnceThatThePersonSignsInFirst() throws {
        let active = try #require(try page(.plan, "content").plan)
        #expect(active.note?.hasPrefix("Sign in to activate or close a plan") == true)
        #expect(active.note?.contains("\(AccountPresenter.menuSignIn) in CC's menu") == true)
        let read = PageFixtures.state(.plan, "content").read(PageFixtures.place(.plan))
        // Signed in (CC-37) as a member of the board's organization: the steps, and no note.
        let signedIn = try #require(PlanStepsPresenter.controls(PageFixtures.place(.plan), facts: read, signedIn: WriteFixtures.person, running: true))
        #expect(signedIn.note == nil)
        #expect(signedIn.steps == active.steps)
        // The page's state hands it the person: StudioState.signedIn.
        var state = PageFixtures.state(.plan, "content")
        state.signedIn = WriteFixtures.person
        #expect(try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page?.plan).note == nil)
        // Signed in as somebody who is not a member of it: the page says who, and how to sign in again.
        var outsider = WriteFixtures.person
        outsider.memberships = [.init(organization: "acme", isOwner: true)]
        let other = try #require(PlanStepsPresenter.controls(PageFixtures.place(.plan), facts: read, signedIn: outsider, running: true))
        #expect(other.note?.hasPrefix("You are signed in as owner@example.com, who is not a member of pow as of that sign-in") == true)
        #expect(other.note?.contains(AccountPresenter.menuSignedIn("owner@example.com")) == true)
        // Nothing goes while the core is not running: it sends every write.
        #expect(PlanStepsPresenter.controls(PageFixtures.place(.plan), facts: read, signedIn: WriteFixtures.person, running: false) == nil)
    }

    @Test func eachRowStepSitsOnARowOfThePageAndEachRowThatNamesATaskStillOpensIt() throws {
        let page = try page(.plan, "content")
        let controls = try #require(page.plan)
        var rows: [String: PageRow] = [:]
        for section in page.sections {
            for block in section.blocks {
                if case .rows(let list) = block {
                    for row in list { rows[PlanControls.key(section: section.id, row: row.id)] = row }
                }
            }
        }
        #expect(Set(controls.rows.keys).isSubset(of: Set(rows.keys)), "\(Set(controls.rows.keys).subtracting(rows.keys))")
        #expect(controls.steps(section: "holds", row: "hold-CC-7").map(\.text) == ["Keep as unplanned", "Move…", "Take out of the plan"])
        #expect(controls.steps(section: "proposals", row: "proposal-4").map(\.text) == ["Accept as is", "Reject…"])
        #expect(controls.steps(section: "phase-studio", row: "11-CC-9").map(\.text) == ["Already satisfies it"])
        #expect(controls.steps(section: "phase-studio", row: "studio-exit-0").map(\.text) == ["Uncheck…"])
        #expect(controls.steps(section: "phase-studio", row: "studio-exit-1").map(\.text) == ["Check…"])
        #expect(controls.steps(section: "unplanned", row: "unplanned-CC-19").map(\.text) == ["Move…", "Take out of the plan"])
        // Work still under way is moved with the machine key; a hold is a person's to settle.
        #expect(controls.steps(section: "unplanned", row: "unplanned-CC-19").map(\.isPerson) == [false, false])
        #expect(controls.steps(section: "holds", row: "hold-CC-7").map(\.isPerson) == [true, true, true])
        // Every row that names a task opens that task's page in the app, steps or none.
        for (key, row) in rows {
            guard let id = row.eyebrow, id.wholeMatch(of: /CC-[0-9]+/) != nil else { continue }
            #expect(row.place == .task(board, id), "\(key)")
        }
        // An exit criterion is checked by the board's hash of its text.
        guard case .confirm(let check) = controls.steps(section: "phase-studio", row: "studio-exit-1")[0].step, case .plan(let write) = check.kind
        else {
            Issue.record("Check… is not a write")
            return
        }
        #expect(write.fields == .exit(PlanExit(plan: "P-1", phase: "studio", hash: "207438e12ed2bc5603321594840e253d", checked: true)))
        #expect(write.detail == "VoiceOver reads every row of every page")
    }

    // MARK: The confirmation

    @Test func aPersonsStepWithNobodySignedInSaysSoAndSendsNothing() async throws {
        let authenticator = Authenticator()
        let sender = Sender()
        let write = try #require(PlanWriteFixtures.sheet(named: "plan-activate-sign-in")?.write)
        #expect(write.decider == .pairedMac)
        let confirmation = WriteConfirmation(write, recorder: nil, authenticator: authenticator, sender: sender)
        #expect(confirmation.state == .signIn)
        let sheet = confirmation.screen
        #expect(sheet.confirm == nil)
        #expect(sheet.cancel == "Close")
        #expect(sheet.status?.text == "Sign in to activate P-2. Nothing was sent.")
        confirmation.confirm()
        try await Task.sleep(for: .milliseconds(50))
        #expect(authenticator.asked.isEmpty)
        #expect(sender.sent.isEmpty)
        var closed = 0
        confirmation.onClose = { outcome in
            #expect(outcome == nil)
            closed += 1
        }
        confirmation.cancel()
        #expect(closed == 1)
        #expect(sender.sent.isEmpty)
    }

    @Test func aRefusedActivationShowsTheBoardsWordsWholeAndWasSentOnce() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.refused(http: 409, message: PlanWriteFixtures.activationRefusal))
        let write = try #require(PlanWriteFixtures.sheet(named: "plan-activate")?.write)
        #expect(write.decider == .person(email: "owner@example.com", ownsOrganization: true))
        let confirmation = WriteConfirmation(write, recorder: "owner@example.com", authenticator: authenticator, sender: sender)
        #expect(confirmation.state == .ready(note: nil))
        #expect(confirmation.screen.confirm == "Activate")
        #expect(confirmation.screen.title == "Activate P-2?")
        #expect(confirmation.screen.facts.first { $0.label == "Recorded as" }?.value == "owner@example.com, signed in on this Mac: you, with your own session, never this Mac's key")
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["activate P-2 on pow/cc-app as owner@example.com"])
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(sender.sent.count == 1)
        #expect(sender.sent.first?.params == .plan(board: "pow/cc-app", .activate(PlanActivate(plan: "P-2", baseRev: 2))))
        let sheet = confirmation.screen
        #expect(sheet.status?.text == "pow/cc-app refused it, in its words:")
        #expect(sheet.status?.detail == PlanWriteFixtures.activationRefusal)
        #expect(sheet.confirm == nil)
        // A second press sends nothing more.
        confirmation.confirm()
        #expect(sender.sent.count == 1)
    }

    @Test func theDeskGivesAPersonsStepToThePersonSignedInForTheBoardAndAMachineWriteToNobody() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.refused(http: 401, message: "That session is not valid any more. Sign in again."))
        let studio = StudioFixtures.model(PageFixtures.state(.plan, "content"))
        let writes = WriteDesk(authenticator: authenticator, sender: sender, studio: studio)
        var ended: [String] = []
        studio.onSessionEnded = { ended.append($0) }
        let activate = ProposedWrite(board: StudioFixtures.commitcycle, plan: PlanWrite(.activate(PlanActivate(plan: "P-1", baseRev: 3)), planTitle: "P"))
        // Nobody signed in: the sheet says to sign in.
        #expect(writes.signedIn(StudioFixtures.commitcycle) == false)
        let alone = try #require(writes.propose(activate))
        #expect(alone.state == .signIn && alone.write.decider == .pairedMac)
        alone.cancel()
        // The person signed in, a member of pow: the step is theirs, and the sheet names them.
        studio.signedIn(WriteFixtures.person)
        #expect(writes.signedIn(StudioFixtures.commitcycle))
        let theirs = try #require(writes.propose(activate))
        #expect(theirs.write.decider == .person(email: "owner@example.com", ownsOrganization: true))
        #expect(theirs.recorder == "owner@example.com")
        #expect(theirs.state == .ready(note: nil))
        theirs.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { theirs.state.isOver }
        // The board no longer takes the session: the sheet says so, and the Studio is told.
        #expect(theirs.screen.status?.text == "pow/commitcycle no longer takes the session of owner@example.com on this Mac: sign in again to activate P-1.")
        #expect(ended == ["That session is not valid any more. Sign in again."])
        theirs.cancel()
        // A machine write stays the paired Mac's, signed in or not.
        let propose = ProposedWrite(board: StudioFixtures.commitcycle, plan: PlanWrite(.propose(PlanPropose(plan: "P-1", text: "B")), planTitle: "P"))
        let machine = try #require(writes.propose(propose))
        #expect(machine.write.decider == .pairedMac && machine.state == .ready(note: nil))
        machine.cancel()
        // Signed in as somebody else's member: nobody for this board.
        var outsider = WriteFixtures.person
        outsider.memberships = [.init(organization: "acme", isOwner: false)]
        studio.signedIn(outsider)
        #expect(writes.signedIn(StudioFixtures.commitcycle) == false)
        #expect(try #require(writes.propose(activate)).state == .signIn)
    }

    @Test func aPlansRefusalIsNotTheBoardsWordOnDecisions() {
        var state = PageFixtures.state(.plan, "content")
        let write = PlanWriteFixtures.sheet(named: "plan-change-person")!.write
        state.wrote(write, .refused(http: 403, message: PlanWriteFixtures.personOnly))
        #expect(state.decisions[board] == nil)
        state.wrote(write, .done(recordedBy: "owner@example.com"))
        #expect(state.decisions[board] == nil)
    }

    @Test func everyPlanSheetSaysWhatItIsAndAPersonsSaysWhoTheBoardRecords() {
        for fixture in PlanWriteFixtures.sheets {
            let sheet = fixture.screen
            #expect(sheet.facts.count >= 3, "\(fixture.name)")
            #expect(sheet.facts.first?.label == "Board", "\(fixture.name)")
            let recorded = sheet.facts.first { $0.label == "Recorded as" }?.value ?? ""
            #expect(recorded.contains("signed in") == fixture.write.isPerson, "\(fixture.name): \(recorded)")
            let over: [WriteConfirmationState] = [.signIn, .done(recordedBy: nil), .refused(http: 0, message: ""), .failed(message: "", sent: false)]
            #expect((sheet.confirm == nil) == over.contains(fixture.state.kindForTests), "\(fixture.name)")
        }
        let done = PlanWriteFixtures.sheet(named: "plan-change-done")!.screen
        #expect(done.status?.text == "pow/cc-app changed P-1: it is at r4.")
        #expect(done.status?.tone == .warning)
        #expect(done.status?.detail?.contains("CC-21: CC-21 is Done: a finished task is not canceled") == true)
        let change = PlanWriteFixtures.sheet(named: "plan-change-person")!.screen
        #expect(change.facts.first { $0.label == "Recorded as" }?.value == "owner@example.com, signed in on this Mac: you, with your own session, never this Mac's key")
        #expect(change.lede.contains("as owner@example.com, with your own session"))
        // The board no longer takes the person's session (CC-37): the sheet says so, not "refused".
        let ended = PlanWriteFixtures.sheet(named: "plan-activate-session-ended")!.screen
        #expect(ended.status?.text == "pow/cc-app no longer takes the session of owner@example.com on this Mac: sign in again to activate P-2.")
        #expect(ended.confirm == nil)
        #expect(change.facts.first { $0.label == "Your choices" }?.value == "CC-7: Decide later (start and renew wait)\nCC-21: Move it to another item, to #10")
    }

    // MARK: The forms

    @Test func aNewPlanSendsTheMarkdownAsWrittenAndOpensItsPageOnceDone() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.done(recordedBy: "owner@example.com", made: WriteMade(plan: "P-3", rev: 1)))
        let studio = StudioFixtures.model(PageFixtures.state(.plans, "content"))
        let writes = WriteDesk(authenticator: authenticator, sender: sender, studio: studio)
        let desk = PlanDesk(writes: writes, reader: nil, studio: studio)
        desk.perform(.form(.newPlan(StudioFixtures.commitcycle)))
        let form = try #require(desk.current as? PlanForm)
        #expect(form.screen.title == "New plan from Markdown")
        #expect(form.screen.primary?.isEnabled == false)
        let markdown = "  # A plan\n\n## One\n- An item  \n"
        form.set("markdown", to: markdown)
        #expect(form.screen.primary?.isEnabled == true)
        // Another step waits while the form is open.
        desk.perform(.form(.newPlan(StudioFixtures.commitcycle)))
        #expect(desk.current === form)
        form.perform(.submit)
        let confirmation = try #require(writes.current)
        #expect(confirmation.write.params == .plan(board: "pow/commitcycle", .create(PlanCreate(markdown: markdown))))
        #expect(form.screen.isBusy)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(confirmation.screen.status?.text == "pow/commitcycle made the draft P-3.")
        confirmation.cancel()
        #expect(desk.current == nil)
        #expect(studio.state.page == .plan(StudioFixtures.commitcycle, "P-3"))
        #expect(sender.sent.count == 1)
    }

    @Test func aRefusedFormStaysWithWhatThePersonTypedAndTheBoardsWords() throws {
        let proposals = Proposals()
        let form = PlanForm(.newPlan(board), signedIn: false, propose: proposals.propose)
        form.set("markdown", to: "Some notes, with no phases")
        form.perform(.submit)
        #expect(proposals.writes.count == 1)
        let refusal = "no items found: a plan needs \"## Phase\" headings with \"- item\" bullets under them, or a docs/fases task table"
        proposals.closed[0](.refused(http: 422, message: refusal))
        #expect(form.screen.status?.detail == refusal)
        #expect(form.values["markdown"] == "Some notes, with no phases")
        #expect(form.screen.primary?.isEnabled == true)
        // Cancelled at the confirmation: the form stays too, and says nothing of it.
        form.perform(.submit)
        proposals.closed[1](nil)
        #expect(form.screen.status == nil)
    }

    @Test func aFormChecksTheBoardsLimitsAndCutsNothing() throws {
        let proposals = Proposals()
        let form = PlanForm(.newPlan(board), signedIn: false, propose: proposals.propose)
        let title = String(repeating: "a", count: PlanLimits.title + 1)
        form.set("title", to: title)
        form.set("markdown", to: "# A\n## B\n- C")
        let field = try #require(form.screen.groups[0].fields.first { $0.id == "title" })
        #expect(field.error == "The title is 201 characters: the board takes 200 at most. CC cuts nothing you wrote.")
        #expect(field.value == title)
        #expect(form.screen.primary?.isEnabled == false)
        form.perform(.submit)
        #expect(proposals.writes.isEmpty)
        // An empty title is the board's to take from the Markdown's first heading.
        form.set("title", to: "   ")
        form.perform(.submit)
        #expect(proposals.writes.first?.params == .plan(board: "pow/cc-app", .create(PlanCreate(markdown: "# A\n## B\n- C"))))
    }

    @Test func aPersonsFormWithNobodySignedInProposesNothing() throws {
        let proposals = Proposals()
        let form = PlanForm(.close(board, plan: "P-1", title: "A plan"), signedIn: false, propose: proposals.propose)
        #expect(form.screen.status?.text == "Sign in to close P-1. Nothing is sent from this form until then.")
        #expect(form.screen.primary?.isEnabled == false)
        form.perform(.submit)
        #expect(proposals.writes.isEmpty)
        let signedIn = PlanForm(.close(board, plan: "P-1", title: "A plan"), signedIn: true, propose: proposals.propose)
        signedIn.set("outcome", to: "abandoned")
        signedIn.set("summary", to: "  The decisions came first.  ")
        signedIn.perform(.submit)
        #expect(
            proposals.writes.first?.params
                == .plan(board: "pow/cc-app", .close(PlanClose(plan: "P-1", outcome: .abandoned, summary: "  The decisions came first.  "))))
    }

    @Test func aLinkNamesATaskByItsIdAndAnItemOrThePlan() throws {
        let proposals = Proposals()
        let form = PlanForm(.link(board, plan: "P-1", title: "A plan", items: PlanWriteFixtures.items), signedIn: false, propose: proposals.propose)
        form.set("task", to: "not a task")
        #expect(form.screen.groups[0].fields[0].error == "A task's id reads like CC-12.")
        #expect(form.screen.primary?.isEnabled == false)
        form.set("task", to: " cc-19 ")
        form.perform(.submit)
        #expect(proposals.writes.last?.params == .plan(board: "pow/cc-app", .link(PlanLink(task: "CC-19", plan: "P-1"))))
        proposals.closed.last?(nil)
        form.set("item", to: "12")
        form.perform(.submit)
        #expect(proposals.writes.last?.params == .plan(board: "pow/cc-app", .link(PlanLink(task: "CC-19", plan: "P-1", item: "12"))))
        guard case .plan(let write) = proposals.writes.last?.kind else { return }
        #expect(write.detail == "Every click opens inside the app")
    }

    @Test func aRejectionNeedsWhyAndAMoveOfAHoldIsAPersons() throws {
        let proposals = Proposals()
        let reject = PlanForm(.reject(board, plan: "P-1", title: "A plan", proposal: 4, text: "The sidebar…"), signedIn: true, propose: proposals.propose)
        #expect(reject.screen.primary?.isEnabled == false)
        reject.set("reason", to: "The order the boards were paired in stays.")
        reject.perform(.submit)
        #expect(
            proposals.writes.last?.params
                == .plan(board: "pow/cc-app", .decide(PlanDecide(plan: "P-1", proposal: 4, decision: .reject, reason: "The order the boards were paired in stays."))))
        let move = PlanForm(
            .move(board, plan: "P-1", title: "A plan", task: "CC-7", taskTitle: "Notifications", items: PlanWriteFixtures.items, person: true), signedIn: true,
            propose: proposals.propose)
        move.set("item", to: "11")
        move.perform(.submit)
        #expect(proposals.writes.last?.params == .plan(board: "pow/cc-app", .linkPerson(PlanLink(task: "CC-7", plan: "P-1", item: "11"))))
    }

    // MARK: The editor

    @Test func aDraftsChangeShowsWhatItDoesBeforeAnythingIsSentThenSendsWhatThePersonTyped() async throws {
        let draftPreview = BoardPreview.Answer(
            board: "pow/cc-app", action: .planChange, status: .preview, rev: 2,
            changes: PageView.Rows(rows: [BoardPreview.Change(what: .itemChanged, key: "1", before: "Exit criteria and who checked them", after: "Exit criteria, and who checked each")]),
            impact: PageView.Rows(rows: []))
        let reader = Reader(read: PlanWriteFixtures.draftRead, answer: draftPreview)
        let proposals = Proposals()
        let editor = PlanEditor(board: board, plan: "P-2", title: "The plan page", signedIn: false, reader: reader, propose: proposals.propose)
        editor.start()
        try await until { editor.stage == .editing }
        #expect(reader.asked == ["P-2"])
        #expect(editor.draft.body == PlanWriteFixtures.draftBody)
        #expect(editor.screen.primary?.text == "Review and apply")
        editor.set("phase.0.item.0", to: "Exit criteria, and who checked each")
        editor.set("note", to: "Each criterion names who checked it.")
        editor.perform(.review)
        try await until {
            if case .preview = editor.stage { return true }
            return false
        }
        #expect(reader.previewed.count == 1)
        #expect(reader.previewed.first?.0 == .planChange)
        #expect(reader.previewed.first?.1.baseRev == 2)
        #expect(reader.previewed.first?.1.body.phases[0].items[0] == PlanBody.Item(key: "1", text: "Exit criteria, and who checked each"))
        let screen = editor.screen
        #expect(screen.primary?.text == "Apply r3")
        #expect(screen.secondary.map(\.text) == ["Back to editing"])
        #expect(screen.groups.first?.lines == ["Changed #1 Exit criteria and who checked them → Exit criteria, and who checked each"])
        #expect(screen.groups.last?.lines == ["No task is touched."])
        // Nothing was proposed before Apply.
        #expect(proposals.writes.isEmpty)
        editor.perform(.apply)
        let write = try #require(proposals.writes.first)
        guard case .plan(let plan) = write.kind, case .change(let change) = plan.fields else {
            Issue.record("not a draft's change: \(write.kind)")
            return
        }
        #expect(change.baseRev == 2 && change.note == "Each criterion names who checked it." && change.decisions == nil)
        #expect(plan.preview == ["Changed #1 Exit criteria and who checked them → Exit criteria, and who checked each"])
        // The board refused it: back to the fields, with its words.
        proposals.closed[0](.refused(http: 409, message: "P-2 moved to r3 since r2; your change is not applied."))
        #expect(editor.stage == .editing)
        #expect(editor.screen.status?.detail == "P-2 moved to r3 since r2; your change is not applied.")
        #expect(editor.draft.phases[0].items[0].text == "Exit criteria, and who checked each")
    }

    @Test func anActivePlansChangeIsAPersonsAndCarriesTheirChoiceForEachTaskItTouches() async throws {
        let preview = PlanWriteFixtures.activePreview
        let reader = Reader(read: PlanWriteFixtures.activeRead, answer: preview)
        let proposals = Proposals()
        // Nobody signed in: the editor reads, and asks the board nothing.
        let signedOut = PlanEditor(board: board, plan: "P-1", title: "P", signedIn: false, reader: reader, propose: proposals.propose)
        signedOut.hold(PlanWriteFixtures.activeRead)
        #expect(signedOut.isPerson)
        #expect(signedOut.screen.status?.text == "Sign in to change P-1. Nothing is sent from the editor until then.")
        #expect(signedOut.screen.primary?.isEnabled == false)
        signedOut.perform(.review)
        try await Task.sleep(for: .milliseconds(50))
        #expect(reader.previewed.isEmpty)

        let editor = PlanEditor(board: board, plan: "P-1", title: "P", signedIn: true, reader: reader, propose: proposals.propose)
        editor.hold(PlanWriteFixtures.activeRead)
        editor.perform(.review)
        try await until {
            if case .preview = editor.stage { return true }
            return false
        }
        #expect(reader.previewed.first?.0 == .planChangePerson)
        #expect(editor.choices["CC-7"] == PlanDecision(task: "CC-7", consequence: .deferred))
        #expect(editor.choices["CC-21"] == PlanDecision(task: "CC-21", consequence: .rebind))
        let impact = try #require(editor.screen.groups.last)
        #expect(impact.fields.map(\.id) == ["impact.CC-7.do", "impact.CC-21.do"])
        guard case .choice(let choices) = impact.fields[0].kind else { return }
        #expect(choices.map(\.text) == ["Cancel it", "Keep it, as unplanned work", "Move it to another item", "Decide later (start and renew wait) (default)"])
        // A move goes to an item the plan keeps: the first, until the person picks another.
        editor.set("impact.CC-7.do", to: "move")
        #expect(editor.choices["CC-7"] == PlanDecision(task: "CC-7", consequence: .move, to: "10"))
        #expect(editor.screen.groups.last?.fields.map(\.id) == ["impact.CC-7.do", "impact.CC-7.to", "impact.CC-21.do"])
        editor.set("impact.CC-7.to", to: "12")
        #expect(editor.screen.primary?.text == "Apply r4")
        editor.perform(.apply)
        guard case .plan(let plan) = proposals.writes.first?.kind, case .changePerson(let change) = plan.fields else {
            Issue.record("not a person's change")
            return
        }
        #expect(change.decisions == [PlanDecision(task: "CC-7", consequence: .move, to: "12"), PlanDecision(task: "CC-21", consequence: .rebind)])
        // Cancelled at the confirmation: back to what the change does, the choices kept.
        proposals.closed[0](nil)
        #expect(editor.choices["CC-7"]?.to == "12")
        if case .preview = editor.stage {} else { Issue.record("not back at the preview: \(editor.stage)") }
    }

    @Test func aClosedPlanOrOneTheAppCannotChangeAsItIsIsNotEdited() {
        let editor = PlanEditor(board: board, plan: "P-9", title: "P", signedIn: true, reader: HeldReader(), propose: { _, _ in false })
        editor.hold(PlanBodyRead.Answer(board: "pow/cc-app", plan: "P-9", status: .content, rev: 2, state: .closed, title: "P", body: PlanBody(phases: [])))
        #expect(editor.stage == .unreadable("P-9 is closed: a closed plan is history and does not change."))
        #expect(editor.screen.primary?.text == "Read again")
        let refused = PlanWriteFixtures.editor(named: "editor-unreadable")!.model()
        #expect(refused.screen.status?.detail == "P-2 holds text this app cannot change as it is. Change it in the console.")
    }

    @Test func theEditorChecksEveryFieldAgainstTheBoardsLimitsBeforeItAsks() async throws {
        let reader = Reader(read: PlanWriteFixtures.draftRead, answer: BoardPreview.Answer(board: "pow/cc-app", action: .planChange, status: .unchanged))
        let editor = PlanEditor(board: board, plan: "P-2", title: "P", signedIn: false, reader: reader, propose: { _, _ in false })
        editor.hold(PlanWriteFixtures.draftRead)
        editor.perform(.addItem(phase: 1))
        // A new item says nothing until Review is pressed.
        #expect(editor.screen.groups[2].fields.first { $0.id == "phase.1.item.2" }?.error == nil)
        editor.perform(.review)
        #expect(editor.screen.groups[2].fields.first { $0.id == "phase.1.item.2" }?.error == "The item needs words.")
        #expect(reader.previewed.isEmpty)
        editor.perform(.removeItem(phase: 1, item: 2))
        editor.perform(.review)
        try await until { editor.stage == .editing && editor.status != nil }
        #expect(editor.screen.status?.text == "P-2 already reads like this: there is nothing to apply.")
        // Moving an item past the top of its phase takes it to the end of the phase before.
        editor.perform(.moveItem(phase: 1, item: 0, by: -1))
        #expect(editor.draft.phases[0].items.map(\.key) == ["1", "2", "3"])
        #expect(editor.draft.phases[1].items.map(\.key) == ["4"])
    }

    @Test func everyFormAndEditorFixtureHasAScreen() {
        #expect(PlanWriteFixtures.forms.count == 10)
        for fixture in PlanWriteFixtures.forms {
            let screen = fixture.model().screen
            #expect(!screen.title.isEmpty && !screen.groups.isEmpty, "\(fixture.name)")
        }
        for fixture in PlanWriteFixtures.editors {
            let screen = fixture.model().screen
            #expect(!screen.title.isEmpty, "\(fixture.name)")
        }
        #expect(PlanWriteFixtures.form(named: "new-plan-refused")!.model().screen.status?.tone == .danger)
        #expect(PlanWriteFixtures.editor(named: "editor-reading")!.model().screen.isBusy)
    }
}

/// A reader that is never asked.
struct HeldReader: PlanReading {
    func body(board: BoardName, plan: String) async -> PlanBodyRead.Answer {
        PlanBodyRead.Answer(board: board.description, plan: plan, status: .unreachable)
    }

    func preview(board: BoardName, action: BoardPreview.Action, fields: BoardPreview.Fields) async -> BoardPreview.Answer {
        BoardPreview.Answer(board: board.description, action: action, status: .failed, sent: false)
    }
}

extension WriteConfirmationState {
    /// Where the confirmation is, without what it holds.
    var kindForTests: WriteConfirmationState {
        switch self {
        case .ready: .ready(note: nil)
        case .done: .done(recordedBy: nil)
        case .refused: .refused(http: 0, message: "")
        case .failed: .failed(message: "", sent: false)
        default: self
        }
    }
}
