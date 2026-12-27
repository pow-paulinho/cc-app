import Foundation
import Testing
@testable import CCCoreLink

/// The zone map with what is live on it, the owners' page and the board's settings (CC-34):
/// the answers of core/protocol/fixtures/page.view/, which the core's own tests read too, and
/// the real core reading them from the stub board.
@Suite struct OwnersPageTests {
    static func page(_ name: String) throws -> Data {
        try ProtocolFiles.fixture("page.view/\(name).result")
    }

    @Test(arguments: ["zones", "owners", "settings"])
    func eachFixtureDecodesAndEncodesAgainToTheSameJSON(_ name: String) throws {
        let decode = try #require(CoreMessages.types["page.view.result"])
        let line = try Self.page(name)
        #expect(try ProtocolFiles.canonical(decode(line)) == ProtocolFiles.canonical(line))
    }

    @Test func theZoneMapsFixtureReadsAsItsTypes() throws {
        let page = try #require(try CoreMessages.result(of: PageView.self, from: Self.page("zones")).view)
        #expect(page.place == .zones)
        #expect(page.zoneOwners == PageView.ZoneOwners(determined: true, seats: 3))
        #expect(page.tasksRead == true)
        let zones = try #require(page.zones).rows
        // CC-72: the riskiest first, then by name, as the zones' page pages them.
        #expect(zones.map(\.id) == ["schema", "contracts", "enforcement", "brand"])
        #expect(zones.map(\.resolution) == [.member, .member, .unowned, .stranger])
        let schema = try #require(zones.first)
        #expect([schema.open, schema.waiting, schema.ownerZones, schema.ownerWaiting] as [Int] == [1, 1, 2, 1])
        #expect(schema.declared.rows.first == PageView.DeclaredTask(
            taskId: "CC-1430", title: "Keep each zone's risk in its own column", state: "In Progress", mode: .write, granted: true))
        #expect(schema.declared.leftOut == 2)
    }

    @Test func theOwnersFixtureReadsAsItsTypes() throws {
        let page = try #require(try CoreMessages.result(of: PageView.self, from: Self.page("owners")).view)
        #expect(page.place == .owners)
        let owners = try #require(page.owners).rows
        #expect(owners.map(\.owner) == ["owner@example.com", "design@example.com", "TODO@example.com", ""])
        #expect(owners.map(\.resolution) == [.member, .stranger, .unowned, .unowned])
        #expect(owners[0].highRisk == 2)
        #expect(owners[0].zones.rows.map(\.id) == ["contracts", "schema"])
        #expect(owners[0].waiting.rows == [
            PageView.WaitingRequest(
                id: "REQ-88", taskId: "CC-1431", taskTitle: "Show a zone's risk in the task drawer", zoneId: "schema",
                zoneName: "Database schema", mode: .write, createdAt: "2026-12-11T18:10:02.120Z")
        ])
    }

    @Test func theSettingsFixtureReadsAsItsTypes() throws {
        let page = try #require(try CoreMessages.result(of: PageView.self, from: Self.page("settings")).view)
        #expect(page.place == .settings)
        let settings = try #require(page.settings)
        #expect(settings.mode == .read(PageView.RepoMode(mode: .governance, chosen: true)))
        #expect(settings.failurePolicy == .read(PageView.FailurePolicy(policy: .open)))
        #expect(settings.prPolicy.value?.githubRepo == "pow/commitcycle")
        #expect(settings.prPolicy.value?.never.rows == ["pr.merge", "pr.automerge", "trunk-push"])
        #expect(settings.proof.value?.urlLabels.rows == ["Preview", "Staging"])
        #expect(settings.proof.value?.ciRequired.rows == ["build", "test"])
        #expect(settings.gates.value?.tasks == 42)
        #expect(settings.gates.value?.counts.rows.first == PageView.Gates.Count(gate: "none", tasks: 30))
    }

    /// A setting the board refused carries its sentence, and encodes as the core writes it; a
    /// part in a state the app does not know fails the message.
    @Test func aSettingTheBoardRefusedSaysWhyAndAnotherStateFailsTheMessage() throws {
        let unread = #"{"message":"The failure policy is for owners.","state":"unread"}"#
        let part = try JSONDecoder().decode(PageView.Part<PageView.FailurePolicy>.self, from: Data(unread.utf8))
        #expect(part == .unread(message: "The failure policy is for owners."))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(String(decoding: try encoder.encode(part), as: UTF8.self) == unread)
        let read = #"{"policy":"journal","state":"read"}"#
        #expect(String(decoding: try encoder.encode(try JSONDecoder().decode(PageView.Part<PageView.FailurePolicy>.self, from: Data(read.utf8))), as: UTF8.self) == read)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(PageView.Part<PageView.FailurePolicy>.self, from: Data(#"{"state":"maybe"}"#.utf8))
        }
        // A field the app does not know fails the whole answer, as everywhere in the protocol.
        let line = try String(decoding: Self.page("settings"), as: UTF8.self)
            .replacingOccurrences(of: #""policy":"open""#, with: #""policy":"open","secret_zones":["vault"]"#)
        let decode = try #require(CoreMessages.types["page.view.result"])
        #expect(throws: (any Error).self) { try decode(Data(line.utf8)) }
    }
}

