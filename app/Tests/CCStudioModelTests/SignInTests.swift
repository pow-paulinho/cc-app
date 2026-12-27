import CCBoardView
import CCFixtures
import Foundation
import Testing
@testable import CCStudioModel

/// The Account window (CC-37): the address, the code, a wrong code, an expired code, signed in
/// with the person's sessions, a revoke on its way, and a session the board no longer takes.
/// Every word is the presenter's; the view only lays them out.
@Suite struct AccountPresenterTests {
    let context = AccountFixtures.context

    func screen(_ name: String) throws -> AccountScreen {
        try #require(AccountFixtures.state(named: name)).screen
    }

    @Test func everyStateTheCatalogDrawsHasATitleAndSaysWhatItIs() throws {
        #expect(AccountFixtures.all.map(\.name) == [
            "email", "email-typed", "asking-for-code", "code-sent", "wrong-code", "expired-code", "verifying", "signed-in",
            "revoking", "reading-sessions", "revoked", "signed-out",
        ])
        for state in AccountFixtures.all {
            let screen = state.screen
            #expect(!screen.title.isEmpty && !screen.lede.isEmpty, "\(state.name)")
            // What VoiceOver reads as the window changes is the status, whole.
            let status = screen.status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? ""
            #expect(screen.voiceOver == status, "\(state.name)")
            #expect(screen.isBusy == ["asking-for-code", "verifying"].contains(state.name), "\(state.name)")
            for button in [screen.primary].compactMap({ $0 }) + screen.secondary {
                #expect(!button.voiceOver.isEmpty, "\(state.name): \(button.text)")
            }
        }
    }

    @Test func theAddressFieldSendsACodeOnlyOnceItLooksLikeAnAddress() throws {
        let empty = try screen("email")
        #expect(empty.title == "Sign in to CC")
        #expect(empty.lede.contains("there is no password"))
        #expect(empty.email?.label == "Email" && empty.email?.value == "" && empty.email?.isEnabled == true)
        #expect(empty.code == nil && empty.facts.isEmpty && empty.sessions == nil)
        #expect(empty.primary?.text == "Send code" && empty.primary?.action == .sendCode && empty.primary?.isEnabled == false)

        let typed = try screen("email-typed")
        #expect(typed.primary?.isEnabled == true)
        #expect(typed.primary?.voiceOver == "Send a sign-in code to owner@example.com")

        let asking = try screen("asking-for-code")
        #expect(asking.status == WriteSheetStatus(tone: .busy, text: "Asking dash.commitcycle.com to mail a code to owner@example.com…", detail: nil))
        #expect(asking.primary?.isEnabled == false && asking.email?.isEnabled == false)

        for text in ["owner@example.com", "a.b@c.d"] { #expect(AccountPresenter.looksLikeAddress(text), "\(text)") }
        for text in ["", "owner", "owner@", "@example.com", "owner@example", "own er@example.com", "a@b@c.d", "owner@example."] {
            #expect(!AccountPresenter.looksLikeAddress(text), "\(text)")
        }
        #expect(AccountPresenter.isCode("482913"))
        for text in ["", "48291", "4829134", "48291a", "482 91"] { #expect(!AccountPresenter.isCode(text), "\(text)") }
    }

    @Test func theCodeFieldSaysWhereTheCodeWentAndSignsInOnlyWithSixDigits() throws {
        let sent = try screen("code-sent")
        #expect(sent.title == "Check your mail")
        #expect(sent.lede.hasPrefix("dash.commitcycle.com mailed a six-digit code to owner@example.com, from sign-in@commitcycle.com at 9:58"))
        #expect(sent.lede.hasSuffix("Type it here within 10 minutes of it."))
        #expect(sent.email == nil && sent.code?.label == "Code" && sent.code?.value == "482913" && sent.code?.isEnabled == true)
        #expect(sent.primary == AccountButton(text: "Sign in", voiceOver: "Sign in with the code", action: .verify, role: .primary))
        #expect(sent.secondary.map(\.text) == ["Send a new code", "Use another address"])
        #expect(sent.secondary.map(\.action) == [.sendNewCode, .changeEmail])
        #expect(sent.status == nil)

        var five = AccountFixtures.sent
        five.code = "48291"
        let short = AccountPresenter.screen(.codeSent(five), host: "dash.commitcycle.com", context: context)
        #expect(short.primary?.isEnabled == false)

        let verifying = try screen("verifying")
        #expect(verifying.status?.text == "Signing in at dash.commitcycle.com…" && verifying.status?.tone == .busy)
        #expect(verifying.primary?.isEnabled == false && verifying.code?.isEnabled == false)
        #expect(verifying.secondary.allSatisfy { !$0.isEnabled })
    }

    @Test func aWrongCodeShowsTheBoardsWordsAndTheFieldIsEmptyAgain() throws {
        let wrong = try screen("wrong-code")
        #expect(
            wrong.status
                == WriteSheetStatus(
                    tone: .danger, text: "dash.commitcycle.com did not take that code, in its words:",
                    detail: "That code is not valid. Ask for a new one."))
        #expect(wrong.voiceOver == "dash.commitcycle.com did not take that code, in its words: That code is not valid. Ask for a new one.")
        #expect(wrong.code?.value == "" && wrong.code?.isEnabled == true)
        #expect(wrong.primary?.action == .verify && wrong.primary?.isEnabled == false)
    }

    /// The board's words are the same for every code it does not take: the app's clock tells
    /// an expired one, ten minutes after the board said it sent it.
    @Test func anExpiredCodeSaysSoAndOffersOnlyANewOne() throws {
        let expired = try screen("expired-code")
        #expect(expired.status?.tone == .warning)
        #expect(expired.status?.text.hasPrefix("The code mailed at 9:49") == true)
        #expect(expired.status?.text.hasSuffix("has expired: a code lasts 10 minutes.") == true)
        #expect(expired.status?.detail == "Send a new one, and type it within 10 minutes.")
        #expect(expired.primary?.text == "Send a new code" && expired.primary?.action == .sendNewCode && expired.primary?.isEnabled == true)
        #expect(expired.secondary.map(\.text) == ["Use another address"])
        #expect(expired.code?.isEnabled == false)

        // Nine minutes and 59 seconds after: not yet.
        let edge = CodeSent(email: AccountFixtures.email, sentAt: StudioFixtures.now.addingTimeInterval(-599), code: "482913")
        #expect(!edge.isExpired(at: StudioFixtures.now) && edge.isExpired(at: StudioFixtures.now.addingTimeInterval(1)))
    }

    @Test func signedInShowsWhoWhereTheOrganizationsAndTheSessionsWithRevokeOnEachButThisMacs() throws {
        let signed = try screen("signed-in")
        #expect(signed.title == "Signed in to CC")
        #expect(signed.facts.map(\.label) == ["Signed in as", "Service", "Organizations", "Session"])
        #expect(signed.facts[0].value == "owner@example.com")
        #expect(signed.facts[1].value == "dash.commitcycle.com")
        #expect(signed.facts[2].value == "pow (owner) · acme (member)")
        #expect(signed.facts[3].value.hasPrefix("Signed in on this Mac 2"))
        #expect(signed.facts[3].value.hasSuffix(", until Jan 11, 2027, in this Mac's Keychain"))
        #expect(signed.primary == nil)
        #expect(signed.secondary.map(\.text) == ["Sign out"] && signed.secondary.first?.role == .danger)
        #expect(signed.secondary.first?.voiceOver == "Sign out of dash.commitcycle.com on this Mac")

        let sessions = try #require(signed.sessions)
        #expect(sessions.title == "Your sessions")
        #expect(sessions.rows.map(\.title) == ["This Mac", "The console", "The command line"])
        #expect(sessions.rows.map(\.chip?.text) == ["Current", nil, nil])
        #expect(sessions.rows.map { $0.revoke?.action } == [nil, .revoke("a41e5b9c08f7"), .revoke("77c0d2e9b1a4")])
        #expect(sessions.rows[0].lines.last == "Sign out to end it.")
        #expect(sessions.rows[2].lines.contains("Not used since it signed in"))
        #expect(sessions.rows[1].revoke?.voiceOver == "Revoke the session The console. It is signed out at once")
        #expect(sessions.rows.allSatisfy { $0.voiceOver.hasPrefix($0.title) })
        #expect(sessions.status == nil && sessions.readAgain?.action == .readSessions)
        // Nothing on the window is a session's token: the board lists none, and the app shows none.
        #expect(!"\(signed)".contains("fixture_not_a_real_session_token"))

        let reading = try #require(try screen("reading-sessions").sessions)
        #expect(reading.rows.isEmpty && reading.status?.text == "Reading your sessions…" && reading.readAgain == nil)

        let none = AccountPresenter.screen(
            .signedIn(WriteFixtures.person, sessions: .listed([]), note: nil), host: "dash.commitcycle.com", context: context)
        #expect(none.sessions?.status?.text == "The board lists no session of yours.")
        var alone = WriteFixtures.person
        alone.memberships = []
        let lonely = AccountPresenter.screen(.signedIn(alone, sessions: .listed([]), note: nil), host: "dash.commitcycle.com", context: context)
        #expect(lonely.facts[2].value == "None: the board lets you decide on no board yet")
    }

    @Test func aRevokeOnItsWayHoldsEveryOtherAndARefusedOneSaysTheBoardsWords() throws {
        let revoking = try #require(try screen("revoking").sessions)
        #expect(revoking.status == WriteSheetStatus(tone: .busy, text: "Revoking The console…", detail: nil))
        #expect(revoking.rows.compactMap(\.revoke).allSatisfy { !$0.isEnabled })
        #expect(revoking.readAgain == nil)

        let refused = AccountPresenter.screen(
            .signedIn(
                WriteFixtures.person,
                sessions: .listed(
                    AccountFixtures.sessions,
                    note: AccountNote(tone: .danger, text: "dash.commitcycle.com did not revoke it, in its words:", detail: "No such session.")),
                note: nil),
            host: "dash.commitcycle.com", context: context)
        #expect(refused.sessions?.status?.detail == "No such session.")
        #expect(refused.sessions?.rows.compactMap(\.revoke).allSatisfy { $0.isEnabled } == true)
    }

    /// A session revoked from another of the person's sessions, or past its 30 days: the window
    /// is back at the address, and says why, without saying the same thing twice.
    @Test func aRevokedSessionSignsThisMacOutAndSaysWhy() throws {
        let revoked = try screen("revoked")
        #expect(revoked.title == "Sign in to CC" && revoked.email?.value == "owner@example.com")
        #expect(
            revoked.status
                == WriteSheetStatus(
                    tone: .warning,
                    text:
                        "dash.commitcycle.com no longer takes this Mac's session: it was revoked, or it expired. Sign in again to decide as yourself.",
                    detail: "It said: Sign in first."))
        #expect(AccountPresenter.sessionEnded(host: "dash.commitcycle.com", said: nil).detail == nil)
        #expect(
            AccountPresenter.sessionEnded(host: "dash.commitcycle.com", said: "That session is not valid any more. Sign in again.").detail
                == "That session is not valid any more. Sign in again.")
        let out = try screen("signed-out")
        #expect(out.status?.tone == .success && out.status?.text == "Signed out of dash.commitcycle.com. This Mac decides as the paired Mac again.")
    }

    @MainActor @Test func theMenuSaysSignInOrWhoIsSignedInAndOpensTheAccountWindow() {
        let context = StudioFixtures.model(StudioState()).context
        var state = StudioState(core: .running(version: "0.4.0"))
        let out = MenuPresenter.screen(state, keyed: [], context: context)
        #expect(out.account == MenuRow(text: "Sign in…", voiceOver: "Sign in to CC", action: .showAccount))
        state.signedIn = WriteFixtures.person
        let signed = MenuPresenter.screen(state, keyed: [], context: context)
        #expect(signed.account.text == "Signed in as owner@example.com…")
        #expect(signed.account.voiceOver == "Signed in to CC as owner@example.com. Account")
        #expect(signed.account.action == .showAccount && signed.account.action.place == nil)
    }
}

