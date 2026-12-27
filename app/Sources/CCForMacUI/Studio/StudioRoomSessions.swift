import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The room's Agent sessions (CC-57): one row in a card of its own, which opens the board's
/// sessions page, where this Mac's sessions in its checkouts are listed and its checkout on this
/// Mac is chosen. Every board has it, read or not.
struct StudioRoomSessions: View {
    let room: Room
    let actions: StudioActions
    /// The window's focus, which the row takes as the room's other rows do.
    @FocusState.Binding var focus: StudioFocus?
    /// Where the row lies, when Back returns to it.
    let anchor: StudioFocusAnchor?

    var body: some View {
        if let sessions = room.sessions {
            StudioCard {
                StudioLinkButton(
                    row: sessions, icon: .computerTerminal01, isFirst: true, isFocused: focus == .row(sessions.place), anchor: anchor
                ) {
                    actions.open(sessions.place)
                }
                .focused($focus, equals: .row(sessions.place))
            }
        }
    }
}
