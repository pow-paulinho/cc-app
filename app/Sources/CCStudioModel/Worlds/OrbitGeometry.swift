import Foundation

// Orbit's own geometry (CC-56), in Doubles: a world does not import CoreGraphics, whose members
// Foundation alone does not show on macOS (CC-43), and the layout is the same on Linux, where
// the tests place it, as on the Mac, where the view draws it. Swift passes a Double where
// SwiftUI asks for a CGFloat, and a CGFloat where a Double is asked, so the view hands these
// over as they are.

/// A point of Orbit's picture, in points from its top left corner, y growing down, as SwiftUI
/// lays views out.
public struct OrbitPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// How far it lies from `other`, in points.
    public func distance(to other: OrbitPoint) -> Double {
        ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot()
    }
}

/// A size, in points.
public struct OrbitSize: Equatable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// A rectangle of the picture: where a thing is drawn, its sides upright.
public struct OrbitRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// The rectangle of `size` whose centre is `centre`.
    public init(centre: OrbitPoint, size: OrbitSize) {
        self.init(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var centre: OrbitPoint { OrbitPoint(x: x + width / 2, y: y + height / 2) }
    public var size: OrbitSize { OrbitSize(width: width, height: height) }

    /// Whether it and `other` share any of their area, or come closer than `gap` to each other.
    public func overlaps(_ other: OrbitRect, gap: Double = 0) -> Bool {
        minX < other.maxX + gap && other.minX < maxX + gap && minY < other.maxY + gap && other.minY < maxY + gap
    }

    /// Whether it lies wholly inside `other`, its edges on the other's included.
    public func lies(inside other: OrbitRect) -> Bool {
        minX >= other.minX && maxX <= other.maxX && minY >= other.minY && maxY <= other.maxY
    }

    /// It, grown by `amount` on every side: shrunk, for an amount below zero.
    public func grown(by amount: Double) -> OrbitRect {
        OrbitRect(x: x - amount, y: y - amount, width: width + 2 * amount, height: height + 2 * amount)
    }

    /// The smallest rectangle that holds it and `other`.
    public func union(_ other: OrbitRect) -> OrbitRect {
        let left = min(minX, other.minX)
        let top = min(minY, other.minY)
        return OrbitRect(x: left, y: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
    }
}

/// An ellipse round the person, upright: a ring, or the orbit the boards sit on. Its angles are
/// in radians, clockwise from the top, where the board the person chose sits.
public struct OrbitEllipse: Equatable, Sendable {
    public let centre: OrbitPoint
    public let radiusX: Double
    public let radiusY: Double

    public init(centre: OrbitPoint, radiusX: Double, radiusY: Double) {
        self.centre = centre
        self.radiusX = radiusX
        self.radiusY = radiusY
    }

    /// The point of it at `angle`.
    public func point(at angle: Double) -> OrbitPoint {
        OrbitPoint(x: centre.x + radiusX * sin(angle), y: centre.y - radiusY * cos(angle))
    }

    /// The rectangle it fits in.
    public var frame: OrbitRect {
        OrbitRect(x: centre.x - radiusX, y: centre.y - radiusY, width: 2 * radiusX, height: 2 * radiusY)
    }

    /// The ellipse `share` of its size, round the same centre.
    func scaled(_ share: Double) -> OrbitEllipse {
        OrbitEllipse(centre: centre, radiusX: radiusX * share, radiusY: radiusY * share)
    }
}