/// A decision on a team board as the signed-in zone's owner (CC-37): the action names the
/// person's session, the approval carries the time box the person chose, the owner and
/// placeholder checks show before anything is sent, and the sheet and Touch ID still confirm
/// each one.
@MainActor
@Suite struct PersonDecisionTests {
    typealias Authenticator = WriteConfirmationTests.Authenticator
    typealias Sender = WriteConfirmationTests.Sender

    /// A board's write as JSON; a write that is none (CC-60's start of a session) fails.
    func json(_ params: BoardWrite.Params?) throws -> String {
        let params = try #require(params)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(params), as: UTF8.self)
    }

    func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
            await Task.yield()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func theActionNamesTheCredentialAndAnApprovalCarriesItsTimeBox() throws {
        #expect(BoardWrite.Action.accessDecide.credential == .machine)
        #expect(BoardWrite.Action.accessDecidePerson.credential == .person)
        #expect(
            try json(WriteFixtures.personApprove.params)
                == #"{"action":"access.decide.person","board":"pow/commitcycle","fields":{"decision":"approved","request":"REQ-88","time_box":"4h"}}"#)
        // A denial opens nothing for any time: until the task closes.
        #expect(
            try json(WriteFixtures.personDeny.params)
                == #"{"action":"access.decide.person","board":"pow/commitcycle","fields":{"decision":"denied","request":"REQ-88","time_box":"close"}}"#)
        // The paired Mac's carries none, as CC-29 sent it.
        #expect(try json(WriteFixtures.approve.params) == #"{"action":"access.decide","board":"pow/commitcycle","fields":{"decision":"approved","request":"REQ-88"}}"#)
        #expect(BoardWrite.TimeBox.allCases.map(\.rawValue) == ["1h", "4h", "8h", "close"])
        #expect(ProposedWrite.defaultTimeBox == .oneHour)
        #expect(WriteFixtures.personApprove.choosesTimeBox && !WriteFixtures.personDeny.choosesTimeBox && !WriteFixtures.approve.choosesTimeBox)
        #expect(WriteFixtures.personApprove.authenticationReason == "approve access request REQ-88 on pow/commitcycle as owner@example.com")
    }

