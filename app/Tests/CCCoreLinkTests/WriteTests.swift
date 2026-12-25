import Foundation
import Testing
@testable import CCCoreLink

/// board.write (CC-29): its types, and the real core sending the one write of its list to the
/// stub board, once.
@Suite struct WriteTests {
    @Test func theFixturesReadAsTheirTypes() throws {
        let request = try CoreMessages.decode(CoreRequest<BoardWrite>.self, from: ProtocolFiles.fixture("board.write.request"))
        #expect(request.params == .decide(board: "pow/cc-app", request: "REQ-1", decision: .approved))
        let result = try CoreMessages.result(of: BoardWrite.self, from: ProtocolFiles.fixture("board.write.result"))
        #expect(result == BoardWrite.Answer(board: "pow/cc-app", action: .accessDecide, status: .done, recordedBy: "owner@example.com"))
    }

    /// The request carries an action and its fields, never a method or a path.
    @Test func theParamsAreTheBoardTheActionAndItsFieldsAndNothingElse() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let params = BoardWrite.Params.decide(board: "pow/cc-app", request: "REQ-7", decision: .denied)
        #expect(
            String(decoding: try encoder.encode(params), as: UTF8.self)
                == #"{"action":"access.decide","board":"pow/cc-app","fields":{"decision":"denied","request":"REQ-7"}}"#)
        // CC-38's follow CC-29's one, in the core's order, then CC-37's decision as a person, and
        // CC-40's moves of a task after them; a plan's writes follow those (CC-39, PlanWriteTests).
        #expect(
            BoardWrite.Action.allCases.prefix(16).map(\.rawValue) == [
                "access.decide", "task.create", "task.file", "task.scope", "task.todo", "task.interview", "access.request",
                "access.decide.person", "task.start", "task.pause", "task.cancel", "task.hand_in", "task.renew", "task.send_back",
                "task.check", "task.close",
            ])
        // CC-41's last, each with a person's session.
        #expect(
            BoardWrite.Action.allCases.suffix(12).map(\.rawValue) == [
                "settings.mode", "settings.failure_policy", "settings.pr_policy", "settings.proof", "zones.edit",
                "member.add", "member.role", "member.remove", "machine.revoke", "pair.approve", "pair.invite", "pair.connector",
            ])
        #expect(BoardWrite.Decision.allCases.map(\.rawValue) == ["approved", "denied"])
    }

    /// One answer of each status, as the core writes them: each decodes, and encodes again to
    /// the same JSON. A refusal holds the board's words whole, past the 500 characters other
    /// messages have.
    @Test(arguments: [
        #"{"id":1,"result":{"board":"pow/cc-app","action":"access.decide","status":"done"}}"#,
        #"{"id":2,"result":{"board":"pow/cc-app","action":"access.decide","status":"refused","http":403,"message":"\#(String(repeating: "This board has 2 members. ", count: 22))"}}"#,
        #"{"id":3,"result":{"board":"pow/cc-app","action":"access.decide","status":"failed","sent":true,"message":"dash.commitcycle.com answered 503, and nothing was sent again."}}"#,
    ])
    func eachAnswerDecodesAndEncodesAgainToTheSameJSON(_ line: String) throws {
        let decode = try #require(CoreMessages.types["board.write.result"])
        let again = try decode(Data(line.utf8))
        #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(Data(line.utf8)))
    }

    /// CC-38's fixtures, core/protocol/fixtures/board.write/: each request reads as its typed
    /// fields and encodes again to the same JSON, and each result reads as its answer.
    @Test func theTaskWritesFixturesReadAsTheirTypes() throws {
        let expected: [(String, BoardWrite.Fields)] = [
            (
                "task.create",
                .taskCreate(BoardWrite.TaskCreate(title: "Add a dismissable discount banner to the pricing page", requestedBy: "owner@example.com"))
            ),
            ("task.file", .taskFile(BoardWrite.TaskFile(plan: "P-1", item: "2"))),
            ("task.todo", .taskTodo(BoardWrite.TaskTodo(task: "CC-3"))),
            ("access.request", .accessRequest(BoardWrite.AccessRequest(
                task: "CC-4", zone: "core", mode: .write, reason: "It reads the core state to show it in the menu.",
                alternative: "The menu shows the board only, without the core state."))),
        ]
        for (name, fields) in expected {
            let request = try CoreMessages.decode(CoreRequest<BoardWrite>.self, from: ProtocolFiles.fixture("board.write/\(name).request"))
            #expect(request.params == BoardWrite.Params(board: "pow/cc-app", fields: fields), "\(name)")
        }
        for name in ["task.create", "task.file", "task.scope", "task.todo", "task.interview", "access.request"] {
            let line = try ProtocolFiles.fixture("board.write/\(name).request")
            let params = try #require(try CoreMessages.decode(CoreRequest<BoardWrite>.self, from: line).params)
            #expect(params.action.rawValue == name)
            let again = try JSONEncoder().encode(params)
            let message = try JSONSerialization.jsonObject(with: line) as? [String: Any]
            let original = try JSONSerialization.data(withJSONObject: message?["params"] ?? [:], options: [.sortedKeys])
            #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(original), "\(name)")
            let decode = try #require(CoreMessages.types["board.write.result"])
            let result = try ProtocolFiles.fixture("board.write/\(name).result")
            #expect(try ProtocolFiles.canonical(try decode(result)) == ProtocolFiles.canonical(result), "\(name)")
        }
        let scope = try CoreMessages.result(of: BoardWrite.self, from: ProtocolFiles.fixture("board.write/task.scope.result"))
        #expect(scope.status == .refused && scope.http == 422)
        #expect(scope.failures?.map(\.field) == ["affected_zones"])
        #expect(scope.failures?.first?.message == scope.message)
        let filed = try CoreMessages.result(of: BoardWrite.self, from: ProtocolFiles.fixture("board.write/task.file.result"))
        #expect(filed == BoardWrite.Answer(
            board: "pow/cc-app", action: .taskFile, status: .done, recordedBy: "owner@example.com", task: "CC-6", item: "P-1#2"))
        let drafted = try CoreMessages.result(of: BoardWrite.self, from: ProtocolFiles.fixture("board.write/task.interview.result"))
        #expect(drafted.draft?.unknowns.count == 4)
        #expect(drafted.recordedBy == nil && drafted.task == nil)
    }

    @Test func anActionTheAppDoesNotKnowFailsTheMessage() {
        let line = Data(#"{"id":1,"result":{"board":"pow/cc-app","action":"task.merge","status":"done"}}"#.utf8)
        #expect(throws: (any Error).self) { try CoreMessages.result(of: BoardWrite.self, from: line) }
    }
}

