import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// Who the person is and their projects in the Account window, and a new project or a
/// repository, each confirmed in the Studio's sheet as the person signed in (CC-75): the words
/// are the presenters', the addresses the board's, and the next step the person's to take.
@Suite @MainActor struct AccountProjectsTests {
    typealias Authenticator = WriteConfirmationTests.Authenticator

    let context = AccountFixtures.context
    let person = WriteFixtures.person
    let base = StudioFixtures.base

    func screen(_ name: String) throws -> AccountScreen {
        try #require(AccountFixtures.state(named: name)).screen
    }

    // MARK: - The board's addresses

    @Test func anAddressIsMadeFromANameAsTheBoardMakesIt() {
        // pow/commitcycle apps/api/src/identity.ts, slugify.
        #expect(ProjectWrite.address("Acme Labs") == "acme-labs")
        #expect(ProjectWrite.address("  --Café Über__2026--  ") == "cafe-uber-2026")
        // A letter with no decomposition is not a letter of the address.
        #expect(ProjectWrite.address("Ünïcødé") == "unic-de")
        #expect(ProjectWrite.address("!!") == "" && ProjectWrite.address("") == "")
        #expect(ProjectWrite.address(String(repeating: "a", count: 50)) == String(repeating: "a", count: 40))
        // Cut after the dashes are trimmed, as the board cuts it.
        #expect(ProjectWrite.address(String(repeating: "a", count: 39) + " b") == String(repeating: "a", count: 39) + "-")
        #expect(ProjectWrite.board(project: "acme-labs", repo: "Web") == BoardName(tenant: "acme-labs", repo: "web"))
        #expect(ProjectWrite.board(project: "me", repo: "web") == nil && ProjectWrite.board(project: "acme", repo: "!!") == nil)
    }

