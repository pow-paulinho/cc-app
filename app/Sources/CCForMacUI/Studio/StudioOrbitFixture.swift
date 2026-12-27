import CCFixtures
import CCStudioModel
import SwiftUI

/// Orbit (CC-56) in each state the task names, as the Studio's window draws it in the room's
/// place: one board, three boards, a board whose read failed beside one whose key stopped
/// working, empty rings, crowded rings, and twelve boards, more than the smallest window has
/// room for. Through the app's own model and presenters; the data is ``OrbitFixtures``', which
/// the tests on Linux place.
public enum CCStudioOrbitPage {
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
}