/// CC-38's writes through the real core: a new task, a scope the board refuses under its field
/// and one it takes, an access request, and a draft with no model to draft it, each sent once
/// to the stub board and answered in its words.
@Suite(.serialized) struct TaskWritesThroughTheRealCoreTests {
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theCoreSendsEachWriteOnceAndHandsBackTheBoardsWords() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()
        func send(_ fields: BoardWrite.Fields) async throws -> BoardWrite.Answer {
            try await supervisor.sendWrite(BoardWrite.Params(board: stub.board, fields: fields))
        }

        // A new task with no address: the board records it as asked by "unknown".
        let created = try await send(.taskCreate(BoardWrite.TaskCreate(title: "The forms")))
        #expect(created == BoardWrite.Answer(board: "pow/cc-app", action: .taskCreate, status: .done, recordedBy: "unknown", task: "CC-6"))

        // A zone the board does not hold: refused in its words, under the field.
        let refused = try await send(.taskScope(BoardWrite.TaskScope(task: "CC-5", affectedZones: [BoardWrite.Zone(id: "billing", mode: .write)])))
        #expect(refused.status == .refused && refused.http == 422)
        #expect(refused.failures?.map(\.field) == ["affected_zones"])
        #expect(refused.message?.hasPrefix("This board has no zone called \"billing\". It holds: core.") == true)

        let scoped = try await send(.taskScope(BoardWrite.TaskScope(task: "CC-5", goal: "The menu lists each board.", topics: ["frontend"])))
        #expect(scoped == BoardWrite.Answer(board: "pow/cc-app", action: .taskScope, status: .done, task: "CC-5"))

