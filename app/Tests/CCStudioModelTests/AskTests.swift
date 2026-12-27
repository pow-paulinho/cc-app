import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// The person's acts on a task (CC-74): the ask of a started task amended as the person signed
/// in, through the one confirmation sheet, behind Touch ID, and only as them; a cancel that goes
/// with the machine key while the board takes it, and as the person once the board says it is a
/// person's to make, one cancel for each confirmation; and the scope form's title and expected
/// files, from the task's spec read whole.
@Suite @MainActor struct AskTests {
    let board = TaskFormFixtures.board
    let email = TaskFormFixtures.pairer
    typealias Authenticator = WriteConfirmationTests.Authenticator
    typealias Answers = ReviewerMoveTests.Answers
    typealias Desk = TaskFormTests.Desk

    func person(_ organization: String = "pow") -> SignedInPerson {
        SignedInPerson(
            base: "https://dash.commitcycle.com", email: email, memberships: [.init(organization: organization, isOwner: true)],
            signedInAt: StudioFixtures.now)
    }

    func amendForm(person: ProposedWrite.Decider = TaskFormFixtures.person, spec: TaskSpecRead.Answer? = nil, desk: Desk) -> TaskForm {
        let task = TaskFormFixtures.startedTask()
        return TaskForm(
            .amend(board, task: task.id),
            context: TaskForm.Context(
                task: task, zones: TaskFormFixtures.zones, spec: spec ?? TaskFormFixtures.spec(of: task), person: person),
            propose: desk.propose)
    }

    func field(_ id: TaskFormFieldID, in form: TaskForm) throws -> TaskFormField {
        try #require(form.screen.fields.first { $0.id == id })
    }

    // MARK: - The ask after the gate