    @Test func theOwnerAndPlaceholderChecksAreTheBoards() {
        #expect(WriteFixtures.approve.checks.isEmpty)
        #expect(WriteFixtures.personApprove.checks == [DecisionCheck(kind: .owner, result: .passed, text: "You own Database schema (schema).")])
        #expect(WriteFixtures.personApprove.failedCheck == nil)

        let other = WriteFixtures.ownerCheckFails.checks
        #expect(other.map(\.result) == [.failed])
        #expect(
            other.first?.text
                == "pat@example.com owns Database schema (schema), and you are signed in as owner@example.com: pow/commitcycle takes this decision only from the zone's owner.")

        #expect(WriteFixtures.placeholderPasses.checks.map(\.kind) == [.owner, .placeholder])
        #expect(WriteFixtures.placeholderPasses.checks.map(\.result) == [.passed, .passed])
        #expect(WriteFixtures.placeholderPasses.checks.first?.text == "Database schema (schema) has no owner yet: todo@example.com is cycle init's placeholder.")
        #expect(WriteFixtures.placeholderFails.checks.map(\.result) == [.passed, .failed])
        #expect(WriteFixtures.placeholderFails.failedCheck?.text.hasPrefix("An owner of pow answers its requests, and you are not one") == true)

        let unread = WriteFixtures.personApprove.changingRequest { $0.zoneOwner = nil }
        #expect(unread.checks.map(\.result) == [.unknown] && unread.failedCheck == nil)
        // The owner's address is matched as the board matches it: case aside.
        let shouting = WriteFixtures.personApprove.changingRequest { $0.zoneOwner = "Owner@Example.com" }
        #expect(shouting.checks.map(\.result) == [.passed])
        #expect(DecisionCheck.isPlaceholder(" TODO@example.com") && !DecisionCheck.isPlaceholder("owner@todo.example.com"))
    }

    @Test func theSheetShowsTheZonesOwnerWhoDecidesTheTimeBoxesAndTheChecks() throws {
        let ready = try #require(WriteFixtures.state(named: "team-ready")).screen
        #expect(ready.facts.map(\.label) == [
            "Board", "Action", "Request", "Task", "Reason", "Otherwise", "Asked by", "Zone owner", "Decided as", "Open for", "Recorded as",
        ])
        #expect(ready.facts.first { $0.label == "Zone owner" }?.value == "owner@example.com")
        #expect(ready.facts.first { $0.label == "Decided as" }?.value == "owner@example.com, signed in on this Mac")
        #expect(ready.facts.first { $0.label == "Open for" }?.value == "4 hours")
        #expect(ready.facts.first { $0.label == "Recorded as" }?.value == "owner@example.com, via mac: you, with your own session")
        #expect(ready.timeBoxes.map(\.text) == ["1 hour", "4 hours", "8 hours", "Until CC-1431 closes"])
        #expect(ready.timeBoxes.map(\.isSelected) == [false, true, false, false])
        #expect(ready.timeBoxes.allSatisfy { $0.isEnabled })
        #expect(ready.timeBoxes[1].voiceOver == "Open for 4 hours, chosen")
        #expect(ready.checks == [WriteSheetCheck(tone: .success, label: "Zone owner", text: "You own Database schema (schema).")])
        #expect(ready.confirm == "Approve" && ready.status == nil)

        let deny = try #require(WriteFixtures.state(named: "team-ready-deny")).screen
        #expect(deny.timeBoxes.isEmpty && deny.facts.contains { $0.label == "Decision" })

        // A check failed: the board would refuse it, so there is nothing to confirm.
        for name in ["team-owner-check", "team-placeholder"] {
            let sheet = try #require(WriteFixtures.state(named: name)).screen
            #expect(sheet.confirm == nil && sheet.cancel == "Cancel", "\(name)")
            #expect(sheet.status?.tone == .danger, "\(name)")
            #expect(sheet.status?.text == "pow/commitcycle would refuse this decision, so CC does not send it.", "\(name)")
            #expect(sheet.checks.contains { $0.tone == .danger }, "\(name)")
        }
        let placeholder = try #require(WriteFixtures.state(named: "team-placeholder-owner")).screen
        #expect(placeholder.checks.map(\.label) == ["Zone owner", "Placeholder"] && placeholder.confirm == "Approve")
        #expect(placeholder.timeBoxes.last?.isSelected == true)

        let sending = try #require(WriteFixtures.state(named: "team-sending")).screen
        #expect(sending.timeBoxes.allSatisfy { !$0.isEnabled })
        let ended = try #require(WriteFixtures.state(named: "team-session-ended")).screen
        #expect(ended.status?.text == "pow/commitcycle no longer takes the session of owner@example.com on this Mac: sign in again to decide.")
        #expect(ended.status?.detail == "That session is not valid any more. Sign in again.")
    }

    @Test func thePersonChoosesATimeBoxWhileTheSheetWaitsAndTouchIDSendsTheOneChosen() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.done(recordedBy: "owner@example.com"))
        var person = WriteFixtures.personApprove
        person.timeBox = ProposedWrite.defaultTimeBox
        let confirmation = WriteConfirmation(person, recorder: "owner@example.com", authenticator: authenticator, sender: sender)
        var changes = 0
        confirmation.onChange = { changes += 1 }
        #expect(confirmation.screen.timeBoxes.first { $0.isSelected }?.timeBox == .oneHour)
        confirmation.choose(.eightHours)
        #expect(changes == 1 && confirmation.write.timeBox == .eightHours)
        #expect(confirmation.screen.facts.first { $0.label == "Open for" }?.value == "8 hours")

        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["approve access request REQ-88 on pow/commitcycle as owner@example.com"])
        // Asked for Touch ID, the time box holds.
        confirmation.choose(.untilClose)
        #expect(confirmation.write.timeBox == .eightHours)
        authenticator.answer(.passed)
        try await until { confirmation.state == .done(recordedBy: "owner@example.com") }
        #expect(sender.sent.map(\.params) == [
            .decideAsPerson(board: "pow/commitcycle", request: "REQ-88", decision: .approved, timeBox: .eightHours)
        ])

        // A denial has no time box to choose.
        let deny = WriteConfirmation(WriteFixtures.personDeny, recorder: nil, authenticator: authenticator, sender: sender)
        deny.choose(.fourHours)
        #expect(deny.write.timeBox == WriteFixtures.personDeny.timeBox)
    }

    @Test func aDecisionWhoseCheckFailedAsksForNoTouchIDAndSendsNothing() async throws {
        let authenticator = Authenticator()
        let sender = Sender()
        for write in [WriteFixtures.ownerCheckFails, WriteFixtures.placeholderFails] {
            let confirmation = WriteConfirmation(write, recorder: nil, authenticator: authenticator, sender: sender)
            confirmation.confirm()
            #expect(confirmation.state == .ready(note: nil))
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(authenticator.asked.isEmpty && sender.sent.isEmpty)
    }

    /// The desk proposes as whoever the page decided: the board records the person, and a
    /// refusal of the person's is that request's, not the board's word on this Mac.
    @Test func aPersonsDecisionLeavesThePairedMacsRecordAloneAndA401EndsTheSignIn() {
        let model = StudioFixtures.model(WriteFixtures.signedInRequests())
        var ended: [String] = []
        model.onSessionEnded = { ended.append($0) }
        let before = model.state.decisions
        model.wrote(WriteFixtures.personApprove, .refused(http: 403, message: "REQ-88 is owned by pat@example.com."))
        #expect(model.state.decisions == before && ended.isEmpty)
        model.wrote(WriteFixtures.personApprove, .refused(http: 401, message: WriteFixtures.sessionEnded))
        #expect(ended == [WriteFixtures.sessionEnded])
        // Neither may have happened: nothing is kept as this Mac's own.
        #expect(model.state.sent.isEmpty)
        model.wrote(WriteFixtures.personApprove, .done(recordedBy: "owner@example.com"))
        #expect(model.state.decisions == before)
        #expect(model.state.sent.map(\.key) == ["approved|CC-1431"])
        model.signedIn(nil)
        #expect(model.state.signedIn == nil)
    }

    @Test func thePageDecidesAsThePersonOnlyOnTheBoardsOfTheirOrganizations() {
        let person = WriteFixtures.person
        #expect(PagePresenter.decider(StudioFixtures.commitcycle, signedIn: person) == .person(email: "owner@example.com", ownsOrganization: true))
        #expect(PagePresenter.decider(BoardName(tenant: "acme", repo: "web")!, signedIn: person) == .person(email: "owner@example.com", ownsOrganization: false))
        #expect(PagePresenter.decider(BoardName(tenant: "other", repo: "web")!, signedIn: person) == .pairedMac)
        #expect(PagePresenter.decider(StudioFixtures.commitcycle, signedIn: nil) == .pairedMac)
    }
}

