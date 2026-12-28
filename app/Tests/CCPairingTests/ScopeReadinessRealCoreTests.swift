import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The scope form's preview of the gate (CC-85), end to end through the real core and the stub
/// board: the form reads CC-5's spec whole as it opens, as CC-74's does, and from then on each
/// change a person types asks the core how near CC-5 is to the gate, which answers by the board's
/// rules from what it holds. While the person types, nothing is read of the board for it and
/// nothing is written: the board answers the reader's own schedule alone. The test starts
/// processes, so it runs on its own.
@MainActor @Suite(.serialized) struct ScopeReadinessRealCoreTests {
    nonisolated static var canRun: Bool { Fixtures.realCore != nil && StubBoard.executable != nil }
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    /// The app's word from the core, as CCForMac asks it.
    struct CoreReadiness: GateReadinessReading {
        let core: any CoreCalling

        func readiness(board: BoardName, task: String, answers: GateReadiness.Answers) async -> GateReadiness.Readiness? {
            try? await core.gateReadiness(board: board.description, task: task, answers: answers).readiness
        }
    }

    /// The summary the form shows, once it shows one.
    func summary(_ form: TaskForm) -> GateReadinessSummary? {
        if case .said(let summary)? = form.screen.readiness { summary } else { nil }
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func asThePersonTypesTheFormSaysHowNearTheTaskIsToTheGateAndNothingGoesToTheBoard() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [credential] })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        // The reader reads the board, its tasks and its zone map, as it does while the Studio is open.
        #expect(try await supervisor.readerVisible(true) == true)
        let deadline = ContinuousClock.now + waitLimit
        while try await supervisor.boardView(board.description, timeout: .seconds(20)).view?.zones == nil {
            try #require(ContinuousClock.now < deadline, "the reader never read the zone map")
            try await Task.sleep(for: .milliseconds(100))
        }

        var proposed: [ProposedWrite] = []
        let form = TaskForm(
            .scope(board, task: "CC-5"), context: TaskForm.Context(),
            propose: { write, _ in
                proposed.append(write)
                return true
            }, reader: CoreTaskSpecReader(core: supervisor), readiness: CoreReadiness(core: supervisor))

        // CC-5 as the board holds it: nothing answered but its zones, declared none, and the
        // quality gate: Spec 2/5, in the gate's words.
        try await until { self.summary(form) != nil }
        let opened = try #require(summary(form))
        #expect(opened.score == "Spec 2/5")
        #expect(opened.items.map(\.title) == ["What it should do", "What it must NOT do", "How we know it worked"])
        #expect(opened.items.map(\.message) == [GateReadiness.Gap.Field.goal, .nonGoals, .acceptanceCriteria].map { GateReadinessFixtures.gap($0).message })
        #expect(form.screen.fields.filter { $0.gate != nil }.map(\.id) == [.goal, .nonGoals, .criteria])
        let before = try await stub.requests().count

        // Each change asks again: the count follows what is typed.
        form.edit(.goal, "The menu shows each board.")
        try await until { self.summary(form)?.score == "Spec 3/5" }
        form.edit(.nonGoals, "No board is read for it.")
        try await until { self.summary(form)?.score == "Spec 4/5" }
        form.edit(.criteria, "The menu lists every paired board.")
        try await until { self.summary(form)?.headline == "Ready for the gate" }
        #expect(summary(form)?.note == GateReadinessSummary.readyNote)
        // A zone the core's map does not hold is the gate's refusal, in its words.
        form.setZone("ghost", .read)
        try await until { self.summary(form)?.headline == "A zone is not on the zone map" }
        #expect(summary(form)?.items.map(\.message) == [GateReadinessFixtures.notOnTheMap("ghost")])
        #expect(form.screen.fields.first { $0.id == .zones }?.gate == GateReadinessFixtures.notOnTheMap("ghost"))
        form.setZone("ghost", nil)
        try await until { self.summary(form)?.headline == "Ready for the gate" }

        // Nothing was proposed, and the board answered no request of the form's: whatever came
        // after the spec's read is the reader's own, a GET of its lists, never of CC-5.
        #expect(proposed.isEmpty)
        let since = try await stub.requests().dropFirst(before)
        #expect(since.allSatisfy { $0.method == "GET" && !$0.path.contains("/tasks/CC-5") }, "\(since.map { "\($0.method) \($0.path)" })")
        #expect(form.screen.submit.isEnabled)
        form.cancel()
        #expect(try await supervisor.readerVisible(false) == false)
    }
}

