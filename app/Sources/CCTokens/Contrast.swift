import Foundation

/// WCAG 2.1 contrast, measured the way the design system's README measures it.
public enum CCContrast {
    /// What a colour does on its ground, and the contrast that asks for (WCAG 2.1, AA).
    public enum Use: String, CaseIterable, Sendable {
        /// Text a person reads: 4.5:1.
        case body
        /// Large text, WCAG's 18pt or 14pt bold (24px, or 18.66px at 600 and up): 3:1.
        case large
        /// An icon that carries meaning: 3:1.
        case icon
        /// The focus outline, and any boundary a control is found by: 3:1.
        case focus
        /// Placeholders and disabled text, which carry nothing a person must read: no minimum.
        case nonEssential = "non-essential"

        /// The least contrast the use needs, or nil for none.
        public var minimum: Double? {
            switch self {
            case .body: 4.5
            case .large, .icon, .focus: 3
            case .nonEssential: nil
            }
        }
    }

    /// The relative luminance of an opaque sRGB colour, from 0 (black) to 1 (white).
    public static func luminance(_ color: CCRGBA) -> Double {
        func linear(_ channel: UInt8) -> Double {
            let value = Double(channel) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }

    /// `top` painted over `bottom`, as a browser composites it: in sRGB, by alpha, and
    /// rounded to the 8-bit channels a pixel has. #262626 at 25% over #0A0A0A is #111111.
    public static func composite(_ top: CCRGBA, over bottom: CCRGBA) -> CCRGBA {
        let alpha = top.alpha + bottom.alpha * (1 - top.alpha)
        guard alpha > 0 else { return CCRGBA(red: 0, green: 0, blue: 0, alpha: 0) }
        func mix(_ front: UInt8, _ back: UInt8) -> UInt8 {
            let value = (Double(front) * top.alpha + Double(back) * bottom.alpha * (1 - top.alpha)) / alpha
            return UInt8(min(255, max(0, value.rounded())))
        }
        return CCRGBA(
            red: mix(top.red, bottom.red), green: mix(top.green, bottom.green), blue: mix(top.blue, bottom.blue),
            alpha: alpha)
    }

    /// Layers painted from the bottom up. The bottom one must be opaque, so the result is.
    public static func flatten(_ layers: [CCRGBA]) -> CCRGBA? {
        guard let bottom = layers.first, bottom.isOpaque else { return nil }
        return layers.dropFirst().reduce(bottom) { composite($1, over: $0) }
    }

    /// The contrast ratio of a foreground on a background, from 1 to 21. A translucent
    /// foreground is composited over the background first; the background must be opaque.
    public static func ratio(_ foreground: CCRGBA, on background: CCRGBA) -> Double {
        precondition(background.isOpaque, "contrast is measured on an opaque background")
        let front = foreground.isOpaque ? foreground : composite(foreground, over: background)
        let (a, b) = (luminance(front), luminance(background))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
