import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// New task, scoping and asking for access (CC-38), end to end: a task's page offers what its
/// state allows; Ask for access… opens the form, which proposes its write to CC-29's desk;
/// Touch ID's stand-in passes; the real core sends it to the stub board once; the board's
/// answer names whoever paired the Mac, and the next new task carries that address; and the
/// task filed opens at its page, in Triage, with Scope it… The tests start processes, so they
/// run on their own.
@MainActor @Suite(.serialized) struct TaskWriteRealCoreTests {
    nonisolated static var canRun: Bool { Fixtures.realCore != nil && StubBoard.executable != nil }
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    /// Holds the desks the Studio's actions go to, once they are made.
    @MainActor final class Desks {
        var writes: WriteDesk?
        var forms: TaskFormDesk?
    }

    struct Passes: WriteAuthenticating {
        func authenticate(reason: String) async -> WriteAuthentication { .passed }
    }

    struct Writes: Decodable {
        struct Write: Decodable, Equatable {
            let method: String
            let path: String
            let body: String?
        }

        let writes: [Write]
    }

    func until(
        within limit: Duration = .seconds(30), sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + limit
        while !condition() {
            try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Confirms the desk's write and waits until it ended, then closes its sheet.
    func confirm(_ desks: Desks) async throws -> WriteConfirmationState {
        let confirmation = try #require(desks.writes?.current)
        confirmation.confirm()
        try await until { confirmation.state.isOver }
        let state = confirmation.state
        confirmation.cancel()
        return state
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func askingForAccessThenANewTaskGoThroughTheSheetOnceEachAndTheTaskOpensAtItsPage() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }

        let desks = Desks()
        let link = StudioLink(
            reader: BoardViewPoller(core: supervisor, interval: .milliseconds(200), followInterval: .milliseconds(200)),
            handOvers: supervisor.handOvers)
        let studio = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(
                open: { _ in }, showPairing: {}, setAppearance: { _ in }, decide: { _ = desks.writes?.propose($0) },
                compose: { desks.forms?.open($0) }),
            state: StudioState(paired: [board], core: .running(version: "0.1.0")))
        desks.writes = WriteLink.desk(core: supervisor, studio: studio, authenticator: Passes())
        desks.forms = TaskFormDesk(studio: studio, propose: { write, closed in desks.writes?.propose(write, closed: closed) != nil })
        link.feed(studio)
        await link.events.opened()

        // CC-5 is in Todo: its page offers its spec and asking for a zone.
        studio.open(.task(board, "CC-5"))
        try await until { studio.screen.page?.actions.isEmpty == false }
        let actions = try #require(studio.screen.page?.actions)
        #expect(actions.map(\.text) == ["Edit the spec…", "Ask for access…"])
        try await until { studio.state.views[board]?.view.zones?.rows.isEmpty == false }

        // Ask for access…: the form, then the sheet, then the core, once.
        studio.actions.perform(actions[1].action)
        let ask = try #require(desks.forms?.current)
        ask.choose(.zone, "core")
        ask.edit(.reason, "The menu reads the core's answers.")
        ask.edit(.alternative, "The menu waits until the core settles.")
        ask.submit()
        let asked = try await confirm(desks)
        guard case .done(let recordedBy, let made) = asked else {
            Issue.record("\(asked)")
            return
        }
        #expect(recordedBy == "owner@example.com")
        #expect(made?.request?.hasPrefix("REQ-") == true)
        #expect(desks.forms?.current == nil)
        // The board named whoever paired the Mac: the app knows the address now.
        #expect(studio.state.pairer(of: board) == "owner@example.com")

        // New task…: it carries that address, and the task filed opens at its page.
        let form = try #require(desks.forms?.open(.newTask(board)))
        #expect(form.screen.footer == "asking as owner@example.com: who paired this Mac with pow/cc-app.")
        form.edit(.title, "The forms")
        form.submit()
        let filed = try await confirm(desks)
        #expect(filed == .done(recordedBy: "owner@example.com", made: WriteMade(task: "CC-6")))
        #expect(studio.state.page == .task(board, "CC-6"))
        // Its page is read within the board's budget, which the reads and writes before it
        // used: up to a minute later.
        try await until(within: .seconds(90)) { studio.screen.page?.actions.map(\.text) == ["Scope it…", "Move to Todo"] }

        let writes = try JSONDecoder().decode(Writes.self, from: Data(try await stub.send(#"{"writes":true}"#).utf8)).writes
        #expect(writes.map { "\($0.method) \($0.path)" } == ["POST /v1/pow/cc-app/access-requests", "POST /v1/pow/cc-app/tasks"])
        #expect(writes.last?.body == #"{"title":"The forms","requested_by":"owner@example.com"}"#)
        let requests = try await stub.requests()
        #expect(!requests.contains { $0.path.hasPrefix("/v1/mcp") })
    }
}

/// What the core's answer to a task's write means for the form: what it made, and the board's
/// words field by field, through the writer of a confirmed write.
@MainActor @Suite struct TaskWriterTests {
    struct Passes: WriteAuthenticating {
        func authenticate(reason: String) async -> WriteAuthentication { .passed }
    }

    /// The outcome the form learns as the sheet of `write` closes, the core answering `json`.
    func outcome(of write: ProposedWrite, _ json: String) async throws -> WriteOutcome? {
        let core = CoreWriterTests.Core(answer: try JSONDecoder().decode(BoardWrite.Answer.self, from: Data(json.utf8)))
        let desk = WriteDesk(authenticator: Passes(), sender: CoreWriter(core: core), studio: nil)
        var learned: WriteOutcome??
        let confirmation = try #require(desk.propose(write) { learned = .some($0) })
        confirmation.confirm()
        let deadline = ContinuousClock.now + .seconds(5)
        while !confirmation.state.isOver {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(learned == nil)
        confirmation.cancel()
        #expect(core.called == ["board.write"])
        return try #require(learned)
    }

    @Test func aDoneAnswerCarriesWhatItMadeAndARefusalItsWordsFieldByField() async throws {
        let board = BoardName(tenant: "pow", repo: "cc-app")!
        let file = ProposedWrite(board: board, task: .file(plan: "P-1", item: "2", itemText: "The reader", title: nil))
        let filed = try await outcome(
            of: file,
            #"{"board":"pow/cc-app","action":"task.file","status":"done","task":"CC-6","item":"P-1#2","recorded_by":"owner@example.com"}"#)
        #expect(filed == .done(recordedBy: "owner@example.com", made: WriteMade(task: "CC-6", item: "P-1#2")))
        let scope = ProposedWrite(
            board: board, task: .scope(title: "The menu", fields: BoardWrite.TaskScope(task: "CC-5", affectedZones: [.init(id: "billing", mode: .write)])))
        let refused = try await outcome(
            of: scope,
            #"{"board":"pow/cc-app","action":"task.scope","status":"refused","http":422,"message":"No zone.","failures":[{"field":"affected_zones","message":"No zone."}]}"#)
        #expect(refused == .refused(http: 422, message: "No zone.", failures: [BoardWrite.Failure(field: "affected_zones", message: "No zone.")]))
        let interview = ProposedWrite(board: board, task: .interview(task: "CC-5", request: "The menu"))
        let drafted = try await outcome(
            of: interview,
            #"{"board":"pow/cc-app","action":"task.interview","status":"done","draft":{"goal":"The menu.","acceptance_criteria":[],"affected_zones":[],"topics":[],"unknowns":["goal"]}}"#)
        #expect(drafted == .done(recordedBy: nil, made: WriteMade(draft: BoardWrite.Draft(goal: "The menu.", unknowns: ["goal"]))))
    }
}