extension ScopeReadinessRealCoreTests {
    /// A task the board holds with no list of zones at all (CC-87): the core says so as the form
    /// reads its spec, the preview counts the zones as the form would send them, none so far, and
    /// the form sends none, as the console's scope form does. The gate refused it otherwise.
    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aTaskThatDeclaresNoZonesIsSentWithNoneAndThePreviewCountsThem() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        #expect(try await stub.send(#"{"unset_zones":{"task":"CC-5"}}"#).contains("\"ok\":true"))
        let credential = stub.credential
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [credential] })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        #expect(try await supervisor.readerVisible(true) == true)
        let deadline = ContinuousClock.now + waitLimit
        while try await supervisor.boardView(board.description, timeout: .seconds(20)).view?.zones == nil {
            try #require(ContinuousClock.now < deadline, "the reader never read the zone map")
            try await Task.sleep(for: .milliseconds(100))
        }

        // The core's answer says CC-5 declares no zones, and answers its list empty.
        let spec = await CoreTaskSpecReader(core: supervisor).spec(board: board, task: "CC-5")
        #expect(spec.zonesDeclared == false && spec.affectedZones == [])

        var proposed: [ProposedWrite] = []
        let form = TaskForm(
            .scope(board, task: "CC-5"), context: TaskForm.Context(),
            propose: { write, _ in
                proposed.append(write)
                return true
            }, reader: CoreTaskSpecReader(core: supervisor), readiness: CoreReadiness(core: supervisor))
        // The gate misses its goal, non-goals and criteria, and not its zones: the form sends them.
        try await until { self.summary(form) != nil }
        #expect(summary(form)?.items.map(\.title) == ["What it should do", "What it must NOT do", "How we know it worked"])
        #expect(form.screen.fields.first { $0.id == .zones }?.gate == nil)
        // Sent with nothing else changed, it declares none.
        form.submit()
        #expect(proposed.map { $0.params?.fields } == [.taskScope(BoardWrite.TaskScope(task: "CC-5", affectedZones: []))])
        form.cancel()
    }
}

/// The gate's words the catalog draws are the core's own (CC-85): each one its fixtures hold,
/// core/protocol/fixtures/gate.readiness/, which the core writes from its copy of the board's rules.
@Suite struct GateReadinessWordsTests {
    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CCPairingTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // app
        .deletingLastPathComponent()
        .appendingPathComponent("core/protocol/fixtures", isDirectory: true)

    static func fixture(_ name: String) throws -> GateReadiness.Readiness {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("\(name).json"))
        return try JSONDecoder().decode(CoreResult<GateReadiness>.self, from: data).result.readiness
    }

    @Test func theCatalogsWordsAreTheCoresFixtures() throws {
        let gaps = try Self.fixture("gate.readiness/spec.result").spec + Self.fixture("gate.readiness/declare.result").spec
        #expect(gaps.map(\.field) == GateReadiness.Gap.Field.allCases)
        #expect(gaps == GateReadiness.Gap.Field.allCases.map(GateReadinessFixtures.gap))
        let zones = try #require(try Self.fixture("gate.readiness/file.result").zones)
        #expect(
            zones.map(\.message) == [
                GateReadinessFixtures.file(name: "Keys and sessions", owner: "owner@example.com", task: "CC-85", zone: "keys"),
                GateReadinessFixtures.notOnTheMap("ghost"),
            ])
        let waiting = try #require(try Self.fixture("gate.readiness.result").zones)
        #expect(
            waiting.map(\.message) == [
                GateReadinessFixtures.waiting(name: "Keys and sessions", owner: "owner@example.com", request: "REQ-12", board: "pow/cc-app")
            ])
        // The task page's, as the core builds it of the stub board: the zone the page's catalog draws.
        let page = try Data(contentsOf: Self.fixtures.appendingPathComponent("page.view/task-readiness.result.json"))
        let task = try #require(try JSONDecoder().decode(CoreResult<PageView>.self, from: page).result.view?.task)
        #expect(
            task.readiness?.zones?.map(\.message) == [
                GateReadinessFixtures.waiting(name: "Database schema", owner: "owner@example.com", request: "REQ-30", board: "pow/cc-app")
            ])
    }
}
