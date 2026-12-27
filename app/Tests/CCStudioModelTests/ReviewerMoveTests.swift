import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// A reviewer's moves as the person signed in on this Mac (CC-40, with CC-37's sign-in): the
/// review's Check and Close go with the person's session, when they belong to the board's
/// organization, and wait for one otherwise; the sheet says who the board records; and a close
/// the closing gate refuses because files avoided the hook comes back to the same sheet with
/// the board's words and an override's field, which goes only once the person confirms again.
@Suite @MainActor struct ReviewerMoveTests {
    static let context = StudioFixtures.model(StudioState()).context
    let board = StudioFixtures.ccApp
    let email = "owner@example.com"

    /// Whoever is signed in: a member of `organization`, its owner or not.
    func person(_ organization: String = "pow", owner: Bool = true) -> SignedInPerson {
        SignedInPerson(
            base: "https://dash.commitcycle.com", email: email, memberships: [.init(organization: organization, isOwner: owner)],
            signedInAt: StudioFixtures.now)
    }

    /// The review page of CC-14, while the core runs, with `signedIn` signed in on this Mac.
    func review(signedIn: SignedInPerson?) throws -> PageScreen {
        var state = PageFixtures.state(.task, "content")
        let address = try #require(PageFixtures.place(.task).page)
        var read = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9))
        read.task = PageFixtures.completeTask("review")
        state.receive(read)
        state.signedIn = signedIn
        return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    func buttons(_ page: PageScreen) -> [DecisionButton] {
        page.sections.filter { $0.id == "moves" || $0.id == "criteria" }.flatMap(\.blocks).flatMap { block -> [DecisionButton] in
            guard case .rows(let rows) = block else { return [] }
            return rows.flatMap(\.decisions)
        }
    }

    /// The core's stand-in: it records each confirmed write and answers the next outcome given.
    final class Answers: WriteSending, @unchecked Sendable {
        private let lock = NSLock()
        private var held: [ConfirmedWrite] = []
        private var outcomes: [WriteOutcome]

        init(_ outcomes: [WriteOutcome]) {
            self.outcomes = outcomes
        }

        var sent: [ConfirmedWrite] { lock.withLock { held } }

        func send(_ write: ConfirmedWrite) async -> WriteOutcome {
            lock.withLock {
                held.append(write)
                return outcomes.isEmpty ? .failed(message: "nothing more to answer", sent: false) : outcomes.removeFirst()
            }
        }
    }

    // MARK: - Who a reviewer's move goes as

    @Test func signedInAsAMemberOfTheBoardsOrganizationTheReviewGoesAsThem() throws {
        let page = try review(signedIn: person())
        let reviewers = buttons(page).filter { $0.text != "Send back" }
        #expect(reviewers.map(\.text) == ["Close the task", "Uncheck", "Check", "Check"])
        for button in reviewers {
            #expect(button.write.decider == .person(email: email, ownsOrganization: true), "\(button.text)")
            #expect(button.voiceOver.hasSuffix("Opens a sheet to confirm it as \(email) with Touch ID or your Mac's password first"), "\(button.text)")
        }
        // Send back is the paired Mac's, with the machine key, whoever is signed in.
        #expect(buttons(page).first { $0.text == "Send back" }?.write.decider == .pairedMac)
        let moves = try #require(page.sections.first { $0.id == "moves" })
        guard case .rows(let rows) = moves.blocks.first else { throw CancellationError() }
        #expect(rows.first?.lines.first?.hasSuffix("You check and close it as \(email), with your own session.") == true)
    }

    @Test func signedInAsSomebodyOfAnotherOrganizationOrNobodyTheReviewWaitsForAPerson() throws {
        for signedIn in [nil, person("acme")] {
            let page = try review(signedIn: signedIn)
            #expect(buttons(page).allSatisfy { $0.write.decider == .pairedMac }, "\(String(describing: signedIn))")
            let close = try #require(buttons(page).first { $0.text == "Close the task" })
            let sheet = WriteSheetPresenter.sheet(close.write, recorder: email, state: .ready(note: nil))
            #expect(sheet.confirm == nil && !sheet.canConfirm)
            #expect(sheet.status?.text == "Sign in to close CC-14.")
        }
    }

    @Test func aMoveOfTheMachineKeyIsThePairedMacsWhateverIsAsked() {
        let pause = MoveFixtures.move(.pause, state: "In Progress", typed: [.reason: "Waiting."], decider: MoveFixtures.person)
        #expect(pause.decider == .pairedMac)
        #expect(pause.authenticationReason == "pause CC-14 on pow/cc-app")
        // The credential column: a reviewer's two carry the person's session, the other six the machine key.
        let moves: [BoardWrite.Action] = [.taskStart, .taskPause, .taskCancel, .taskHandIn, .taskRenew, .taskSendBack, .taskCheck, .taskClose]
        #expect(moves.map(\.credential) == [.machine, .machine, .machine, .machine, .machine, .machine, .person, .person])
    }

    // MARK: - The sheet as the person

    @Test func theCheckSheetAsThePersonNamesThemAndSendsOnceBehindTouchID() async throws {
        let fixture = try #require(MoveFixtures.state(named: "check-signed-in"))
        let sheet = fixture.screen
        #expect(sheet.confirm == "Check" && sheet.canConfirm && sheet.cancel == "Cancel")
        #expect(sheet.status == nil)
        #expect(sheet.lede == "CC sends this to pow/cc-app once, as \(email), after Touch ID or your Mac's password. Nothing is sent before.")
        #expect(sheet.facts.last == PageFact(label: "Recorded as", value: "\(email): you, with your own session"))

        let authenticator = WriteConfirmationTests.Authenticator()
        let answers = Answers([.done(recordedBy: nil, made: WriteMade(task: "CC-14"))])
        let confirmation = WriteConfirmation(fixture.write, recorder: email, authenticator: authenticator, sender: answers)
        confirmation.confirm()
        try await until { !authenticator.asked.isEmpty }
        #expect(authenticator.asked == ["check criterion 2 of CC-14 on pow/cc-app as \(email)"])
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(answers.sent.map(\.params) == [
            BoardWrite.Params(board: "pow/cc-app", fields: .move(.check(task: "CC-14", criterion: 2, checked: true)))
        ])
        #expect(answers.sent.first?.params?.action.credential == .person)
        #expect(confirmation.screen.status?.text == "pow/cc-app checked criterion 2 of CC-14, recorded as \(email).")
    }

    // MARK: - The closing gate's override

    @Test func aCloseTheGateRefusesForFilesThatAvoidedTheHookAsksForAnOverrideAndSendsItOnlyWhenConfirmedAgain() async throws {
        let write = MoveFixtures.move(.close, state: "In Review", typed: [.evidence: "https://github.com/pow/cc-app/pull/41"], decider: MoveFixtures.person)
        let events = MoveFixtures.eventsRefusal
        let authenticator = WriteConfirmationTests.Authenticator()
        let answers = Answers([
            .refused(http: 422, message: events, failures: [BoardWrite.Failure(field: "events", message: events)]),
            .done(recordedBy: nil, made: WriteMade(task: "CC-14")),
        ])
        let confirmation = WriteConfirmation(write, recorder: email, authenticator: authenticator, sender: answers)
        #expect(confirmation.screen.fields.map(\.key) == [.evidence])
        confirmation.confirm()
        try await until { !authenticator.asked.isEmpty }
        authenticator.answer(.passed)
        try await until { answers.sent.count == 1 && confirmation.state == .ready(note: nil) }

        // The same sheet, waiting again: the board's words, and the override's field, required.
        var sheet = confirmation.screen
        #expect(sheet.status?.tone == .warning)
        #expect(sheet.status?.detail == events)
        #expect(sheet.status?.text.hasPrefix("pow/cc-app's closing gate refused it, in its words.") == true)
        #expect(sheet.fields.map(\.key) == [.evidence, .override])
        #expect(sheet.fields.last?.isRequired == true && sheet.fields.last?.isEnabled == true)
        #expect(!sheet.canConfirm && sheet.confirm == "Close the task")
        // Nothing more goes on its own: a press without an override sends nothing.
        confirmation.confirm()
        try await Task.sleep(for: .milliseconds(20))
        #expect(authenticator.asked.count == 1 && answers.sent.count == 1)

        confirmation.edit(.override, "A rename.")
        sheet = confirmation.screen
        #expect(sheet.fields.last?.isWrong == true && !sheet.canConfirm)
        let reason = "The view was renamed by a script, by hand."
        confirmation.edit(.override, reason)
        #expect(confirmation.screen.canConfirm)
        confirmation.confirm()
        try await until { authenticator.asked.count == 2 }
        #expect(authenticator.asked.last == "close CC-14 on pow/cc-app as \(email)")
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(answers.sent.map(\.params) == [
            BoardWrite.Params(board: "pow/cc-app", fields: .move(.close(task: "CC-14", evidence: ["https://github.com/pow/cc-app/pull/41"], override: nil))),
            BoardWrite.Params(board: "pow/cc-app", fields: .move(.close(task: "CC-14", evidence: ["https://github.com/pow/cc-app/pull/41"], override: reason))),
        ])
        #expect(confirmation.screen.status?.text == "pow/cc-app closed CC-14: it is Done, recorded as \(email).")
    }

    @Test func aCloseRefusedForAnythingElseIsTheBoardsWordsAndAsksForNoOverride() async throws {
        let write = MoveFixtures.move(.close, state: "In Review", typed: [.evidence: "https://github.com/pow/cc-app/pull/41"], decider: MoveFixtures.person)
        let open = "#41 is still open. Merge before closing."
        let authenticator = WriteConfirmationTests.Authenticator()
        let answers = Answers([.refused(http: 422, message: open, failures: [BoardWrite.Failure(field: "prs", message: open)])])
        let confirmation = WriteConfirmation(write, recorder: email, authenticator: authenticator, sender: answers)
        confirmation.confirm()
        try await until { !authenticator.asked.isEmpty }
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(confirmation.state == .refused(http: 422, message: open))
        #expect(confirmation.screen.status == WriteSheetStatus(tone: .danger, text: "pow/cc-app refused it, in its words:", detail: open))
        #expect(confirmation.screen.confirm == nil && confirmation.screen.fields.map(\.key) == [.evidence])
    }

    @Test func aSessionTheBoardNoLongerTakesSaysToSignInAgain() {
        let write = MoveFixtures.move(.check(criterion: 1, checked: true), state: "In Review", decider: MoveFixtures.person)
        let sheet = WriteSheetPresenter.sheet(write, recorder: email, state: .refused(http: 401, message: "That session is not valid any more. Sign in again."))
        #expect(sheet.status?.tone == .danger)
        #expect(sheet.status?.text == "pow/cc-app no longer takes the session of \(email) on this Mac: sign in again to do this.")
        #expect(sheet.status?.detail == "That session is not valid any more. Sign in again.")
    }

    @Test func theCatalogDrawsTheOverrideAndTheCloseAsThePerson() throws {
        let override = try #require(MoveFixtures.state(named: "close-override")).screen
        #expect(override.fields.map(\.key) == [.evidence, .override] && override.canConfirm)
        #expect(override.status?.detail == MoveFixtures.eventsRefusal)
        let done = try #require(MoveFixtures.state(named: "close-done")).screen
        #expect(done.status?.text == "pow/cc-app closed CC-14: it is Done, recorded as \(email).")
        #expect(done.confirm == nil && done.cancel == "Close")
    }

    /// Lets the confirmation's work run until `condition` holds.
    func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
            await Task.yield()
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
