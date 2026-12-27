import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

// What CC-36 adds to the Studio's views: the room's row that opens the board's GitHub page,
// the room's Export with the line of the last export, and the buttons under a page's row
// that open its pull requests and commits on github.com.

/// The room's GitHub row, in a card of its own, and Export under it.
struct StudioRoomGithubExport: View {
    let room: Room
    let actions: StudioActions
    /// The window's focus, which the GitHub row takes as the room's other rows do.
    @FocusState.Binding var focus: StudioFocus?
    /// Where the GitHub row lies, when Back returns to it.
    let anchor: StudioFocusAnchor?

    var body: some View {
        if let github = room.github {
            StudioCard {
                StudioLinkButton(row: github, icon: .gitBranch, isFirst: true, isFocused: focus == .row(github.place), anchor: anchor) {
                    actions.open(github.place)
                }
                .focused($focus, equals: .row(github.place))
            }
        }
        if let export = room.export {
            StudioExportButton(export: export, actions: actions)
        }
    }
}

/// Export: an outline button, a spinner in place of its icon while it works, and the line
/// of the last export beside it. Its help tag says what it saves, in the console's words.
struct StudioExportButton: View {
    let export: RoomExport
    let actions: StudioActions

    var body: some View {
        HStack(alignment: .center, spacing: CCSpace.space3) {
            Button {
                actions.perform(export.action)
            } label: {
                HStack(spacing: CCSpace.space2) {
                    if export.isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        CCIconView(.legalDocument01).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    }
                    Text(export.label)
                }
            }
            .buttonStyle(.cc(.outline))
            .fixedSize()
            .disabled(!export.isEnabled || export.isBusy)
            .help(export.help)
            .accessibilityLabel(export.voiceOver)
            if let line = export.line {
                Text(line)
                    .ccTextStyle(.small, color: export.lineTone?.color ?? CCColor.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A page row's pull requests and commits on github.com: a small outline button each, as
/// many on a line as fit, and under them the line that says where they go.
struct StudioRowLinks: View {
    let links: [LinkRow]
    let actions: StudioActions

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            StudioFlow(spacing: CCSpace.space2) {
                ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                    Button {
                        actions.open(link.place)
                    } label: {
                        HStack(spacing: CCSpace.space1) {
                            CCIconView(.link01).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                            Text(link.text).monospacedDigit()
                        }
                    }
                    .buttonStyle(.cc(.outline, size: .small))
                    .fixedSize()
                    .help(link.hint ?? link.voiceOver)
                    .accessibilityLabel(link.voiceOver)
                }
            }
            if let hint = links.first?.hint {
                Text(hint)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
