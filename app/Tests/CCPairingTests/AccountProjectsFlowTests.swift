import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The Account window's projects (CC-75), on a core that answers what the test says: who the
/// person is, asked for while the window shows and no longer once it closes; their projects and
/// roles kept in the store and the Studio when the board says they changed; and the form of a
/// new project or repository, whose write goes to the Studio's desk and waits for its sheet.
@MainActor
@Suite struct AccountProjectsFlowTests {
    typealias Core = AccountFlowTests.Core
    static let base = AccountFlowTests.base
    static let token = AccountFlowTests.token

    static func project(_ id: String, name: String? = nil, owner: Bool, repos: [String]) -> AccountRead.Project {
        AccountRead.Project(
            id: id, name: name ?? id, role: owner ? .owner : .member,
            repos: BoardView.Rows(rows: repos.map { AccountRead.Repo(id: $0, name: $0) }))
    }

    /// The board's answer: pow, which the person owns, and Acme, where they are a member.
    static let read = AccountRead.Answer(
        status: .read, email: "owner@example.com",
        projects: BoardView.Rows(rows: [project("pow", owner: true, repos: ["cc-app", "commitcycle"]), project("acme", name: "Acme", owner: false, repos: ["web"])]),
        readAt: "2026-12-12T09:59:20.000Z")

    func studio(paired: [BoardName] = []) -> StudioModel {
        StudioModel(
            links: StudioLinks(base: Self.base)!, appearance: AppearanceStore(holding: .system), actions: .none,
            state: StudioState(paired: paired, core: .running(version: "0.1.0")))
    }

