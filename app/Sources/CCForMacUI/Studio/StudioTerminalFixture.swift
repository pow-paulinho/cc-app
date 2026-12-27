import CCDesign
import CCFixtures
import CCStudioModel
import SwiftUI

/// The Terminal (CC-63) in each state the task names, as the Studio's window draws it in the
/// room's place: one board, three boards, a board whose read failed beside one read, no session
/// on this Mac, many sessions, more than the table lists, this Mac's core stopped, and the
/// questions of the sessions the person started, above the table, beside a Lead's session that
/// waits, in the table alone (CC-67).
/// Through the app's own model and presenters; the data is ``TerminalFixtures``', which the tests
/// on Linux lay out.
public enum CCStudioTerminal {
    /// The Studio's window, named for the Terminal.
    public static let screen = CCScreen(
        id: "studio-terminal", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    /// Every state, light and dark, at the window's smallest size and the catalog's wide one.
    public static let entry = CCCatalogEntry(
        screen: screen,
        states: TerminalFixtures.all.map { fixture in
            CCCatalogState(fixture.name) { CCStudioView(model: CCStudioStates.model(fixture.state)) }
        },
        showsFocus: true)

    /// How many characters a line of the Terminal holds across in a Studio window whose screen is
    /// `size` points: the panel, beside the sidebar and inside the panel's space-3 inset, in the
    /// world's monospaced type. The tests on Linux lay the Terminal out at these widths.
    @MainActor public static func cells(in size: CGSize) -> Int {
        TerminalWorld.cells(
            across: size.width - CCStudioPage.sidebarWidth - CCSpace.space3, advance: TerminalWorld.advance)
    }
}
