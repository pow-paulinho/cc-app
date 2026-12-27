import CCSessions
import Foundation
import Testing

/// checkout.check's answers as the core writes them (CC-57), the one at the top of the fixtures
/// and those in its folder: each decodes to the same JSON, and the app knows every reason the
/// core gives.
@Suite struct CheckoutCheckTests {
    /// An answer as the core writes it: the id, and the result.
    struct Answer: Codable, Equatable {
        var id: Int
        var result: CheckoutCheck.Result
    }

    static func resultFixtures() throws -> [String] {
        let folder = try FileManager.default.contentsOfDirectory(atPath: CoreFiles.fixtures.appendingPathComponent("checkout.check").path)
            .filter { $0.hasSuffix(".result.json") }
            .map { "checkout.check/\($0)" }
        return (["checkout.check.result.json"] + folder).sorted()
    }

    @Test(arguments: try resultFixtures())
    func eachAnswerDecodesAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let fixture = try CoreFiles.fixture(name)
        let answer = try JSONDecoder().decode(Answer.self, from: fixture)
        #expect(try CoreFiles.canonical(try JSONEncoder().encode(answer)) == CoreFiles.canonical(fixture))
        // What each status carries, and nothing else.
        let result = answer.result
        switch result.status {
        case .ok: #expect(result.checkout != nil && result.reason == nil && result.message == nil, "\(name)")
        case .refused: #expect(result.reason != nil && result.checkout == nil && result.message == nil, "\(name)")
        case .failed: #expect(result.message != nil && result.checkout == nil && result.reason == nil, "\(name)")
        }
        #expect((result.top != nil) == (result.reason == .notTopLevel), "\(name)")
        #expect((result.names != nil) == (result.reason == .otherBoard), "\(name)")
    }

    @Test func theFixturesHoldEveryReasonTheCoreGives() throws {
        let reasons = try Self.resultFixtures().compactMap { name in
            try JSONDecoder().decode(Answer.self, from: CoreFiles.fixture(name)).result.reason
        }
        #expect(Set(reasons) == Set(CheckoutCheck.Refusal.allCases))
        #expect(CheckoutCheck.Refusal.allCases.map(\.rawValue) == (try CoreFiles.coreList("CHECKOUT_REFUSALS")))
    }

    @Test func aReasonThisAppDoesNotKnowFailsTheAnswer() throws {
        let line = #"{"id":1,"result":{"board":"pow/cc-app","path":"/x","status":"refused","reason":"too_far"}}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Answer.self, from: Data(line.utf8)) }
    }
}
