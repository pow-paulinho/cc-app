import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// The questions' notifications (CC-67, criterion 2): a session the person or the app started,
/// waiting on a board this Mac has paired, notifies once per session and the `since` of its wait;
/// never for a Lead's session, never again across a restart of the app or of the core, and a
/// click opens the session's place. The Questions setting turns them off for a board, and is kept
/// in the app's defaults as the other kinds are. On the notifier CC-7's tests run, with a model
/// the test hands this Mac's sessions to.
@MainActor
@Suite struct QuestionNotificationTests {
    typealias Rig = NotificationTests.Rig
    let ccApp = QuestionFixtures.ccApp
    let permission = QuestionFixtures.permission
    let question = QuestionFixtures.question

    /// The core reports this Mac's sessions, and the notifier has handed the center what it decided.
    func receive(_ rows: [SessionsView.Session], in rig: Rig) async {
        var view = QuestionFixtures.view
        view.sessions.rows = rows
        rig.model.receivedSessions(view)
        await rig.notifier.settled()
    }

    /// `session`, `seconds` after the fixtures' clock, in `state`, waiting for `wait`.
    func moved(
        _ session: SessionsView.Session, to state: SessionsView.State, _ wait: SessionsView.Wait? = nil, at seconds: TimeInterval
    ) -> SessionsView.Session {
        var moved = session
        moved.state = state
        moved.waitingFor = state == .waiting ? wait : nil
        moved.since = StudioFixtures.iso(seconds)
        return moved
    }

    var all: [SessionsView.Session] { QuestionFixtures.view.sessions.rows }

    // MARK: - Once

    @Test func aQuestionNotifiesOncePerSessionAndItsWaitAndNeverForALeadsSession() async throws {
        let rig = Rig(boards: [ccApp])
        await receive(all, in: rig)
        // The app's session and the person's: not the Lead's, nor the one on a board this Mac has
        // not paired, nor the one in no board's checkout.
        #expect(rig.center.posted.map(\.kind) == [.questions, .questions])
        #expect(rig.center.posted.map(\.place) == [.session(ccApp, "CC-65"), .session(ccApp, "CC-61")])
        let first = try #require(rig.center.posted.last)
        #expect(first.id == "question|pow/cc-app|\(question.id)|\(question.since)")
        #expect(first.title == "CC-61's session asks a question")
        #expect(first.subtitle == "pow/cc-app · CC-61")
        #expect(first.body == "Answer in its terminal")
        #expect(first.board == ccApp)
        #expect(rig.center.posted.first?.title == "Codex sessions asks for a permission")
        // The ledger holds each wait by the session's id and its since: ids and times only.
        #expect(rig.ledger?.boards["pow/cc-app"]?.questions == [permission.id: permission.since, question.id: question.since])
        #expect(rig.ledger?.boards["pow/website"] == nil)

        // The same waits again, at a later read: nothing more.
        await receive(all.reversed(), in: rig)
        #expect(rig.center.posted.count == 2)

        // The person's session works, then waits again: a new wait, which notifies.
        await receive([moved(question, to: .working, at: -30), permission], in: rig)
        #expect(rig.center.posted.count == 2)
        #expect(rig.ledger?.boards["pow/cc-app"]?.questions?[question.id] == nil)
        let again = moved(question, to: .waiting, .plan, at: -10)
        await receive([again, permission], in: rig)
        #expect(rig.center.posted.count == 3)
        #expect(rig.center.posted.last?.title == "CC-61's session has a plan for you to approve")
        #expect(rig.center.posted.last?.id == "question|pow/cc-app|\(question.id)|\(again.since)")

        // The app's session waits for something else between two reads: its since moved, a new wait.
        let form = moved(permission, to: .waiting, .form, at: -5)
        await receive([again, form], in: rig)
        #expect(rig.center.posted.count == 4)
        #expect(rig.center.posted.last?.title == "Codex sessions asks you to fill in a form")

        // A Lead's session never notifies, whatever it waits for and however often.
        for (index, wait) in SessionsView.Wait.allCases.enumerated() {
            await receive([again, form, moved(QuestionFixtures.leads, to: .waiting, wait, at: Double(index))], in: rig)
        }
        #expect(rig.center.posted.count == 4)
        // Nor a session on a board whose key stopped working.
        var refused = QuestionFixtures.ccAppView()
        refused.status = .notPaired
        rig.model.received(refused)
        await receive([again, form, moved(question, to: .waiting, .question, at: 20)], in: rig)
        #expect(rig.center.posted.count == 4)
    }

