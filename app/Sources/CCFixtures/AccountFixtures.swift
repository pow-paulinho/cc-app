import CCBoardView
import CCStudioModel
import Foundation

/// The Account window in each state the task names (CC-37), with fixture data: the address
/// to type, a code asked for, the code to type, a wrong code, an expired code, signing in,
/// signed in with the person's sessions, a revoke on its way, the sessions being read, a
/// session the board no longer takes, and signed out; and the person's projects (CC-75), read,
/// being read and failed, and the forms of a new project and a new repository. Foundation only,
/// so that the tests on Linux read the same windows as the pictures.
public enum AccountFixtures {
    /// A state of the window: its name and its phase, at the fixtures' clock, and the person's
    /// projects, with the boards this Mac is paired with (CC-75).
    public struct State: Sendable {
        public let name: String
        public let phase: AccountPhase
        public var projects: AccountProjects? = nil
        public var paired: Set<BoardName> = []

        public var screen: AccountScreen {
            AccountPresenter.screen(phase, host: "dash.commitcycle.com", context: AccountFixtures.context, projects: projects, paired: paired)
        }
    }

    /// The fixtures' clock, locale, time zone and console.
    public static let context = StudioContext(
        now: StudioFixtures.now, locale: StudioFixtures.locale, timeZone: StudioFixtures.timeZone,
        links: StudioLinks(base: StudioFixtures.base)!)

    public static let email = "owner@example.com"
    /// The board's words for every code it does not take (auth.ts:280-285).
    public static let codeRefused = "That code is not valid. Ask for a new one."

    static func ago(_ seconds: TimeInterval) -> Date {
        StudioFixtures.now.addingTimeInterval(-seconds)
    }

    /// A code mailed two minutes before the fixtures' now.
    public static let sent = CodeSent(email: email, sentAt: ago(2 * 60), from: "sign-in@commitcycle.com")

    /// The person's sessions: this Mac's, the console's and the command line's.
    public static let sessions: [AccountSession] = [
        AccountSession(
            id: "3f9a1c0b7d2e", label: "mac", createdAt: ago(2 * 3600), expiresAt: ago(2 * 3600 - 30 * 86_400),
            lastSeenAt: ago(40), current: true),
        AccountSession(
            id: "a41e5b9c08f7", label: "console", createdAt: ago(5 * 86_400), expiresAt: ago(5 * 86_400 - 30 * 86_400),
            lastSeenAt: ago(3 * 3600), current: false),
        AccountSession(
            id: "77c0d2e9b1a4", label: "cli", createdAt: ago(12 * 86_400), expiresAt: ago(12 * 86_400 - 30 * 86_400),
            lastSeenAt: nil, current: false),
    ]

    /// Every state, in the order the catalog draws them.
    public static let all: [State] = {
        var wrong = sent
        wrong.code = ""
        wrong.note = AccountNote(tone: .danger, text: "dash.commitcycle.com did not take that code, in its words:", detail: codeRefused)
        var typed = sent
        typed.code = "482913"
        let expired = CodeSent(email: email, sentAt: ago(11 * 60), from: "sign-in@commitcycle.com")
        let person = WriteFixtures.person
        return [
            State(name: "email", phase: .signedOut(email: "", note: nil)),
            State(name: "email-typed", phase: .signedOut(email: email, note: nil)),
            State(name: "asking-for-code", phase: .askingForCode(email: email)),
            State(name: "code-sent", phase: .codeSent(typed)),
            State(name: "wrong-code", phase: .codeSent(wrong)),
            State(name: "expired-code", phase: .codeSent(expired)),
            State(name: "verifying", phase: .verifying(typed)),
            State(name: "signed-in", phase: .signedIn(person, sessions: .listed(sessions), note: nil)),
            State(name: "revoking", phase: .signedIn(person, sessions: .listed(sessions, revoking: "a41e5b9c08f7"), note: nil)),
            State(name: "reading-sessions", phase: .signedIn(person, sessions: .reading, note: nil)),
            State(
                name: "revoked",
                phase: .signedOut(
                    email: email,
                    note: AccountPresenter.sessionEnded(
                        host: "dash.commitcycle.com",
                        said: "dash.commitcycle.com no longer takes this Mac's session: it was revoked, or it expired. It said: Sign in first."))),
            State(
                name: "signed-out",
                phase: .signedOut(
                    email: email, note: AccountNote(tone: .success, text: "Signed out of dash.commitcycle.com. This Mac decides as the paired Mac again."))),
        ] + projectStates
    }()

    // MARK: - The person's projects (CC-75)

    /// The person's projects as the board lists them: pow, which they own, with this Mac's two
    /// boards, and Acme, where they are a member, with a repository the board names otherwise.
    public static let projects: [AccountRead.Project] = [
        AccountRead.Project(
            id: "pow", name: "pow", role: .owner,
            repos: BoardView.Rows(rows: [AccountRead.Repo(id: "commitcycle", name: "commitcycle"), AccountRead.Repo(id: "cc-app", name: "cc-app")])),
        AccountRead.Project(id: "acme", name: "Acme", role: .member, repos: BoardView.Rows(rows: [AccountRead.Repo(id: "web", name: "Web")])),
    ]

    /// The boards this Mac holds a key for: the Studio's fixtures'.
    public static let paired: Set<BoardName> = [StudioFixtures.commitcycle, StudioFixtures.ccApp]

