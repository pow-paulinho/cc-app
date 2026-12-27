import AppKit
import SwiftUI

extension StudioFocusAnchor {
    /// Gives a world's control focus as the world shows again after Back closed the page the
    /// control opened (CC-55), as a room gives its row focus: only while Full Keyboard Access is
    /// on, where Tab reaches every control, and through ``settleFocus(on:get:set:reset:)``. A world
    /// names no AppKit (tools/guards/worlds): the Studio reads the setting for it.
    func settleWorldFocus(on wanted: StudioFocus, get: () -> StudioFocus?, set: (StudioFocus?) -> Void) async {
        guard NSApplication.shared.isFullKeyboardAccessEnabled else { return }
        await settleFocus(on: wanted, get: get, set: set)
    }
}
