import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// The one place a decision made in the app goes through (CC-29): the sheet shows what it
/// is, Touch ID or the Mac's password confirms it, and only then is it sent, once. Cancel,
/// Escape, a cancelled or failed Touch ID send nothing.
@Suite @MainActor struct WriteConfirmationTests {
    /// Touch ID's stand-in: it answers what the test says, when the test says, and records
    /// each reason it was asked with.
    final class Authenticator: WriteAuthenticating, @unchecked Sendable {
        private let lock = NSLock()
        private var reasons: [String] = []
        private var waiting: [CheckedContinuation<WriteAuthentication, Never>] = []

        var asked: [String] { lock.withLock { reasons } }

        func authenticate(reason: String) async -> WriteAuthentication {
            await withCheckedContinuation { continuation in
                lock.withLock {
                    reasons.append(reason)
                    waiting.append(continuation)
                }
            }
        }

        /// Answers the oldest ask still waiting.
        func answer(_ answer: WriteAuthentication) {
            let next = lock.withLock { waiting.isEmpty ? nil : waiting.removeFirst() }
            next?.resume(returning: answer)
        }
    }

    /// The core's stand-in: it records each confirmed write and answers `outcome`.
    final class Sender: WriteSending, @unchecked Sendable {
        private let lock = NSLock()
        private var held: [ConfirmedWrite] = []
        let outcome: WriteOutcome

        init(_ outcome: WriteOutcome = .done(recordedBy: "owner@example.com")) {
            self.outcome = outcome
        }

        var sent: [ConfirmedWrite] { lock.withLock { held } }

        func send(_ write: ConfirmedWrite) async -> WriteOutcome {
            lock.withLock { held.append(write) }
            return outcome
        }
    }

    let write = WriteFixtures.approve

