import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

// The guided setup's text to read or paste (CC-82), inside a part's card, as the console's
// Welcome sets a snippet (pow/commitcycle apps/dashboard/src/views/Welcome.vue, `.snippet`): the
// setup prompt, which wraps, with Copy beside it; a file a setup wrote, in the mono face, kept to
// its lines where the card is wide enough. Never a secret: a connector is shown in the sheet that
// made it, once. Copy goes through the Studio's one action for it, ``StudioActions/copy``, and
// draws the design system's focus outline as every button of its style does.

/// Text shown whole in a box of its own, with Copy beside it when it has one, which says Copied
/// until the page shows another text.
struct StudioSnippet: View {
    let snippet: PageSnippet
    let isFirst: Bool
    let actions: StudioActions
    @State private var copied = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusMd)
        HStack(alignment: .top, spacing: CCSpace.space3) {
            text
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(snippet.voiceOver)
            if let copy = snippet.copy {
                StudioCopyButton(copy: copy, isCopied: copied) {
                    actions.perform(copy.action)
                    copied = true
                }
            }
        }
        .padding(CCSpace.space3)
        .background(CCColor.bgElev3, in: shape)
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
        .onChange(of: snippet.text) { _ in copied = false }
    }

    /// Code in the mono face; prose in the body's, at the measure.
    @ViewBuilder private var text: some View {
        if snippet.isCode {
            Text(snippet.text)
                .ccTextStyle(.mono, color: CCColor.textPrimary)
        } else {
            Text(snippet.text)
                .ccTextStyle(.body, color: CCColor.textPrimary)
                .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
        }
    }
}
