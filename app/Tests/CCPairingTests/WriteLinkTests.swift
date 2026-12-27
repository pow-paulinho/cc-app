import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// Decisions from the Mac (CC-29), end to end: a pending request's Approve or Deny on the
/// board's access requests' page opens the confirmation; Touch ID's stand-in passes; the real
/// core sends the decision to the stub board once, with channel mac; and the page shows it
/// after the next read. On a team board, the board's refusal is shown word for word, and the
/// page says to sign in as the zone's owner (CC-37). The tests start processes, so they run
/// on their own.
@MainActor @Suite(.serialized) struct WriteRealCoreTests {
    nonisolated static var canRun: Bool { Fixtures.realCore != nil && StubBoard.executable != nil }
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    /// Holds the desk the Studio's Approve and Deny propose to, once it is made.
    @MainActor final class Desk {
        var desk: WriteDesk?
        var current: WriteConfirmation? { desk?.current }
    }

    /// Touch ID's stand-in: it passes, or cancels, at once.
    struct Authenticator: WriteAuthenticating {
        let answer: WriteAuthentication
        func authenticate(reason: String) async -> WriteAuthentication { answer }
    }

    struct Writes: Decodable {
        struct Write: Decodable, Equatable {
            let method: String
            let path: String
            let body: String?
        }

        let writes: [Write]
    }

    /// The rows of the pending part of the board's access requests' page, as the Studio shows it.
    func pending(_ studio: StudioModel) -> [PageRow] {
        guard let page = studio.screen.page, page.place == .requests(board), let part = page.sections.first,
            case .rows(let rows) = part.blocks.last
        else { return [] }
        return rows
    }

