import Foundation

// The logos and the icons as data: each element as its SVG file has it, the path data
// unchanged. CCDesign draws them as SwiftUI shapes; this file reads the path data, in
// Foundation only, so Linux tests check every path the app draws.

/// A drawing in its viewBox's units: (0, 0) at the top left, y growing down.
public struct CCVectorArt: Sendable, Hashable {
    public let width: Double
    public let height: Double
    public let elements: [CCVectorElement]

    public init(width: Double, height: Double, elements: [CCVectorElement]) {
        self.width = width
        self.height = height
        self.elements = elements
    }
}

/// One <path> or <circle>, with the paint it has once its groups' paint is applied.
public struct CCVectorElement: Sendable, Hashable {
    public enum Geometry: Sendable, Hashable {
        /// An SVG path: its `d`, exactly as the file has it.
        case path(String)
        case circle(cx: Double, cy: Double, r: Double)
    }

    public let geometry: Geometry
    /// The fill, or nil for fill="none". SVG paints the fill first, then the stroke.
    public let fill: CCVectorPaint?
    public let stroke: CCVectorStroke?

    public init(geometry: Geometry, fill: CCVectorPaint?, stroke: CCVectorStroke?) {
        self.geometry = geometry
        self.fill = fill
        self.stroke = stroke
    }

    /// The element's outline, in absolute commands.
    public func commands() throws -> [CCPathCommand] {
        switch geometry {
        case .path(let d):
            return try CCVectorPath.parse(d)
        case .circle(let cx, let cy, let r):
            // As SVG draws a circle: from its rightmost point, clockwise on screen.
            let start = CCPoint(x: cx + r, y: cy)
            let opposite = CCPoint(x: cx - r, y: cy)
            return [.move(to: start)]
                + CCVectorPath.arc(from: start, to: opposite, rx: r, ry: r, rotation: 0, largeArc: false, sweep: true)
                + CCVectorPath.arc(from: opposite, to: start, rx: r, ry: r, rotation: 0, largeArc: false, sweep: true)
                + [.close]
        }
    }
}

/// What an element is painted with: the colour of the text around it, as SVG's
/// currentColor, or a colour of its own.
public enum CCVectorPaint: Sendable, Hashable {
    case currentColor
    case color(CCRGBA)
}

public enum CCLineCap: String, Sendable, Hashable {
    case butt, round, square
}

public enum CCLineJoin: String, Sendable, Hashable {
    case miter, round, bevel
}

public struct CCVectorStroke: Sendable, Hashable {
    public let paint: CCVectorPaint
    /// In the viewBox's units: it scales with the drawing.
    public let width: Double
    public let lineCap: CCLineCap
    public let lineJoin: CCLineJoin

    public init(paint: CCVectorPaint, width: Double, lineCap: CCLineCap, lineJoin: CCLineJoin) {
        self.paint = paint
        self.width = width
        self.lineCap = lineCap
        self.lineJoin = lineJoin
    }
}

public struct CCPoint: Sendable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A path command with absolute points. Arcs become cubic curves.
public enum CCPathCommand: Sendable, Hashable {
    case move(to: CCPoint)
    case line(to: CCPoint)
    case quadCurve(to: CCPoint, control: CCPoint)
    case curve(to: CCPoint, control1: CCPoint, control2: CCPoint)
    case close
}

/// Reads SVG path data: every command of SVG 1.1, relative or absolute, with the
/// shorthand the format allows ("M1.5.5-2 3", arc flags written together).
public enum CCVectorPath {
    public struct ParseError: Error, Equatable, CustomStringConvertible {
        public let message: String
        /// Where in the path data, in bytes.
        public let offset: Int

        public var description: String { "\(message), at byte \(offset)" }
    }

