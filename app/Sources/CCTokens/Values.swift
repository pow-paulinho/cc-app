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

    /// The colour `fraction` of the way from this one to `other`, as CSS mixes the stops of
    /// a gradient: in sRGB as its bytes hold it, not in linear light or a perceptual space,
    /// with each colour premultiplied by its alpha, and rounded to bytes.
    public func mixed(with other: CCRGBA, at fraction: Double) -> CCRGBA {
        let alpha = self.alpha + (other.alpha - self.alpha) * fraction
        func channel(_ from: UInt8, _ to: UInt8) -> UInt8 {
            guard alpha > 0 else { return 0 }
            let start = Double(from) * self.alpha
            let premultiplied = start + (Double(to) * other.alpha - start) * fraction
            return UInt8(min(Double(UInt8.max), max(0, (premultiplied / alpha).rounded())))
        }
        return CCRGBA(
            red: channel(red, other.red), green: channel(green, other.green), blue: channel(blue, other.blue),
            alpha: alpha)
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

    /// The stops, with `steps` spans between each two of them, each new stop the colour CSS
    /// draws there (``CCRGBA/mixed(with:at:)``). A renderer that mixes colours its own way
    /// between stops, as SwiftUI does in a perceptual space, then draws the gradient as CSS
    /// does, to within a level of each channel.
    public func cssStops(steps: Int = 16) -> [CCGradientStop] {
        guard let last = stops.last, steps > 1 else { return stops }
        var expanded: [CCGradientStop] = []
        for (from, to) in zip(stops, stops.dropFirst()) {
            for step in 0..<steps {
                let fraction = Double(step) / Double(steps)
                expanded.append(
                    CCGradientStop(
                        color: from.color.mixed(with: to.color, at: fraction),
                        location: from.location + (to.location - from.location) * fraction))
            }
        }
        expanded.append(last)
        return expanded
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
