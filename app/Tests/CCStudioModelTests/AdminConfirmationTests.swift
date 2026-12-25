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

    func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "never got there", sourceLocation: sourceLocation)
            await Task.yield()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func aChangeAsksForTouchIDNamingItAndIsSentOnceItPassed() async throws {
        let authenticator = Authenticator()
        let sender = Sender(.changed(note: nil))
        let write = ProposedWrite(board: board, admin: .failurePolicy(.closed))
        let confirmation = WriteConfirmation(write, recorder: nil, authenticator: authenticator, sender: sender)
        #expect(confirmation.screen.title == "Set the failure policy to closed?" && confirmation.screen.confirm == "Set")
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["set pow/commitcycle's failure policy to closed"])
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
            ProposedWrite(board: board, admin: .removeMember(AdminFixtures.members[1])), recorder: nil, authenticator: authenticator,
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
            ProposedWrite(board: board, admin: .invite(label: AdminChange.inviteLabel)), recorder: nil, authenticator: authenticator,
            sender: sender)
        confirmation.pasteboard = pasteboard
        var closedWith: [WriteOutcome?] = []
        confirmation.onClose = { closedWith.append($0) }
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        #expect(authenticator.asked == ["make an invite ticket for pow/commitcycle"])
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
        desk.pasteboard = HeldPasteboard()
        let before = model.state.admin[board]?.generation ?? 0
        let confirmation = try #require(desk.propose(ProposedWrite(board: board, admin: .connector(label: AdminChange.connectorLabel))))
        #expect(confirmation.pasteboard != nil)
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { confirmation.screen.made != nil }
        #expect(model.state.admin[board]?.last == AdminOutcome(change: .connector(label: AdminChange.connectorLabel), ending: .made(.connector)))
        // The lists are read again: the connector is a machine of the board's now.
        #expect(model.state.admin[board]?.generation == before + 1)
        var dumped = ""
        dump(model.state, to: &dumped)
        dump(model.screen, to: &dumped)
        #expect(!dumped.contains("ccm_fixture_not_a_real_key"))
        confirmation.cancel()
        #expect(desk.current == nil)
    }

    // MARK: - The state

    @Test func aRefusedChangeSaysNothingOfTheDecisionsThisMacMaySend() {
        var state = AdminFixtures.settings(signedIn: true)
        state.wrote(ProposedWrite(board: board, admin: .mode(.memory)), .refused(http: 403, message: AdminFixtures.modeOwnersOnly))
        #expect(state.decisions[board] == nil)
        #expect(state.admin[board]?.last?.ending == .refused(http: 403, message: AdminFixtures.modeOwnersOnly))
        // A failure that never left the Mac reads nothing again; one that may have, does.
        let generation = state.admin[board]?.generation
        state.wrote(ProposedWrite(board: board, admin: .mode(.memory)), .failed(message: "Nothing was sent.", sent: false))
        #expect(state.admin[board]?.generation == generation)
        state.wrote(ProposedWrite(board: board, admin: .mode(.memory)), .failed(message: "No answer.", sent: true))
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
        #expect(AdminFixtures.settings(signedIn: true).adminShown == nil)
    }

    @Test func anotherPersonSigningInLetsGoOfWhatWasReadWithTheLastOnesSession() {
        var state = AdminFixtures.page(.members(board), signedIn: true, answers: [AdminFixtures.membersRead])
        #expect(state.admin[board]?.members != nil)
        state.signedIn("ana@example.com")
        #expect(state.person == "ana@example.com" && state.admin[board]?.members == nil && state.admin[board]?.generation == 1)
        state.signedIn(nil)
        #expect(state.pageAdmin(board).offersChanges == false)
        // A list of a board not paired is not kept.
        state.receivedAdmin(AdminRead.Answer(board: "pow/elsewhere", list: .members, status: .read))
        #expect(state.admin[BoardName(tenant: "pow", repo: "elsewhere")!] == nil)
    }
}
