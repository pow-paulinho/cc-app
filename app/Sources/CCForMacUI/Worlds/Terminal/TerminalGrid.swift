import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The Terminal's grid, which scrolls: what waits on the person, the sessions' table with its
/// columns' titles and its keys under it, and the latest events, each section titled and counted.
/// Every line is a control, on the panel's own ground, so that its focus outline is drawn on the
/// ground the design system measures it on; the line that takes focus scrolls into sight, from
/// macOS 14.
struct TerminalGrid: View {
    let layout: TerminalLayout
    let advance: CGFloat
    /// The window's focus: a line is `.terminal` of its stop.
    let focus: FocusState<StudioFocus?>.Binding
    /// The line Back returns to, which lies over the anchor.
    let returnStop: TerminalLayout.Stop?
    let anchor: StudioFocusAnchor
    let emit: @MainActor (WorldIntent) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CCSpace.space6) {
                section(layout.waiting)
                VStack(alignment: .leading, spacing: CCSpace.space2) {
                    section(layout.sessions, header: layout.header)
                    TerminalKeys(keys: Self.keys(of: layout))
                }
                section(layout.events)
            }
            .padding(.horizontal, TerminalWorld.margin)
            .padding(.vertical, CCSpace.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .ccScrollsToFocus()
        .focusSection()
    }

    /// The keys the footer lists: every one from macOS 14, where SwiftUI hands a line the letters
    /// pressed on it; before, the arrows and Return alone.
    static func keys(of layout: TerminalLayout) -> [TerminalLayout.Key] {
        if #available(macOS 14, *) { return layout.keys }
        return layout.keys.filter { $0.letter == nil }
    }

    /// A section: its title and how many it holds, the columns' titles over the table's lines,
    /// its lines, and its notes.
    private func section(_ section: TerminalLayout.Section, header: [TerminalLayout.Cell] = []) -> some View {
        VStack(alignment: .leading, spacing: CCSpace.space1) {
            TerminalSectionTitle(section: section)
            if !header.isEmpty, !section.lines.isEmpty {
                TerminalCells(cells: header, advance: advance)
                    .padding(.horizontal, TerminalWorld.inset)
                    .accessibilityHidden(true)
            }
            ForEach(section.lines) { line in
                lineButton(line)
            }
            if let empty = section.empty {
                TerminalNote(note: empty)
            }
            if let more = section.more {
                TerminalNote(note: more)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// A line as the control it is: it takes the window's focus as `.terminal` of its stop, lies
    /// over the anchor while Back returns to it, moves focus with the up and down arrows, takes
    /// the footer's letters, and offers VoiceOver each letter's page as an action.
    private func lineButton(_ line: TerminalLayout.Line) -> some View {
        TerminalLineButton(line: line, advance: advance, isFocused: focus.wrappedValue == .terminal(line.stop)) {
            emit(line.intent)
        }
        .background { if line.stop == returnStop { StudioFocusAnchorView(anchor: anchor) } }
        .focused(focus, equals: .terminal(line.stop))
        .onMoveCommand { move(from: line.stop, $0) }
        .modifier(TerminalLetters { press($0, on: line.stop) })
        .accessibilityActions {
            ForEach(layout.actions(on: line.stop)) { action in
                Button(action.name) { emit(action.intent) }
            }
        }
    }

    /// Where an arrow key takes focus from a line: up and down to the line before or after it.
    private func move(from stop: TerminalLayout.Stop, _ direction: MoveCommandDirection) {
        let move: TerminalLayout.Move? = direction == .up ? .up : direction == .down ? .down : nil
        if let move, let next = layout.stop(from: stop, moving: move) {
            focus.wrappedValue = .terminal(next)
        }
    }

    /// What a letter does on a line: c takes focus to the cc> line, and the others emit the page
    /// they open there. False where it does nothing there: the press goes on as it came.
    private func press(_ key: TerminalLayout.Key, on stop: TerminalLayout.Stop) -> Bool {
        if key == .command {
            focus.wrappedValue = .terminal(.command)
            return true
        }
        guard let intent = layout.intent(for: key, on: stop) else { return false }
        emit(intent)
        return true
    }
}

/// The footer's letters on a line that has focus, from macOS 14, where SwiftUI hands a control
/// the keys pressed on it: on the line's alone, so that a letter typed in the cc> line is typed
/// there. A letter in either case, as Shift or Caps Lock gives it; with Command, Control or Option
/// held, it is the window's or the system's.
struct TerminalLetters: ViewModifier {
    let press: @MainActor (TerminalLayout.Key) -> Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 14, *) {
            content.onKeyPress(phases: .down) { key in
                let held = !key.modifiers.isDisjoint(with: [.command, .control, .option])
                guard let found = TerminalLayout.key(pressed: key.characters, holdingCommandControlOrOption: held), press(found)
                else { return .ignored }
                return .handled
            }
        } else {
            content
        }
    }
}

