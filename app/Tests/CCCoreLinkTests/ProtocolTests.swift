import Foundation
import Testing
@testable import CCCoreLink

/// core/protocol/fixtures/, which the core's own tests read too, and the protocol's description.
enum ProtocolFiles {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CCCoreLinkTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // app
        .deletingLastPathComponent()

    static let fixtures = repository.appendingPathComponent("core/protocol/fixtures", isDirectory: true)

    static func fixtureNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: fixtures.path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(".json".count)) }
            .sorted()
    }

    static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: fixtures.appendingPathComponent("\(name).json"))
    }

    /// The JSON, parsed and written again with its keys sorted: two texts of the same JSON compare equal.
    static func canonical(_ data: Data) throws -> String {
        let object = try JSONSerialization.jsonObject(with: data)
        return String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }
}

@Suite struct ProtocolTests {
    @Test func everyMessageTypeHasOneFixtureAndEveryFixtureIsAMessageType() throws {
        let names = try ProtocolFiles.fixtureNames()
        #expect(!names.isEmpty)
        #expect(names == CoreMessages.types.keys.sorted())
    }

    @Test(arguments: CoreMessages.types.keys.sorted())
    func theFixtureDecodesAndEncodesAgainToTheSameJSON(_ type: String) throws {
        let fixture = try ProtocolFiles.fixture(type)
        // Two steps: Swift 6.4's type checker crashes on a call to what #require returns.
        let decode = try #require(CoreMessages.types[type])
        let again = try decode(fixture)
        #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(fixture))
    }

    @Test(arguments: CoreMessages.types.keys.sorted())
    func aFieldThisAppDoesNotKnowFailsTheMessageAtAnyDepth(_ type: String) throws {
        let decode = try #require(CoreMessages.types[type])
        var message = try #require(try JSONSerialization.jsonObject(with: ProtocolFiles.fixture(type)) as? [String: Any])

        var top = message
        top["unexpected"] = true
        #expect(throws: CoreMessages.UnknownField(path: "$.unexpected")) {
            try decode(JSONSerialization.data(withJSONObject: top))
        }

        // Inside the params, result or error, and inside the first board where there is one.
        guard let field = ["params", "result", "error"].first(where: { message[$0] is [String: Any] }),
              var inner = message[field] as? [String: Any]
        else { return }
        let path: String
        if var boards = inner["boards"] as? [[String: Any]], !boards.isEmpty {
            boards[0]["unexpected"] = 1
            inner["boards"] = boards
            path = "$.\(field).boards[0].unexpected"
        } else {
            inner["unexpected"] = 1
            path = "$.\(field).unexpected"
        }
        message[field] = inner
        #expect(throws: CoreMessages.UnknownField(path: path)) {
            try decode(JSONSerialization.data(withJSONObject: message))
        }
    }

    @Test func protocolMDMarksSecretTheTypesThisAppNeverLogs() throws {
        let text = try String(contentsOf: ProtocolFiles.repository.appendingPathComponent("core/PROTOCOL.md"), encoding: .utf8)
        let table = try #require(text.range(of: "## Message types")).upperBound
        var secret: Set<String> = []
        for line in text[table...].split(separator: "\n") {
            guard let row = line.firstMatch(of: /^\| `([a-z.]+)` \| [^|]+ \| ([^|]+) \|/) else { continue }
            if row.2.contains("yes") { secret.insert(String(row.1)) }
        }
        #expect(secret == CoreMessages.secretTypes)
        #expect(
            secret == [
                "boards.set.request", "pair.wait.result", "pair.revoke.request", "pair.ticket.request", "auth.verify.result",
                "session.set.request", "board.mint.result",
            ])
    }

    @Test func aPairingsKeyNeverPrints() {
        let key = "ccm_0123456789abcdef0123456789abcdef"
        let paired = PairWait.Result(pairing: "p-1", status: .paired, tenant: "pow", repo: "cc-app", key: key)
        let revoke = PairRevoke.Params(base: "https://dash.commitcycle.com", key: key)
        var dumped = ""
        dump(paired, to: &dumped)
        dump(revoke, to: &dumped)
        for text in [
            "\(paired)", String(reflecting: paired), "\([paired])", "\(revoke)", String(reflecting: revoke), dumped,
        ] {
            #expect(!text.contains(key), "printed: \(text)")
        }
        #expect("\(paired)".contains("pow/cc-app"))
    }

    /// pair.wait's lost that the board never confirmed carries `unconfirmed`, and decodes.
    @Test func aLostTheBoardNeverConfirmedDecodesAndSaysSo() throws {
        let line = Data(
            #"{"id":21,"result":{"pairing":"p-1","status":"lost","message":"A poll of dash.commitcycle.com got no answer the core could read, so the board may have made a key that never arrived. Then the pairing was canceled.","unconfirmed":true}}"#
                .utf8)
        let decode = try #require(CoreMessages.types["pair.wait.result"])
        let again = try decode(line)
        #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(line))
        let result = try JSONDecoder().decode(CoreResult<PairWait>.self, from: line).result
        #expect(result.status == .lost && result.unconfirmed == true)
    }

    @Test func aMisshapenAnswerIsReportedWithoutTheKeyItCarries() async throws {
        // An answer with a field this app does not know fails its request, quoting the line, redacted.
        let core = CoreProcess(executable: try Fixtures.fakeCore(#"""
            while IFS= read -r line; do
              id=$(printf '%s\n' "$line" | sed -n 's/^{"id":\([0-9]*\),.*/\1/p')
              printf '{"id":%s,"result":{"key":"ccm_0123456789abcdef0123456789abcdef","pairing":"p-1","status":"paired","extra":1}}\n' "$id"
            done
            """#))
        try core.start()
        defer { core.forceStop() }
        do {
            _ = try await core.pairWait("p-1", timeout: .seconds(5))
            Issue.record("a misshapen answer was taken")
        } catch CoreProcess.Failure.unexpectedOutput(let text) {
            #expect(text.contains("ccm_[redacted]"), "\(text)")
            #expect(!text.contains("0123456789abcdef"), "\(text)")
        }
    }

    @Test func aBoardCredentialNeverPrintsItsKey() {
        let key = "ccm_0123456789abcdef0123456789abcdef"
        let board = BoardCredential(tenant: "pow", repo: "cc-app", base: "https://dash.commitcycle.com", key: key)
        var dumped = ""
        dump(board, to: &dumped)
        for text in ["\(board)", String(describing: board), String(reflecting: board), "\([board])", dumped] {
            #expect(!text.contains(key), "printed: \(text)")
            #expect(text.contains("pow/cc-app"))
        }
    }

    @Test func keysAndTokensAreCutFromTextTheAppDidNotWrite() {
        #expect(
            CoreMessages.redacted("read ccm_AbC123_-x9 then pair_0f9e and ccm_") == "read ccm_[redacted] then pair_[redacted] and ccm_")
    }

    @Test func aRequestStatesItsTimeInWholeMillisecondsTheCoreAccepts() {
        #expect(CoreProcess.milliseconds(.seconds(5)) == 5000)
        #expect(CoreProcess.milliseconds(.milliseconds(1500)) == 1500)
        #expect(CoreProcess.milliseconds(.milliseconds(10)) == 100)
        #expect(CoreProcess.milliseconds(.seconds(600)) == 60_000)
    }
}
