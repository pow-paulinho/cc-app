import SwiftUI

/// A world that copies, pastes or drags text out, as a world may not: a drag into a terminal
/// types into it.
struct Copy: View {
    let prompt: String

    var body: some View {
        Text(prompt)
            .copyable([prompt]) // expect: names copyable
            .draggable(prompt) // expect: names draggable
            .onTapGesture {
                NSPasteboard.general.setString(prompt, forType: .string) // expect: names NSPasteboard
            }
        PasteButton(payloadType: String.self) { _ in } // expect: names PasteButton
    }
}