        // An access request, in the name of whoever paired the key.
        let asked = try await send(
            .accessRequest(
                BoardWrite.AccessRequest(
                    task: "CC-5", zone: "core", mode: .read, reason: "The menu reads the core's answers.",
                    alternative: "The menu waits until the core settles.")))
        #expect(asked.status == .done && asked.task == "CC-5" && asked.recordedBy == "owner@example.com")
        #expect(asked.request?.hasPrefix("REQ-") == true)

        // No model to draft with: the board's sentence, word for word.
        let drafted = try await send(.taskInterview(BoardWrite.TaskInterview(request: "The forms")))
        #expect(drafted.status == .refused && drafted.http == 501)
        #expect(drafted.message == "No model is configured for this deployment. Fill in the four fields directly.")

        // Each sent once, to the route of its action, and nothing else written.
        let writes = try JSONDecoder().decode(WriteThroughTheRealCoreTests.Writes.self, from: try await stub.send(#"{"writes":true}"#)).writes
        #expect(writes.map { "\($0.method) \($0.path)" } == [
            "POST /v1/pow/cc-app/tasks", "PUT /v1/pow/cc-app/tasks/CC-5", "PUT /v1/pow/cc-app/tasks/CC-5",
            "POST /v1/pow/cc-app/access-requests", "POST /v1/pow/cc-app/interview",
        ])
        #expect(writes.first?.body == #"{"title":"The forms"}"#)
        #expect(writes[2].body == #"{"goal":"The menu lists each board.","topics":["frontend"]}"#)
        _ = supervisor.stopAndWait(timeout: .seconds(1))
    }
}

/// The real core sends the stub board the one write of its list, once for each call, and the
/// stub's next read shows it; a team board refuses it in its own words. They run one at a
/// time with the other tests that start the stub board.
@Suite(.serialized) struct WriteThroughTheRealCoreTests {
    struct Writes: Decodable {
        struct Write: Decodable, Equatable {
            let method: String
            let path: String
            let body: String?
        }

        let writes: [Write]
    }

    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theCoreSendsTheDecisionOnceAndATeamBoardRefusesItInItsWords() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()

        // A team board: refused with the board's own 403 sentence, whole, and nothing decided.
        _ = try await stub.send(#"{"members":2}"#)
        let refused = try await supervisor.sendWrite(.decide(board: stub.board, request: "REQ-1", decision: .approved))
        #expect(refused.status == .refused)
        #expect(refused.http == 403)
        let message = try #require(refused.message)
        #expect(message.hasPrefix("This board has 2 members, so answering an access request from a paired machine is not the way through here"))
        #expect(message.hasSuffix("on a board with somebody to ask it cannot be the one that says yes."))
        #expect(message.count > 500)

        // A board with one member: done, in the name of whoever paired the key.
        _ = try await stub.send(#"{"members":1}"#)
        let done = try await supervisor.sendWrite(.decide(board: stub.board, request: "REQ-1", decision: .approved))
        #expect(done == BoardWrite.Answer(board: "pow/cc-app", action: .accessDecide, status: .done, recordedBy: "owner@example.com"))

        // Decided once: the board says so when asked again.
        let again = try await supervisor.sendWrite(.decide(board: stub.board, request: "REQ-1", decision: .denied))
        #expect(again.status == .refused)
        #expect(again.message == "REQ-1 was already approved by owner@example.com.")

        let writes = try JSONDecoder().decode(Writes.self, from: try await stub.send(#"{"writes":true}"#)).writes
        let body = #"{"state":"approved","ttl_hours":null,"channel":"mac"}"#
        #expect(writes.count == 3)
        #expect(writes.allSatisfy { $0.method == "POST" && $0.path == "/v1/pow/cc-app/access-requests/REQ-1/resolve" })
        #expect(writes.prefix(2).allSatisfy { $0.body == body })
        #expect(writes.last?.body == #"{"state":"denied","ttl_hours":null,"channel":"mac"}"#)
        // Nothing else the core sent the board was anything but a read, and none reached /v1/mcp.
        let requests = try await stub.requests()
        #expect(requests.filter { $0.method != "GET" }.count == 3)
        #expect(!requests.contains { $0.path.hasPrefix("/v1/mcp") })
        _ = supervisor.stopAndWait(timeout: .seconds(1))
    }
}