    /// The board's refusal of a repository a project has already (identity.ts:359-366): here one
    /// another member added since the list was read, which CC could not see.
    public static let repoTaken = "This project already has a repository called \"docs-site\"."

    /// The projects as the board answered them, 40 seconds before the fixtures' now.
    static func listed(form: AccountForm? = nil) -> AccountProjects {
        AccountProjects(projects: projects, readAt: ago(40), form: form)
    }

    /// The projects' states, signed in with the sessions listed under them.
    static var projectStates: [State] {
        let person = WriteFixtures.person
        let signedIn = AccountPhase.signedIn(person, sessions: .listed(sessions), note: nil)
        var refused = AccountForm(kind: .newRepository(project: "pow", name: "pow"), repo: "Docs site")
        refused.note = AccountNote(tone: .danger, text: "dash.commitcycle.com refused it, in its words:", detail: repoTaken)
        return [
            State(name: "projects", phase: signedIn, projects: listed(), paired: paired),
            State(name: "reading-projects", phase: signedIn, projects: AccountProjects(isReading: true), paired: paired),
            State(
                name: "projects-failed", phase: signedIn,
                projects: AccountProjects(
                    note: AccountNote(
                        tone: .danger, text: "CC could not read your projects.",
                        detail: "Could not reach dash.commitcycle.com: this Mac could not look up its address.")),
                paired: paired),
            State(name: "new-project", phase: signedIn, projects: listed(form: AccountForm(kind: .newProject, name: "Acme Labs", repo: "Web")), paired: paired),
            State(
                name: "new-project-proposed", phase: signedIn,
                projects: listed(form: AccountForm(kind: .newProject, name: "Acme Labs", repo: "Web", isProposed: true)), paired: paired),
            State(
                name: "new-project-wrong", phase: signedIn, projects: listed(form: AccountForm(kind: .newProject, name: "Me", repo: "!!")),
                paired: paired),
            State(
                name: "new-repository", phase: signedIn,
                projects: listed(form: AccountForm(kind: .newRepository(project: "pow", name: "pow"), repo: "Docs site")), paired: paired),
            State(name: "new-repository-refused", phase: signedIn, projects: listed(form: refused), paired: paired),
        ]
    }

    /// A state by name.
    public static func state(named name: String) -> State? {
        all.first { $0.name == name }
    }
}

/// The Account window held in one fixture state, for the catalog: its buttons and fields
/// change nothing, and nothing is sent.
@MainActor
public final class AccountFixtureModel: AccountViewModel {
    public var onChange: (@MainActor () -> Void)?
    private let fixture: AccountFixtures.State

    public init(_ fixture: AccountFixtures.State) {
        self.fixture = fixture
    }

    public var screen: AccountScreen {
        fixture.screen
    }

    public func perform(_ action: AccountAction) {}
}

// MARK: - The sheets of a new project and a repository (CC-75)

/// The confirmation sheet of a new project and of a repository added, with fixture data
/// (CC-75): each waiting for the person, refused in the board's words, made with the next step
/// offered, an address another project had, a session the board no longer takes, and no answer.
public enum ProjectFixtures {
    public static let base = StudioFixtures.base
    /// Who decides: the person signed in, as the app's Account holds them.
    public static let person = WriteFixtures.person

    /// The board's refusal of a sixth project in a minute (identity.ts:340-347).
    public static let tooMany = "That is a lot of projects at once. Wait a minute."
    /// The board's refusal of a repository a project has already (identity.ts:359-366).
    public static let repoTaken = "This project already has a repository called \"web\"."

    /// Acme Labs, with Web its first repository, proposed from the Account window.
    public static let create = ProposedWrite.newProject(name: "Acme Labs", repo: "Web", base: base, as: person)!
    /// Web added to acme-labs, which the sheet that made the project offers.
    public static let addRepo = ProposedWrite.newRepository(project: "acme-labs", projectName: "Acme Labs", repo: "Web", base: base, as: person)!

    static func done(_ made: ProjectMade) -> WriteConfirmationState {
        var what = WriteMade()
        what.project = made
        return .done(recordedBy: nil, made: what)
    }

    /// Every sheet, in the order the catalog draws them.
    public static let sheets: [WriteFixtures.State] = [
        WriteFixtures.State(name: "project-create", write: create, recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(name: "project-create-refused", write: create, recorder: nil, state: .refused(http: 429, message: tooMany)),
        WriteFixtures.State(name: "project-made", write: create, recorder: nil, state: done(.project(id: "acme-labs", name: "Acme Labs"))),
        WriteFixtures.State(name: "project-made-taken", write: create, recorder: nil, state: done(.project(id: "acme-labs-2", name: "Acme Labs"))),
        WriteFixtures.State(
            name: "project-failed", write: create, recorder: nil,
            state: .failed(
                message:
                    "dash.commitcycle.com did not answer within 10 s, and nothing was sent again. The board may have made the project: CC reads your projects again, and shows it if it did.",
                sent: true)),
        WriteFixtures.State(name: "project-repo", write: addRepo, recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(name: "project-repo-refused", write: addRepo, recorder: nil, state: .refused(http: 409, message: repoTaken)),
        WriteFixtures.State(
            name: "project-repo-added", write: addRepo, recorder: nil,
            state: done(.repo(BoardName(tenant: "acme-labs", repo: "web")!, name: "Web"))),
        WriteFixtures.State(
            name: "project-session-ended", write: addRepo, recorder: nil, state: .refused(http: 401, message: AdminFixtures.sessionEnded)),
    ]
}
