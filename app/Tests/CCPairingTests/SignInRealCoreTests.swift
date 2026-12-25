import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// Signing in on the Mac (CC-37), end to end: the Account window asks the real core for a
/// code, the person reads it from the stub board's mail, a wrong one is refused in the board's
/// words, the right one signs in with label mac, the session goes to the store and to the
/// core; on a team board, Approve goes through the sheet and Touch ID's stand-in as the
/// signed-in zone's owner, with the time box chosen and channel mac; and a session the board
/// no longer takes signs this Mac out. In WriteRealCoreTests' suite: the tests start
/// processes, so they run on their own.
extension WriteRealCoreTests {
    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func signedInAsTheZonesOwnerATeamBoardsRequestIsDecidedAsThemWithTheTimeBoxChosen() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        // A team board: the paired Mac's decision is refused there.
        #expect(try await stub.send(#"{"members":2}"#) == #"{"ok":true}"#)
        let credential = stub.credential
        let store = SessionMemory()
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] }, sessions: { try SessionHandOver.credentials(from: store) })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }

        let desk = Desk()
        let (studio, _) = await studio(supervisor) { _ = desk.desk?.propose($0) }
        desk.desk = WriteLink.desk(core: supervisor, studio: studio, authenticator: Authenticator(answer: .passed))
        try await until { pending(studio).first?.id == "REQ-1" }
        #expect(pending(studio).first?.decisions.first?.write.decider == .pairedMac)

        // Sign in: the address, then the code the board mailed.
        let account = AccountFlow(core: supervisor, store: store, base: stub.base, studio: studio)
        account.perform(.setEmail("owner@example.com"))
        account.perform(.sendCode)
        try await until { if case .codeSent = account.phase { true } else { false } }
        struct Mail: Decodable { let code: String? }
        let mailed = try #require(
            try JSONDecoder().decode(Mail.self, from: Data(try await stub.send(#"{"code":{"email":"owner@example.com"}}"#).utf8)).code)

        // A wrong code first: the board's words, and nobody signed in.
        let wrong = mailed == "000000" ? "000001" : "000000"
        account.perform(.setCode(wrong))
        account.perform(.verify)
        try await until { if case .codeSent(let sent) = account.phase, sent.note != nil { true } else { false } }
        #expect(account.screen.status?.detail == "That code is not valid. Ask for a new one.")
        #expect(try store.people().isEmpty)

        account.perform(.setCode(mailed))
        account.perform(.verify)
        try await until { if case .signedIn(_, .listed, _) = account.phase { true } else { false } }
        let person = try #require(account.person)
        #expect(person.email == "owner@example.com" && person.ownsOrganization(of: board))
        #expect(studio.state.signedIn == person)
        let token = try store.session(base: stub.base)
        #expect(account.screen.sessions?.rows.map(\.title) == ["This Mac"])
        struct Live: Decodable {
            struct Session: Decodable, Equatable {
                let email: String
                let label: String?
            }

            let sessions: [Session]
        }
        let live = try JSONDecoder().decode(Live.self, from: Data(try await stub.send(#"{"sessions":true}"#).utf8))
        #expect(live.sessions == [Live.Session(email: "owner@example.com", label: "mac")])

        // On the team board, Approve as the zone's owner: the sheet, a time box, Touch ID.
        try await until { pending(studio).first?.decisions.first?.write.decider != .pairedMac }
        let row = try #require(pending(studio).first { $0.id == "REQ-1" })
        #expect(row.console == nil)
        let approve = row.decisions[0].write
        #expect(approve.decider == .person(email: "owner@example.com", ownsOrganization: true))
        studio.actions.decide(approve)
        let confirmation = try #require(desk.current)
        #expect(confirmation.screen.timeBoxes.map(\.timeBox) == [.oneHour, .fourHours, .eightHours, .untilClose])
        #expect(confirmation.screen.facts.first { $0.label == "Decided as" }?.value == "owner@example.com, signed in on this Mac")
        confirmation.choose(.fourHours)
        confirmation.confirm()
        try await until { confirmation.state.isOver }
        #expect(confirmation.state == .done(recordedBy: "owner@example.com"))
        confirmation.cancel()
        // Kept as this Mac's own, so that its event is not announced back.
        let taskId = try #require(approve.request).taskId
        #expect(studio.state.sent.map(\.key) == ["approved|\(taskId)"])
        // The paired Mac's record is the paired Mac's: a person's decision leaves it alone.
        #expect(studio.state.decisions[board] == nil)

        let writes = try JSONDecoder().decode(Writes.self, from: Data(try await stub.send(#"{"writes":true}"#).utf8)).writes
        #expect(writes.filter { !$0.path.hasPrefix("/v1/auth/") } == [
            Writes.Write(
                method: "POST", path: "/v1/pow/cc-app/access-requests/REQ-1/resolve",
                body: #"{"state":"approved","ttl_hours":4,"channel":"mac"}"#)
        ])
        // Sign-in went to the board's own /v1/auth/ routes, and nothing carried the session or the code.
        #expect(writes.filter { $0.path.hasPrefix("/v1/auth/") }.map(\.path) == [
            "/v1/auth/request-code", "/v1/auth/verify", "/v1/auth/verify",
        ])
        #expect(writes.allSatisfy { !($0.body ?? "").contains(token) && !($0.body ?? "").contains(mailed) })
        try await until { studio.state.read(.requests(board))?.requests?.rows.first { $0.id == "REQ-1" }?.state == .approved }

        // Revoked from another of the person's sessions: the next read of the sessions signs
        // this Mac out, forgets the session, and the core holds none.
        #expect(try await stub.send(#"{"end_sessions":{"email":"owner@example.com"}}"#) == #"{"ok":true}"#)
        account.shown()
        try await until { if case .signedOut = account.phase { true } else { false } }
        #expect(account.screen.status?.text.hasSuffix("no longer takes this Mac's session: it was revoked, or it expired. Sign in again to decide as yourself.") == true)
        #expect(try store.people().isEmpty)
        #expect(studio.state.signedIn == nil)
        let held = try await supervisor.sessionList(base: stub.base)
        #expect(held.status == .signedOut)
        #expect(held.message?.hasPrefix("This Mac is not signed in at ") == true)
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aSessionKeptFromAnEarlierLaunchIsHandedToTheCoreAsItStartsAndSignOutEndsIt() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let store = SessionMemory()

        // Signed in through one core.
        let first = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] }, sessions: { try SessionHandOver.credentials(from: store) })
        await first.start()
        let account = AccountFlow(core: first, store: store, base: stub.base, studio: nil)
        account.perform(.setEmail("owner@example.com"))
        account.perform(.sendCode)
        try await until { if case .codeSent = account.phase { true } else { false } }
        struct Mail: Decodable { let code: String? }
        let mailed = try #require(
            try JSONDecoder().decode(Mail.self, from: Data(try await stub.send(#"{"code":{"email":"owner@example.com"}}"#).utf8)).code)
        account.perform(.setCode(mailed))
        account.perform(.verify)
        try await until { if case .signedIn(_, .listed, _) = account.phase { true } else { false } }
        _ = first.stopAndWait(timeout: .seconds(1))

        // The app starts again: the new core is handed the session from the store as it starts.
        let second = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] }, sessions: { try SessionHandOver.credentials(from: store) })
        await second.start()
        defer { _ = second.stopAndWait(timeout: .seconds(1)) }
        let again = AccountFlow(core: second, store: store, base: stub.base, studio: nil)
        #expect(again.person?.email == "owner@example.com")
        again.shown()
        try await until { again.screen.sessions?.rows.map(\.title) == ["This Mac"] }

        again.perform(.signOut)
        try await until { if case .signedOut = again.phase { true } else { false } }
        #expect(again.screen.status?.text == "Signed out of 127.0.0.1. This Mac decides as the paired Mac again.")
        #expect(try store.people().isEmpty)
        struct Live: Decodable {
            struct Session: Decodable { let email: String }
            let sessions: [Session]
        }
        #expect(try JSONDecoder().decode(Live.self, from: Data(try await stub.send(#"{"sessions":true}"#).utf8)).sessions.isEmpty)
    }
}
