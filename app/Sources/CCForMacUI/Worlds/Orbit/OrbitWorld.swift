import CCDesign
import CCStudioModel
import SwiftUI

/// Orbit (CC-56): the person at the centre and every paired board round them, the board the
/// person chose nearest, at the top, and each board's requests and tasks on three rings by how
/// soon they need the person. A top bar sums up what waits across the boards, says what the
/// rings mean, and what the picture has no room for; under it, the picture ``OrbitLayout`` places
/// for the size the panel gives it.
///
/// Every body and item is a control that emits the place the world's presenter gave it, with
/// the room's VoiceOver words for the same row: Orbit decides nothing. Nothing orbits: the
/// picture stands still, so that each control can be read and pressed where it is. Tab reaches
/// every control; the arrow keys go board by board, left and right, and down a board's
/// controls ring by ring from its body, up and down.
struct OrbitWorld: View {
    let screen: WorldScreen
    let emit: @MainActor (WorldIntent) -> Void
    /// The window's focus: a control of Orbit is `.orbit` of its stop, what it draws, a board, an
    /// item's key or a ring's end, never the place it opens, which several items share (CC-50's
    /// lesson). The window's first focus stays on the sidebar's first board.
    let focus: FocusState<StudioFocus?>.Binding
    /// The place of the control that opened the page Back closed: the first control that opens
    /// it takes focus again as Orbit shows.
    var returnTo: Place? = nil

    /// Where the control Back returns to lies.
    @State private var returnAnchor = StudioFocusAnchor("the control Back returns to in Orbit")

    /// The picture's sizes, from the design system's tokens.
    nonisolated static let metrics = OrbitLayout.Metrics(
        margin: CCSpace.space4, gap: CCSpace.space2, bodyDisc: CCSpace.space10,
        bodyTag: OrbitSize(width: CCSpace.space16 + CCSpace.space16, height: CCSpace.space10 + CCSpace.space1),
        personDisc: CCSpace.space12, personTag: OrbitSize(width: CCSpace.space12, height: CCSpace.space6),
        item: OrbitSize(width: CCSpace.space16 + CCSpace.space4, height: CCSpace.space6), labelHeight: CCSpace.space5,
        letter: CCSpace.space2, labelInset: CCSpace.space2)

    /// The picture's size in a panel of `panel` points: what the top bar and its rule leave.
    nonisolated static func field(in panel: CGSize) -> OrbitSize {
        OrbitSize(width: max(panel.width, 0), height: max(panel.height - CCStudioPage.topBarHeight - 1, 0))
    }

    var body: some View {
        GeometryReader { proxy in
            let picture = OrbitLayout.picture(screen, size: Self.field(in: proxy.size), metrics: Self.metrics)
            let returnStop = returnTo.flatMap { picture.stop(opening: $0) }
            VStack(spacing: 0) {
                OrbitTopBar(waiting: screen.waiting, note: picture.note)
                Rectangle().fill(CCColor.border).frame(height: 1)
                OrbitField(picture: picture, focus: focus, returnStop: returnStop, anchor: returnAnchor, emit: emit)
            }
            .task(id: returnTo) {
                guard let returnStop else { return }
                await returnAnchor.settleWorldFocus(
                    on: .orbit(returnStop), get: { focus.wrappedValue }, set: { focus.wrappedValue = $0 })
            }
        }
    }
}

/// Orbit's top bar: what waits on the person across every board, as the world sums the boards
/// up, the legend under it, and what the picture has no room for at its end.
struct OrbitTopBar: View {
    let waiting: WorldWaiting
    let note: String?

    var body: some View {
        HStack(spacing: CCSpace.space4) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                    Text(waiting.count ?? waiting.voiceOver)
                        .ccTextStyle(.h4)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityLabel(waiting.voiceOver)
                        .accessibilityAddTraits(.isHeader)
                    if let parts = waiting.parts {
                        Text(parts)
                            .ccTextStyle(.small, color: CCColor.textSecondary)
                            .lineLimit(1)
                            .accessibilityHidden(true)
                    }
                }
                Text(OrbitPicture.legend)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: CCSpace.space4)
            if let note {
                Text(note)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(note)
            }
        }
        .padding(.horizontal, CCSpace.space6)
        .frame(height: CCStudioPage.topBarHeight)
    }
}
