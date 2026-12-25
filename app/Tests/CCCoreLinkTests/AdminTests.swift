import CCBoardView
import Foundation
import Testing
@testable import CCCoreLink

/// An owner's administration (CC-41): board.write's actions with a person's session, board.mint,
/// whose answer is secret, and admin.read, as core/protocol/fixtures/ and its admin/ examples
/// hold them.
@Suite struct AdminTests {
    static let folder = ProtocolFiles.fixtures.appendingPathComponent("admin", isDirectory: true)

    static func exampleNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(".json".count)) }
            .sorted()
    }

    /// Each example is of the type its name starts with, as board.write.request.settings-mode.
    @Test func everyExampleDecodesAsItsTypeAndEncodesAgainToTheSameJSON() throws {
        let names = try Self.exampleNames()
        #expect(names.count >= 20)
        for name in names {
            let type = name.split(separator: ".").prefix(3).joined(separator: ".")
            let decode = try #require(CoreMessages.types[type], "\(name): no type \(type)")
            let example = try Data(contentsOf: Self.folder.appendingPathComponent("\(name).json"))
            let again = try decode(example)
            #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(example), "\(name)")
        }
    }

    /// Every action of an owner's administration has an example, and each a field of its own.
    @Test func everyActionHasAnExample() throws {
        let names = try Self.exampleNames()
        var actions: Set<String> = []
        for name in names where name.hasPrefix("board.write.request.") || name.hasPrefix("board.mint.request.") {
            let example = try Data(contentsOf: Self.folder.appendingPathComponent("\(name).json"))
            let params =
                name.hasPrefix("board.mint")
                ? try CoreMessages.decode(CoreRequest<BoardMint>.self, from: example).params
                : try CoreMessages.decode(CoreRequest<BoardWrite>.self, from: example).params
            actions.insert(try #require(params, "\(name)").action.rawValue)
        }
        let mint = try #require(try CoreMessages.decode(CoreRequest<BoardMint>.self, from: ProtocolFiles.fixture("board.mint.request")).params)
        actions.insert(mint.action.rawValue)
        #expect(actions == Set(BoardWrite.Action.allCases.filter(\.isAdmin).map(\.rawValue)))
    }

    @Test func theFixturesReadAsTheirTypes() throws {
        let read = try CoreMessages.result(of: AdminRead.self, from: ProtocolFiles.fixture("admin.read.result"))
        #expect(read.status == .read && read.list == .members && read.members?.rows.map(\.role) == [.owner, .member] && read.seats == 2)
        let machines = try CoreMessages.result(
            of: AdminRead.self, from: Data(contentsOf: Self.folder.appendingPathComponent("admin.read.result.machines.json")))
        #expect(machines.machines?.rows.allSatisfy { $0.id.count == 12 } == true)
        let minted = try CoreMessages.result(of: BoardMint.self, from: ProtocolFiles.fixture("board.mint.result"))
        #expect(minted.action == .pairInvite && minted.status == .done && minted.ticket?.hasPrefix("pair_") == true)
    }

    /// The fields an action does not take are left out, as the core's strict schemas ask.
    @Test func theParamsCarryOnlyTheActionsFields() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var fields = BoardWrite.AdminFields()
        fields.member = "u-ana"
        fields.role = "owner"
        let params = BoardWrite.Params(board: "pow/cc-app", action: .memberRole, fields: fields)
        #expect(
            String(decoding: try encoder.encode(params), as: UTF8.self)
                == #"{"action":"member.role","board":"pow/cc-app","fields":{"member":"u-ana","role":"owner"}}"#)
        var proof = BoardWrite.AdminFields()
        proof.addUrl = BoardWrite.ProofURL(label: "Preview", url: "https://preview.example.com")
        proof.ciRequired = ["build"]
        #expect(
            String(decoding: try encoder.encode(BoardWrite.Params(board: "pow/cc-app", action: .settingsProof, fields: proof)), as: UTF8.self)
                == #"{"action":"settings.proof","board":"pow/cc-app","fields":{"add_url":{"label":"Preview","url":"https://preview.example.com"},"ci_required":["build"]}}"#)
    }

    /// What the board made never prints: not in a description, a debug description or a dump.
    @Test func aCredentialTheBoardMadeNeverPrints() {
        let ticket = "pair_0123456789abcdef0123456789abcdef"
        let url = "https://dash.commitcycle.com/v1/mcp/ccm_0123456789abcdef0123456789abcdef"
        let answers = [
            BoardWrite.Answer(board: "pow/cc-app", action: .pairInvite, status: .done, ticket: ticket, expiresAt: "2026-12-25T10:10:00.000Z"),
            BoardWrite.Answer(board: "pow/cc-app", action: .pairConnector, status: .done, url: url),
        ]
        var dumped = ""
        dump(answers, to: &dumped)
        for text in answers.flatMap({ ["\($0)", String(reflecting: $0)] }) + ["\(answers)", dumped] {
            #expect(!text.contains("0123456789abcdef"), "printed: \(text)")
        }
        #expect("\(answers[0])".contains("pair.invite on pow/cc-app done"))
    }

    @Test func boardMintsAnswerIsSecretAndAdminReadIsNot() {
        #expect(CoreMessages.secretTypes.contains("board.mint.result"))
        #expect(!CoreMessages.secretTypes.contains("board.mint.request"))
        #expect(!CoreMessages.secretTypes.contains("admin.read.result"))
        #expect(BoardMint.name == "board.mint" && AdminRead.name == "admin.read")
    }

    /// sendWrite sends an action that makes a credential as board.mint, and every other as
    /// board.write: a stand-in core answers each method with what it was called.
    @Test func sendWriteSendsWhatMakesACredentialAsBoardMint() async throws {
        let core = CoreProcess(executable: try Fixtures.fakeCore(#"""
            while IFS= read -r line; do
              id=$(printf '%s\n' "$line" | sed -n 's/^{"id":\([0-9]*\),.*/\1/p')
              case "$line" in
                *'"method":"board.mint"'*)
                  printf '{"id":%s,"result":{"board":"pow/cc-app","action":"pair.invite","status":"done","ticket":"pair_stand_in","expires_at":"2026-12-25T10:10:00.000Z"}}\n' "$id" ;;
                *'"method":"board.write"'*)
                  printf '{"id":%s,"result":{"board":"pow/cc-app","action":"member.remove","status":"done","note":"The board revoked the machine they paired with it."}}\n' "$id" ;;
                *'"method":"admin.read"'*)
                  printf '{"id":%s,"result":{"board":"pow/cc-app","list":"machines","status":"signed_out","message":"Sign in to see the machines paired with pow/cc-app: this Mac'"'"'s key cannot."}}\n' "$id" ;;
              esac
            done
            """#))
        try core.start()
        defer { core.forceStop() }
        var invite = BoardWrite.AdminFields()
        invite.label = "A machine"
        let minted = try await core.sendWrite(BoardWrite.Params(board: "pow/cc-app", action: .pairInvite, fields: invite), timeout: .seconds(5))
        #expect(minted.ticket == "pair_stand_in")
        var remove = BoardWrite.AdminFields()
        remove.member = "u-ana"
        let removed = try await core.sendWrite(BoardWrite.Params(board: "pow/cc-app", action: .memberRemove, fields: remove), timeout: .seconds(5))
        #expect(removed.note == "The board revoked the machine they paired with it.")
        let read = try await core.readAdmin("pow/cc-app", list: .machines, timeout: .seconds(5))
        #expect(read.status == .signedOut && read.message?.hasPrefix("Sign in to see the machines") == true)
    }
}
