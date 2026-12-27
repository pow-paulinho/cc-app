import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// A question in the room's waiting list (CC-67): a session the person started waits for them.
/// The icon, who asks and what for, since when at the row's end, and Answer in its terminal
/// under them. A click or Return opens the session's place; nothing here answers it, and nothing
/// types into the session.
struct StudioQuestionButton: View {
    let row: QuestionRow
    let isFirst: Bool
    /// The row has keyboard focus: the room binds it, to give it back after Back.
    let isFocused: Bool
    /// Where the row lies, for the room to give it focus as Back closes the page it opened.
    var anchor: StudioFocusAnchor? = nil
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space3) {
                CCIconView(.helpCircle)
                    .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(CCColor.textSecondary)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
                VStack(alignment: .leading, spacing: CCSpace.space1) {
                    Text(row.text)
                        .ccTextStyle(.body, color: CCColor.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(row.answer)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let detail = row.detail {
                    Text(detail)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, CCSpace.space4)
            .padding(.vertical, CCSpace.space3)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioRowStyle())
        .background { if let anchor { StudioFocusAnchorView(anchor: anchor) } }
        .accessibilityLabel(row.voiceOver)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
        .ccFocusRing(cornerRadius: CCRadius.radiusMd, isFocused: isFocused)
    }
}

/// What the room says under its questions (CC-67): the session holds them, and the board records
/// none of them. In the tertiary text, under the last question.
struct StudioQuestionsNote: View {
    let text: String

    var body: some View {
        Text(text)
            .ccTextStyle(.small, color: CCColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, CCSpace.space4)
            .padding(.bottom, CCSpace.space3)
    }
}
