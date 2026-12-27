import AppKit
import CCStudioModel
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

    /// Gives a world's control focus as the world shows again, Back having closed the page it
    /// opened, as a room's row is given it, and only while Full Keyboard Access lets Tab reach
    /// controls, as the room does (CC-56). A world keeps focus of its own, keyed on what it
    /// draws, not on the window's ``StudioFocus``: several of its controls can open the same
    /// place (CC-50's lesson). `place`, the place the control opens, stands for it in
    /// ``CCStudioFocusTrace``.
    ///
    /// Here, outside the worlds' folder, since a world names nothing of AppKit's application.
    func settleWorldFocus<Stop: Hashable>(
        on wanted: Stop, opening place: Place, get: () -> Stop?, set: (Stop?) -> Void
    ) async {
        guard NSApplication.shared.isFullKeyboardAccessEnabled else { return }
        await settleFocus(
            on: .row(place), get: { get() == wanted ? .row(place) : nil }, set: { set($0 == nil ? nil : wanted) })
    }
}
