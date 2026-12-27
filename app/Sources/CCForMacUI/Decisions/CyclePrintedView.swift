import CCDesign
import CCStudioModel
import SwiftUI

/// What cycle printed, in the sheet of a close or a send-back it ran (CC-62), or a hand-in
/// (CC-83): its words as it printed them, in the mono face, selectable, over a note when CC shows
/// only their start. The words are the model's; this lays them out.
struct WriteSheetPrintedView: View {
    let printed: WriteSheetPrinted

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            Text(printed.label)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .accessibilityAddTraits(.isHeader)
            Text(printed.text)
                .ccTextStyle(.mono, color: CCColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityLabel(printed.voiceOver)
            if let note = printed.note {
                Text(note)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
