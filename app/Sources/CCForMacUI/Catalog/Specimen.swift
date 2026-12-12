import CCDesign
import CCTokens
import SwiftUI

/// The token specimen: every colour, type style, spacing step, radius, shadow, gradient and
/// icon, and the logo, as the app draws them, in the theme of the window. Each page is a
/// state, so each picture stays legible at the screen's minimum size.
public enum CCSpecimen {
    public static let screen = CCScreen(
        id: "specimen", title: "Token specimen", minimumSize: CGSize(width: 1024, height: 768))

    public static let entry = CCCatalogEntry(screen: screen, states: [
        CCCatalogState("colours") { CCSpecimenColours() },
        CCCatalogState("type") { CCSpecimenType() },
        CCCatalogState("shapes") { CCSpecimenShapes() },
        CCCatalogState("icons") { CCSpecimenIcons() },
    ])

    /// A colour as the specimen labels it: #RRGGBB, and its opacity when it has one.
    static func label(_ color: CCRGBA) -> String {
        let hex = "#" + [color.red, color.green, color.blue].map { byte in
            let digits = String(byte, radix: 16, uppercase: true)
            return byte < 16 ? "0" + digits : digits
        }.joined()
        return color.isOpaque ? hex : "\(hex) · \(Int((color.alpha * 100).rounded()))%"
    }

    /// A number as the specimen labels it: up to two decimals, and none when it has none.
    static func label(_ number: Double) -> String {
        var text = String(format: "%.2f", number)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Splits a list into rows of a number of items, for a Grid.
    static func rows<Item>(_ items: [Item], of count: Int) -> [[Item]] {
        stride(from: 0, to: items.count, by: count).map { Array(items[$0..<min($0 + count, items.count)]) }
    }
}

// MARK: - Colours

struct CCSpecimenColours: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = CCTheme(colorScheme)
        CCPage("Colours", lede: "Every colour token, with its value in the \(theme.rawValue) theme.") {
            Grid(alignment: .leading, horizontalSpacing: CCSpace.space4, verticalSpacing: CCSpace.space3) {
                ForEach(CCSpecimen.rows(CCColorToken.allCases, of: 6), id: \.self) { row in
                    GridRow {
                        ForEach(row, id: \.self) { token in
                            CCColorSwatch(token: token, theme: theme)
                        }
                    }
                }
            }
        }
    }
}

struct CCColorSwatch: View {
    let token: CCColorToken
    let theme: CCTheme

    var body: some View {
        let chip = RoundedRectangle(cornerRadius: CCRadius.radiusXs)
        HStack(spacing: CCSpace.space2) {
            chip
                .fill(Color.cc(token))
                .overlay { chip.strokeBorder(CCColor.borderStrong) }
                .frame(width: CCSpace.space6, height: CCSpace.space6)
            VStack(alignment: .leading, spacing: 0) {
                Text(token.rawValue).ccTextStyle(.small, color: CCColor.textPrimary)
                Text(CCSpecimen.label(token.value[theme])).ccTextStyle(.small, color: CCColor.textSecondary)
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Type

struct CCSpecimenType: View {
    var body: some View {
        CCPage("Type", lede: "Every type style, and the four weights of Plus Jakarta Sans, as the app resolves them.") {
            HStack(alignment: .top, spacing: CCSpace.space10) {
                VStack(alignment: .leading, spacing: CCSpace.space4) {
                    ForEach(CCTypeStyleToken.allCases, id: \.self) { token in
                        CCTypeSample(style: CCTextStyle(token))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: CCSpace.space4) {
                    CCSectionTitle("Weights")
                    ForEach(CCFontFace.allCases, id: \.self) { face in
                        CCWeightSample(face: face)
                    }
                }
                .frame(width: 320, alignment: .leading)
            }
        }
    }
}

struct CCTypeSample: View {
    let style: CCTextStyle

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space1) {
            Text(Self.sample(style.token)).ccTextStyle(style).lineLimit(1)
            Text(details).ccTextStyle(.small, color: CCColor.textSecondary).lineLimit(1)
        }
    }

    /// The style's name and what it sets, and the font it resolves to here.
    private var details: String {
        let type = style.style
        var parts = [
            style.token.rawValue,
            "\(CCSpecimen.label(Double(style.size)))/\(CCSpecimen.label(Double(style.lineHeight)))",
            String(Int(type.weight.value.light)),
        ]
        if type.tracking != 0 { parts.append("\(type.tracking)em") }
        if type.uppercase { parts.append("caps") }
        parts.append(type.color?.rawValue ?? "no colour")
        parts.append(style.nsFont.fontName)
        return parts.joined(separator: " · ")
    }

    /// Copy of the kind the style sets in the app.
    static func sample(_ token: CCTypeStyleToken) -> String {
        switch token {
        case .h1: "Windows and pictures"
        case .h2: "Every screen opens as a window"
        case .h3: "Board pow/cc-app"
        case .h4: "CC-12 is in review"
        case .body: "The app shows what the board holds. It watches; it does not drive."
        case .small: "Updated two minutes ago, by the core"
        case .micro: "In review"
        case .mono: "task/CC-12-windows-and-pictures f17590b"
        }
    }
}

struct CCWeightSample: View {
    let face: CCFontFace

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space1) {
            if let font = CCFontRegistry.font(face, size: CCType.fsH3) {
                Text("Plus Jakarta Sans \(face.weight)")
                    .font(Font(font as CTFont))
                    .foregroundStyle(CCColor.textPrimary)
                // The name and the file on lines of their own: side by side they pass the column.
                Text(face.postScriptName).ccTextStyle(.small, color: CCColor.textSecondary)
                Text(face.fileName).ccTextStyle(.small, color: CCColor.textSecondary)
            } else {
                Text("\(face.postScriptName) does not resolve").ccTextStyle(.body, color: CCColor.danger)
            }
        }
        .lineLimit(1)
    }
}

// MARK: - Space, radius, shadow and gradient

struct CCSpecimenShapes: View {
    @Environment(\.colorScheme) private var colorScheme

