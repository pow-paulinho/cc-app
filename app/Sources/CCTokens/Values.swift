// The value types of the generated tokens. tools/tokens/generate.ts writes the tokens
// themselves, into Generated/; these types only hold what it writes.

/// A token's value in the light theme and in the dark one.
public struct CCThemed<Value: Sendable & Hashable>: Sendable, Hashable {
    public let light: Value
    public let dark: Value

    public init(light: Value, dark: Value) {
        self.light = light
        self.dark = dark
    }

    public subscript(theme: CCTheme) -> Value {
        switch theme {
        case .light: light
        case .dark: dark
        }
    }
}

/// A colour in sRGB: 8-bit channels, as CSS writes them, and an alpha from 0 to 1.
public struct CCRGBA: Sendable, Hashable, CustomStringConvertible {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8
    public let alpha: Double

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var isOpaque: Bool { alpha == 1 }

    /// The colour as CSS writes it: #RRGGBB when opaque, rgba() otherwise.
    public var description: String {
        if isOpaque {
            return "#" + [red, green, blue].map { byte in
                let hex = String(byte, radix: 16, uppercase: true)
                return byte < 16 ? "0" + hex : hex
            }.joined()
        }
        return "rgba(\(red), \(green), \(blue), \(alpha))"
    }
}

/// A CSS cubic-bezier() easing curve.
public struct CCCubicBezier: Sendable, Hashable {
    public let x1: Double
    public let y1: Double
    public let x2: Double
    public let y2: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }
}

/// One layer of a CSS box-shadow, in points.
public struct CCShadowLayer: Sendable, Hashable {
    public let x: Double
    public let y: Double
    /// CSS's blur radius: a Gaussian blur whose standard deviation is half of it.
    public let blur: Double
    public let spread: Double
    public let color: CCRGBA
    /// An inset shadow is drawn inside the shape, not around it.
    public let inset: Bool

    public init(x: Double, y: Double, blur: Double, spread: Double, color: CCRGBA, inset: Bool) {
        self.x = x
        self.y = y
        self.blur = blur
        self.spread = spread
        self.color = color
        self.inset = inset
    }
}

/// A stop of a linear gradient, its location from 0 to 1.
public struct CCGradientStop: Sendable, Hashable {
    public let color: CCRGBA
    public let location: Double

    public init(color: CCRGBA, location: Double) {
        self.color = color
        self.location = location
    }
}

/// A CSS linear-gradient(): an angle in degrees, 0 pointing up and 90 to the right, and its stops.
public struct CCLinearGradient: Sendable, Hashable {
    public let angle: Double
    public let stops: [CCGradientStop]

    public init(angle: Double, stops: [CCGradientStop]) {
        self.angle = angle
        self.stops = stops
    }
}

/// A type style's line height: a token, or a multiple of the size that the style sets itself.
public enum CCLineHeight: Sendable, Hashable {
    case token(CCNumberToken)
    case multiple(Double)

    /// The line height as a multiple of the font size.
    public var multiple: Double {
        switch self {
        case .token(let token): token.value.light
        case .multiple(let multiple): multiple
        }
    }
}

/// What a type style sets, by token.
public struct CCTypeStyle: Sendable, Hashable {
    public let family: CCFontFamilyToken
    public let size: CCLengthToken
    public let lineHeight: CCLineHeight
    public let weight: CCNumberToken
    /// Letter spacing, in em: a fraction of the size.
    public let tracking: Double
    public let uppercase: Bool
    /// The text colour the style sets, if it sets one.
    public let color: CCColorToken?

    public init(
        family: CCFontFamilyToken, size: CCLengthToken, lineHeight: CCLineHeight, weight: CCNumberToken,
        tracking: Double, uppercase: Bool, color: CCColorToken?
    ) {
        self.family = family
        self.size = size
        self.lineHeight = lineHeight
        self.weight = weight
        self.tracking = tracking
        self.uppercase = uppercase
        self.color = color
    }

    /// The face the app bundles for this style, or nil when its family is not bundled
    /// (font-mono: JetBrains Mono where it is installed, else the system's monospace).
    public var face: CCFontFace? {
        let weight = Int(self.weight.value.light)
        return CCFontFace.allCases.first { $0.family == family.value.light.first && $0.weight == weight }
    }
}
