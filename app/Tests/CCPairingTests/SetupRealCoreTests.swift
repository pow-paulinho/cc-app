import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The guided setup end to end (CC-82), on the stub board with the real core: signed in as an
/// owner, the Machines page offers a connector for each client; Claude Code's goes through the
/// sheet and Touch ID's stand-in, and comes back once, inside the command Claude Code takes, which
/// Copy copies as a secret. The wait knows the connector by its machine id, the id the board's
/// machines list gives it, which is not secret; once the board saw it call, the page says so and
/// shows what the setup wrote. The connector's URL reaches no log line of the core, no defaults,
/// no file, and nothing the Studio holds once the sheet closed. In WriteRealCoreTests' suite: the
/// tests start processes, so they run on their own.
extension WriteRealCoreTests {
    /// Every file under `folder`, and what it holds.
    static func files(under folder: URL) -> [(path: String, data: Data)] {
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var files: [(path: String, data: Data)] = []
        for case let url as URL in walk {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, let data = try? Data(contentsOf: url) else {
                continue
            }
            files.append((url.path, data))
        }
        return files
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aConnectorMadeForClaudeCodeIsShownOnceThePageSaysWhenItCalledAndItsURLIsKeptNowhere() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let home = try Fixtures.directory()
        defer { try? FileManager.default.removeItem(at: home) }
        let core = CoreProcess(executable: try #require(Fixtures.realCore), appEnvironment: ["HOME": home.path])
        try core.start()
        defer { core.stop() }
        _ = try await core.hello(timeout: .seconds(20))
        _ = try await core.call(BoardsSet.self, BoardsSet.Params(boards: [stub.credential]), timeout: .seconds(10))

        // Signed in as owner@example.com, an owner of pow: the board takes the session on the
        // members and machines routes, and the core holds it for the board's service.
        let session = "session-owner-guided-setup"
        #expect(try await stub.send(#"{"person":{"session":"\#(session)","email":"owner@example.com","role":"owner"}}"#) == #"{"ok":true}"#)
        try await core.sessionSet([SessionCredential(base: stub.base, token: session)])

        var state = StudioState(paired: [board], core: .running(version: "0.1.0"))
        state.signedIn = SignedInPerson(
            base: stub.base, email: "owner@example.com", memberships: [.init(organization: "pow", isOwner: true)], signedInAt: Date())
        let link = StudioLink(reader: BoardViewPoller(core: core, interval: .seconds(60)))
        let studio = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(open: { _ in }, showPairing: {}, setAppearance: { _ in }), state: state)
        link.feed(studio)
        let setup = SetupLink(core: core, intervals: SetupLink.Intervals(machines: .milliseconds(100), setup: .milliseconds(100), tick: .milliseconds(10)))
        setup.feed(studio)
        await setup.events.opened()
        let desk = WriteLink.desk(core: core, studio: studio, authenticator: Authenticator(answer: .passed))
        let pasteboard = HeldPasteboard()
        desk.pasteboard = pasteboard

        // The Machines page: its lists, and what the setup wrote, read with this Mac's key.
        studio.open(.machines(board))
        try await until { studio.state.admin[board]?.machines?.status == .read && studio.state.admin[board]?.wrote?.status == .read }
        #expect(studio.state.admin[board]?.wrote?.zones == 1)
        func connect() -> PageSection? { studio.screen.page?.sections.first { $0.id == "connect" } }
        func clients() -> [PageRow] {
            connect()?.blocks.compactMap { block -> [PageRow]? in if case .rows(let rows) = block { rows } else { nil } }.last ?? []
        }
        #expect(clients().map(\.id) == SetupClient.allCases.map(\.rawValue))
        let make = try #require(clients().first { $0.id == "claude-code" }?.decisions.first)
        #expect(make.text == "Make a connector")

        // Through the sheet, behind Touch ID's stand-in: made once, shown inside Claude Code's command.
        let confirmation = try #require(desk.propose(make.write))
        #expect(confirmation.screen.title == "Make a connector for Claude Code?")
        confirmation.confirm()
        try await until { confirmation.state.isOver }
        let shown = try #require(confirmation.screen.made)
        let key = try #require(shown.value.firstMatch(of: /ccm_[0-9a-f]{32}/).map { String($0.output) })
        let url = "\(stub.base)/v1/mcp/\(key)"
        #expect(shown.value == "claude mcp add --transport http commitcycle \"\(url)\" --scope local")
        // Nothing the core wrote to stderr holds it, nor anything of its URL.
        #expect(!core.standardErrorTail.contains(key) && !core.standardErrorTail.contains("/v1/mcp/"))
        confirmation.copyMade()
        #expect(pasteboard.copied == [shown.value] && pasteboard.secrets == 1)

        // The wait knows it by the id the board's machines list gives it, once the list is read again.
        let machine = try #require(studio.state.admin[board]?.setup?.machine)
        #expect(studio.state.admin[board]?.setup?.client == .claudeCode && machine.count == 12)
        try await until { studio.state.admin[board]?.machines?.machines?.rows.contains { $0.id == machine } == true }
        let row = try #require(studio.state.admin[board]?.machines?.machines?.rows.first { $0.id == machine })
        #expect(row.label == "Claude Code · cc-app" && row.lastSeenAt == nil)

        // The sheet closes, and the connector goes with it.
        confirmation.cancel()
        #expect(desk.current == nil && confirmation.screen.made == nil)

        // Claude Code calls the board for the first time: the page says so, and since the board's map
        // holds a zone, that the setup ran.
        #expect(try await stub.send(#"{"seen":{"machine":"\#(machine)"}}"#) == #"{"ok":true}"#)
        try await until { if case .done = studio.state.admin[board]?.setup?.step { true } else { false } }
        let wait = connect()?.blocks.compactMap { block -> PageRow? in
            if case .rows(let rows) = block { rows.first { $0.id == "wait" } } else { nil }
        }.first
        #expect(wait?.title == "Claude Code is connected.")
        #expect(studio.screen.page?.sections.contains { $0.id == "setup-wrote" } == true)
        await setup.events.closed()

        // Only the core reached the board, and nothing called the connector's URL: the app runs no client.
        let requests = try await stub.requests()
        #expect(!requests.contains { $0.path.hasPrefix("/v1/mcp") })
        #expect(requests.contains { $0.method == "GET" && $0.path == "/v1/pow/cc-app/setup" })

        // The key is nowhere: not in the core's stderr, the defaults, a file under the home the core
        // was given, or anything the Studio holds or shows.
        var held = ""
        dump(studio.state, to: &held)
        dump(studio.screen, to: &held)
        let texts = [
            core.standardErrorTail, "\(UserDefaults.standard.dictionaryRepresentation())", held, String(reflecting: studio.state),
            "\(desk.current as Any)",
        ]
        for text in texts {
            #expect(!text.contains(key) && !text.contains(url))
        }
        for file in Self.files(under: home) {
            #expect(file.data.range(of: Data(key.utf8)) == nil, "\(file.path) holds the connector")
        }
        // The machine id is not secret: it is what the board's list and the page name the connector by.
        #expect(held.contains(machine))
    }
}
