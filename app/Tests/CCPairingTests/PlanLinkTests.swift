import CCBoardView
import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// A plan's steps from the Mac (CC-39), end to end through the real core and the stub board:
/// New plan from Markdown makes a draft, sent once with the machine key, and its page opens;
/// the draft's change shows what it does, from the board, before it is sent, then goes once;
/// a person's step, with nobody signed in, sends nothing; and signed in (CC-37), it goes once
/// with the person's session, in their name. The tests start processes, so they run on their
/// own.
@MainActor @Suite(.serialized) struct PlanRealCoreTests {
    nonisolated static var canRun: Bool { Fixtures.realCore != nil && StubBoard.executable != nil }
    let board = BoardName(tenant: "pow", repo: "cc-app")!

    struct Authenticator: WriteAuthenticating {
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

    /// Holds the plan desk the Studio's steps go to, once it is made.
    @MainActor final class Desk {
        var desk: PlanDesk?
    }

    func until(
        within limit: Duration = .seconds(30), sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + limit
        while !condition() {
            try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aDraftFromMarkdownThenItsChangeWithWhatItDoesFirstEachSentOnceAndAPersonsStepNotAtAll() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }

        let holder = Desk()
        let link = StudioLink(
            reader: BoardViewPoller(core: supervisor, interval: .milliseconds(200), followInterval: .milliseconds(200)),
            handOvers: supervisor.handOvers)
        let studio = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(open: { _ in }, showPairing: {}, setAppearance: { _ in }, plan: { holder.desk?.perform($0) }),
            state: StudioState(paired: [board], core: .running(version: "0.1.0")))
        link.feed(studio)
        await link.events.opened()
        let writes = WriteLink.desk(core: supervisor, studio: studio, authenticator: Authenticator())
        let desk = PlanLink.desk(core: supervisor, writes: writes, studio: studio)
        holder.desk = desk

        // The plans' page: New plan from Markdown.
        studio.open(.plans(board))
        try await until { studio.screen.page?.plan?.steps.first?.text == "New plan from Markdown…" }
        let new = try #require(studio.screen.page?.plan?.steps.first)
        studio.actions.plan(new.step)
        let form = try #require(desk.current as? PlanForm)
        let markdown = "# Plans on the Mac\n\n## From the machine key\n- A new plan from Markdown\n- A change, with its impact first\n"
        form.set("markdown", to: markdown)
        form.perform(.submit)
        let create = try #require(writes.current)
        create.confirm()
        try await until { create.state.isOver }
        guard case .done(_, let made) = create.state else {
            Issue.record("not done: \(create.state)")
            return
        }
        #expect(made?.plan == "P-2")
        create.cancel()
        #expect(desk.current == nil)
        #expect(studio.state.page == .plan(board, "P-2"))

        // The draft's page: Activate, a person's, and Change the plan, with the machine key.
        try await until { studio.screen.page?.plan?.steps.count == 4 }
        let steps = try #require(studio.screen.page?.plan?.steps)
        #expect(steps.map(\.text) == ["Activate…", "Change the plan…", "Propose a change…", "Link a task…"])

        // Change the plan: its body read whole, an item changed, what it does from the board.
        studio.actions.plan(steps[1].step)
        let editor = try #require(desk.current as? PlanEditor)
        try await until { editor.stage == .editing }
        #expect(editor.rev == 1)
        #expect(editor.draft.phases.first?.items.map(\.text) == ["A new plan from Markdown", "A change, with its impact first"])
        editor.set("phase.0.item.1", to: "A change, with what it does shown before it is sent")
        editor.perform(.review)
        try await until {
            if case .preview = editor.stage { return true }
            return false
        }
        guard case .preview(let preview) = editor.stage else { return }
        #expect(preview.changes?.rows.map(\.what) == [.itemChanged])
        #expect(preview.impact?.rows.isEmpty == true)
        editor.perform(.apply)
        let change = try #require(writes.current)
        #expect(change.screen.facts.contains { $0.label == "What it does" })
        change.confirm()
        try await until { change.state.isOver }
        guard case .done(_, let changed) = change.state else {
            Issue.record("not done: \(change.state)")
            return
        }
        #expect(changed?.rev == 2)
        change.cancel()
        #expect(desk.current == nil)

