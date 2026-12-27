import CCFixtures
import CCForMacUI
import CCStudioModel
import Testing

/// The Office's keys (CC-55), in ``WindowTests``, whose tests run one at a time: Tab goes round
/// the window's controls in reading order, the sidebar's, then the Office's room by room, each
/// room's from its sign, desk by desk with each desk's bubble after it, to its tray, and then the
/// person's own office's papers; and Space on each control does one thing, the Office's controls
/// each opening the place the layout gave them. The Studio under test records each press and
/// changes nothing.
extension WindowTests {
    @Test func tabWalksTheOfficeRoomByRoomAndEachControlOpensItsPlace() async throws {
        guard try fullKeyboardAccess() else { return }
        // One room; two rooms side by side, which the keyboard takes one at a time; and a room
        // with no desk.
        for name in ["one-board", "read-failed", "nothing-in-progress"] {
            let state = try #require(OfficeFixtures.state(named: name))
            let studio = RecordedStudio(state)
            #expect(studio.screen.world?.world == .office, "\(name)")
            let expected = readingOrder(of: studio.screen)
            try await withStudio(studio, named: "the Office, \(name)") { keys in
                let walked = await walk(studio, with: keys, pressing: .space, stops: expected.count)
                check(walked, against: expected, in: "the Office, \(name)")
            }
        }
    }
}
