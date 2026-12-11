import CCTokens
import CoreGraphics
import SwiftUI

// The icons and the logos as SwiftUI shapes, from the path data of their files: nothing
// here draws, traces or recolours them. A drawing fits its frame as SVG fits a viewBox
// (centred, its aspect kept), and its strokes scale with it.

extension Path {
    /// A path of absolute commands, as CCVectorPath reads them from SVG path data.
    public init(cc commands: [CCPathCommand]) {
        self.init()
        for command in commands {
            switch command {
            case .move(let to):
                move(to: CGPoint(to))
            case .line(let to):
                addLine(to: CGPoint(to))
            case .quadCurve(let to, let control):
                addQuadCurve(to: CGPoint(to), control: CGPoint(control))
            case .curve(let to, let control1, let control2):
                addCurve(to: CGPoint(to), control1: CGPoint(control1), control2: CGPoint(control2))
            case .close:
                closeSubpath()
            }
        }
    }
}

extension CGPoint {
    init(_ point: CCPoint) {
        self.init(x: point.x, y: point.y)
    }
}

extension CGLineCap {
    init(_ cap: CCLineCap) {
        switch cap {
        case .butt: self = .butt
        case .round: self = .round
        case .square: self = .square
        }
    }
}

extension CGLineJoin {
    init(_ join: CCLineJoin) {
        switch join {
        case .miter: self = .miter
        case .round: self = .round
        case .bevel: self = .bevel
        }
    }
}

extension CCVectorArt {
    /// What places the drawing in a frame: scaled to fit, its aspect kept, centred.
    public func transform(in rect: CGRect) -> CGAffineTransform {
        let scale = min(Double(rect.width) / width, Double(rect.height) / height)
        let x = Double(rect.minX) + (Double(rect.width) - width * scale) / 2
        let y = Double(rect.minY) + (Double(rect.height) - height * scale) / 2
        return CGAffineTransform(translationX: CGFloat(x), y: CGFloat(y)).scaledBy(x: CGFloat(scale), y: CGFloat(scale))
    }
}

/// One painted part of an element of a drawing: its fill, or its stroke as the outline of
/// the stroke, in the drawing's units, so it scales as SVG scales a stroke.
public struct CCVectorShape: Shape {
    public enum Part: Sendable, Hashable {
        case fill
        case stroke
    }

    public let art: CCVectorArt
    public let element: CCVectorElement
    public let part: Part
    private let outline: [CCPathCommand]

    /// Fails when the element's path data cannot be read; the tests read every one.
    public init(art: CCVectorArt, element: CCVectorElement, part: Part) throws {
        self.art = art
        self.element = element
        self.part = part
        self.outline = try element.commands()
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path(cc: outline)
        if part == .stroke, let stroke = element.stroke {
            path = path.strokedPath(
                // SVG's default miter limit: generate.ts refuses a file that sets its own.
                StrokeStyle(
                    lineWidth: stroke.width, lineCap: CGLineCap(stroke.lineCap), lineJoin: CGLineJoin(stroke.lineJoin),
                    miterLimit: 4)
            )
        }
        return path.applying(art.transform(in: rect))
    }
}

/// A drawing, element by element, fill then stroke, as SVG paints it. Each part painted
/// with currentColor takes the foreground style; each other keeps the colour of its file.
public struct CCVectorView: View {
    public let art: CCVectorArt

    public init(_ art: CCVectorArt) {
        self.art = art
    }

    public var body: some View {
        ZStack {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                part.shape.fill(part.style)
            }
        }
        .aspectRatio(CGSize(width: art.width, height: art.height), contentMode: .fit)
    }

    private var parts: [(shape: CCVectorShape, style: AnyShapeStyle)] {
        art.elements.flatMap { element -> [(shape: CCVectorShape, style: AnyShapeStyle)] in
            var parts: [(shape: CCVectorShape, style: AnyShapeStyle)] = []
            if let fill = element.fill, let shape = try? CCVectorShape(art: art, element: element, part: .fill) {
                parts.append((shape: shape, style: CCVectorView.style(fill)))
            }
            if let stroke = element.stroke, let shape = try? CCVectorShape(art: art, element: element, part: .stroke) {
                parts.append((shape: shape, style: CCVectorView.style(stroke.paint)))
            }
            return parts
        }
    }

    private static func style(_ paint: CCVectorPaint) -> AnyShapeStyle {
        switch paint {
        case .currentColor: AnyShapeStyle(ForegroundStyle())
        case .color(let color): AnyShapeStyle(Color.cc(color))
        }
    }
}

/// A Hugeicons icon of tools/tokens/icons.txt, in the foreground style, at the size of its
/// frame. Decorative: the control it sits in carries the words.
public struct CCIconView: View {
    public let icon: CCIcon

    public init(_ icon: CCIcon) {
        self.icon = icon
    }

    public var body: some View {
        CCVectorView(icon.art)
            .accessibilityHidden(true)
    }
}

/// A logo from the design system's own files, in its own colours, at the size of its frame.
public struct CCLogoView: View {
    public let logo: CCLogo

    public init(_ logo: CCLogo) {
        self.logo = logo
    }

    public var body: some View {
        CCVectorView(logo.art)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(CCLogoView.name))
            .accessibilityAddTraits(.isImage)
    }

    /// What VoiceOver reads for the logo.
    public nonisolated static let name = "CommitCycle"
}
