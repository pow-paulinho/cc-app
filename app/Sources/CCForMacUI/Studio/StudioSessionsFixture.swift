import CCFixtures
import CCStudioModel
import Foundation
import SwiftUI

/// This Mac's agent sessions as the catalog knows them (CC-57): the room with its Agent
/// sessions row and This Mac's line, and the sessions page of a board with no session, with
/// workers and Leads on two boards, with herdr-core stopped, while the core reads and once it
/// stopped, and with the board's checkout checked, refused and not chosen; and the sessions on
/// SSH machines (CC-64), a host read, unreachable, refused and not read in each way, two hosts,
/// the core reading them and stopped, with Machines and a name it refused; and Codex's sessions
/// beside Claude Code's (CC-65), with codex found: each through the app's own model and
/// presenters. The data is ``SessionsFixtures``', which the tests on Linux read too.
public enum CCSessionsPages {
    public static let screen = CCScreen(
        id: "studio-sessions", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    public static let entry = CCCatalogEntry(
        screen: screen,
        states: SessionsFixtures.named.map { entry in
            CCCatalogState(entry.name) { CCStudioView(model: CCStudioStates.model(entry.state)) }
        },
        showsFocus: true)
}
