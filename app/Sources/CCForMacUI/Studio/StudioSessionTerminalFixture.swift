import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// A session's terminal (CC-61), which lies below the fold of the session's place in the Studio's
/// window, drawn alone on its canvas: the place's terminal slot, its terminal showing each of its
/// notices, as it does while no terminal runs in it. Opening, closing, detached, not listed,
/// herdr-core not running, the terminal ended, the core silent, an attach CC does not run, and
/// herdr-core's attach not started. None asks the core anything or starts anything. The whole
/// page is the studio-session entry's. The data is ``SessionTerminalFixtures``', which the tests
/// on Linux read too.
public enum CCSessionTerminalPages {
    public static let screen = CCScreen(
        id: "studio-session-terminal", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    /// Every notice, light and dark, at the window's smallest size and the catalog's wide one.
    public static let entry = CCCatalogEntry(
        screen: screen,
        states: SessionTerminalFixtures.all.map { fixture in
            CCCatalogState(fixture.name) { CCSessionTerminalPart(notice: fixture.notice) }
        },
        showsFocus: true)
}

/// The session's place's terminal slot, alone on the window's canvas, its terminal showing a
/// notice. As tall as the window, top first, as the page's scroll view shows it once scrolled to
/// it: it never rises into the band at the window's top (CC-44).
struct CCSessionTerminalPart: View {
    let notice: SessionTerminalNotice
    /// The slot of CC-60's session's place, claude working in herdr-core's terminal t3.
    private let slot: SessionTerminalSlot?

    @MainActor init(notice: SessionTerminalNotice) {
        self.notice = notice
        slot = CCStudioStates.model(SessionTerminalFixtures.page).screen.page?.terminal
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space6) {
            if let slot {
                StudioTerminalSlot(slot: slot)
            }
        }
        .padding(CCSpace.space6)
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .background(CCColor.canvas)
        .environment(\.studioSessionTerminal, .still(notice))
    }
}
