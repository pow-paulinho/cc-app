import Foundation
import Testing
@testable import CCCoreLink

/// The moves of a task (CC-40): their fixtures, under core/protocol/fixtures/moves/, read as
/// board.write's types, and the real core sends the stub board each move once, the gate's
/// refusals in its words, and a reviewer's not at all without a person signed in.
@Suite struct MoveWriteTests {
    static let moves = ProtocolFiles.fixtures.appendingPathComponent("moves", isDirectory: true)

    static func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: moves.path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(".json".count)) }
            .sorted()
    }

    @Test func everyMoveOfTheTableHasItsFixtures() throws {
        let names = try Self.names()
        // The moves come after CC-29's decision, CC-38's writes and CC-37's decision as a
        // person, and before CC-39's plans and CC-41's administration.
        let all = BoardWrite.Action.allCases
        let after = try #require(all.firstIndex(of: .accessDecidePerson)) + 1
        let actions = all[after..<after + 8].map(\.rawValue)
        #expect(actions == ["task.start", "task.pause", "task.cancel", "task.hand_in", "task.renew", "task.send_back", "task.check", "task.close"])
        #expect(names == (actions + ["illegal"]).flatMap { ["\($0).request", "\($0).result"] }.sorted())
    }

    @Test(arguments: try names())
    func eachFixtureDecodesAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let fixture = try Data(contentsOf: Self.moves.appendingPathComponent("\(name).json"))
        let decode = try #require(CoreMessages.types[name.hasSuffix(".request") ? "board.write.request" : "board.write.result"])
        let again = try decode(fixture)
        #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(fixture))
    }

    @Test func theFixturesReadAsTheirMoves() throws {
        func params(_ name: String) throws -> BoardWrite.Params? {
            let line = try Data(contentsOf: Self.moves.appendingPathComponent("\(name).request.json"))
            return try CoreMessages.decode(CoreRequest<BoardWrite>.self, from: line).params
        }
        func answer(_ name: String) throws -> BoardWrite.Answer {
            try CoreMessages.result(of: BoardWrite.self, from: Data(contentsOf: Self.moves.appendingPathComponent("\(name).result.json")))
        }
        #expect(
            try params("task.start")
                == BoardWrite.Params(board: "pow/cc-app", fields: .move(.start(task: "CC-5", branch: "task/CC-5-the-menu", checkout: "/Users/owner/cc-app"))))
        #expect(
            try answer("task.start")
                == BoardWrite.Answer(
                    board: "pow/cc-app", action: .taskStart, status: .done, recordedBy: "owner@example.com", task: "CC-5", branch: "task/CC-5-the-menu",
                    expires: "2026-12-25T18:00:00.000Z"))
        #expect(try answer("task.hand_in").noteKept == true)
        #expect(try params("task.check") == BoardWrite.Params(board: "pow/cc-app", fields: .move(.check(task: "CC-5", criterion: 1, checked: true))))
        #expect(try params("task.close")?.action == .taskClose)
        let illegal = try answer("illegal")
        #expect(illegal.status == .refused && illegal.http == 422 && illegal.message == #""Canceled" is final. Nothing moves out of it."#)
        // Field by field too, as CC-38's refusals are.
        #expect(illegal.failures?.map(\.field) == ["state"])
    }

    /// A move's request carries the action and its fields, never a method or a path; a
    /// start's branch and folder are left out when not given.
    @Test func aMoveIsTheBoardTheActionAndItsFieldsAndNothingElse() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func json(_ move: BoardWrite.Move) throws -> String {
            String(decoding: try encoder.encode(BoardWrite.Params(board: "pow/cc-app", fields: .move(move))), as: UTF8.self)
        }
        #expect(try json(.start(task: "CC-5", branch: nil, checkout: nil)) == #"{"action":"task.start","board":"pow/cc-app","fields":{"task":"CC-5"}}"#)
        #expect(
            try json(.sendBack(task: "CC-4", reason: "The banner does not dismiss."))
                == #"{"action":"task.send_back","board":"pow/cc-app","fields":{"reason":"The banner does not dismiss.","task":"CC-4"}}"#)
        #expect(
            try json(.close(task: "CC-4", evidence: [], override: nil)) == #"{"action":"task.close","board":"pow/cc-app","fields":{"evidence":[],"task":"CC-4"}}"#)
        #expect(BoardWrite.Move.check(task: "CC-4", criterion: 2, checked: false).isReviewers)
        #expect(!BoardWrite.Move.renew(task: "CC-2").isReviewers)
    }

    /// The fields of another move fail the message: a pause carries a reason.
    @Test func aMoveWithoutItsFieldsFailsTheMessage() {
        let line = Data(#"{"id":1,"method":"board.write","params":{"board":"pow/cc-app","action":"task.pause","fields":{"task":"CC-2"}},"timeout_ms":20000}"#.utf8)
        #expect(throws: (any Error).self) { try CoreMessages.decode(CoreRequest<BoardWrite>.self, from: line) }
    }
}

