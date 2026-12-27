import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The worlds' switcher (CC-50), at the sidebar's foot under the This Mac card (CC-55): one
/// option for each world, its border and its options space-2 apart, so that the focus outline
/// of one, which reaches space-1 out, touches neither the border nor the next. It shows only
/// while there are two worlds or more, as the screen says (``StudioScreen/worlds``): Rooms, the
/// Office, Orbit and the Terminal in this build, four names the sidebar's width holds only with
/// each option as wide as its own (``StudioOptionsLayout``, CC-63). Tab reaches it after the
/// boards and This Mac's buttons, last in the sidebar since the appearance control under it went
/// to Settings (CC-77); VoiceOver reads it as one group, the world chosen selected. An option
/// emits its world's intent, which the Studio does: the model keeps the choice and shows the
/// world.
struct StudioWorldControl: View {
    let switcher: WorldSwitcher
    let emit: @MainActor (WorldIntent) -> Void

    var body: some View {
        let outer = RoundedRectangle(cornerRadius: CCRadius.radiusXl)
        StudioOptionsLayout(spacing: CCSpace.space2) {
            ForEach(switcher.options, id: \.world) { option in
                StudioWorldButton(option: option) { emit(option.intent) }
            }
        }
        .padding(CCSpace.space2)
        .overlay { outer.strokeBorder(CCColor.border) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(WorldSwitcher.title)
    }
}

/// One world of the switcher: its name, the world chosen in text-primary on a raised card inside
/// the border.
struct StudioWorldButton: View {
    let option: WorldSwitcher.Option
    let choose: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusMd)
        Button(action: choose) {
            Text(option.name)
                .ccTextStyle(.small, color: option.isSelected ? CCColor.textPrimary : CCColor.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, CCSpace.space1)
                .background {
                    if option.isSelected {
                        shape.fill(CCColor.bgElev1).ccShadow(.shadowSm, in: shape)
                    }
                }
                .overlay { shape.strokeBorder(option.isSelected ? CCColor.border : Color.clear) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .ccFocusRing(cornerRadius: CCRadius.radiusMd)
        .accessibilityLabel(option.voiceOver)
        .accessibilityAddTraits(option.isSelected ? .isSelected : [])
    }
}

/// Options side by side, `spacing` apart: each as wide as the others, while every option's name
/// fits so. Where one would not, the Terminal's
/// beside three others in the sidebar's width (CC-63), each is as wide as its name and an equal
/// share of the room left, so that no name is cut; and where the names together would not fit,
/// each gives up the same part of its width.
struct StudioOptionsLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = widths(in: proposal.width, of: subviews)
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: widths.reduce(0, +) + spacing * CGFloat(max(subviews.count - 1, 0)), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(in: bounds.width, of: subviews)) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }

    /// Each option's width in `width` points: an equal share while every name fits in one, else
    /// its name's and an equal share of what the names leave, or, where they leave nothing, its
    /// name's part of the room. Each its name's where the width is not given.
    private func widths(in width: CGFloat?, of subviews: Subviews) -> [CGFloat] {
        let names = subviews.map { $0.sizeThatFits(.unspecified).width }
        guard let width, width.isFinite, !names.isEmpty else { return names }
        let room = max(width - spacing * CGFloat(names.count - 1), 0)
        let equal = room / CGFloat(names.count)
        guard names.contains(where: { $0 > equal }) else { return names.map { _ in equal } }
        let total = names.reduce(0, +)
        guard total <= room else { return names.map { $0 * room / total } }
        let spare = (room - total) / CGFloat(names.count)
        return names.map { $0 + spare }
    }
}
