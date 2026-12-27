import CCSessions
import Foundation
import Testing

/// session.start as the core writes it (CC-60): the requests the confirmation sheet sends, and
/// every answer, at the top of the fixtures and in their folder. Each decodes to the same JSON,
/// the app knows every step and reason the core gives, and it names the worktree as the core cuts it.
@Suite struct SessionStartTests {
    struct Request: Codable, Equatable {
        var id: Int
        var method: String
        var params: SessionStart.Params
        var timeoutMs: Int

        enum CodingKeys: String, CodingKey {
            case id, method, params
            case timeoutMs = "timeout_ms"
        }
    }

    struct Answer: Codable, Equatable {
        var id: Int
        var result: SessionStart.Result
    }

    static func fixtures(_ suffix: String) throws -> [String] {
        let folder = try FileManager.default.contentsOfDirectory(atPath: CoreFiles.fixtures.appendingPathComponent("session.start").path)
            .filter { $0.hasSuffix(suffix) }
            .map { "session.start/\($0)" }
        return (["session.start\(suffix)"] + folder).sorted()
    }

    @Test(arguments: try fixtures(".request.json"))
    func eachRequestDecodesAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let fixture = try CoreFiles.fixture(name)
        let request = try JSONDecoder().decode(Request.self, from: fixture)
        #expect(try CoreFiles.canonical(try JSONEncoder().encode(request)) == CoreFiles.canonical(fixture))
        #expect(request.method == "session.start")
        // The whole start answers within the minute a request may state.
        #expect(request.timeoutMs == 60_000)
    }

    @Test func theRequestsAreAStartFromOriginsMainFetchedOneFromTheMainHeldAndAStartAgain() throws {
        let kinds = try Self.fixtures(".request.json").map { try JSONDecoder().decode(Request.self, from: CoreFiles.fixture($0)).params.kind }
        #expect(Set(kinds) == Set(SessionStart.Params.Kind.allCases))
        let params = SessionStart.Params(
            board: "pow/cc-app", task: "CC-60", checkout: "/c", claude: "/b/claude", cycle: "/b/cycle", kind: .fromHeldMain)
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(params)) as? [String: Any]
        #expect(object?["skip_fetch"] as? Bool == true && object?["again"] == nil)
    }

    @Test(arguments: [
        #""again":false"#, #""skip_fetch":false"#, #""again":true,"skip_fetch":true"#,
    ])
    func aFlagIsTrueAloneOrAbsent(_ flags: String) {
        let line = #"{"board":"pow/cc-app","task":"CC-60","checkout":"/c","claude":"/b/claude","cycle":"/b/cycle",\#(flags)}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SessionStart.Params.self, from: Data(line.utf8)) }
    }

    /// CC-65: a Codex session's start names the codex the app names in claude's place, the one or
    /// the other, and says nothing of claude.
    @Test func aCodexStartNamesCodexInClaudesPlace() throws {
        let start = try JSONDecoder().decode(Request.self, from: CoreFiles.fixture("session.start/codex.request.json")).params
        #expect(start.engine == .codex && start.program == "/opt/homebrew/bin/codex" && start.kind == .start)
        #expect(start.codex == "/opt/homebrew/bin/codex" && start.claude == nil)
        let again = try JSONDecoder().decode(Request.self, from: CoreFiles.fixture("session.start/codex-again.request.json")).params
        #expect(again.engine == .codex && again.kind == .again)
        let claude = try JSONDecoder().decode(Request.self, from: CoreFiles.fixture("session.start.request.json")).params
        #expect(claude.engine == .claude && claude.claude == claude.program && claude.codex == nil)

        let params = SessionStart.Params(
            board: "pow/cc-app", task: "CC-65", checkout: "/c", engine: .codex, program: "/b/codex", cycle: "/b/cycle", kind: .fromHeldMain)
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(params)) as? [String: Any])
        #expect(object["codex"] as? String == "/b/codex" && object["claude"] == nil && object["skip_fetch"] as? Bool == true)
        #expect(Set(object.keys) == ["board", "task", "checkout", "codex", "cycle", "skip_fetch"])
    }

    @Test(arguments: [
        #""claude":"/b/claude","codex":"/b/codex""#, #""cycle2":"/b/cycle""#,
    ])
    func aStartNamesClaudeOrCodexTheOneOrTheOther(_ programs: String) {
        let line = #"{"board":"pow/cc-app","task":"CC-60","checkout":"/c",\#(programs),"cycle":"/b/cycle"}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SessionStart.Params.self, from: Data(line.utf8)) }
    }

    @Test func aCodexStartThatStartedSaysSoAndClaudeCodesSaysNothingOfItsEngine() throws {
        let codex = try JSONDecoder().decode(Answer.self, from: CoreFiles.fixture("session.start/started-codex.result.json")).result
        #expect(codex.status == .started && codex.engine == .codex && codex.terminal == "t5")
        let claude = try JSONDecoder().decode(Answer.self, from: CoreFiles.fixture("session.start.result.json")).result
        #expect(claude.status == .started && claude.engine == nil)
        let failed = try JSONDecoder().decode(Answer.self, from: CoreFiles.fixture("session.start/failed-codex.result.json")).result
        #expect(failed.step == .codex && failed.engine == nil)
        let refused = try JSONDecoder().decode(Answer.self, from: CoreFiles.fixture("session.start/refused-codex-path.result.json")).result
        #expect(refused.step == .check && refused.reason == .codexPath)
    }

    @Test(arguments: try fixtures(".result.json"))
    func eachAnswerDecodesAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let fixture = try CoreFiles.fixture(name)
        let answer = try JSONDecoder().decode(Answer.self, from: fixture)
        #expect(try CoreFiles.canonical(try JSONEncoder().encode(answer)) == CoreFiles.canonical(fixture))
        // What each status carries.
        let result = answer.result
        switch result.status {
        case .started:
            #expect(result.terminal != nil && result.worktree != nil && result.step == nil && result.message == nil, "\(name)")
        case .refused:
            #expect(result.step != nil && result.message != nil && result.terminal == nil, "\(name)")
            #expect((result.reason != nil) == (result.step == .check), "\(name)")
        case .failed:
            #expect(result.step != nil && result.message != nil && result.reason == nil && result.terminal == nil, "\(name)")
        }
        #expect(result.originMain == nil || result.step == .fetch, "\(name)")
    }

    @Test func theAppKnowsEveryStepAndReasonTheCoreGives() throws {
        #expect(SessionStart.Step.allCases.map(\.rawValue) == (try CoreFiles.coreList("START_STEPS")))
        #expect(SessionStart.Refusal.allCases.map(\.rawValue) == (try CoreFiles.coreList("START_REFUSALS")))
        #expect(SessionStart.Status.allCases.map(\.rawValue) == (try CoreFiles.coreList("START_STATUSES")))
    }

    @Test func aReasonThisAppDoesNotKnowFailsTheAnswer() throws {
        let line = #"{"id":1,"result":{"board":"pow/cc-app","task":"CC-60","status":"refused","step":"check","reason":"too_far","message":"x"}}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Answer.self, from: Data(line.utf8)) }
    }

    @Test func theWorktreeIsBesideTheCheckoutNamedAfterItAndTheTaskAsTheCoreCutsIt() throws {
        let request = try JSONDecoder().decode(Request.self, from: CoreFiles.fixture("session.start.request.json"))
        let answer = try JSONDecoder().decode(Answer.self, from: CoreFiles.fixture("session.start.result.json"))
        #expect(request.params.worktree == answer.result.worktree)
        #expect(SessionStart.worktree(checkout: "/Users/someone/code/cc-app/", task: "CC-60") == "/Users/someone/code/cc-app-CC-60")
    }
}