/// The real core sends the stub board each move once, through the gate as the board runs it.
@Suite(.serialized) struct MoveThroughTheRealCoreTests {
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theCoreSendsEachMoveOnceAndTheGateRefusesInItsWords() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()
        func send(_ move: BoardWrite.Move) async throws -> BoardWrite.Answer {
            try await supervisor.sendWrite(BoardWrite.Params(board: stub.board, fields: .move(move)))
        }

        // CC-5 has no spec: the gate refuses to start it, every failure in its words, joined.
        let start = try await send(.start(task: "CC-5", branch: nil, checkout: nil))
        #expect(start.status == .refused)
        #expect(start.http == 422)
        #expect(
            start.message
                == "Say what this should do. One sentence is enough. "
                + "Say what this must NOT do. This is the field that prevents most accidents — name the tempting adjacent change that is out of scope. "
                + "Say how anyone would know this worked. It becomes the checklist at review.")

        // CC-2 is In Progress with a grant, on a board with one member: renewed, then paused.
        let renewed = try await send(.renew(task: "CC-2"))
        #expect(renewed.status == .done && renewed.task == "CC-2" && renewed.expires != nil)
        let paused = try await send(.pause(task: "CC-2", reason: "Waiting on the review of the core."))
        #expect(paused.status == .done && paused.task == "CC-2")

        // Paused once: the gate says where it can go from Todo, and it is not Todo.
        let again = try await send(.pause(task: "CC-2", reason: "Waiting on the review of the core."))
        #expect(again.status == .refused)
        #expect(again.message == #"A task in "Todo" can only move to In Progress or Canceled — not Todo."#)

        // A reviewer's check: nothing sent, without a person signed in on this Mac.
        let check = try await send(.check(task: "CC-4", criterion: 1, checked: true))
        #expect(check.status == .failed && check.sent == false)
        #expect(check.message?.hasPrefix("This Mac is not signed in at ") == true)
        #expect(check.message?.hasSuffix(", so nothing was sent.") == true)

        let writes = try JSONDecoder().decode(WriteThroughTheRealCoreTests.Writes.self, from: try await stub.send(#"{"writes":true}"#)).writes
        #expect(
            writes.map { "\($0.method) \($0.path)" } == [
                "POST /v1/pow/cc-app/tasks/CC-5/transition", "POST /v1/pow/cc-app/tasks/CC-2/grant/renew",
                "POST /v1/pow/cc-app/tasks/CC-2/transition", "POST /v1/pow/cc-app/tasks/CC-2/transition",
            ])
        #expect(writes[2].body == #"{"to":"Todo","reason":"Waiting on the review of the core."}"#)
        _ = supervisor.stopAndWait(timeout: .seconds(1))
    }

    /// A reviewer's two as the person signed in (CC-37): the core signs in at the stub board,
    /// keeps nothing, and is handed the session back as the app hands it from the Keychain;
    /// then a check goes as that person, and the closing gate refuses a close while CC-4's pull
    /// request is open, in its words, field by field.
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aReviewersMovesGoAsThePersonSignedInAndTheClosingGateRefusesInItsWords() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        func send(_ move: BoardWrite.Move) async throws -> BoardWrite.Answer {
            try await supervisor.sendWrite(BoardWrite.Params(board: stub.board, fields: .move(move)))
        }

        // Signed in: the code the stub mailed, traded for a session the core hands over and keeps not.
        let base = stub.hello.base
        _ = try await supervisor.authCode(base: base, email: "owner@example.com")
        struct Mail: Decodable { let code: String? }
        let code = try #require(try JSONDecoder().decode(Mail.self, from: try await stub.send(#"{"code":{"email":"owner@example.com"}}"#)).code)
        let verified = try await supervisor.authVerify(base: base, email: "owner@example.com", code: code)
        let token = try #require(verified.token)
        _ = try await supervisor.sessionSet([SessionCredential(base: base, token: token)])

        let check = try await send(.check(task: "CC-4", criterion: 2, checked: true))
        #expect(check.status == .done && check.task == "CC-4")
        let close = try await send(.close(task: "CC-4", evidence: ["https://github.com/pow/cc-app/pull/4"], override: nil))
        #expect(close.status == .refused && close.http == 422)
        #expect(close.message == "#4 is still open. Merge before closing.")
        #expect(close.failures == [BoardWrite.Failure(field: "prs", message: "#4 is still open. Merge before closing.")])

        let writes = try JSONDecoder().decode(WriteThroughTheRealCoreTests.Writes.self, from: try await stub.send(#"{"writes":true}"#)).writes
            .filter { !$0.path.hasPrefix("/v1/auth/") }
        #expect(
            writes.map { "\($0.method) \($0.path)" } == [
                "PUT /v1/pow/cc-app/tasks/CC-4/criteria/2", "POST /v1/pow/cc-app/tasks/CC-4/close",
            ])
        #expect(writes[0].body == #"{"checked":true}"#)
        #expect(writes.allSatisfy { !($0.body ?? "").contains(token) })
    }
}