    public static func parse(_ data: String) throws -> [CCPathCommand] {
        var scanner = ByteScanner(bytes: Array(data.utf8))
        var commands: [CCPathCommand] = []
        var current = CCPoint(x: 0, y: 0)
        var subpathStart = current
        var command: UInt8?
        // The second control point of the last cubic, or the control point of the last
        // quadratic, which S and T reflect.
        var lastCubicControl: CCPoint?
        var lastQuadControl: CCPoint?
        var closed = false

        func point(_ x: Double, _ y: Double, relative: Bool) -> CCPoint {
            relative ? CCPoint(x: current.x + x, y: current.y + y) : CCPoint(x: x, y: y)
        }
        func reflect(_ control: CCPoint?) -> CCPoint {
            guard let control else { return current }
            return CCPoint(x: 2 * current.x - control.x, y: 2 * current.y - control.y)
        }

        while true {
            scanner.skipSeparators()
            guard let byte = scanner.peek() else { break }
            if ByteScanner.isCommand(byte) {
                command = byte
                scanner.advance()
            } else if command == nil {
                throw ParseError(message: "path data must start with a command", offset: scanner.offset)
            } else if command == UInt8(ascii: "Z") || command == UInt8(ascii: "z") {
                throw ParseError(message: "a number follows Z", offset: scanner.offset)
            }
            guard let letter = command else { break }
            if commands.isEmpty, letter != UInt8(ascii: "M"), letter != UInt8(ascii: "m") {
                throw ParseError(message: "path data must start with a moveto", offset: scanner.offset)
            }
            let relative = letter >= UInt8(ascii: "a")
            // After Z, a command other than a moveto starts its subpath where the last one started.
            if closed, letter != UInt8(ascii: "M"), letter != UInt8(ascii: "m") {
                commands.append(.move(to: current))
            }
            closed = false
            var cubicControl: CCPoint?
            var quadControl: CCPoint?

            switch letter | 0x20 {  // lowercased
            case UInt8(ascii: "m"):
                let to = point(try scanner.number(), try scanner.number(), relative: relative)
                commands.append(.move(to: to))
                current = to
                subpathStart = to
                // Coordinates after a moveto are linetos.
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "l"):
                current = point(try scanner.number(), try scanner.number(), relative: relative)
                commands.append(.line(to: current))
            case UInt8(ascii: "h"):
                let x = try scanner.number()
                current = CCPoint(x: relative ? current.x + x : x, y: current.y)
                commands.append(.line(to: current))
            case UInt8(ascii: "v"):
                let y = try scanner.number()
                current = CCPoint(x: current.x, y: relative ? current.y + y : y)
                commands.append(.line(to: current))
            case UInt8(ascii: "c"):
                let control1 = point(try scanner.number(), try scanner.number(), relative: relative)
                let control2 = point(try scanner.number(), try scanner.number(), relative: relative)
                let to = point(try scanner.number(), try scanner.number(), relative: relative)
                commands.append(.curve(to: to, control1: control1, control2: control2))
                cubicControl = control2
                current = to
            case UInt8(ascii: "s"):
                let control1 = reflect(lastCubicControl)
                let control2 = point(try scanner.number(), try scanner.number(), relative: relative)
                let to = point(try scanner.number(), try scanner.number(), relative: relative)
                commands.append(.curve(to: to, control1: control1, control2: control2))
                cubicControl = control2
                current = to
            case UInt8(ascii: "q"):
                let control = point(try scanner.number(), try scanner.number(), relative: relative)
                let to = point(try scanner.number(), try scanner.number(), relative: relative)
                commands.append(.quadCurve(to: to, control: control))
                quadControl = control
                current = to
            case UInt8(ascii: "t"):
                let control = reflect(lastQuadControl)
                let to = point(try scanner.number(), try scanner.number(), relative: relative)
                commands.append(.quadCurve(to: to, control: control))
                quadControl = control
                current = to
            case UInt8(ascii: "a"):
                let rx = try scanner.number()
                let ry = try scanner.number()
                let rotation = try scanner.number()
                let largeArc = try scanner.flag()
                let sweep = try scanner.flag()
                let to = point(try scanner.number(), try scanner.number(), relative: relative)
                commands += arc(from: current, to: to, rx: rx, ry: ry, rotation: rotation, largeArc: largeArc, sweep: sweep)
                current = to
            case UInt8(ascii: "z"):
                commands.append(.close)
                current = subpathStart
                closed = true
            default:
                throw ParseError(message: "unknown command", offset: scanner.offset)
            }
            lastCubicControl = cubicControl
            lastQuadControl = quadControl
        }
        return commands
    }

    /// An elliptical arc as cubic curves of 90° or less, by the endpoint-to-centre
    /// conversion of the SVG specification (implementation notes F.6.5 and F.6.6).
    public static func arc(
        from start: CCPoint, to end: CCPoint, rx: Double, ry: Double, rotation: Double, largeArc: Bool, sweep: Bool
    ) -> [CCPathCommand] {
        if start == end { return [] }
        var rx = abs(rx)
        var ry = abs(ry)
        if rx == 0 || ry == 0 { return [.line(to: end)] }
        let phi = rotation * .pi / 180
        let (cosPhi, sinPhi) = (cos(phi), sin(phi))
        let dx = (start.x - end.x) / 2
        let dy = (start.y - end.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let coefficient = (largeArc == sweep ? -1.0 : 1.0) * max(0, numerator / denominator).squareRoot()
        let cxPrime = coefficient * rx * y1 / ry
        let cyPrime = -coefficient * ry * x1 / rx
        let cx = cosPhi * cxPrime - sinPhi * cyPrime + (start.x + end.x) / 2
        let cy = sinPhi * cxPrime + cosPhi * cyPrime + (start.y + end.y) / 2

        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let ux = (x1 - cxPrime) / rx
        let uy = (y1 - cyPrime) / ry
        let vx = (-x1 - cxPrime) / rx
        let vy = (-y1 - cyPrime) / ry
        let theta = angle(1, 0, ux, uy)
        var delta = angle(ux, uy, vx, vy)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }

        // A point of the unit circle, mapped onto the ellipse.
        func map(_ x: Double, _ y: Double) -> CCPoint {
            CCPoint(x: cx + rx * cosPhi * x - ry * sinPhi * y, y: cy + rx * sinPhi * x + ry * cosPhi * y)
        }
        let segments = max(1, Int((abs(delta) / (.pi / 2) - 1e-9).rounded(.up)))
        let step = delta / Double(segments)
        let handle = 4 / 3 * tan(step / 4)
        var commands: [CCPathCommand] = []
        for index in 0..<segments {
            let a1 = theta + Double(index) * step
            let a2 = a1 + step
            let control1 = map(cos(a1) - handle * sin(a1), sin(a1) + handle * cos(a1))
            let control2 = map(cos(a2) + handle * sin(a2), sin(a2) - handle * cos(a2))
            let to = index == segments - 1 ? end : map(cos(a2), sin(a2))
            commands.append(.curve(to: to, control1: control1, control2: control2))
        }
        return commands
    }

    struct ByteScanner {
        let bytes: [UInt8]
        var offset = 0

        init(bytes: [UInt8]) {
            self.bytes = bytes
        }

        static func isCommand(_ byte: UInt8) -> Bool {
            "MmLlHhVvCcSsQqTtAaZz".utf8.contains(byte)
        }

        func peek() -> UInt8? { offset < bytes.count ? bytes[offset] : nil }

        mutating func advance() { offset += 1 }

        mutating func skipSeparators() {
            while let byte = peek(), byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D || byte == 0x2C {
                advance()
            }
        }

        private func isDigit(_ byte: UInt8?) -> Bool {
            guard let byte else { return false }
            return byte >= 0x30 && byte <= 0x39
        }

        /// A number: an optional sign, digits with an optional point, and an optional exponent.
        mutating func number() throws -> Double {
            skipSeparators()
            let start = offset
            if peek() == UInt8(ascii: "+") || peek() == UInt8(ascii: "-") { advance() }
            var digits = 0
            while isDigit(peek()) {
                advance()
                digits += 1
            }
            if peek() == UInt8(ascii: ".") {
                advance()
                while isDigit(peek()) {
                    advance()
                    digits += 1
                }
            }
            guard digits > 0 else { throw ParseError(message: "a number was expected", offset: start) }
            if peek() == UInt8(ascii: "e") || peek() == UInt8(ascii: "E") {
                let mark = offset
                advance()
                if peek() == UInt8(ascii: "+") || peek() == UInt8(ascii: "-") { advance() }
                if isDigit(peek()) {
                    while isDigit(peek()) { advance() }
                } else {
                    offset = mark
                }
            }
            var text = String(decoding: bytes[start..<offset], as: UTF8.self)
            // Double(_:) wants a digit on each side of the point.
            text = text.replacingOccurrences(of: "-.", with: "-0.").replacingOccurrences(of: "+.", with: "0.")
            if text.hasPrefix(".") { text = "0" + text }
            if text.hasSuffix(".") { text += "0" }
            text = text.replacingOccurrences(of: ".e", with: ".0e").replacingOccurrences(of: ".E", with: ".0E")
            guard let value = Double(text), value.isFinite else {
                throw ParseError(message: "\(text) is not a number", offset: start)
            }
            return value
        }

        /// An arc flag: a single 0 or 1, which may run into what follows it.
        mutating func flag() throws -> Bool {
            skipSeparators()
            switch peek() {
            case UInt8(ascii: "0"):
                advance()
                return false
            case UInt8(ascii: "1"):
                advance()
                return true
            default:
                throw ParseError(message: "an arc flag, 0 or 1, was expected", offset: offset)
            }
        }
    }
}
