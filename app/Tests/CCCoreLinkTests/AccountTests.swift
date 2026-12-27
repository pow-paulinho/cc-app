import CCBoardView
import Foundation
import Testing
@testable import CCCoreLink

/// Who the person signed in is, and a project or a repository made as them (CC-75):
/// account.read and account.write, as core/protocol/fixtures/ and its account/ examples hold them.
@Suite struct AccountTests {
    static let folder = ProtocolFiles.fixtures.appendingPathComponent("account", isDirectory: true)

    static func exampleNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(".json".count)) }
            .sorted()
    }

    static func example(_ name: String) throws -> Data {
        try Data(contentsOf: folder.appendingPathComponent("\(name).json"))
    }

    /// Each example is of the type its name starts with, as account.write.result.refused.
    @Test func everyExampleDecodesAsItsTypeAndEncodesAgainToTheSameJSON() throws {
        let names = try Self.exampleNames()
        #expect(names.count >= 8)
        for name in names {
            let type = name.split(separator: ".").prefix(3).joined(separator: ".")
            let decode = try #require(CoreMessages.types[type], "\(name): no type \(type)")
            let example = try Self.example(name)
            let again = try decode(example)
            #expect(try ProtocolFiles.canonical(again) == ProtocolFiles.canonical(example), "\(name)")
        }
    }

    @Test func theFixturesReadAsTheirTypes() throws {
        let read = try CoreMessages.result(of: AccountRead.self, from: ProtocolFiles.fixture("account.read.result"))
        #expect(read.status == .read && read.email == "owner@example.com" && read.readAt == "2026-12-27T09:00:00.000Z")
        #expect(read.projects?.rows.map(\.id) == ["pow", "acme"])
        #expect(read.projects?.rows.map(\.role) == [.owner, .member])
        #expect(read.projects?.rows.first?.repos.rows.map(\.id) == ["cc-app", "commitcycle"])
        let signedOut = try CoreMessages.result(of: AccountRead.self, from: Self.example("account.read.result.signed-out"))
        #expect(signedOut.status == .signedOut && signedOut.projects == nil && signedOut.message?.hasSuffix("Sign in first.") == true)

        let create = try #require(try CoreMessages.decode(CoreRequest<AccountWrite>.self, from: ProtocolFiles.fixture("account.write.request")).params)
        #expect(create == .create(base: "https://dash.commitcycle.com", name: "Acme Labs"))
        let made = try CoreMessages.result(of: AccountWrite.self, from: ProtocolFiles.fixture("account.write.result"))
        #expect(made.status == .done && made.project == AccountWrite.Project(id: "acme-labs", name: "Acme Labs"))
        let repo = try #require(
            try CoreMessages.decode(CoreRequest<AccountWrite>.self, from: Self.example("account.write.request.project-repo")).params)
        #expect(repo == .repo(base: "https://dash.commitcycle.com", project: "acme-labs", repo: "Web App"))
        let added = try CoreMessages.result(of: AccountWrite.self, from: Self.example("account.write.result.project-repo"))
        #expect(added.repo == AccountWrite.Repo(project: "acme-labs", id: "web-app", name: "Web App"))
        let refused = try CoreMessages.result(of: AccountWrite.self, from: Self.example("account.write.result.refused"))
        #expect(refused.status == .refused && refused.http == 409 && refused.failures?.map(\.field) == ["repo"])
        let failed = try CoreMessages.result(of: AccountWrite.self, from: Self.example("account.write.result.failed"))
        #expect(failed.status == .failed && failed.sent == true)
    }

    /// The fields an action does not take are left out, as the core's strict schemas ask.
    @Test func theParamsCarryOnlyTheActionsFields() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        #expect(
            String(decoding: try encoder.encode(AccountWrite.Params.create(base: "https://dash.commitcycle.com", name: "Acme")), as: UTF8.self)
                == #"{"action":"project.create","base":"https://dash.commitcycle.com","fields":{"name":"Acme"}}"#)
        #expect(
            String(
                decoding: try encoder.encode(AccountWrite.Params.repo(base: "https://dash.commitcycle.com", project: "acme", repo: "web")),
                as: UTF8.self)
                == #"{"action":"project.repo","base":"https://dash.commitcycle.com","fields":{"project":"acme","repo":"web"}}"#)
    }

    /// Neither method carries a credential: the core sends the session it holds, and no
    /// message but session.set hands it one.
    @Test func neitherMethodIsSecret() {
        #expect(!AccountRead.isSecret && !AccountRead.resultIsSecret && !AccountRead.resultHasUnmarkedSecret)
        #expect(!AccountWrite.isSecret && !AccountWrite.resultIsSecret && !AccountWrite.resultHasUnmarkedSecret)
        #expect(!CoreMessages.secretTypes.contains { $0.hasPrefix("account.") })
    }
}