    @Test func theSignedInPersonAmendsTheGoalTheNonGoalsAndTheCriteriaAndOnlyWhatChangedIsProposed() throws {
        let desk = Desk()
        let form = amendForm(desk: desk)
        #expect(form.screen.title == "Amend the ask of CC-1438")
        #expect(form.screen.lede == "CC-1438 was started against these answers. A change is recorded on the task with the text it replaces.")
        #expect(form.screen.fields.map(\.label) == ["What should it do?", "What must it NOT do?", "How will we know it worked?"])
        #expect(form.screen.fields.allSatisfy { $0.suggestion == nil })
        #expect(form.screen.notice == nil && form.screen.extra == nil)
        #expect(form.screen.submit == TaskFormButton(text: "Save", isEnabled: true))
        #expect(form.screen.footer == "Sent as \(email), with your own session: pow/commitcycle records the change on CC-1438 in your name, with the text it replaces.")
        // Nothing changed: nothing is proposed.
        form.submit()
        #expect(desk.proposed.isEmpty)
        #expect(form.screen.notice?.text == "Nothing has changed, so there is nothing to send.")
        // A goal emptied is not sent.
        form.edit(.goal, "  ")
        form.submit()
        #expect(desk.proposed.isEmpty)
        #expect(try field(.goal, in: form).error == "CC sends a goal only with words in it: write one, or leave it as it was.")
        form.edit(.goal, TaskFormFixtures.startedTask().goal ?? "")
        form.edit(.criteria, "The refusal names each file.\nA file is named once, however often it changed.\nThe refusal says how many.")
        form.edit(.nonGoals, "")
        form.submit()
        let write = try #require(desk.proposed.last)
        #expect(write.params?.fields == .taskAmend(BoardWrite.TaskAmend(
            task: "CC-1438", nonGoals: "", acceptanceCriteria: ["The refusal names each file.", "A file is named once, however often it changed.", "The refusal says how many."])))
        #expect(write.params?.action == .taskAmend && write.params?.action.credential == .person)
        #expect(write.isPerson)
        #expect(form.screen.isBusy && !form.screen.submit.isEnabled)
    }

    @Test func whatCCDoesNotSendWholeSaysWhyUnderItsField() throws {
        let desk = Desk()
        let form = amendForm(desk: desk)
        form.edit(.goal, String(repeating: "g", count: 20_001))
        form.edit(.criteria, Array(repeating: "A criterion.", count: 101).joined(separator: "\n"))
        form.submit()
        #expect(desk.proposed.isEmpty)
        #expect(try field(.goal, in: form).error == "At most 20,000 characters: the most CC sends of a goal.")
        #expect(try field(.criteria, in: form).error == "At most 100 criteria, each at most 2,000 characters: the most CC sends.")
        // A field the core could not read whole is shown and not sent.
        let cut = amendForm(spec: TaskFormFixtures.spec(of: TaskFormFixtures.startedTask(), cut: [.nonGoals]), desk: desk)
        guard case .readOnly(let text) = try field(.nonGoals, in: cut).input else { throw Missing("the non-goals are editable") }
        #expect(text == "Does not change what the closing gate checks.\n\(TaskFormText.leftAsItIs(.nonGoals))")
        cut.edit(.nonGoals, "Something else")
        cut.edit(.goal, "The closing gate names each file.")
        cut.submit()
        #expect(desk.proposed.last?.params?.fields == .taskAmend(BoardWrite.TaskAmend(task: "CC-1438", goal: "The closing gate names each file.")))
        // Counted as the core and the board count it, in UTF-16 code units: 10,001 of these are 20,002.
        let wide = amendForm(desk: Desk())
        wide.edit(.goal, String(repeating: "\u{1F600}", count: 10_001))
        wide.edit(.criteria, String(repeating: "\u{1F600}", count: 1_001))
        wide.submit()
        #expect(try field(.goal, in: wide).error == "At most 20,000 characters: the most CC sends of a goal.")
        #expect(try field(.criteria, in: wide).error == "At most 100 criteria, each at most 2,000 characters: the most CC sends.")
    }

    @Test func signedOutTheFormSaysToSignInAndSendsNothing() throws {
        let desk = Desk()
        let form = amendForm(person: .pairedMac, desk: desk)
        #expect(form.screen.notice == TaskFormNotice(
            tone: .warning, text: "Sign in to amend the ask of CC-1438. Nothing is sent from this form until then.",
            detail: [
                "pow/commitcycle takes a change to what a started task was started to do only from a person, through their own session, never from this Mac's key. To sign in: Sign in… in CC's menu."
            ]))
        #expect(!form.screen.submit.isEnabled)
        #expect(form.screen.footer == nil)
        form.edit(.goal, "Another goal.")
        form.submit()
        #expect(desk.proposed.isEmpty)
        // Signed in to an organization the board is not of: the Studio's context says nobody.
        var state = TaskFormFixtures.page(.task(board, "CC-1438"), task: TaskFormFixtures.startedTask())
        state.signedIn = person("acme")
        #expect(TaskForm.Context(.amend(board, task: "CC-1438"), state: state).person == .pairedMac)
        state.signedIn = person()
        #expect(TaskForm.Context(.amend(board, task: "CC-1438"), state: state).person == .person(email: email, ownsOrganization: true))
    }

    @Test func aTaskThatLeftReviewIsNotAmended() throws {
        let desk = Desk()
        var spec = TaskFormFixtures.spec(of: TaskFormFixtures.startedTask())
        spec.state = "Done"
        let form = amendForm(spec: spec, desk: desk)
        #expect(form.screen.notice?.text == "CC-1438 is Done now: the ask of a task is amended only In Progress or In Review.")
        #expect(!form.screen.submit.isEnabled)
        form.edit(.goal, "Another goal.")
        form.submit()
        #expect(desk.proposed.isEmpty)
    }

    @Test func theBoardsRefusalIsShownInItsWordsUnderTheFieldItIsAbout() throws {
        let desk = Desk()
        let form = amendForm(desk: desk)
        form.edit(.goal, "Another goal.")
        form.submit()
        let words = "Goal is required."
        desk.close(.refused(http: 422, message: words, failures: [BoardWrite.Failure(field: "goal", message: words)]))
        #expect(try field(.goal, in: form).error == words)
        #expect(form.screen.notice == TaskFormNotice(tone: .danger, text: "pow/commitcycle refused it. Its words are under the fields they are about."))
        form.submit()
        desk.close(.refused(http: 403, message: "Only a member of pow can change CC-1438."))
        #expect(form.screen.notice == TaskFormNotice(
            tone: .danger, text: "pow/commitcycle refused it, in its words:", detail: ["Only a member of pow can change CC-1438."]))
    }

    @Test func theAmendmentsSheetNamesThePersonAndGoesOnceBehindTouchID() async throws {
        let fixture = try #require(TaskFormFixtures.sheets.first { $0.name == "task-amend" })
        let sheet = fixture.screen
        #expect(sheet.title == "Amend the ask of CC-1438?")
        #expect(sheet.confirm == "Save" && sheet.cancel == "Cancel" && sheet.canConfirm)
        #expect(sheet.lede == "CC sends this to pow/commitcycle once, as \(email), after Touch ID or your Mac's password. Nothing is sent before.")
        #expect(sheet.facts.map(\.label) == ["Board", "Action", "Task", "How will we know it worked?", "Recorded as"])
        #expect(sheet.facts[1].value == "Amend the ask after the gate")
        #expect(sheet.facts.last?.value == "\(email): you, with your own session, beside the text each answer replaces")
        #expect(fixture.write.authenticationReason == "amend the ask of CC-1438 on pow/commitcycle as \(email)")

        let authenticator = Authenticator()
        let answers = Answers([.done(recordedBy: email, made: WriteMade(task: "CC-1438"))])
        let confirmation = WriteConfirmation(fixture.write, recorder: email, authenticator: authenticator, sender: answers)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(answers.sent.map(\.params) == [fixture.write.params])
        #expect(confirmation.screen.status == WriteSheetStatus(
            tone: .success, text: "pow/commitcycle amended the ask of CC-1438, recorded as \(email).",
            detail: "Its history keeps the text each answer replaced. The page shows it after the board's next read."))
        // A second press sends nothing more.
        confirmation.confirm()
        #expect(answers.sent.count == 1 && authenticator.asked.count == 1)
    }

    @Test func signedOutTheAmendmentsSheetSaysToSignInAndAsksForNoTouchID() async throws {
        let fixture = try #require(TaskFormFixtures.sheets.first { $0.name == "task-amend-signed-out" })
        let authenticator = Authenticator()
        let answers = Answers([])
        let confirmation = WriteConfirmation(fixture.write, recorder: email, authenticator: authenticator, sender: answers)
        #expect(confirmation.state == .signIn)
        let sheet = confirmation.screen
        #expect(sheet.confirm == nil && sheet.cancel == "Close" && !sheet.canConfirm)
        #expect(sheet.status?.text == "Sign in to amend the ask of CC-1438.")
        #expect(sheet.status?.detail?.hasSuffix("Sign in… in CC's menu.") == true)
        #expect(sheet.lede == "Amending the ask is a person's act: pow/commitcycle takes it from a person signed in, never from this Mac's key.")
        #expect(sheet.facts.last?.value == "A person of pow signed in on this Mac, with their own session. None is signed in.")
        confirmation.confirm()
        // A fixed wait, followed only by checks that nothing happened.
        try await Task.sleep(for: .milliseconds(20))
        #expect(authenticator.asked.isEmpty && answers.sent.isEmpty)
        confirmation.cancel()
        #expect(confirmation.state == .cancelled)
    }

    @Test func theDeskGivesTheAmendmentThePersonSignedInForTheBoardAndA401EndsTheirSession() async throws {
        var state = TaskFormFixtures.page(.task(board, "CC-1438"), task: TaskFormFixtures.startedTask())
        state.signedIn = person()
        let studio = StudioFixtures.model(state)
        var ended: [String] = []
        studio.onSessionEnded = { ended.append($0) }
        let authenticator = Authenticator()
        let words = "That session is not valid any more. Sign in again."
        let answers = Answers([.refused(http: 401, message: words)])
        let desk = WriteDesk(authenticator: authenticator, sender: answers, studio: studio)
        let amend = BoardWrite.TaskAmend(task: "CC-1438", goal: "Another goal.")
        let confirmation = try #require(desk.propose(ProposedWrite(board: board, task: .amend(title: "T", fields: amend))))
        #expect(confirmation.write.decider == .person(email: email, ownsOrganization: true))
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(confirmation.screen.status?.text == "pow/commitcycle no longer takes the session of \(email) on this Mac: sign in again to do this.")
        #expect(ended == [words])
        #expect(answers.sent.count == 1)
    }

    // MARK: - A cancel as the person

    @Test func aCancelTheBoardTakesGoesOnceWithTheMachineKey() async throws {
        let write = MoveFixtures.move(.cancel, state: "Todo", typed: [.reason: "Covered by CC-8."])
        #expect(write.decider == .pairedMac && !write.isPerson)
        let authenticator = Authenticator()
        let answers = Answers([.done(recordedBy: "machine:mac", made: WriteMade(task: "CC-14"))])
        let confirmation = WriteConfirmation(write, recorder: email, authenticator: authenticator, sender: answers)
        confirmation.person = { MoveFixtures.person }
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["cancel CC-14 on pow/cc-app"])
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(answers.sent.map(\.params) == [BoardWrite.Params(board: "pow/cc-app", fields: .move(.cancel(task: "CC-14", reason: "Covered by CC-8.")))])
        #expect(answers.sent.first?.params?.action.credential == .machine)
        #expect(confirmation.screen.status?.text == "pow/cc-app canceled CC-14.")
    }

    @Test func aCancelTheBoardTakesOnlyFromAPersonGoesAsThePersonOnlyWhenConfirmedAgain() async throws {
        let write = MoveFixtures.move(.cancel, state: "In Progress", typed: [.reason: "CC-21 covers the room."])
        let refusal = MoveFixtures.provedWithout
        let authenticator = Authenticator()
        let answers = Answers([
            .refused(http: 403, message: refusal, failures: [BoardWrite.Failure(field: "plan", message: refusal)]),
            .done(recordedBy: MoveFixtures.person.email, made: WriteMade(task: "CC-14")),
        ])
        let confirmation = WriteConfirmation(write, recorder: email, authenticator: authenticator, sender: answers)
        confirmation.person = { MoveFixtures.person }
        var outcomes: [WriteOutcome] = []
        confirmation.onOutcome = { outcomes.append($0) }
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { answers.sent.count == 1 && confirmation.state == .ready(note: nil) }

        // The same sheet, waiting again as the person: the board's words, and nothing has changed.
        var sheet = confirmation.screen
        #expect(confirmation.write.decider == MoveFixtures.person && confirmation.write.isPerson)
        #expect(sheet.status == WriteSheetStatus(
            tone: .warning,
            text: "pow/cc-app takes this cancel only from a person, in its words below. To cancel CC-14 as \(email), with your own session, confirm it again: nothing has changed yet.",
            detail: refusal))
        #expect(sheet.lede == "CC sends this to pow/cc-app once, as \(email), after Touch ID or your Mac's password. Nothing is sent before.")
        #expect(sheet.facts.last == PageFact(label: "Recorded as", value: "\(email): you, with your own session"))
        #expect(sheet.confirm == "Cancel task" && sheet.cancel == "Keep the task" && sheet.canConfirm)
        // Nothing goes on its own.
        try await Task.sleep(for: .milliseconds(20))
        #expect(authenticator.asked.count == 1 && answers.sent.count == 1)

        confirmation.confirm()
        try await until { authenticator.asked.count == 2 }
        #expect(authenticator.asked.last == "cancel CC-14 on pow/cc-app as \(email)")
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        // Two confirmations, two cancels: the machine key's, refused, and the person's.
        #expect(answers.sent.map(\.params) == [
            BoardWrite.Params(board: "pow/cc-app", fields: .move(.cancel(task: "CC-14", reason: "CC-21 covers the room."))),
            BoardWrite.Params(board: "pow/cc-app", fields: .move(.cancelAsPerson(task: "CC-14", reason: "CC-21 covers the room."))),
        ])
        #expect(answers.sent.map { $0.params?.action } == [.taskCancel, .taskCancelPerson])
        #expect(answers.sent.last?.params?.action.credential == .person)
        #expect(outcomes.count == 2)
        sheet = confirmation.screen
        #expect(sheet.status?.text == "pow/cc-app canceled CC-14, recorded as \(email).")
        // Nothing more, however often it is pressed.
        confirmation.confirm()
        #expect(answers.sent.count == 2 && authenticator.asked.count == 2)
    }

    @Test func signedOutTheCancelThatNeedsAPersonSaysToSignInAndSendsNothingMore() async throws {
        let write = MoveFixtures.move(.cancel, state: "In Progress", typed: [.reason: "CC-21 covers the room."])
        let refusal = MoveFixtures.provedWithout
        let authenticator = Authenticator()
        let answers = Answers([.refused(http: 403, message: refusal, failures: [BoardWrite.Failure(field: "plan", message: refusal)])])
        let confirmation = WriteConfirmation(write, recorder: email, authenticator: authenticator, sender: answers)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { confirmation.state == .signIn }
        let sheet = confirmation.screen
        #expect(sheet.status == WriteSheetStatus(
            tone: .warning,
            text: "pow/cc-app takes this cancel only from a person. Sign in to cancel CC-14: Sign in… in CC's menu, then cancel it again.",
            detail: refusal))
        #expect(sheet.lede == "pow/cc-app takes this cancel only from a person signed in, never from this Mac's key, and it changed nothing.")
        #expect(sheet.confirm == nil && sheet.cancel == "Close" && !sheet.canConfirm)
        #expect(sheet.fields.allSatisfy { !$0.isEnabled })
        #expect(sheet.facts.last?.value == "A person of pow signed in on this Mac, with their own session. None is signed in.")
        confirmation.confirm()
        // A fixed wait, followed only by checks that nothing happened.
        try await Task.sleep(for: .milliseconds(20))
        #expect(authenticator.asked.count == 1 && answers.sent.count == 1)
        confirmation.cancel()
        #expect(confirmation.state == .cancelled)
    }

    @Test func anyOtherRefusalOfACancelIsTheBoardsWordsAndNothingGoesAgain() async throws {
        for failures in [[BoardWrite.Failure(field: "reason", message: "Say why.")], []] {
            let write = MoveFixtures.move(.cancel, state: "Todo", typed: [.reason: "Covered."])
            let authenticator = Authenticator()
            let answers = Answers([.refused(http: 403, message: "No.", failures: failures)])
            let confirmation = WriteConfirmation(write, recorder: email, authenticator: authenticator, sender: answers)
            confirmation.person = { MoveFixtures.person }
            confirmation.confirm()
            try await until { authenticator.asked.count == 1 }
            authenticator.answer(.passed)
            try await until { confirmation.state.isOver }
            #expect(confirmation.state == .refused(http: 403, message: "No."))
            #expect(answers.sent.count == 1)
        }
        // The person's own cancel refused about the plan: its words, never a third.
        let person = MoveFixtures.cancelAsPerson(decider: MoveFixtures.person)
        let authenticator = Authenticator()
        let refusal = MoveFixtures.provedWithout
        let answers = Answers([.refused(http: 403, message: refusal, failures: [BoardWrite.Failure(field: "plan", message: refusal)])])
        let confirmation = WriteConfirmation(person, recorder: email, authenticator: authenticator, sender: answers)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(confirmation.state == .refused(http: 403, message: refusal))
        #expect(answers.sent.map { $0.params?.action } == [.taskCancelPerson])
    }

    @Test func theCatalogDrawsTheCancelThatNeedsAPerson() throws {
        let signedIn = try #require(MoveFixtures.state(named: "cancel-person")).screen
        #expect(signedIn.canConfirm && signedIn.confirm == "Cancel task")
        #expect(signedIn.status?.detail == MoveFixtures.provedWithout)
        #expect(signedIn.fields.map(\.key) == [.reason] && signedIn.fields[0].isEnabled)
        let signedOut = try #require(MoveFixtures.state(named: "cancel-sign-in")).screen
        #expect(!signedOut.canConfirm && signedOut.confirm == nil)
        #expect(signedOut.status?.text.hasPrefix("pow/cc-app takes this cancel only from a person. Sign in to cancel CC-14") == true)
    }

    // MARK: - The scope form's title and expected files

    @Test func theScopeFormSetsTheTitleAndTheExpectedFilesAsTheBoardKeepsThem() throws {
        let desk = Desk()
        let task = TaskFormFixtures.todoTask()
        let form = TaskForm(
            .scope(board, task: task.id),
            context: TaskForm.Context(task: task, zones: TaskFormFixtures.zones, spec: TaskFormFixtures.spec(of: task)), propose: desk.propose)
        #expect(try field(.title, in: form).input == .text(task.title, placeholder: TaskFormText.needPlaceholder))
        #expect(try field(.expectedFiles, in: form).input == .lines("apps/api/src/gate.ts", placeholder: TaskFormText.expectedFilesPlaceholder))
        #expect(try field(.expectedFiles, in: form).label == "Which files will it touch?")
        form.edit(.title, "  The gate names the field  ")
        form.edit(.expectedFiles, "./apps/api/src/gate.ts\n/packages/contracts/\n\n  apps/api/src/gate.ts  \napps/api/test/gate.test.ts")
        form.submit()
        #expect(desk.proposed.last?.params?.fields == .taskScope(BoardWrite.TaskScope(
            task: "CC-1440", title: "The gate names the field",
            expectedFiles: ["apps/api/src/gate.ts", "packages/contracts/", "apps/api/test/gate.test.ts"])))
        let sheet = try #require(desk.proposed.last).screenSheet()
        #expect(sheet.facts.map(\.label) == ["Board", "Action", "Task", "Title", "Which files will it touch?"])
        #expect(sheet.facts.last?.value == "apps/api/src/gate.ts\npackages/contracts/\napps/api/test/gate.test.ts")
        desk.close(nil)
        // The same files in another order, a ./ and spaces: nothing of them changed.
        form.edit(.title, task.title)
        form.edit(.expectedFiles, " ./apps/api/src/gate.ts ")
        form.submit()
        #expect(form.screen.notice?.text == "Nothing has changed, so there is nothing to send.")
        // Emptied, they are cleared.
        form.edit(.expectedFiles, "")
        form.submit()
        #expect(desk.proposed.last?.params?.fields == .taskScope(BoardWrite.TaskScope(task: "CC-1440", expectedFiles: [])))
    }

    @Test func aTitleOrAPathTheBoardWouldNotKeepIsNotSent() throws {
        let desk = Desk()
        let task = TaskFormFixtures.todoTask()
        func form() -> TaskForm {
            TaskForm(
                .scope(board, task: task.id),
                context: TaskForm.Context(task: task, zones: TaskFormFixtures.zones, spec: TaskFormFixtures.spec(of: task)), propose: desk.propose)
        }
        let cases: [(TaskFormFieldID, String, String)] = [
            (.title, " ", "A task has a title: write one, or leave it as it was."),
            (.title, String(repeating: "t", count: 301), "At most 300 characters: the board keeps no more of a title."),
            (.title, "Two\nlines", "One line: a title holds no line break."),
            // Counted in UTF-16 code units, as the core and the board count them: each of these is two.
            (.title, String(repeating: "\u{1F600}", count: 151), "At most 300 characters: the board keeps no more of a title."),
            (
                .expectedFiles, "a/" + String(repeating: "\u{1F600}", count: 150),
                "At most 300 characters a path: \"a/\(String(repeating: "\u{1F600}", count: 58))…\" is longer."
            ),
            (.expectedFiles, "../outside.ts", "\"../outside.ts\" leads out of the repository: each path is from its root."),
            (.expectedFiles, "a/" + String(repeating: "p", count: 299), "At most 300 characters a path: \"a/\(String(repeating: "p", count: 58))…\" is longer."),
            (.expectedFiles, "app/\u{7}bell.ts", "\"app/\u{7}bell.ts\" is not a path the board keeps: one a line, from the repository's root, with no space at either end."),
            (.expectedFiles, (1...201).map { "f\($0).ts" }.joined(separator: "\n"), "At most 200 files: the board keeps no more."),
        ]
        for (id, text, error) in cases {
            let form = form()
            form.edit(id, text)
            form.submit()
            #expect(desk.proposed.isEmpty, "\(text.prefix(20))")
            #expect(try field(id, in: form).error == error, "\(text.prefix(20))")
        }
        // The board keeps what the core sends: the rules match.
        #expect(BoardWrite.keptExpectedFile("  ./a/b.ts ") == "a/b.ts")
        #expect(BoardWrite.keptExpectedFile("//c/") == "c/")
        #expect(BoardWrite.keptExpectedFile(" ./ ") == nil)
        #expect(!BoardWrite.isExpectedFile("..") && !BoardWrite.isExpectedFile("a b ") && BoardWrite.isExpectedFile("a b"))
    }

    // MARK: - The spec whole

    @Test func theFormsReadTheSpecWholeFirstAndOfferToReadAgain() async throws {
        let task = TaskFormFixtures.triageTask()
        let unread = TaskSpecRead.Answer(board: board.description, task: task.id, status: .unreachable, message: TaskFormFixtures.unanswered)
        let reader = SpecStandIn([unread, TaskFormFixtures.spec(of: task)])
        let desk = Desk()
        let form = TaskForm(.scope(board, task: task.id), context: TaskForm.Context(task: task, zones: TaskFormFixtures.zones), propose: desk.propose, reader: reader)
        // While it is read, no field, and nothing to send.
        #expect(form.screen.fields.isEmpty || !form.screen.submit.isEnabled)
        try await until { form.screen.extra?.text == "Read again" }
        #expect(form.screen.fields.isEmpty && !form.screen.submit.isEnabled)
        #expect(form.screen.notice == TaskFormNotice(
            tone: .warning, text: "CC could not read the spec of CC-1450, so there is nothing to change yet.", detail: [TaskFormFixtures.unanswered]))
        form.submit()
        #expect(desk.proposed.isEmpty)
        form.extra()
        #expect(form.screen.notice?.text == "Reading the spec of CC-1450 from pow/commitcycle…")
        try await until { !form.screen.fields.isEmpty }
        #expect(await reader.asked == ["CC-1450", "CC-1450"])
        #expect(form.screen.extra?.text == "Draft from the title…")
        #expect(try field(.title, in: form).input == .text(task.title, placeholder: TaskFormText.needPlaceholder))
        // An answer about another task, or once the form closed, changes nothing.
        form.hold(TaskSpecRead.Answer(board: board.description, task: "CC-9", status: .content, state: "Todo", title: "Other"))
        #expect(try field(.title, in: form).input == .text(task.title, placeholder: TaskFormText.needPlaceholder))
        // Without a core, it says so.
        let none = TaskForm(.amend(board, task: "CC-1438"), context: TaskForm.Context(task: TaskFormFixtures.startedTask()), propose: desk.propose)
        #expect(none.screen.notice?.detail == ["CC's core is not running, so nothing was read."])
    }

    // MARK: - No text sends the person to the console

    @Test func noTextOnTheTaskPageOrTheScopeFormSendsThePersonToTheConsoleForWhatTheAppDoes() throws {
        let context = StudioFixtures.model(StudioState()).context
        let triage = try #require(StudioPresenter.screen(PageFixtures.state(.task, "triage"), appearance: .system, context: context).page)
        let suggestion = try #require(triage.sections.first { $0.id == "suggestion" })
        #expect(suggestion.blocks.first == .text("Auto-triage drafted answers for this spec. Nothing is applied until you choose it in the scope form."))
        // The forms' own words: what the board holds of a task, in its fields, is the task's.
        for name in TaskFormFixtures.names where name.hasPrefix("scope") || name.hasPrefix("amend") {
            let screen = TaskFormFixtures.form(named: name).screen
            var said = [screen.title, screen.eyebrow, screen.lede ?? "", screen.footer ?? "", screen.submit.text, screen.cancel, screen.voiceOver]
            said += [screen.notice?.text ?? ""] + (screen.notice?.detail ?? []) + [screen.extra?.text ?? ""]
            for field in screen.fields {
                said += [field.label, field.hint ?? "", field.error ?? "", field.suggestion?.text ?? ""]
            }
            #expect(said.allSatisfy { !$0.contains("console") }, "\(name)")
        }
        for field in TaskSpecRead.Field.allCases {
            #expect(!TaskFormText.leftAsItIs(field).contains("console"), "\(field)")
        }
    }
}

/// The core's read of a task's spec whole, as the test says: each answer in turn, the last
/// again; and the tasks it was asked for.
actor SpecStandIn: TaskSpecReading {
    private var answers: [TaskSpecRead.Answer]
    private(set) var asked: [String] = []

    init(_ answers: [TaskSpecRead.Answer]) {
        self.answers = answers
    }

    func spec(board: BoardName, task: String) async -> TaskSpecRead.Answer {
        asked.append(task)
        return answers.count > 1 ? answers.removeFirst() : answers[0]
    }
}
