import CCTokens
import SwiftUI

// The shadow tokens drawn as CSS draws a box-shadow: each layer offset, grown by its
// spread, blurred by a Gaussian of half its blur radius, the first layer on top. An outer
// layer shows only outside the shape; an inset layer only inside it.

extension View {
    /// Draws a shadow token around and inside a shape, in the theme of the colour scheme
    /// the view is drawn in. Inset layers are drawn over the view: give a token with inset
    /// layers (btn-highlight) to the background it belongs to, under the content.
    public func ccShadow<S: InsettableShape>(_ token: CCShadowToken, in shape: S) -> some View {
        modifier(CCShadowModifier(token: token, shape: shape))
    }
}

private struct CCShadowModifier<S: InsettableShape>: ViewModifier {
    let token: CCShadowToken
    let shape: S

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let layers = token.value[CCTheme(colorScheme)]
        // CSS paints the first layer on top; a ZStack paints the last on top.
        let outer = Array(layers.filter { !$0.inset }.reversed().enumerated())
        let inset = Array(layers.filter(\.inset).reversed().enumerated())
        return content
            .background {
                ZStack {
                    ForEach(outer, id: \.offset) { _, layer in
                        CCOuterShadow(layer: layer, shape: shape)
                    }
                }
            }
            .overlay {
                ZStack {
                    ForEach(inset, id: \.offset) { _, layer in
                        CCInsetShadow(layer: layer, shape: shape)
                    }
                }
                .allowsHitTesting(false)
            }
    }
}

/// A rectangle with a hole in it, filled even-odd: everything around a shape, out to a
/// margin past the frame.
private struct CCOutside<S: Shape>: Shape {
    let shape: S
    let margin: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -margin, dy: -margin))
        path.addPath(shape.path(in: rect))
        return path
    }
}

/// How far past its shape a layer can reach: its offset, its spread and three standard
/// deviations of its blur.
private func reach(_ layer: CCShadowLayer) -> CGFloat {
    CGFloat(abs(layer.x) + abs(layer.y) + abs(layer.spread) + layer.blur * 3 / 2)
}

private struct CCOuterShadow<S: InsettableShape>: View {
    let layer: CCShadowLayer
    let shape: S

    var body: some View {
        shape
            .inset(by: -CGFloat(layer.spread))
            .fill(Color.cc(layer.color))
            .offset(x: CGFloat(layer.x), y: CGFloat(layer.y))
            .blur(radius: CGFloat(layer.blur) / 2) // no-raw-values: CSS blur is twice SwiftUI's radius
            // Only outside the shape, as CSS clips an outer shadow to outside the border box.
            .mask {
                CCOutside(shape: shape, margin: reach(layer)).fill(style: FillStyle(eoFill: true))
            }
    }
}

private struct CCInsetShadow<S: InsettableShape>: View {
    let layer: CCShadowLayer
    let shape: S

    var body: some View {
        // The shadow is cast by everything outside the shape shrunk by the spread, moved by
        // the offset, and shows only inside the shape.
        CCOutside(shape: shape.inset(by: CGFloat(layer.spread)), margin: reach(layer))
            .fill(Color.cc(layer.color), style: FillStyle(eoFill: true))
            .offset(x: CGFloat(layer.x), y: CGFloat(layer.y))
            .blur(radius: CGFloat(layer.blur) / 2) // no-raw-values: CSS blur is twice SwiftUI's radius
            .clipShape(shape)
    }
}
