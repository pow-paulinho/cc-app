import CCBoardView
import Foundation
import Testing
@testable import CCCoreLink

/// The guided setup (CC-82): setup.read, what a setup wrote as the board renders it, read with
/// this Mac's key, and the machine id board.mint's answer gives a connector, as
/// core/protocol/fixtures/ and its setup/ examples hold them.
@Suite struct SetupTests {
    static let folder = ProtocolFiles.fixtures.appendingPathComponent("setup", isDirectory: true)

    static func exampleNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(".json".count)) }
            .sorted()
    }

    static func example(_ name: String) throws -> SetupRead.Answer {
        try CoreMessages.result(of: SetupRead.self, from: Data(contentsOf: folder.appendingPathComponent("\(name).json")))
    }

    /// Each example is of the type its name starts with, and reads as it was written.
    @Test func everyExampleDecodesAsItsTypeAndEncodesAgainToTheSameJSON() throws {
        let names = try Self.exampleNames()
        #expect(names == ["setup.read.result.cut", "setup.read.result.empty", "setup.read.result.not-found", "setup.read.result.unreachable"])
        for name in names {
            let type = name.split(separator: ".").prefix(3).joined(separator: ".")
            let decode = try #require(CoreMessages.types[type], "\(name): no type \(type)")
            let example = try Data(contentsOf: Self.folder.appendingPathComponent("\(name).json"))
            let again = try decode(example)
            #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(example), "\(name)")
        }
    }

    @Test func theFixturesReadAsTheirTypes() throws {
        let request = try CoreMessages.decode(CoreRequest<SetupRead>.self, from: ProtocolFiles.fixture("setup.read.request"))
        #expect(request.params == SetupRead.Params(board: "pow/cc-app"))
        let read = try CoreMessages.result(of: SetupRead.self, from: ProtocolFiles.fixture("setup.read.result"))
        #expect(read.status == .read && read.zones == 2 && read.files?.leftOut == 0)
        #expect(read.files?.rows.map(\.path) == [".zones/zones.yml", ".zones/board.json", "AGENTS.md"])
        #expect(read.files?.rows.allSatisfy { $0.cut == nil && !$0.content.isEmpty } == true)

        // Nothing written: no zone, and no file.
        let empty = try Self.example("setup.read.result.empty")
        #expect(empty.status == .read && empty.zones == 0 && empty.files?.rows == [] && empty.message == nil)
        // A file longer than the core's length says it was cut; past five files are counted.
        let cut = try Self.example("setup.read.result.cut")
        #expect(cut.files?.rows.map(\.cut) == [true] && cut.files?.leftOut == 2)
        #expect(cut.files?.rows.allSatisfy { $0.content.count <= 24_000 } == true)
        // A board whose service predates the route, and one that did not answer: their words.
        let notFound = try Self.example("setup.read.result.not-found")
        #expect(notFound.status == .notFound && notFound.zones == nil && notFound.files == nil)
        #expect(notFound.message == "pow/cc-app does not show what a setup wrote: its service predates it.")
        let unreachable = try Self.example("setup.read.result.unreachable")
        #expect(unreachable.status == .unreachable && unreachable.message?.isEmpty == false)

        // board.mint's connector names the machine the board's machines list gives it.
        let minted = try CoreMessages.result(
            of: BoardMint.self, from: Data(contentsOf: AdminTests.folder.appendingPathComponent("board.mint.result.connector.json")))
        #expect(minted.action == .pairConnector && minted.status == .done)
        #expect(minted.machine == "dac5f172e138" && minted.url?.contains("/v1/mcp/ccm_") == true)
        let machines = try CoreMessages.result(
            of: AdminRead.self, from: Data(contentsOf: AdminTests.folder.appendingPathComponent("admin.read.result.machines.json")))
        #expect(machines.machines?.rows.allSatisfy { $0.id.count == minted.machine?.count } == true)
    }

    /// setup.read carries no secret either way, and board.mint's answer stays secret with the
    /// machine id in it. The id is not secret: it is the id the board's machines list shows every
    /// member, the first 12 hex digits of the key's SHA-256. So the answer prints the id, and
    /// never the URL, whose last part is the key.
    @Test func setupReadIsNotSecretAndAConnectorsAnswerPrintsItsMachineNeverItsURL() {
        #expect(!CoreMessages.secretTypes.contains("setup.read.request"))
        #expect(!CoreMessages.secretTypes.contains("setup.read.result"))
        #expect(CoreMessages.secretTypes.contains("board.mint.result"))
        #expect(SetupRead.name == "setup.read")

        let key = "ccm_0123456789abcdef0123456789abcdef"
        let answer = BoardWrite.Answer(
            board: "pow/cc-app", action: .pairConnector, status: .done, url: "https://dash.commitcycle.com/v1/mcp/\(key)", machine: "dac5f172e138")
        var dumped = ""
        dump(answer, to: &dumped)
        for text in ["\(answer)", String(reflecting: answer), "\([answer])", dumped] {
            #expect(!text.contains("0123456789abcdef") && !text.contains("/v1/mcp/"), "printed: \(text)")
        }
        #expect("\(answer)".contains("pair.connector on pow/cc-app done, what it made redacted"))
    }

    /// readSetup asks for the board it names, with setup.read, and reads its answer: a stand-in
    /// core answers with what it was called with.
    @Test func readSetupAsksForTheBoardItNames() async throws {
        let core = CoreProcess(executable: try Fixtures.fakeCore(#"""
            while IFS= read -r line; do
              id=$(printf '%s\n' "$line" | sed -n 's/^{"id":\([0-9]*\),.*/\1/p')
              case "$line" in
                *'"method":"setup.read","params":{"board":"pow/cc-app"}'*)
                  printf '{"id":%s,"result":{"board":"pow/cc-app","status":"read","zones":0,"files":{"rows":[],"left_out":0}}}\n' "$id" ;;
                *)
                  printf '{"id":%s,"error":{"code":"invalid_params","message":"not what was asked"}}\n' "$id" ;;
              esac
            done
            """#))
        try core.start()
        defer { core.forceStop() }
        let read = try await core.readSetup("pow/cc-app", timeout: .seconds(5))
        #expect(read == SetupRead.Answer(board: "pow/cc-app", status: .read, zones: 0, files: BoardView.Rows(rows: [], leftOut: 0)))
    }
}
