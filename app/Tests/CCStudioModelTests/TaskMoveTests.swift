import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// Moving a task from its page (CC-40): the moves each state allows, as the board's
/// transitions allow them; the review's Close, Send back and Check on each criterion; each
/// move's confirmation sheet with the fields the board requires, its refusals word for word;
/// what Touch ID confirms and what is sent, once; and a reviewer's moves, which wait for a
/// person signed in and send nothing.
@Suite @MainActor struct TaskMoveTests {
    static let context = StudioFixtures.model(StudioState()).context
    let board = StudioFixtures.ccApp

    /// The page of a task the core read as given, while the core runs, or not.
    func page(_ task: PageView.TaskPage, core: StudioCore? = nil) throws -> PageScreen {
        var state = PageFixtures.state(.task, "content")
        let address = try #require(PageFixtures.place(.task).page)
        var read = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9))
        read.task = task
        state.receive(read)
        if let core { state.coreChanged(core) }
        return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    func task(_ state: String, _ change: (inout PageView.TaskPage) -> Void = { _ in }) -> PageView.TaskPage {
        var task = PageFixtures.task()
        task.state = state
        if state != "In Progress" { task.grant = .noGrant }
        change(&task)
        return task
    }

    /// The moves row of a page, or nil when it offers none.
    func moves(_ page: PageScreen) -> PageRow? {
        guard let section = page.sections.first(where: { $0.id == "moves" }) else { return nil }
        #expect(section.title == "Move this task")
        guard case .rows(let rows) = section.blocks.first else { return nil }
        return rows.first
    }

    func criteria(_ page: PageScreen) throws -> [PageRow] {
        let section = try #require(page.sections.first { $0.id == "criteria" })
        guard case .rows(let rows) = section.blocks.first else { return [] }
        return rows
    }

    func taskMove(_ button: DecisionButton?) throws -> TaskMove {
        guard case .move(let move) = try #require(button).write.kind else {
            Issue.record("not a move")
            throw CancellationError()
        }
        return move
    }

    // MARK: - The moves each state allows

    @Test(arguments: [
        ("Triage", ["Cancel task"]),
        ("Todo", ["Start work", "Cancel task"]),
        ("In Progress", ["Hand in for review", "Renew grant", "Pause", "Cancel task"]),
        ("In Review", ["Close the task", "Send back"]),
    ])
    func eachStateOffersTheMovesTheBoardAllowsFromIt(_ state: String, _ offered: [String]) throws {
        let page = try page(task(state))
        let row = try #require(moves(page), "\(state)")
        #expect(row.decisions.map(\.text) == offered)
        #expect(row.eyebrow == state)
        #expect(page.sections.map(\.id).prefix(2) == ["details", "moves"])
        // Each opens its sheet, and sends nothing itself: none is a write the sheet has confirmed.
        for button in row.decisions {
            #expect(button.write.board == board)
            // A reviewer's, while nobody is signed in, says it asks to sign in first (CC-37).
            let opens = try taskMove(button).step.isReviewers ? "Opens a sheet that says to sign in first" : "Opens a sheet to confirm it with "
            #expect(button.voiceOver.hasPrefix("\(button.text), CC-14. \(opens)"))
        }
        #expect(row.decisions.first { $0.text == "Cancel task" }?.emphasis ?? .danger == .danger)
        #expect(row.decisions.first?.emphasis == (state == "Triage" ? .danger : .primary))
    }

    @Test(arguments: ["Done", "Canceled"])
    func aFinalStateOffersNoMove(_ state: String) throws {
        let page = try page(task(state))
        #expect(moves(page) == nil)
        #expect(try criteria(page).allSatisfy(\.decisions.isEmpty))
    }

    @Test func noMoveIsOfferedWhileTheCoreDoesNotRun() throws {
        for core in [StudioCore.stopped, .starting] {
            let page = try page(task("In Review"), core: core)
            #expect(moves(page) == nil)
            #expect(try criteria(page).allSatisfy(\.decisions.isEmpty))
        }
    }

    @Test func aGrantTheBoardSaidIsGoneIsNotOfferedForRenewal() throws {
        let page = try page(task("In Progress") { $0.grant = .noGrant })
        #expect(moves(page)?.decisions.map(\.text) == ["Hand in for review", "Pause", "Cancel task"])
    }

    @Test func noMoveProposesTheNextTaskStartsASessionOrQueuesAnything() throws {
        for state in ["Triage", "Todo", "In Progress", "In Review"] {
            let row = try #require(moves(try page(task(state))))
            for button in row.decisions {
                let move = try taskMove(button)
                #expect(move.task == "CC-14", "\(state): \(button.text)")
            }
            #expect(!row.decisions.contains { $0.text.localizedCaseInsensitiveContains("next") })
        }
    }

    // MARK: - What each move carries

    @Test func startCarriesTheBranchTheGateWouldBindAndSaysCCStartsNoSession() throws {
        // No branch yet: the gate's own, from the title.
        var page = try page(task("Todo") { $0.branch = nil })
        var start = try taskMove(moves(page)?.decisions.first)
        #expect(start.step == .start)
        #expect(start.branch == "task/CC-14-the-studio-window-a-room-for-each-paired")
        #expect(start.context.branch == start.branch)
        // A task bound to a branch keeps it.
        page = try self.page(task("Todo"))
        start = try taskMove(moves(page)?.decisions.first)
        #expect(start.branch == "task/CC-14-the-studio-window")
        let sheet = WriteSheetPresenter.sheet(ProposedWrite(board: board, move: start), recorder: "owner@example.com", state: .ready(note: nil))
        #expect(sheet.title == "Start CC-14?")
        #expect(sheet.confirm == "Start work")
        #expect(sheet.fields.map(\.key) == [.branch, .checkout])
        #expect(sheet.fields.map(\.label) == ["Branch", "Checkout (optional)"])
        #expect(sheet.facts.first { $0.label == "Session" }?.value == "CC starts none and types into nothing: start it yourself, on this branch.")
        #expect(sheet.facts.first { $0.label == "Move" }?.value == "Todo → In Progress")
        #expect(sheet.canConfirm)
    }

    @Test(arguments: [
        ("The menu", PageView.TaskMode.standard, "task/CC-5-the-menu"),
        ("Señales en el menú", .spike, "spike/CC-5-senales-en-el-menu"),
        ("  --Hello, World!--  ", .standard, "task/CC-5-hello-world"),
        (String(repeating: "abcdefghij ", count: 6), .standard, "task/CC-5-abcdefghij-abcdefghij-abcdefghij-abcdefg"),
    ])
    func theBranchIsTheGatesSlugOfTheTitle(_ title: String, _ mode: PageView.TaskMode, _ branch: String) {
        #expect(TaskMove.derivedBranch(id: "CC-5", title: title, mode: mode, branch: nil) == branch)
        #expect(TaskMove.derivedBranch(id: "CC-5", title: title, mode: mode, branch: "task/CC-5-mine") == "task/CC-5-mine")
    }

    @Test func eachMoveSendsItsTypedFieldsTrimmedAndNothingElse() {
        func params(_ step: TaskMove.Step, _ typed: [TaskMove.Field: String] = [:]) -> BoardWrite.Params {
            var move = TaskMove(step: step, task: "CC-14", state: "In Progress", context: TaskMove.Context())
            for (field, text) in typed { move.set(field, text) }
            return move.params(board: board)
        }
        let at = "pow/cc-app"
        #expect(params(.start) == BoardWrite.Params(board: at, fields: .move(.start(task: "CC-14", branch: nil, checkout: nil))))
        #expect(
            params(.start, [.branch: " task/CC-14-x ", .checkout: "/Users/me/cc-app"])
                == BoardWrite.Params(board: at, fields: .move(.start(task: "CC-14", branch: "task/CC-14-x", checkout: "/Users/me/cc-app"))))
        #expect(params(.pause, [.reason: "  Waiting.  "]) == BoardWrite.Params(board: at, fields: .move(.pause(task: "CC-14", reason: "Waiting."))))
        #expect(params(.cancel, [.reason: "Dropped."]) == BoardWrite.Params(board: at, fields: .move(.cancel(task: "CC-14", reason: "Dropped."))))
        #expect(params(.handIn, [.note: "## Done\n"]) == BoardWrite.Params(board: at, fields: .move(.handIn(task: "CC-14", note: "## Done"))))
        #expect(params(.renew) == BoardWrite.Params(board: at, fields: .move(.renew(task: "CC-14"))))
        #expect(params(.sendBack, [.reason: "Fix it."]) == BoardWrite.Params(board: at, fields: .move(.sendBack(task: "CC-14", reason: "Fix it."))))
        #expect(
            params(.check(criterion: 2, checked: false)) == BoardWrite.Params(board: at, fields: .move(.check(task: "CC-14", criterion: 2, checked: false))))
        // The evidence, one link a line; an override only once the closing gate asked for one.
        #expect(
            params(.close, [.evidence: "https://a.example/1\n\nhttps://a.example/2 ", .override: "Not asked for."])
                == BoardWrite.Params(board: at, fields: .move(.close(task: "CC-14", evidence: ["https://a.example/1", "https://a.example/2"], override: nil))))
    }

    @Test func touchIDNamesTheMoveTheTaskAndTheBoard() {
        let reasons = [TaskMove.Step.start, .pause, .cancel, .handIn, .renew, .sendBack, .check(criterion: 2, checked: true), .close].map {
            TaskMove(step: $0, task: "CC-14", state: "In Progress", context: TaskMove.Context()).authenticationReason(board: board)
        }
        #expect(reasons == [
            "start CC-14 on pow/cc-app", "pause CC-14 on pow/cc-app", "cancel CC-14 on pow/cc-app", "hand in CC-14 on pow/cc-app",
            "renew the grant of CC-14 on pow/cc-app", "send back CC-14 on pow/cc-app", "check criterion 2 of CC-14 on pow/cc-app",
            "close CC-14 on pow/cc-app",
        ])
    }

    // MARK: - The fields the board requires

    @Test func aReasonANoteAndABranchSayWhatTheyNeedBeforeTouchIDIsAsked() {
        func sheet(_ step: TaskMove.Step, _ typed: [TaskMove.Field: String] = [:]) -> WriteSheet {
            WriteSheetPresenter.sheet(MoveFixtures.move(step, state: "In Progress", typed: typed), recorder: nil, state: .ready(note: nil))
        }
        // Cancel asks why, as the console does, and waits for it.
        let cancel = sheet(.cancel)
        #expect(cancel.fields.map(\.label) == ["Why is this being dropped?"])
        #expect(cancel.fields.first?.placeholder == "Marketing pulled the campaign")
        #expect(cancel.fields.first?.voiceOver == "Why is this being dropped?, required")
        #expect(!cancel.canConfirm && cancel.confirm == "Cancel task" && cancel.cancel == "Keep the task")
        #expect(sheet(.cancel, [.reason: "   "]).canConfirm == false)
        #expect(sheet(.cancel, [.reason: "Marketing pulled the campaign."]).canConfirm)
        // Pause and send back ask what for, and what has to change.
        #expect(sheet(.pause).fields.map(\.label) == ["Why is it pausing?"])
        #expect(sheet(.sendBack).fields.map(\.label) == ["What has to change before it can pass?"])
        // A hand-in's note is the final report, several lines, and required.
        let handIn = sheet(.handIn)
        #expect(handIn.fields.map(\.key) == [.note] && handIn.fields.first?.isMultiline == true && !handIn.canConfirm)
        #expect(sheet(.handIn, [.note: "## Done\nThe room."]).canConfirm)
        // Too long a reason, a branch with spaces, a folder not from the root: each says its fix.
        let long = sheet(.pause, [.reason: String(repeating: "a", count: BoardWrite.moveReasonLength + 1)])
        #expect(long.fields.first?.isWrong == true && long.fields.first?.hint == "At most 500 characters: one line." && !long.canConfirm)
        let branch = sheet(.start, [.branch: "task/CC-14 the window"])
        #expect(branch.fields.first?.hint == "A branch name has no spaces." && !branch.canConfirm)
        let folder = sheet(.start, [.checkout: "Users/me"])
        #expect(folder.fields.last?.hint == "A path from the root, as /Users/you/cc-app." && !folder.canConfirm)
        // Renew asks for nothing.
        #expect(sheet(.renew).fields.isEmpty && sheet(.renew).canConfirm)
    }

    /// Each text a move sends is counted as the core and the board count it, in UTF-16 code units
    /// (CC-86): a character outside the first plane, as most emoji, counts two. A text at the limit
    /// in such characters is taken, and one a unit past it is refused while it is typed, where the
    /// core would refuse it only after Touch ID; counted in characters, each was taken.
    @Test func aMovesTextsAreCountedInUTF16CodeUnitsAsTheCoreCountsThem() {
        let wide = "\u{1F600}"
        #expect(wide.count == 1 && wide.utf16.count == 2)
        /// `prefix`, then wide characters, and an "a" when one unit is left: `units` UTF-16 units.
        func filled(_ prefix: String, to units: Int) -> String {
            let left = units - prefix.utf16.count
            return prefix + String(repeating: wide, count: left / 2) + (left % 2 == 1 ? "a" : "")
        }
        func problem(_ step: TaskMove.Step, _ field: TaskMove.Field, _ text: String) -> String? {
            var move = TaskMove(
                step: step, task: "CC-14", state: step == .close ? "In Review" : "In Progress",
                context: TaskMove.Context(qualityGate: "standard", criteria: 3, checked: 1))
            move.set(field, text)
            return move.problem(field)
        }
        let override = "The rename script moved them "
        let cases: [(TaskMove.Step, TaskMove.Field, String, Int)] = [
            (.pause, .reason, "", BoardWrite.moveReasonLength),
            (.sendBack, .reason, "", BoardWrite.moveReasonLength),
            (.start, .branch, "", BoardWrite.moveBranchLength),
            (.start, .checkout, "/", BoardWrite.moveCheckoutLength),
            (.close, .evidence, "https://a.example/", BoardWrite.closeEvidenceLength),
            (.close, .override, override, BoardWrite.overrideLength),
        ]
        for (step, field, prefix, limit) in cases {
            let atLimit = filled(prefix, to: limit)
            let past = filled(prefix, to: limit + 1)
            #expect(atLimit.utf16.count == limit && past.utf16.count == limit + 1 && past.count < limit)
            #expect(problem(step, field, atLimit) == nil, "\(field) of \(step) at \(limit) units")
            #expect(problem(step, field, past) != nil, "\(field) of \(step) at \(limit + 1) units")
        }
        // Each says its fix in the words it had.
        #expect(problem(.pause, .reason, filled("", to: 501)) == "At most 500 characters: one line.")
        #expect(problem(.start, .branch, filled("", to: 201)) == "At most 200 characters.")
        #expect(problem(.start, .checkout, filled("/", to: 1_001)) == "At most 1000 characters.")
        #expect(problem(.close, .override, filled(override, to: 1_001)) == "At most 1000 characters.")
        let link = filled("https://a.example/", to: 501)
        #expect(problem(.close, .evidence, link) == "\"\(link.prefix(60))\" is not a link: each line starts with https://.")
        // A hand-in's note was counted so already (CC-83).
        #expect(problem(.handIn, .note, filled("## Done\n", to: BoardWrite.moveNoteLength)) == nil)
        #expect(problem(.handIn, .note, filled("## Done\n", to: BoardWrite.moveNoteLength + 1)) != nil)
    }

    @Test func closeAsksForTheEvidenceOfTheQualityGateAndAnOverrideOnlyOnceTheGateAskedForOne() {
        var move = TaskMove(step: .close, task: "CC-14", state: "In Review", context: TaskMove.Context(qualityGate: "standard", criteria: 3, checked: 1))
        #expect(move.fields == [.evidence])
        #expect(move.isRequired(.evidence) && !move.isComplete)
        move.set(.evidence, "https://github.com/pow/cc-app/pull/41\ncapture.png")
        #expect(move.problem(.evidence) == "\"capture.png\" is not a link: each line starts with https://.")
        move.set(.evidence, "https://github.com/pow/cc-app/pull/41")
        #expect(move.isComplete)
        move.context.asksForOverride = true
        #expect(move.fields == [.evidence, .override] && !move.isComplete)
        move.set(.override, "Moved by hand.")
        #expect(move.problem(.override) == "At least four words a reader of the record can weigh.")
        move.set(.override, "The rename script moved them.")
        #expect(move.isComplete)
        // No quality gate: no evidence asked for.
        let plain = TaskMove(step: .close, task: "CC-14", state: "In Review", context: TaskMove.Context())
        #expect(!plain.isRequired(.evidence) && plain.isComplete)
    }

    // MARK: - The review

    @Test func theReviewOffersCheckOnEachCriterionByItsPlaceOnTheBoard() throws {
        let review = PageFixtures.completeTask("review")
        let page = try page(review)
        let row = try #require(moves(page))
        #expect(row.title == "Waiting for review.")
        #expect(row.lines == [
            "Check each criterion below, then close it with the evidence, or send it back with what has to change. "
                + "Checking and closing are a reviewer's acts, for a person signed in: Sign in… in CC's menu."
        ])
        let rows = try criteria(page)
        #expect(rows.map { $0.decisions.map(\.text) } == [["Uncheck"], ["Check"], ["Check"]])
        let steps = try rows.map { try taskMove($0.decisions.first).step }
        #expect(steps == [.check(criterion: 1, checked: false), .check(criterion: 2, checked: true), .check(criterion: 3, checked: true)])
        #expect(
            rows[1].decisions.first?.voiceOver
                == "Check criterion 2 of CC-14. Opens a sheet that says to sign in first: a person signed in on this Mac does it")
        // A blank criterion before it left the list: the board's place, as the core says it.
        var gapped = review
        gapped.criteria.rows[1].n = 3
        gapped.criteria.rows[2].n = 4
        let places = try criteria(try self.page(gapped)).map { try taskMove($0.decisions.first).step }
        #expect(places == [.check(criterion: 1, checked: false), .check(criterion: 3, checked: true), .check(criterion: 4, checked: true)])
        // A task in any other state offers no check.
        #expect(try criteria(try self.page(task("In Progress"))).allSatisfy(\.decisions.isEmpty))
    }

    @Test func aReviewersMoveSaysSignInAndSendsNothing() async throws {
        for name in ["check", "close"] {
            let fixture = try #require(MoveFixtures.state(named: name))
            let sheet = fixture.screen
            #expect(sheet.confirm == nil && sheet.cancel == "Close", "\(name)")
            #expect(sheet.status?.tone == .warning)
            #expect(sheet.status?.text == (name == "check" ? "Sign in to check the criteria of CC-14." : "Sign in to close CC-14."))
            #expect(sheet.fields.allSatisfy { !$0.isEnabled })
            #expect(!sheet.canConfirm)
            #expect(
                sheet.facts.last == PageFact(label: "Recorded as", value: "A person of pow signed in on this Mac, with their own session. None is signed in."))

            let authenticator = WriteConfirmationTests.Authenticator()
            let sender = WriteConfirmationTests.Sender()
            let confirmation = WriteConfirmation(fixture.write, recorder: nil, authenticator: authenticator, sender: sender)
            confirmation.confirm()
            try await Task.sleep(for: .milliseconds(20))
            #expect(authenticator.asked.isEmpty && sender.sent.isEmpty)
            #expect(confirmation.state == .ready(note: nil))
        }
    }

    // MARK: - Confirmed, sent once

    @Test func whatIsTypedGoesIntoTheMoveTouchIDConfirmsAndItIsSentOnce() async throws {
        let authenticator = WriteConfirmationTests.Authenticator()
        let sender = WriteConfirmationTests.Sender(.done(recordedBy: nil, made: WriteMade(task: "CC-14")))
        let confirmation = WriteConfirmation(
            MoveFixtures.move(.pause, state: "In Progress"), recorder: nil, authenticator: authenticator, sender: sender)
        var changes = 0
        confirmation.onChange = { changes += 1 }
        // Nothing typed: no Touch ID.
        confirmation.confirm()
        try await Task.sleep(for: .milliseconds(20))
        #expect(authenticator.asked.isEmpty)
        confirmation.edit(.reason, "Waiting on the design review. ")
        #expect(changes == 1)
        #expect(confirmation.screen.fields.first?.text == "Waiting on the design review. ")
        #expect(confirmation.screen.canConfirm)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["pause CC-14 on pow/cc-app"])
        // Typed while Touch ID is asked: not taken.
        confirmation.edit(.reason, "Something else.")
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(sender.sent.map(\.params) == [BoardWrite.Params(board: "pow/cc-app", fields: .move(.pause(task: "CC-14", reason: "Waiting on the design review.")))])
        #expect(confirmation.screen.status?.text == "pow/cc-app paused CC-14: it is in Todo, and its grant went back.")
        #expect(confirmation.screen.fields.allSatisfy { !$0.isEnabled })
        confirmation.edit(.reason, "Again.")
        confirmation.confirm()
        try await Task.sleep(for: .milliseconds(20))
        #expect(sender.sent.count == 1)
    }

    @Test func startedTheSheetSaysTheBranchAndWhenTheGrantEnds() throws {
        let done = try #require(MoveFixtures.state(named: "start-done")).screen
        #expect(done.status?.tone == .success)
        #expect(done.status?.text == "pow/cc-app started CC-14 on task/CC-14-the-studio-window, recorded as owner@example.com.")
        #expect(done.status?.detail?.hasSuffix("CC starts no session: start it yourself, on this branch.") == true)
        #expect(done.status?.detail?.hasPrefix("The grant is valid until ") == true)
        #expect(done.confirm == nil && done.cancel == "Close")
        // A hand-in whose note the board did not keep says so.
        let kept = WriteSheetPresenter.sheet(
            MoveFixtures.move(.handIn, state: "In Progress", typed: [.note: "## Done"]), recorder: nil,
            state: .done(recordedBy: nil, made: WriteMade(task: "CC-14", noteKept: false)))
        #expect(kept.status?.tone == .warning)
        #expect(kept.status?.detail?.hasPrefix("The board moved it, but did not keep the note.") == true)
    }

    @Test(arguments: ["start-refused", "renew-refused", "send-back-illegal"])
    func aRefusedMoveShowsTheBoardsWordsWhole(_ name: String) throws {
        let fixture = try #require(MoveFixtures.state(named: name))
        guard case .refused(_, let message) = fixture.state else {
            Issue.record("not refused")
            return
        }
        let sheet = fixture.screen
        #expect(sheet.status?.tone == .danger)
        #expect(sheet.status?.text == "pow/cc-app refused it, in its words:")
        #expect(sheet.status?.detail == message)
        #expect(sheet.voiceOver == "pow/cc-app refused it, in its words: \(message)")
        #expect(sheet.confirm == nil)
    }

    // MARK: - What the Studio learns

    @Test func aMoveTeachesTheNameOnlyWhenItIsAnAddressAndItsRefusalIsNotTheDecisions() {
        var state = PageFixtures.state(.task, "content")
        let pause = MoveFixtures.move(.pause, state: "In Progress", typed: [.reason: "Waiting."])
        state.wrote(pause, .refused(http: 403, message: "A plan proved it."))
        #expect(state.decisions[board]?.refusal == nil)
        state.wrote(pause, .done(recordedBy: "machine:mac", made: nil))
        #expect(state.decisions[board]?.recordedBy == nil)
        state.wrote(pause, .done(recordedBy: "owner@example.com", made: nil))
        #expect(state.decisions[board]?.recordedBy == "owner@example.com")
    }

    @Test func everyMoveFixtureHasASheetThatSaysWhatItIs() {
        #expect(MoveFixtures.all.map(\.name) == [
            "start", "start-done", "start-refused", "start-bad-branch", "pause", "cancel", "hand-in", "hand-in-sending", "renew", "renew-refused",
            "send-back", "send-back-illegal", "check", "close", "check-signed-in", "close-signed-in", "close-override", "close-done",
            // CC-74: a cancel the board takes only from a person.
            "cancel-person", "cancel-sign-in",
            // CC-62: a close and a send-back on both ways.
            "close-looking", "close-cycle", "close-cycle-running", "close-cycle-done", "close-cycle-refused", "close-cycle-board-refused",
            "close-board-no-worktree", "send-back-cycle", "send-back-cycle-done", "send-back-board-no-checkout",
            // CC-83: a hand-in on both ways.
            "hand-in-cycle", "hand-in-cycle-running", "hand-in-cycle-done", "hand-in-cycle-refused", "hand-in-board-no-worktree",
        ])
        for fixture in MoveFixtures.all {
            let sheet = fixture.screen
            #expect(sheet.facts.first == PageFact(label: "Board", value: "pow/cc-app"), "\(fixture.name)")
            #expect(sheet.facts.contains { $0.label == "Task" }, "\(fixture.name)")
            let busy: Set<String> = ["hand-in-sending", "close-looking", "close-cycle-running", "hand-in-cycle-running"]
            #expect(sheet.isBusy == busy.contains(fixture.name), "\(fixture.name)")
            #expect(sheet.status == nil || !sheet.voiceOver.isEmpty, "\(fixture.name)")
            for field in sheet.fields {
                #expect(!field.label.isEmpty && !field.hint.isEmpty && field.voiceOver.hasPrefix(field.label), "\(fixture.name)")
            }
        }
    }
}
