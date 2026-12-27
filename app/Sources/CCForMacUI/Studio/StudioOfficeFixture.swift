import CCDesign
import CCFixtures
import CCStudioModel
import SwiftUI

/// The Studio's window in the Office (CC-55), in each state ``OfficeFixtures`` names: one board,
/// three boards, a board whose read failed, a board with nothing In Progress, a board with more
/// tasks than its room holds, more boards than the floor holds at the window's smallest, a board
/// whose key stopped working, a board not read yet, and the questions of the sessions the person
/// started among the papers of their own office (CC-67). Each is the Studio's window through the
/// app's own model and presenters; the tests on Linux lay the same states out.
public enum CCStudioOffice {
    public static let screen = CCScreen(
        id: "studio-office", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    public static let entry = CCCatalogEntry(
        screen: screen,
        states: OfficeFixtures.named.map { fixture in
            CCCatalogState(fixture.name) { CCStudioView(model: CCStudioStates.model(fixture.state)) }
        },
        showsFocus: true)

    /// The floor the Office has in a Studio window whose screen is `size` points: the panel,
    /// beside the sidebar and inside the panel's space-3 inset, in the Office's steps.
    public static func floor(in size: CGSize) -> OfficeLayout.Size {
        OfficeStep.size(
            CGSize(width: size.width - CCStudioPage.sidebarWidth - CCSpace.space3, height: size.height - 2 * CCSpace.space3))
    }
}
