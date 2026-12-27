import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// An owner's administration through the core (CC-41): the writer's answers for a change and a
/// credential made, the Studio's link reading the lists the page on top shows, and the source
/// files that hold board.mint and admin.read to their one place each.
@MainActor @Suite struct AdminLinkTests {
    let board = AdminFixtures.board

    struct Passes: WriteAuthenticating {
        func authenticate(reason: String) async -> WriteAuthentication { .passed }
    }

    func confirmed(_ change: AdminChange, through core: CoreWriterTests.Core) async throws -> WriteConfirmationState {
        let confirmation = WriteConfirmation(
            AdminFixtures.write(change), recorder: nil, authenticator: Passes(), sender: CoreWriter(core: core))
        confirmation.confirm()
        try await until { confirmation.state.isOver }
        return confirmation.state
    }

    func answer(_ json: String) throws -> BoardWrite.Answer {
        try JSONDecoder().decode(BoardWrite.Answer.self, from: Data(json.utf8))
    }

    @Test func aChangeIsSentAsBoardWriteAndACredentialAsBoardMint() async throws {
        let removed = CoreWriterTests.Core(
            answer: try answer(
                #"{"board":"pow/commitcycle","action":"member.remove","status":"done","note":"The board revoked the machine they paired with it."}"#))
        #expect(
            try await confirmed(.removeMember(AdminFixtures.members[1]), through: removed)
                == .changed(note: "The board revoked the machine they paired with it."))
        #expect(removed.called == ["board.write"])

        let minted = CoreWriterTests.Core(
            answer: try answer(
                #"{"board":"pow/commitcycle","action":"pair.invite","status":"done","ticket":"pair_fixture_not_a_real_ticket","expires_at":"2026-12-25T10:10:00.000Z"}"#))
        let made = try await confirmed(.invite(label: AdminChange.inviteLabel), through: minted)
        #expect(made == .made(MadeCredential(kind: .ticket, value: "pair_fixture_not_a_real_ticket", expiresAt: "2026-12-25T10:10:00.000Z"), copied: false))
        #expect(minted.called == ["board.mint"])

        // CC-82: a connector comes with its machine id, which is not secret: the wait for its call
        // knows it by it.
        let connector = CoreWriterTests.Core(
            answer: try answer(
                #"{"board":"pow/commitcycle","action":"pair.connector","status":"done","url":"https://dash.commitcycle.com/v1/mcp/ccm_fixture_not_a_real_key","machine":"dac5f172e138"}"#))
        #expect(try await confirmed(.connector(.claudeCode), through: connector) == .made(AdminFixtures.connector, copied: false))
        #expect(connector.called == ["board.mint"])

        // Done, with nothing made to show, is no credential.
        let empty = CoreWriterTests.Core(answer: try answer(#"{"board":"pow/commitcycle","action":"pair.connector","status":"done"}"#))
        #expect(
            try await confirmed(.connector(.claudeCode), through: empty)
                == .failed(message: "pow/commitcycle answered without what it made, so there is nothing to show.", sent: true))

        // Signed out, the core sends nothing and says so.
        let signedOut = CoreWriterTests.Core(
            answer: try answer(
                #"{"board":"pow/commitcycle","action":"settings.mode","status":"failed","sent":false,"message":"Sign in to change pow/commitcycle's settings: this Mac's key cannot, so nothing was sent."}"#))
        #expect(
            try await confirmed(.mode(.memory), through: signedOut)
                == .failed(message: "Sign in to change pow/commitcycle's settings: this Mac's key cannot, so nothing was sent.", sent: false))
        // Refused, in the board's words.
        let refused = CoreWriterTests.Core(
            answer: try answer(
                #"{"board":"pow/commitcycle","action":"member.role","status":"refused","http":403,"message":"Changing a member’s role is an owner’s decision — ask an owner of this organization."}"#))
        #expect(try await confirmed(.memberRole(AdminFixtures.members[1], role: .owner), through: refused) == .refused(http: 403, message: AdminFixtures.ownersOnly))
    }

    // MARK: - The lists

    /// A core that answers admin.read with the lists it is given, and notes each.
    final class ListsCore: CoreCalling, @unchecked Sendable {
        private let lock = NSLock()
        private var taken: [String] = []
        let answers: [AdminRead.List: AdminRead.Answer]

        init(_ answers: [AdminRead.List: AdminRead.Answer]) {
            self.answers = answers
        }

        var reads: [String] { lock.withLock { taken } }

        func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
            guard Method.name == AdminRead.name, let params = params as? AdminRead.Params else {
                throw CoreSupervisor.Failure.notReady
            }
            lock.withLock { taken.append("\(params.board) \(params.list.rawValue)") }
            guard let answer = answers[params.list] else { throw CoreProcess.Failure.timedOut }
            return try #require(answer as? Method.Result)
        }
    }

    func linked(_ core: ListsCore, state: StudioState) -> (StudioLink, StudioModel) {
        let link = StudioLink(reader: BoardViewPoller(core: core, interval: .seconds(60)))
        let model = StudioModel(
            links: StudioLinks(base: "https://dash.commitcycle.com")!, appearance: AppearanceStore(holding: .system),
            actions: link.actions(open: { _ in }, showPairing: {}, setAppearance: { _ in }), state: state)
        link.feed(model)
        return (link, model)
    }

    @Test func thePageOnTopReadsItsListsOnceAndAgainAfterAChange() async throws {
        let core = ListsCore([.members: AdminFixtures.membersRead, .machines: AdminFixtures.machinesRead])
        var state = StudioState(paired: [board], core: .running(version: "0.1.0"))
        state.signedIn = AdminFixtures.signedIn
        let (link, model) = linked(core, state: state)
        await link.adminReadsDone()
        #expect(core.reads.isEmpty)

        model.open(.members(board))
        await link.adminReadsDone()
        #expect(core.reads == ["pow/commitcycle members"])
        #expect(model.state.admin[board]?.members == AdminFixtures.membersRead)
        #expect(model.screen.page?.sections.contains { $0.id == "members" } == true)

        // The machines' page reads the machines, then the members, to name who paired each.
        model.open(.machines(board))
        await link.adminReadsDone()
        #expect(core.reads.suffix(2) == ["pow/commitcycle machines", "pow/commitcycle members"])

        // A change the board made reads them again; a refused one does not.
        model.wrote(AdminFixtures.write(.revokeMachine(AdminFixtures.machines[1])), .changed(note: nil))
        await link.adminReadsDone()
        #expect(core.reads.count == 5)
        model.wrote(AdminFixtures.write(.revokeMachine(AdminFixtures.machines[1])), .refused(http: 403, message: "No."))
        await link.adminReadsDone()
        #expect(core.reads.count == 5)

        // Back to the members' page: they are read again. Back to the room: nothing more is.
        model.back()
        await link.adminReadsDone()
        #expect(core.reads.count == 6 && core.reads.last == "pow/commitcycle members")
        model.back()
        await link.adminReadsDone()
        #expect(core.reads.count == 6)
    }

    @Test func aReadTheCoreDidNotAnswerSaysSo() async throws {
        let core = ListsCore([:])
        var state = StudioState(paired: [board], core: .running(version: "0.1.0"))
        state.open(.members(board))
        let (link, model) = linked(core, state: state)
        await link.adminReadsDone()
        #expect(model.state.admin[board]?.members?.status == .failed)
        #expect(model.state.admin[board]?.members?.message == "CC's core did not answer in time. Nothing was read.")
        #expect(model.screen.page?.notice?.button?.label == "Retry")
    }

    // MARK: - The sources

    @Test func boardMintAndAdminReadEachHaveOnePlace() throws {
        let mint = try OnlyTheConfirmationWritesTests.naming(#""board\.mint""#)
        #expect(mint == ["CCCoreLink/BoardWrite.swift"])
        let mintMethod = try OnlyTheConfirmationWritesTests.naming(#"BoardMint\.self"#)
        #expect(mintMethod == ["CCCoreLink/BoardWrite.swift", "CCCoreLink/Messages.swift"])
        let read = try OnlyTheConfirmationWritesTests.naming(#""admin\.read""#)
        #expect(read == ["CCCoreLink/AdminRead.swift"])
        let reads = try OnlyTheConfirmationWritesTests.naming(#"(^|[^A-Za-z0-9_])readAdmin\s*\("#)
        // CC-82: the guided setup's wait reads the machines too, until the connector's first call.
        #expect(reads == ["CCCoreLink/AdminRead.swift", "CCPairing/SetupLink.swift", "CCPairing/StudioLink.swift"])
        // CC-82: what a setup wrote, read in one place, for the Machines page and the wait.
        let setup = try OnlyTheConfirmationWritesTests.naming(#""setup\.read""#)
        #expect(setup == ["CCCoreLink/SetupRead.swift"])
        let setupReads = try OnlyTheConfirmationWritesTests.naming(#"(^|[^A-Za-z0-9_])readSetup\s*\("#)
        #expect(setupReads == ["CCCoreLink/SetupRead.swift", "CCPairing/SetupLink.swift"])
        // A credential the board made is made from the core's answer, and copied by the sheet
        // that shows it: nowhere else.
        let made = try OnlyTheConfirmationWritesTests.naming(#"(^|[^A-Za-z0-9_])MadeCredential\s*\("#)
        #expect(made == ["CCFixtures/AdminFixtures.swift", "CCPairing/WriteLink.swift", "CCStudioModel/Decisions/AdminChange.swift"])
        let copies = try OnlyTheConfirmationWritesTests.naming(#"\.copySecret\s*\("#)
        #expect(copies == ["CCStudioModel/Decisions/WriteConfirmation.swift"])
    }
}
