import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import SwiftUI

/// The Studio in each state the task names, with fixture data, through the app's own
/// model and presenters, at a pinned clock, locale and time zone: what the catalog draws,
/// and what the window tests open and press. The data is ``StudioFixtures``', which the
/// tests on Linux read too.
public enum CCStudioStates {
    public static let now = StudioFixtures.now
    public static let locale = StudioFixtures.locale
    public static let timeZone = StudioFixtures.timeZone
    /// The service the fixtures were built for: the app opens no console page (CC-41).
    public static let base = StudioFixtures.base
    public static let commitcycle = StudioFixtures.commitcycle
    public static let ccApp = StudioFixtures.ccApp

    /// Every state, by name, in the order the catalog draws them.
    public static let named = StudioFixtures.named

    /// The catalog's states: each a model of the app's, held in its state, whose controls do nothing.
    static let all: [CCCatalogState] = named.map { entry in
        CCCatalogState(entry.name) { CCStudioView(model: model(entry.state)) }
    }

    /// The app's model in a fixture state, at the fixtures' clock, locale and time zone,
    /// whose controls call `actions`. Its appearance is kept in memory unless a store is given.
    @MainActor
    public static func model(_ state: StudioState, actions: StudioActions = .none, appearance: AppearanceStore? = nil) -> StudioModel {
        StudioFixtures.model(state, actions: actions, appearance: appearance)
    }

    /// The state of a fixture, by name.
    public static func state(named name: String) -> StudioState? {
        StudioFixtures.state(named: name)
    }
}

/// The Studio's pages in each state the task names, a catalog entry for each kind of page:
/// a task, the board's access requests, its zones, its plans, a plan, its owners and its
/// settings (CC-34), each loading, read, read with long content, empty, not found,
/// unreachable, refused by the core and not paired any more. Each is the Studio's window with the page open over its board's room, through
/// the app's own model and presenters. The data is ``PageFixtures``', which the tests on
/// Linux read too.
public enum CCStudioPages {
    /// The screen of each kind of page: the Studio's window, named for the page.
    public static func screen(_ kind: PageFixtures.Kind) -> CCScreen {
        CCScreen(id: "studio-\(kind.rawValue)", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)
    }

    /// Every kind of page's entry, in the order the catalog draws them.
    public static let entries: [CCCatalogEntry] = PageFixtures.Kind.allCases.map { kind in
        CCCatalogEntry(
            screen: screen(kind),
            states: PageFixtures.named(kind).map { entry in
                CCCatalogState(entry.name) { CCStudioView(model: CCStudioStates.model(entry.state)) }
            },
            showsFocus: true)
    }
}
