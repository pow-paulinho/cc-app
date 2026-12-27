import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// A world as one draws it: the screen's boards, laid out, and each item's press an intent.
struct OfficeView: View {
    let screen: WorldScreen
    let emit: @MainActor (WorldIntent) -> Void
    @FocusState.Binding var focus: Place?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            HStack(spacing: CCSpace.space4) {
                ForEach(screen.boards) { board in
                    desk(board, at: timeline.date)
                }
            }
        }
    }

    private func desk(_ board: WorldBoard, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            Text(board.name)
                .ccTextStyle(.small, color: CCColor.textSecondary)
            ForEach(board.working?.items ?? []) { item in
                Button {
                    withAnimation { emit(.open(item.place)) }
                } label: {
                    Text(item.title)
                }
                .focused($focus, equals: item.place)
                .accessibilityLabel(item.voiceOver)
                .accessibilityAction(named: Text(item.task)) { emit(.open(item.place)) }
            }
        }
        .background { RoundedRectangle(cornerRadius: CCRadius.radiusMd).fill(CCColor.bgElev1) }
    }
}
