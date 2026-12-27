import AppKit
import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// The confirmation sheet of a move of a task as the catalog knows it (CC-40): every move's
/// sheet in its states, with fixture data. The sheet is the decisions' (``CCWriteSheetView``),
/// with the fields the move asks for (``WriteSheetFieldsView``).
public enum CCMoveSheetPage {
    public static let screen = CCScreen(
        id: "move-sheet", title: "Confirm a move", minimumSize: CCWriteSheetPage.size, isResizable: false)

    /// Start with the branch the gate derives, started, refused for its spec and with a branch
    /// it would not take; pause; cancel with no reason yet; hand in, and on its way; renew, and
    /// refused on a team board; send back, and refused as an illegal move; a reviewer's check
    /// and close, waiting for a person signed in, and as the person signed in: ready, the
    /// closing gate asking for an override, and closed. CC-62: a close while the core looks
    /// for the task's worktree; run as cycle there, ready, running, done, refused before the
    /// board was asked and by the board; to the board with no worktree found; and a send-back
    /// as cycle, ready and done, and to the board with no checkout chosen. CC-83: a hand-in run
    /// as cycle, ready, running, done and refused by the board, and to the board with no
    /// worktree found. CC-74: a cancel the board takes only from a person, with its words, as the
    /// person signed in and signed out.
    public static let entry = CCCatalogEntry(screen: screen, states: states, showsFocus: true, ground: .bgSolid)

    static let states: [CCCatalogState] = MoveFixtures.all.map { fixture in
        CCCatalogState(fixture.name) { CCWriteSheetView(model: WriteFixtureModel(fixture.fixture)) }
    }
}

/// What a move asks the person to type, each field under its label, with the line that says
/// what it asks for or what is wrong. Each change goes to the confirmation, which holds the
/// text; the first field takes focus as the sheet opens, and Tab moves on. In the note and
/// the evidence, which take several lines, Control-Tab leaves the field, as the hint says.
struct WriteSheetFieldsView: View {
    let fields: [WriteSheetField]
    let edit: @MainActor (TaskMove.Field, String) -> Void
    @FocusState private var focus: TaskMove.Field?

    /// A note's and the evidence's height: a few lines, under the facts.
    static let editorHeight: CGFloat = 96

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            ForEach(fields) { field in
                VStack(alignment: .leading, spacing: CCSpace.space1) {
                    Text(field.label)
                        .ccTextStyle(.small, color: CCColor.textPrimary)
                        .accessibilityHidden(true)
                    input(field)
                    Text(field.hint)
                        .ccTextStyle(.small, color: field.isWrong ? CCColor.danger : CCColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if let first = fields.first(where: \.isEnabled) { focus = first.key }
        }
    }

    @ViewBuilder
    private func input(_ field: WriteSheetField) -> some View {
        let text = Binding(get: { field.text }, set: { edit(field.key, $0) })
        if field.isMultiline {
            TextEditor(text: text)
                .font(CCTextStyle.body.font)
                .scrollContentBackground(.hidden)
                .padding(CCSpace.space1)
                .frame(height: Self.editorHeight)
                // A text editor has no placeholder of its own: the field's shows while it is empty.
                .overlay(alignment: .topLeading) {
                    if field.text.isEmpty {
                        Text(field.placeholder)
                            .ccTextStyle(.body, color: CCColor.textSecondary)
                            .padding(CCSpace.space2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .background(CCColor.bgSolid, in: RoundedRectangle(cornerRadius: CCRadius.radiusSm))
                .overlay { RoundedRectangle(cornerRadius: CCRadius.radiusSm).strokeBorder(field.isWrong ? CCColor.danger : CCColor.border) }
                .focused($focus, equals: field.key)
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: focus == field.key)
                .disabled(!field.isEnabled)
                .accessibilityLabel(field.voiceOver)
                .accessibilityHint(field.hint)
        } else {
            TextField(field.placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .focused($focus, equals: field.key)
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: focus == field.key)
                .disabled(!field.isEnabled)
                .accessibilityLabel(field.voiceOver)
                .accessibilityHint(field.hint)
        }
    }
}
