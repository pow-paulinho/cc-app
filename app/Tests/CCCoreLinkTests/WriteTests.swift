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
        // CC-41's, each with a person's session, after CC-29's one.
        #expect(BoardWrite.Action.allCases.map(\.rawValue) == [
            "access.decide", "settings.mode", "settings.failure_policy", "settings.pr_policy", "settings.proof", "zones.edit",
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

    @Test func anActionTheAppDoesNotKnowFailsTheMessage() {
        let line = Data(#"{"id":1,"result":{"board":"pow/cc-app","action":"task.close","status":"done"}}"#.utf8)
        #expect(throws: (any Error).self) { try CoreMessages.result(of: BoardWrite.self, from: line) }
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
