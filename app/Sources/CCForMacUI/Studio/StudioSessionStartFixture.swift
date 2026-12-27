import CCFixtures
import CCStudioModel
import CCTokens
import Foundation
import SwiftUI

/// A session's start through the gate as the catalog knows it (CC-60): its confirmation sheet
/// waiting for the person, waiting for Touch ID, starting, started, refused by the gate in
/// cycle's words, refused as something is at the worktree, its fetch failed with the origin/main
/// held offered, claude not run, no answer, and Start again; a task's page offering a start,
/// lacking what it needs, and offering Start again; and the session's place started, just started
/// and not heard of yet, refused, ended and with the core stopped, each through the app's own
/// model and presenters. Since CC-65, the sheet with the choice of Claude Code or Codex, each
/// chosen, and Start again with it; a task's page offering either; and a Codex session's place.
/// The data is ``SessionStartFixtures``', which the tests on Linux read too.
public enum CCSessionStartPages {
    public static let sheetScreen = CCScreen(
        id: "session-start-sheet", title: "Start a session", minimumSize: CCWriteSheetPage.size, isResizable: false)

    /// The confirmation sheet of a start, in each state.
    public static let sheets = CCCatalogEntry(
        screen: sheetScreen,
        states: SessionStartFixtures.sheets.map { fixture in
            CCCatalogState(fixture.name) { CCWriteSheetView(model: WriteFixtureModel(fixture)) }
        },
        showsFocus: true, ground: .bgSolid)

    public static let screen = CCScreen(
        id: "studio-session", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    /// A task's page with its Session part, and the session's place. CC-61: the place's terminal
    /// as it opens, which asks the core nothing; studio-session-terminal draws each of its words.
    public static let entry = CCCatalogEntry(
        screen: screen,
        states: SessionStartFixtures.named.map { entry in
            CCCatalogState(entry.name) {
                CCStudioView(model: CCStudioStates.model(entry.state)).environment(\.studioSessionTerminal, .still(.opening))
            }
        },
        showsFocus: true)
}
