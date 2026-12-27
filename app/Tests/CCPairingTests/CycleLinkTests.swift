import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// Hand in, close and send back in the task's own worktree, through the core (CC-62, CC-83): the
/// writer asks the core to run cycle only with a write the person confirmed, once, and waits for
/// its end however many times the core's wait runs out; each end, and each error its calls meet,
/// is what the sheet says; the desk's look for the worktree goes through the core and settles the
/// way.
@Suite struct CycleWriterTests {
    /// A core that answers each call in turn from `answers`, the last one again and again, and
    /// records each method and its params.
    final class Core: CoreCalling, @unchecked Sendable {
        enum Answer {
            case found(WorktreeFind.Result)
            case started(CycleRun.Result)
            case ended(CycleWait.Result)
            case error(any Error)
        }

        private let lock = NSLock()
        private var answers: [Answer]
        private var calls: [(method: String, params: Any?)] = []

        init(_ answers: [Answer]) {
            self.answers = answers
        }

        var called: [String] { lock.withLock { calls.map(\.method) } }
        var params: [Any?] { lock.withLock { calls.map(\.params) } }

        func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws
            -> Method.Result
        {
            let answer: Answer? = lock.withLock {
                calls.append((Method.name, params))
                return answers.count > 1 ? answers.removeFirst() : answers.first
            }
            switch answer {
            case .found(let result): return try #require(result as? Method.Result)
            case .started(let result): return try #require(result as? Method.Result)
            case .ended(let result): return try #require(result as? Method.Result)
            case .error(let error): throw error
            case nil: throw CoreProcess.Failure.ended(status: 1)
            }
        }
    }

    struct Passes: WriteAuthenticating {
        func authenticate(reason: String) async -> WriteAuthentication { .passed }
    }

    static let run = "3f2c9a8e-5b1d-4c7a-9e60-2d8b7f41a0c3"
    static let running = CycleRun.Result(
        board: "pow/cc-app", action: .close, status: .running, task: "CC-14", worktree: MoveFixtures.worktree, run: run)

    static func ended(_ status: CycleWait.Status, exit: Int? = nil, stdout: String? = "", stderr: String? = "", cut: Bool? = nil, ran: Bool? = nil, message: String? = nil)
        -> CycleWait.Result
    {
        CycleWait.Result(
            run: run, status: status, board: "pow/cc-app", action: .close, task: "CC-14", worktree: MoveFixtures.worktree, exit: exit,
            stdout: stdout, stderr: stderr, cut: cut, ran: ran, message: message)
    }

    /// A timeout refusal of the core: its wait ran out, and cycle runs on.
    static let waitRanOut = Core.Answer.error(CoreProcess.Failure.refused(CoreError(code: .timeout, message: "cycle.wait took longer than 50000 ms.")))

    /// `fixture`'s write, confirmed as the app confirms it, sent through `writer`: the state it ended in.
    @MainActor func confirmed(_ fixture: String = "close-cycle", through writer: CoreWriter) async throws -> WriteConfirmationState {
        let write = try #require(MoveFixtures.state(named: fixture)).write
        let confirmation = WriteConfirmation(write, recorder: nil, authenticator: Passes(), sender: writer)
        confirmation.confirm()
        try await until { confirmation.state.isOver }
        return confirmation.state
    }

