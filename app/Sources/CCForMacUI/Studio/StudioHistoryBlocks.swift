import AppKit
import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

// The controls of the pages of CC-33, inside a part's card: the audit trail's search, its
// totals and choices, a list's Previous and Next, and the buttons that read more of a task's
// page. Each opens a place or asks the core to read; none writes. Tab reaches each in
// reading order, with the design system's focus outline, which its button style draws; one
// that would do nothing is off, and Tab passes it by.

/// A search field, with its button when it has one: Return, or the button, opens what it
/// asks for. The field keeps what is typed until the page shows another search.
struct StudioPageSearch: View {
    let search: PageSearch
    let actions: StudioActions
    @State private var text: String
    @FocusState private var hasFocus: Bool

    init(search: PageSearch, actions: StudioActions) {
        self.search = search
        self.actions = actions
        _text = State(initialValue: search.text)
    }

    var body: some View {
        HStack(spacing: CCSpace.space3) {
            CCIconView(.search01)
                .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                .foregroundStyle(CCColor.textTertiary)
                .accessibilityHidden(true)
            TextField(search.placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .focused($hasFocus)
                // The design system's focus, in the place of the system's ring, as the pairing
                // field draws it.
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: hasFocus)
                .onSubmit(send)
                .accessibilityLabel(search.label)
            if let button = search.button {
                Button(action: send) {
                    Text(button)
                }
                .buttonStyle(.cc(.primary, size: .small))
                .fixedSize()
                .disabled(search.place(for: text) == nil)
            }
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: search.text) { shown in text = shown }
    }

    private func send() {
        guard let place = search.place(for: text) else { return }
        actions.open(place)
    }
}

/// Choices side by side, wrapping where the card is narrow: the one shown filled, the
/// others outlined, one that would show nothing off. A total carries its tone's mark.
struct StudioChoices: View {
    let choices: [PageChoice]
    let isFirst: Bool
    let actions: StudioActions

    var body: some View {
        StudioFlow(spacing: CCSpace.space2) {
            ForEach(choices) { choice in
                Button {
                    if let place = choice.place { actions.open(place) }
                } label: {
                    HStack(spacing: CCSpace.space2) {
                        if let tone = choice.tone {
                            Circle()
                                .fill(tone.text)
                                .frame(width: CCSpace.space2, height: CCSpace.space2)
                                .accessibilityHidden(true)
                        }
                        if let count = choice.count {
                            Text(count).monospacedDigit()
                        }
                        Text(choice.label)
                    }
                }
                .buttonStyle(.cc(choice.isSelected ? .primary : .outline, size: .small))
                .fixedSize()
                .disabled(choice.place == nil)
                .accessibilityLabel(choice.voiceOver)
                .accessibilityAddTraits(choice.isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
    }
}

/// Where a list's page is, and Previous and Next: each off where there is no such page.
struct StudioPager: View {
    let pager: PagePager
    let isFirst: Bool
    let actions: StudioActions

    var body: some View {
        HStack(spacing: CCSpace.space3) {
            Text(pager.label)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: CCSpace.space4)
            step("Previous", to: pager.previous, or: pager.showPrevious)
            step("Next", to: pager.next, or: pager.showNext)
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
    }

    /// A step to the page before or after: a place to open, or, for a list the page shows a page
    /// of (CC-73), what to ask of the page; off on the first page, or the last.
    private func step(_ label: String, to place: Place?, or action: StudioAction?) -> some View {
        Button {
            if let place {
                actions.open(place)
            } else if let action {
                actions.perform(action)
            }
        } label: {
            Text(label)
        }
        .buttonStyle(.cc(.outline, size: .small))
        .fixedSize()
        .disabled(place == nil && action == nil)
        .accessibilityLabel("\(label) page. \(pager.label)")
    }
}

/// A button that reads more of a task's page: Show earlier events, Show the audit record;
/// off, with the system's spinner, while the read is under way.
struct StudioPageButton: View {
    let button: PageButton
    let isFirst: Bool
    let actions: StudioActions

    var body: some View {
        Button {
            actions.perform(button.action)
        } label: {
            HStack(spacing: CCSpace.space2) {
                if button.isBusy {
                    ProgressView().controlSize(.small)
                }
                Text(button.label)
            }
        }
        .buttonStyle(.cc(.outline, size: .small))
        .fixedSize()
        .disabled(button.isBusy)
        .accessibilityLabel(button.voiceOver)
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
    }
}
