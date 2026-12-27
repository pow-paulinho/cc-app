import CCSessions
import Foundation
import Testing

/// core/protocol/fixtures/ and core/src/protocol/messages.ts, which the core's own tests read too.
enum CoreFiles {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CCSessionsTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // app
        .deletingLastPathComponent()

    static let fixtures = repository.appendingPathComponent("core/protocol/fixtures", isDirectory: true)

    /// sessions.view's answers: the one at the top of the fixtures, and those in its folder.
    static func resultFixtures() throws -> [String] {
        let folder = try FileManager.default.contentsOfDirectory(atPath: fixtures.appendingPathComponent("sessions.view").path)
            .filter { $0.hasSuffix(".result.json") }
            .map { "sessions.view/\($0)" }
        return (["sessions.view.result.json"] + folder).sorted()
    }

    static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: fixtures.appendingPathComponent(name))
    }

    /// The JSON, parsed and written again with its keys sorted: two texts of the same JSON compare equal.
    static func canonical(_ data: Data) throws -> String {
        let object = try JSONSerialization.jsonObject(with: data)
        return String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    /// The values of one of the core's lists, `export const NAME = ["a", "b"] as const;`.
    static func coreList(_ name: String) throws -> [String] {
        let text = try String(contentsOf: repository.appendingPathComponent("core/src/protocol/messages.ts"), encoding: .utf8)
        let pattern = try NSRegularExpression(pattern: "export const \(name) = \\[([^\\]]*)\\] as const;")
        let range = NSRange(text.startIndex..., in: text)
        guard let match = pattern.firstMatch(in: text, range: range), let list = Range(match.range(at: 1), in: text) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return text[list].split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"\n")) }
            .filter { !$0.isEmpty }
    }
}

/// A sessions.view answer as the core writes it: the id, and the result.
struct Answer: Codable, Equatable {
    struct Result: Codable, Equatable {
        var revision: String
        var view: SessionsView.Snapshot?
        var unchanged: Bool?
    }

    var id: Int
    var result: Result
}

