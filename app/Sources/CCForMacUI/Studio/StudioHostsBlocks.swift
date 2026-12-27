import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

// The sessions page's Machines (CC-64), inside its part's card: the field that names an SSH host,
// and its Add. What is typed goes to the Studio's one action for it, ``StudioActions/hosts``,
// which checks it as a host's name before anything is kept; nothing typed here reaches a host.

/// Machines' field and its Add: Return, or Add, names the host typed. The field empties once
/// the name is taken; a name refused stays in it, with why under it, in words.
struct StudioHostEntry: View {
    let entry: HostEntry
    let isFirst: Bool
    let actions: StudioActions
    @State private var text = ""
    @FocusState private var hasFocus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            HStack(spacing: CCSpace.space3) {
                TextField(entry.placeholder, text: $text)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .focused($hasFocus)
                    // The design system's focus, in the place of the system's ring, as the
                    // pages' search field draws it.
                    .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: hasFocus)
                    .onSubmit(add)
                    .accessibilityLabel(entry.label)
                Button(action: add) {
                    Text(entry.button)
                }
                .buttonStyle(.cc(.primary, size: .small))
                .fixedSize()
                .disabled(entry.change(for: text) == nil)
                .accessibilityLabel(entry.voiceOver)
            }
            if let refusal = entry.refusal {
                Text(refusal)
                    .ccTextStyle(.small, color: CCColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
            }
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
    }

    private func add() {
        guard let change = entry.change(for: text) else { return }
        let taken = entry.takes(text)
        actions.hosts(change)
        if taken { text = "" }
    }
}
