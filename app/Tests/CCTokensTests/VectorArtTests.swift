import CCTokens
import Foundation
import Testing

/// The shapes of an SVG source, in order: each <path>'s d and each <circle>, unread.
func shapes(inSVG source: String) throws -> [CCVectorElement.Geometry] {
    let element = try NSRegularExpression(pattern: #"<(path|circle)\b([^>]*?)/?>"#)
    let attribute = try NSRegularExpression(pattern: #"([a-z-]+)="([^"]*)""#)
    let text = source as NSString
    return try element.matches(in: source, range: NSRange(location: 0, length: text.length)).map {
        match -> CCVectorElement.Geometry in
        let name = text.substring(with: match.range(at: 1))
        let attributes = text.substring(with: match.range(at: 2)) as NSString
        var values: [String: String] = [:]
        for found in attribute.matches(in: attributes as String, range: NSRange(location: 0, length: attributes.length)) {
            values[attributes.substring(with: found.range(at: 1))] = attributes.substring(with: found.range(at: 2))
        }
        if name == "path" {
            return .path(try #require(values["d"]))
        }
        func number(_ key: String) throws -> Double { try #require(values[key].flatMap(Double.init)) }
        return .circle(cx: try number("cx"), cy: try number("cy"), r: try number("r"))
    }
}

/// Every point a command list visits, control points included.
func points(_ commands: [CCPathCommand]) -> [CCPoint] {
    commands.flatMap { command -> [CCPoint] in
        switch command {
        case .move(let to), .line(let to): [to]
        case .quadCurve(let to, let control): [control, to]
        case .curve(let to, let control1, let control2): [control1, control2, to]
        case .close: []
        }
    }
}

func distance(_ a: CCPoint, _ b: CCPoint) -> Double {
    ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
}

@Suite struct VectorPathTests {
    func point(_ x: Double, _ y: Double) -> CCPoint { CCPoint(x: x, y: y) }

    @Test func readsShorthandNumbers() throws {
        #expect(try CCVectorPath.parse("M1.5.5-2 3") == [.move(to: point(1.5, 0.5)), .line(to: point(-2, 3))])
        #expect(try CCVectorPath.parse("M1e1,-.5E1") == [.move(to: point(10, -5))])
        #expect(try CCVectorPath.parse("  M 0,0 L 1 1  ") == [.move(to: point(0, 0)), .line(to: point(1, 1))])
    }

    @Test func readsRelativeCommands() throws {
        let commands = try CCVectorPath.parse("m10 10l5 0h5v5H0V0zm1 1")
        #expect(commands == [
            .move(to: point(10, 10)), .line(to: point(15, 10)), .line(to: point(20, 10)), .line(to: point(20, 15)),
            .line(to: point(0, 15)), .line(to: point(0, 0)), .close, .move(to: point(11, 11)),
        ])
    }

    @Test func startsWhereTheSubpathStartedAfterClose() throws {
        let commands = try CCVectorPath.parse("M2 2L4 4ZL6 6")
        #expect(commands == [.move(to: point(2, 2)), .line(to: point(4, 4)), .close, .move(to: point(2, 2)), .line(to: point(6, 6))])
    }

    @Test func reflectsSmoothControlPoints() throws {
        let cubic = try CCVectorPath.parse("M0 0C0 10 10 10 10 0S20 -10 20 0")
        #expect(cubic.last == .curve(to: point(20, 0), control1: point(10, -10), control2: point(20, -10)))
        let quadratic = try CCVectorPath.parse("M0 0Q5 10 10 0T20 0")
        #expect(quadratic.last == .quadCurve(to: point(20, 0), control: point(15, -10)))
        // With no curve before it, S takes the current point as its first control point.
        let lone = try CCVectorPath.parse("M0 0L5 5S10 0 10 10")
        #expect(lone.last == .curve(to: point(10, 10), control1: point(5, 5), control2: point(10, 0)))
    }

    @Test func drawsArcsAsCurvesOnTheEllipse() throws {
        // Arc flags written together, as Hugeicons writes them: large 1, sweep 0.
        let packed = try CCVectorPath.parse("M0 0a5 5 0 1010 0")
        #expect(points(packed).last == point(10, 0))
        #expect(packed.count == 3)
        // A half circle, sweep 1: clockwise on screen, so over the top.
        let half = try CCVectorPath.parse("M0 0A5 5 0 0 1 10 0")
        #expect(half.count == 3)
        if case .curve(let to, _, _) = half[1] {
            #expect(distance(to, point(5, -5)) < 1e-9)
        } else {
            Issue.record("a half circle is two curves")
        }
        // A radius too small for its endpoints is scaled up until it fits.
        let scaled = try CCVectorPath.parse("M0 0A1 1 0 0 1 10 0")
        #expect(points(scaled).allSatisfy { $0.y <= 1e-9 && $0.y >= -5 - 1e-9 })
        // Zero radii draw a line; an arc to its own start draws nothing.
        #expect(try CCVectorPath.parse("M0 0A0 5 0 0 1 10 0").last == .line(to: point(10, 0)))
        #expect(try CCVectorPath.parse("M0 0A5 5 0 0 1 0 0") == [.move(to: point(0, 0))])
    }

    @Test func drawsCirclesThroughTheirPoints() throws {
        let circle = CCVectorElement(geometry: .circle(cx: 12, cy: 12, r: 10), fill: nil, stroke: nil)
        let commands = try circle.commands()
        #expect(commands.first == .move(to: point(22, 12)))
        #expect(commands.last == .close)
        let ends = commands.compactMap { command -> CCPoint? in
            if case .curve(let to, _, _) = command { return to }
            return nil
        }
        #expect(ends.count == 4)
        // Clockwise on screen: right, bottom, left, top, and back.
        #expect(distance(ends[0], point(12, 22)) < 1e-9)
        #expect(ends.allSatisfy { abs(distance($0, point(12, 12)) - 10) < 1e-9 })
    }

    @Test func rejectsWhatIsNotPathData() {
        for data in ["L0 0", "M0", "M0 0Z1", "M0 0X", "M0 0a5 5 0 2 0 10 0", "0 0", "M--1 0"] {
            #expect(throws: CCVectorPath.ParseError.self, "\(data)") { try CCVectorPath.parse(data) }
        }
    }
}

@Suite struct VectorArtTests {
    /// Every element of every drawing reads, and stays within its viewBox give or take its
    /// stroke and its curves' control points.
    func check(_ art: CCVectorArt, _ name: String) throws {
        #expect(!art.elements.isEmpty, "\(name) draws nothing")
        let margin = 2.0
        for element in art.elements {
            #expect(element.fill != nil || element.stroke != nil, "\(name) has an element painted with nothing")
            let commands = try element.commands()
            #expect(!commands.isEmpty)
            for point in points(commands) {
                #expect(point.x >= -margin && point.x <= art.width + margin, "\(name): \(point)")
                #expect(point.y >= -margin && point.y <= art.height + margin, "\(name): \(point)")
            }
        }
    }

    @Test func everyIconReads() throws {
        for icon in CCIcon.allCases {
            try check(icon.art, icon.rawValue)
            #expect(icon.art.width == 24 && icon.art.height == 24)
        }
    }

    @Test func everyLogoReads() throws {
        for logo in CCLogo.allCases {
            try check(logo.art, logo.rawValue)
        }
    }

    @Test func iconsAreTheListedOnes() throws {
        let list = String(decoding: try contents("tools/tokens/icons.txt"), as: UTF8.self)
        let names = list.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        #expect(names == CCIcon.allCases.map(\.rawValue))
    }

    /// The path data is the vendored set's, character for character.
    @Test func iconsAreTheVendoredSet() throws {
        struct IconSet: Decodable {
            struct Icon: Decodable {
                let body: String
            }

            let width: Double
            let height: Double
            let icons: [String: Icon]
        }
        let set = try decode(IconSet.self, from: "vendor/hugeicons/icons.json")
        #expect(Set(set.icons.keys) == Set(CCIcon.allCases.map(\.rawValue)))
        for icon in CCIcon.allCases {
            let body = try #require(set.icons[icon.rawValue]?.body)
            #expect(try shapes(inSVG: body) == icon.art.elements.map(\.geometry), "\(icon.rawValue)")
            #expect(icon.art.width == set.width && icon.art.height == set.height)
            // Hugeicons are strokes in the colour of the text beside them.
            #expect(icon.art.elements.allSatisfy { $0.stroke?.paint == .currentColor && $0.fill == nil })
        }
    }

    /// The logos are their files' path data, unchanged, in their files' colours.
    @Test func logosAreTheVendoredFiles() throws {
        for logo in CCLogo.allCases {
            let source = String(decoding: try contents("vendor/design-system/logos/\(logo.rawValue).svg"), as: UTF8.self)
            #expect(try shapes(inSVG: source) == logo.art.elements.map(\.geometry), "\(logo.rawValue)")
            #expect(source.contains("<title>\(logo.title)</title>"))
            #expect(source.contains(#"viewBox="0 0 \#(Int(logo.art.width)) \#(Int(logo.art.height))""#))
            #expect(logo.art.elements.allSatisfy { $0.stroke == nil })
        }
        let purple = CCRGBA(red: 0x69, green: 0x3D, blue: 0xFF, alpha: 1)
        #expect(CCLogo.logo.art.elements.first?.fill == .color(purple))
        #expect(CCColorToken.primary.value.light == purple)
    }

    /// The mark the Island draws (CC-28) is the logo's first element, alone in the square at
    /// the logo's left, as tall as the logo: every other element, the wordmark, lies to its
    /// right. Purple in the logo, white in the logo on dark.
    @Test func theMarkIsTheLogosCycleAloneInItsSquare() throws {
        for logo in CCLogo.allCases {
            let mark = logo.mark
            try check(mark, "\(logo.rawValue) mark")
            #expect(mark.width == logo.art.height && mark.height == logo.art.height)
            #expect(mark.elements == [logo.art.elements[0]])
            for element in logo.art.elements.dropFirst() {
                let left = try points(element.commands()).map(\.x).min() ?? 0
                #expect(left > mark.width, "\(logo.rawValue): an element starts at \(left), inside the mark's square")
            }
        }
        let purple = CCRGBA(red: 0x69, green: 0x3D, blue: 0xFF, alpha: 1)
        #expect(CCLogo.logo.mark.elements.first?.fill == .color(purple))
        #expect(CCLogo.logoOnDark.mark.elements.first?.fill == .color(CCRGBA(red: 0xFF, green: 0xFF, blue: 0xFF, alpha: 1)))
    }
}
