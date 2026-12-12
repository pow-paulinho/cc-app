import AppKit
@testable import CCDesign
import CCTokens
import SwiftUI
import Testing

/// The icons, the logos, the shadows and the gradients, drawn. On the main actor, where
/// SwiftUI draws.
@MainActor @Suite struct DrawingTests {
    @Test func everyIconAndLogoDrawsWithinItsFrame() throws {
        let frames: [(CCVectorArt, String)] = CCIcon.allCases.map { ($0.art, $0.rawValue) } + CCLogo.allCases.map { ($0.art, $0.rawValue) }
        for (art, name) in frames {
            let rect = CGRect(x: 0, y: 0, width: art.width * 2, height: art.height * 2)
            for element in art.elements {
                var parts: [CCVectorShape.Part] = []
                if element.fill != nil { parts.append(.fill) }
                if element.stroke != nil { parts.append(.stroke) }
                #expect(!parts.isEmpty, "\(name)")
                for part in parts {
                    let path = try CCVectorShape(art: art, element: element, part: part).path(in: rect)
                    #expect(!path.isEmpty, "\(name)")
                    #expect(rect.insetBy(dx: -4, dy: -4).contains(path.boundingRect), "\(name): \(path.boundingRect)")
                }
            }
        }
    }

    @Test func aDrawingFitsItsFrameAsSVGDoes() {
        // Centred, its aspect kept: the logo in a box twice its width and taller.
        let art = CCLogo.logo.art
        let transform = art.transform(in: CGRect(x: 0, y: 0, width: art.width * 2, height: art.height * 4))
        #expect(transform.a == 2 && transform.d == 2)
        #expect(transform.tx == 0)
        #expect(Double(transform.ty) == art.height)
    }

    @Test func theLogoDrawsInItsOwnColours() throws {
        // 244 wide is a fifth of the file's 1222: the mark's ring crosses (104.5, 30) there.
        let width = Int(CCLogo.logo.art.width / 5)
        let height = Int((CCLogo.logo.art.height / 5).rounded(.up))
        let pixels = try #require(Pixels(CCLogoView(.logo), width: width, height: height))
        let purple = CCColorToken.primary.value.light
        #expect(similar(pixels.color(x: 21, y: 6), purple, within: 6), "\(pixels.color(x: 21, y: 6))")
        // Outside the drawing, nothing.
        #expect(pixels.color(x: width - 1, y: 0).alpha == 0)
    }

    @Test func anIconTakesTheForegroundStyle() throws {
        let pixels = try #require(Pixels(CCIconView(.alertCircle).foregroundStyle(CCColor.danger).environment(\.colorScheme, .light), width: 48, height: 48))
        // alert-circle's circle: r 10 of 24, so 20 of 48, stroked at 3 there; its right edge at x 44.
        let edge = pixels.color(x: 44, y: 24)
        #expect(similar(edge, CCColorToken.danger.value.light, within: 8), "\(edge)")
        #expect(pixels.color(x: 24, y: 0).alpha == 0)
    }

