import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// New task, scoping and asking for access, from the app (CC-38): each form proposes its write
/// to CC-29's desk and sends nothing itself; it shows the board's words word for word, under
/// the field they are about; a scope sends only what a person changed; the board's draft is
/// offered as choices and never applied by itself; and the pages, the room and the menu open
/// the forms only while something could send them.
@Suite @MainActor struct TaskFormTests {
    let board = TaskFormFixtures.board

    /// The desk's stand-in: it records each proposal, and closes its sheet with `outcome`
    /// when the test says.
    @MainActor final class Desk {
        var proposed: [ProposedWrite] = []
        var closing: [@MainActor (WriteOutcome?) -> Void] = []
        var opens = true

        var propose: TaskForm.Propose {
            { [unowned self] write, closed in
                guard opens else { return false }
                proposed.append(write)
                closing.append(closed)
                return true
            }
        }

        /// The sheet of the last proposal closes, with how its write ended.
        func close(_ outcome: WriteOutcome?) {
            closing.removeLast()(outcome)
        }
    }

    /// A form of `kind`, holding the task's spec whole as the core answers it (CC-74): `spec`, or
    /// what the task's page shows.
    func form(
        _ kind: TaskFormKind, task: PageView.TaskPage? = nil, pairer: String? = nil, spec: TaskSpecRead.Answer? = nil,
        person: ProposedWrite.Decider = .pairedMac, desk: Desk
    ) -> TaskForm {
        TaskForm(
            kind,
            context: TaskForm.Context(
                task: task, zones: TaskFormFixtures.zones, pairer: pairer, spec: spec ?? task.map { TaskFormFixtures.spec(of: $0) },
                person: person),
            propose: desk.propose)
    }

    func field(_ id: TaskFormFieldID, in form: TaskForm) throws -> TaskFormField {
        try #require(form.screen.fields.first { $0.id == id })
    }

    func fields(of write: ProposedWrite?) throws -> BoardWrite.Fields {
        try #require(write?.params?.fields)
    }

    // MARK: - A new task

    @Test func aNewTaskSaysWhatItNeedsAndProposesItsTitleWithNoAddressItDoesNotKnow() throws {
        let desk = Desk()
        let form = form(.newTask(board), desk: desk)
        #expect(form.screen.title == "New task")
        #expect(form.screen.fields.map(\.label) == ["What do you need?"])
        #expect(form.screen.submit.text == "Add to Triage")
        #expect(form.screen.footer?.hasPrefix("asking as unknown: CC does not know the address") == true)
        // Empty, nothing is proposed, and the field says why in the console's words.
        form.submit()
        #expect(desk.proposed.isEmpty)
        #expect(try field(.title, in: form).error == "Say what you need in one line. Anything is better than nothing.")
        #expect(try field(.title, in: form).voiceOver == "What do you need?. Say what you need in one line. Anything is better than nothing.")
        // Typing clears it; the write carries the title and no address.
        form.edit(.title, "  The forms  ")
        #expect(try field(.title, in: form).error == nil)
        form.submit()
        #expect(try fields(of: desk.proposed.last) == .taskCreate(BoardWrite.TaskCreate(title: "The forms", requestedBy: nil)))
        #expect(form.screen.isBusy && !form.screen.submit.isEnabled)
        // While its sheet is up, the form changes nothing and proposes nothing more.
        form.edit(.title, "Another")
        form.submit()
        #expect(desk.proposed.count == 1)
    }

    @Test func aNewTaskCarriesThePairersAddressOnceTheAppKnowsIt() throws {
        let desk = Desk()
        let form = form(.newTask(board), pairer: "owner@example.com", desk: desk)
        #expect(form.screen.footer == "asking as owner@example.com: who paired this Mac with pow/commitcycle.")
        form.edit(.title, "The forms")
        form.submit()
        #expect(try fields(of: desk.proposed.last) == .taskCreate(BoardWrite.TaskCreate(title: "The forms", requestedBy: "owner@example.com")))
        let sheet = try #require(desk.proposed.last).screenSheet()
        #expect(sheet.facts.first { $0.label == "Asked by" }?.value == "owner@example.com")
    }

