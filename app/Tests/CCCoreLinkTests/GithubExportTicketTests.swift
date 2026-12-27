import Foundation
import Testing
@testable import CCCoreLink

/// What CC-36 adds to the protocol: the GitHub page, pair.ticket and the export in parts,
/// their types, and the real core reading them from the stub board.
@Suite struct GithubExportTicketTests {
    static let githubLine =
        #"{"id":8,"result":{"page":"page-8","revision":"0123456789abcdef","view":{"page":"page-8","board":"pow/cc-app","place":{"kind":"github"},"state":"content","updating":false,"last_ok_at":"2026-12-11T18:00:00.000Z","github":{"repo":"pow/cc-app","app":{"configured":true,"installed":true,"account":"pow"},"last_delivery_at":"2026-12-11T17:58:00.000Z","counts":{"needs_you":1,"closed_on_merge":3,"paused":0,"waiting_pr":1,"unverified":0},"needs_you":{"rows":[{"task_id":"CC-4","title":"The window","state":"In Review","at":"2026-12-11T17:00:00.000Z","reason":"evidence missing: tests","refusal":"The quality gate is \"tests\" and nothing has been attached as evidence.","pr":{"number":4,"verified":true,"linked":true}}],"more":false},"proofs":{"rows":[{"task_id":"CC-1","title":"The zones","quality_gate":"tests","who":"verifier","criteria":2,"prs":{"rows":[{"number":1,"linked":true,"sha":"0123456789abcdef0123456789abcdef01234567","merged_at":"2026-12-10T12:00:00.000Z"}],"left_out":0},"last_proof":{"verdict":"fail","at":"2026-12-11T09:00:00.000Z","by":"agent","verifier":"bun test"}}],"more":true}}}}}"#

    @Test func theGitHubPageDecodesAsItsTypesAndEncodesAgainToTheSameJSON() throws {
        let line = Data(Self.githubLine.utf8)
        let decode = try #require(CoreMessages.types["page.view.result"])
        #expect(try ProtocolFiles.canonical(try decode(line)) == ProtocolFiles.canonical(line))
        let view = try #require(try CoreMessages.result(of: PageView.self, from: line).view)
        #expect(view.place == .github)
        let github = try #require(view.github)
        #expect(github.repo == "pow/cc-app" && github.app == PageView.GithubApp(configured: true, installed: true, account: "pow"))
        #expect(github.counts[.needsYou] == 1 && github.counts[.waitingPr] == 1)
        #expect(github.needsYou.rows.first?.pr == PageView.GithubPr(number: 4, verified: true, linked: true))
        #expect(github.proofs.more && github.proofs.rows.first?.who == .verifier)
        #expect(github.proofs.rows.first?.prs.rows.first?.sha == "0123456789abcdef0123456789abcdef01234567")
        #expect(github.proofs.rows.first?.lastProof?.verdict == .fail)
        // The place, as the core writes it.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(String(decoding: try encoder.encode(PageView.Place.github), as: UTF8.self) == #"{"kind":"github"}"#)
        #expect(PageAddress(board: "pow/cc-app", place: .github).description == "pow/cc-app github")
    }

    @Test func aGitHubPageWithAFieldThisAppDoesNotKnowFailsTheMessage() throws {
        let line = Self.githubLine.replacingOccurrences(of: #""account":"pow""#, with: #""account":"pow","install_url":"https://github.com/apps/x""#)
        let decode = try #require(CoreMessages.types["page.view.result"])
        #expect(throws: (any Error).self) { try decode(Data(line.utf8)) }
    }

    @Test func aTicketIsNeverPrintedAndItsRequestIsSecret() throws {
        let ticket = "pair_3f9c2a7d1e8b4c6a9d0e5f1a2b3c4d5e"
        let params = PairTicket.Params(base: "https://dash.commitcycle.com", ticket: ticket)
        for printed in ["\(params)", String(reflecting: params), "\(Mirror(reflecting: params).children.map(\.value))"] {
            #expect(!printed.contains("3f9c2a"), "\(printed)")
        }
        #expect(PairTicket.isSecret)
        #expect(CoreMessages.redacted("collect \(ticket) now") == "collect pair_[redacted] now")
        let part = ExportPart.Result(export: "export-1", part: 0, text: "# pow/cc-app secret plans")
        #expect("\(part)" == "part 0 of export-1, 25 bytes" && !String(reflecting: part).contains("secret"))
    }

    @Test func theNewMethodsAndTheirErrorAreTheCoresOwn() throws {
        let names = CoreMessages.methods.map { $0.name }
        // CC-36's four, then signing in's six (CC-37), in the order they landed; CC-39's two
        // follow them, then CC-41's two. Later tasks' methods come after (CC-52's sessions.view).
        let signIn = ["auth.code", "auth.verify", "session.set", "session.list", "session.revoke", "auth.logout"]
        let start = try #require(names.firstIndex(of: "pair.ticket"))
        #expect(Array(names.dropFirst(start).prefix(10)) == ["pair.ticket", "export.start", "export.part", "export.close"] + signIn)
        #expect(Array(names.dropFirst(start + 10).prefix(4)) == ["board.preview", "plan.body", "board.mint", "admin.read"])
        #expect(CoreError.Code(rawValue: "unknown_export") == .unknownExport)
        for name in ["pair.ticket.request", "pair.ticket.result", "export.start.result", "export.part.result", "export.close.result"] {
            let fixture = try ProtocolFiles.fixture(name)
            let decode = try #require(CoreMessages.types[name], "\(name)")
            #expect(try ProtocolFiles.canonical(try decode(fixture)) == ProtocolFiles.canonical(fixture), "\(name)")
        }
    }
}

/// The real core reads the GitHub page and the export from the stub board, and collects a
/// ticket's key, one at a time with the other tests that start processes.
@Suite(.serialized) struct GithubExportTicketReaderTests {
    func supervisor(_ stub: StubBoard, boards: [BoardCredential]) async throws -> CoreSupervisor {
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { boards }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()
        return supervisor
    }

    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theRealCoreReadsTheGitHubPageAndHandsOverTheExportInParts() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let supervisor = try await supervisor(stub, boards: [stub.credential])
        #expect(try await supervisor.readerVisible(true) == true)