/// A decision this Mac sent is not announced back to it (CC-37): the board's event for it is
/// recorded as seen in the notification ledger, matched by its kind, its task and a window
/// around when it was sent. Every other event is announced as CC-32 announces it.
@MainActor
@Suite struct EchoTests {
    let board = StudioFixtures.ccApp
    let now = StudioFixtures.now

    func iso(_ date: Date) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.string(from: date)
    }

    func event(_ kind: BoardView.EventKind, _ task: String, at: Date) -> BoardView.Event {
        BoardView.Event(t: iso(at), kind: kind, taskId: task, taskTitle: "Title of \(task)", zoneName: "The core", mode: .write)
    }

    func decide(_ events: [BoardView.Event], ledger: NotificationLedger, sent: [SentWrite], at: Date) -> NotificationPresenter.Decision {
        let view = BoardView.Snapshot(board: board.description, status: .ok, events: BoardView.Rows(rows: events))
        return NotificationPresenter.decide(
            [board: view], ledger: ledger, settings: NotificationSettings(), launching: [], registered: [], now: at, sent: sent)
    }

    var firstRead: NotificationLedger {
        NotificationLedger(boards: [board.description: NotificationLedger.Board(requests: [:], inReview: [:], since: now - 3_600, events: [:])])
    }

    @Test func theEventOfADecisionThisMacSentIsSeenAndNotAnnouncedAndTheOthersAre() {
        let sent = [SentWrite(board: board, kind: .approved, taskId: "CC-12", at: now - 60)]
        let events = [
            event(.denied, "CC-13", at: now - 50),
            // The board's own clock says two seconds after this Mac's.
            event(.approved, "CC-12", at: now - 58),
        ]
        let decision = decide(events, ledger: firstRead, sent: sent, at: now)
        #expect(decision.post.map(\.line) == ["Access denied on pow/cc-app · CC-13: write on The core"])
        let record = decision.ledger.boards[board.description]
        // Seen, and no longer waited for.
        #expect(record?.events?.count == 2)
        #expect(record?.mine.isEmpty == true)

        // Read again: nothing more.
        let again = decide(events, ledger: decision.ledger, sent: [], at: now + 30)
        #expect(again.post.isEmpty)
    }

    @Test func anotherKindAnotherTaskOrAnEventOutsideTheWindowIsAnnounced() {
        let sent = [SentWrite(board: board, kind: .approved, taskId: "CC-12", at: now - 20 * 60)]
        let events = [
            // Denied, not approved: somebody else's.
            event(.denied, "CC-12", at: now - 20 * 60 + 5),
            // Another task.
            event(.approved, "CC-14", at: now - 20 * 60 + 5),
            // The same kind and task, ten minutes after this Mac sent it: another decision.
            event(.approved, "CC-12", at: now - 10 * 60),
        ]
        let decision = decide(events, ledger: firstRead, sent: sent, at: now)
        #expect(decision.post.count == 3)
        // Still waited for, within the catch-up window.
        #expect(decision.ledger.boards[board.description]?.mine.keys.sorted() == ["approved|CC-12"])

        // Past the catch-up window, the ledger lets it go.
        let later = decide([], ledger: decision.ledger, sent: [], at: now + 31 * 60)
        #expect(later.ledger.boards[board.description]?.mine.isEmpty == true)
        // And one sent longer ago than that is not kept at all.
        let stale = decide([], ledger: firstRead, sent: [SentWrite(board: board, kind: .denied, taskId: "CC-9", at: now - 31 * 60)], at: now)
        #expect(stale.ledger.boards[board.description]?.mine.isEmpty == true)
    }

    /// The write's event can come before the next read of the board, or several reads later.
    @Test func theWriteIsKeptUntilItsEventComesAcrossReadsAndAcrossARelaunch() throws {
        let sent = [SentWrite(board: board, kind: .denied, taskId: "CC-13", at: now)]
        let first = decide([], ledger: firstRead, sent: sent, at: now + 1)
        #expect(first.post.isEmpty)
        // Kept, and read back by an app that kept no `mine`.
        let data = try JSONEncoder().encode(first.ledger)
        let back = try JSONDecoder().decode(NotificationLedger.self, from: data)
        #expect(back == first.ledger)
        let older = try JSONDecoder().decode(NotificationLedger.Board.self, from: Data(#"{"requests":{},"grants":{}}"#.utf8))
        #expect(older.mine.isEmpty)

        let second = decide([event(.denied, "CC-13", at: now + 3)], ledger: back, sent: [], at: now + 60)
        #expect(second.post.isEmpty)
        #expect(second.ledger.boards[board.description]?.mine.isEmpty == true)
    }

    @Test func onlyADecisionTheBoardDidOrMayHaveDoneIsKept() throws {
        #expect(WriteOutcome.done(recordedBy: nil).mayHaveHappened)
        #expect(WriteOutcome.failed(message: "no answer", sent: true).mayHaveHappened)
        #expect(!WriteOutcome.failed(message: "not sent", sent: false).mayHaveHappened)
        #expect(!WriteOutcome.refused(http: 403, message: "no").mayHaveHappened)
        let write = try #require(SentWrite(WriteFixtures.approve, at: now))
        #expect(write.board == StudioFixtures.commitcycle && write.kind == .approved && write.taskId == "CC-1431" && write.key == "approved|CC-1431")
        #expect(SentWrite(WriteFixtures.personDeny, at: now)?.kind == .denied)

        var state = StudioState()
        for index in 0..<(StudioState.sentAtMost + 5) {
            state.wrote(WriteFixtures.approve, .done(recordedBy: nil), at: now + TimeInterval(index))
        }
        #expect(state.sent.count == StudioState.sentAtMost)
        #expect(state.sent.last?.at == now + TimeInterval(StudioState.sentAtMost + 4))
        // Without a time, as CC-29's callers wrote, nothing is kept.
        state.wrote(WriteFixtures.deny, .done(recordedBy: nil))
        #expect(state.sent.count == StudioState.sentAtMost && state.sent.last?.kind == .approved)
    }

    /// End to end on the notifier: the Studio's decision, then the board's event for it a read
    /// later, announces nothing; the event of a decision made elsewhere is announced.
    @Test func theNotifierDoesNotAnnounceBackWhatThisMacDecided() async {
        var clock = now
        let center = RecordingNotificationCenter()
        let store = NotificationLedgerMemory()
        let model = StudioModel(
            links: StudioLinks(base: StudioFixtures.base)!, appearance: AppearanceStore(holding: .system), actions: .none,
            state: StudioState(paired: [board], core: .running(version: "0.1.0")), clock: { clock })
        let notifier = Notifier(
            center: center, store: store, settings: NotificationSettingsStore(), clock: { clock }, mayAsk: { true })
        notifier.watch(model)
        defer { notifier.stop() }
        func receive(_ events: [BoardView.Event]) async {
            model.received(
                BoardView.Snapshot(
                    board: board.description, status: .ok, lastOkAt: iso(clock), inProgress: BoardView.Rows(rows: []),
                    inReview: BoardView.Rows(rows: []), requests: BoardView.Rows(rows: []), events: BoardView.Rows(rows: events)))
            await notifier.settled()
        }
        await receive([])

        clock = now + 60
        var write = WriteFixtures.approve.changingRequest { $0.taskId = "CC-3" }
        write.board = board
        model.wrote(write, .done(recordedBy: "owner@example.com"))
        clock = now + 70
        await receive([event(.approved, "CC-3", at: now + 61), event(.denied, "CC-4", at: now + 65)])
        #expect(center.posted.map(\.line) == ["Access denied on pow/cc-app · CC-4: write on The core"])
        clock = now + 90
        await receive([event(.approved, "CC-3", at: now + 61), event(.denied, "CC-4", at: now + 65)])
        #expect(center.posted.count == 1)
    }
}

/// Where the person's session is kept (CC-37): one value a service, the session and who
/// signed in together, written whole, as the Keychain item's data holds it behind the item's
/// access list. The memory store the tests and the catalog use keeps the same value.
@Suite struct SessionStoreTests {
    static let token = "fixture_not_a_real_session_token_0123456789"

    @Test func theSessionAndThePersonAreOneValueWrittenWholeAndPrintedWithoutTheSession() throws {
        let item = SessionItem(session: Self.token, person: WriteFixtures.person)
        let data = try item.data()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object.keys.sorted() == ["person", "session"])
        #expect(object["session"] as? String == Self.token)
        let person = try #require(object["person"] as? [String: Any])
        #expect(person.keys.sorted() == ["base", "email", "memberships", "signedInAt"])
        #expect(try SessionItem(data: data) == item)
        // Printed, in a log line or in a debugger, it never shows the session.
        for text in ["\(item)", String(reflecting: item), "\(Mirror(reflecting: item).children.map(\.value))"] {
            #expect(!text.contains(Self.token), "\(text)")
        }
        #expect(throws: (any Error).self) { try SessionItem(data: Data("{}".utf8)) }
    }

    @Test func theMemoryStoreKeepsOneValueAServiceAndReadsThePersonFromIt() throws {
        let store = SessionMemory()
        #expect(try store.people().isEmpty)
        #expect(throws: (any Error).self) { try store.session(base: StudioFixtures.base) }
        try store.save(WriteFixtures.person, session: Self.token)
        let kept = try #require(store.kept(base: StudioFixtures.base))
        #expect(try SessionItem(data: kept) == SessionItem(session: Self.token, person: WriteFixtures.person))
        #expect(try store.people() == [WriteFixtures.person])
        #expect(try store.session(base: StudioFixtures.base) == Self.token)

        // Another sign-in at the same service takes its place.
        var other = WriteFixtures.person
        other.email = "pat@example.com"
        try store.save(other, session: "another_fixture_session_token_9876543210")
        #expect(try store.people().map(\.email) == ["pat@example.com"])
        try store.delete(base: StudioFixtures.base)
        #expect(try store.people().isEmpty && store.kept(base: StudioFixtures.base) == nil)
        try store.delete(base: StudioFixtures.base)
    }
}

extension ProposedWrite {
    /// The same decision, of the request as `change` leaves it; a task's write as it is (CC-38).
    fileprivate func changingRequest(_ change: (inout Request) -> Void) -> ProposedWrite {
        guard case .decide(var request, let decision) = kind else { return self }
        change(&request)
        var write = self
        write.kind = .decide(request, decision)
        return write
    }
}