@Suite struct SessionsViewTests {
    @Test(arguments: try CoreFiles.resultFixtures())
    func eachAnswerDecodesAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let fixture = try CoreFiles.fixture(name)
        let answer = try JSONDecoder().decode(Answer.self, from: fixture)
        let again = try JSONEncoder().encode(answer)
        // The same JSON, so no field went unread: one this app does not know would be lost here.
        #expect(try CoreFiles.canonical(again) == CoreFiles.canonical(fixture))
        #expect((answer.result.view == nil) == (answer.result.unchanged == true))
    }

    @Test func theFirstFixtureSaysWhoStartedEachSessionAndWhatItWaitsFor() throws {
        let answer = try JSONDecoder().decode(Answer.self, from: try CoreFiles.fixture("sessions.view.result.json"))
        let view = try #require(answer.result.view)
        #expect(view.sessions.rows.count == 4)
        #expect(view.sessions.leftOut == 0)
        let worker = view.sessions.rows[0]
        #expect(worker.startedBy == .lead)
        #expect(worker.lead == view.sessions.rows[1].id)
        #expect(worker.task == "CC-52" && worker.board == "pow/cc-app")
        #expect(worker.state == .waiting && worker.waitingFor == .permission)
        #expect(worker.terminal == "t4" && worker.heardFrom == .hooks)
        let lead = view.sessions.rows[1]
        #expect(lead.branch == "main" && lead.task == nil && lead.startedBy == .you)
        #expect(view.sessions.rows[2].heardFrom == .agents && view.sessions.rows[2].state == .turnEnded)
        #expect(view.sessions.rows[3].state == .ended && view.sessions.rows[3].pid == nil)
        // CC-57: herdr-core's live terminals, which run on when the window closes.
        #expect(view.herdr == SessionsView.Herdr(status: .running, terminals: 3))
        #expect(view.hooks.status == .listening && view.hooks.socket?.hasSuffix("/cc-for-mac/hook.sock") == true)
        #expect(view.agents == SessionsView.Agents(status: .polling))
    }

    @Test func everySourceThatFailedSaysWhy() throws {
        let answer = try JSONDecoder().decode(Answer.self, from: try CoreFiles.fixture("sessions.view/failed.result.json"))
        let view = try #require(answer.result.view)
        #expect(view.herdr.status == .missing && view.herdr.message != nil)
        #expect(view.hooks.status == .failed && view.hooks.socket == nil && view.hooks.message != nil)
        #expect(view.agents.status == .failed && view.agents.message != nil)
        #expect(view.sessions.leftOut == 3)
    }

    @Test func theAppKnowsEveryValueTheCoreSendsAndNoOther() throws {
        let states = try CoreFiles.coreList("SESSION_STATES")
        let waits = try CoreFiles.coreList("SESSION_WAITS")
        let starters = try CoreFiles.coreList("SESSION_STARTERS")
        let sources = try CoreFiles.coreList("SESSION_SOURCES")
        let herdr = try CoreFiles.coreList("HERDR_STATUSES")
        let hooks = try CoreFiles.coreList("HOOKS_STATUSES")
        let agents = try CoreFiles.coreList("AGENTS_STATUSES")
        // CC-65: Codex beside Claude Code, the same engines a host's sessions name (CC-64).
        let engines = try CoreFiles.coreList("SESSION_ENGINES")
        #expect(SessionsView.Engine.allCases.map(\.rawValue) == engines)
        #expect(try CoreFiles.coreList("HOST_ENGINES") == engines)
        #expect(SessionsView.State.allCases.map(\.rawValue) == states)
        #expect(SessionsView.Wait.allCases.map(\.rawValue) == waits)
        #expect(SessionsView.Starter.allCases.map(\.rawValue) == starters)
        #expect(SessionsView.Source.allCases.map(\.rawValue) == sources)
        #expect(SessionsView.Herdr.Status.allCases.map(\.rawValue) == herdr)
        #expect(SessionsView.Hooks.Status.allCases.map(\.rawValue) == hooks)
        #expect(SessionsView.Agents.Status.allCases.map(\.rawValue) == agents)
        #expect(states.count == 6 && herdr.count == 4 && engines == ["claude", "codex"])
    }

    @Test(arguments: [
        ("state", "paused"), ("started_by", "someone"), ("waiting_for", "coffee"), ("heard_from", "rumour"), ("engine", "typewriter"),
    ])
    func aValueThisAppDoesNotKnowFailsTheView(_ field: String, _ value: String) throws {
        var answer = try #require(try JSONSerialization.jsonObject(with: try CoreFiles.fixture("sessions.view.result.json")) as? [String: Any])
        var result = try #require(answer["result"] as? [String: Any])
        var view = try #require(result["view"] as? [String: Any])
        var sessions = try #require(view["sessions"] as? [String: Any])
        var rows = try #require(sessions["rows"] as? [[String: Any]])
        rows[0][field] = value
        sessions["rows"] = rows
        view["sessions"] = sessions
        result["view"] = view
        answer["result"] = result
        let data = try JSONSerialization.data(withJSONObject: answer)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Answer.self, from: data) }
    }

    /// CC-65: Codex's sessions beside Claude Code's: one CC started, waiting for a sign-in as
    /// herdr-core's terminal reports it; one whose turn ended, as notify told; and one the app did
    /// not start, which nothing reports.
    @Test func theCodexFixtureNamesEachCodexSessionsEngineStateAndSource() throws {
        let answer = try JSONDecoder().decode(Answer.self, from: try CoreFiles.fixture("sessions.view/codex.result.json"))
        let rows = try #require(answer.result.view?.sessions.rows)
        #expect(rows.map(\.engine) == [.codex, .codex, .claude, .codex])
        #expect(rows.map(\.id) == ["codex:52390", "codex:52114", "0f6c7a52-2b2b-4c52-9a52-6d1e8b3f0c52", "codex:50877"])
        #expect(rows[0].state == .waiting && rows[0].waitingFor == .auth && rows[0].heardFrom == .herdr && rows[0].startedBy == .cc)
        #expect(rows[0].terminal == "t6" && rows[0].task == "CC-66" && rows[0].board == "pow/cc-app")
        #expect(rows[1].state == .turnEnded && rows[1].heardFrom == .hooks && rows[1].startedBy == .cc && rows[1].task == "CC-65")
        #expect(rows[3].state == .notReported && rows[3].heardFrom == .processes && rows[3].startedBy == .you)
        #expect(rows[3].task == nil && rows[3].branch == "main" && rows[3].terminal == nil && rows[3].pid == 50877)
    }

    @Test func aSessionWithoutItsStateFailsTheView() throws {
        let row = #"{"id":"s","engine":"claude","cwd":"/","started_by":"you","since":"2026-12-27T10:00:00.000Z","heard_from":"hooks"}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SessionsView.Session.self, from: Data(row.utf8)) }
    }
}