    @Test func anOuterShadowShowsOutsideTheShapeOnly() throws {
        // shadow-lg: 0 16px 40px around a clear box, so nothing hides what is drawn inside it.
        let box = Color.clear.frame(width: 60, height: 60).ccShadow(.shadowLg, in: Rectangle())
        let pixels = try #require(Pixels(box.environment(\.colorScheme, .light), width: 160, height: 160))
        // Inside the box, nothing: the shadow is cut out of it.
        for (x, y) in [(80, 80), (80, 105), (55, 80)] {
            #expect(pixels.color(x: x, y: y).alpha == 0, "(\(x), \(y)): \(pixels.color(x: x, y: y))")
        }
        // Below the box, as much as CSS draws there: a Gaussian of half the blur radius.
        let layer = try #require(CCShadowToken.shadowLg.value.light.first)
        let frame = CGRect(x: 50, y: 50, width: 60, height: 60)
        for (x, y) in [(80, 122), (80, 140), (120, 100)] {
            let drawn = pixels.color(x: x, y: y).alpha
            let css = cssAlpha(of: layer, around: frame, at: CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5))
            #expect(abs(drawn - css) <= 3 / 255, "(\(x), \(y)): \(drawn), CSS \(css)")
        }
    }

    /// The alpha CSS paints at a point for an outer shadow layer around a box: the colour's
    /// alpha times the share of a Gaussian, of half the blur radius, that falls in the box
    /// grown by the spread and moved by the offset.
    private func cssAlpha(of layer: CCShadowLayer, around box: CGRect, at point: CGPoint) -> Double {
        let sigma = layer.blur / 2
        func below(_ edge: Double) -> Double { 0.5 * (1 + erf(edge / (sigma * 2.squareRoot()))) }
        let shadow = box.insetBy(dx: -layer.spread, dy: -layer.spread).offsetBy(dx: layer.x, dy: layer.y)
        let across = below(shadow.maxX - point.x) - below(shadow.minX - point.x)
        let down = below(shadow.maxY - point.y) - below(shadow.minY - point.y)
        return layer.color.alpha * across * down
    }

    @Test func anInsetShadowShowsInsideTheShapeOnly() throws {
        // btn-highlight: inset 0 1px 0 white at 18%: a line along the top, inside. The box
        // runs from 10 to 50 in a frame of 60.
        let box = Rectangle().fill(CCColor.secondary).frame(width: 40, height: 40)
            .ccShadow(.btnHighlight, in: Rectangle())
        let pixels = try #require(Pixels(box.environment(\.colorScheme, .light), width: 60, height: 60))
        let secondary = CCColorToken.secondary.value.light
        let highlight = CCContrast.composite(CCShadowToken.btnHighlight.value.light[0].color, over: secondary)
        #expect(similar(pixels.color(x: 30, y: 10), highlight), "\(pixels.color(x: 30, y: 10)), not \(highlight)")
        #expect(similar(pixels.color(x: 30, y: 11), secondary), "\(pixels.color(x: 30, y: 11))")
        #expect(similar(pixels.color(x: 30, y: 30), secondary), "\(pixels.color(x: 30, y: 30))")
        // Nothing outside the box.
        for (x, y) in [(30, 9), (30, 50), (9, 30), (50, 30)] {
            #expect(pixels.color(x: x, y: y).alpha == 0, "(\(x), \(y)): \(pixels.color(x: x, y: y))")
        }
    }

    @Test func gradientsRunAsCSSRunsThem() {
        func near(_ point: UnitPoint, _ x: Double, _ y: Double) -> Bool {
            abs(Double(point.x) - x) < 1e-9 && abs(Double(point.y) - y) < 1e-9
        }
        let square = CGSize(width: 100, height: 100)
        let diagonal = LinearGradient.ccEndpoints(angle: 135, size: square)
        #expect(near(diagonal.start, 0, 0) && near(diagonal.end, 1, 1))
        let right = LinearGradient.ccEndpoints(angle: 90, size: square)
        #expect(near(right.start, 0, 0.5) && near(right.end, 1, 0.5))
        let down = LinearGradient.ccEndpoints(angle: 180, size: square)
        #expect(near(down.start, 0.5, 0) && near(down.end, 0.5, 1))
        // In a wide box the line through the start, square to the gradient, meets the top left corner.
        let wide = CGSize(width: 200, height: 100)
        let (start, _) = LinearGradient.ccEndpoints(angle: 135, size: wide)
        let startPoint = (x: Double(start.x) * 200, y: Double(start.y) * 100)
        let direction = (x: sin(135 * Double.pi / 180), y: -cos(135 * Double.pi / 180))
        #expect(abs((0 - startPoint.x) * direction.x + (0 - startPoint.y) * direction.y) < 1e-9)
    }

    @Test func aGradientMixesItsColoursInSRGBAsCSSDoes() throws {
        // gradient-hero runs at 135deg, from the top left corner to the bottom right: in a
        // square of 101, the pixel at (x, y) lies (x + y + 1) / 202 of the way along it.
        let side = 101
        let token = CCGradientToken.gradientHero
        let value = token.value.light
        let first = try #require(value.stops.first?.color)
        let last = try #require(value.stops.last?.color)
        let box = CGSize(width: side, height: side)
        let pixels = try #require(Pixels(LinearGradient.cc(token, theme: .light, size: box), width: side, height: side))
        for (x, y) in [(50, 50), (25, 25), (75, 75), (50, 10)] {
            let drawn = pixels.color(x: x, y: y)
            let css = first.mixed(with: last, at: Double(x + y + 1) / Double(2 * side))
            #expect(similar(drawn, css), "(\(x), \(y)): \(drawn), CSS \(css)")
        }
        // The middle, where SwiftUI's own mixing gives (69, 115, 250).
        #expect(similar(pixels.color(x: 50, y: 50), CCRGBA(red: 82, green: 89, blue: 248, alpha: 1)))
    }
}
