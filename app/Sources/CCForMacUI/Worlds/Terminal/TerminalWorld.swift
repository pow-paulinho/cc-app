import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The Terminal (CC-63): every paired board's agent sessions in one table, what waits on the
/// person above it and the latest events below, in the design system's monospaced type, and the
/// cc> line at its foot. ``TerminalLayout`` decides which columns there is room for, how wide each
/// is and where words are cut, in characters of that type; this view measures how many a line
/// holds across, and draws each where the layout put it, from tokens only. It decides nothing.
///
/// Every line is a control that emits `WorldIntent.open` of its place, with the room's, the
/// sessions page's or the notifications' words for VoiceOver. The keyboard drives it: Tab reaches
/// every line, then the cc> line; the up and down arrows go line by line; Return opens a line;
/// and, from macOS 14, a letter opens its task's page or one of its board's, each listed in the
/// table's footer, and c goes to the cc> line. Nothing in it types into a session or runs
/// anything: the cc> line only opens places and shows worlds.
struct TerminalWorld: View {
    let screen: WorldScreen
    let emit: @MainActor (WorldIntent) -> Void
    /// The window's focus: a line of the Terminal is `.terminal` of its stop, what it is, never
    /// the place it opens, which several lines share (CC-50's lesson); the cc> line is
    /// `.terminal(.command)`.
    let focus: FocusState<StudioFocus?>.Binding
    /// The place of the line that opened the page Back closed: the first line that opens it
    /// takes focus again as the Terminal shows.
    var returnTo: Place? = nil

    /// Where the line Back returns to lies.
    @State private var returnAnchor = StudioFocusAnchor("the Terminal's line Back returns to")

    /// How far the grid lies inside the panel's edges.
    nonisolated static let margin = CCSpace.space4
    /// How far a line's words lie inside the line: inside its ground under the pointer, and its
    /// focus outline, which reaches out into the margin.
    nonisolated static let inset = CCSpace.space2

    /// How far one character of the world's type carries the next: one column of the grid.
    @MainActor static var advance: CGFloat { CCTextStyle.mono.advance }

    /// How many characters a line holds across in a panel `width` points wide: what the grid's
    /// margin and a line's inset leave on each side, in characters `advance` points apart.
    nonisolated static func cells(across width: CGFloat, advance: CGFloat) -> Int {
        guard advance > 0 else { return TerminalLayout.leastCells }
        return Int(((width - 2 * (margin + inset)) / advance).rounded(.down))
    }

    var body: some View {
        GeometryReader { proxy in
            let advance = Self.advance
            let layout = TerminalLayout(screen, cells: Self.cells(across: proxy.size.width, advance: advance))
            let returnStop = returnTo.flatMap { layout.stop(returningTo: $0) }
            VStack(spacing: 0) {
                TerminalTopBar(layout: layout)
                Rectangle().fill(CCColor.border).frame(height: 1)
                TerminalGrid(layout: layout, advance: advance, focus: focus, returnStop: returnStop, anchor: returnAnchor, emit: emit)
                Rectangle().fill(CCColor.border).frame(height: 1)
                TerminalCommandLine(screen: screen, focus: focus, emit: emit)
            }
            .task(id: returnTo) {
                guard let returnStop else { return }
                await returnAnchor.settleWorldFocus(
                    on: .terminal(returnStop), get: { focus.wrappedValue }, set: { focus.wrappedValue = $0 })
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(World.terminal.name)
    }
}

/// The Terminal's top bar: what waits on the person across every board, as the world sums the
/// boards up, and the sessions in a few words at its end.
struct TerminalTopBar: View {
    let layout: TerminalLayout

    var body: some View {
        HStack(spacing: CCSpace.space4) {
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                Text(layout.summary)
                    .ccTextStyle(.mono, color: CCColor.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel(layout.summaryVoiceOver)
                    .accessibilityAddTraits(.isHeader)
                if let parts = layout.parts {
                    Text(parts)
                        .ccTextStyle(.mono, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: CCSpace.space4)
            if let running = layout.running {
                Text(running)
                    .ccTextStyle(.mono, color: CCColor.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, TerminalWorld.margin + TerminalWorld.inset)
        .frame(height: CCStudioPage.topBarHeight)
    }
}
