import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// A session's start through the confirmation (CC-60): the core's `session.start` is asked once,
/// with what the sheet showed, and only after Touch ID passed; a cancelled Touch ID asks nothing;
/// a fetch that failed leaves the sheet waiting with git's words and the origin/main held, which
/// goes only once Touch ID passes again; and each answer and error is what the sheet says.
@MainActor @Suite struct SessionStartLinkTests {
    /// A core that answers each start with the next of `answers`, or fails it with `error`, and
    /// keeps what it was asked.
    final class Core: CoreCalling, @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [SessionStart.Result]
        private let error: (any Error)?
        private var asked: [(method: String, params: SessionStart.Params?)] = []

        init(answers: [SessionStart.Result] = [], error: (any Error)? = nil) {
            self.answers = answers
            self.error = error
        }

        var methods: [String] { lock.withLock { asked.map(\.method) } }
        var starts: [SessionStart.Params] { lock.withLock { asked.compactMap(\.params) } }

        func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
            lock.withLock { asked.append((Method.name, params as? SessionStart.Params)) }
            #expect(timeout == .seconds(60))
            if let error { throw error }
            let next: SessionStart.Result? = lock.withLock { answers.isEmpty ? nil : answers.removeFirst() }
            return try #require(next as? Method.Result)
        }
    }

    /// Touch ID's stand-in: it answers each ask with the next of `answers`, and counts the asks.
    final class Authenticator: WriteAuthenticating, @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [WriteAuthentication]
        private var reasons: [String] = []

        init(_ answers: [WriteAuthentication]) {
            self.answers = answers
        }

        var asked: [String] { lock.withLock { reasons } }

        func authenticate(reason: String) async -> WriteAuthentication {
            lock.withLock {
                reasons.append(reason)
                return answers.isEmpty ? .cancelled : answers.removeFirst()
            }
        }
    }

    /// Waits until the confirmation leaves the states of Touch ID and the start on its way.
    func settled(_ confirmation: WriteConfirmation) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while confirmation.state == .authenticating || confirmation.state == .sending {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func aConfirmedStartAsksTheCoreOnceWithWhatTheSheetShowed() async throws {
        let core = Core(answers: [SessionStartFixtures.started])
        let touchID = Authenticator([.passed])
        let confirmation = WriteConfirmation(
            SessionStartFixtures.start, recorder: nil, authenticator: touchID, sender: CoreWriter(core: core))
        #expect(core.methods.isEmpty)
        confirmation.confirm()
        try await settled(confirmation)
        #expect(touchID.asked == ["start a session for CC-60 on pow/cc-app"])
        #expect(core.methods == ["session.start"])
        #expect(core.starts == [SessionStartFixtures.params])
        #expect(confirmation.state == .done(recordedBy: nil, made: SessionStartFixtures.made(SessionStartFixtures.started)))
        // A second press asks nothing more.
        confirmation.confirm()
        #expect(core.methods == ["session.start"])
        #expect(confirmation.screen.opens?.place == .session(SessionStartFixtures.ccApp, "CC-60"))
    }

    @Test func aCancelledOrFailedTouchIDStartsNothing() async throws {
        let core = Core(answers: [SessionStartFixtures.started])
        let touchID = Authenticator([.cancelled, .failed("Too many attempts.")])
        let confirmation = WriteConfirmation(
            SessionStartFixtures.start, recorder: nil, authenticator: touchID, sender: CoreWriter(core: core))
        confirmation.confirm()
        try await settled(confirmation)
        #expect(confirmation.state == .ready(note: "Touch ID was cancelled, so nothing was sent."))
        confirmation.confirm()
        try await settled(confirmation)
        #expect(touchID.asked.count == 2)
        #expect(core.methods.isEmpty)
        confirmation.cancel()
        #expect(confirmation.state == .cancelled && core.methods.isEmpty)
    }

    @Test func aFailedFetchWaitsForTouchIDAgainBeforeTheOriginMainHeldIsUsed() async throws {
        let core = Core(answers: [SessionStartFixtures.fetchFailed, SessionStartFixtures.started])
        let touchID = Authenticator([.passed, .passed])
        let confirmation = WriteConfirmation(
            SessionStartFixtures.start, recorder: nil, authenticator: touchID, sender: CoreWriter(core: core))
        var outcomes: [WriteOutcome] = []
        confirmation.onOutcome = { outcomes.append($0) }
        confirmation.confirm()
        try await settled(confirmation)
        // Nothing was made: the sheet waits again, with git's words and the second choice.
        #expect(confirmation.state == .ready(note: nil))
        #expect(core.starts.map(\.kind) == [.start])
        let sheet = confirmation.screen
        #expect(sheet.confirm == "Start from the origin/main this checkout already has")
        #expect(sheet.status?.text == "git could not fetch origin's main, so nothing was made. In git's words:")
        #expect(sheet.status?.detail?.hasPrefix("git@github.com: Permission denied (publickey).") == true)
        #expect(sheet.facts.contains { $0.label == "Worktree" && $0.value.contains("(6d5df08)") })
        // It never goes by itself: only a press, and Touch ID again.
        try await Task.sleep(for: .milliseconds(50))
        #expect(core.methods.count == 1 && touchID.asked.count == 1)
        confirmation.confirm()
        try await settled(confirmation)
        #expect(touchID.asked.last == "start a session for CC-60 on pow/cc-app from the origin/main this checkout already has")
        #expect(core.starts.map(\.kind) == [.start, .fromHeldMain])
        #expect(core.starts.last.map { try? JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) as? [String: Any] }??["skip_fetch"] as? Bool == true)
        #expect(confirmation.state == .done(recordedBy: nil, made: SessionStartFixtures.made(SessionStartFixtures.started)))
        #expect(outcomes.count == 2)
    }

    @Test func aFetchThatFailedWithNoOriginMainHeldEndsTheStart() async throws {
        var answer = SessionStartFixtures.fetchFailed
        answer.originMain = nil
        let core = Core(answers: [answer])
        let confirmation = WriteConfirmation(
            SessionStartFixtures.start, recorder: nil, authenticator: Authenticator([.passed]), sender: CoreWriter(core: core))
        confirmation.confirm()
        try await settled(confirmation)
        #expect(confirmation.state == .done(recordedBy: nil, made: SessionStartFixtures.made(answer)))
        #expect(confirmation.screen.confirm == nil && confirmation.screen.opens == nil)
        #expect(
            confirmation.screen.status?.text
                == "git could not fetch origin's main, and this checkout has no origin/main to start from: nothing was made. In git's words:")
    }

    @Test func aRefusalOfTheCoreRanNothingButATimeoutMayHaveStartedIt() async throws {
        func ended(_ error: any Error) async throws -> WriteConfirmationState {
            let confirmation = WriteConfirmation(
                SessionStartFixtures.start, recorder: nil, authenticator: Authenticator([.passed]), sender: CoreWriter(core: Core(error: error)))
            confirmation.confirm()
            try await settled(confirmation)
            return confirmation.state
        }
        #expect(
            try await ended(CoreProcess.Failure.refused(CoreError(code: .invalidParams, message: "$.params.cycle is not in the expected form.")))
                == .failed(message: "$.params.cycle is not in the expected form.", sent: false))
        #expect(
            try await ended(CoreProcess.Failure.refused(CoreError(code: .timeout, message: "Took too long.")))
                == .failed(message: "Took too long. The session may have started: Agent sessions shows it if it did.", sent: true))
        guard case .failed(let message, let sent) = try await ended(CoreSupervisor.Failure.notReady) else {
            Issue.record("not failed")
            return
        }
        #expect(!sent && message.hasSuffix("Nothing ran."))
    }

    @Test func withNoCoreNothingStarts() async throws {
        let confirmation = WriteConfirmation(
            SessionStartFixtures.start, recorder: nil, authenticator: Authenticator([.passed]), sender: CoreWriter(core: nil))
        confirmation.confirm()
        try await settled(confirmation)
        #expect(confirmation.state == .failed(message: "CC's core is not running, so nothing was sent.", sent: false))
    }

    @Test func theSheetsOpenTheSessionClosesItOntoTheSessionsPlace() async throws {
        let studio = StudioFixtures.model(SessionStartFixtures.taskPage(state: "Todo"))
        let desk = WriteDesk(authenticator: Authenticator([.passed]), sender: CoreWriter(core: Core(answers: [SessionStartFixtures.started])), studio: studio)
        let confirmation = try #require(desk.propose(SessionStartFixtures.start))
        confirmation.confirm()
        try await settled(confirmation)
        // The Studio keeps how it ended, for the task's page and the session's.
        #expect(studio.state.sessionStart(SessionStartFixtures.ccApp, task: "CC-60") == .answered(SessionStartFixtures.started))
        confirmation.openPlace()
        #expect(desk.current == nil)
        #expect(studio.state.page == .session(SessionStartFixtures.ccApp, "CC-60"))
    }
}
