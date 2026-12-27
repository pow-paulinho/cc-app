import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The Account window's work (CC-37), on a core that answers what the test says: a code asked
/// for, a wrong code, an expired one, signed in with the session kept in the store and handed
/// to the core, the sessions listed and one revoked, a session the board no longer takes, and
/// signing out. The session is never on the window.
@MainActor
@Suite struct AccountFlowTests {
    static let base = "https://dash.commitcycle.com"
    /// A session as the board makes one: 43 characters, and not a real one.
    static let token = "fixture_not_a_real_session_token_0123456789"

    /// A core that answers each sign-in method from what the test queued, and records each call.
    actor Core: AccountCore {
        struct Unanswered: Error {}

        var codes: [AuthCode.Result] = []
        var verifies: [AuthVerify.Result] = []
        var lists: [SessionList.Result] = []
        var revokes: [SessionRevoke.Result] = []
        /// Each sign-out's answer: nil, a core that does not answer.
        var logouts: [AuthLogout.Result?] = []
        private(set) var calls: [String] = []
        private(set) var handOvers = 0

        func queue(
            codes: [AuthCode.Result] = [], verifies: [AuthVerify.Result] = [], lists: [SessionList.Result] = [],
            revokes: [SessionRevoke.Result] = [], logouts: [AuthLogout.Result?] = []
        ) {
            self.codes += codes
            self.verifies += verifies
            self.lists += lists
            self.revokes += revokes
            self.logouts += logouts
        }

        func authCode(base: String, email: String, timeout: Duration) async throws -> AuthCode.Result {
            calls.append("auth.code \(email)")
            guard !codes.isEmpty else { throw Unanswered() }
            return codes.removeFirst()
        }

        func authVerify(base: String, email: String, code: String, timeout: Duration) async throws -> AuthVerify.Result {
            calls.append("auth.verify \(email) \(code)")
            guard !verifies.isEmpty else { throw Unanswered() }
            return verifies.removeFirst()
        }

        func sessionList(base: String, timeout: Duration) async throws -> SessionList.Result {
            calls.append("session.list")
            guard !lists.isEmpty else { throw Unanswered() }
            return lists.removeFirst()
        }

        func sessionRevoke(base: String, session: String, timeout: Duration) async throws -> SessionRevoke.Result {
            calls.append("session.revoke \(session)")
            guard !revokes.isEmpty else { throw Unanswered() }
            return revokes.removeFirst()
        }

        func authLogout(base: String, timeout: Duration) async throws -> AuthLogout.Result {
            calls.append("auth.logout")
            guard !logouts.isEmpty, let answer = logouts.removeFirst() else { throw Unanswered() }
            return answer
        }

        func sessionsChanged(timeout: Duration) async throws -> [String] {
            handOvers += 1
            return []
        }

        // CC-75: who the person is, which the window asks for while it shows, on a clock of its
        // own: counted apart from the calls above. The last answer queued is answered again, as
        // the core answers its last read.
        private var accountAnswers: [AccountRead.Answer] = []
        private(set) var accountReads = 0

        func queue(reads: [AccountRead.Answer]) {
            accountAnswers += reads
        }

        func accountRead(base: String, timeout: Duration) async throws -> AccountRead.Answer {
            accountReads += 1
            guard let first = accountAnswers.first else { throw Unanswered() }
            if accountAnswers.count > 1 { accountAnswers.removeFirst() }
            return first
        }
    }

    final class Clock {
        var now = StudioFixtures.now
    }

    struct KeychainRefused: Error, CustomStringConvertible {
        var description: String { "The Keychain answered -25293." }
    }

    static let signedIn = AuthVerify.Result(
        status: .signedIn, token: token, email: "owner@example.com",
        organizations: [.init(id: "pow", role: .owner), .init(id: "acme", role: .member)])

    static func row(_ id: String, label: String, current: Bool) -> PersonSession {
        PersonSession(id: id, label: label, createdAt: "2026-12-12T08:00:00.000Z", expiresAt: "2027-01-11T08:00:00.000Z", current: current)
    }

    static let listed = SessionList.Result(
        status: .listed, sessions: [row("a41e5b9c08f7", label: "console", current: false), row("3f9a1c0b7d2e", label: "mac", current: true)])

    func studio() -> StudioModel {
        StudioModel(
            links: StudioLinks(base: Self.base)!, appearance: AppearanceStore(holding: .system), actions: .none,
            state: StudioState(core: .running(version: "0.1.0")))
    }

    func flow(_ core: Core, store: SessionMemory = SessionMemory(), studio: StudioModel? = nil, clock: Clock = Clock()) -> AccountFlow {
        AccountFlow(
            core: core, store: store, base: Self.base, studio: studio, clock: { clock.now }, locale: StudioFixtures.locale,
            timeZone: StudioFixtures.timeZone)
    }

