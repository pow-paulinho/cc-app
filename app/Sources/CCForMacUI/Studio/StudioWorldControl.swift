import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The switcher over the sidebar's boards (CC-50): one option for each world, as the
/// appearance control has one for each appearance, and drawn as it is, its border and its
/// options space-2 apart. It shows only while there are two worlds or more, as the screen says
/// (``StudioScreen/worlds``): this build has Rooms alone, so no window draws it yet. Tab
/// reaches it first in the sidebar, before the boards; VoiceOver reads it as one group, the
/// world chosen selected. An option emits its world's intent, which the Studio does: the
/// model keeps the choice and shows the world.
struct StudioWorldControl: View {
    let switcher: WorldSwitcher
    let emit: @MainActor (WorldIntent) -> Void

    var body: some View {
        let outer = RoundedRectangle(cornerRadius: CCRadius.radiusXl)
        HStack(spacing: CCSpace.space2) {
            // By position: a test lists one world twice, which no build has.
            ForEach(switcher.options.indices, id: \.self) { index in
                let option = switcher.options[index]
                StudioWorldButton(option: option) { emit(option.intent) }
            }
        }
        .padding(CCSpace.space2)
        .overlay { outer.strokeBorder(CCColor.border) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(WorldSwitcher.title)
    }
}

/// One world of the switcher, drawn as an appearance is in the appearance control.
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