    @Test func theSheetShowsTheBoardTheActionTheTargetTheFieldsTheReasonAndTheNameTheBoardRecords() {
        let sheet = WriteSheetPresenter.sheet(write, recorder: nil, state: .ready(note: nil))
        #expect(sheet.title == "Approve REQ-88?")
        #expect(sheet.lede == "CC sends this to pow/commitcycle once, after Touch ID or your Mac's password. Nothing is sent before.")
        #expect(sheet.facts.map(\.label) == ["Board", "Action", "Request", "Task", "Reason", "Otherwise", "Asked by", "Open for", "Recorded as"])
        #expect(sheet.facts.map(\.value) == [
            "pow/commitcycle",
            "Approve the access request",
            "REQ-88: CC-1431 asks to write in Database schema (schema)",
            "CC-1431 · Show a zone's risk in the task drawer",
            "The drawer reads the zone's risk from a new column.",
            "Read it from the zone map instead.",
            "agent@example.com",
            "Until CC-1431 closes",
            "Whoever paired this Mac with pow/commitcycle, via mac. CC does not know their address: the board does not say it when a Mac is paired.",
        ])
        #expect(sheet.confirm == "Approve" && sheet.cancel == "Cancel")
        #expect(sheet.status == nil && !sheet.isBusy && sheet.canCancel)

        let deny = WriteSheetPresenter.sheet(WriteFixtures.deny, recorder: "owner@example.com", state: .ready(note: nil))
        #expect(deny.title == "Deny REQ-88?" && deny.confirm == "Deny")
        #expect(deny.facts.first { $0.label == "Action" }?.value == "Deny the access request")
        #expect(deny.facts.first { $0.label == "Decision" }?.value == "CC-1431 goes on without write access to schema")
        #expect(deny.facts.first { $0.label == "Recorded as" }?.value == "owner@example.com, via mac: who paired this Mac with pow/commitcycle")
        #expect(!deny.facts.contains { $0.label == "Open for" })
    }

    @Test func approveAsksForTouchIDNamingTheActionAndTheBoardAndSendsOnceItPassedOnce() async throws {
        let authenticator = Authenticator()
        let sender = Sender()
        let confirmation = WriteConfirmation(write, recorder: nil, authenticator: authenticator, sender: sender)
        var outcomes: [WriteOutcome] = []
        confirmation.onOutcome = { outcomes.append($0) }
        confirmation.confirm()
        #expect(confirmation.state == .authenticating)
        #expect(confirmation.screen.isBusy && confirmation.screen.status?.text == "Waiting for Touch ID or your Mac's password…")
        // A second press while Touch ID is asked asks nothing more.
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["approve access request REQ-88 on pow/commitcycle"])
        #expect(sender.sent.isEmpty)

        authenticator.answer(.passed)
        try await until { confirmation.state == .done(recordedBy: "owner@example.com") }
        #expect(sender.sent.map(\.params) == [.decide(board: "pow/commitcycle", request: "REQ-88", decision: .approved)])
        #expect(outcomes == [.done(recordedBy: "owner@example.com")])
        #expect(confirmation.screen.status?.text == "pow/commitcycle approved REQ-88, recorded as owner@example.com.")
        #expect(confirmation.screen.confirm == nil && confirmation.screen.cancel == "Close")
        // Pressed again once it ended, nothing more is sent.
        confirmation.confirm()
        try await Task.sleep(for: .milliseconds(20))
        #expect(sender.sent.count == 1 && authenticator.asked.count == 1)
    }

    @Test func cancelOrEscapeBeforeTouchIDSendsNothingAndClosesTheSheet() async throws {
        let authenticator = Authenticator()
        let sender = Sender()
        let confirmation = WriteConfirmation(write, recorder: nil, authenticator: authenticator, sender: sender)
        var closed: [WriteOutcome?] = []
        confirmation.onClose = { closed.append($0) }
        confirmation.cancel()
        #expect(confirmation.state == .cancelled)
        #expect(closed == [nil])
        confirmation.confirm()
        try await Task.sleep(for: .milliseconds(20))
        #expect(authenticator.asked.isEmpty && sender.sent.isEmpty)
    }

    @Test(arguments: [
        (WriteAuthentication.cancelled, "Touch ID was cancelled, so nothing was sent."),
        (.failed("Authentication failed."), "Touch ID or the password did not pass, so nothing was sent. Authentication failed."),
    ])
    func aCancelledOrFailedTouchIDSendsNothingAndTheSheetWaitsAgain(_ answer: WriteAuthentication, _ note: String) async throws {
        let authenticator = Authenticator()
        let sender = Sender()
        let confirmation = WriteConfirmation(write, recorder: nil, authenticator: authenticator, sender: sender)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(answer)
        try await until { confirmation.state == .ready(note: note) }
        #expect(sender.sent.isEmpty)
        #expect(confirmation.screen.status == WriteSheetStatus(tone: .warning, text: note, detail: nil))
        #expect(confirmation.screen.confirm == "Approve")
    }

    @Test func cancelWhileTouchIDIsAskedSendsNothingEvenWhenItThenPasses() async throws {
        let authenticator = Authenticator()
        let sender = Sender()
        let confirmation = WriteConfirmation(write, recorder: nil, authenticator: authenticator, sender: sender)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        confirmation.cancel()
        #expect(confirmation.state == .cancelled)
        authenticator.answer(.passed)
        try await Task.sleep(for: .milliseconds(30))
        #expect(sender.sent.isEmpty)
        #expect(confirmation.state == .cancelled)
    }

    @Test func aWriteOnItsWayCannotBeCancelledAndARefusalShowsTheBoardsWordsWhole() async throws {
        final class SlowSender: WriteSending, @unchecked Sendable {
            let gate = AsyncStream<Void>.makeStream()
            func send(_ write: ConfirmedWrite) async -> WriteOutcome {
                for await _ in gate.stream { break }
                return .refused(http: 403, message: WriteFixtures.teamBoardRefusal)
            }
        }
        let authenticator = Authenticator()
        let sender = SlowSender()
        let confirmation = WriteConfirmation(write, recorder: nil, authenticator: authenticator, sender: sender)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { confirmation.state == .sending }
        #expect(!confirmation.screen.canCancel)
        confirmation.cancel()
        #expect(confirmation.state == .sending)
        sender.gate.continuation.yield()
        try await until { confirmation.state == .refused(http: 403, message: WriteFixtures.teamBoardRefusal) }
        #expect(confirmation.screen.status?.text == "pow/commitcycle refused it, in its words:")
        #expect(confirmation.screen.status?.detail == WriteFixtures.teamBoardRefusal)
        #expect(WriteFixtures.teamBoardRefusal.count > 500)
    }

    @Test func theDeskHoldsOneConfirmationAtATimeAndTellsTheStudioHowItEnded() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.refused(http: 403, message: WriteFixtures.teamBoardRefusal))
        let studio = StudioFixtures.model(PageFixtures.state(.requests, "content"))
        let desk = WriteDesk(authenticator: authenticator, sender: sender, studio: studio)
        var opened = 0
        var closed: [WriteConfirmation] = []
        desk.onOpen = { _ in opened += 1 }
        desk.onClose = { closed.append($0) }
        let first = try #require(desk.propose(write))
        // No second while one is open: never a batch.
        #expect(desk.propose(WriteFixtures.deny) == nil)
        #expect(opened == 1)
        first.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { first.state.isOver }
        #expect(studio.state.decisions[StudioFixtures.commitcycle]?.refusal == WriteFixtures.teamBoardRefusal)
        #expect(desk.current === first)
        #expect(closed.isEmpty)
        first.cancel()
        #expect(desk.current == nil)
        #expect(closed.count == 1 && closed.first === first)
        first.cancel()
        #expect(closed.count == 1)
        #expect(desk.propose(WriteFixtures.deny) != nil)
        #expect(sender.sent.count == 1)
    }

    @Test func aDoneDecisionTeachesTheStudioTheNameTheBoardRecordsAndAnotherKeyForgetsIt() {
        var state = PageFixtures.state(.requests, "content")
        state.wrote(write, .done(recordedBy: "owner@example.com"))
        #expect(state.decisions[StudioFixtures.commitcycle] == BoardDecisions(recordedBy: "owner@example.com"))
        // No answer: nothing learned.
        state.wrote(write, .failed(message: "No answer.", sent: true))
        #expect(state.decisions[StudioFixtures.commitcycle] == BoardDecisions(recordedBy: "owner@example.com"))
        // A refusal that is not a 403 is the request's, not the board's.
        state.wrote(write, .refused(http: 422, message: "REQ-88 was already approved by owner@example.com."))
        #expect(state.decisions[StudioFixtures.commitcycle]?.refusal == nil)
        state.keyStored(StudioFixtures.commitcycle)
        #expect(state.decisions[StudioFixtures.commitcycle] == nil)
    }

    /// CC-65: a session's start runs claude or codex. While the app names both, the sheet offers
    /// the engine, and the confirmation changes it only while the sheet waits, and only between
    /// the two the app named; what Touch ID confirms is what the core is sent.
    @Test func aStartsEngineIsChosenOnlyWhileTheSheetWaitsAndOnlyBetweenTheProgramsNamed() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.done(recordedBy: nil, made: SessionStartFixtures.made(SessionStartFixtures.startedCodex)))
        let confirmation = WriteConfirmation(SessionStartFixtures.startEngines, recorder: nil, authenticator: authenticator, sender: sender)
        #expect(confirmation.screen.engines.map(\.text) == ["Claude Code", "Codex"])
        #expect(confirmation.screen.engines.map(\.isSelected) == [true, false])
        #expect(confirmation.screen.engines.allSatisfy { $0.isEnabled })
        confirmation.choose(engine: .codex)
        #expect(confirmation.screen.engines.map(\.isSelected) == [false, true])
        guard case .session(let chosen) = confirmation.write.kind else {
            Issue.record("the write is no start")
            return
        }
        #expect(chosen.params.engine == .codex && chosen.params.program == SessionStartFixtures.codex)
        #expect(chosen.params.codex == SessionStartFixtures.codex && chosen.params.claude == nil)
        #expect(confirmation.screen.facts.contains { $0.label == "codex" && $0.value == SessionStartFixtures.codex })
        #expect(!confirmation.screen.facts.contains { $0.label == "claude" })

        confirmation.confirm()
        // While Touch ID is asked, the engine is not chosen again.
        confirmation.choose(engine: .claude)
        #expect(confirmation.screen.engines.allSatisfy { !$0.isEnabled })
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["start a Codex session for CC-60 on pow/cc-app"])
        #expect(sender.sent.isEmpty)
        authenticator.answer(.passed)
        try await until { sender.sent.count == 1 }
        #expect(sender.sent.map(\.call) == [.sessionStart(chosen.params)])
        try await until { confirmation.state.isOver }
        #expect(confirmation.screen.engines.allSatisfy { !$0.isEnabled })
        #expect(confirmation.screen.status?.detail?.hasPrefix("codex runs in herdr-core's terminal t5") == true)

        // With one program named, no engine is offered, and none is chosen.
        let single = WriteConfirmation(SessionStartFixtures.start, recorder: nil, authenticator: Authenticator(), sender: Sender())
        #expect(single.screen.engines.isEmpty)
        single.choose(engine: .codex)
        #expect(single.write == SessionStartFixtures.start)
        // Nor on any other write.
        let decision = WriteConfirmation(write, recorder: nil, authenticator: Authenticator(), sender: Sender())
        decision.choose(engine: .codex)
        #expect(decision.write == write && decision.screen.engines.isEmpty)
    }

    @Test func everyFixtureStateHasASheetThatSaysWhereItIs() {
        #expect(WriteFixtures.all.map(\.name) == [
            "ready", "ready-deny", "touch-id-cancelled", "authenticating", "sending", "done", "refused", "failed",
            "team-ready", "team-ready-deny", "team-owner-check", "team-placeholder", "team-placeholder-owner", "team-sending",
            "team-done", "team-session-ended",
        ])
        for fixture in WriteFixtures.all {
            let sheet = fixture.screen
            #expect(!sheet.facts.isEmpty, "\(fixture.name)")
            #expect(sheet.isBusy == ["authenticating", "sending", "team-sending"].contains(fixture.name), "\(fixture.name)")
            #expect(sheet.canCancel == !["sending", "team-sending"].contains(fixture.name), "\(fixture.name)")
            #expect(
                (sheet.confirm == nil)
                    == ["done", "refused", "failed", "team-owner-check", "team-placeholder", "team-done", "team-session-ended"]
                    .contains(fixture.name), "\(fixture.name)")
        }
        #expect(WriteFixtures.state(named: "failed")?.screen.status?.text == "No answer came back that CC can read.")
    }
}
