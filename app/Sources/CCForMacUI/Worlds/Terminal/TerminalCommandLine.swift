import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The cc> line, at the Terminal's foot: a field that takes a few words, open <task>,
/// board <name>, world <name> or help, and over it the last line it answered, with its answer.
/// It is not a terminal: ``TerminalCommand`` answers what is typed, and the line only opens
/// places and shows worlds, which the Studio does; it runs nothing and sends nothing to a
/// session. Return answers what is typed, and Escape empties the field and the answer. VoiceOver
/// hears each answer.
struct TerminalCommandLine: View {
    let screen: WorldScreen
    /// The window's focus: the line is `.terminal(.command)`, where c on a line takes it.
    let focus: FocusState<StudioFocus?>.Binding
    let emit: @MainActor (WorldIntent) -> Void

    /// What is typed.
    @State private var typed = ""
    /// The last line answered, as the line shows it over its answer.
    @State private var asked: String?
    @State private var answer: TerminalAnswer?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusInput)
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            if let asked, let answer {
                VStack(alignment: .leading, spacing: 0) {
                    Text(asked)
                        .ccTextStyle(.mono, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                    Text(answer.words)
                        .ccTextStyle(.mono, color: answer.isRefusal ? CCColor.warning : CCColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, TerminalWorld.inset)
            }
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                Text(TerminalCommand.prompt)
                    .ccTextStyle(.mono, color: CCColor.primaryText)
                    .accessibilityHidden(true)
                TextField(TerminalCommand.placeholder, text: $typed)
                    .textFieldStyle(.plain)
                    .ccTextStyle(.mono, color: CCColor.textPrimary)
                    .autocorrectionDisabled()
                    .focused(focus, equals: .terminal(.command))
                    .onSubmit(answerTyped)
                    .onExitCommand(perform: clear)
                    .accessibilityLabel(TerminalCommand.label)
                    .accessibilityHint(TerminalCommand.hint)
            }
            .padding(.horizontal, TerminalWorld.inset)
            .padding(.vertical, CCSpace.space2)
            .overlay { shape.strokeBorder(CCColor.border) }
            .ccFocusRing(cornerRadius: CCRadius.radiusInput, isFocused: focus.wrappedValue == .terminal(.command))
        }
        .padding(.horizontal, TerminalWorld.margin)
        .padding(.vertical, CCSpace.space3)
        .focusSection()
    }

    /// Answers what is typed: shows and says the answer, and emits what it opens or shows. A line
    /// with no words does nothing.
    private func answerTyped() {
        guard let found = TerminalCommand.answer(typed, in: screen) else { return }
        asked = TerminalCommand.echo(typed)
        answer = found
        typed = ""
        CCPairingContent.post(found.words, asAlert: false)
        if let intent = found.intent { emit(intent) }
    }

    /// Empties the field, and the last answer with it.
    private func clear() {
        typed = ""
        asked = nil
        answer = nil
    }
}
