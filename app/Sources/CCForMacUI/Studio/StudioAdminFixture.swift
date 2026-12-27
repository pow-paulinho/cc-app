import CCFixtures
import CCStudioModel
import Foundation
import SwiftUI

/// An owner's administration as the catalog knows it (CC-41): the Studio's window with the
/// Settings page and the zone map signed in, and the Members and Machines pages signed out,
/// reading, listed, refused and after a ticket was made, each through the app's own model and
/// presenters. The data is ``AdminFixtures``', which the tests on Linux read too.
public enum CCAdminPages {
    public static let screen = CCScreen(
        id: "studio-admin", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    public static let entry = CCCatalogEntry(
        screen: screen,
        states: AdminFixtures.named.map { entry in
            CCCatalogState(entry.name) { CCStudioView(model: CCStudioStates.model(entry.state)) }
        },
        showsFocus: true)
}