    @Test func theSheetOfANewTaskSaysTheBoardRecordsUnknownWithoutAnAddress() throws {
        let sheet = WriteSheetPresenter.sheet(
            ProposedWrite(board: board, task: .create(title: "The forms", requestedBy: nil)), recorder: nil, state: .ready(note: nil))
        #expect(sheet.title == "File a new task?")
        #expect(sheet.confirm == "File it")
        #expect(sheet.facts.map(\.label) == ["Board", "Action", "Title", "Asked by"])
        #expect(sheet.facts.last?.value.contains("records the task as asked by \u{201C}unknown\u{201D}") == true)
        #expect(sheet.lede == "CC sends this to pow/commitcycle once, after Touch ID or your Mac's password. Nothing is sent before.")
    }

    @Test func aDoneWriteClosesTheFormAndAFailureKeepsItWithWhatCameBack() throws {
        let desk = Desk()
        let form = form(.newTask(board), desk: desk)
        var closed: [WriteOutcome?] = []
        form.onClose = { closed.append($0) }
        form.edit(.title, "The forms")
        form.submit()
        desk.close(.failed(message: "dash.commitcycle.com did not answer within 10 s, and nothing was sent again.", sent: true))
        #expect(closed.isEmpty)
        #expect(form.screen.notice == TaskFormNotice(
            tone: .warning, text: "No answer came back that CC can read.",
            detail: ["dash.commitcycle.com did not answer within 10 s, and nothing was sent again."]))
        #expect(!form.screen.isBusy)
        // Cancelled in its sheet: the form is as it was.
        form.submit()
        desk.close(nil)
        #expect(closed.isEmpty && !form.screen.isBusy)
        form.submit()
        desk.close(.done(recordedBy: "unknown", made: WriteMade(task: "CC-1451")))
        #expect(closed == [.done(recordedBy: "unknown", made: WriteMade(task: "CC-1451"))])
    }

    @Test func anotherSheetUpSendsNothingAndSaysSo() {
        let desk = Desk()
        desk.opens = false
        let form = form(.newTask(board), desk: desk)
        form.edit(.title, "The forms")
        form.submit()
        #expect(!form.screen.isBusy)
        #expect(form.screen.notice?.text == "Another write is waiting in its sheet, so nothing was sent. Finish it first.")
    }

    // MARK: - A task filed on a plan's item

    @Test func aTaskFiledOnAnItemSendsTheItemAndATitleOnlyWhenOneIsTyped() throws {
        let desk = Desk()
        let form = form(.fileTask(board, plan: "P-3", item: "8", text: "The drawer shows each zone's owner.", stale: false), desk: desk)
        #expect(form.screen.title == "File a task")
        #expect(form.screen.eyebrow == "pow/commitcycle · P-3#8")
        form.submit()
        #expect(try fields(of: desk.proposed.last) == .taskFile(BoardWrite.TaskFile(plan: "P-3", item: "8", title: nil)))
        desk.close(nil)
        form.edit(.title, "The owner in the drawer")
        form.submit()
        #expect(try fields(of: desk.proposed.last) == .taskFile(BoardWrite.TaskFile(plan: "P-3", item: "8", title: "The owner in the drawer")))
        let stale = self.form(.fileTask(board, plan: "P-3", item: "4", text: "Answer from the drawer.", stale: true), desk: desk)
        #expect(stale.screen.title == "File the difference")
    }

    @Test func theDeskOpensOneFormAtATimeAndATaskFiledFromItOpensAtItsPage() async throws {
        let studio = StudioFixtures.model(TaskFormFixtures.page(.task(board, "CC-1450"), task: TaskFormFixtures.triageTask()))
        let desk = Desk()
        let reader = SpecStandIn([TaskFormFixtures.spec(of: TaskFormFixtures.triageTask())])
        let forms = TaskFormDesk(studio: studio, propose: desk.propose, reader: reader)
        var shown = 0
        var gone = 0
        forms.onOpen = { _ in shown += 1 }
        forms.onClose = { _ in gone += 1 }
        let form = forms.open(.newTask(board))
        // A second while one is up brings that one forward.
        #expect(forms.open(.scope(board, task: "CC-1450")) === form)
        #expect(shown == 2)
        form.edit(.title, "The forms")
        form.submit()
        desk.close(.done(recordedBy: "unknown", made: WriteMade(task: "CC-1451")))
        #expect(forms.current == nil && gone == 1)
        #expect(studio.state.page == .task(board, "CC-1451"))
        // The scoping form reads the task's spec whole through the core (CC-74), and the draft from
        // the task's page the Studio holds.
        let scope = forms.open(.scope(board, task: "CC-1450"))
        #expect(scope.screen.title == "Scope CC-1450")
        try await until { !scope.screen.fields.isEmpty }
        #expect(await reader.asked == ["CC-1450"])
        #expect(try field(.goal, in: scope).input == .paragraph("The drawer says who owns each zone the task touches.", placeholder: TaskFormText.goalPlaceholder))
        #expect(scope.screen.notice?.text == TaskFormText.autoTriage)
        scope.cancel()
        #expect(forms.current == nil && gone == 2)
        #expect(desk.proposed.count == 1)
    }

    // MARK: - The four answers

    @Test func theScopingFormAsksTheFourQuestionsInTheConsolesWordsWithTheDraftAsChoices() throws {
        let desk = Desk()
        let task = TaskFormFixtures.triageTask()
        let form = form(.scope(board, task: task.id), task: task, desk: desk)
        // CC-74: the title first, and the files after the zones.
        #expect(form.screen.fields.map(\.label) == [
            "Title", "What should it do?", "What must it NOT do?", "How will we know it worked?", "Which risky areas does it touch?",
            "Which files will it touch?", "Is this an experiment?", "What does it need?", "How urgent, next to everything else?",
            "What check has to pass before it closes?",
        ])
        #expect(form.screen.notice?.text == TaskFormText.autoTriage)
        // The draft's answers are offered, and nothing of them is applied.
        let goal = try field(.goal, in: form)
        #expect(goal.suggestion?.text == "Suggested: The task drawer names the owner of each zone the task touches, beside the zone's risk.")
        #expect(goal.input == .paragraph("The drawer says who owns each zone the task touches.", placeholder: TaskFormText.goalPlaceholder))
        #expect(try field(.zones, in: form).suggestion?.text
            == "Suggested: contracts (read): the drawer reads the zone's owner from the shared contract")
        #expect(try field(.priority, in: form).suggestion?.text == "Suggested: Medium")
        // The map's zones, each not touched until a person says.
        guard case .zones(let zones) = try field(.zones, in: form).input else { throw Missing("no zones") }
        #expect(zones.map(\.id) == ["schema", "contracts", "enforcement", "brand"])
        #expect(zones.allSatisfy { $0.mode == nil })
        #expect(zones[0].voiceOver == "Database schema (schema), High risk, not touched")
        // Use takes the draft's answer; the suggestion goes once it is the field's.
        form.use(.goal)
        #expect(try field(.goal, in: form).suggestion == nil)
        form.use(.zones)
        guard case .zones(let used) = try field(.zones, in: form).input else { throw Missing("no zones") }
        #expect(used.first { $0.id == "contracts" }?.mode == .read)
        form.choose(.topics, "frontend")
        form.choose(.priority, "high")
        form.submit()
        // Only what changed is sent.
        let draftGoal = "The task drawer names the owner of each zone the task touches, beside the zone's risk."
        #expect(
            try fields(of: desk.proposed.last)
                == .taskScope(
                    BoardWrite.TaskScope(
                        task: "CC-1450", goal: draftGoal, affectedZones: [BoardWrite.Zone(id: "contracts", mode: .read)],
                        topics: ["frontend"], priority: .high)))
        let sheet = try #require(desk.proposed.last).screenSheet()
        #expect(sheet.title == "Save the spec of CC-1450?")
        #expect(sheet.facts.map(\.label) == [
            "Board", "Action", "Task", "What should it do?", "Which risky areas does it touch?", "What does it need?",
            "How urgent, next to everything else?",
        ])
    }

    @Test func aScopeWithNothingChangedSendsNothingAndAnEmptyGoalIsNotSent() throws {
        let desk = Desk()
        let task = TaskFormFixtures.todoTask()
        let form = form(.scope(board, task: task.id), task: task, desk: desk)
        #expect(form.screen.title == "Edit the spec of CC-1440")
        form.submit()
        #expect(desk.proposed.isEmpty)
        #expect(form.screen.notice?.text == "Nothing has changed, so there is nothing to send.")
        form.edit(.goal, "   ")
        form.submit()
        #expect(desk.proposed.isEmpty)
        #expect(try field(.goal, in: form).error == "CC sends a goal only with words in it: write one, or leave it as it was.")
        // Non-goals may be cleared: the board takes an empty one.
        form.edit(.goal, task.goal ?? "")
        form.edit(.nonGoals, "")
        form.choose(.mode, "spike")
        form.submit()
        #expect(try fields(of: desk.proposed.last) == .taskScope(BoardWrite.TaskScope(task: "CC-1440", nonGoals: "", mode: .spike)))
    }

    @Test func theBoardRefusingAScopeIsShownWordForWordUnderTheFieldItIsAbout() throws {
        let form = TaskFormFixtures.form(named: "scope-refused")
        let zones = try field(.zones, in: form)
        #expect(zones.error == TaskFormFixtures.unknownZone)
        #expect(zones.voiceOver == "Which risky areas does it touch?. \(TaskFormFixtures.unknownZone)")
        // Every word found its field: the line over the fields does not say them twice.
        #expect(form.screen.notice == TaskFormNotice(tone: .danger, text: "pow/commitcycle refused it. Its words are under the fields they are about."))
        #expect(form.screen.voiceOver == "pow/commitcycle refused it. Its words are under the fields they are about.")
        // A refusal about no field of the form: the board's words over the fields, whole.
        let desk = Desk()
        let task = TaskFormFixtures.triageTask()
        let other = self.form(.scope(board, task: task.id), task: task, desk: desk)
        other.choose(.priority, "low")
        other.submit()
        desk.close(.refused(http: 404, message: "no such task"))
        #expect(other.screen.notice == TaskFormNotice(tone: .danger, text: "pow/commitcycle refused it, in its words:", detail: ["no such task"]))
        #expect(other.screen.fields.allSatisfy { $0.error == nil })
    }

    @Test func aFieldTheCoreCouldNotReadWholeIsShownAndNotSent() throws {
        let fixture = TaskFormFixtures.form(named: "scope-cut")
        guard case .readOnly(let text) = try field(.goal, in: fixture).input else { throw Missing("the goal is editable") }
        // CC-74: why the form leaves it, and never the console.
        #expect(text.hasSuffix(
            "The board holds more of this than CC reads whole (up to 20,000 characters), or text shaped like a key, which CC never shows: the form leaves it as it is, and sends none of it."))
        #expect(text.hasPrefix("The gate's refusal names the field it checked."))
        #expect(!text.contains("console"))
        #expect(try field(.goal, in: fixture).suggestion == nil)
        let task = TaskFormFixtures.todoTask()
        let desk = Desk()
        let form = form(.scope(board, task: task.id), task: task, spec: TaskFormFixtures.spec(of: task, cut: [.goal]), desk: desk)
        form.edit(.goal, "Something else")
        form.choose(.priority, "low")
        form.submit()
        #expect(try fields(of: desk.proposed.last) == .taskScope(BoardWrite.TaskScope(task: "CC-1440", priority: .low)))
    }

    @Test func theDraftIsAskedThroughTheSheetAndComesBackAsChoices() throws {
        let desk = Desk()
        var task = TaskFormFixtures.triageTask()
        task.scope = PageView.TaskScope(mode: .standard)
        let form = form(.scope(board, task: task.id), task: task, desk: desk)
        #expect(form.screen.extra?.text == "Draft from the title…")
        #expect(try field(.goal, in: form).suggestion == nil)
        form.extra()
        #expect(try fields(of: desk.proposed.last) == .taskInterview(BoardWrite.TaskInterview(request: task.title)))
        let sheet = try #require(desk.proposed.last).screenSheet()
        #expect(sheet.title == "Ask for a draft?")
        #expect(sheet.facts.last?.value == "Nothing on the board. The draft comes back to the form, and nothing of it is applied until you choose it.")
        desk.close(.done(recordedBy: nil, made: WriteMade(draft: TaskFormFixtures.rulesDraft)))
        #expect(form.screen.notice?.text == TaskFormFixtures.rulesDraft.notice)
        #expect(form.screen.notice?.detail.first == "It could not answer:")
        #expect(form.screen.notice?.detail.count == 3)
        #expect(try field(.goal, in: form).suggestion?.text == "Suggested: Show a zone's owner beside its risk in the task drawer.")
        // Nothing of it applied: the goal is the page's still.
        #expect(try field(.goal, in: form).input == .paragraph(task.goal ?? "", placeholder: TaskFormText.goalPlaceholder))
        // No model to draft with: the board's sentence, word for word.
        let refused = TaskFormFixtures.form(named: "scope-no-model")
        #expect(refused.screen.notice == TaskFormNotice(tone: .danger, text: "pow/commitcycle refused it, in its words:", detail: [TaskFormFixtures.noModel]))
    }

    // MARK: - Asking for access

    @Test func askingForAccessStartsFromTheDeclaredZoneAndTheSpecAndNeedsAnAlternative() throws {
        let desk = Desk()
        let task = TaskFormFixtures.todoTask()
        let form = form(.askForAccess(board, task: task.id), task: task, pairer: "owner@example.com", desk: desk)
        #expect(form.screen.fields.map(\.label) == ["Which zone?", "Read or write?", "Why does the work need it?", "If you said no, what would happen instead?"])
        guard case .choice(let zones) = try field(.zone, in: form).input else { throw Missing("no zones") }
        #expect(zones.first { $0.isChosen }?.id == "schema")
        #expect(zones.first?.hint == "Declared at scoping, write.")
        guard case .paragraph(let reason, _) = try field(.reason, in: form).input else { throw Missing("no reason") }
        #expect(reason.hasPrefix("CC-1440 declared Database schema at scoping. From its spec: When the gate refuses a start"))
        form.submit()
        #expect(desk.proposed.isEmpty)
        #expect(try field(.alternative, in: form).error == "Say what would happen if the answer were no.")
        // Another zone: the reason the form wrote follows it.
        form.choose(.zone, "contracts")
        guard case .paragraph(let moved, _) = try field(.reason, in: form).input else { throw Missing("no reason") }
        #expect(moved.hasPrefix("CC-1440 declared Shared contracts at scoping."))
        form.choose(.accessMode, "read")
        form.edit(.alternative, "The refusal keeps its sentence.")
        form.submit()
        #expect(
            try fields(of: desk.proposed.last)
                == .accessRequest(BoardWrite.AccessRequest(task: "CC-1440", zone: "contracts", mode: .read, reason: moved, alternative: "The refusal keeps its sentence.")))
        let sheet = try #require(desk.proposed.last).screenSheet(recorder: "owner@example.com")
        #expect(sheet.title == "Ask for read access to Shared contracts?")
        #expect(sheet.facts.first { $0.label == "Asked by" }?.value == "owner@example.com: who paired this Mac with pow/commitcycle")
    }

    @Test func theBoardRefusingAnAccessRequestPutsEachSentenceUnderItsField() throws {
        let form = TaskFormFixtures.form(named: "access-refused")
        #expect(try field(.reason, in: form).error == TaskFormFixtures.shortReason)
        #expect(try field(.alternative, in: form).error == TaskFormFixtures.shortAlternative)
        #expect(form.screen.notice?.detail.isEmpty == true)
    }

    // MARK: - Who the board records

    @Test func thePairersAddressIsLearnedFromAWriteTheBoardRecordsInTheirName() {
        var state = StudioState(paired: [board], core: .running(version: "0.4.0"))
        // A new task's "unknown" is not an address.
        state.wrote(ProposedWrite(board: board, task: .create(title: "A", requestedBy: nil)), .done(recordedBy: "unknown", made: nil))
        #expect(state.pairer(of: board) == nil)
        // A machine label is not an address either.
        let access = ProposedWrite(
            board: board, task: .askForAccess(task: "CC-1", title: "T", zone: "schema", zoneName: nil, mode: .read, reason: "r", alternative: "a"))
        state.wrote(access, .done(recordedBy: "machine:studio-mac", made: nil))
        #expect(state.pairer(of: board) == nil)
        state.wrote(access, .done(recordedBy: "owner@example.com", made: WriteMade(request: "REQ-1")))
        #expect(state.pairer(of: board) == "owner@example.com")
        // A refusal of a task's write says nothing of decisions.
        state.wrote(access, .refused(http: 403, message: "No."))
        #expect(state.decisions[board]?.refusal == nil)
    }

    // MARK: - Where the forms open

    @Test func aTasksPageOffersWhatItsStateAllowsAndNothingWhileNothingCouldSendIt() throws {
        let context = StudioFixtures.model(StudioState()).context
        func actions(_ state: StudioState) -> [ActionButton] {
            StudioPresenter.screen(state, appearance: .system, context: context).page?.actions ?? []
        }
        let triage = TaskFormFixtures.pageStates[0].state
        #expect(actions(triage).map(\.text) == ["Scope it…", "Move to Todo"])
        #expect(actions(triage).first?.action == .compose(.scope(board, task: "CC-1450")))
        guard case .decide(let todo) = actions(triage).last?.action else { throw Missing("Move to Todo opens no sheet") }
        #expect(todo.kind == .task(.todo(task: "CC-1450", title: "Show a zone's owner beside its risk in the task drawer")))
        let todoPage = TaskFormFixtures.pageStates[1].state
        #expect(actions(todoPage).map(\.text) == ["Edit the spec…", "Ask for access…"])
        // In Progress, the ask may be amended and a zone still asked for; In Review, the ask amended (CC-74).
        #expect(actions(PageFixtures.state(.task, "content")).map(\.text) == ["Amend the ask…", "Ask for access…"])
        #expect(actions(PageFixtures.state(.task, "content")).first?.action == .compose(.amend(StudioFixtures.ccApp, task: "CC-14")))
        #expect(actions(PageFixtures.state(.task, "long")).map(\.text) == ["Amend the ask…"])
        #expect(actions(PageFixtures.state(.task, "long")).allSatisfy { !$0.isPrimary })
        // The core stopped, the key refused, nothing read: nothing to press.
        var stopped = triage
        stopped.coreChanged(.stopped)
        #expect(actions(stopped).isEmpty)
        #expect(actions(PageFixtures.state(.task, "not-paired")).isEmpty)
        #expect(actions(PageFixtures.state(.task, "loading")).isEmpty)
    }

    @Test func anActivePlansUnfiledAndStaleItemsOfferToFileATask() throws {
        let context = StudioFixtures.model(StudioState()).context
        let page = try #require(StudioPresenter.screen(TaskFormFixtures.pageStates[2].state, appearance: .system, context: context).page)
        let rows = page.sections.flatMap(\.blocks).flatMap { block -> [PageRow] in
            if case .rows(let rows) = block { return rows }
            return []
        }
        let filing = rows.filter { !$0.actions.isEmpty }
        #expect(filing.map(\.id) == ["studio-13", "studio-14"])
        #expect(filing.map { $0.actions.map(\.text) } == [["File a task…"], ["File the difference…"]])
        #expect(
            filing[0].actions[0].action
                == .compose(.fileTask(StudioFixtures.ccApp, plan: "P-1", item: "13", text: "New task, scoping and asking for access, from the app", stale: false)))
        // A draft or a closed plan files nothing.
        for name in ["draft", "closed", "content"] {
            let shown = try #require(StudioPresenter.screen(PageFixtures.state(.plan, name), appearance: .system, context: context).page)
            let any = shown.sections.flatMap(\.blocks).contains { block in
                if case .rows(let rows) = block { return rows.contains { !$0.actions.isEmpty } }
                return false
            }
            #expect(!any, "\(name)")
        }
    }

    @Test func theMenuOffersNewTaskForEachBoardWhileTheCoreRunsAndTheBoardTakesTheKey() throws {
        let context = StudioFixtures.model(StudioState()).context
        let state = TaskFormFixtures.pageStates[0].state
        let menu = MenuPresenter.screen(state, keyed: state.boards, context: context)
        #expect(menu.sections.map { $0.newTask?.text } == state.boards.map { _ -> String? in "New task…" })
        #expect(menu.sections.first?.newTask?.action == .compose(.newTask(menu.sections[0].board)))
        var stopped = state
        stopped.coreChanged(.stopped)
        #expect(MenuPresenter.screen(stopped, keyed: state.boards, context: context).sections.allSatisfy { $0.newTask == nil })
        let notPaired = try #require(StudioFixtures.state(named: "not-paired"))
        let section = MenuPresenter.screen(notPaired, keyed: notPaired.boards, context: context).sections
        #expect(section.contains { $0.newTask == nil })
    }

    // MARK: - The fixtures the catalog draws

    @Test func everyFormStateTheCatalogDrawsIsWhatItsNameSays() throws {
        for name in TaskFormFixtures.names {
            let screen = TaskFormFixtures.form(named: name).screen
            // CC-74: a spec the core could not read leaves nothing to change.
            #expect(screen.fields.isEmpty == (name == "scope-unread"), "\(name)")
            #expect(screen.fields.allSatisfy { !$0.voiceOver.isEmpty }, "\(name)")
            #expect(screen.isBusy == (name == "scope-busy"), "\(name)")
            let refused = screen.notice?.tone == .danger
            #expect(refused == ["scope-refused", "scope-no-model", "access-refused"].contains(name), "\(name)")
        }
        #expect(TaskFormFixtures.form(named: "new-task-empty").screen.fields[0].error != nil)
        #expect(TaskFormFixtures.form(named: "scope").screen.fields.contains { $0.suggestion != nil })
        for fixture in TaskFormFixtures.sheets {
            let sheet = fixture.screen
            #expect(!sheet.facts.isEmpty && sheet.facts.first?.label == "Board", "\(fixture.name)")
            let over = fixture.name.hasSuffix("-done") || fixture.name.hasSuffix("-refused")
            #expect((sheet.confirm == nil) == (over || fixture.name.hasSuffix("-signed-out")), "\(fixture.name)")
        }
        #expect(Set(TaskFormFixtures.sheets.map(\.name)).isDisjoint(with: WriteFixtures.all.map(\.name)))
        let done = try #require(TaskFormFixtures.sheets.first { $0.name == "task-access-done" })
        #expect(done.screen.status?.text == "REQ-92 is pending on pow/commitcycle: the zone's owner decides it.")
    }

    /// No form opens a place: each goes through the confirmation sheet, never the console.
    @Test func noFormLeadsAnywhere() {
        var found = Found()
        for name in TaskFormFixtures.names {
            found.walk(TaskFormFixtures.form(named: name).screen, from: "task form, \(name)")
        }
        #expect(found.places.isEmpty)
        #expect(found.strays.isEmpty, "\(found.strays.prefix(5))")
    }
}

/// What a test looked for and did not find.
struct Missing: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

extension ProposedWrite {
    /// The sheet this write opens, as it waits for the person.
    @MainActor func screenSheet(recorder: String? = nil) -> WriteSheet {
        WriteSheetPresenter.sheet(self, recorder: recorder, state: .ready(note: nil))
    }
}