    @Test @MainActor func aConfirmedCloseRunsOnceAndItsEndIsWaitedForUntilTheCoreSaysIt() async throws {
        let core = Core([.started(Self.running), Self.waitRanOut, .error(CoreProcess.Failure.timedOut), Self.waitRanOut, .ended(Self.ended(.done, stdout: MoveFixtures.closePassed))])
        let state = try await confirmed(through: CoreWriter(core: core))
        #expect(state == .ran(CycleRan(end: .done, stdout: MoveFixtures.closePassed)))
        #expect(core.called == ["cycle.run", "cycle.wait", "cycle.wait", "cycle.wait", "cycle.wait"])
        // What runs is what the person confirmed: the close, its link, in CC-14's worktree.
        #expect(core.params.first as? CycleRun.Params == CycleRun.Params(
            board: "pow/cc-app", cycle: MoveFixtures.place.cycle, checkout: MoveFixtures.place.checkout, branch: MoveFixtures.place.branch,
            worktree: MoveFixtures.worktree, action: .close,
            fields: .close(task: "CC-14", evidence: ["https://github.com/pow/cc-app/pull/41"], override: nil)))
        // Each wait asks after that run, and nothing goes to the board.
        #expect(core.params.dropFirst().allSatisfy { ($0 as? CycleWait.Params)?.run == Self.run })
        #expect(!core.called.contains("board.write"))
    }

    @Test @MainActor func aConfirmedSendBackRunsWithItsReason() async throws {
        let core = Core([.started(Self.running), .ended(Self.ended(.done, stdout: MoveFixtures.sentBack))])
        let state = try await confirmed("send-back-cycle", through: CoreWriter(core: core))
        #expect(state == .ran(CycleRan(end: .done, stdout: MoveFixtures.sentBack)))
        let params = try #require(core.params.first as? CycleRun.Params)
        #expect(params.action == .sendBack && params.fields == .sendBack(task: "CC-14", reason: "Shift-Tab skips the chips."))
    }

    @Test @MainActor func aConfirmedHandInRunsWithItsNoteWholeAndNothingGoesToTheBoard() async throws {
        let running = CycleRun.Result(board: "pow/cc-app", action: .handIn, status: .running, task: "CC-14", worktree: MoveFixtures.worktree, run: Self.run)
        let done = CycleWait.Result(
            run: Self.run, status: .done, board: "pow/cc-app", action: .handIn, task: "CC-14", worktree: MoveFixtures.worktree,
            stdout: MoveFixtures.handedIn, stderr: "")
        let core = Core([.started(running), Self.waitRanOut, .ended(done)])
        let state = try await confirmed("hand-in-cycle", through: CoreWriter(core: core))
        #expect(state == .ran(CycleRan(end: .done, stdout: MoveFixtures.handedIn)))
        #expect(core.called == ["cycle.run", "cycle.wait", "cycle.wait"])
        // What runs is what the person confirmed: the hand-in of CC-14, its note whole, lines and all.
        let params = try #require(core.params.first as? CycleRun.Params)
        #expect(params == MoveFixtures.state(named: "hand-in-cycle")?.write.cycleRun)
        #expect(params.action == .handIn && params.worktree == MoveFixtures.worktree && params.cycle == MoveFixtures.place.cycle)
        #expect(params.fields.note?.hasPrefix("## Done\n") == true && params.fields.note?.contains("\n## Verification\n") == true)

        // The board refusing it through cycle comes back in cycle's words.
        let refusal = MoveFixtures.handInRefused
        let refused = Core([
            .started(running),
            .ended(CycleWait.Result(
                run: Self.run, status: .refused, board: "pow/cc-app", action: .handIn, task: "CC-14", worktree: MoveFixtures.worktree, exit: 1,
                stdout: refusal.stdout, stderr: refusal.stderr)),
        ])
        #expect(try await confirmed("hand-in-cycle", through: CoreWriter(core: refused))
            == .ran(CycleRan(end: .refused(exit: 1), stdout: refusal.stdout, stderr: refusal.stderr)))
        #expect(!core.called.contains("board.write") && !refused.called.contains("board.write"))
    }

    /// A cycle.wait answer of the core's fixtures, core/protocol/fixtures/cycle.wait/.
    struct WaitAnswer: Decodable {
        let result: CycleWait.Result

        static func fixture(_ name: String) throws -> CycleWait.Result {
            let folder = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()  // CCPairingTests
                .deletingLastPathComponent()  // Tests
                .deletingLastPathComponent()  // app
                .deletingLastPathComponent()
                .appendingPathComponent("core/protocol/fixtures/cycle.wait", isDirectory: true)
            return try JSONDecoder().decode(WaitAnswer.self, from: Data(contentsOf: folder.appendingPathComponent(name))).result
        }
    }

    /// The words the catalog draws for a hand-in run as cycle are the core's fixtures' own, done
    /// and refused, so that the sheet drawn is the one the core's answer makes (CC-83).
    @Test func aHandInsWordsInTheCatalogAreTheCoresFixtures() throws {
        let done = try WaitAnswer.fixture("hand-in-done.result.json")
        #expect(done.status == .done && done.action == .handIn && done.stdout == MoveFixtures.handedIn && done.stderr == "")
        let refused = try WaitAnswer.fixture("hand-in-refused.result.json")
        #expect(refused.status == .refused && refused.action == .handIn && refused.exit == 1)
        #expect(refused.stdout == MoveFixtures.handInRefused.stdout && refused.stderr == MoveFixtures.handInRefused.stderr)
    }

    @Test @MainActor func aHandInWithNoWorktreeGoesToTheBoardAsBefore() async throws {
        let answer = try JSONDecoder().decode(
            BoardWrite.Answer.self, from: Data(#"{"board":"pow/cc-app","action":"task.hand_in","status":"done","task":"CC-14","note_kept":true}"#.utf8))
        final class Writes: CoreCalling, @unchecked Sendable {
            let answer: BoardWrite.Answer
            private let lock = NSLock()
            private var calls: [(method: String, params: Any?)] = []
            init(_ answer: BoardWrite.Answer) { self.answer = answer }
            var called: [String] { lock.withLock { calls.map(\.method) } }
            var params: [Any?] { lock.withLock { calls.map(\.params) } }
            func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
                lock.withLock { calls.append((Method.name, params)) }
                return try #require(answer as? Method.Result)
            }
        }
        let core = Writes(answer)
        let write = try #require(MoveFixtures.state(named: "hand-in-board-no-worktree")).write
        #expect(write.cycleRun == nil)
        #expect(try await confirmed("hand-in-board-no-worktree", through: CoreWriter(core: core))
            == .done(recordedBy: nil, made: WriteMade(task: "CC-14", noteKept: true)))
        #expect(core.called == ["board.write"])
        // The board's write as CC-40 sends it: the note, trimmed, and no files.
        let sent = try #require(core.params.first as? BoardWrite.Params)
        guard case .move(let move) = write.kind else { return }
        #expect(sent == move.params(board: StudioFixtures.ccApp))
        guard case .move(.handIn(let task, let note)) = sent.fields else {
            Issue.record("not a hand-in")
            return
        }
        #expect(task == "CC-14" && note.hasPrefix("## Done\n"))
    }

    @Test @MainActor func cyclesRefusalsAndFailuresAreKeptAsTheCoreSaidThem() async throws {
        let refusal = MoveFixtures.closeRefusedByBoard
        let refused = Core([.started(Self.running), .ended(Self.ended(.refused, exit: 1, stdout: refusal.stdout, stderr: refusal.stderr))])
        #expect(try await confirmed(through: CoreWriter(core: refused))
            == .ran(CycleRan(end: .refused(exit: 1), stdout: refusal.stdout, stderr: refusal.stderr)))

        let stopped = Core([
            .started(Self.running),
            .ended(Self.ended(.failed, stdout: "  3 file(s)\n", stderr: nil, cut: true, ran: true, message: "cycle did not end within 10 minutes, so the core stopped it. It may have done it first.")),
        ])
        #expect(try await confirmed(through: CoreWriter(core: stopped))
            == .ran(CycleRan(end: .failed(message: "cycle did not end within 10 minutes, so the core stopped it. It may have done it first.", ran: true), stdout: "  3 file(s)\n", cut: true)))

        let notStarted = Core([.started(Self.running), .ended(Self.ended(.failed, stdout: nil, stderr: nil, ran: false, message: "cycle could not be started: ENOENT."))])
        #expect(try await confirmed(through: CoreWriter(core: notStarted)) == .ran(CycleRan(end: .failed(message: "cycle could not be started: ENOENT.", ran: false))))
    }

    @Test @MainActor func aCoreThatLostTheRunOrWentAwaySaysCycleMayHaveDoneIt() async throws {
        let restarted = Core([.started(Self.running), .ended(CycleWait.Result(run: Self.run, status: .unknown))])
        guard case .ran(let lost) = try await confirmed(through: CoreWriter(core: restarted)), case .failed(let message, let ran) = lost.end else {
            Issue.record("not failed")
            return
        }
        #expect(ran && message.hasPrefix("CC's core started again while cycle ran"))

        let ended = Core([.started(Self.running), .error(CoreProcess.Failure.ended(status: 9))])
        #expect(try await confirmed(through: CoreWriter(core: ended))
            == .ran(CycleRan(end: .failed(message: "CC's core stopped (status 9). cycle was running, so it may have done it.", ran: true))))

        let patient = Core([.started(Self.running), Self.waitRanOut])
        guard case .ran(let late) = try await confirmed(through: CoreWriter(core: patient, cyclePatience: .milliseconds(50))),
            case .failed(let lateMessage, let lateRan) = late.end
        else {
            Issue.record("not failed")
            return
        }
        #expect(lateRan && lateMessage == "CC stopped waiting for cycle, which the core did not say ended. It may have done it.")
    }

    @Test @MainActor func whetherCycleMayHaveStartedIsSaidByWhatTheFirstCallMet() async throws {
        // The core did not set it going, and said why.
        let changed = "/Users/someone/code/cc-app-wt/cc-14 is no longer the worktree with task/CC-14-the-studio-window checked out in it, so cycle was not run."
        let notRun = Core([.started(CycleRun.Result(board: "pow/cc-app", action: .close, status: .failed, task: "CC-14", worktree: MoveFixtures.worktree, ran: false, message: changed))])
        #expect(try await confirmed(through: CoreWriter(core: notRun)) == .ran(CycleRan(end: .failed(message: changed, ran: false))))
        #expect(notRun.called == ["cycle.run"])

        // A refusal of the request runs nothing; a core not there takes nothing.
        let invalid = Core([.error(CoreProcess.Failure.refused(CoreError(code: .invalidParams, message: "The branch does not bind CC-14.")))])
        #expect(try await confirmed(through: CoreWriter(core: invalid))
            == .ran(CycleRan(end: .failed(message: "The branch does not bind CC-14. cycle was not run.", ran: false))))
        let notReady = Core([.error(CoreSupervisor.Failure.notReady)])
        #expect(try await confirmed(through: CoreWriter(core: notReady))
            == .ran(CycleRan(end: .failed(message: "CC's core was not ready in time. cycle was not run.", ran: false))))
        #expect(try await confirmed(through: CoreWriter(core: nil))
            == .ran(CycleRan(end: .failed(message: "CC's core is not running, so cycle was not run.", ran: false))))

        // The core's own time running out, or no answer at all, may have set it going.
        for error: any Error in [CoreProcess.Failure.refused(CoreError(code: .timeout, message: "cycle.run took longer than 15000 ms.")), CoreProcess.Failure.timedOut] {
            let core = Core([.error(error)])
            guard case .ran(let ran) = try await confirmed(through: CoreWriter(core: core)), case .failed(let message, let mayHave) = ran.end else {
                Issue.record("not failed")
                return
            }
            #expect(mayHave && message.hasSuffix("cycle may have started: the page shows it after the board's next read."))
            #expect(core.called == ["cycle.run"])
        }
    }

    @Test @MainActor func aMoveToTheBoardStillGoesAsABoardWrite() async throws {
        let answer = try JSONDecoder().decode(
            BoardWrite.Answer.self, from: Data(#"{"board":"pow/cc-app","action":"task.close","status":"done","recorded_by":"owner@example.com"}"#.utf8))
        final class Writes: CoreCalling, @unchecked Sendable {
            let answer: BoardWrite.Answer
            private let lock = NSLock()
            private var calls: [String] = []
            init(_ answer: BoardWrite.Answer) { self.answer = answer }
            var called: [String] { lock.withLock { calls } }
            func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
                lock.withLock { calls.append(Method.name) }
                return try #require(answer as? Method.Result)
            }
        }
        let core = Writes(answer)
        #expect(try await confirmed("close-board-no-worktree", through: CoreWriter(core: core)) == .done(recordedBy: "owner@example.com"))
        #expect(core.called == ["board.write"])
    }

    // MARK: The look

    @Test func theLookGoesThroughTheCoreAndAFailureIsSaidInItsWords() async throws {
        let place = MoveFixtures.place
        let found = WorktreeFind.Result(
            board: "pow/cc-app", checkout: place.checkout, branch: place.branch, status: .found, worktree: MoveFixtures.worktree)
        let core = Core([.found(found)])
        #expect(await CoreWorktreeFinder(core: core).find(board: StudioFixtures.ccApp, place: place) == found)
        #expect(core.called == ["worktree.find"])
        #expect(core.params.first as? WorktreeFind.Params == WorktreeFind.Params(board: "pow/cc-app", checkout: place.checkout, branch: place.branch))

        let notReady = await CoreWorktreeFinder(core: Core([.error(CoreSupervisor.Failure.notReady)])).find(board: StudioFixtures.ccApp, place: place)
        #expect(notReady == WorktreeFind.Result(
            board: "pow/cc-app", checkout: place.checkout, branch: place.branch, status: .failed, message: "CC's core was not ready in time."))
        let none = await CoreWorktreeFinder(core: nil).find(board: StudioFixtures.ccApp, place: place)
        #expect(none.status == .failed && none.message == "CC's core is not running.")
    }

    @Test @MainActor func theDeskLooksThroughTheCoreThenRunsWhatThePersonConfirmed() async throws {
        let place = MoveFixtures.place
        let core = Core([
            .found(WorktreeFind.Result(board: "pow/cc-app", checkout: place.checkout, branch: place.branch, status: .found, worktree: MoveFixtures.worktree)),
            .started(Self.running), .ended(Self.ended(.done, stdout: MoveFixtures.closePassed)),
        ])
        let studio = StudioFixtures.model(StudioState())
        studio.macChanged(SessionsFixtures.mac)
        let desk = WriteLink.desk(core: core, studio: studio, authenticator: Passes())
        let write = MoveFixtures.move(.close, state: "In Review", typed: [.evidence: "https://github.com/pow/cc-app/pull/41"])
        let confirmation = try #require(desk.propose(write))
        try await until { confirmation.screen.lede.hasPrefix("This runs") }
        #expect(core.called == ["worktree.find"])
        confirmation.confirm()
        try await until { confirmation.state.isOver }
        #expect(core.called == ["worktree.find", "cycle.run", "cycle.wait"])
        #expect(confirmation.state == .ran(CycleRan(end: .done, stdout: MoveFixtures.closePassed)))
        #expect(confirmation.screen.printed?.text.hasSuffix("CC-14 is Done. The record is at .zones/audit/CC-14.md — commit it with the work.") == true)
    }
}

