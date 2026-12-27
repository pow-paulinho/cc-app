import SwiftUI

/// A world that opens the browser, as a world may not: it emits a place, and the Studio opens it.
struct Browse: View {
    @Environment(\.openURL) private var open // expect: names openURL
    let place: String

    var body: some View {
        VStack {
            Link("CC", destination: .init(filePath: place)) // expect: names Link
            ShareLink(item: place) // expect: names ShareLink
            Button("Open") {
                NSWorkspace.shared.open(.init(filePath: place)) // expect: names NSWorkspace
            }
        }
    }
}
