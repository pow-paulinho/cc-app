import CCBoardView
import Foundation
import Testing
@testable import CCCoreLink

// How near a task is to the gate (CC-85): gate.readiness's answers as the core writes them, the
// one at the top of the fixtures and those in its folder; the lists the app knows, against the
// core's own; and the call through the real core, from what it read of the stub board, with no
// request of its own to the board.

@Suite struct GateReadinessTests {
    static func resultFixtures() throws -> [String] {
        let folder = try FileManager.default.contentsOfDirectory(atPath: ProtocolFiles.fixtures.appendingPathComponent("gate.readiness").path)
            .filter { $0.hasSuffix(".result.json") }
            .map { "gate.readiness/\($0.dropLast(".json".count))" }
        return (["gate.readiness.result"] + folder).sorted()
    }

    /// One of core/src/protocol/messages.ts's lists, `export const <name> = [...] as const;`.
    static func coreList(_ name: String) throws -> [String] {
        let text = try String(contentsOf: ProtocolFiles.repository.appendingPathComponent("core/src/protocol/messages.ts"), encoding: .utf8)
        let pattern = try NSRegularExpression(pattern: "export const \(name) = \\[([^\\]]*)\\] as const;")
        let range = NSRange(text.startIndex..., in: text)
        guard let match = pattern.firstMatch(in: text, range: range), let list = Range(match.range(at: 1), in: text) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return text[list].split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"\n")) }
            .filter { !$0.isEmpty }
    }

    @Test(arguments: try resultFixtures())
    func eachAnswerDecodesStrictlyAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let fixture = try ProtocolFiles.fixture(name)
        let answer = try CoreMessages.decode(CoreResult<GateReadiness>.self, from: fixture)
        #expect(try ProtocolFiles.canonical(try CoreMessages.encode(answer)) == ProtocolFiles.canonical(fixture))
        // Ready only with nothing missing and nothing unread; the zones only once the spec is complete.
        let readiness = answer.result.readiness
        #expect(readiness.ready == (readiness.spec.isEmpty && readiness.zones == [] && readiness.unread == nil), "\(name)")
        if !readiness.spec.isEmpty { #expect(readiness.zones == nil && readiness.unread != .zones && readiness.unread != .requests, "\(name)") }
        #expect((0...GateReadiness.Readiness.total).contains(readiness.score), "\(name)")
    }

    @Test func theFixturesHoldEveryStateTheAppDraws() throws {
        let all = try Self.resultFixtures().map { try JSONDecoder().decode(CoreResult<GateReadiness>.self, from: ProtocolFiles.fixture($0)).result.readiness }
        #expect(all.contains { !$0.spec.isEmpty })
        #expect(Set(all.flatMap(\.spec).map(\.field)) == Set(GateReadiness.Gap.Field.allCases))
        #expect(all.contains { $0.ready })
        #expect(all.contains { $0.waiting.contains { $0.request != nil } })
        #expect(all.contains { $0.waiting.contains { $0.request == nil } })
        #expect(Set(all.flatMap { $0.zones ?? [] }.map(\.why)) == Set(GateReadiness.ZoneCheck.Why.allCases))
        #expect(Set(all.compactMap(\.unread)) == Set(GateReadiness.Unread.allCases))
    }

    @Test func theAppKnowsTheCoresListsAndNoOther() throws {
        #expect(GateReadiness.Gap.Field.allCases.map(\.rawValue) == (try Self.coreList("SPEC_FIELDS")))
        #expect(GateReadiness.ZoneCheck.Why.allCases.map(\.rawValue) == (try Self.coreList("READINESS_ZONE_REASONS")))
        #expect(GateReadiness.Unread.allCases.map(\.rawValue) == (try Self.coreList("READINESS_UNREAD")))
    }

    @Test func theCallSendsTheWholeSpecAsTheBoardNamesIt() throws {
        let answers = GateReadiness.Answers(
            goal: "A goal.", nonGoals: "", acceptanceCriteria: ["It shows."], affectedZones: [.init(id: "core", mode: .write)],
            qualityGate: "none")
        let params = GateReadiness.Params(board: "pow/cc-app", task: "CC-85", answers: answers)
        let json = String(decoding: try CoreMessages.encode(params), as: UTF8.self)
        #expect(
            try ProtocolFiles.canonical(Data(json.utf8))
                == ProtocolFiles.canonical(
                    Data(
                        #"{"board":"pow/cc-app","task":"CC-85","answers":{"goal":"A goal.","non_goals":"","acceptance_criteria":["It shows."],"affected_zones":[{"id":"core","mode":"write"}],"quality_gate":"none"}}"#
                            .utf8)))
    }

    @Test func anAnswerLeftOutIsNotSentAndTheFixtureOfOneDecodes() throws {
        let params = GateReadiness.Params(
            board: "pow/cc-app", task: "CC-85", answers: GateReadiness.Answers(goal: "A goal.", acceptanceCriteria: [], qualityGate: "none"))
        #expect(
            try ProtocolFiles.canonical(try CoreMessages.encode(params))
                == ProtocolFiles.canonical(
                    Data(#"{"board":"pow/cc-app","task":"CC-85","answers":{"goal":"A goal.","acceptance_criteria":[],"quality_gate":"none"}}"#.utf8)))
        let fixture = try ProtocolFiles.fixture("gate.readiness/left-out.request")
        let request = try CoreMessages.decode(CoreRequest<GateReadiness>.self, from: fixture)
        let answers = try #require(request.params?.answers)
        #expect(answers.affectedZones == nil)
        #expect(answers.goal != nil)
        #expect(try ProtocolFiles.canonical(try CoreMessages.encode(request)) == ProtocolFiles.canonical(fixture))
    }

    /// A task's page in Todo as the core builds it from the stub board: its readiness, its zone
    /// waiting on its owner with the request that asks, decodes strictly and encodes again to the
    /// same JSON.
    @Test func theTaskPageFixtureCarriesHowNearTheTaskIsToTheGate() throws {
        let fixture = try ProtocolFiles.fixture("page.view/task-readiness.result")
        let decode = try #require(CoreMessages.types["page.view.result"])
        #expect(try ProtocolFiles.canonical(try decode(fixture)) == ProtocolFiles.canonical(fixture))
        let task = try #require(try CoreMessages.result(of: PageView.self, from: fixture).view?.task)
        #expect(task.state == "Todo")
        let readiness = try #require(task.readiness)
        #expect(readiness.score == 5 && readiness.spec.isEmpty && readiness.unread == nil && !readiness.ready)
        #expect(readiness.zones?.map(\.zone) == ["schema"])
        #expect(readiness.waiting.map(\.request) == ["REQ-30"])
        #expect(readiness.zones?.first?.message.hasPrefix(#""Database schema" is high risk and needs owner@example.com"#) == true)
    }

    @Test func aReasonThisAppDoesNotKnowFailsTheAnswer() throws {
        let line = #"{"id":1,"result":{"board":"pow/cc-app","task":"CC-1","readiness":{"score":5,"spec":[],"zones":[{"zone":"x","why":"plan","message":"m"}],"ready":false}}}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(CoreResult<GateReadiness>.self, from: Data(line.utf8)) }
    }
}

extension BoardReaderTests {
    /// gate.readiness through the real core, from the zone map it read of the stub board, as a
    /// person types: no request of its own to the board, however often it is asked.
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func howNearATaskIsToTheGateComesThroughTheRealCoreFromWhatItRead() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let supervisor = try makeSupervisor(stub)
        await supervisor.start()
        #expect(try await supervisor.readerVisible(true) == true)
        _ = try await waitForView(supervisor, stub.board) { $0.isRead }
        let before = try await stub.requests().count

        var answers = GateReadiness.Answers(goal: "", nonGoals: "", acceptanceCriteria: [], affectedZones: [], qualityGate: "none")
        let empty = try await supervisor.gateReadiness(board: stub.board, task: "CC-4", answers: answers).readiness
        #expect(empty.score == 2)
        #expect(empty.spec.map(\.field) == [.goal, .nonGoals, .acceptanceCriteria])
        #expect(empty.spec.first?.message == "Say what this should do. One sentence is enough.")

        answers.goal = "Show how near a task is to the gate."
        answers.nonGoals = "No board call."
        answers.acceptanceCriteria = ["It shows."]
        answers.affectedZones = [.init(id: "core", mode: .write)]
        let ready = try await supervisor.gateReadiness(board: stub.board, task: "CC-4", answers: answers).readiness
        #expect(ready == GateReadiness.Readiness(score: 5, zones: [], ready: true))

        // Left out, the zones are as the board holds them, as the reader read the task: the core, for reading.
        answers.affectedZones = nil
        let asHeld = try await supervisor.gateReadiness(board: stub.board, task: "CC-4", answers: answers).readiness
        #expect(asHeld == GateReadiness.Readiness(score: 5, zones: [], ready: true))
        // Of a task the reader holds nothing of, they are not known.
        let unknown = try await supervisor.gateReadiness(board: stub.board, task: "CC-404", answers: answers).readiness
        #expect(unknown == GateReadiness.Readiness(score: 5, unread: .task, ready: false))

        answers.affectedZones = [.init(id: "core", mode: .write), .init(id: "ghost", mode: .read)]
        let ghost = try await supervisor.gateReadiness(board: stub.board, task: "CC-4", answers: answers).readiness
        #expect(
            ghost.zones == [
                .init(zone: "ghost", why: .zone, message: #""ghost" is not a zone in this repository. Run `cycle sync` if the zone map changed."#)
            ])
        await #expect(
            throws: CoreProcess.Failure.refused(CoreError(code: .unknownBoard, message: "This core holds no key for pow/other."))
        ) { try await supervisor.gateReadiness(board: "pow/other", task: "CC-4", answers: answers) }

        // Nothing went to the board for it: what the stub answered since the read is the reader's
        // own schedule, reads of other things. The core's tests pin that gate.readiness sends no
        // request at all, on a clock they move.
        let since = try await stub.requests().dropFirst(before)
        #expect(since.allSatisfy { $0.method == "GET" && !$0.path.contains("/tasks/CC-4") }, "\(Array(since))")
        #expect(try await supervisor.readerVisible(false) == false)
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }

    /// A task's page through the real core: CC-5 in Todo, nothing answered but its zones, declared
    /// none, and its quality gate, says Spec 2/5 and what it lacks in the gate's words. It declares
    /// no zone that needs its owner, so once its page's reads are done, its mentions the last of
    /// them, the board was asked for no approval. A task after the gate says nothing of it: the
    /// core's tests hold that, on a clock they move.
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aTaskPageBeforeTheGateSaysHowNearItIsThroughTheRealCore() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let supervisor = try makeSupervisor(stub)
        await supervisor.start()
        #expect(try await supervisor.readerVisible(true) == true)
        _ = try await waitForView(supervisor, stub.board) { $0.isRead }
        let pages = PageReaderTests()

        let todo = try await supervisor.openPage(.task("CC-5"), on: stub.board)
        let read = try await pages.waitForPage(supervisor, todo) { snapshot in
            guard snapshot.state == .content, case .read? = snapshot.task?.mentions else { return false }
            return true
        }
        let task = try #require(read.task)
        #expect(
            task.readiness
                == GateReadiness.Readiness(
                    score: 2,
                    spec: [
                        .init(field: .goal, message: "Say what this should do. One sentence is enough."),
                        .init(
                            field: .nonGoals,
                            message:
                                "Say what this must NOT do. This is the field that prevents most accidents — name the tempting adjacent change that is out of scope."
                        ),
                        .init(field: .acceptanceCriteria, message: "Say how anyone would know this worked. It becomes the checklist at review."),
                    ], ready: false))
        let requests = try await stub.requests()
        #expect(requests.allSatisfy { !$0.path.contains("state=approved") }, "\(requests.map(\.path))")
        #expect(try await supervisor.readerVisible(false) == false)
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }
}
