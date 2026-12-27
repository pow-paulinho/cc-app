import CCSessions
import Foundation
import Testing

/// The core's answers for a session's terminal as it writes them (CC-61), the one at the top of
/// the fixtures and those in its folder: each decodes to the same JSON, carries what its status
/// says and nothing else, and the app knows every reason the core gives.
@Suite struct TerminalAttachTests {
    /// An answer as the core writes it: the id, and the result.
    struct Answer: Codable, Equatable {
        var id: Int
        var result: TerminalAttach.Result
    }

    /// The method's name, as its fixtures are named.
    static let method = "terminal.attach"

    static func resultFixtures() throws -> [String] {
        let folder = try FileManager.default.contentsOfDirectory(atPath: CoreFiles.fixtures.appendingPathComponent(method).path)
            .filter { $0.hasSuffix(".result.json") }
            .map { "\(method)/\($0)" }
        return (["\(method).result.json"] + folder).sorted()
    }

    @Test(arguments: try resultFixtures())
    func eachAnswerDecodesAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let fixture = try CoreFiles.fixture(name)
        let answer = try JSONDecoder().decode(Answer.self, from: fixture)
        #expect(try CoreFiles.canonical(try JSONEncoder().encode(answer)) == CoreFiles.canonical(fixture))
        let result = answer.result
        switch result.status {
        case .ok:
            #expect(result.reason == nil, "\(name)")
            let program = try #require(result.program)
            #expect(program.hasPrefix("/"), "\(name)")
            // The program first and the terminal last: the core's own tests check every word.
            #expect(result.argv?.first == program && result.argv?.last == result.terminal, "\(name)")
            #expect(result.cwd == "/", "\(name)")
            let env = try #require(result.env)
            #expect(env == env.sorted(), "\(name)")
            #expect(env.contains("TERM=xterm-256color"), "\(name)")
        case .refused:
            #expect(result.reason != nil, "\(name)")
            #expect(result.program == nil && result.argv == nil && result.cwd == nil && result.env == nil, "\(name)")
            #expect(result.cols == nil && result.rows == nil, "\(name)")
        }
    }

    @Test func theFixturesHoldEveryReasonTheCoreGives() throws {
        let reasons = try Self.resultFixtures().compactMap { name in
            try JSONDecoder().decode(Answer.self, from: CoreFiles.fixture(name)).result.reason
        }
        #expect(Set(reasons) == Set(TerminalAttach.Refusal.allCases))
        #expect(TerminalAttach.Refusal.allCases.map(\.rawValue) == (try CoreFiles.coreList("TERMINAL_REFUSALS")))
    }

    @Test func aReasonThisAppDoesNotKnowFailsTheAnswer() throws {
        let line = #"{"id":1,"result":{"terminal":"t1","status":"refused","reason":"too_far"}}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Answer.self, from: Data(line.utf8)) }
    }
}
