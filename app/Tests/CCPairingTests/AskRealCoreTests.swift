import CCBoardView
import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The person's acts on a task (CC-74), end to end through the real core and the stub board:
/// the scope form reads CC-5's spec whole through the core and sends its title and expected
/// files with the machine key; signed out, the amendment of CC-2's ask says to sign in and sends
/// nothing, and a cancel the board takes only from a person waits for one; signed in, the
/// amendment goes once with the person's session, and the cancel goes again as the person only
/// once confirmed again. Every confirmation sends one write, and none is sent twice. The tests
/// start processes, so they run on their own.
@MainActor @Suite(.serialized) struct AskRealCoreTests {
    nonisolated static var canRun: Bool { Fixtures.realCore != nil && StubBoard.executable != nil }
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    struct Passes: WriteAuthenticating {
        func authenticate(reason: String) async -> WriteAuthentication { .passed }
    }

    struct Writes: Decodable {
        struct Write: Decodable, Equatable {
            let method: String
            let path: String
            let body: String?
        }

        let writes: [Write]
    }

    /// Holds the desks the Studio's actions go to, once they are made.
    @MainActor final class Desks {
        var writes: WriteDesk?
        var forms: TaskFormDesk?
    }

    /// The board's refusal of a machine's cancel that would leave a plan item standing on the
    /// rest of its tasks (pow/commitcycle apps/api/src/plans.ts, `provedWithout`), as its body.
    static let provedWithout =
        "P-1#2 (\"The menu\") is not proved, and without CC-5 it would stand on CC-8 alone. "
        + "Taking CC-5 off the item or canceling it says that work satisfies the item as it reads now: a person decides that, not an agent."

    /// Confirms the desk's write and waits until its sheet waits again or the write ended.
    func confirm(_ desks: Desks, until done: @escaping (WriteConfirmationState) -> Bool) async throws -> WriteConfirmation {
        let confirmation = try #require(desks.writes?.current)
        confirmation.confirm()
        try await until { done(confirmation.state) }
        return confirmation
    }