    /// Waits until the core was asked who the person is `count` times, for at most the wait
    /// limit: the core's count is the actor's, read in turn.
    func reads(_ core: Core, atLeast count: Int, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + waitLimit
        while await core.accountReads < count {
            try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// A flow with the person of the fixtures kept from an earlier launch, signed in at once.
    func signedIn(_ core: Core, store: SessionMemory = SessionMemory(), studio: StudioModel? = nil, every: Duration = .seconds(3600)) throws
        -> AccountFlow
    {
        try store.save(WriteFixtures.person, session: Self.token)
        return AccountFlow(
            core: core, store: store, base: Self.base, studio: studio, clock: { StudioFixtures.now }, locale: StudioFixtures.locale,
            timeZone: StudioFixtures.timeZone, pollEvery: every)
    }

    // MARK: - Asked for while the window shows

    @Test func theWindowAsksWhoThePersonIsAsItOpensAndMarksTheBoardsThisMacIsPairedWith() async throws {
        let core = Core()
        await core.queue(lists: [AccountFlowTests.listed])
        await core.queue(reads: [Self.read])
        // The flow holds the Studio weakly, as the app's does: the test keeps it.
        let studio = studio(paired: [StudioFixtures.ccApp])
        let flow = try signedIn(core, studio: studio)
        // Nothing is asked before the window opens.
        #expect(await core.accountReads == 0)
        #expect(flow.screen.projects?.status?.text == "Reading your projects at dash.commitcycle.com…")
        flow.shown()
        try await until { flow.screen.projects?.rows.count == 2 }
        let part = try #require(flow.screen.projects)
        #expect(part.title == "Your projects")
        #expect(part.lede == "Each project is the first half of its boards' addresses. Read from dash.commitcycle.com 40\(StudioPresenter.noBreak)s ago.")
        #expect(part.rows.map(\.title) == ["pow", "Acme"])
        #expect(part.rows.map(\.chip.text) == ["Owner", "Member"])
        #expect(part.rows[0].repos.map(\.title) == ["pow/cc-app", "pow/commitcycle"])
        #expect(part.rows[0].repos.map { $0.chip?.text } == ["Paired", nil])
        #expect(part.buttons.map(\.text) == ["New project…", "Read again"])
        #expect(await core.accountReads == 1)
        // Read again asks once more.
        flow.perform(.readProjects)
        try await reads(core, atLeast: 2)
    }

    @Test func theWindowAsksAgainWhileItShowsAndNoMoreOnceItCloses() async throws {
        let core = Core()
        await core.queue(lists: [AccountFlowTests.listed])
        await core.queue(reads: [Self.read])
        let flow = try signedIn(core, every: .milliseconds(20))
        flow.shown()
        try await reads(core, atLeast: 3)
        flow.hidden()
        let closed = await core.accountReads
        try await Task.sleep(for: .milliseconds(200))
        // A read already on its way as it closed may still land; none starts after.
        #expect(await core.accountReads <= closed + 1)
        // Open again: asked again at once.
        let again = await core.accountReads
        flow.shown()
        try await reads(core, atLeast: again + 1)
        flow.hidden()
    }

    @Test func signedOutNothingIsAskedAndNoProjectsShow() async throws {
        let core = Core()
        await core.queue(reads: [Self.read])
        let flow = AccountFlow(
            core: core, store: SessionMemory(), base: Self.base, studio: nil, clock: { StudioFixtures.now }, locale: StudioFixtures.locale,
            timeZone: StudioFixtures.timeZone, pollEvery: .milliseconds(20))
        flow.shown()
        try await Task.sleep(for: .milliseconds(100))
        #expect(await core.accountReads == 0)
        #expect(flow.screen.projects == nil)
        #expect(flow.screen.lede.hasPrefix("You are not signed in on this Mac: CC shows none of your projects"))
        flow.hidden()
    }

    @Test func aReadThatFailedSaysSoInTheWordsItCameWith() async throws {
        let core = Core()
        await core.queue(lists: [AccountFlowTests.listed])
        await core.queue(reads: [AccountRead.Answer(status: .refused, http: 403, message: "Not for you.")])
        let flow = try signedIn(core)
        flow.shown()
        try await until { flow.screen.projects?.status?.detail == "Not for you." }
        #expect(flow.screen.projects?.status?.text == "dash.commitcycle.com did not list your projects, in its words:")
        #expect(flow.screen.projects?.buttons.map(\.text) == ["Read again"])
    }

    @Test func aSessionTheBoardNoLongerTakesSignsThisMacOut() async throws {
        let core = Core()
        let store = SessionMemory()
        let studio = studio()
        await core.queue(lists: [AccountFlowTests.listed])
        await core.queue(reads: [
            AccountRead.Answer(
                status: .signedOut,
                message: "dash.commitcycle.com no longer takes this Mac's session: it was revoked, or it expired. It said: Sign in first.")
        ])
        let flow = try signedIn(core, store: store, studio: studio)
        flow.shown()
        try await until { if case .signedOut = flow.phase { true } else { false } }
        #expect(try store.people().isEmpty && studio.state.signedIn == nil)
        #expect(flow.screen.projects == nil)
        flow.hidden()
    }

    // MARK: - Who the person is, kept

    @Test func aProjectTheBoardNowListsIsKeptInTheStoreAndTheStudioWithTheSameSession() async throws {
        let core = Core()
        let store = SessionMemory()
        let studio = studio()
        await core.queue(lists: [AccountFlowTests.listed])
        var read = Self.read
        read.projects?.rows.append(Self.project("acme-labs", name: "Acme Labs", owner: true, repos: []))
        await core.queue(reads: [read])
        let flow = try signedIn(core, store: store, studio: studio, every: .milliseconds(20))
        flow.shown()
        try await until { studio.state.signedIn?.memberships.count == 3 }
        let memberships = [
            SignedInPerson.Membership(organization: "pow", isOwner: true), SignedInPerson.Membership(organization: "acme", isOwner: false),
            SignedInPerson.Membership(organization: "acme-labs", isOwner: true),
        ]
        #expect(studio.state.signedIn?.memberships == memberships)
        #expect(flow.person?.memberships == memberships)
        #expect(try store.people().first?.memberships == memberships)
        #expect(try store.session(base: Self.base) == Self.token)
        #expect(flow.screen.facts.first { $0.label == "Organizations" }?.value.contains("acme-labs") == true)
        flow.hidden()
    }

    @Test func aStoreThatCannotKeepThemSaysSoAndTheStudioDecidesByThemAllTheSame() async throws {
        let core = Core()
        let store = SessionMemory()
        let studio = studio()
        await core.queue(lists: [AccountFlowTests.listed])
        var read = Self.read
        read.projects?.rows.removeLast()
        await core.queue(reads: [read])
        let flow = try signedIn(core, store: store, studio: studio, every: .milliseconds(20))
        store.failure = AccountFlowTests.KeychainRefused()
        flow.shown()
        try await until { studio.state.signedIn?.memberships.count == 1 }
        #expect(flow.screen.projects?.status?.text == "CC could not keep your projects in the Keychain: it reads them again each time this window opens.")
        #expect(try store.people().first?.memberships.count == 2)
        flow.hidden()
    }

    // MARK: - A new project or repository

    /// The desk's stand-in: it takes each proposal, or refuses while `busy`, and keeps the sheet's close.
    final class Desk {
        var proposed: [ProposedWrite] = []
        var closed: [@MainActor (WriteOutcome?) -> Void] = []
        var busy = false

        @MainActor func propose(_ write: ProposedWrite, _ closed: @escaping @MainActor (WriteOutcome?) -> Void) -> Bool {
            guard !busy else { return false }
            proposed.append(write)
            self.closed.append(closed)
            return true
        }
    }

    func listed(_ core: Core, desk: Desk, every: Duration = .seconds(3600)) async throws -> AccountFlow {
        await core.queue(lists: [AccountFlowTests.listed])
        await core.queue(reads: [Self.read])
        let flow = try signedIn(core, every: every)
        flow.propose = { write, closed in desk.propose(write, closed) }
        flow.shown()
        try await until { flow.screen.projects?.rows.count == 2 }
        return flow
    }

    @Test func aNewProjectIsProposedOnceItsNamesMakeABoardAndTheFormWaitsForItsSheet() async throws {
        let core = Core()
        let desk = Desk()
        let flow = try await listed(core, desk: desk)
        flow.perform(.newProject)
        var part = try #require(flow.screen.projects)
        #expect(part.title == "New project" && part.rows.isEmpty)
        #expect(part.fields.map(\.label) == ["Project", "First repository"])
        #expect(part.buttons.map(\.text) == ["Make the project…", "Cancel"] && part.buttons[0].isEnabled == false)
        // Typed: the hints say the address and the board, and the button proposes it.
        flow.perform(.setProjectName("Acme Labs"))
        flow.perform(.setRepository("Web"))
        part = try #require(flow.screen.projects)
        #expect(part.fields.map(\.hint) == ["Its address will be acme-labs, or acme-labs-2 if another project has it.", "Its board will be acme-labs/web."])
        #expect(part.buttons[0].isEnabled)
        flow.perform(.proposeProject)
        #expect(desk.proposed.count == 1)
        let write = try #require(desk.proposed.first)
        #expect(write.board == BoardName(tenant: "acme-labs", repo: "web"))
        #expect(write.call == .accountWrite(AccountWrite.Params(base: Self.base, action: .projectCreate, fields: .init(name: "Acme Labs"))))
        #expect(write.decider == .person(email: "owner@example.com", ownsOrganization: false))
        part = try #require(flow.screen.projects)
        #expect(part.status?.text == "Waiting for you in CC's window: confirm it there, or cancel it.")
        #expect(part.buttons.allSatisfy { !$0.isEnabled } && part.fields.allSatisfy { !$0.isEnabled })
        // Typing, a second press and Cancel do nothing while the sheet is open.
        flow.perform(.setProjectName("Other"))
        flow.perform(.proposeProject)
        flow.perform(.closeForm)
        #expect(desk.proposed.count == 1 && flow.screen.projects?.fields.first?.value == "Acme Labs")

        // Cancelled in the sheet: the form as it was typed.
        desk.closed[0](nil)
        part = try #require(flow.screen.projects)
        #expect(part.status == nil && part.buttons[0].isEnabled && part.fields.first?.value == "Acme Labs")

        // Refused: the board's words, on the form.
        flow.perform(.proposeProject)
        desk.closed[1](.refused(http: 429, message: "That is a lot of projects at once. Wait a minute."))
        part = try #require(flow.screen.projects)
        #expect(part.status?.text == "dash.commitcycle.com refused it, in its words:")
        #expect(part.status?.detail == "That is a lot of projects at once. Wait a minute." && part.status?.tone == .danger)

        // Done: the list again, read at once.
        let before = await core.accountReads
        flow.perform(.proposeProject)
        var made = WriteMade()
        made.project = .project(id: "acme-labs", name: "Acme Labs")
        desk.closed[2](.done(recordedBy: nil, made: made))
        #expect(flow.projects.form == nil)
        try await reads(core, atLeast: before + 1)
        #expect(desk.proposed.count == 3)
    }

    @Test func aRepositoryIsAddedToTheProjectItsRowNamesAndOneTheListHoldsIsNotProposed() async throws {
        let core = Core()
        let desk = Desk()
        let flow = try await listed(core, desk: desk)
        flow.perform(.newRepository(project: "acme"))
        var part = try #require(flow.screen.projects)
        #expect(part.title == "Add a repository to Acme")
        // The list says acme has web already: the board would refuse it, so CC proposes nothing.
        flow.perform(.setRepository("Web"))
        part = try #require(flow.screen.projects)
        #expect(part.fields.first?.hint == "acme has a repository called web already." && part.fields.first?.isWrong == true)
        flow.perform(.proposeProject)
        #expect(desk.proposed.isEmpty)
        flow.perform(.setRepository("Docs site"))
        #expect(flow.screen.projects?.fields.first?.hint == "Its board will be acme/docs-site.")
        flow.perform(.proposeProject)
        let write = try #require(desk.proposed.first)
        #expect(write.call == .accountWrite(AccountWrite.Params(base: Self.base, action: .projectRepo, fields: .init(project: "acme", repo: "Docs site"))))
        #expect(write.board == BoardName(tenant: "acme", repo: "docs-site"))
        // No answer the app can read: it says so, and reads the list again, which shows whether it did.
        let before = await core.accountReads
        desk.closed[0](.failed(message: "The board may have added the repository.", sent: true))
        part = try #require(flow.screen.projects)
        #expect(part.status?.tone == .warning && part.status?.detail == "The board may have added the repository.")
        try await reads(core, atLeast: before + 1)
        // Cancel closes the form: the list again.
        flow.perform(.closeForm)
        #expect(flow.screen.projects?.rows.count == 2)
    }

    @Test func whileAnotherSheetIsOpenTheFormSaysSoAndProposesNothing() async throws {
        let core = Core()
        let desk = Desk()
        desk.busy = true
        let flow = try await listed(core, desk: desk)
        flow.perform(.newProject)
        flow.perform(.setProjectName("Acme Labs"))
        flow.perform(.setRepository("Web"))
        flow.perform(.proposeProject)
        let part = try #require(flow.screen.projects)
        #expect(part.status?.text == "Another decision is open in CC's window: finish it, then try again.")
        #expect(part.buttons[0].isEnabled && desk.proposed.isEmpty)
    }

    @Test func anAddressOfTheBoardsOwnIsNeverProposed() async throws {
        let core = Core()
        let desk = Desk()
        let flow = try await listed(core, desk: desk)
        flow.perform(.newProject)
        flow.perform(.setProjectName("Me"))
        flow.perform(.setRepository("web"))
        let part = try #require(flow.screen.projects)
        #expect(part.fields.first?.hint == "“me” is an address of the board's own: CC reads no board under it. Choose another name.")
        #expect(part.fields.first?.isWrong == true && part.buttons[0].isEnabled == false)
        flow.perform(.proposeProject)
        #expect(desk.proposed.isEmpty)
    }
}