    /// The Studio, linked to the real core, with the board's access requests' page open.
    func studio(_ supervisor: CoreSupervisor, decide: @escaping @MainActor @Sendable (ProposedWrite) -> Void) async -> (StudioModel, StudioLink) {
        let link = StudioLink(
            reader: BoardViewPoller(core: supervisor, interval: .milliseconds(200), followInterval: .milliseconds(200)),
            handOvers: supervisor.handOvers)
        let studio = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(open: { _ in }, showPairing: {}, setAppearance: { _ in }, decide: decide),
            state: StudioState(paired: [board], core: .running(version: "0.1.0")))
        link.feed(studio)
        await link.events.opened()
        studio.open(.requests(board))
        return (studio, link)
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func approveOnABoardWithOneMemberIsSentOnceWithChannelMacAndThePageShowsItAfterTheNextRead() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }

        let desk = Desk()
        let (studio, _) = await studio(supervisor) { _ = desk.desk?.propose($0) }
        desk.desk = WriteLink.desk(core: supervisor, studio: studio, authenticator: Authenticator(answer: .passed))
        try await until { pending(studio).first?.id == "REQ-1" }
        let row = try #require(pending(studio).first)
        #expect(row.decisions.map(\.text) == ["Approve", "Deny"])

        // Cancel first: nothing reaches the board.
        studio.actions.decide(row.decisions[0].write)
        let cancelled = try #require(desk.current)
        cancelled.cancel()
        #expect(desk.current == nil)

        // Approve, through the sheet: Touch ID's stand-in passes, and the core sends it once.
        studio.actions.decide(row.decisions[0].write)
        let confirmation = try #require(desk.current)
        #expect(confirmation.screen.facts.first { $0.label == "Recorded as" }?.value.hasPrefix("Whoever paired this Mac with pow/cc-app") == true)
        confirmation.confirm()
        try await until { confirmation.state.isOver }
        #expect(confirmation.state == .done(recordedBy: "owner@example.com"))
        #expect(studio.state.decisions[board]?.recordedBy == "owner@example.com")
        confirmation.cancel()

        // The page shows the decision after the next read: REQ-1 approved, by the pairer.
        try await until { studio.state.read(.requests(board))?.requests?.rows.first { $0.id == "REQ-1" }?.state == .approved }
        let read = try #require(studio.state.read(.requests(board))?.requests?.rows.first { $0.id == "REQ-1" })
        #expect(read.decidedBy == "owner@example.com")
        #expect(pending(studio).isEmpty)

        let writes = try JSONDecoder().decode(Writes.self, from: Data(try await stub.send(#"{"writes":true}"#).utf8)).writes
        #expect(writes == [
            Writes.Write(
                method: "POST", path: "/v1/pow/cc-app/access-requests/REQ-1/resolve",
                body: #"{"state":"approved","ttl_hours":null,"channel":"mac"}"#)
        ])
        let requests = try await stub.requests()
        #expect(!requests.contains { $0.path.hasPrefix("/v1/mcp") })
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func denyIsSentOnceAndATeamBoardsRefusalIsShownWordForWordWithHowToSignIn() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        try await stub.request("REQ-2", task: "CC-2", zone: "core")
        let credential = stub.credential
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }

        let desk = Desk()
        let (studio, _) = await studio(supervisor) { _ = desk.desk?.propose($0) }
        desk.desk = WriteLink.desk(core: supervisor, studio: studio, authenticator: Authenticator(answer: .passed))
        try await until { pending(studio).count == 2 }

        // Deny REQ-2 on the board with one member.
        let deny = try #require(pending(studio).first { $0.id == "REQ-2" }?.decisions.last)
        #expect(deny.text == "Deny")
        studio.actions.decide(deny.write)
        let denied = try #require(desk.current)
        denied.confirm()
        try await until { denied.state.isOver }
        #expect(denied.state == .done(recordedBy: "owner@example.com"))
        denied.cancel()
        try await until { studio.state.read(.requests(board))?.requests?.rows.first { $0.id == "REQ-2" }?.state == .denied }

        // The board now counts two members: a team board refuses this Mac's decision.
        #expect(try await stub.send(#"{"members":2}"#) == #"{"ok":true}"#)
        let approve = try #require(pending(studio).first { $0.id == "REQ-1" }?.decisions.first)
        studio.actions.decide(approve.write)
        let refused = try #require(desk.current)
        refused.confirm()
        try await until { refused.state.isOver }
        guard case .refused(let http, let message) = refused.state else {
            Issue.record("\(refused.state)")
            return
        }
        #expect(http == 403)
        #expect(message.hasPrefix("This board has 2 members, so answering an access request from a paired machine is not the way through here"))
        #expect(message.hasSuffix("on a board with somebody to ask it cannot be the one that says yes."))
        #expect(refused.screen.status?.detail == message)
        refused.cancel()

        // The page says, under the board's words, to sign in as the zone's owner, and links
        // to no console to decide it (CC-37).
        let page = try #require(studio.screen.page)
        #expect(page.sections.first?.blocks.first == .text("pow/cc-app refused a decision sent from this Mac, in its words: \(message)"))
        #expect(page.sections.first?.blocks.dropFirst().first == .text(PagePresenter.signInWords(board, signedIn: nil)))
        let row = try #require(pending(studio).first { $0.id == "REQ-1" })
        #expect(row.decisions.isEmpty)

        let writes = try JSONDecoder().decode(Writes.self, from: Data(try await stub.send(#"{"writes":true}"#).utf8)).writes
        #expect(writes.map(\.path) == ["/v1/pow/cc-app/access-requests/REQ-2/resolve", "/v1/pow/cc-app/access-requests/REQ-1/resolve"])
        #expect(writes.map(\.body) == [
            #"{"state":"denied","ttl_hours":null,"channel":"mac"}"#, #"{"state":"approved","ttl_hours":null,"channel":"mac"}"#,
        ])
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aCancelledTouchIDSendsTheBoardNothing() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }

        let desk = Desk()
        let (studio, _) = await studio(supervisor) { _ = desk.desk?.propose($0) }
        desk.desk = WriteLink.desk(core: supervisor, studio: studio, authenticator: Authenticator(answer: .cancelled))
        try await until { pending(studio).first?.id == "REQ-1" }
        studio.actions.decide(try #require(pending(studio).first?.decisions.first).write)
        let confirmation = try #require(desk.current)
        confirmation.confirm()
        try await until { confirmation.state == .ready(note: "Touch ID was cancelled, so nothing was sent.") }
        confirmation.cancel()
        // A fixed wait, for nothing to happen in it: no write reaches the board once the person cancelled.
        try await Task.sleep(for: .milliseconds(300))
        let writes = try JSONDecoder().decode(Writes.self, from: Data(try await stub.send(#"{"writes":true}"#).utf8)).writes
        #expect(writes.isEmpty)
    }
}

/// Nothing in the app can reach the core's write but a confirmation that passed Touch ID or
/// the Mac's password (CC-29): every source file of the app is read for it.
@Suite struct OnlyTheConfirmationWritesTests {
    static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CCPairingTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // app
        .appendingPathComponent("Sources", isDirectory: true)

    /// Every Swift file under app/Sources, by its path from there, with its text.
    static func files() throws -> [(path: String, text: String)] {
        let enumerator = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var files: [(String, String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let path = String(url.standardizedFileURL.path.dropFirst(sources.standardizedFileURL.path.count + 1))
            files.append((path, try String(contentsOf: url, encoding: .utf8)))
        }
        return files.sorted { $0.0 < $1.0 }
    }

    /// The files whose code, comments left out, matches `pattern`.
    static func naming(_ pattern: String) throws -> [String] {
        let regex = try Regex(pattern)
        return try files().filter { file in
            let code = file.text.split(separator: "\n", omittingEmptySubsequences: false)
                .map { line in line.firstRange(of: "//").map { String(line[..<$0.lowerBound]) } ?? String(line) }
                .joined(separator: "\n")
            return code.contains(regex)
        }.map(\.path)
    }

    @Test func theCoresWriteIsCalledOnlyByTheWriterOfAConfirmedWrite() throws {
        #expect(try Self.files().count > 100)
        // The core link's call, and the method it calls.
        // Not \b: Unicode's word boundaries keep "core.sendWrite" one word.
        let calls = try Self.naming(#"(^|[^A-Za-z0-9_])sendWrite\s*\("#)
        #expect(calls == ["CCCoreLink/BoardWrite.swift", "CCPairing/WriteLink.swift"])
        let method = try Self.naming(#"BoardWrite\.self"#)
        #expect(method == ["CCCoreLink/BoardWrite.swift", "CCCoreLink/Messages.swift"])
        let name = try Self.naming(#""board\.write""#)
        #expect(name == ["CCCoreLink/BoardWrite.swift"])
        // The writer sends only what it is handed: a confirmed write.
        let writer = try #require(try Self.files().first { $0.path == "CCPairing/WriteLink.swift" }?.text)
        #expect(writer.contains("public func send(_ write: ConfirmedWrite) async -> WriteOutcome {"))
        // What the confirmed write says to do (CC-60): a board's write goes as its params, alone.
        #expect(writer.contains("switch write.call {"))
        let branch = try #require(writer.range(of: "case .boardWrite(let params):"))
        let call = try #require(writer.range(of: "try await core.sendWrite(params)"))
        #expect(branch.upperBound <= call.lowerBound && !writer[branch.upperBound..<call.lowerBound].contains("case "))
        #expect(writer.components(separatedBy: "sendWrite(").count == 2)
        // And nothing else sends: the writer is the only one there is.
        let senders = try Self.naming(#"\b(struct|class|enum|actor|extension)\s+[A-Za-z_][A-Za-z0-9_.]*\s*(<[^>]*>)?\s*:[^{]*\bWriteSending\b"#)
        #expect(senders == ["CCPairing/WriteLink.swift"])
    }

    /// CC-60: a session's start reaches the core's `session.start` only from the writer of a
    /// confirmed write, in the branch of a confirmed start, as a board's write reaches `board.write`.
    @Test func theCoresSessionStartIsCalledOnlyByTheWriterOfAConfirmedWrite() throws {
        // Not \b: Unicode's word boundaries keep "core.startSession" one word.
        let calls = try Self.naming(#"(^|[^A-Za-z0-9_])startSession\s*\("#)
        #expect(calls == ["CCCoreLink/SessionStart.swift", "CCPairing/WriteLink.swift"])
        let method = try Self.naming(#"SessionStart\.self"#)
        #expect(method == ["CCCoreLink/Messages.swift", "CCCoreLink/SessionStart.swift"])
        let name = try Self.naming(#""session\.start""#)
        #expect(name == ["CCCoreLink/SessionStart.swift"])
        // The core's link calls the method with what it is handed, and nothing calls the link but the writer.
        let link = try #require(try Self.files().first { $0.path == "CCCoreLink/SessionStart.swift" }?.text)
        #expect(link.contains("try await call(SessionStart.self, params, timeout: timeout)"))
        #expect(link.components(separatedBy: "call(").count == 2)
        let writer = try #require(try Self.files().first { $0.path == "CCPairing/WriteLink.swift" }?.text)
        #expect(writer.components(separatedBy: "startSession(").count == 2)
        let send = try #require(writer.range(of: "public func send(_ write: ConfirmedWrite) async -> WriteOutcome {"))
        let choice = try #require(writer.range(of: "switch write.call {"))
        let branch = try #require(writer.range(of: "case .sessionStart(let start):"))
        let call = try #require(writer.range(of: "try await core.startSession(start)"))
        #expect(send.upperBound <= choice.lowerBound && choice.upperBound <= branch.lowerBound && branch.upperBound <= call.lowerBound)
        #expect(!writer[branch.upperBound..<call.lowerBound].contains("case "))
        // A start is a write the confirmation proposes and confirms like any other: the one
        // ConfirmedWrite carries it, and the Studio's model is the only one that says what it starts.
        let calling = try Self.naming(#"\.sessionStart\("#)
        #expect(calling == ["CCPairing/WriteLink.swift", "CCStudioModel/Decisions/WriteConfirmation.swift"])
    }

    /// CC-65: a Codex session's start is a session's start as Claude Code's is: the engine
    /// changes only while the sheet waits for the person, before Touch ID, in the confirmation
    /// alone, and the start reaches the core only as the confirmed write, in the one branch the
    /// test above holds, whole.
    @Test func aCodexStartIsChosenBeforeTouchIDAndReachesTheCoreOnlyAsTheConfirmedWrite() throws {
        // The one call that makes a start run the other engine is the confirmation's, but for the fixtures'.
        let running = try Self.naming(#"\.running\((engine|\.codex|\.claude)\)"#)
        #expect(running == ["CCFixtures/SessionStartFixtures.swift", "CCStudioModel/Decisions/WriteConfirmation.swift"])
        let confirmation = try #require(try Self.files().first { $0.path == "CCStudioModel/Decisions/WriteConfirmation.swift" }?.text)
        let choose = try #require(confirmation.range(of: "    public func choose(engine: SessionsView.Engine) {\n"))
        let guarded = try #require(
            confirmation.range(
                of: "        guard case .ready = state, case .session(let session) = write.kind, let running = session.running(engine) else { return }\n        write.kind = .session(running)\n    }\n"
            ))
        #expect(choose.upperBound == guarded.lowerBound)
        // The params name codex as the Mac's setup or that choice made them, and nothing after
        // changes it: the writer and the core's link pass the start on whole.
        for path in ["CCPairing/WriteLink.swift", "CCCoreLink/SessionStart.swift"] {
            let text = try #require(try Self.files().first { $0.path == path }?.text, "\(path)")
            #expect(!text.contains("codex") && !text.contains("engine"), "\(path)")
        }
        // The start's params are made by the Mac's setup alone, and by the fixtures.
        let made = try Self.naming(#"SessionStart\.Params\("#)
        #expect(made == ["CCFixtures/SessionStartFixtures.swift", "CCStudioModel/Sessions/SessionStartWrite.swift"])
    }

    @Test func onlyTheConfirmationMakesAConfirmedWriteAndOnlyOnceTouchIDPassed() throws {
        let made = try Self.naming(#"ConfirmedWrite\s*\("#)
        #expect(made == ["CCStudioModel/Decisions/WriteConfirmation.swift"])
        let confirmation = try #require(try Self.files().first { $0.path == "CCStudioModel/Decisions/WriteConfirmation.swift" }?.text)
        // Its one initializer is the file's own.
        #expect(confirmation.contains("    fileprivate init(_ write: ProposedWrite) {"))
        #expect(confirmation.components(separatedBy: "init(_ write: ProposedWrite)").count == 2)
        // It is made in one place: the branch where the authentication passed, after it.
        let parts = confirmation.components(separatedBy: "ConfirmedWrite(write)")
        #expect(parts.count == 2)
        let before = parts[0]
        let passed = try #require(before.range(of: "case .passed:", options: .backwards))
        let asked = try #require(before.range(of: "await authenticator.authenticate(reason: reason)"))
        #expect(asked.lowerBound < passed.lowerBound)
        #expect(!before[passed.upperBound...].contains("case "))
    }
}

/// What the core's answer, or the error its call met, means for the sheet: whether anything
/// may have left the Mac.
@Suite struct CoreWriterTests {
    /// A core that answers each write with `answer`, or fails it with `error`, and counts them.
    final class Core: CoreCalling, @unchecked Sendable {
        let answer: BoardWrite.Answer?
        let error: (any Error)?
        private let lock = NSLock()
        private var calls: [String] = []

        init(answer: BoardWrite.Answer? = nil, error: (any Error)? = nil) {
            self.answer = answer
            self.error = error
        }

        var called: [String] { lock.withLock { calls } }

        func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws
            -> Method.Result
        {
            lock.withLock { calls.append(Method.name) }
            if let error { throw error }
            return try #require(answer as? Method.Result)
        }
    }

    /// A write confirmed as the app confirms it: through a confirmation whose Touch ID passed.
    @MainActor func confirmed(through core: Core) async throws -> WriteConfirmationState {
        struct Passes: WriteAuthenticating {
            func authenticate(reason: String) async -> WriteAuthentication { .passed }
        }
        let confirmation = WriteConfirmation(
            WriteFixtures.approve, recorder: nil, authenticator: Passes(), sender: CoreWriter(core: core))
        confirmation.confirm()
        try await until { confirmation.state.isOver }
        return confirmation.state
    }

    func answer(_ json: String) throws -> BoardWrite.Answer {
        try JSONDecoder().decode(BoardWrite.Answer.self, from: Data(json.utf8))
    }

    @Test @MainActor func eachAnswerOfTheCoreIsWhatTheSheetSays() async throws {
        let done = Core(answer: try answer(#"{"board":"pow/commitcycle","action":"access.decide","status":"done","recorded_by":"owner@example.com"}"#))
        #expect(try await confirmed(through: done) == .done(recordedBy: "owner@example.com"))
        #expect(done.called == ["board.write"])

        let refused = Core(
            answer: try answer(#"{"board":"pow/commitcycle","action":"access.decide","status":"refused","http":403,"message":"No."}"#))
        #expect(try await confirmed(through: refused) == .refused(http: 403, message: "No."))

        let failed = Core(
            answer: try answer(#"{"board":"pow/commitcycle","action":"access.decide","status":"failed","sent":false,"message":"Paused."}"#))
        #expect(try await confirmed(through: failed) == .failed(message: "Paused.", sent: false))
    }

    @Test @MainActor func aRefusalOfTheCoreSentNothingButATimeoutMayHave() async throws {
        let budget = Core(error: CoreProcess.Failure.refused(CoreError(code: .overBudget, message: "Over budget.")))
        #expect(try await confirmed(through: budget) == .failed(message: "Over budget.", sent: false))

        let timeout = Core(error: CoreProcess.Failure.refused(CoreError(code: .timeout, message: "Took too long.")))
        #expect(
            try await confirmed(through: timeout)
                == .failed(message: "Took too long. The board may have done it: the page shows it after the next read.", sent: true))

        guard case .failed(_, let sent) = try await confirmed(through: Core(error: CoreProcess.Failure.ended(status: 1))) else {
            Issue.record("not failed")
            return
        }
        #expect(sent)
        guard case .failed(let message, let notSent) = try await confirmed(through: Core(error: CoreSupervisor.Failure.notReady)) else {
            Issue.record("not failed")
            return
        }
        #expect(!notSent)
        #expect(message.hasSuffix("Nothing was sent."))
    }

    @Test @MainActor func withNoCoreNothingIsSent() async throws {
        struct Passes: WriteAuthenticating {
            func authenticate(reason: String) async -> WriteAuthentication { .passed }
        }
        let confirmation = WriteConfirmation(
            WriteFixtures.deny, recorder: nil, authenticator: Passes(), sender: CoreWriter(core: nil))
        confirmation.confirm()
        try await until { confirmation.state.isOver }
        #expect(confirmation.state == .failed(message: "CC's core is not running, so nothing was sent.", sent: false))
    }
}
