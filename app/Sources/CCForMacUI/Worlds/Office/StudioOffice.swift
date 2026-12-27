import CCDesign
import CCStudioModel
import SwiftUI

/// The Office (CC-55): every paired board as a room on one floor, in the sidebar's order, the
/// board chosen first, and along the floor's foot the person's own office, for what waits on them
/// across every board. ``OfficeLayout`` decides where each room, desk, tray and paper lies within
/// the size the panel has, and what it leaves out; this view draws it, from tokens only, and
/// decides nothing. Every sign, desk, bubble and paper is a control that emits `WorldIntent.open`
/// of the place ``WorldPresenter`` gave it, which the Studio opens, over the Office: Back comes
/// back to the Office, and focus to the control that opened the page.
///
/// The keyboard goes room by room, each room a focus section of its own, then to the person's
/// office; in each room from the sign, desk by desk, each desk's bubble after it, to the tray.
struct StudioOffice: View {
    let screen: WorldScreen
    let emit: @MainActor (WorldIntent) -> Void
    /// The window's focus: a control of the Office is `.office` of its spot.
    let focus: FocusState<StudioFocus?>.Binding
    /// The place the control that opened the page Back closed opens: it takes focus as the
    /// Office shows again.
    var returnTo: Place? = nil
    /// Where that control lies.
    @State private var returnAnchor = StudioFocusAnchor("the Office's control Back returns to")

    var body: some View {
        GeometryReader { proxy in
            let layout = OfficeLayout(screen, size: OfficeStep.size(proxy.size))
            let returning = layout.spot(opening: returnTo)
            ZStack(alignment: .topLeading) {
                ForEach(layout.rooms) { room in
                    OfficeRoomView(
                        room: room, isChosen: room.id == screen.focus, emit: emit, focus: focus, returning: returning,
                        anchor: returnAnchor
                    )
                    .officePlace(room.frame)
                }
                if let leftOut = layout.boardsLeftOut {
                    OfficeBoardsLeftOutView(leftOut: leftOut).officePlace(leftOut.frame)
                }
                OfficeOwnView(own: layout.own, emit: emit, focus: focus, returning: returning, anchor: returnAnchor)
                    .officePlace(layout.own.frame)
            }
            .task(id: returnTo) {
                guard let returning else { return }
                await returnAnchor.settleWorldFocus(
                    on: .office(returning), get: { focus.wrappedValue }, set: { focus.wrappedValue = $0 })
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(World.office.name)
    }
}