    // MARK: - Never again across a restart

    @Test func aWaitNotifiesNeverAgainAcrossARestartOfTheAppOrOfTheCore() async throws {
        let store = NotificationLedgerMemory()
        let rig = Rig(boards: [ccApp], store: store)
        await receive(all, in: rig)
        #expect(rig.center.posted.count == 2)

        // The app starts again on the same ledger: its core learns the sessions again, each wait
        // with a new since. The same waits notify nothing.
        let center = RecordingNotificationCenter()
        let relaunched = Rig(boards: [ccApp], center: center, store: store)
        let relearned = [moved(permission, to: .waiting, .permission, at: 60), moved(question, to: .waiting, .question, at: 60)]
        await receive(relearned, in: relaunched)
        #expect(center.posted.isEmpty)
        // They are recorded with their new since: once seen, a later wait is new.
        #expect(relaunched.ledger?.boards["pow/cc-app"]?.questions?[question.id] == relearned[1].since)
        // A session never seen before notifies, at the first read after the restart too.
        var fresh = moved(question, to: .waiting, .question, at: 61)
        fresh.id = "7c1e2d3f-4a5b-4c6d-8e7f-9a0b1c2d3e4f"
        fresh.task = "CC-62"
        await receive(relearned + [fresh], in: relaunched)
        #expect(center.posted.map(\.id) == ["question|pow/cc-app|\(fresh.id)|\(fresh.since)"])
        // A wait seen since the start that moves is a new one.
        let form = moved(question, to: .waiting, .form, at: 70)
        await receive([relearned[0], form, fresh], in: relaunched)
        #expect(center.posted.count == 2)
        #expect(center.posted.last?.title == "CC-61's session asks you to fill in a form")

        // The core starts again while the app runs: until it reports a view of its own, the view
        // the model holds is the old core's, and is not read; its own learns the same waits again.
        relaunched.model.coreChanged(.stopped)
        await relaunched.notifier.settled()
        relaunched.model.coreChanged(.running(version: "0.1.0"))
        await relaunched.notifier.settled()
        #expect(center.posted.count == 2)
        let again = [
            moved(permission, to: .waiting, .permission, at: 90), moved(question, to: .waiting, .form, at: 90),
            moved(fresh, to: .waiting, .question, at: 90),
        ]
        await receive(again, in: relaunched)
        #expect(center.posted.count == 2)
        // And a wait after it notifies as before.
        await receive([again[0], again[1], moved(fresh, to: .working, at: 95)], in: relaunched)
        await receive([again[0], again[1], moved(fresh, to: .waiting, .permission, at: 99)], in: relaunched)
        #expect(center.posted.count == 3)
        #expect(center.posted.last?.title == "CC-62's session asks for a permission")
    }

    @Test func aWaitTheCoreNoLongerListsIsKeptForThirtyDaysAndOneThatStoppedIsForgotten() async {
        let store = NotificationLedgerMemory()
        let rig = Rig(boards: [ccApp], store: store)
        await receive(all, in: rig)
        // The core no longer lists the person's session: its wait is kept, so that the same wait,
        // listed again, does not notify.
        await receive([permission], in: rig)
        #expect(rig.ledger?.boards["pow/cc-app"]?.questions?[question.id] == question.since)
        await receive([permission, question], in: rig)
        #expect(rig.center.posted.count == 2)
        // Thirty days after its since, a wait no longer listed is forgotten.
        rig.now = NotificationTests.start + 30 * 24 * 3600
        await receive([permission], in: rig)
        #expect(rig.ledger?.boards["pow/cc-app"]?.questions?[question.id] == nil)
        // Listed doing anything but waiting, it is forgotten at once.
        await receive([moved(permission, to: .turnEnded, at: 0)], in: rig)
        #expect(rig.ledger?.boards["pow/cc-app"]?.questions?.isEmpty == true)
    }