        let page = try await supervisor.openPage(.github, on: stub.board)
        let deadline = ContinuousClock.now + .seconds(20)
        var view = try #require(try await supervisor.pageView(page).view)
        while view.state == .loading {
            try #require(ContinuousClock.now < deadline, "the GitHub page never got read")
            try await Task.sleep(for: .milliseconds(100))
            view = try #require(try await supervisor.pageView(page).view)
        }
        let github = try #require(view.github, "\(view.state) \(view.message ?? "")")
        #expect(github.repo == "pow/cc-app" && github.app.installed == true)
        #expect(github.needsYou.rows.map(\.taskId) == ["CC-4"] && github.needsYou.rows.first?.pr?.linked == true)
        #expect(github.proofs.rows.map(\.taskId) == ["CC-1"])
        #expect(github.proofs.rows.first?.prs.rows.first?.sha == "0123456789abcdef0123456789abcdef01234567")

        // The stub's export, in one part, then one far past a line, in several.
        let start = try await supervisor.exportStart(board: stub.board)
        #expect(start.status == .ready && start.filename == "cc-app-board.md" && start.parts == 1)
        let first = try await supervisor.exportPart(try #require(start.export), part: 0)
        #expect(first.text == "# pow/cc-app\n\n## CC-1 · The zones\n\nDone\n")
        #expect(try await supervisor.exportClose(try #require(start.export)).closed)

        let big = "# pow/cc-app\n\n" + String(repeating: "## CC-9 · Ünïcödé, \\ \"quoted\" and 🦊\n\nDone\n\n", count: 9_000)
        let encoded = String(decoding: try JSONEncoder().encode(["export": ["text": big]]), as: UTF8.self)
        #expect(String(decoding: try await stub.send(encoded), as: UTF8.self) == #"{"ok":true}"#)
        let again = try await supervisor.exportStart(board: stub.board)
        let id = try #require(again.export)
        let parts = try #require(again.parts)
        #expect(parts > 1 && again.bytes == big.utf8.count)
        var joined = ""
        for index in 0..<parts {
            joined += try await supervisor.exportPart(id, part: index).text
        }
        #expect(joined == big)
        #expect(try await supervisor.exportClose(id).closed)
        await #expect(throws: CoreProcess.Failure.self) { try await supervisor.exportPart(id, part: 0) }
        // The board's export and its pages, read; nothing written.
        #expect(try await stub.requests().allSatisfy { $0.method == "GET" })
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }

    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theRealCoreCollectsATicketsKeyOnceAndOnlyOnce() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let supervisor = try await supervisor(stub, boards: [])
        struct Minted: Decodable { let ticket: String }
        let ticket = try JSONDecoder().decode(Minted.self, from: try await stub.send(#"{"invite":{"board":"pow/cc-app"}}"#)).ticket
        let started = try await supervisor.pairTicket(base: stub.hello.base, ticket: ticket)
        #expect(started.status == .waiting)
        let outcome = try await supervisor.pairWait(try #require(started.pairing))
        #expect(outcome.status == .paired && outcome.tenant == "pow" && outcome.repo == "cc-app")
        #expect(outcome.key?.hasPrefix("ccm_") == true)

        // Used once: the board no longer knows it.
        let second = try await supervisor.pairTicket(base: stub.hello.base, ticket: ticket)
        let ended = try await supervisor.pairWait(try #require(second.pairing))
        #expect(ended.status == .gone && ended.key == nil)
        #expect(try await stub.requests().allSatisfy { $0.method == "GET" && $0.path.hasPrefix("/v1/pair/") })
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }
}
