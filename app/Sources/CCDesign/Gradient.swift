import CCTokens
import SwiftUI

// The gradient tokens drawn as CSS draws linear-gradient(): the angle points the way the
// gradient runs, 0deg up and 90deg to the right, along a line long enough that the
// corners take the first and the last colour, and the colours between the stops are
// mixed in sRGB. SwiftUI mixes them in a perceptual space of its own, which puts
// gradient-hero's middle at (69, 115, 250) where CSS has (82, 89, 248), so each gradient
// is given to it with the stops CSS draws between the token's (CCLinearGradient.cssStops).

extension LinearGradient {
    /// A gradient token in a box of a size, in a theme.
    public static func cc(_ token: CCGradientToken, theme: CCTheme, size: CGSize) -> LinearGradient {
        let value = token.value[theme]
        let (start, end) = ccEndpoints(angle: value.angle, size: size)
        let stops = value.cssStops().map { Gradient.Stop(color: .cc($0.color), location: $0.location) }
        return LinearGradient(stops: stops, startPoint: start, endPoint: end)
    }

    /// Where CSS starts and ends a gradient at an angle, in a box of a size: on the line
    /// through the centre, so that the line through each end and square to it meets a
    /// corner.
    static func ccEndpoints(angle: Double, size: CGSize) -> (start: UnitPoint, end: UnitPoint) {
        let radians = angle * .pi / 180
        let (dx, dy) = (sin(radians), -cos(radians))
        let width = max(Double(size.width), .leastNonzeroMagnitude)
        let height = max(Double(size.height), .leastNonzeroMagnitude)
        // Half the gradient line, as a fraction of the width and of the height.
        let half = (abs(width * dx) + abs(height * dy)) / 2
        let start = UnitPoint(x: 0.5 - dx * half / width, y: 0.5 - dy * half / height)
        let end = UnitPoint(x: 0.5 + dx * half / width, y: 0.5 + dy * half / height)
        return (start, end)
    }
}

/// A gradient token filling its frame, in the theme of the colour scheme it is drawn in.
public struct CCGradientFill: View {
    public let token: CCGradientToken

    @Environment(\.colorScheme) private var colorScheme

    public init(_ token: CCGradientToken) {
        self.token = token
    }

    public var body: some View {
        GeometryReader { proxy in
            LinearGradient.cc(token, theme: CCTheme(colorScheme), size: proxy.size)
        }
    }
}
