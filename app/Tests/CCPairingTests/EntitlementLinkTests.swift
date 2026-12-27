import CCBoardView
import CCCoreLink
import CCFixtures
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The organization's plan through the Studio's link (CC-42): the Settings page asks the core
/// for it only while someone is signed in, once each time the person or the generation changes;
/// signed out, nothing is asked and the page says how to sign in. A 401 ends the sign-in.
@MainActor @Suite struct EntitlementLinkTests {
    let board = AdminFixtures.board

    @Test func theSettingsPageReadsThePlanOnlyWhileSomeoneIsSignedIn() async throws {
        let core = AdminLinkTests.ListsCore([.entitlement: AdminFixtures.planRead])
        var state = StudioState(paired: [board], core: .running(version: "0.1.0"))
        state.open(.settings(board))
        let (link, model) = AdminLinkTests().linked(core, state: state)
        await link.adminReadsDone()
        // Signed out: nothing is asked, and the page's last part says how to sign in.
        #expect(core.reads.isEmpty)

        model.signedIn(AdminFixtures.signedIn)
        await link.adminReadsDone()
        #expect(core.reads == ["pow/commitcycle entitlement"])
        #expect(model.state.admin[board]?.entitlement == AdminFixtures.planRead)

        // ⌘R reads it again; the room under it reads nothing.
        model.asked(board)
        await link.adminReadsDone()
        #expect(core.reads.count == 2)
        model.back()
        await link.adminReadsDone()
        #expect(core.reads.count == 2)

        // Back on Settings it is read again; signed out before its answer comes, the answer is
        // not kept. Signed out, nothing more is asked.
        model.open(.settings(board))
        model.signedIn(nil)
        await link.adminReadsDone()
        #expect(core.reads.count == 3)
        #expect(model.state.admin[board]?.entitlement == nil)
        model.back()
        model.open(.settings(board))
        await link.adminReadsDone()
        #expect(core.reads.count == 3)
        #expect(model.state.page == .settings(board) && model.state.adminShown == nil)
    }

    @Test func aSessionTheBoardNoLongerTakesEndsTheSignIn() async throws {
        let ended = AdminRead.Answer(
            board: board.description, list: .entitlement, status: .refused, http: 401, message: AdminFixtures.sessionEnded)
        let core = AdminLinkTests.ListsCore([.entitlement: ended])
        var state = StudioState(paired: [board], core: .running(version: "0.1.0"))
        state.signedIn = AdminFixtures.signedIn
        state.open(.settings(board))
        final class Heard { var said: [String] = [] }
        let heard = Heard()
        let (link, model) = AdminLinkTests().linked(core, state: state)
        // Heard before the read's answer comes, which waits for this test to yield.
        model.onSessionEnded = { heard.said.append($0) }
        await link.adminReadsDone()
        #expect(core.reads == ["pow/commitcycle entitlement"])
        #expect(heard.said == [AdminFixtures.sessionEnded])
        #expect(model.state.admin[board]?.entitlement?.status == .refused)
    }
}