        // Activate, with nobody signed in on this Mac: the sheet says so, and nothing goes.
        studio.actions.plan(steps[0].step)
        let activate = try #require(writes.current)
        #expect(activate.state == .signIn)
        activate.confirm()
        activate.cancel()

        // On the wire: the draft, the preview, the change. Each once; no activation.
        let sent = try JSONDecoder().decode(Writes.self, from: Data(try await stub.send(#"{"writes":true}"#).utf8)).writes
        #expect(sent.map { "\($0.method) \($0.path)" } == ["POST /v1/pow/cc-app/plans", "PUT /v1/pow/cc-app/plans/P-2", "PUT /v1/pow/cc-app/plans/P-2"])
        #expect(sent.first?.body?.contains(#""state":"draft""#) == true)
        #expect(sent[1].body?.contains(#""preview":true"#) == true)
        #expect(sent[2].body?.contains(#""preview":true"#) == false)
        #expect(sent[2].body?.contains(#""base_rev":1"#) == true)
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func aPersonsStepTheAppThinksSignedInIsStillNotSentWithTheMachineKey() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        // Without a person's session from CC-37's sign-in, the core says so of a person's write,
        // and sends nothing with the machine key, whatever the app believes.
        let answer = try await supervisor.sendWrite(.plan(board: board.description, .activate(PlanActivate(plan: "P-1", baseRev: 1))))
        #expect(answer.status == .failed)
        #expect(answer.sent == false)
        #expect(answer.message?.contains("not signed in") == true)
        let sent = try JSONDecoder().decode(Writes.self, from: Data(try await stub.send(#"{"writes":true}"#).utf8)).writes
        #expect(sent.isEmpty)
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func signedInTheDraftsActivationGoesOnceWithThePersonsSessionInTheirName() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let store = SessionMemory()
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] }, sessions: { try SessionHandOver.credentials(from: store) })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }
        // A draft, made with the machine key.
        let made = try await supervisor.sendWrite(.plan(board: board.description, .create(PlanCreate(markdown: "# A draft\n\n## One\n- An item\n"))))
        let draft = try #require(made.plan)

        let holder = Desk()
        let link = StudioLink(
            reader: BoardViewPoller(core: supervisor, interval: .milliseconds(200), followInterval: .milliseconds(200)),
            handOvers: supervisor.handOvers)
        let studio = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(open: { _ in }, showPairing: {}, setAppearance: { _ in }, plan: { holder.desk?.perform($0) }),
            state: StudioState(paired: [board], core: .running(version: "0.1.0")))
        link.feed(studio)
        await link.events.opened()
        let writes = WriteLink.desk(core: supervisor, studio: studio, authenticator: Authenticator())
        holder.desk = PlanLink.desk(core: supervisor, writes: writes, studio: studio)

        // Signed in as owner@example.com, an owner of pow: the page's note goes.
        studio.open(.plan(board, draft))
        try await until { studio.screen.page?.plan?.steps.first?.text == "Activate…" }
        #expect(studio.screen.page?.plan?.note != nil)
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
        try await until { studio.screen.page?.plan?.note == nil }

        // Activate: the sheet names the person, Touch ID's stand-in passes, and the board takes it.
        let step = try #require(studio.screen.page?.plan?.steps.first)
        studio.actions.plan(step.step)
        let activate = try #require(writes.current)
        #expect(activate.write.decider == .person(email: "owner@example.com", ownsOrganization: true))
        #expect(activate.screen.facts.first { $0.label == "Recorded as" }?.value == "owner@example.com, signed in on this Mac: you, with your own session, never this Mac's key")
        activate.confirm()
        try await until { activate.state.isOver }
        guard case .done(_, let activated) = activate.state else {
            Issue.record("not done: \(activate.state)")
            return
        }
        #expect(activated?.plan == draft)
        activate.cancel()
        try await until { studio.state.read(.plan(board, draft))?.plan?.state == .active }

        // On the wire: the draft, then one activation, against the revision the page read.
        let sent = try JSONDecoder().decode(Writes.self, from: Data(try await stub.send(#"{"writes":true}"#).utf8)).writes
        #expect(sent.filter { !$0.path.hasPrefix("/v1/auth/") }.map { "\($0.method) \($0.path)" } == [
            "POST /v1/pow/cc-app/plans", "POST /v1/pow/cc-app/plans/\(draft)/activate",
        ])
        #expect(sent.first { $0.path.hasSuffix("/activate") }?.body == #"{"base_rev":1}"#)
    }
}
