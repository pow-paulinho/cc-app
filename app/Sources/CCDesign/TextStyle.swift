import AppKit
import CCTokens
import SwiftUI

/// A type style of tokens.json resolved to a font: `.ccTextStyle(.body)` in SwiftUI,
/// `attributes` in AppKit. The generated `CCTextStyle.h1` and the rest name them.
public struct CCTextStyle: Sendable, Hashable {
    public let token: CCTypeStyleToken

    public init(_ token: CCTypeStyleToken) {
        self.token = token
    }

    /// What the style sets, by token.
    public var style: CCTypeStyle { token.style }

    /// The size, in points.
    public var size: CGFloat { .cc(style.size) }

    /// The font: the bundled face by its PostScript name for a family the app bundles;
    /// otherwise the first family of the stack that is installed, then the system's own
    /// (font-mono is JetBrains Mono where it is installed, else the system's monospace).
    public var nsFont: NSFont {
        CCTextStyle.font(family: style.family.value.light, weight: Int(style.weight.value.light), size: size)
    }

    /// `nsFont`, for SwiftUI.
    public var font: Font { Font(nsFont as CTFont) }

    /// Letter spacing in points: the style's em tracking at its size.
    public var tracking: CGFloat { CGFloat(style.tracking) * size }

    /// The distance from one baseline to the next, in points.
    public var lineHeight: CGFloat { CGFloat(style.lineHeight.multiple) * size }

    /// What SwiftUI's lineSpacing adds between lines to reach the style's line height. A
    /// line height under the font's own (lh-tight, for h1) adds nothing: SwiftUI cannot
    /// set lines closer than the font does, and the font's own is used.
    public var lineSpacing: CGFloat {
        let font = nsFont
        return max(0, lineHeight - (font.ascender - font.descender + font.leading))
    }

    /// The text colour the style sets, if it sets one.
    public var color: Color? { style.color.map { Color.cc($0) } }

    /// The style as attributes for AppKit text: font, tracking, line height and colour.
    /// AppKit does not change case: uppercase the string for a style that sets it.
    public var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        var attributes: [NSAttributedString.Key: Any] = [
            .font: nsFont,
            .kern: tracking,
            .paragraphStyle: paragraph,
        ]
        if let color = style.color {
            attributes[.foregroundColor] = NSColor.cc(color)
        }
        return attributes
    }

    /// A family stack resolved as CSS would: the first family that is there.
    static func font(family: [String], weight: Int, size: CGFloat) -> NSFont {
        let systemWeight = NSFont.Weight(css: weight)
        for name in family {
            switch name {
            case "system-ui", "-apple-system", "sans-serif":
                return .systemFont(ofSize: size, weight: systemWeight)
            case "ui-monospace", "SFMono-Regular", "monospace":
                return .monospacedSystemFont(ofSize: size, weight: systemWeight)
            default:
                if let face = CCFontFace.allCases.first(where: { $0.family == name && $0.weight == weight }) {
                    if let font = CCFontRegistry.font(face, size: size) { return font }
                } else if let font = installed(family: name, weight: systemWeight, size: size) {
                    return font
                }
            }
        }
        return .systemFont(ofSize: size, weight: systemWeight)
    }

    /// A family the app does not bundle, if it is installed.
    private static func installed(family: String, weight: NSFont.Weight, size: CGFloat) -> NSFont? {
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue],
        ])
        guard let font = NSFont(descriptor: descriptor, size: size), font.familyName == family else { return nil }
        return font
    }
}

extension NSFont.Weight {
    /// The weight of a CSS font-weight: 400 is regular, 600 semibold.
    init(css weight: Int) {
        let scale: [(css: Int, weight: NSFont.Weight)] = [
            (100, .ultraLight), (200, .thin), (300, .light), (400, .regular), (500, .medium),
            (600, .semibold), (700, .bold), (800, .heavy), (900, .black),
        ]
        self = scale.min { abs($0.css - weight) < abs($1.css - weight) }!.weight
    }
}

extension View {
    /// Sets a type style: its font, tracking, line spacing and case, and its colour when
    /// it sets one.
    public func ccTextStyle(_ style: CCTextStyle) -> some View {
        modifier(CCTextStyleModifier(style: style))
    }
}

private struct CCTextStyleModifier: ViewModifier {
    let style: CCTextStyle

    @ViewBuilder
    func body(content: Content) -> some View {
        let styled = content
            .font(style.font)
            .tracking(style.tracking)
            .lineSpacing(style.lineSpacing)
            .textCase(style.style.uppercase ? .uppercase : nil)
        if let color = style.color {
            styled.foregroundStyle(color)
        } else {
            styled
        }
    }
}