/// A line as a control: its cells in their columns, bg-hover under the pointer and while
/// pressed, as the room's rows, and the design system's focus outline round it. VoiceOver reads
/// its words; the pointer shows them whole.
struct TerminalLineButton: View {
    let line: TerminalLayout.Line
    let advance: CGFloat
    let isFocused: Bool
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            TerminalCells(cells: line.cells, advance: advance)
                .padding(.horizontal, TerminalWorld.inset)
                .padding(.vertical, CCSpace.space1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(StudioRowStyle())
        .ccFocusRing(cornerRadius: CCRadius.radiusMd, isFocused: isFocused)
        .help(line.help)
        .accessibilityLabel(line.voiceOver)
    }
}

/// A line's cells, each in its column, ``TerminalLayout/gap`` characters apart: a column is so
/// many of the type's characters wide, each `advance` points.
struct TerminalCells: View {
    let cells: [TerminalLayout.Cell]
    let advance: CGFloat

    /// What a cell's frame holds past its characters, in characters: half of one, taken from the
    /// gap after it, so that words as wide as their column never measure a hair wider than their
    /// frame and lose their last character to an ellipsis. Each column still starts where the
    /// layout put it.
    static let slack: CGFloat = 0.5

    var body: some View {
        HStack(spacing: (CGFloat(TerminalLayout.gap) - Self.slack) * advance) {
            ForEach(cells.indices, id: \.self) { index in
                TerminalCell(cell: cells[index])
                    .frame(width: (CGFloat(cells[index].width) + Self.slack) * advance, alignment: .leading)
            }
        }
    }
}

/// A cell's words in their ink; a chip's in its tone on its soft ground, which reaches a little
/// round them, into the gap.
struct TerminalCell: View {
    let cell: TerminalLayout.Cell

    var body: some View {
        switch cell.ink {
        case .chip(let tone):
            Text(cell.text)
                .ccTextStyle(.mono, color: tone.text)
                .lineLimit(1)
                .background {
                    RoundedRectangle(cornerRadius: CCRadius.radiusXs)
                        .fill(tone.ground)
                        .padding(.horizontal, -CCSpace.space1)
                }
        case .primary, .secondary, .warning:
            Text(cell.text)
                .ccTextStyle(.mono, color: cell.ink.color)
                .lineLimit(1)
        }
    }
}

extension TerminalLayout.Ink {
    /// The colour of words in this ink, on the panel's ground: a chip's are its tone's.
    var color: Color {
        switch self {
        case .primary: CCColor.textPrimary
        case .secondary: CCColor.textSecondary
        case .warning: CCColor.warning
        case .chip(let tone): tone.text
        }
    }
}

/// A section's title and how many it holds, which VoiceOver reads as a heading.
struct TerminalSectionTitle: View {
    let section: TerminalLayout.Section

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
            Text(section.title)
                .ccTextStyle(.mono, color: CCColor.textPrimary)
                .lineLimit(1)
            if let count = section.count {
                Text(count)
                    .ccTextStyle(.mono, color: CCColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, TerminalWorld.inset)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(section.voiceOver)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A line that only reads: what stands in a section's lines' place, busy while it says the
/// sessions are being read, or how many the section leaves out.
struct TerminalNote: View {
    let note: TerminalLayout.Note

    var body: some View {
        HStack(spacing: CCSpace.space2) {
            if note.isBusy {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
            Text(note.text)
                .ccTextStyle(.mono, color: note.ink.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, TerminalWorld.inset)
        .accessibilityElement(children: .combine)
    }
}

/// The table's footer: each key's cap and what it does, which VoiceOver reads as one line.
struct TerminalKeys: View {
    let keys: [TerminalLayout.Key]

    var body: some View {
        HStack(spacing: CCSpace.space4) {
            ForEach(keys, id: \.self) { key in
                HStack(spacing: CCSpace.space1) {
                    Text(key.label)
                        .ccTextStyle(.mono, color: CCColor.textPrimary)
                        .padding(.horizontal, CCSpace.space1)
                        .overlay { RoundedRectangle(cornerRadius: CCRadius.radiusXs).strokeBorder(CCColor.borderStrong) }
                    Text(key.action)
                        .ccTextStyle(.mono, color: CCColor.textSecondary)
                }
                .lineLimit(1)
                .fixedSize()
            }
        }
        .padding(.horizontal, TerminalWorld.inset)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TerminalLayout.voiceOver(of: keys))
    }
}
