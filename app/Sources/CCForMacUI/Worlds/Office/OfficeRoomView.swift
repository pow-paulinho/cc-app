import CCBoardView
import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// A board's room in the Office (CC-55), where ``OfficeLayout`` placed it: its wall, with the
/// door, the sign and the counts; its floor, with a desk for each task In Progress, a figure at
/// work at it and the task on its plate, a speech bubble while a request of the task waits on the
/// person; and its tray for the tasks In Review. The room of the board chosen in the sidebar has
/// the brand's border. Its controls are the layout's, in its order, each drawn by what it is: the
/// keyboard reaches them all in this room before the next, as the room is a focus section.
struct OfficeRoomView: View {
    let room: OfficeLayout.Room
    /// The board chosen in the sidebar, whose room comes first.
    let isChosen: Bool
    let emit: @MainActor (WorldIntent) -> Void
    /// The window's focus.
    let focus: FocusState<StudioFocus?>.Binding
    /// The control Back returns to, which the anchor lies under.
    let returning: OfficeSpot?
    let anchor: StudioFocusAnchor

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        ZStack(alignment: .topLeading) {
            OfficeDoor().officePlace(room.door, in: room.frame)
            if let counts = room.counts {
                Text(counts.text)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .lineLimit(officeLines(counts.frame.height))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityLabel(counts.row.voiceOver)
                    .officePlace(counts.frame, in: room.frame)
            }
            // A sign that opens nothing, once the board's key stopped working, is no control.
            if room.sign.place == nil {
                OfficeSignLabel(sign: room.sign)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(room.sign.voiceOver)
                    .officePlace(room.sign.frame, in: room.frame)
            }
            if let words = room.floorText {
                OfficeFloorWords(words: words).officePlace(words.frame, in: room.frame)
            }
            if let tray = room.tray {
                OfficeTray(tray: tray).officePlace(tray.frame, in: room.frame)
            }
            ForEach(room.controls) { control in
                button(control)
            }
        }
        .officeSize(room.frame)
        .background {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(CCColor.bgElev3)
                    .frame(height: OfficeStep.points(room.wall.height))
                Rectangle()
                    .fill(CCColor.borderStrong)
                    .frame(height: 1)
                CCColor.bgSolid
            }
            .clipShape(shape)
        }
        .overlay { shape.strokeBorder(isChosen ? CCColor.borderBrand : CCColor.border) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(room.board.name)
        .focusSection()
    }

    /// A control of the room, drawn by what it is.
    @ViewBuilder
    private func button(_ control: OfficeLayout.Control) -> some View {
        let under = control.spot == returning ? anchor : nil
        switch control.spot {
        case .sign:
            OfficeControl(
                control, in: room.frame, cornerRadius: CCRadius.radiusSm, help: "\(room.sign.name) · \(room.sign.status)",
                emit: emit, focus: focus, anchor: under
            ) {
                OfficeSignLabel(sign: room.sign)
            }
        case .desk(let key):
            if let desk = room.desks.first(where: { $0.id == key }) {
                OfficeControl(
                    control, in: room.frame, cornerRadius: CCRadius.radiusMd,
                    help: [desk.item.task, desk.item.title, desk.item.detail].compactMap { $0 }.joined(separator: " · "), emit: emit,
                    focus: focus,
                    anchor: under
                ) {
                    OfficeDeskLabel(desk: desk)
                }
            }
        case .bubble(let key):
            if let requests = room.desks.first(where: { $0.id == key })?.bubble?.requests {
                OfficeControl(
                    control, in: room.frame, cornerRadius: CCRadius.radiusMd, help: requests.text, emit: emit, focus: focus,
                    anchor: under
                ) {
                    OfficeBubbleLabel()
                }
            }
        case .paper(let key):
            if let paper = room.tray?.papers.first(where: { $0.id == key }) {
                OfficeControl(
                    control, in: room.frame, cornerRadius: CCRadius.radiusXs,
                    help: [paper.item.task, paper.item.title].joined(separator: " · "), emit: emit, focus: focus, anchor: under
                ) {
                    OfficePaperLabel(item: paper.item)
                }
            }
        case .more(_, let list):
            if list == .inProgress, let more = room.deskMore {
                OfficeControl(
                    control, in: room.frame, cornerRadius: CCRadius.radiusMd, help: more.row.text, emit: emit, focus: focus,
                    anchor: under
                ) {
                    OfficeDeskMoreLabel(more: more)
                }
            } else if let more = room.tray?.more {
                OfficeControl(
                    control, in: room.frame, cornerRadius: CCRadius.radiusXs, help: more.row.text, emit: emit, focus: focus,
                    anchor: under
                ) {
                    OfficeTrayMoreLabel(more: more)
                }
            }
        case .inbox:
            // The person's own office's, never a room's.
            EmptyView()
        }
    }
}

// MARK: - On the wall

