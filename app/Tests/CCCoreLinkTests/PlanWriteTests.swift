import CCBoardView
import Foundation
import Testing
@testable import CCCoreLink

/// A plan's writes (CC-39): every request and answer of core/protocol/fixtures/board.write
/// reads as the app's types and encodes again to the same JSON, as do a change's preview and a
/// plan's body; and the params name an action and its fields, never a method or a path.
@Suite struct PlanWriteTests {
    /// The fixture's list of messages, each as its own JSON.
    static func messages(_ name: String) throws -> [Data] {
        let list = try #require(try JSONSerialization.jsonObject(with: ProtocolFiles.fixture(name)) as? [Any])
        return try list.map { try JSONSerialization.data(withJSONObject: $0) }
    }

    @Test func everyPlanWriteOfTheFixturesDecodesAndEncodesAgainToTheSameJSON() throws {
        let requests = try Self.messages("board.write/plan.requests")
        var actions: [BoardWrite.Action] = []
        for line in requests {
            let request = try CoreMessages.decode(CoreRequest<BoardWrite>.self, from: line)
            actions.append(try #require(request.params).action)
            #expect(try ProtocolFiles.canonical(CoreMessages.encode(request)) == ProtocolFiles.canonical(line))
        }
        // Every plan action, in the order of the core's list, each at least once.
        let plans = BoardWrite.Action.allCases.filter { $0.rawValue.hasPrefix("plan.") }
        #expect(Set(actions) == Set(plans))
        let results = try Self.messages("board.write/plan.results")
        for line in results {
            let decode = try #require(CoreMessages.types["board.write.result"])
            #expect(try ProtocolFiles.canonical(decode(line)) == ProtocolFiles.canonical(line))
        }
        let refused = try CoreMessages.result(of: BoardWrite.self, from: results[6])
        #expect(refused.status == .refused && refused.action == .planChange)
        let created = try CoreMessages.result(of: BoardWrite.self, from: results[0])
        #expect(created.plan == "P-2" && created.rev == 1)
    }

    @Test func theActionsAreTheCoresListInItsOrder() {
        #expect(BoardWrite.Action.allCases.map(\.rawValue) == [
            "access.decide", "task.create", "task.file", "task.scope", "task.todo", "task.interview", "access.request", "access.decide.person",
            "task.start", "task.pause", "task.cancel", "task.hand_in", "task.renew", "task.send_back", "task.check", "task.close",
            "plan.create", "plan.change", "plan.propose", "plan.link", "plan.unlink", "plan.change.person",
            "plan.activate", "plan.close", "plan.exit", "plan.decide", "plan.confirm", "plan.link.person", "plan.unlink.person",
            // CC-74's, a task's writes as the person.
            "task.amend", "task.cancel.person",
            // CC-41's after them.
            "settings.mode", "settings.failure_policy", "settings.pr_policy", "settings.proof", "zones.edit",
            "member.add", "member.role", "member.remove", "machine.revoke", "pair.approve", "pair.invite", "pair.connector",
        ])
        #expect(BoardPreview.Action.allCases.map(\.rawValue) == ["plan.change", "plan.change.person"])
        // Exactly the person's: the board refuses each from a machine key.
        let person = [PlanFields.activate(PlanActivate(plan: "P-1", baseRev: 1)), .close(PlanClose(plan: "P-1", outcome: .achieved)),
            .exit(PlanExit(plan: "P-1", phase: "f1", hash: String(repeating: "a", count: 32), checked: true)),
            .decide(PlanDecide(plan: "P-1", proposal: 1, decision: .accept)), .confirm(PlanTaskRef(task: "CC-1")),
            .linkPerson(PlanLink(task: "CC-1", plan: "P-1")), .unlinkPerson(PlanTaskRef(task: "CC-1")),
            .changePerson(PlanChange(plan: "P-1", baseRev: 1, title: "A", body: PlanBody(phases: [])))]
        #expect(person.filter(\.isPerson).count == person.count)
        let machine = [PlanFields.create(PlanCreate(markdown: "# A")), .propose(PlanPropose(plan: "P-1", text: "B")),
            .link(PlanLink(task: "CC-1", plan: "P-1", item: "2")), .unlink(PlanTaskRef(task: "CC-1")),
            .change(PlanChange(plan: "P-1", baseRev: 1, title: "A", body: PlanBody(phases: [])))]
        #expect(machine.filter(\.isPerson).isEmpty)
        // And the credential each action names in the core's table (CC-37) is the same split.
        for fields in person + machine {
            #expect(fields.action.credential == (fields.isPerson ? .person : .machine), "\(fields.action)")
        }
    }

    /// A new plan's Markdown goes as the person wrote it: spaces, blank lines and all.
    @Test func theParamsAreTheBoardTheActionAndItsFieldsWithTheTextAsWritten() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let params = BoardWrite.Params.plan(board: "pow/cc-app", .create(PlanCreate(markdown: "  # A plan  \n\n## One\n- An item \n")))
        #expect(
            String(decoding: try encoder.encode(params), as: UTF8.self)
                == #"{"action":"plan.create","board":"pow/cc-app","fields":{"markdown":"  # A plan  \n\n## One\n- An item \n"}}"#)
        let link = BoardWrite.Params.plan(board: "pow/cc-app", .linkPerson(PlanLink(task: "CC-7", plan: "P-1")))
        #expect(
            String(decoding: try encoder.encode(link), as: UTF8.self)
                == #"{"action":"plan.link.person","board":"pow/cc-app","fields":{"plan":"P-1","task":"CC-7"}}"#)
        let change = PlanChange(
            plan: "P-1", baseRev: 3, title: "T", body: PlanBody(phases: [PlanBody.Phase(title: "P", items: [PlanBody.Item(text: "I")])]),
            decisions: [PlanDecision(task: "CC-7", consequence: .move, to: "10"), PlanDecision(task: "CC-9", consequence: .deferred)])
        #expect(
            String(decoding: try encoder.encode(BoardWrite.Params.plan(board: "pow/cc-app", .changePerson(change))), as: UTF8.self)
                == #"{"action":"plan.change.person","board":"pow/cc-app","fields":{"base_rev":3,"body":{"not_yet":[],"phases":[{"exit":[],"items":[{"text":"I"}],"not_yet":[],"title":"P"}],"stage_gate":"advise"},"decisions":[{"do":"move","task":"CC-7","to":"10"},{"do":"defer","task":"CC-9"}],"plan":"P-1","title":"T"}}"#)
    }

    @Test func aPreviewAndAPlansBodyReadAsTheirTypes() throws {
        let preview = try CoreMessages.result(of: BoardPreview.self, from: ProtocolFiles.fixture("board.preview/impact.result"))
        #expect(preview.status == .preview && preview.rev == 3)
        #expect(preview.impact?.rows.map(\.taskId) == ["CC-30", "CC-7"])
        #expect(preview.impact?.rows.last?.default == .deferred)
        #expect(preview.changes?.rows.first?.what == .title)
        let decode = try #require(CoreMessages.types["board.preview.result"])
        let impact = try ProtocolFiles.fixture("board.preview/impact.result")
        #expect(try ProtocolFiles.canonical(decode(impact)) == ProtocolFiles.canonical(impact))
        let body = try CoreMessages.result(of: PlanBodyRead.self, from: ProtocolFiles.fixture("plan.body.result"))
        #expect(body.status == .content && body.state == .draft && body.rev == 1)
        #expect(body.body?.phases.map(\.key) == ["f1", "f2"])
        let request = try CoreMessages.decode(CoreRequest<BoardPreview>.self, from: ProtocolFiles.fixture("board.preview.request"))
        // A new item has no key: the board gives it one.
        #expect(try #require(request.params).fields.body.phases[0].items.map(\.key) == ["1", "2", nil])
    }

    @Test func aPlanFieldThatIsNotTheActionsFailsTheMessage() {
        let line = Data(#"{"id":1,"method":"board.write","params":{"board":"pow/cc-app","action":"plan.activate","fields":{"plan":"P-1","base_rev":1,"note":"x"}},"timeout_ms":20000}"#.utf8)
        #expect(throws: (any Error).self) { try CoreMessages.decode(CoreRequest<BoardWrite>.self, from: line) }
    }
}
