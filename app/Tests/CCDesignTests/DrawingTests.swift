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
        // shadow-lg: 0 16px 40px. Under the box, the shadow; above it, far less; inside, the box.
        let box = Rectangle().fill(CCColor.bgSolid).frame(width: 60, height: 60)
            .ccShadow(.shadowLg, in: Rectangle())
        let pixels = try #require(Pixels(box.environment(\.colorScheme, .light), width: 160, height: 160))
        let below = pixels.color(x: 80, y: 80 + 30 + 12)
        let above = pixels.color(x: 80, y: 80 - 30 - 12)
        #expect(below.alpha > 0)
        #expect(below.alpha > above.alpha)
        #expect(similar(pixels.color(x: 80, y: 80), CCColorToken.bgSolid.value.light, within: 1))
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
}
