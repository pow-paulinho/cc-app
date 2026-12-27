import Foundation
import Testing
@testable import CCCoreLink

/// hosts.view between the app and the core (CC-64): the examples of core/protocol/fixtures/hosts.view/
/// read as the app's types and encode again to the same JSON; the app takes as a host's name
/// what the core takes, and no other; and the real core refuses a name that is not one, and
/// answers a request that names none, running nothing either way. No test here runs ssh: the
/// core's own tests do, against a scratch sshd, with none of the person's files.
@Suite struct HostsViewTests {
    static let examples = ProtocolFiles.fixtures.appendingPathComponent("hosts.view", isDirectory: true)

    @Test func theExamplesReadAsTheAppsTypesAndEncodeAgainToTheSameJSON() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: Self.examples.path).filter { $0.hasSuffix(".json") }.sorted()
        #expect(names == ["first.result.json", "no-hosts.request.json", "refused.result.json", "unchanged.result.json"])
        for name in names {
            let data = try Data(contentsOf: Self.examples.appendingPathComponent(name))
            let decode = try #require(CoreMessages.types[name.hasSuffix(".request.json") ? "hosts.view.request" : "hosts.view.result"])
            #expect(try ProtocolFiles.canonical(decode(data)) == ProtocolFiles.canonical(data), "\(name)")
        }
        // Between them and the type's own fixture, every status a host can have.
        var statuses: Set<HostsView.Status> = []
        for name in ["hosts.view.result.json", "hosts.view/first.result.json", "hosts.view/refused.result.json"] {
            let data = try Data(contentsOf: ProtocolFiles.fixtures.appendingPathComponent(name))
            let result = try JSONDecoder().decode(CoreResult<HostsView>.self, from: data).result
            statuses.formUnion(result.view?.hosts.map(\.status) ?? [])
        }
        #expect(statuses == Set(HostsView.Status.allCases))
    }

    @Test func theFixtureReadsAsAHostWithATaskALeadAndAnotherBoardsSession() throws {
        let result = try JSONDecoder().decode(CoreResult<HostsView>.self, from: ProtocolFiles.fixture("hosts.view.result")).result
        let view = try #require(result.view)
        #expect(view.hosts.map(\.host) == ["build-box", "someone@mini.local"])
        let rows = try #require(view.host("build-box")?.sessions?.rows)
        #expect(rows.map(\.pid) == [48211, 48002, 47710])
        #expect(rows[0].task == "CC-64" && rows[0].startedBy == .lead && rows[0].lead == 48002)
        #expect(rows[1].task == nil && rows[1].branch == "main" && rows[1].startedBy == .you)
        #expect(rows[2].engine == .codex && rows[2].board == "pow/website")
        #expect(view.host("someone@mini.local")?.status == .unreachable && view.host("someone@mini.local")?.readAt != nil)
        let request = try JSONDecoder().decode(CoreRequest<HostsView>.self, from: ProtocolFiles.fixture("hosts.view.request"))
        #expect(request.params == HostsView.Params(hosts: ["build-box", "someone@mini.local"], revision: "4e5f6a7b8c9d0e1f"))
    }

    /// The names the core's own tests take and refuse (core/test/sessions/hosts.test.ts).
    @Test func theAppTakesAsAHostsNameWhatTheCoreTakesAndNoOther() {
        for name in [
            "build-box", "someone@mini.local", "mini.local", "192.168.1.20", "a", "_gpu", "ci_runner-7.lan", "user.name@host",
            String(repeating: "a", count: 255),
        ] {
            #expect(HostsView.isHostName(name), "\(name)")
        }
        for name in [
            "", "-oProxyCommand=touch /tmp/x", "-p", "host -p 22", "user@-oProxyCommand=x", ".hidden", "user@.host", "a@b@c", "@host",
            "host@", "host;id", "host`id`", "$(id)", "host\nother", "ünïcode", "host name", "[::1]", "host:22", "ssh://host",
            String(repeating: "a", count: 256),
        ] {
            #expect(!HostsView.isHostName(name), "\(name)")
        }
    }

    @Test(.enabled(if: Fixtures.realCore != nil, "set CC_CORE_BIN to the compiled core"))
    func theRealCoreRefusesANameThatIsNotAHostsAndAnswersARequestNamingNoneRunningNothing() async throws {
        let home = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: home) }
        let core = CoreProcess(executable: try #require(Fixtures.realCore), appEnvironment: ["HOME": home.path])
        try core.start()
        defer { core.stop() }
        _ = try await core.hello(timeout: .seconds(20))

        let none = try await core.hostsView([], timeout: .seconds(20))
        #expect(none.view == HostsView.Snapshot(hosts: []))
        let again = try await core.hostsView([], holding: none.revision)
        #expect(again.unchanged == true && again.view == nil)

        await #expect(
            throws: CoreProcess.Failure.refused(CoreError(code: .invalidParams, message: "$.params.hosts[0] is not in the expected form."))
        ) { try await core.hostsView(["-oProxyCommand=touch \(home.path)/ran"]) }
        await #expect(
            throws: CoreProcess.Failure.refused(CoreError(code: .invalidParams, message: "$.params.hosts has more than 10 items."))
        ) { try await core.hostsView((1...11).map { "box-\($0)" }) }
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("ran").path))
        // Nothing was written in the home the app handed it: ssh never ran.
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path).isEmpty)
    }
}
