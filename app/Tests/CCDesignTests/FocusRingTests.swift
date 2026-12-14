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
            return try #require(Pixels(view.environment(\.colorScheme, .light), width: 60, height: 60))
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
}
