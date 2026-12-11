import CCDesign
import SwiftUI

/// A page of a screen: its title and a one-line lede over its content, inside the screen's
/// margins, on the canvas, filling the window from its top left corner. Text that sets no
/// colour of its own is text-primary.
struct CCPage<Content: View>: View {
    let title: String
    let lede: String
    let content: Content

    init(_ title: String, lede: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.lede = lede
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space6) {
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text(title).ccTextStyle(.h2)
                Text(lede).ccTextStyle(.body)
            }
            content
        }
        .padding(CCSpace.space8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(CCColor.textPrimary)
        .background(CCColor.canvas)
    }
}

/// The title of a part of a page.
struct CCSectionTitle: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title).ccTextStyle(.h4)
    }
}

extension View {
    /// A type style in a colour of the caller's: the colour is set inside the style, so it
    /// wins over the colour the style sets.
    func ccTextStyle(_ style: CCTextStyle, color: Color) -> some View {
        foregroundStyle(color).ccTextStyle(style)
    }
}
