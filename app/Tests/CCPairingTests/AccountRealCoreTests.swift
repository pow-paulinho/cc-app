import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// Who the person is, and a new project then its repository, end to end (CC-75): signed in on
/// the stub board, the Account window asks the real core who the person is while it shows, and
/// lists their projects with the boards this Mac is paired with marked; a new project goes
/// through the Studio's sheet and Touch ID's stand-in as the person, once, then the repository
/// the sheet offers, then the offer to pair, which only opens the pairing. The board's refusal
/// comes back in its words. In WriteRealCoreTests' suite: the tests start processes, so they
/// run on their own.
extension WriteRealCoreTests {
    struct Projects: Decodable {
        struct Project: Decodable, Equatable {
            let id: String
            let name: String
            let repos: [String]
        }

        let projects: [Project]
    }

    @Test(.enabled(if: canRun, "set CC_CORE_BIN to the compiled core, and CC_STUB_BOARD_BIN to the stub board"))
    func signedInTheWindowListsTheProjectsAndANewProjectThenItsRepositoryAreMadeAsThePerson() async throws {
        let stub = try await StubBoard.start()
        defer { stub.stop() }
        let credential = stub.credential
        let store = SessionMemory()
        let supervisor = CoreSupervisor(
            executable: try #require(Fixtures.realCore), policy: CoreSupervisor.Policy(startTimeout: .seconds(20)),
            boards: { [credential] }, sessions: { try SessionHandOver.credentials(from: store) })
        await supervisor.start()
        defer { _ = supervisor.stopAndWait(timeout: .seconds(1)) }

        let studio = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system), actions: .none,
            state: StudioState(paired: [board], core: .running(version: "0.1.0")))
        let desk = WriteLink.desk(core: supervisor, studio: studio, authenticator: Authenticator(answer: .passed))
        var paired: [BoardName] = []
        desk.onPair = { paired.append($0) }
        let account = AccountFlow(core: supervisor, store: store, base: stub.base, studio: studio, pollEvery: .milliseconds(200))
        account.propose = { write, closed in desk.propose(write, closed: closed) != nil }

        // Signed out, the window shows no projects, and nothing is read.
        account.shown()
        #expect(account.screen.projects == nil)

        // Sign in: the address, then the code the board mailed.
        account.perform(.setEmail("owner@example.com"))
        account.perform(.sendCode)
        try await until { if case .codeSent = account.phase { true } else { false } }
        struct Mail: Decodable { let code: String? }
        let mailed = try #require(
            try JSONDecoder().decode(Mail.self, from: Data(try await stub.send(#"{"code":{"email":"owner@example.com"}}"#).utf8)).code)
        account.perform(.setCode(mailed))
        account.perform(.verify)
        try await until { if case .signedIn(_, .listed, _) = account.phase { true } else { false } }
        let token = try store.session(base: stub.base)

        // While the window shows: the person's projects, read with their session.
        try await until { account.screen.projects?.rows.isEmpty == false }
        let listed = try #require(account.screen.projects)
        #expect(listed.rows.map(\.title) == ["pow"] && listed.rows.first?.chip.text == "Owner")
        #expect(listed.rows.first?.repos.first { $0.title == board.description }?.chip?.text == "Paired")

        // A new project, through the sheet, as the person.
        account.perform(.newProject)
        account.perform(.setProjectName("Acme Labs"))
        account.perform(.setRepository("Web"))
        account.perform(.proposeProject)
        let first = try #require(desk.current)
        #expect(first.screen.title == "Make the project Acme Labs?")
        first.confirm()
        try await until { first.state.isOver }
        #expect(first.screen.status?.text == "\(URL(string: stub.base)?.host ?? "") made the project Acme Labs, at acme-labs.")
        #expect(first.screen.offer?.text == "Add Web to acme-labs…")
        first.takeOffer()
        // The form closed with the sheet, and the list is read again.
        #expect(account.projects.form == nil)

        // The repository the sheet offered, through a sheet of its own.
        let second = try #require(desk.current)
        #expect(second !== first && second.screen.title == "Add Web to Acme Labs?")
        second.confirm()
        try await until { second.state.isOver }
        let made = BoardName(tenant: "acme-labs", repo: "web")!
        #expect(second.screen.offer?.action == .pair(made))
        // Nothing pairs on its own: the offer, taken, opens the pairing, and nothing else.
        #expect(paired.isEmpty)
        second.takeOffer()
        #expect(paired == [made] && desk.current == nil)
        #expect(studio.state.paired == [board])

        // The board holds both, and the window lists them once the core reads the board again.
        let held = try JSONDecoder().decode(Projects.self, from: Data(try await stub.send(#"{"projects":true}"#).utf8)).projects
        #expect(held.last == Projects.Project(id: "acme-labs", name: "Acme Labs", repos: ["web"]))
        try await until { account.screen.projects?.rows.last?.repos.map(\.title) == ["acme-labs/web"] }
        #expect(account.screen.projects?.rows.map(\.title) == ["pow", "Acme Labs"])
        // Who the person is now: an owner of acme-labs too, in the Studio and in the store.
        try await until { studio.state.signedIn?.memberships.contains(.init(organization: "acme-labs", isOwner: true)) == true }
        #expect(try store.people().first?.memberships.map(\.organization) == ["pow", "acme-labs"])

        // A repository the project has already: the board's refusal, in its words, on the form.
        account.perform(.newRepository(project: "acme-labs"))
        account.perform(.setRepository("Docs"))
        try await stub.next("POST", "/v1/projects/acme-labs/repos", status: 409, body: #"{"ok":false,"failures":[{"field":"repo","message":"This project already has a repository called \"docs\"."}]}"#)
        account.perform(.proposeProject)
        let third = try #require(desk.current)
        third.confirm()
        try await until { third.state.isOver }
        #expect(third.state == .refused(http: 409, message: "This project already has a repository called \"docs\"."))
        third.cancel()
        #expect(account.screen.projects?.status?.detail == "This project already has a repository called \"docs\".")

        // Each write was sent once, with the names as typed, and nothing carried the session.
        let writes = try JSONDecoder().decode(Writes.self, from: Data(try await stub.send(#"{"writes":true}"#).utf8)).writes
        #expect(writes.filter { $0.path.hasPrefix("/v1/projects") } == [
            Writes.Write(method: "POST", path: "/v1/projects", body: #"{"name":"Acme Labs"}"#),
            Writes.Write(method: "POST", path: "/v1/projects/acme-labs/repos", body: #"{"repo":"Web","name":"Web"}"#),
            Writes.Write(method: "POST", path: "/v1/projects/acme-labs/repos", body: #"{"repo":"Docs","name":"Docs"}"#),
        ])
        #expect(writes.allSatisfy { !($0.body ?? "").contains(token) })
        account.hidden()
    }
}
