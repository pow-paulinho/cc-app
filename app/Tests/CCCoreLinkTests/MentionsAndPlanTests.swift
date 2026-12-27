import CCBoardView
import Foundation
import Testing

@testable import CCCoreLink

/// A task's mentions and the organization's plan (CC-42), as core/protocol/fixtures/ holds them,
/// and through the real core from the stub board: CC-4's open mention on its page, read with the
/// board's key, and the plan, which the core reads with the person's session alone and, with
/// none, does not ask the board for.
@Suite struct MentionsAndPlanTests {
    static let examples = ProtocolFiles.fixtures.appendingPathComponent("admin", isDirectory: true)

    func example(_ name: String) throws -> Data {
        try Data(contentsOf: Self.examples.appendingPathComponent("\(name).json"))
    }

    @Test func theFixturesTaskCarriesItsMentionFromAnotherTask() throws {
        let view = try CoreMessages.result(of: PageView.self, from: ProtocolFiles.fixture("page.view.result"))
        guard case .read(let mentions) = try #require(view.view?.task?.mentions) else {
            Issue.record("the fixture's mentions are not read")
            return
        }
        #expect(mentions.rows.map(\.fromTask) == ["CC-12"])
        #expect(mentions.rows.first?.words.hasSuffix("· zone app · claims checkout /Users/dev/cc-app-12") == true)
        #expect(mentions.rows.first?.by == "machine:cycle on build-mac")
    }

    @Test func eachMentionsStateEncodesAgainToTheSameJSON() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for (mentions, json) in [
            (PageView.Mentions.unread, #"{"state":"unread"}"#),
            (.failed("pow/cc-app has no mentions route to read."), #"{"message":"pow/cc-app has no mentions route to read.","state":"failed"}"#),
            (
                .read(.init(rows: [PageView.Mention(at: "2026-12-25T09:00:00.000Z", fromTask: "CC-2", words: "the zone map changed", by: "owner@example.com")])),
                #"{"rows":{"left_out":0,"rows":[{"at":"2026-12-25T09:00:00.000Z","by":"owner@example.com","from_task":"CC-2","words":"the zone map changed"}]},"state":"read"}"#
            ),
        ] {
            #expect(String(decoding: try encoder.encode(mentions), as: UTF8.self) == json)
            #expect(try JSONDecoder().decode(PageView.Mentions.self, from: Data(json.utf8)) == mentions)
        }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(PageView.Mentions.self, from: Data(#"{"state":"acknowledged"}"#.utf8)) }
    }

    @Test func thePlansExamplesReadAsTheirType() throws {
        let team = try CoreMessages.result(of: AdminRead.self, from: try example("admin.read.result.entitlement"))
        #expect(team.list == .entitlement && team.status == .read && team.entitlement?.plan == .team)
        #expect(team.entitlement?.team.rows.map(\.open) == [true, true, true, true] && team.entitlement?.notice == nil)
        #expect(team.entitlement?.free.rows.first == "board")
        let lapsed = try CoreMessages.result(of: AdminRead.self, from: try example("admin.read.result.entitlement-lapsed"))
        #expect(lapsed.entitlement?.plan == .lapsed && lapsed.entitlement?.notice?.headline == "The Team plan on this organization has lapsed.")
        let signedOut = try CoreMessages.result(of: AdminRead.self, from: try example("admin.read.result.entitlement-signed-out"))
        #expect(signedOut.status == .signedOut && signedOut.entitlement == nil)
        let request = try CoreMessages.decode(CoreRequest<AdminRead>.self, from: try example("admin.read.request.entitlement"))
        #expect(request.params == AdminRead.Params(board: "pow/cc-app", list: .entitlement))
    }
}

/// The real core from the stub board, one at a time with the other tests that read it.
@Suite(.serialized) struct MentionsAndPlanReaderTests {
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aTasksMentionsAndTheOrganizationsPlanComeThroughTheRealCore() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        #expect(try await supervisor.readerVisible(true) == true)

        // CC-4's open mention, from CC-2; the one it acknowledged is left out.
        let page = try await supervisor.openPage(.task("CC-4"), on: stub.board)
        let deadline = ContinuousClock.now + .seconds(20)
        var mentions: PageView.Mentions?
        while true {
            mentions = try await supervisor.pageView(page, timeout: .seconds(20)).view?.task?.mentions
            if case .read = mentions { break }
            try #require(ContinuousClock.now < deadline, "the mentions never came: \(String(describing: mentions))")
            try await Task.sleep(for: .milliseconds(100))
        }
        guard case .read(let read) = mentions else { return }
        #expect(read.rows.map(\.fromTask) == ["CC-2"])
        #expect(read.rows.first?.words == "the reader's schedule changed under you · zone core")
        #expect(read.rows.first?.by == "machine:cycle on build-runner-2")

        // Signed out, the plan says to sign in, and the board is not asked for it.
        let signedOut = try await supervisor.readAdmin(stub.board, list: .entitlement)
        #expect(signedOut.status == .signedOut)
        #expect(signedOut.message == "Sign in to see pow's plan: the board shows it to a person, never to this Mac's key.")
        #expect(try await stub.requests().contains { $0.path.hasSuffix("/entitlement") } == false)

        // Signed in: the code the stub mailed, traded for a session the core is handed.
        let base = stub.hello.base
        _ = try await supervisor.authCode(base: base, email: "owner@example.com")
        struct Mail: Decodable { let code: String? }
        let code = try #require(try JSONDecoder().decode(Mail.self, from: try await stub.send(#"{"code":{"email":"owner@example.com"}}"#)).code)
        let token = try #require(try await supervisor.authVerify(base: base, email: "owner@example.com", code: code).token)
        _ = try await supervisor.sessionSet([SessionCredential(base: base, token: token)])

        let team = try await supervisor.readAdmin(stub.board, list: .entitlement)
        #expect(team.status == .read && team.entitlement?.plan == .team)
        #expect(team.entitlement?.team.rows.allSatisfy(\.open) == true)
        _ = try await stub.send(#"{"plan":"lapsed"}"#)
        let lapsed = try await supervisor.readAdmin(stub.board, list: .entitlement)
        #expect(lapsed.entitlement?.plan == .lapsed && lapsed.entitlement?.notice?.action.hasPrefix("Renew the Team plan") == true)
        #expect(!String(describing: lapsed).contains(token))

        // Reads only: no mention sent, none acknowledged, and the plan asked twice, each with the session.
        let requests = try await stub.requests().filter { !$0.path.hasPrefix("/v1/auth/") }
        #expect(requests.allSatisfy { $0.method == "GET" })
        #expect(requests.filter { $0.path == "/v1/pow/cc-app/entitlement" }.count == 2)
    }
}