/// Nothing in the app can ask the core to run cycle but the writer, with a write the person
/// confirmed behind Touch ID or the Mac's password (CC-62): every source file of the app is read
/// for it, as CC-29's write is.
@Suite struct OnlyTheConfirmationRunsCycleTests {
    typealias Sources = OnlyTheConfirmationWritesTests

    @Test func theCoreIsAskedToRunCycleOnlyByTheWriterOfAConfirmedWrite() throws {
        // The core link's call, and the method it calls.
        #expect(try Sources.naming(#"(^|[^A-Za-z0-9_])runCycle\s*\("#) == ["CCCoreLink/CycleRun.swift", "CCPairing/WriteLink.swift"])
        #expect(try Sources.naming(#"CycleRun\.self"#) == ["CCCoreLink/CycleRun.swift", "CCCoreLink/Messages.swift"])
        #expect(try Sources.naming(#""cycle\.run""#) == ["CCCoreLink/CycleRun.swift"])
        // What runs is made in one place, from a move's own way and fields.
        #expect(try Sources.naming(#"CycleRun\.Params\s*\("#) == ["CCStudioModel/Moves/TaskMoveWay.swift"])
        // The writer calls it once, in its one function for it, which takes a confirmed write and
        // runs what that write carries; and only its send calls that function.
        let writer = try #require(try Sources.files().first { $0.path == "CCPairing/WriteLink.swift" }?.text)
        #expect(writer.components(separatedBy: "runCycle(").count == 2)
        let function = try #require(writer.range(of: "    private func runAsCycle(_ write: ConfirmedWrite) async -> WriteOutcome {"))
        let call = try #require(writer.range(of: "started = try await core.runCycle(run)"))
        #expect(function.upperBound < call.lowerBound)
        let body = writer[function.upperBound..<call.lowerBound]
        #expect(!body.contains("func ") && body.contains("guard let core, let run = write.cycle else {"))
        #expect(writer.components(separatedBy: "runAsCycle(").count == 3)
        #expect(writer.contains("        if write.cycle != nil { return await runAsCycle(write) }"))
        let send = try #require(writer.range(of: "public func send(_ write: ConfirmedWrite) async -> WriteOutcome {"))
        let sent = try #require(writer.range(of: "return await runAsCycle(write)"))
        #expect(send.upperBound < sent.lowerBound && !writer[send.upperBound..<sent.lowerBound].contains("func "))
    }
}
