import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// ⌘K's sessions through the app's own link (CC-69): the panel's model, as ``FindLink`` makes
/// it on the Studio's model, finds the sessions the Studio holds, this Mac's and the hosts', and
/// what the Studio gets meanwhile, while the core is asked its find and nothing else: no session
/// is asked for, and a session's row opens its place through the Studio's action.
@MainActor @Suite struct FindSessionsLinkTests {
    static let ccApp = StudioFixtures.ccApp
    static let commitcycle = StudioFixtures.commitcycle

    /// A core that answers find with `answer` and keeps the method of every call, in order.
    final class FindCore: CoreCalling, @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [String] = []
        private var queries: [String] = []
        private let answer: Find.Answer

        init(answer: Find.Answer) {
            self.answer = answer
        }

        var methods: [String] { lock.withLock { asked } }
        var finds: [String] { lock.withLock { queries } }

        func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
            lock.withLock {
                asked.append(Method.name)
                if let find = params as? Find.Params { queries.append(find.query) }
            }
            return try #require(answer as? Method.Result, "the core was asked \(Method.name)")
        }
    }

    /// What the Studio's action opened, and how often the panel closed, in order.
    @MainActor final class Record {
        var did: [String] = []
    }

    @Test func findFindsTheStudiosSessionsAndAsksTheCoreOnlyItsFind() async throws {
        let core = FindCore(answer: FindFixtures.sessionsByTask)
        let record = Record()
        // The sessions page's fixtures: this Mac's sessions on both boards, build-box read.
        let state = SessionsFixtures.machines(
            SessionsFixtures.page(SessionsFixtures.twoBoards, showing: Self.ccApp), [SessionsFixtures.buildBoxRead])
        let actions = StudioActions(open: { record.did.append("open \($0)") }, readAgain: { _ in }, showPairing: {}, setAppearance: { _ in })
        let studio = StudioFixtures.model(state, actions: actions)
        let find = FindLink.model(asking: core, studio: studio, close: { record.did.append("close") })

        find.opened()
        find.type("cc-14")
        try await until { find.state.answeredQuery == "cc-14" }
        // The task, its session on this Mac, then pow/commitcycle's on this Mac and on build-box.
        #expect(find.screen.rows.map(\.kind) == [.task, .session, .session, .session, .session])
        #expect(find.screen.rows.compactMap(\.runs) == [
            "Claude Code on this Mac · Started by Lead, not by you", "Claude Code on this Mac", "Claude Code on this Mac",
            "Codex on build-box",
        ])

        // A host read again, with no session of CC-1431 left: its row goes, with no find of its own.
        let methods = core.methods.count
        var read = SessionsFixtures.buildBoxRead
        read.sessions = HostsView.Sessions(rows: [])
        studio.receivedHosts(HostsView.Snapshot(hosts: [read]))
        #expect(find.screen.rows.compactMap(\.runs).last == "Claude Code on this Mac")

        // Return on the session of CC-14: its place opens, through the Studio's action.
        find.move(.down)
        find.openSelected()
        #expect(record.did == ["close", "open \(Place.session(Self.ccApp, "CC-14"))"])

        // The core was asked its find, for the queries typed and again when the Studio changed,
        // and for nothing else: no sessions of its own.
        try await until { core.methods.count > methods }
        #expect(Set(core.methods) == ["find"])
        #expect(Array(core.finds.prefix(2)) == ["", "cc-14"])
    }
}
