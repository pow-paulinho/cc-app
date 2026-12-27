import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// A new project and a repository reach the core's `account.write` only from the writer of a
/// confirmed write, as a board's write reaches `board.write` (CC-75); and who the person is is
/// read only by the Account window's flow. Every source file of the app is read for it.
@Suite struct OnlyTheConfirmationMakesAProjectTests {
    typealias Sources = OnlyTheConfirmationWritesTests

    @Test func theCoresAccountWriteIsCalledOnlyByTheWriterOfAConfirmedWrite() throws {
        // Not \b: Unicode's word boundaries keep "core.sendAccountWrite" one word.
        let calls = try Sources.naming(#"(^|[^A-Za-z0-9_])sendAccountWrite\s*\("#)
        #expect(calls == ["CCCoreLink/Account.swift", "CCPairing/WriteLink.swift"])
        let method = try Sources.naming(#"AccountWrite\.self"#)
        #expect(method == ["CCCoreLink/Account.swift", "CCCoreLink/Messages.swift"])
        let name = try Sources.naming(#""account\.write""#)
        #expect(name == ["CCCoreLink/Account.swift"])
        // The core's link calls the method with what it is handed.
        let link = try #require(try Sources.files().first { $0.path == "CCCoreLink/Account.swift" }?.text)
        #expect(link.contains("try await call(AccountWrite.self, params, timeout: timeout)"))
        // The writer calls it once, in the branch of a confirmed project write, with its params alone.
        let writer = try #require(try Sources.files().first { $0.path == "CCPairing/WriteLink.swift" }?.text)
        #expect(writer.components(separatedBy: "sendAccountWrite(").count == 2)
        let send = try #require(writer.range(of: "public func send(_ write: ConfirmedWrite) async -> WriteOutcome {"))
        let choice = try #require(writer.range(of: "switch write.call {"))
        let branch = try #require(writer.range(of: "case .accountWrite(let params):"))
        let call = try #require(writer.range(of: "try await core.sendAccountWrite(params)"))
        #expect(send.upperBound <= choice.lowerBound && choice.upperBound <= branch.lowerBound && branch.upperBound <= call.lowerBound)
        #expect(!writer[branch.upperBound..<call.lowerBound].contains("case "))
        // The Studio's model alone says what a confirmed write sends to the service, from what
        // the Account window proposed.
        let calling = try Sources.naming(#"\.accountWrite\("#)
        #expect(calling == ["CCPairing/WriteLink.swift", "CCStudioModel/Decisions/WriteConfirmation.swift"])
        let made = try Sources.naming(#"\.(create|repo)\(base:"#)
        #expect(made == ["CCStudioModel/Account/ProjectWrite.swift"])
    }

    @Test func whoThePersonIsIsReadOnlyByTheAccountWindowsFlow() throws {
        let name = try Sources.naming(#""account\.read""#)
        #expect(name == ["CCCoreLink/Account.swift"])
        let method = try Sources.naming(#"AccountRead\.self"#)
        #expect(method == ["CCCoreLink/Account.swift", "CCCoreLink/Messages.swift"])
        // Called by the flow, which asks only while the window shows; the app's stand-in for a
        // build with no core answers it, and the link and the protocol declare it.
        let calls = try Sources.naming(#"(^|[^A-Za-z0-9_])accountRead\s*\("#)
        #expect(calls == ["CCCoreLink/Account.swift", "CCForMac/Account.swift", "CCPairing/AccountFlow.swift"])
        let flow = try #require(try Sources.files().first { $0.path == "CCPairing/AccountFlow.swift" }?.text)
        #expect(flow.components(separatedBy: "core.accountRead(").count == 2)
    }
}

/// What the core's answer to a project write, or the error its call met, means for the sheet:
/// what the board made, which the next step needs, and whether anything may have left the Mac.
@Suite struct CoreAccountWriterTests {
    /// A core that answers each account write with `answer`, or fails it with `error`, and counts them.
    final class Core: CoreCalling, @unchecked Sendable {
        let answer: AccountWrite.Answer?
        let error: (any Error)?
        private let lock = NSLock()
        private var calls: [String] = []
        private var params: [AccountWrite.Params] = []

        init(answer: AccountWrite.Answer? = nil, error: (any Error)? = nil) {
            self.answer = answer
            self.error = error
        }

        var called: [String] { lock.withLock { calls } }
        var sent: [AccountWrite.Params] { lock.withLock { params } }

        func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws
            -> Method.Result
        {
            lock.withLock {
                calls.append(Method.name)
                if let write = params as? AccountWrite.Params { self.params.append(write) }
            }
            if let error { throw error }
            return try #require(answer as? Method.Result)
        }
    }

    /// A project write confirmed as the app confirms it: through a confirmation whose Touch ID passed.
    @MainActor func confirmed(_ write: ProposedWrite = ProjectFixtures.create, through core: Core) async throws -> WriteConfirmationState {
        struct Passes: WriteAuthenticating {
            func authenticate(reason: String) async -> WriteAuthentication { .passed }
        }
        let confirmation = WriteConfirmation(write, recorder: nil, authenticator: Passes(), sender: CoreWriter(core: core))
        confirmation.confirm()
        try await until { confirmation.state.isOver }
        return confirmation.state
    }

    func answer(_ json: String) throws -> AccountWrite.Answer {
        try JSONDecoder().decode(AccountWrite.Answer.self, from: Data(json.utf8))
    }

    static func made(_ project: ProjectMade) -> WriteConfirmationState {
        var made = WriteMade()
        made.project = project
        return .done(recordedBy: nil, made: made)
    }

    @Test @MainActor func eachAnswerOfTheCoreIsWhatTheSheetSays() async throws {
        let project = Core(
            answer: try answer(#"{"action":"project.create","status":"done","project":{"id":"acme-labs-2","name":"Acme Labs"}}"#))
        #expect(try await confirmed(through: project) == Self.made(.project(id: "acme-labs-2", name: "Acme Labs")))
        #expect(project.called == ["account.write"])
        #expect(project.sent == [.create(base: StudioFixtures.base, name: "Acme Labs")])

        let repo = Core(
            answer: try answer(#"{"action":"project.repo","status":"done","repo":{"project":"acme-labs","id":"web","name":"Web"}}"#))
        #expect(
            try await confirmed(ProjectFixtures.addRepo, through: repo) == Self.made(.repo(BoardName(tenant: "acme-labs", repo: "web")!, name: "Web")))
        #expect(repo.sent == [.repo(base: StudioFixtures.base, project: "acme-labs", repo: "Web")])

        // A board CC reads none under: done, with nothing to pair.
        let own = Core(answer: try answer(#"{"action":"project.repo","status":"done","repo":{"project":"me","id":"web","name":"Web"}}"#))
        #expect(try await confirmed(ProjectFixtures.addRepo, through: own) == .done(recordedBy: nil, made: nil))

        // Done, without what it made: it may have been made, and the window reads it again.
        let bare = Core(answer: try answer(#"{"action":"project.create","status":"done"}"#))
        guard case .failed(_, let sent) = try await confirmed(through: bare) else {
            Issue.record("not failed")
            return
        }
        #expect(sent)

        let refused = Core(
            answer: try answer(
                #"{"action":"project.repo","status":"refused","http":409,"message":"This project already has a repository called \"web\".","failures":[{"field":"repo","message":"This project already has a repository called \"web\"."}]}"#
            ))
        #expect(try await confirmed(ProjectFixtures.addRepo, through: refused) == .refused(http: 409, message: ProjectFixtures.repoTaken))

        let notSent = Core(
            answer: try answer(
                #"{"action":"project.create","status":"failed","sent":false,"message":"This Mac is not signed in at dash.commitcycle.com, so nothing was sent."}"#
            ))
        #expect(
            try await confirmed(through: notSent)
                == .failed(message: "This Mac is not signed in at dash.commitcycle.com, so nothing was sent.", sent: false))
        let mayHave = Core(answer: try answer(#"{"action":"project.create","status":"failed","sent":true,"message":"No answer."}"#))
        #expect(try await confirmed(through: mayHave) == .failed(message: "No answer.", sent: true))
    }

    @Test @MainActor func aRefusalOfTheCoreSentNothingButATimeoutMayHave() async throws {
        let budget = Core(error: CoreProcess.Failure.refused(CoreError(code: .overBudget, message: "Over budget.")))
        #expect(try await confirmed(through: budget) == .failed(message: "Over budget.", sent: false))

        let timeout = Core(error: CoreProcess.Failure.refused(CoreError(code: .timeout, message: "Took too long.")))
        #expect(
            try await confirmed(through: timeout)
                == .failed(message: "Took too long. The board may have done it: Settings' Account tab shows it after its next read.", sent: true))

        guard case .failed(_, let sent) = try await confirmed(through: Core(error: CoreProcess.Failure.ended(status: 1))) else {
            Issue.record("not failed")
            return
        }
        #expect(sent)
        guard case .failed(let message, let notSent) = try await confirmed(through: Core(error: CoreSupervisor.Failure.notReady)) else {
            Issue.record("not failed")
            return
        }
        #expect(!notSent && message.hasSuffix("Nothing was sent."))
    }
}