    @Test func aNameCCDoesNotProposeSaysWhy() {
        #expect(ProjectWrite.problem("", isRepository: false) == nil && ProjectWrite.problem("Acme", isRepository: false) == nil)
        #expect(ProjectWrite.problem("!!", isRepository: false) == "That name has no letters or digits in it, so there is no address to make from it.")
        #expect(ProjectWrite.problem(String(repeating: "a", count: 201), isRepository: true) == "A repository's name has 200 characters at most.")
        for reserved in BoardName.reservedTenants {
            #expect(
                ProjectWrite.problem(reserved.uppercased(), isRepository: false)
                    == "“\(reserved)” is an address of the board's own: CC reads no board under it. Choose another name.")
            // A repository may be called so: it is the second half of the address.
            #expect(ProjectWrite.problem(reserved, isRepository: true) == nil)
        }
    }

    @Test func aWriteIsProposedAsThePersonSignedInWithTheNamesTrimmedAsTheBoardTrimsThem() throws {
        let create = try #require(ProposedWrite.newProject(name: "  Acme Labs ", repo: " Web ", base: base, as: person))
        #expect(create.board == BoardName(tenant: "acme-labs", repo: "web"))
        #expect(create.call == .accountWrite(.create(base: base, name: "Acme Labs")))
        #expect(create.params == nil && create.cycleRun == nil)
        #expect(create.decider == .person(email: "owner@example.com", ownsOrganization: false) && create.canConfirm)
        #expect(create.authenticationReason == "make the project Acme Labs at dash.commitcycle.com as owner@example.com")
        let repo = try #require(ProposedWrite.newRepository(project: "acme", projectName: "Acme", repo: " Docs site ", base: base, as: person))
        #expect(repo.call == .accountWrite(.repo(base: base, project: "acme", repo: "Docs site")))
        #expect(repo.authenticationReason == "add the repository Docs site to acme at dash.commitcycle.com as owner@example.com")
        // Never as the paired Mac: its key is a machine's, and a project is a person's.
        var asMac = repo
        asMac.decider = .pairedMac
        #expect(!asMac.canConfirm)
        // Nothing CC would not propose.
        #expect(ProposedWrite.newProject(name: "Me", repo: "web", base: base, as: person) == nil)
        #expect(ProposedWrite.newProject(name: "Acme", repo: "", base: base, as: person) == nil)
        #expect(ProposedWrite.newProject(name: "", repo: "web", base: base, as: person) == nil)
        #expect(ProposedWrite.newRepository(project: "me", projectName: "Me", repo: "web", base: base, as: person) == nil)
        #expect(ProposedWrite.newRepository(project: "acme", projectName: "Acme", repo: "--", base: base, as: person) == nil)
    }

    // MARK: - The window

    @Test func theProjectsShowEachRoleAndRepositoryWithTheBoardsThisMacIsPairedWithMarked() throws {
        let part = try #require(try screen("projects").projects)
        #expect(part.title == "Your projects")
        #expect(part.lede == "Each project is the first half of its boards' addresses. Read from dash.commitcycle.com 40\(StudioPresenter.noBreak)s ago.")
        #expect(part.rows.map(\.title) == ["pow", "Acme"])
        #expect(part.rows.map(\.chip) == [Chip(text: "Owner", tone: .primary), Chip(text: "Member", tone: .neutral)])
        #expect(part.rows[0].repos.map(\.title) == ["pow/commitcycle", "pow/cc-app"])
        #expect(part.rows[0].repos.allSatisfy { $0.chip?.text == "Paired" })
        #expect(part.rows[1].repos.map(\.title) == ["acme/web"] && part.rows[1].repos[0].chip == nil)
        #expect(part.rows[1].repos[0].detail == "Web")
        #expect(part.rows[1].repos[0].voiceOver == "acme/web. Web. Not paired with this Mac")
        #expect(part.rows[1].lines == ["Its address: acme"])
        #expect(part.rows[0].voiceOver == "pow. You are its owner. 2 repositories")
        #expect(part.rows.map { $0.add?.text } == ["Add a repository…", "Add a repository…"])
        #expect(part.rows[1].add?.action == .newRepository(project: "acme"))
        #expect(part.buttons.map(\.text) == ["New project…", "Read again"] && part.buttons.map(\.action) == [.newProject, .readProjects])
        #expect(part.status == nil && part.fields.isEmpty)
        // The sessions still show under them.
        #expect(try screen("projects").sessions?.rows.count == 3)
    }

    @Test func readingFailedEmptyAndCutListsSayWhatTheyAre() throws {
        let reading = try #require(try screen("reading-projects").projects)
        #expect(reading.status == WriteSheetStatus(tone: .busy, text: "Reading your projects at dash.commitcycle.com…", detail: nil))
        #expect(reading.rows.isEmpty && reading.buttons.isEmpty)
        let failed = try #require(try screen("projects-failed").projects)
        #expect(failed.status?.tone == .danger && failed.status?.text == "CC could not read your projects.")
        #expect(failed.buttons.map(\.text) == ["Read again"])
        let empty = AccountPresenter.projectsPart(AccountProjects(projects: []), paired: [], host: "dash.commitcycle.com", context: context)
        #expect(empty.status?.text == "You belong to no project yet." && empty.buttons.map(\.text) == ["New project…", "Read again"])
        let cut = AccountPresenter.projectsPart(
            AccountProjects(projects: AccountFixtures.projects, leftOut: 3), paired: [], host: "dash.commitcycle.com", context: context)
        #expect(cut.status?.text == "dash.commitcycle.com lists 5 projects of yours: CC shows the first 2.")
        // A project with no repository, more than CC shows, and an address CC reads no board under.
        let row = AccountPresenter.row(
            AccountRead.Project(id: "me", name: "Me", role: .owner, repos: BoardView.Rows(rows: [], leftOut: 0)), paired: [])
        #expect(row.lines == ["Its address: me", "No repository yet, so no board.", "CC reads no board under me: it is an address of the board's own."])
        #expect(row.add == nil)
        let many = AccountPresenter.row(
            AccountRead.Project(id: "pow", name: "pow", role: .member, repos: BoardView.Rows(rows: [AccountRead.Repo(id: "a", name: "a")], leftOut: 4)),
            paired: [])
        #expect(many.lines == ["And 4 more repositories than CC shows here."] && many.voiceOver.hasSuffix("5 repositories"))
    }

    @Test func theFormSaysTheAddressAndTheBoardItsNamesMakeAndWhatIsWrongWithThem() throws {
        let new = try #require(try screen("new-project").projects)
        #expect(new.title == "New project" && new.rows.isEmpty)
        #expect(new.lede.hasPrefix("You own the projects you make."))
        #expect(new.fields.map(\.kind) == [.projectName, .repository])
        #expect(new.fields.map(\.value) == ["Acme Labs", "Web"])
        #expect(new.fields.map(\.hint) == ["Its address will be acme-labs, or acme-labs-2 if another project has it.", "Its board will be acme-labs/web."])
        #expect(new.fields.allSatisfy { !$0.isWrong && $0.isEnabled })
        #expect(new.buttons.map(\.text) == ["Make the project…", "Cancel"] && new.buttons.map(\.isEnabled) == [true, true])
        #expect(new.buttons[0].role == .primary && new.buttons[0].action == .proposeProject)

        let wrong = try #require(try screen("new-project-wrong").projects)
        #expect(wrong.fields.map(\.isWrong) == [true, true])
        #expect(wrong.fields[0].hint == "“me” is an address of the board's own: CC reads no board under it. Choose another name.")
        #expect(wrong.fields[1].hint == "That name has no letters or digits in it, so there is no address to make from it.")
        #expect(!wrong.buttons[0].isEnabled)

        let proposed = try #require(try screen("new-project-proposed").projects)
        #expect(proposed.status?.text == "Waiting for you in CC's window: confirm it there, or cancel it.")
        #expect(proposed.status?.detail == "Nothing is sent to dash.commitcycle.com before you confirm it.")
        #expect(proposed.fields.allSatisfy { !$0.isEnabled } && proposed.buttons.allSatisfy { !$0.isEnabled })

        let repo = try #require(try screen("new-repository").projects)
        #expect(repo.title == "Add a repository to pow")
        #expect(repo.fields.map(\.label) == ["Repository"] && repo.fields[0].hint == "Its board will be pow/docs-site.")
        #expect(repo.buttons.map(\.text) == ["Add the repository…", "Cancel"])

        let refused = try #require(try screen("new-repository-refused").projects)
        #expect(refused.status?.text == "dash.commitcycle.com refused it, in its words:")
        #expect(refused.status?.detail == AccountFixtures.repoTaken && refused.status?.tone == .danger)

        // Empty, nothing is wrong yet, and nothing is proposed.
        let empty = AccountPresenter.formPart(AccountForm(kind: .newProject), projects: [], host: "dash.commitcycle.com")
        #expect(empty.fields.map(\.isWrong) == [false, false] && !empty.buttons[0].isEnabled)
        #expect(empty.fields.map(\.hint) == ["The board makes its address from the name.", "A board lives at project/repository."])
    }

    @Test func theFormsButtonWorksExactlyWhenTheFormHasAWriteToPropose() {
        let names = ["", "  ", "Acme Labs", "Me", "!!", "web", String(repeating: "x", count: 201), "Café"]
        for name in names {
            for repo in names {
                for kind in [AccountForm.Kind.newProject, .newRepository(project: "acme", name: "Acme"), .newRepository(project: "me", name: "Me")] {
                    let form = AccountForm(kind: kind, name: name, repo: repo)
                    let part = AccountPresenter.formPart(form, projects: AccountFixtures.projects, host: "dash.commitcycle.com")
                    let write = form.write(base: base, as: person, projects: AccountFixtures.projects)
                    #expect(part.buttons[0].isEnabled == (write != nil), "\(kind) \(name) \(repo)")
                }
            }
        }
    }

    @Test func everyProjectsStateHasButtonsVoiceOverCanSay() {
        for state in AccountFixtures.all {
            guard let part = state.screen.projects else { continue }
            for button in part.buttons + part.rows.compactMap(\.add) {
                #expect(!button.voiceOver.isEmpty, "\(state.name): \(button.text)")
            }
            for field in part.fields {
                #expect(!field.voiceOver.isEmpty && !field.label.isEmpty, "\(state.name)")
            }
        }
    }

    @Test func theLedesSayTrulyWhatTheSessionDoesAsThePerson() throws {
        let signedOut = try screen("email")
        #expect(signedOut.lede.hasPrefix("You are not signed in on this Mac: CC shows none of your projects, and decides as the paired Mac."))
        let signedIn = try screen("signed-in")
        #expect(signedIn.lede.hasPrefix("With this Mac's session, CC does as owner@example.com only what you confirm behind Touch ID or your Mac's password:"))
        for write in [
            "deciding access requests", "checking criteria and closing as a reviewer", "a plan's steps for a person",
            // CC-74
            "amending a started task's ask", "a cancel the board takes only from a person",
            "an owner's settings, zone map, members and machines", "confirming pairing codes", "making invite tickets and connectors",
            "making projects and repositories",
        ] {
            #expect(signedIn.lede.contains(write), "\(write)")
        }
        #expect(signedIn.lede.contains("In this window, it revokes the sessions you choose, and signs out when you ask."))
        #expect(signedIn.lede.contains("CC reads who you are, your projects, your organizations' members, machines and plan, and your sessions"))
        #expect(signedIn.lede.hasSuffix("Nothing else is done as you."))
        #expect(!signedIn.lede.contains("console"))
    }

    // MARK: - Who the person is, kept

    @Test func thePersonIsReadAgainOnlyWhenTheBoardListsOtherProjectsAndListsThemAll() {
        #expect(person.reading(AccountFixtures.projects, leftOut: 0) == nil)
        var more = AccountFixtures.projects
        more.append(AccountRead.Project(id: "acme-labs", name: "Acme Labs", role: .owner, repos: BoardView.Rows(rows: [])))
        let read = person.reading(more, leftOut: 0)
        #expect(read?.memberships.map(\.organization) == ["pow", "acme", "acme-labs"])
        #expect(read?.memberships.last?.isOwner == true && read?.email == person.email && read?.signedInAt == person.signedInAt)
        // A list cut short says nothing of the projects it left out.
        #expect(person.reading(more, leftOut: 1) == nil)
    }

    @Test func theStoreKeepsThePersonWithTheSessionItHolds() throws {
        let store = SessionMemory()
        try store.save(person, session: "fixture_not_a_real_session_token_0123456789")
        var moved = person
        moved.memberships = [.init(organization: "acme-labs", isOwner: true)]
        try store.update(moved)
        #expect(try store.people() == [moved])
        #expect(try store.session(base: person.base) == "fixture_not_a_real_session_token_0123456789")
        // Nothing kept for the service: nothing to update.
        #expect(throws: (any Error).self) { try SessionMemory().update(moved) }
    }

    // MARK: - The sheet

    @Test func theSheetOfANewProjectSaysWhatItMakesAndThatItGoesAsThePerson() throws {
        let sheet = try #require(ProjectFixtures.sheets.first { $0.name == "project-create" }).screen
        #expect(sheet.title == "Make the project Acme Labs?" && sheet.confirm == "Make" && sheet.cancel == "Cancel")
        #expect(sheet.lede == "CC sends this to dash.commitcycle.com once, as you, after Touch ID or your Mac's password. Nothing is sent before.")
        #expect(sheet.facts.map(\.label) == ["Service", "Action", "Project", "Address", "Owner", "Then", "Sent as"])
        #expect(sheet.facts.map(\.value) == [
            "dash.commitcycle.com", "Make a new project", "Acme Labs",
            "acme-labs, which the board makes from the name: -2 goes after it when another project has it",
            "You: whoever makes a project owns it", "CC offers to add Web to it, which makes the board acme-labs/web: you confirm that too",
            "owner@example.com, signed in on this Mac, with your own session: never this Mac's key",
        ])
        #expect(sheet.canConfirm && sheet.offer == nil && sheet.status == nil)
        let repo = try #require(ProjectFixtures.sheets.first { $0.name == "project-repo" }).screen
        #expect(repo.title == "Add Web to Acme Labs?" && repo.confirm == "Add")
        #expect(repo.facts.map(\.label) == ["Service", "Action", "Project", "Repository", "Board", "Then", "Sent as"])
        #expect(repo.facts[2].value == "Acme Labs (acme-labs)" && repo.facts[4].value == "acme-labs/web: the project's address, then the repository's")
        #expect(repo.facts[5].value == "CC offers to pair this Mac with acme-labs/web: it is never paired on its own")
    }

    @Test func theBoardsAnswerIsShownInItsWordsAndTheNextStepIsOffered() throws {
        func sheet(_ name: String) throws -> WriteSheet {
            try #require(ProjectFixtures.sheets.first { $0.name == name }).screen
        }
        let refused = try sheet("project-create-refused")
        #expect(refused.status == WriteSheetStatus(tone: .danger, text: "dash.commitcycle.com refused it, in its words:", detail: ProjectFixtures.tooMany))
        #expect(refused.confirm == nil && refused.cancel == "Close" && refused.offer == nil)
        let made = try sheet("project-made")
        #expect(made.status?.text == "dash.commitcycle.com made the project Acme Labs, at acme-labs.")
        #expect(made.status?.detail == "You own it. It has no repository yet, so no board: add Web to make one.")
        #expect(made.offer?.text == "Add Web to acme-labs…")
        #expect(made.offer?.action == .propose(ProjectFixtures.addRepo))
        let taken = try sheet("project-made-taken")
        #expect(taken.status?.detail == "acme-labs was taken, so the board gave it acme-labs-2. You own it. It has no repository yet, so no board: add Web to make one.")
        guard case .propose(let next)? = taken.offer?.action else {
            Issue.record("no repository offered")
            return
        }
        #expect(next.board == BoardName(tenant: "acme-labs-2", repo: "web"))
        #expect(next.call == .accountWrite(.repo(base: base, project: "acme-labs-2", repo: "Web")))
        let added = try sheet("project-repo-added")
        #expect(added.status?.text == "dash.commitcycle.com added Web to acme-labs: the board acme-labs/web.")
        #expect(added.status?.detail == "This Mac is not paired with it. Pairing asks for a code, which you confirm.")
        #expect(added.offer == WriteSheetOffer(
            text: "Pair this Mac with acme-labs/web…", voiceOver: "Pair this Mac with acme-labs/web: Pair a board opens with it typed in",
            action: .pair(BoardName(tenant: "acme-labs", repo: "web")!)))
        let ended = try sheet("project-session-ended")
        #expect(ended.status?.text == "dash.commitcycle.com no longer takes the session of owner@example.com on this Mac: sign in again to make it.")
        let failed = try sheet("project-failed")
        #expect(failed.status?.tone == .warning && failed.status?.text == "No answer came back that CC can read.")
        #expect(failed.status?.detail?.hasSuffix("The board may have made the project: CC reads your projects again, and shows it if it did.") == true)
        for state in ProjectFixtures.sheets {
            #expect(!state.screen.title.isEmpty && state.screen.facts.count == 7, "\(state.name)")
        }
    }

    // MARK: - The confirmation and the desk

    /// The core's stand-in: it answers each confirmed write with the next outcome queued.
    final class Sender: WriteSending, @unchecked Sendable {
        private let lock = NSLock()
        private var outcomes: [WriteOutcome]
        private var held: [ConfirmedWrite] = []

        init(_ outcomes: [WriteOutcome]) {
            self.outcomes = outcomes
        }

        var sent: [ConfirmedWrite] { lock.withLock { held } }

        func send(_ write: ConfirmedWrite) async -> WriteOutcome {
            lock.withLock {
                held.append(write)
                return outcomes.isEmpty ? .failed(message: "Nothing queued.", sent: false) : outcomes.removeFirst()
            }
        }
    }

    @Test func anOffersButtonNamesNoMoreThanFitsBesideClose() throws {
        func done(_ made: ProjectMade) -> WriteConfirmationState {
            var what = WriteMade()
            what.project = made
            return .done(recordedBy: nil, made: what)
        }
        let long = String(repeating: "a", count: 38)
        let create = try #require(ProposedWrite.newProject(name: long, repo: "Web", base: ProjectFixtures.base, as: ProjectFixtures.person))
        let made = ProjectSheetPresenter.sheet(create, state: done(.project(id: long, name: long)))
        #expect(made.offer?.text == "Add the repository…")
        #expect(made.offer?.voiceOver == "Add the repository Web to \(long), which you confirm too")
        #expect(made.status?.text == "dash.commitcycle.com made the project \(long), at \(long).")
        let board = try #require(BoardName(tenant: long, repo: "web"))
        let add = try #require(
            ProposedWrite.newRepository(project: long, projectName: long, repo: "Web", base: ProjectFixtures.base, as: ProjectFixtures.person))
        let added = ProjectSheetPresenter.sheet(add, state: done(.repo(board, name: "Web")))
        #expect(added.offer?.text == "Pair this Mac with the board…")
        #expect(added.offer?.action == .pair(board))
        #expect(added.status?.text.hasSuffix("the board \(board).") == true)
        // At 40 characters of names, the button names them.
        let short = try #require(BoardName(tenant: String(repeating: "a", count: 36), repo: "web"))
        #expect(ProjectSheetPresenter.sheet(add, state: done(.repo(short, name: "Web"))).offer?.text == "Pair this Mac with \(short)…")
    }

    static func made(_ project: ProjectMade) -> WriteOutcome {
        var made = WriteMade()
        made.project = project
        return .done(recordedBy: nil, made: made)
    }

    @Test func aProjectThenItsRepositoryEachAskForTouchIDAndThePairingIsOfferedNeverTaken() async throws {
        let authenticator = Authenticator()
        let board = BoardName(tenant: "acme-labs", repo: "web")!
        let sender = Sender([Self.made(.project(id: "acme-labs", name: "Acme Labs")), Self.made(.repo(board, name: "Web"))])
        let model = StudioFixtures.model(StudioState(paired: [StudioFixtures.ccApp], core: .running(version: "0.1.0")))
        let desk = WriteDesk(authenticator: authenticator, sender: sender, studio: model)
        var paired: [BoardName] = []
        desk.onPair = { paired.append($0) }
        var closed: [WriteOutcome?] = []
        let first = try #require(desk.propose(ProjectFixtures.create) { closed.append($0) })
        first.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["make the project Acme Labs at dash.commitcycle.com as owner@example.com"])
        #expect(sender.sent.isEmpty)
        authenticator.answer(.passed)
        try await until { first.state.isOver }
        #expect(sender.sent.map(\.call) == [.accountWrite(.create(base: base, name: "Acme Labs"))])
        #expect(first.screen.offer?.text == "Add Web to acme-labs…")
        // The Studio's state holds nothing of it: no board's decisions, nothing paired.
        #expect(model.state.paired == [StudioFixtures.ccApp] && model.state.decisions.isEmpty)

        // The person takes the offer: the sheet closes, with its outcome, and the next opens.
        first.takeOffer()
        #expect(closed.count == 1)
        let second = try #require(desk.current)
        #expect(second !== first && second.write == ProjectFixtures.addRepo)
        // Nothing is sent before Touch ID passes again.
        #expect(sender.sent.count == 1)
        second.confirm()
        try await until { authenticator.asked.count == 2 }
        #expect(authenticator.asked.last == "add the repository Web to acme-labs at dash.commitcycle.com as owner@example.com")
        authenticator.answer(.passed)
        try await until { second.state.isOver }
        #expect(sender.sent.map(\.call).last == .accountWrite(.repo(base: base, project: "acme-labs", repo: "Web")))
        #expect(second.screen.offer?.action == .pair(board))
        // Nothing pairs on its own: only the offer, taken, opens the pairing.
        #expect(paired.isEmpty && model.state.paired == [StudioFixtures.ccApp])
        second.takeOffer()
        #expect(paired == [board] && desk.current == nil)
        // Taken once: a second press does nothing more.
        second.takeOffer()
        #expect(paired == [board] && sender.sent.count == 2)
    }

    @Test func anOfferIsTakenOnlyOnceTheWriteEndedAndNotFromARefusal() async throws {
        let authenticator = Authenticator()
        let sender = Sender([.refused(http: 429, message: ProjectFixtures.tooMany)])
        let desk = WriteDesk(authenticator: authenticator, sender: sender, studio: nil)
        var paired: [BoardName] = []
        desk.onPair = { paired.append($0) }
        let confirmation = try #require(desk.propose(ProjectFixtures.create))
        // Waiting for the person: nothing to take.
        confirmation.takeOffer()
        #expect(desk.current === confirmation && sender.sent.isEmpty)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { confirmation.state.isOver }
        #expect(confirmation.screen.offer == nil)
        confirmation.takeOffer()
        #expect(desk.current === confirmation && paired.isEmpty)
        #expect(confirmation.screen.status?.detail == ProjectFixtures.tooMany)
    }

    @Test func aSessionTheBoardNoLongerTakesSignsThisMacOutAsForAnyWriteOfThePerson() {
        let model = StudioFixtures.model(StudioState(core: .running(version: "0.1.0")))
        var ended: [String] = []
        model.onSessionEnded = { ended.append($0) }
        model.wrote(ProjectFixtures.addRepo, .refused(http: 409, message: ProjectFixtures.repoTaken))
        #expect(ended.isEmpty)
        model.wrote(ProjectFixtures.create, .refused(http: 401, message: AdminFixtures.sessionEnded))
        #expect(ended == [AdminFixtures.sessionEnded])
    }

    @Test func aProjectWriteLeavesTheBoardsStateAsItWas() {
        var state = StudioState(paired: [StudioFixtures.ccApp], core: .running(version: "0.1.0"))
        let before = state
        state.wrote(ProjectFixtures.create, Self.made(.project(id: "acme-labs", name: "Acme Labs")))
        state.wrote(ProjectFixtures.addRepo, .refused(http: 401, message: AdminFixtures.sessionEnded))
        #expect(state == before)
    }
}
