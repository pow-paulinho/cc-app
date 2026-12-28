import Foundation
import Testing

@testable import CCCoreLink

/// A task's writes as the person (CC-74): their fixtures, under core/protocol/fixtures/ask/,
/// read as board.write's types; and `task.spec`, a task's spec whole, which the scope form and
/// the amendment read before they show a field.
@Suite struct AskWriteTests {
    static let ask = ProtocolFiles.fixtures.appendingPathComponent("ask", isDirectory: true)

    static func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: ask.path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(".json".count)) }
            .sorted()
    }

    @Test func everyWriteOfTheTableHasItsFixtures() throws {
        // The person's two come after the plans' person steps, and before CC-41's administration.
        let all = BoardWrite.Action.allCases
        let after = try #require(all.firstIndex(of: .planUnlinkPerson)) + 1
        #expect(all[after..<after + 2].map(\.rawValue) == ["task.amend", "task.cancel.person"])
        #expect(all[after + 2] == .settingsMode)
        #expect([BoardWrite.Action.taskAmend, .taskCancelPerson].allSatisfy { $0.credential == .person && !$0.isAdmin })
        let examples = ["task.scope", "task.scope.after-gate", "task.amend", "task.cancel", "task.cancel.person"]
        #expect(try Self.names() == examples.flatMap { ["\($0).request", "\($0).result"] }.sorted())
    }

    @Test(arguments: try names())
    func eachFixtureDecodesAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let fixture = try Data(contentsOf: Self.ask.appendingPathComponent("\(name).json"))
        let decode = try #require(CoreMessages.types[name.hasSuffix(".request") ? "board.write.request" : "board.write.result"])
        let again = try decode(fixture)
        #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(fixture))
    }

    @Test func theFixturesReadAsTheirWrites() throws {
        func params(_ name: String) throws -> BoardWrite.Params? {
            let line = try Data(contentsOf: Self.ask.appendingPathComponent("\(name).request.json"))
            return try CoreMessages.decode(CoreRequest<BoardWrite>.self, from: line).params
        }
        func answer(_ name: String) throws -> BoardWrite.Answer {
            try CoreMessages.result(of: BoardWrite.self, from: Data(contentsOf: Self.ask.appendingPathComponent("\(name).result.json")))
        }
        #expect(
            try params("task.scope")
                == BoardWrite.Params(
                    board: "pow/cc-app",
                    fields: .taskScope(
                        BoardWrite.TaskScope(
                            task: "CC-7", title: "The menu's spec",
                            expectedFiles: ["app/Sources/CCStudioModel/Tasks/", "core/src/board/ask-writes.ts"]))))
        let amend = try #require(try params("task.amend"))
        guard case .taskAmend(let fields) = amend.fields else { throw CancellationError() }
        #expect(fields.task == "CC-2" && fields.goal != nil && fields.nonGoals == nil && fields.acceptanceCriteria?.count == 2)
        #expect(amend.action == .taskAmend)
        #expect(try answer("task.amend") == BoardWrite.Answer(board: "pow/cc-app", action: .taskAmend, status: .done, task: "CC-2"))
        #expect(
            try params("task.cancel.person")
                == BoardWrite.Params(board: "pow/cc-app", fields: .move(.cancelAsPerson(task: "CC-5", reason: "CC-8 covers the item."))))
        #expect(try params("task.cancel.person")?.action == .taskCancelPerson)
        #expect(try answer("task.cancel.person").status == .done)
        // The board's refusals, field by field: the ask bound once started, and a cancel a person decides.
        let bound = try answer("task.scope.after-gate")
        #expect(bound.status == .refused && bound.http == 422 && bound.failures?.map(\.field) == ["goal"])
        let cancel = try answer("task.cancel")
        #expect(cancel.status == .refused && cancel.http == 403 && cancel.failures?.map(\.field) == ["plan"])
        #expect(cancel.message?.hasSuffix("a person decides that, not an agent.") == true)
    }

    /// Each write's request is the board, the action and its fields, never a method, a path or a credential.
    @Test func eachWriteIsTheBoardTheActionAndItsFieldsAndNothingElse() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func json(_ fields: BoardWrite.Fields) throws -> String {
            String(decoding: try encoder.encode(BoardWrite.Params(board: "pow/cc-app", fields: fields)), as: UTF8.self)
        }
        #expect(
            try json(.taskAmend(BoardWrite.TaskAmend(task: "CC-2", nonGoals: "")))
                == #"{"action":"task.amend","board":"pow/cc-app","fields":{"non_goals":"","task":"CC-2"}}"#)
        #expect(
            try json(.move(.cancelAsPerson(task: "CC-5", reason: "Covered.")))
                == #"{"action":"task.cancel.person","board":"pow/cc-app","fields":{"reason":"Covered.","task":"CC-5"}}"#)
        #expect(
            try json(.taskScope(BoardWrite.TaskScope(task: "CC-5", title: "The menu bar", expectedFiles: [])))
                == #"{"action":"task.scope","board":"pow/cc-app","fields":{"expected_files":[],"task":"CC-5","title":"The menu bar"}}"#)
        #expect(BoardWrite.Move.cancelAsPerson(task: "CC-5", reason: "Covered.").isPersons)
        #expect(!BoardWrite.Move.cancel(task: "CC-5", reason: "Covered.").isPersons)
        // An amendment without its task fails the message.
        let line = Data(#"{"id":1,"method":"board.write","params":{"board":"pow/cc-app","action":"task.amend","fields":{"goal":"A"}},"timeout_ms":20000}"#.utf8)
        #expect(throws: (any Error).self) { try CoreMessages.decode(CoreRequest<BoardWrite>.self, from: line) }
    }

    @Test func theSpecWholeReadsAsItsFields() throws {
        let request = try CoreMessages.decode(CoreRequest<TaskSpecRead>.self, from: ProtocolFiles.fixture("task.spec.request"))
        #expect(request.params == TaskSpecRead.Params(board: "pow/cc-app", task: "CC-2"))
        let spec = try CoreMessages.result(of: TaskSpecRead.self, from: ProtocolFiles.fixture("task.spec.result"))
        #expect(spec.status == .content && spec.state == "In Progress" && spec.title == "The core")
        #expect(spec.acceptanceCriteria == ["It reads the board.", "It answers every request it reads."])
        #expect(spec.affectedZones == [BoardWrite.Zone(id: "core", mode: .write)])
        #expect(spec.mode == .standard && spec.priority == .high && spec.qualityGate == "none")
        #expect(spec.expectedFiles == ["core/src/", "core/PROTOCOL.md"])
        // CC-87: CC-2 holds a list of zones.
        #expect(spec.zonesDeclared == true)
        #expect(spec.cut == [])
        // A field left out is named, and its value is not there.
        let cut = Data(#"{"id":96,"result":{"board":"pow/cc-app","task":"CC-2","status":"content","state":"Todo","mode":"standard","priority":"none","cut":["goal","expected_files"]}}"#.utf8)
        let held = try CoreMessages.result(of: TaskSpecRead.self, from: cut)
        #expect(held.cut == [.goal, .expectedFiles] && held.goal == nil)
        // An answer that does not say whether the task declares its zones leaves it unsaid.
        #expect(held.zonesDeclared == nil)
        let none = Data(#"{"id":96,"result":{"board":"pow/cc-app","task":"CC-5","status":"content","state":"Todo","affected_zones":[],"mode":"standard","priority":"none","zones_declared":false,"cut":[]}}"#.utf8)
        let undeclared = try CoreMessages.result(of: TaskSpecRead.self, from: none)
        #expect(undeclared.zonesDeclared == false && undeclared.affectedZones == [])
        let missing = Data(#"{"id":96,"result":{"board":"pow/cc-app","task":"CC-9","status":"not_found","message":"pow/cc-app has no task CC-9."}}"#.utf8)
        #expect(try CoreMessages.result(of: TaskSpecRead.self, from: missing).status == .notFound)
    }
}