    private static let spaces = CCLengthToken.allCases.filter { $0.group == .space }
    private static let radii = CCLengthToken.allCases.filter { $0.group == .radius }

    var body: some View {
        CCPage("Space, radius, shadow and gradient", lede: "Every spacing step and radius, and the shadows and gradients, drawn at their size.") {
            VStack(alignment: .leading, spacing: CCSpace.space8) {
                HStack(alignment: .top, spacing: CCSpace.space12) {
                    VStack(alignment: .leading, spacing: CCSpace.space2) {
                        CCSectionTitle("Space")
                        ForEach(Self.spaces, id: \.self) { token in
                            HStack(spacing: CCSpace.space3) {
                                Text("\(token.rawValue) · \(CCSpecimen.label(token.value.light))")
                                    .ccTextStyle(.small, color: CCColor.textSecondary)
                                    .frame(width: 96, alignment: .leading)
                                Rectangle()
                                    .fill(CCColor.primary)
                                    .frame(width: CGFloat.cc(token), height: CCSpace.space3)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: CCSpace.space6) {
                        VStack(alignment: .leading, spacing: CCSpace.space3) {
                            CCSectionTitle("Radius")
                            Grid(alignment: .leading, horizontalSpacing: CCSpace.space4, verticalSpacing: CCSpace.space4) {
                                ForEach(CCSpecimen.rows(Self.radii, of: 5), id: \.self) { row in
                                    GridRow {
                                        ForEach(row, id: \.self) { token in
                                            CCRadiusSample(token: token)
                                        }
                                    }
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: CCSpace.space3) {
                            CCSectionTitle("Gradient")
                            HStack(spacing: CCSpace.space4) {
                                ForEach(CCGradientToken.allCases, id: \.self) { token in
                                    CCGradientSample(token: token, theme: CCTheme(colorScheme))
                                }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: CCSpace.space3) {
                    CCSectionTitle("Shadow")
                    HStack(spacing: CCSpace.space6) {
                        ForEach(CCShadowToken.allCases, id: \.self) { token in
                            CCShadowSample(token: token)
                        }
                    }
                }
            }
        }
    }
}

struct CCRadiusSample: View {
    let token: CCLengthToken

    var body: some View {
        // As CSS draws a radius larger than half the box: no larger than half its height,
        // so radius-pill (9999) is a capsule. SwiftUI draws a larger one out of shape.
        let shape = RoundedRectangle(cornerRadius: min(CGFloat.cc(token), CCSpace.space12 / 2)) // no-raw-values: half the tile's height, as CSS clamps it
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            shape
                .fill(CCColor.primarySoft)
                .overlay { shape.strokeBorder(CCColor.primary) }
                .frame(width: CCSpace.space16, height: CCSpace.space12)
            VStack(alignment: .leading, spacing: 0) {
                Text(token.rawValue).ccTextStyle(.small, color: CCColor.textPrimary)
                Text(CCSpecimen.label(token.value.light)).ccTextStyle(.small, color: CCColor.textSecondary)
            }
            .lineLimit(1)
        }
        .frame(width: 112, alignment: .leading)
    }
}

struct CCGradientSample: View {
    let token: CCGradientToken
    let theme: CCTheme

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            CCGradientFill(token)
                .frame(width: 216, height: CCSpace.space12)
                .clipShape(RoundedRectangle(cornerRadius: CCRadius.radiusLg))
            Text("\(token.rawValue) · \(CCSpecimen.label(token.value[theme].angle))°")
                .ccTextStyle(.small, color: CCColor.textSecondary)
        }
    }
}

struct CCShadowSample: View {
    let token: CCShadowToken

    var body: some View {
        // The button tokens on a primary button's fill, under its label; the rest on a card.
        if token == .btnShadow || token == .btnHighlight {
            let shape = RoundedRectangle(cornerRadius: CCRadius.radiusButton)
            Text(token.rawValue)
                .ccTextStyle(.small, color: CCColor.ink50)
                .frame(width: 120, height: CCSpace.space10)
                .background {
                    shape
                        .fill(CCColor.primary)
                        .ccShadow(token, in: shape)
                }
        } else {
            let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
            Text(token.rawValue)
                .ccTextStyle(.small, color: CCColor.textPrimary)
                .frame(width: 120, height: CCSpace.space16)
                .background {
                    shape
                        .fill(CCColor.bgSolid)
                        .ccShadow(token, in: shape)
                }
        }
    }
}

// MARK: - Icons and the logo

struct CCSpecimenIcons: View {
    var body: some View {
        CCPage("Icons and the logo", lede: "Every Hugeicons icon the app bundles, and the logo from the design system's own files.") {
            VStack(alignment: .leading, spacing: CCSpace.space8) {
                VStack(alignment: .leading, spacing: CCSpace.space3) {
                    CCSectionTitle("Icons")
                    Grid(alignment: .leading, horizontalSpacing: CCSpace.space4, verticalSpacing: CCSpace.space4) {
                        ForEach(CCSpecimen.rows(CCIcon.allCases, of: 5), id: \.self) { row in
                            GridRow {
                                ForEach(row, id: \.self) { icon in
                                    HStack(spacing: CCSpace.space2) {
                                        CCIconView(icon)
                                            .foregroundStyle(CCColor.textPrimary)
                                            .frame(width: CCSpace.space6, height: CCSpace.space6)
                                        Text(icon.rawValue).ccTextStyle(.small, color: CCColor.textSecondary).lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: CCSpace.space3) {
                    CCSectionTitle("Logo")
                    HStack(alignment: .top, spacing: CCSpace.space6) {
                        CCLogoSample(logo: .logo, ground: CCColorToken.ink50)
                        CCLogoSample(logo: .logoOnDark, ground: CCColorToken.secondary)
                    }
                }
            }
        }
    }
}

/// A logo file on the ground it is drawn for, at two heights. The ground is the same in
/// both themes: the logo's colours are its file's, and each file has its own ground.
struct CCLogoSample: View {
    let logo: CCLogo
    let ground: CCColorToken

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            HStack(alignment: .center, spacing: CCSpace.space6) {
                logoView(height: CCSpace.space8)
                logoView(height: CCSpace.space5)
            }
            .padding(CCSpace.space6)
            .background(Color.cc(ground), in: tile)
            .overlay { tile.strokeBorder(CCColor.border) }
            Text("\(logo.rawValue).svg on \(ground.rawValue)").ccTextStyle(.small, color: CCColor.textSecondary)
        }
    }

    /// The logo at a height, as wide as its art's aspect makes it.
    private func logoView(height: CGFloat) -> some View {
        let aspect = CGFloat(logo.art.width / logo.art.height)
        return CCLogoView(logo).frame(width: height * aspect, height: height)
    }
}
