import CCBoardView
import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The person's own office (CC-55), along the floor's foot: their desk, and in their inbox a paper
/// for each thing that waits on them across every board, each pending request, then each question
/// of the sessions the person started (CC-67), then each task In Review, board by board, as many as
/// it holds; how many more wait, in its last place. Its wall says how many wait, as the Island
/// counts them. A paper is a control that opens its place, with
/// the room's words for its row; the keyboard reaches the papers after every room, as the office
/// is a focus section of its own.
struct OfficeOwnView: View {
    let own: OfficeLayout.Own
    let emit: @MainActor (WorldIntent) -> Void
    /// The window's focus.
    let focus: FocusState<StudioFocus?>.Binding
    /// The control Back returns to, which the anchor lies under.
    let returning: OfficeSpot?
    let anchor: StudioFocusAnchor

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        ZStack(alignment: .topLeading) {
            heading.officePlace(own.heading, in: own.frame)
            OfficeFigure(color: CCColor.textSecondary).officePlace(own.figure, in: own.frame)
            OfficeDesk().officePlace(own.desk, in: own.frame)
            RoundedRectangle(cornerRadius: CCRadius.radiusSm)
                .fill(CCColor.bgElev3)
                .accessibilityHidden(true)
                .officePlace(own.inbox, in: own.frame)
            ForEach(own.controls) { control in
                button(control)
            }
            if let leftOut = own.leftOut {
                Text(leftOut.text)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(officeLines(leftOut.frame.height))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(leftOut.voiceOver)
                    .officePlace(leftOut.frame, in: own.frame)
            }
        }
        .officeSize(own.frame)
        .background {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(CCColor.primaryTint)
                    .frame(height: OfficeStep.points(own.wall.height))
                Rectangle()
                    .fill(CCColor.borderStrong)
                    .frame(height: 1)
                CCColor.bgSolid
            }
            .clipShape(shape)
        }
        .overlay { shape.strokeBorder(CCColor.border) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(own.voiceOver)
        .focusSection()
    }

    /// A paper of the inbox, as a control.
    @ViewBuilder
    private func button(_ control: OfficeLayout.Control) -> some View {
        switch control.spot {
        case .inbox(let key):
            if let paper = own.papers.first(where: { $0.id == key }) {
                OfficeControl(
                    control, in: own.frame, cornerRadius: CCRadius.radiusXs,
                    help: ([paper.item.task, paper.item.title] + (paper.caption.map { [$0] } ?? [])).joined(separator: " · "),
                    emit: emit, focus: focus, anchor: control.spot == returning ? anchor : nil
                ) {
                    OfficeInboxPaper(paper: paper)
                }
            }
        case .sign, .desk, .bubble, .paper, .more:
            // A room's, never the person's own office's.
            EmptyView()
        }
    }

    /// 'Your office', then how many wait and what, or what the inbox says while nothing is in it.
    private var heading: some View {
        HStack(spacing: CCSpace.space2) {
            Text(own.title)
                .ccTextStyle(.small, color: CCColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let count = own.count {
                Text(count).ccTextStyle(.small, color: CCColor.primaryText)
            }
            if let parts = own.parts {
                Text(parts).ccTextStyle(.small, color: CCColor.textSecondary)
            } else if let empty = own.empty {
                Text(empty).ccTextStyle(.small, color: CCColor.textSecondary)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// A paper in the person's inbox: a request, with its key, a question (CC-67), with the room's
/// mark for it, or a task In Review, with an eye on it, by the task's id, and the board's repo
/// under it.
struct OfficeInboxPaper: View {
    let paper: OfficeLayout.Paper

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusXs)
        HStack(spacing: CCSpace.space1) {
            CCIconView(icon)
                .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(paper.item.task)
                    .ccTextStyle(.small, color: CCColor.textPrimary)
                    .lineLimit(1)
                if let caption = paper.caption {
                    Text(caption)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.horizontal, CCSpace.space1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background { shape.fill(CCColor.bgSolid) }
        .overlay { shape.strokeBorder(CCColor.border) }
    }

    /// A request's key, a question's mark, as the room and the Island draw it, and an eye on a
    /// task In Review.
    private var icon: CCIcon {
        switch paper.item.kind {
        case .request: .key01
        case .question: .helpCircle
        case .review, .working: .eye
        }
    }

    /// What waits on the person's decision or answer in the warning colour, as the Terminal marks
    /// it; a task In Review in the secondary.
    private var tint: Color {
        switch paper.item.kind {
        case .request, .question: CCColor.warning
        case .review, .working: CCColor.textSecondary
        }
    }
}

/// The floor's last place, while there are more boards than it holds: how many more, and that
/// the one chosen in the sidebar comes first. It opens nothing: the sidebar lists every board.
struct OfficeBoardsLeftOutView: View {
    let leftOut: OfficeLayout.LeftOut

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        VStack(spacing: CCSpace.space2) {
            CCIconView(.folder01)
                .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                .foregroundStyle(CCColor.textSecondary)
            Text(leftOut.text)
                .ccTextStyle(.body, color: CCColor.textPrimary)
                .lineLimit(2)
            if let detail = leftOut.detail {
                Text(detail)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .lineLimit(3)
            }
        }
        .multilineTextAlignment(.center)
        .padding(CCSpace.space3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { shape.strokeBorder(CCColor.borderStrong, style: CCStudioPage.emptyBorder) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(leftOut.voiceOver)
    }
}
