import CCStudioModel
import Foundation

/// The Account window in each state the task names (CC-37), with fixture data: the address
/// to type, a code asked for, the code to type, a wrong code, an expired code, signing in,
/// signed in with the person's sessions, a revoke on its way, the sessions being read, a
/// session the board no longer takes, and signed out. Foundation only, so that the tests on
/// Linux read the same windows as the pictures.
public enum AccountFixtures {
    /// A state of the window: its name and its phase, at the fixtures' clock.
    public struct State: Sendable {
        public let name: String
        public let phase: AccountPhase

        public var screen: AccountScreen {
            AccountPresenter.screen(phase, host: "dash.commitcycle.com", context: AccountFixtures.context)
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
        ]
    }()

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
