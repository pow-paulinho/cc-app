import AppKit
import CCDesign
import CCTokens
import Foundation
import SwiftUI
import Testing

/// The design system's focus, as `ccFocusRing` draws it: app.css's outline, 2 points of
/// `primary` 2 points out from the control, and on every ground the app draws it on, a pair
/// tools/tokens/pairs.json measures at 3:1. On the main actor, where SwiftUI draws.
@MainActor @Suite struct FocusRingTests {
    /// Where the app draws the outline, and in which colour.
    static let grounds: [(place: String, color: CCColorToken, stack: [String])] = [
        ("the canvas: the Studio's sidebar, the onboarding and the pairing view", .primary, ["canvas"]),
        ("the Studio's panel, and a card over the canvas", .primary, ["canvas", "bg-elev-1"]),
        ("a row of a card, over the row beside it under the pointer", .primary, ["canvas", "bg-elev-1", "bg-hover"]),
        ("the room's warning line", .primaryHover, ["canvas", "bg-elev-1", "warning-soft"]),
        ("the room's danger line", .primaryHover, ["canvas", "bg-elev-1", "danger-soft"]),
    ]

    @Test func theOutlineIsAppCSSs() {
        // app.css: `outline: 2px solid var(--primary); outline-offset: 2px`.
        #expect(CCFocusRing.width == 2)
        #expect(CCFocusRing.offset == 2)
        #expect(CCFocusRing.reach == 4)
        #expect(CCFocusRing.color == .primary)
        // Its corners are the control's grown by its reach, and a square control's stay square.
        let radius = CCRadius.radiusMd
        #expect(CCFocusRing.shape(around: radius).cornerSize == CGSize(width: radius + 4, height: radius + 4))
        #expect(CCFocusRing.shape(around: 0).cornerSize == .zero)
    }

    @Test func everyGroundIsAPairTheContrastTestsMeasure() throws {
        let data = try Data(contentsOf: repository.appendingPathComponent("tools/tokens/pairs.json"))
        let file = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let pairs = try #require(file["pairs"] as? [[String: Any]])
        let measured = Set(pairs.compactMap { pair -> String? in
            guard let color = pair["color"] as? String, let on = pair["on"] as? [String], pair["use"] as? String == "focus"
            else { return nil }
            return "\(color) on \(on.joined(separator: " + "))"
        })
        for ground in Self.grounds {
            let pair = "\(ground.color.rawValue) on \(ground.stack.joined(separator: " + "))"
            #expect(measured.contains(pair), "\(ground.place): pairs.json measures no \(pair) as focus")
        }
    }

    @Test func theOutlineLiesTwoPointsOutAndIsTwoPointsWide() throws {
        guard #available(macOS 14, *) else { return }
        // A 40-point control, square, in text-primary, in the middle of 60 points: it runs
        // from 10 to 50, and draws something whether it has focus or not.
        func drawn(focused: Bool, color: CCColorToken? = nil) throws -> Pixels {
            let control = Rectangle().fill(CCColor.textPrimary).frame(width: 40, height: 40)
                .ccFocusRing(cornerRadius: 0, isFocused: focused)
            let view = color.map { AnyView(control.ccFocusRingColor($0)) } ?? AnyView(control)
            // Round whatever has focus, as the keyboard shows it, whatever the app shows now.
            let shown = view.environment(\.colorScheme, .light).environment(\.ccFocusOutline, .everywhere)
            return try #require(Pixels(shown, width: 60, height: 60))
        }
        let primary = CCColorToken.primary.value.light
        let control = CCColorToken.textPrimary.value.light
        let pixels = try drawn(focused: true)
        // The outline from 6 to 8 points out of the control's left edge, its top and its
        // right, nothing in the 2 points between it and the control, and nothing outside it.
        for at in [6, 7] {
            #expect(similar(pixels.color(x: at, y: 30), primary), "x \(at): \(pixels.color(x: at, y: 30))")
            #expect(similar(pixels.color(x: 30, y: at), primary), "y \(at): \(pixels.color(x: 30, y: at))")
            #expect(similar(pixels.color(x: 59 - at, y: 30), primary), "x \(59 - at): \(pixels.color(x: 59 - at, y: 30))")
        }
        for at in [4, 5, 8, 9] {
            #expect(pixels.color(x: at, y: 30).alpha == 0, "x \(at): \(pixels.color(x: at, y: 30))")
        }
        for at in [10, 30] {
            #expect(similar(pixels.color(x: at, y: 30), control), "x \(at): \(pixels.color(x: at, y: 30))")
        }
        // Without focus, the control and no outline.
        let unfocused = try drawn(focused: false)
        #expect(unfocused.color(x: 6, y: 30).alpha == 0, "x 6: \(unfocused.color(x: 6, y: 30))")
        #expect(similar(unfocused.color(x: 30, y: 30), control), "x 30: \(unfocused.color(x: 30, y: 30))")
        // In the colour a ground sets.
        let lifted = try drawn(focused: true, color: .primaryHover).color(x: 6, y: 30)
        #expect(similar(lifted, CCColorToken.primaryHover.value.light), "\(lifted)")
    }