/// The real core reads the zone map, its owners and the settings from the stub board, with
/// what its reader holds of the board's tasks, requests and grants, one at a time with the
/// other tests that start the stub.
@Suite(.serialized) struct OwnersPageReaderTests {
    @Test(
        .enabled(
            if: Fixtures.realCore != nil && StubBoard.executable != nil,
            "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theRealCoreReadsTheZoneMapItsOwnersAndTheSettings() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let board = stub.credential
        let executable = try #require(Fixtures.realCore)
        let supervisor = CoreSupervisor(
            policy: CoreSupervisor.Policy(startTimeout: .seconds(20)), boards: { [board] }, now: { ContinuousClock.now }
        ) { CoreProcess(executable: executable) }
        await supervisor.start()
        #expect(try await supervisor.readerVisible(true) == true)
        let reader = PageReaderTests()

        // The stub's one zone: CC-2's grant writes it, CC-3 waits on its owner, CC-4 declared it.
        let zones = try await supervisor.openPage(.zones, on: stub.board)
        let map = try await reader.waitForPage(supervisor, zones) { $0.state == .content && $0.zones?.rows.first?.open == 1 }
        #expect(map.zoneOwners == PageView.ZoneOwners(determined: true, seats: 1))
        let core = try #require(map.zones?.rows.first)
        #expect(core.resolution == .member)
        #expect([core.open, core.waiting, core.ownerZones, core.ownerWaiting] as [Int] == [1, 1, 1, 1])
        #expect(core.declared.rows == [PageView.DeclaredTask(taskId: "CC-4", title: "The window", state: "In Review", mode: .read)])

        let owners = try await supervisor.openPage(.owners, on: stub.board)
        let pivot = try await reader.waitForPage(supervisor, owners) { $0.state == .content && $0.tasksRead == true }
        #expect(pivot.owners?.rows.map(\.owner) == ["owner@example.com"])
        #expect(pivot.owners?.rows.first?.waiting.rows.map(\.taskTitle) == ["The reader"])

        let settings = try await supervisor.openPage(.settings, on: stub.board)
        let read = try await reader.waitForPage(supervisor, settings) { $0.state == .content && $0.settings?.gates.value != nil }
        #expect(read.settings?.mode == .read(PageView.RepoMode(mode: .governance, chosen: false)))
        #expect(read.settings?.failurePolicy == .read(PageView.FailurePolicy(policy: .open)))
        #expect(read.settings?.prPolicy.value?.prOpen == false)
        #expect(read.settings?.proof.value?.urlLabels.rows == [])
        #expect(read.settings?.gates.value?.counts.rows == [PageView.Gates.Count(gate: "none", tasks: 5)])

        let paths = try await stub.requests().map(\.path)
        for route in ["zone-owners", "mode", "failure-policy", "pr-policy", "proof-config"] {
            #expect(paths.contains { $0.hasSuffix("/\(route)") }, "\(route)")
        }
        #expect(try await stub.requests().allSatisfy { $0.method == "GET" })
        #expect(supervisor.stopAndWait(timeout: .seconds(1)))
    }
}
