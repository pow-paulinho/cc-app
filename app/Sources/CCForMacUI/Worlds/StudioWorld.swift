import CCStudioModel
import SwiftUI

/// The world the Studio draws its boards in while it is not Rooms (CC-50), in the room's
/// place: every paired board at once, from the screen the Studio's presenter made of its
/// state. A world lays that screen out and emits intents, a place to open or a world to show,
/// which the Studio does. It reads nothing else and decides nothing: tools/guards/worlds reads
/// every file in this folder for what it imports and names.
///
/// Rooms draws nothing here: the window draws the room of the board shown, as it always has.
/// Each world this build has draws itself here, in its own view beside this one: the Office in
/// Office/ (CC-55), Orbit in Orbit/ (CC-56), and the Terminal in Terminal/ (CC-63).
struct StudioWorld: View {
    let screen: WorldScreen
    let emit: @MainActor (WorldIntent) -> Void
    /// The window's focus: a world's control takes it by what it is, never by the place it
    /// opens, which several of its controls can share (CC-50's lesson): `.office` of its spot in
    /// the Office, `.orbit` of its stop in Orbit, `.terminal` of its line or its cc> line in the
    /// Terminal.
    @FocusState.Binding var focus: StudioFocus?
    /// The place of the item that opened the page Back closed: it takes focus as the world
    /// shows again, as a room's row does.
    var returnTo: Place? = nil

    var body: some View {
        switch screen.world {
        case .rooms: EmptyView()
        // CC-55: every paired board as a room on one floor, and the person's own office.
        case .office: StudioOffice(screen: screen, emit: emit, focus: $focus, returnTo: returnTo)
        // CC-56: the person at the centre, every board round them, what needs them sooner
        // drawn closer.
        case .orbit: OrbitWorld(screen: screen, emit: emit, focus: $focus, returnTo: returnTo)
        // CC-63: every board's sessions in one table, driven by keys and a line of commands
        // that only open places.
        case .terminal: TerminalWorld(screen: screen, emit: emit, focus: $focus, returnTo: returnTo)
        }
    }
}
