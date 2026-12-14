import CCDesign
import CCTokens
import Foundation
import Testing

/// The design system's button: what each variant looks like in each state, against
/// components.css, and that every label it draws is a pair tools/tokens/pairs.json measures,
/// on each ground the app draws buttons on.
@Suite struct ButtonStyleTests {
    /// Where the app draws buttons, and which: a page (the pairing view), a card or the
    /// Studio's panel (This Mac, New task in the console, the empty room), and the room's
    /// toned line (Retry, Pair again).
    static let grounds: [(place: String, stack: [String], variants: [CCButtonStyle.Variant])] = [
        ("a page", ["canvas"], CCButtonStyle.Variant.allCases),
        ("a card or the Studio's panel", ["canvas", "bg-elev-1"], [.primary, .outline]),
        ("the room's warning line", ["canvas", "bg-elev-1", "warning-soft"], [.outline]),
        ("the room's danger line", ["canvas", "bg-elev-1", "danger-soft"], [.outline]),
    ]

    @Test func eachVariantLooksAsComponentsCSSDrawsIt() {
        // .btn-primary: the primary fill, the ink-50 label, raised. Under the pointer,
        // primary-press: primary-hover would put the label at 4.13:1 in dark.
        #expect(CCButtonLook.of(.primary, .rest) == CCButtonLook(fill: .primary, label: .ink50, border: nil, isRaised: true))
        #expect(CCButtonLook.of(.primary, .hover).fill == .primaryPress)
        // .btn-outline: transparent, border-strong, a text-secondary label; bg-elev-2 and text-primary under the pointer.
        #expect(CCButtonLook.of(.outline, .rest) == CCButtonLook(fill: nil, label: .textSecondary, border: .borderStrong, isRaised: false))
        #expect(CCButtonLook.of(.outline, .hover) == CCButtonLook(fill: .bgElev2, label: .textPrimary, border: .borderStrong, isRaised: false))
        // .btn-ghost: flat.
        #expect(CCButtonLook.of(.ghost, .rest) == CCButtonLook(fill: nil, label: .textSecondary, border: nil, isRaised: false))
        // .btn-danger: an outline in the danger colour, on danger-soft under the pointer.
        #expect(CCButtonLook.of(.danger, .rest) == CCButtonLook(fill: nil, label: .danger, border: .danger, isRaised: false))
        #expect(CCButtonLook.of(.danger, .hover).fill == .dangerSoft)
        // .btn:disabled lies flat on bg-elev-3; a disabled primary on primary-soft.
        for variant in [CCButtonStyle.Variant.outline, .ghost, .danger] {
            #expect(CCButtonLook.of(variant, .disabled) == CCButtonLook(fill: .bgElev3, label: .textMuted, border: .border, isRaised: false))
        }
        #expect(CCButtonLook.of(.primary, .disabled) == CCButtonLook(fill: .primarySoft, label: .primaryText, border: nil, isRaised: false))
        // .is-busy keeps the live surface of a primary and a danger, a confirm mid-flight; a
        // busy outline or ghost lies flat, as .btn:disabled draws it.
        for variant in [CCButtonStyle.Variant.primary, .danger] {
            #expect(CCButtonLook.of(variant, .busy) == CCButtonLook.of(variant, .rest), "\(variant)")
        }
        for variant in [CCButtonStyle.Variant.outline, .ghost] {
            #expect(CCButtonLook.of(variant, .busy) == CCButtonLook.of(variant, .disabled), "\(variant)")
        }
        // .btn is 38 high and .btn-sm 32, padded space-4 and space-3, at fs-small and fs-micro.
        #expect(CCButtonStyle.Size.regular.height == 38)
        #expect(CCButtonStyle.Size.small.height == CCSpace.space8)
        #expect(CCButtonStyle.Size.regular.padding == CCSpace.space4 && CCButtonStyle.Size.small.padding == CCSpace.space3)
        #expect(CCButtonStyle.Size.regular.fontSize == CCType.fsSmall && CCButtonStyle.Size.small.fontSize == CCType.fsMicro)
    }

    @Test func everyLabelIsAPairTheContrastTestsMeasure() throws {
        let data = try Data(contentsOf: repository.appendingPathComponent("tools/tokens/pairs.json"))
        let file = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let pairs = try #require(file["pairs"] as? [[String: Any]])
        let measured = Set(pairs.compactMap { pair -> String? in
            guard let color = pair["color"] as? String, let on = pair["on"] as? [String], let use = pair["use"] as? String
            else { return nil }
            return "\(color) on \(on.joined(separator: " + ")) as \(use)"
        })
        var checked = 0
        for ground in Self.grounds {
            for variant in ground.variants {
                for state in CCButtonLook.State.allCases {
                    let look = CCButtonLook.of(variant, state)
                    let stack = ground.stack + (look.fill.map { [$0.rawValue] } ?? [])
                    // A disabled button's label, and a busy one drawn as disabled, is exempt from
                    // WCAG's minimum (1.4.3, inactive components): it is measured, as text that
                    // is not essential.
                    let use = look == CCButtonLook.of(variant, .disabled) ? "non-essential" : "body"
                    let pair = "\(look.label.rawValue) on \(stack.joined(separator: " + ")) as \(use)"
                    checked += 1
                    #expect(measured.contains(pair), "\(variant) \(state) on \(ground.place): pairs.json has no \(pair)")
                }
            }
        }
        #expect(checked == 4 * 4 + 2 * 4 + 4 + 4)
    }
}
