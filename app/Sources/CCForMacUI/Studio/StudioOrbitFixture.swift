import CCDesign
import CCFixtures
import CCStudioModel
import SwiftUI

/// Orbit (CC-56) in each state the task names, as the Studio's window draws it in the room's
/// place: one board, three boards, a board whose read failed beside one whose key stopped
/// working, empty rings, crowded rings, twelve boards, more than the smallest window has room
/// for, and the questions of the sessions the person started, which the top bar counts (CC-67).
/// Through the app's own model and presenters; the data is ``OrbitFixtures``', which the tests on
/// Linux place.
public enum CCStudioOrbit {
    /// The Studio's window, named for Orbit.
    public static let screen = CCScreen(
        id: "studio-orbit", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    /// Every state, light and dark, at the window's smallest size and the catalog's wide one.
    public static let entry = CCCatalogEntry(
        screen: screen,
        states: OrbitFixtures.all.map { fixture in
            CCCatalogState(fixture.name) { CCStudioView(model: CCStudioStates.model(fixture.state)) }
        },
        showsFocus: true)

    /// The sizes Orbit's picture is made of, from the design system's tokens: those the tests on
    /// Linux place it with.
    public static let metrics = OrbitWorld.metrics

    /// The field Orbit's picture has in a Studio window whose screen is `size` points: the panel,
    /// beside the sidebar and inside the panel's space-3 inset, under the world's top bar and its
    /// rule.
    public static func field(in size: CGSize) -> OrbitSize {
        OrbitWorld.field(
            in: CGSize(width: size.width - CCStudioPage.sidebarWidth - CCSpace.space3, height: size.height - 2 * CCSpace.space3))
    }
}
