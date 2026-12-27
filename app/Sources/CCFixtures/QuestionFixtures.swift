import CCBoardView
import CCStudioModel
import Foundation

/// The questions of the sessions the person started (CC-67), through the app's own model at the
/// Studio fixtures' clock: pow/cc-app with an access request, a task In Review and three sessions
/// that wait, one the person started that asks a question, one started from the app that asks
/// for a permission, and a Lead's; beside them, a session that waits on a board this Mac has not
/// paired, and one in no board's checkout. Two of them are questions: the person's and the
/// app's. What the catalog draws, and what the tests on Linux read.
public enum QuestionFixtures {
    public static let ccApp = StudioFixtures.ccApp
    public static let commitcycle = StudioFixtures.commitcycle
    /// A board this Mac has not paired.
    public static let unpaired = BoardName(tenant: "pow", repo: "website")!
    static let home = SessionsFixtures.home

    // MARK: - The sessions

    /// Started from the app, in a terminal of the app's herdr-core: it asks for a permission, since
    /// 40 seconds. Claude Code's list gives it a name.
    public static let permission = SessionsFixtures.session(
        "b6f1d0c2-7e4a-4b9e-9c3d-1a2b3c4d5e6f", cwd: "\(home)/code/cc-app-wt/cc-65", branch: "task/CC-65-codex-sessions", board: ccApp,
        task: "CC-65", startedBy: .cc, terminal: "t8", state: .waiting, waitingFor: .permission, ago: 40, pid: 49120,
        name: "Codex sessions")
    /// Started by the person, in a terminal of their own: it asks a question, since 3 minutes. It
    /// has no name, so its task's session asks.
    public static let question = SessionsFixtures.session(
        "9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a", cwd: "\(home)/code/cc-app-wt/cc-61", branch: "task/CC-61-the-session-terminal",
        board: ccApp, task: "CC-61", startedBy: .you, state: .waiting, waitingFor: .question, ago: 3 * 60, pid: 49012)
    /// A Lead's session that waits for a permission, as the sessions page has it: not a question.
    public static let leads = SessionsFixtures.byTerminal
    /// The person's, waiting on a board this Mac has not paired: not a question.
    public static let elsewhere = SessionsFixtures.session(
        "3e5a7c9b-1d2f-4a6b-8c0d-2e4f6a8b0c1d", cwd: "\(home)/code/website-wt/web-3", branch: "task/WEB-3-the-pricing-page",
        board: unpaired, task: "WEB-3", startedBy: .you, state: .waiting, waitingFor: .question, ago: 5 * 60, pid: 52010)
    /// The person's, waiting in a folder no board's checkout holds: not a question.
    public static let nowhere = SessionsFixtures.session(
        "pid:47811", cwd: "\(home)/scratch", startedBy: .you, state: .waiting, waitingFor: .plan, ago: 9 * 60, pid: 47811,
        heardFrom: .agents)

    /// Every session the core reports, the newest state first, as it lists them: the three that
    /// wait on pow/cc-app, the one on a board not paired, the one in no board's checkout, and the
    /// Lead at work.
    public static let view = SessionsView.Snapshot(
        sessions: SessionsView.Sessions(rows: [permission, leads, question, elsewhere, nowhere, SessionsFixtures.ccAppLead]),
        herdr: SessionsView.Herdr(status: .running, terminals: 3),
        hooks: SessionsView.Hooks(status: .listening, socket: "/var/folders/xy/abcdefghijklmnop0123456789/T/cc-for-mac/hook.sock"),
        agents: SessionsView.Agents(status: .off, message: "The app named no claude, so the core does not run claude agents --json."))

    // MARK: - The boards

    /// pow/cc-app as ``StudioFixtures/ccAppView()`` has it, with an access request pending beside
    /// its task In Review.
    public static func ccAppView() -> BoardView.Snapshot {
        var view = StudioFixtures.ccAppView()
        view.requests = BoardView.Rows(rows: [StudioFixtures.request("REQ-12", task: "CC-14", zone: "schema")])
        return view
    }

    // MARK: - States

    /// pow/cc-app alone, read, its room shown, with the sessions: what the tests read.
    public static func oneBoard() -> StudioState {
        var state = StudioFixtures.read([ccAppView()], showing: ccApp)
        state.receiveSessions(view)
        return state
    }

    /// pow/commitcycle and pow/cc-app, read, pow/cc-app's room shown, with the sessions: what the
    /// catalog draws.
    public static func twoBoards() -> StudioState {
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), ccAppView()], showing: ccApp)
        state.receiveSessions(view)
        return state
    }
}