    /// CC-76: a control that has focus draws the outline only where the app shows it: round
    /// whatever has focus once a key moved it, round a text being edited alone after a click,
    /// and round nothing as a window opens.
    @Test func aControlDrawsTheOutlineWhereTheAppShowsItRoundItsKind() {
        let afterAClick = CCFocusRing.Showing(roundControls: false, roundText: true)
        for showing in [CCFocusRing.Showing.everywhere, afterAClick, .nowhere] {
            #expect(!showing.shows(hasFocus: false, isText: false))
            #expect(!showing.shows(hasFocus: false, isText: true))
        }
        #expect(CCFocusRing.Showing.everywhere.shows(hasFocus: true, isText: false))
        #expect(CCFocusRing.Showing.everywhere.shows(hasFocus: true, isText: true))
        #expect(!afterAClick.shows(hasFocus: true, isText: false))
        #expect(afterAClick.shows(hasFocus: true, isText: true))
        #expect(!CCFocusRing.Showing.nowhere.shows(hasFocus: true, isText: false))
        #expect(!CCFocusRing.Showing.nowhere.shows(hasFocus: true, isText: true))
    }

    /// CC-76: the outline is drawn where the app shows it (``CCFocusOutline``), unless a view
    /// fixes where it shows; a control drawn on its own is no text being edited.
    @Test func theOutlineIsDrawnOnlyWhereItShows() throws {
        guard #available(macOS 14, *) else { return }
        // The pixel 6 points out of the control's left edge: the outline's, where it is drawn.
        func outline(_ showing: CCFocusRing.Showing?) throws -> CCRGBA {
            let control = Rectangle().fill(CCColor.textPrimary).frame(width: 40, height: 40)
                .ccFocusRing(cornerRadius: 0, isFocused: true)
            let view = control.environment(\.colorScheme, .light).environment(\.ccFocusOutline, showing)
            return try #require(Pixels(view, width: 60, height: 60)).color(x: 6, y: 30)
        }
        let primary = CCColorToken.primary.value.light
        let everywhere = try outline(.everywhere)
        #expect(similar(everywhere, primary), "\(everywhere)")
        let afterAClick = try outline(CCFocusRing.Showing(roundControls: false, roundText: true))
        #expect(afterAClick.alpha == 0, "\(afterAClick)")
        let nowhere = try outline(.nowhere)
        #expect(nowhere.alpha == 0, "\(nowhere)")
        // Fixed by no view, it follows the app's, put back as it was after.
        let app = CCFocusOutline.shared
        let before = app.showing
        defer { app.show(before) }
        app.show(.nowhere)
        let hidden = try outline(nil)
        #expect(hidden.alpha == 0, "\(hidden)")
        app.show(.everywhere)
        let shown = try outline(nil)
        #expect(similar(shown, primary), "\(shown)")
    }
}
