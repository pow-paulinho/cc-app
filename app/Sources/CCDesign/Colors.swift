import AppKit
import CCTokens
import SwiftUI

// The colour, length, number and duration tokens as AppKit and SwiftUI values. The
// generated namespaces (CCColor, CCNSColor, CCRadius, CCSpace, CCType, CCMotion, CCLayer)
// are built from these.

extension CCTheme {
    /// The theme an appearance draws in: dark for the dark appearances (vibrant and high
    /// contrast included), light for every other.
    public init(_ appearance: NSAppearance) {
        self = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }

    /// The theme of a SwiftUI colour scheme.
    public init(_ colorScheme: ColorScheme) {
        self = colorScheme == .dark ? .dark : .light
    }
}

extension NSColor {
    /// A colour token as a dynamic colour: its light value in a light appearance and its
    /// dark value in a dark one, resolved whenever it is drawn.
    public static func cc(_ token: CCColorToken) -> NSColor {
        let value = token.value
        return NSColor(name: "cc." + token.rawValue) { appearance in
            .cc(value[CCTheme(appearance)])
        }
    }

    /// A colour of the tokens, in sRGB.
    public static func cc(_ color: CCRGBA) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.red) / CGFloat(UInt8.max),
            green: CGFloat(color.green) / CGFloat(UInt8.max),
            blue: CGFloat(color.blue) / CGFloat(UInt8.max),
            alpha: CGFloat(color.alpha)
        )
    }
}

extension Color {
    /// A colour token as a SwiftUI colour that follows the appearance it is drawn in.
    public static func cc(_ token: CCColorToken) -> Color {
        Color(nsColor: .cc(token))
    }

    /// A colour of the tokens, in sRGB.
    public static func cc(_ color: CCRGBA) -> Color {
        Color(
            .sRGB,
            red: Double(color.red) / Double(UInt8.max),
            green: Double(color.green) / Double(UInt8.max),
            blue: Double(color.blue) / Double(UInt8.max),
            opacity: color.alpha
        )
    }
}

extension CGFloat {
    /// A length token, in points: a CSS px is a point.
    public static func cc(_ token: CCLengthToken) -> CGFloat {
        CGFloat(token.value.light)
    }
}

extension Double {
    /// A number token: a line height, a weight, a layer.
    public static func cc(_ token: CCNumberToken) -> Double {
        token.value.light
    }

    /// A duration token, in seconds, as TimeInterval counts them.
    public static func cc(_ token: CCDurationToken) -> Double {
        token.value.light
    }
}