    func body(_ write: Writes.Write?) throws -> NSDictionary {
        let data = Data(try #require(write?.body).utf8)
        return try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func theSpecWholeThenTheAmendmentAndTheCancelAsThePersonEachSentOncePerConfirmation() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let store = SessionMemory()
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] }, sessions: { try SessionHandOver.credentials(from: store) })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }

        let desks = Desks()
        let link = StudioLink(
            reader: BoardViewPoller(core: supervisor, interval: .milliseconds(200), followInterval: .milliseconds(200)),
            handOvers: supervisor.handOvers)
        let studio = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(
                open: { _ in }, showPairing: {}, setAppearance: { _ in }, decide: { _ = desks.writes?.propose($0) },
                compose: { desks.forms?.open($0) }),
            state: StudioState(paired: [board], core: .running(version: "0.1.0")))
        desks.writes = WriteLink.desk(core: supervisor, studio: studio, authenticator: Passes())
        desks.forms = TaskFormDesk(
            studio: studio, propose: { write, closed in desks.writes?.propose(write, closed: closed) != nil },
            reader: CoreTaskSpecReader(core: supervisor))
        link.feed(studio)
        await link.events.opened()

        // The scope form reads CC-5's spec whole, then sends its title and files as the board keeps them.
        let scope = try #require(desks.forms?.open(.scope(board, task: "CC-5")))
        try await until { !scope.screen.fields.isEmpty }
        #expect(scope.screen.fields.first { $0.id == .title }?.input == .text("The menu", placeholder: TaskFormText.needPlaceholder))
        scope.edit(.title, "The menu bar")
        scope.edit(.expectedFiles, "app/Sources/CCForMac/\n./core/src/board/ask-writes.ts")
        scope.submit()
        let scoped = try await confirm(desks) { $0.isOver }
        guard case .done = scoped.state else {
            Issue.record("\(scoped.state)")
            return
        }
        scoped.cancel()

        // Signed out: the amendment says to sign in, and offers nothing to send.
        let signedOut = try #require(desks.forms?.open(.amend(board, task: "CC-2")))
        try await until { signedOut.screen.notice?.text.hasPrefix("Sign in to amend the ask of CC-2.") == true }
        #expect(!signedOut.screen.submit.isEnabled)
        signedOut.cancel()

        // Signed out: a cancel the board refuses the key as a person's to make waits for one.
        let refusal = String(
            decoding: try JSONSerialization.data(withJSONObject: ["ok": false, "failures": [["field": "plan", "message": Self.provedWithout]]]),
            as: UTF8.self)
        try await stub.next("POST", "/v1/pow/cc-app/tasks/CC-5/transition", status: 403, body: refusal)
        var cancel = TaskMove(step: .cancel, task: "CC-5", title: "The menu bar", state: "Todo", context: TaskMove.Context())
        cancel.set(.reason, "Covered by CC-2.")
        _ = try #require(desks.writes?.propose(ProposedWrite(board: board, move: cancel)))
        let waits = try await confirm(desks) { $0 == .signIn }
        #expect(waits.screen.status?.text.hasPrefix("pow/cc-app takes this cancel only from a person. Sign in to cancel CC-5") == true)
        #expect(waits.screen.status?.detail == Self.provedWithout)
        #expect(!waits.screen.canConfirm)
        waits.cancel()

        // Signed in as owner@example.com, an owner of pow.
        let account = AccountFlow(core: supervisor, store: store, base: stub.base, studio: studio)
        account.perform(.setEmail("owner@example.com"))
        account.perform(.sendCode)
        try await until { if case .codeSent = account.phase { true } else { false } }
        struct Mail: Decodable { let code: String? }
        let mailed = try #require(
            try JSONDecoder().decode(Mail.self, from: Data(try await stub.send(#"{"code":{"email":"owner@example.com"}}"#).utf8)).code)
        account.perform(.setCode(mailed))
        account.perform(.verify)
        try await until { if case .signedIn(_, .listed, _) = account.phase { true } else { false } }
        try await until { studio.state.signedIn != nil }

        // The amendment of CC-2's ask, as the person: one write, with their session.
        let amend = try #require(desks.forms?.open(.amend(board, task: "CC-2")))
        try await until { !amend.screen.fields.isEmpty }
        #expect(amend.screen.fields.map(\.id) == [.goal, .nonGoals, .criteria])
        amend.edit(.goal, "The core reads the board, and answers the app.")
        amend.submit()
        let amended = try #require(desks.writes?.current)
        #expect(amended.write.decider == .person(email: "owner@example.com", ownsOrganization: true))
        #expect(amended.write.authenticationReason == "amend the ask of CC-2 on pow/cc-app as owner@example.com")
        _ = try await confirm(desks) { $0.isOver }
        #expect(amended.screen.status?.text == "pow/cc-app amended the ask of CC-2, recorded as owner@example.com.")
        amended.cancel()

        // The cancel again: refused the key, it waits as the person, and goes as them once confirmed again.
        try await stub.next("POST", "/v1/pow/cc-app/tasks/CC-5/transition", status: 403, body: refusal)
        _ = try #require(desks.writes?.propose(ProposedWrite(board: board, move: cancel)))
        let asPerson = try await confirm(desks) { $0 == .ready(note: nil) && desks.writes?.current?.write.isPerson == true }
        #expect(asPerson.write.decider == .person(email: "owner@example.com", ownsOrganization: true))
        #expect(asPerson.screen.canConfirm && asPerson.screen.status?.detail == Self.provedWithout)
        _ = try await confirm(desks) { $0.isOver }
        #expect(asPerson.screen.status?.text == "pow/cc-app canceled CC-5, recorded as owner@example.com.")
        asPerson.cancel()

        // On the wire: one write for each confirmation, five, and nothing twice.
        let sent = try JSONDecoder().decode(Writes.self, from: Data(try await stub.send(#"{"writes":true}"#).utf8)).writes
            .filter { !$0.path.hasPrefix("/v1/auth/") }
        #expect(sent.map { "\($0.method) \($0.path)" } == [
            "PUT /v1/pow/cc-app/tasks/CC-5", "POST /v1/pow/cc-app/tasks/CC-5/transition", "PUT /v1/pow/cc-app/tasks/CC-2",
            "POST /v1/pow/cc-app/tasks/CC-5/transition", "POST /v1/pow/cc-app/tasks/CC-5/transition",
        ])
        #expect(try body(sent[0]) == ["title": "The menu bar", "expected_files": ["app/Sources/CCForMac/", "core/src/board/ask-writes.ts"]])
        #expect(try body(sent[2]) == ["goal": "The core reads the board, and answers the app."])
        for index in [1, 3, 4] {
            #expect(try body(sent[index]) == ["to": "Canceled", "reason": "Covered by CC-2."], "\(index)")
        }
    }
}