    // MARK: - Where it goes

    @Test func aQuestionsNotificationOpensTheSessionsPlaceAndCarriesItAsPlainStrings() async throws {
        let rig = Rig(boards: [ccApp])
        var untasked = question
        untasked.id = "pid:48800"
        untasked.task = nil
        untasked.cwd = "\(SessionsFixtures.home)/code/cc-app"
        await receive([question, untasked], in: rig)
        let posted = rig.center.posted
        #expect(posted.map(\.place) == [.session(ccApp, "CC-61"), .sessions(ccApp)])
        #expect(posted.map(\.payload) == [
            ["board": "pow/cc-app", "kind": "session", "id": "CC-61"], ["board": "pow/cc-app", "kind": "sessions"],
        ])
        for notification in posted {
            #expect(NotificationPayload.place(notification.payload) == notification.place)
            // A click opens it while its board is paired.
            #expect(rig.notifier.opens(notification.place) == notification.place)
        }
        // No task: the board alone under the words, and the folder's name for who asks.
        #expect(posted.last?.subtitle == "pow/cc-app")
        #expect(posted.last?.title == "cc-app asks a question")
        // A session's place needs its task.
        #expect(NotificationPayload.place(["board": "pow/cc-app", "kind": "session"]) == nil)
        #expect(NotificationPayload.place(["board": "pow/cc-app", "kind": "session", "id": ""]) == nil)
        #expect(NotificationPayload.place(["board": "pow/cc-app", "kind": "sessions"]) == .sessions(ccApp))
        // A board unpaired since opens nothing.
        #expect(rig.notifier.opens(.session(QuestionFixtures.unpaired, "WEB-3")) == nil)
    }

    // MARK: - The setting

    @Test func theQuestionsSettingTurnsThemOffForABoardAndIsKeptAsTheOtherKindsAre() async throws {
        let off = NotificationSettings(off: [ccApp: NotificationTests.cc7.union([.questions])])
        let rig = Rig(boards: [ccApp], settings: NotificationSettingsStore(holding: off))
        await receive(all, in: rig)
        // Off: nothing notifies, and each wait is recorded as seen.
        #expect(rig.center.posted.isEmpty)
        #expect(rig.ledger?.boards["pow/cc-app"]?.questions?.keys.sorted() == [question.id, permission.id].sorted())
        // On again: the waits seen while it was off stay quiet, and the next notifies.
        rig.notifier.set(.questions, on: true, for: ccApp)
        await rig.notifier.settled()
        #expect(rig.center.posted.isEmpty)
        await receive([moved(question, to: .waiting, .permission, at: 5), permission], in: rig)
        #expect(rig.center.posted.map(\.title) == ["CC-61's session asks for a permission"])

        // Kept in the app's defaults with the other kinds, under the same key, and read back.
        let suite = "cc67-questions-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = NotificationSettingsStore(defaults: defaults)
        store.settings = NotificationSettings(off: [ccApp: [.questions, .grants]])
        let kept = try #require(defaults.object(forKey: AppDefaults.notifications) as? [String: [String]])
        #expect(kept["pow/cc-app"]?.sorted() == ["grants", "questions"])
        let read = NotificationSettingsStore(defaults: defaults).settings
        #expect(!read.isOn(.questions, for: ccApp) && !read.isOn(.grants, for: ccApp))
        #expect(read.isOn(.requests, for: ccApp))
        // On by default, as every kind is, for every board.
        #expect(NotificationSettings().isOn(.questions, for: ccApp))
    }
}
