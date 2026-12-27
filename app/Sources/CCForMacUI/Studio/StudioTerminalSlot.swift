import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// Where a session's terminal goes on its page (CC-60). CC-61 replaces this view's body with the
/// terminal itself, which the core attaches; until then it says where the terminal will be and
/// where claude runs meanwhile, under the words the task names: the person types in the
/// terminal, and CC for Mac never does. The words are the presenter's (``SessionTerminalSlot``).
struct StudioTerminalSlot: View {
    let slot: SessionTerminalSlot

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusCard)
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                CCIconView(.computerTerminal01)
                    .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(CCColor.textSecondary)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
                Text(slot.typing)
                    .ccTextStyle(.body, color: CCColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(slot.text)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(CCSpace.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CCColor.bgElev1, in: shape)
        .overlay { shape.strokeBorder(CCColor.border) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(slot.voiceOver)
    }
}
