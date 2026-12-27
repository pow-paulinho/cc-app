import CCDesign
import CCStudioModel
import CCTerminal
import CCTokens
import SwiftUI

/// What a session's page shows in its terminal's slot (CC-61): in the Studio's window, the
/// session's terminal itself, which the core attaches; in the catalog, the terminal's place
/// showing one of its notices, which asks the core nothing and starts nothing; and in a window
/// with no core, the slot's words alone.
public enum StudioSessionTerminal: Sendable {
    /// No terminal: the slot's words alone.
    case words
    /// The session's terminal: the attach the core names for it, asked for through `attach`,
    /// CCCoreLink's `terminalAttach`.
    case attach(SessionTerminalModel.Attach)
    /// The terminal's place showing `notice`, as it does while no terminal runs in it.
    case still(SessionTerminalNotice)
}

private struct StudioSessionTerminalKey: EnvironmentKey {
    static let defaultValue = StudioSessionTerminal.words
}

extension EnvironmentValues {
    /// What a session's page shows in its terminal's slot: the Studio's window's (CC-61).
    public var studioSessionTerminal: StudioSessionTerminal {
        get { self[StudioSessionTerminalKey.self] }
        set { self[StudioSessionTerminalKey.self] = newValue }
    }
}

/// Where a session's terminal goes on its page (CC-60): the words that say where claude runs,
/// and under them, while the core lists a session in it, the terminal itself (CC-61), where the
/// person types and CC for Mac never does. The terminal takes the slot's width, and a height of
/// its own in the page's scroll view. Leaving the page ends the attach; the session runs on in
/// herdr-core.
struct StudioTerminalSlot: View {
    let slot: SessionTerminalSlot
    @Environment(\.studioSessionTerminal) private var terminal

    /// The terminal's height in the page: 24 lines of its monospaced type.
    static var terminalHeight: CGFloat { CCTextStyle.mono.lineHeight * 24 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusCard)
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            caption
            if let live = slot.live {
                switch terminal {
                case .words:
                    EmptyView()
                case .attach(let attach):
                    framed(SessionTerminal(terminal: live, attach: attach))
                case .still(let notice):
                    framed(SessionTerminalStill(notice))
                }
            }
        }
        .padding(CCSpace.space4).frame(maxWidth: .infinity, alignment: .leading)
        .background(CCColor.bgElev1, in: shape).overlay { shape.strokeBorder(CCColor.border) }
        .accessibilityElement(children: .contain)
    }

    /// What the slot says: that the person types here and CC for Mac never does, and where claude
    /// runs. VoiceOver reads it as one.
    private var caption: some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                CCIconView(.computerTerminal01).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(CCColor.textSecondary).alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
                Text(slot.typing).ccTextStyle(.body, color: CCColor.textPrimary).fixedSize(horizontal: false, vertical: true)
            }
            Text(slot.text).ccTextStyle(.small, color: CCColor.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel(slot.voiceOver)
    }

    /// The terminal's place, at the slot's width and the terminal's height, inside its border.
    private func framed(_ place: some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusInput)
        return place
            .frame(maxWidth: .infinity)
            .frame(height: Self.terminalHeight)
            .clipShape(shape)
            .overlay { shape.strokeBorder(CCColor.border) }
    }
}