    /// Signs in on `flow` with `core`, through the address and the code.
    func signIn(_ flow: AccountFlow, _ core: Core) async throws {
        await core.queue(codes: [AuthCode.Result(status: .sent)], verifies: [Self.signedIn], lists: [Self.listed])
        flow.perform(.setEmail("owner@example.com"))
        flow.perform(.sendCode)
        try await until { if case .codeSent = flow.phase { true } else { false } }
        flow.perform(.setCode("482913"))
        flow.perform(.verify)
        try await until { if case .signedIn(_, .listed, _) = flow.phase { true } else { false } }
    }

    @Test func signingInAsksForACodeTradesItForASessionKeepsItAndHandsItToTheCore() async throws {
        let core = Core()
        let store = SessionMemory()
        let studio = studio()
        let flow = flow(core, store: store, studio: studio)
        var changes = 0
        flow.observe { changes += 1 }
        #expect(flow.phase == .signedOut(email: "", note: nil))

        // Not an address yet: nothing is asked.
        flow.perform(.setEmail("owner"))
        flow.perform(.sendCode)
        #expect(await core.calls.isEmpty)

        await core.queue(
            codes: [AuthCode.Result(status: .sent, from: "sign-in@commitcycle.com")],
            verifies: [
                AuthVerify.Result(status: .refused, http: 401, message: AccountFixtures.codeRefused), Self.signedIn,
            ], lists: [Self.listed])
        flow.perform(.setEmail(" owner@example.com "))
        flow.perform(.sendCode)
        #expect(flow.phase == .askingForCode(email: "owner@example.com"))
        try await until { if case .codeSent = flow.phase { true } else { false } }
        guard case .codeSent(let sent) = flow.phase else { return }
        #expect(sent.email == "owner@example.com" && sent.from == "sign-in@commitcycle.com" && sent.sentAt == StudioFixtures.now)

        // A pasted code keeps its digits, six at most.
        flow.perform(.setCode(" 482 913 7"))
        guard case .codeSent(let typed) = flow.phase else { return }
        #expect(typed.code == "482913")

        // A wrong code: the board's words, and the field empty again.
        flow.perform(.verify)
        try await until { if case .codeSent(let again) = flow.phase, again.note != nil { true } else { false } }
        #expect(flow.screen.status?.detail == AccountFixtures.codeRefused)
        #expect(flow.screen.status?.text == "dash.commitcycle.com did not take that code, in its words:")
        #expect(flow.screen.code?.value == "")
        #expect(try store.people().isEmpty && studio.state.signedIn == nil)

        flow.perform(.setCode("482914"))
        flow.perform(.verify)
        try await until { if case .signedIn(_, .listed, _) = flow.phase { true } else { false } }
        let person = try #require(flow.person)
        #expect(person.email == "owner@example.com" && person.base == Self.base && person.signedInAt == StudioFixtures.now)
        #expect(person.memberships == [.init(organization: "pow", isOwner: true), .init(organization: "acme", isOwner: false)])
        // Kept in the store, the Studio knows who, and the core was handed it.
        #expect(try store.session(base: Self.base) == Self.token)
        #expect(try store.people() == [person])
        #expect(studio.state.signedIn == person)
        #expect(await core.handOvers == 1)
        #expect(await core.calls == [
            "auth.code owner@example.com", "auth.verify owner@example.com 482913", "auth.verify owner@example.com 482914", "session.list",
        ])
        // This Mac's first, with no Revoke.
        let rows = try #require(flow.screen.sessions?.rows)
        #expect(rows.map(\.title) == ["This Mac", "The console"] && rows[0].revoke == nil)
        #expect(changes > 0)
        // The session is nowhere on the window, nor in what the store lists.
        #expect(!"\(flow.screen)".contains(Self.token) && !"\(flow.phase)".contains(Self.token))
        #expect(!"\(try store.people())".contains(Self.token))
        #expect(!"\(Self.signedIn)".contains(Self.token) && !String(reflecting: Self.signedIn).contains(Self.token))
        #expect(!"\(SessionCredential(base: Self.base, token: Self.token))".contains(Self.token))
        #expect(try SessionHandOver.credentials(from: store) == [SessionCredential(base: Self.base, token: Self.token)])
    }

    @Test func aCodePastItsTenMinutesIsNotSentAndTheWindowOffersANewOne() async throws {
        let core = Core()
        let clock = Clock()
        let flow = flow(core, clock: clock)
        await core.queue(codes: [AuthCode.Result(status: .sent), AuthCode.Result(status: .sent)])
        flow.perform(.setEmail("owner@example.com"))
        flow.perform(.sendCode)
        try await until { if case .codeSent = flow.phase { true } else { false } }
        flow.perform(.setCode("482913"))
        clock.now = StudioFixtures.now + 10 * 60
        flow.perform(.verify)
        #expect(await core.calls == ["auth.code owner@example.com"])
        #expect(flow.screen.status?.text.hasSuffix("has expired: a code lasts 10 minutes.") == true)
        #expect(flow.screen.primary?.action == .sendNewCode)

        flow.perform(.sendNewCode)
        try await until { if case .codeSent(let sent) = flow.phase, sent.sentAt == clock.now { true } else { false } }
        #expect(await core.calls == ["auth.code owner@example.com", "auth.code owner@example.com"])
        #expect(flow.screen.status == nil && flow.screen.primary?.action == .verify)
    }

    /// The board's words are the same for every code it does not take: one it refused after
    /// the ten minutes ran out while it was on its way reads as expired.
    @Test func aCodeTheBoardRefusedAfterItsTenMinutesReadsAsExpired() async throws {
        let core = Core()
        let clock = Clock()
        let flow = flow(core, clock: clock)
        await core.queue(codes: [AuthCode.Result(status: .sent)])
        flow.perform(.setEmail("owner@example.com"))
        flow.perform(.sendCode)
        try await until { if case .codeSent = flow.phase { true } else { false } }
        flow.perform(.setCode("482913"))
        await core.queue(verifies: [AuthVerify.Result(status: .refused, http: 401, message: AccountFixtures.codeRefused)])
        clock.now = StudioFixtures.now + 9 * 60 + 59
        flow.perform(.verify)
        // Nothing runs between the two: the answer comes after the code's ten minutes ran out.
        clock.now = StudioFixtures.now + 10 * 60 + 1
        try await until { if case .codeSent = flow.phase { true } else { false } }
        #expect(await core.calls.last == "auth.verify owner@example.com 482913")
        #expect(flow.screen.status?.tone == .warning)
        #expect(flow.screen.status?.text.hasSuffix("has expired: a code lasts 10 minutes.") == true)
    }

    @Test func aCodeTheBoardWouldNotSendSaysItsWordsAndKeepsTheAddress() async throws {
        let core = Core()
        let flow = flow(core)
        await core.queue(codes: [
            AuthCode.Result(status: .refused, http: 429, message: "Too many attempts from here. Wait a minute and try again.")
        ])
        flow.perform(.setEmail("owner@example.com"))
        flow.perform(.sendCode)
        try await until { if case .signedOut(_, .some) = flow.phase { true } else { false } }
        #expect(flow.screen.email?.value == "owner@example.com")
        #expect(flow.screen.status?.text == "dash.commitcycle.com did not send a code, in its words:")
        #expect(flow.screen.status?.detail == "Too many attempts from here. Wait a minute and try again.")
        // A core that does not answer: no code, in the app's words.
        flow.perform(.sendCode)
        try await until { if case .signedOut(_, .some(let note)) = flow.phase, note.tone == .warning { true } else { false } }
        #expect(flow.screen.status?.text == "No code was sent.")
    }

    @Test func aSessionRevokedElsewhereSignsThisMacOutAndForgetsItsSession() async throws {
        let core = Core()
        let store = SessionMemory()
        let studio = studio()
        let flow = flow(core, store: store, studio: studio)
        try await signIn(flow, core)
        #expect(studio.state.signedIn != nil)

        // Revoked from the console: the next read of the sessions says so.
        await core.queue(lists: [
            SessionList.Result(
                status: .signedOut,
                message: "dash.commitcycle.com no longer takes this Mac's session: it was revoked, or it expired. It said: Sign in first.")
        ])
        flow.shown()
        try await until { if case .signedOut = flow.phase { true } else { false } }
        #expect(flow.phase == .signedOut(email: "owner@example.com", note: AccountPresenter.sessionEnded(host: "dash.commitcycle.com", said: "dash.commitcycle.com no longer takes this Mac's session: it was revoked, or it expired. It said: Sign in first.")))
        #expect(flow.screen.status?.detail == "It said: Sign in first.")
        #expect(try store.people().isEmpty)
        #expect(studio.state.signedIn == nil)
        // The core is handed what is left: nothing.
        let deadline = ContinuousClock.now + waitLimit
        while await core.handOvers < 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await core.handOvers == 2)
    }

    @Test func aDecisionTheBoardRefusedFor401SignsThisMacOut() async throws {
        let core = Core()
        let store = SessionMemory()
        let studio = studio()
        let flow = flow(core, store: store, studio: studio)
        try await signIn(flow, core)
        studio.wrote(WriteFixtures.personApprove, .refused(http: 401, message: WriteFixtures.sessionEnded))
        try await until { if case .signedOut = flow.phase { true } else { false } }
        #expect(flow.screen.status?.detail == WriteFixtures.sessionEnded)
        #expect(try store.people().isEmpty && studio.state.signedIn == nil)
    }

    @Test func revokeEndsAnotherSessionAndReadsTheListAgainAndARefusalSaysTheBoardsWords() async throws {
        let core = Core()
        let flow = flow(core)
        try await signIn(flow, core)
        // This Mac's own has no Revoke: asked anyway, nothing is sent.
        flow.perform(.revoke("3f9a1c0b7d2e"))
        await core.queue(
            lists: [SessionList.Result(status: .listed, sessions: [Self.row("3f9a1c0b7d2e", label: "mac", current: true)])],
            revokes: [SessionRevoke.Result(status: .revoked)])
        flow.perform(.revoke("a41e5b9c08f7"))
        guard case .signedIn(_, .listed(_, let revoking, _), _) = flow.phase else {
            Issue.record("\(flow.phase)")
            return
        }
        #expect(revoking == "a41e5b9c08f7")
        // One at a time.
        flow.perform(.revoke("a41e5b9c08f7"))
        try await until { flow.screen.sessions?.rows.count == 1 }
        #expect(await core.calls.suffix(2) == ["session.revoke a41e5b9c08f7", "session.list"])

        await core.queue(
            lists: [Self.listed], revokes: [SessionRevoke.Result(status: .refused, http: 404, message: "No such session.")])
        flow.perform(.readSessions)
        try await until { flow.screen.sessions?.rows.count == 2 }
        flow.perform(.revoke("a41e5b9c08f7"))
        try await until { flow.screen.sessions?.status?.detail == "No such session." }
        #expect(flow.screen.sessions?.status?.text == "dash.commitcycle.com did not revoke it, in its words:")
        #expect(flow.screen.sessions?.rows.count == 2)
    }

    @Test func signOutForgetsTheSessionAndSaysWhetherTheBoardEndedIt() async throws {
        let core = Core()
        let store = SessionMemory()
        let studio = studio()
        let flow = flow(core, store: store, studio: studio)
        try await signIn(flow, core)
        await core.queue(logouts: [SessionRevoke.Result(status: .signedOut)])
        flow.perform(.signOut)
        #expect(flow.screen.isBusy && flow.screen.status?.text == "Signing out of dash.commitcycle.com…")
        try await until { if case .signedOut = flow.phase { true } else { false } }
        #expect(flow.screen.status?.tone == .success)
        #expect(flow.screen.status?.text == "Signed out of dash.commitcycle.com. This Mac decides as the paired Mac again.")
        #expect(try store.people().isEmpty && studio.state.signedIn == nil)

        // The board could not be reached: signed out on this Mac all the same.
        try await signIn(flow, core)
        await core.queue(logouts: [nil])
        flow.perform(.signOut)
        try await until { if case .signedOut = flow.phase { true } else { false } }
        #expect(flow.screen.status?.tone == .warning)
        #expect(flow.screen.status?.text == "Signed out on this Mac. dash.commitcycle.com may not have ended the session.")
        #expect(flow.screen.status?.detail?.hasSuffix("Revoke it from another of your sessions, or it ends in 30 days.") == true)
        #expect(try store.people().isEmpty)
    }

    @Test func aKeychainThatRefusesLeavesThisMacSignedOut() async throws {
        let core = Core()
        let store = SessionMemory()
        store.failure = KeychainRefused()
        let studio = studio()
        let flow = flow(core, store: store, studio: studio)
        await core.queue(codes: [AuthCode.Result(status: .sent)], verifies: [Self.signedIn])
        flow.perform(.setEmail("owner@example.com"))
        flow.perform(.sendCode)
        try await until { if case .codeSent = flow.phase { true } else { false } }
        flow.perform(.setCode("482913"))
        flow.perform(.verify)
        try await until { if case .codeSent(let sent) = flow.phase, sent.note != nil { true } else { false } }
        #expect(flow.screen.status?.text == "CC could not keep your session in the Keychain, so you are not signed in on this Mac.")
        #expect(flow.screen.status?.detail?.contains(Self.token) == false)
        #expect(studio.state.signedIn == nil && flow.person == nil)
        #expect(await core.handOvers == 0)
    }

    @Test func aPersonKeptFromAnEarlierLaunchIsSignedInAtOnceAndTheirSessionsReadWhenTheWindowOpens() async throws {
        let core = Core()
        let store = SessionMemory()
        try store.save(WriteFixtures.person, session: Self.token)
        let studio = studio()
        let flow = flow(core, store: store, studio: studio)
        #expect(flow.person == WriteFixtures.person && studio.state.signedIn == WriteFixtures.person)
        #expect(await core.calls.isEmpty)
        await core.queue(lists: [Self.listed])
        flow.shown()
        try await until { flow.screen.sessions?.rows.count == 2 }
        #expect(await core.calls == ["session.list"])
    }
}