/// The sign on a room's door: the board's name, and whether its last read worked, with its
/// mark: a tick while it did, and the room's line in its tone once it did not.
struct OfficeSignLabel: View {
    let sign: OfficeLayout.Sign

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusSm)
        HStack(spacing: CCSpace.space2) {
            if let mark {
                CCIconView(mark.icon)
                    .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(mark.color)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(sign.name)
                    .ccTextStyle(.small, color: CCColor.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(sign.status)
                    .ccTextStyle(.small, color: statusColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, CCSpace.space2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background { shape.fill(CCColor.bgSolid) }
        .overlay { shape.strokeBorder(CCColor.borderStrong) }
    }

    /// The tick of a read that worked, or the alert of one that did not, in its tone; none
    /// while nothing has been read.
    private var mark: (icon: CCIcon, color: Color)? {
        switch sign.state {
        case .worked: (.checkmarkCircle02, CCColor.success)
        case .notRead: nil
        case .failed(let tone): (.alertCircle, tone.color)
        }
    }

    private var statusColor: Color {
        if case .failed(let tone) = sign.state { return tone.color }
        return CCColor.textSecondary
    }
}

// MARK: - On the floor

/// A desk and the task at work at it: the figure behind the desk, and the plate under it with
/// the task's id, its title and the time its grant has left. A figure whose grant ran out is in
/// the warning's colour, as the plate's line is.
struct OfficeDeskLabel: View {
    let desk: OfficeLayout.Desk

    var body: some View {
        ZStack(alignment: .topLeading) {
            OfficeFigure(color: desk.item.detailTone == .warning ? CCColor.warning : CCColor.primary)
                .officePlace(desk.figure, in: desk.frame)
            OfficeDesk().officePlace(desk.desk, in: desk.frame)
            OfficePlate(item: desk.item).officePlace(desk.plate, in: desk.frame)
        }
    }
}

/// The plate under a desk: the task's id, its title, and its grant or its last update, as the
/// room's row says them, one line each.
struct OfficePlate: View {
    let item: WorldItem

    var body: some View {
        VStack(spacing: 0) {
            Text(item.task)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .lineLimit(1)
            Text(item.title)
                .ccTextStyle(.small, color: CCColor.textPrimary)
                .lineLimit(1)
            if let detail = item.detail {
                Text(detail)
                    .ccTextStyle(.small, color: item.detailTone == .warning ? CCColor.warning : CCColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, CCSpace.space1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// The speech bubble over a figure whose task has a request waiting on the person: a key, on
/// the warning's ground.
struct OfficeBubbleLabel: View {
    var body: some View {
        let shape = OfficeBubbleShape()
        CCIconView(.key01)
            .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
            .foregroundStyle(CCColor.warning)
            .padding(.bottom, CCSpace.space2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { shape.fill(CCColor.warningSoft) }
            .overlay { shape.stroke(CCColor.warning) }
    }
}

/// The floor's last place, while the board has more tasks In Progress than it holds: how many
/// more there are, in the room's words, as a link to the Board page, which lists them all. In the
/// last seat, an empty desk over the words; on the line under the desks, the words alone, or how
/// many more where the line is short for them.
struct OfficeDeskMoreLabel: View {
    let more: OfficeLayout.More

    var body: some View {
        if let desk = more.desk {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: CCRadius.radiusXs)
                    .strokeBorder(CCColor.borderStrong, style: CCStudioPage.emptyBorder)
                    .officePlace(desk, in: more.frame)
                Text(more.row.text)
                    .ccTextStyle(.small, color: CCColor.primaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(officeLines(more.label.height))
                    .padding(.horizontal, CCSpace.space1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .officePlace(more.label, in: more.frame)
            }
        } else {
            HStack(spacing: CCSpace.space1) {
                ViewThatFits(in: .horizontal) {
                    Text(more.row.text).ccTextStyle(.small, color: CCColor.primaryText).lineLimit(1)
                    Text(more.short).ccTextStyle(.small, color: CCColor.primaryText).lineLimit(1)
                }
                CCIconView(.arrowRight01)
                    .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(CCColor.primaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The room's words where it has no desk: that no task is In Progress, that the board is read
/// for the first time, or its line, with its mark, in its tone.
struct OfficeFloorWords: View {
    let words: OfficeLayout.FloorText

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
            if let tone = words.tone {
                CCIconView(.alertCircle)
                    .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(tone.color)
            }
            Text(words.text)
                .ccTextStyle(.small, color: words.tone?.color ?? CCColor.textSecondary)
                .lineLimit(officeLines(words.frame.height))
        }
        .padding(CCSpace.space2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The tray

/// A room's tray for its tasks In Review, and what it says it holds: its papers and its last
/// place are the room's controls, drawn over it.
struct OfficeTray: View {
    let tray: OfficeLayout.Tray

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusSm)
        ZStack(alignment: .topLeading) {
            if let title = tray.title {
                Text(title)
                    .ccTextStyle(.micro, color: CCColor.textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .officePlace(tray.label, in: tray.frame)
            } else {
                CCIconView(.inbox)
                    .foregroundStyle(CCColor.textSecondary)
                    .officePlace(tray.label, in: tray.frame)
            }
        }
        .officeSize(tray.frame)
        .background { shape.fill(CCColor.bgElev3) }
        .overlay { shape.strokeBorder(CCColor.borderStrong) }
        .accessibilityHidden(true)
    }
}

/// A paper in a tray: a task In Review, by its id.
struct OfficePaperLabel: View {
    let item: WorldItem

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusXs)
        Text(item.task)
            .ccTextStyle(.small, color: CCColor.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, CCSpace.space1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { shape.fill(CCColor.bgSolid) }
            .overlay { shape.strokeBorder(CCColor.border) }
    }
}

/// The tray's last place, while the board has more tasks In Review than it holds: how many more.
struct OfficeTrayMoreLabel: View {
    let more: OfficeLayout.More

    var body: some View {
        HStack(spacing: CCSpace.space1) {
            Text(more.short)
                .ccTextStyle(.small, color: CCColor.primaryText)
                .lineLimit(1)
            CCIconView(.arrowRight01)
                .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                .foregroundStyle(CCColor.primaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
