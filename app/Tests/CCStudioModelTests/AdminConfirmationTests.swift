import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// A change of an owner's administration goes through the one confirmation (CC-41): Touch ID,
/// then sent once. A credential the board made is shown once, in the sheet, copied as a secret,
/// and goes with the sheet: the Studio's state never holds it.
@Suite @MainActor struct AdminConfirmationTests {
    typealias Authenticator = WriteConfirmationTests.Authenticator
    typealias Sender = WriteConfirmationTests.Sender

    let board = AdminFixtures.board

    @Test func aChangeAsksForTouchIDNamingItAndIsSentOnceItPassed() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.changed(note: nil))
        let write = AdminFixtures.write(.failurePolicy(.closed))
        let confirmation = WriteConfirmation(write, recorder: nil, authenticator: authenticator, sender: sender)
        #expect(confirmation.screen.title == "Set the failure policy to closed?" && confirmation.screen.confirm == "Set")
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["set pow/commitcycle's failure policy to closed as owner@example.com"])
        #expect(sender.sent.isEmpty)
        authenticator.answer(.passed)
        try await until { confirmation.state == .changed(note: nil) }
        #expect(sender.sent.map(\.params) == [write.params])
        #expect(confirmation.screen.status?.text == "pow/commitcycle made the change.")
        // Nothing is sent again, whatever is pressed.
        confirmation.confirm()
        try await Task.sleep(for: .milliseconds(20))
        #expect(sender.sent.count == 1)
    }

    @Test func aCancelledTouchIDSendsNothing() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.changed(note: nil))
        let confirmation = WriteConfirmation(
            AdminFixtures.write(.removeMember(AdminFixtures.members[1])), recorder: nil, authenticator: authenticator,
            sender: sender)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.cancelled)
        try await until { if case .ready = confirmation.state { true } else { false } }
        #expect(sender.sent.isEmpty)
    }

    @Test func aTicketIsShownOnceCopiedAsASecretAndGoesWithTheSheet() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.made(AdminFixtures.ticket))
        let pasteboard = HeldPasteboard()
        let confirmation = WriteConfirmation(
            AdminFixtures.write(.invite(label: AdminChange.inviteLabel)), recorder: nil, authenticator: authenticator,
            sender: sender)
        confirmation.pasteboard = pasteboard
        var closedWith: [WriteOutcome?] = []
        confirmation.onClose = { closedWith.append($0) }
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["make an invite ticket for pow/commitcycle as owner@example.com"])
        authenticator.answer(.passed)
        try await until { confirmation.screen.made != nil }
        #expect(confirmation.screen.made?.value == AdminFixtures.ticket.value)
        #expect(confirmation.screen.made?.copy == "Copy")
        // Copy puts it on the pasteboard as a secret.
        confirmation.copyMade()
        #expect(pasteboard.copied == [AdminFixtures.ticket.value] && pasteboard.secrets == 1)
        #expect(confirmation.screen.made?.copy == "Copied")
        // Close: it goes with the sheet, and the outcome the sheet closes with holds none of it.
        confirmation.cancel()
        #expect(confirmation.screen.made == nil)
        #expect(closedWith.count == 1 && closedWith[0] == nil)
        // Copy once the sheet closed copies nothing.
        confirmation.copyMade()
        #expect(pasteboard.copied.count == 1)
        #expect(sender.sent.count == 1)
    }

    @Test func theStudioKeepsOnlyThatACredentialWasMadeNeverTheCredential() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.made(AdminFixtures.connector))
        let model = StudioFixtures.model(AdminFixtures.page(.machines(board), signedIn: true, answers: [AdminFixtures.machinesRead]))
        let desk = WriteDesk(authenticator: authenticator, sender: sender, studio: model)
        let pasteboard = HeldPasteboard()
        desk.pasteboard = pasteboard
        let before = model.state.admin[board]?.generation ?? 0
        let confirmation = try #require(desk.propose(AdminFixtures.write(.connector(.claudeCode))))
        #expect(confirmation.pasteboard != nil)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        // CC-82: Touch ID names the client the connector is for.
        #expect(authenticator.asked == ["make a connector for Claude Code on pow/commitcycle as owner@example.com"])
        authenticator.answer(.passed)
        try await until { confirmation.screen.made != nil }
        #expect(model.state.admin[board]?.last == AdminOutcome(change: .connector(.claudeCode), ending: .made(.connector)))
        // The lists are read again: the connector is a machine of the board's now.
        #expect(model.state.admin[board]?.generation == before + 1)
        // CC-82: the wait for its first call starts, knowing it by its machine id, which is not secret.
        #expect(model.state.admin[board]?.setup == GuidedSetup(client: .claudeCode, machine: "dac5f172e138"))
        // The sheet shows it inside Claude Code's command, and Copy copies that, as a secret.
        let command = #"claude mcp add --transport http commitcycle "https://dash.commitcycle.com/v1/mcp/ccm_fixture_not_a_real_key" --scope local"#
        #expect(confirmation.screen.made?.value == command)
        confirmation.copyMade()
        #expect(pasteboard.copied == [command] && pasteboard.secrets == 1)
        var dumped = ""
        dump(model.state, to: &dumped)
        dump(model.screen, to: &dumped)
        dump(confirmation.screen, to: &dumped)
        #expect(!dumped.contains("ccm_fixture_not_a_real_key"))
        #expect(dumped.contains("dac5f172e138"))
        confirmation.cancel()
        #expect(desk.current == nil)
        #expect(confirmation.screen.made == nil)
    }

    // MARK: - The state

    @Test func aRefusedChangeSaysNothingOfTheDecisionsThisMacMaySend() {
        var state = AdminFixtures.settings(signedIn: true)
        state.wrote(AdminFixtures.write(.mode(.memory)), .refused(http: 403, message: AdminFixtures.modeOwnersOnly))
        #expect(state.decisions[board] == nil)
        #expect(state.admin[board]?.last?.ending == .refused(http: 403, message: AdminFixtures.modeOwnersOnly))
        // A failure that never left the Mac reads nothing again; one that may have, does.
        let generation = state.admin[board]?.generation
        state.wrote(AdminFixtures.write(.mode(.memory)), .failed(message: "Nothing was sent.", sent: false))
        #expect(state.admin[board]?.generation == generation)
        state.wrote(AdminFixtures.write(.mode(.memory)), .failed(message: "No answer.", sent: true))
        #expect(state.admin[board]?.generation == generation.map { $0 + 1 })
    }

    @Test func thePageOnTopSaysWhichListsTheLinkReads() {
        var state = AdminFixtures.page(.members(board), signedIn: true)
        #expect(state.adminShown == AdminShown(board: board, lists: [.members], generation: 0, person: AdminFixtures.person))
        state.open(.machines(board))
        #expect(state.adminShown?.lists == [.machines, .members])
        // ⌘R and Retry read them again.
        state.ask(board)
        #expect(state.adminShown?.generation == 1)
        // No core, no reads; any other page, none.
        state.coreChanged(.stopped)
        #expect(state.adminShown == nil)
        // CC-42: the Settings page reads the organization's plan, only while someone is signed in.
        #expect(AdminFixtures.settings(signedIn: true).adminShown?.lists == [.entitlement])
        #expect(AdminFixtures.settings(signedIn: false).adminShown == nil)
        #expect(PageFixtures.state(.zones, "content").adminShown == nil)
    }

    // CC-37: a change is made as the person signed in, with their session; the board's 401 ends the sign-in.
    @Test func aChangeIsTheSignedInPersonsAndA401EndsTheSignIn() {
        let write = AdminFixtures.write(.mode(.memory))
        #expect(write.decider == .person(email: "owner@example.com", ownsOrganization: true))
        #expect(write.params?.action.credential == .person && write.checks.isEmpty && !write.choosesTimeBox)
        let page = AdminFixtures.settings(signedIn: true).pageAdmin(board)
        #expect(page.write(board, .mode(.memory)) == write)
        let model = StudioFixtures.model(AdminFixtures.settings(signedIn: true))
        var ended: [String] = []
        model.onSessionEnded = { ended.append($0) }
        model.wrote(write, .refused(http: 403, message: AdminFixtures.modeOwnersOnly))
        #expect(ended.isEmpty)
        model.wrote(write, .refused(http: 401, message: AdminFixtures.sessionEnded))
        #expect(ended == [AdminFixtures.sessionEnded])
        // A list the board no longer reads with the session ends it too.
        model.receivedAdmin(AdminRead.Answer(board: board.description, list: .members, status: .refused, http: 401, message: "Sign in first."))
        #expect(ended == [AdminFixtures.sessionEnded, "Sign in first."])
        let sheet = AdminSheetPresenter.sheet(write, state: .refused(http: 401, message: AdminFixtures.sessionEnded))
        #expect(
            sheet.status?.text == "pow/commitcycle no longer takes the session of owner@example.com on this Mac: sign in again to change it.")
        #expect(sheet.status?.detail == AdminFixtures.sessionEnded)
        #expect(sheet.facts.last == PageFact(label: "Sent as", value: "owner@example.com, signed in on this Mac, with your own session: never this Mac's key"))
    }

    @Test func anotherPersonSigningInLetsGoOfWhatWasReadWithTheLastOnesSession() {
        var state = AdminFixtures.page(.members(board), signedIn: true, answers: [AdminFixtures.membersRead])
        #expect(state.admin[board]?.members != nil)
        state.signedIn = SignedInPerson(
            base: StudioFixtures.base, email: "ana@example.com", memberships: [.init(organization: "pow", isOwner: false)],
            signedInAt: StudioFixtures.now)
        #expect(state.pageAdmin(board).person == "ana@example.com")
        #expect(state.admin[board]?.members == nil && state.admin[board]?.generation == 1)
        #expect(state.adminShown?.person == "ana@example.com")
        state.signedIn = nil
        #expect(state.pageAdmin(board).offersChanges == false)
        // A list of a board not paired is not kept.
        state.receivedAdmin(AdminRead.Answer(board: "pow/elsewhere", list: .members, status: .read))
        #expect(state.admin[BoardName(tenant: "pow", repo: "elsewhere")!] == nil)
    }
}
