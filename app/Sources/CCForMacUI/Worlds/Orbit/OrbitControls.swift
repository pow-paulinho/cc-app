import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// A board's body: its disc, and its name and state, under the disc or, for the board the
/// person chose, beside it. Pressed, the board becomes the one the person chose, which Orbit
/// draws nearest. VoiceOver reads the sidebar's words for the board, and the room's line as a
/// hint while its read did not work.
struct OrbitBodyButton: View {
    let planet: OrbitPicture.Body
    let isFocused: Bool
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            ZStack(alignment: .topLeading) {
                OrbitDisc(planet: planet)
                    .frame(width: planet.disc.width, height: planet.disc.height)
                    .offset(x: planet.disc.x - planet.frame.x, y: planet.disc.y - planet.frame.y)
                OrbitTag(planet: planet)
                    .frame(width: planet.tag.width, height: planet.tag.height, alignment: planet.isChosen ? .leading : .top)
                    .offset(x: planet.tag.x - planet.frame.x, y: planet.tag.y - planet.frame.y)
            }
            .frame(width: planet.frame.width, height: planet.frame.height, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(OrbitButtonStyle(cornerRadius: CCRadius.radiusMd))
        .ccFocusRing(cornerRadius: CCRadius.radiusMd, isFocused: isFocused)
        .help(planet.notice ?? planet.name)
        .accessibilityLabel(planet.voiceOver)
        .accessibilityHint(planet.notice ?? "")
        .accessibilityAddTraits(planet.isChosen ? .isSelected : [])
    }
}

/// A body's disc: the board's nine dots on it, the board the person chose ringed in the
/// selected colour; a board whose read did not work ringed in its tone, dashed, behind the
/// alert circle.
struct OrbitDisc: View {
    let planet: OrbitPicture.Body

    var body: some View {
        ZStack {
            if let tone = planet.statusTone {
                Circle().fill(tone.soft)
                Circle().strokeBorder(tone.color, style: CCStudioPage.emptyBorder)
                CCIconView(.alertCircle)
                    .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(tone.color)
            } else if planet.isChosen {
                Circle().fill(CCColor.primarySoft)
                Circle().strokeBorder(CCColor.primary, lineWidth: CCFocusRing.width)
                OrbitSignature(dots: planet.signature, on: CCColor.primaryText)
            } else {
                Circle().fill(CCColor.bgElev2)
                Circle().strokeBorder(CCColor.borderStrong)
                OrbitSignature(dots: planet.signature, on: CCColor.textSecondary)
            }
        }
    }
}

/// Nine dots, three by three, which tell the boards apart at a glance.
struct OrbitSignature: View {
    let dots: [Bool]
    let on: Color

    var body: some View {
        Grid(horizontalSpacing: CCSpace.space1, verticalSpacing: CCSpace.space1) {
            ForEach(0..<3, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { column in
                        let index = row * 3 + column
                        Circle()
                            .fill(dots.indices.contains(index) && dots[index] ? on : CCColor.border)
                            .frame(width: CCSpace.space1, height: CCSpace.space1)
                    }
                }
            }
        }
    }
}

/// A body's words: the board's name, and its state, in the room's tone on its soft ground while
/// its read did not work. On the panel's ground, so that a ring that runs under them stops at
/// their edge.
struct OrbitTag: View {
    let planet: OrbitPicture.Body

    var body: some View {
        VStack(alignment: planet.isChosen ? .leading : .center, spacing: 0) {
            Text(planet.name)
                .ccTextStyle(.small, color: CCColor.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let tone = planet.statusTone {
                Text(planet.status)
                    .ccTextStyle(.small, color: tone.color)
                    .lineLimit(1)
                    .padding(.horizontal, CCSpace.space1)
                    .background(tone.soft, in: Capsule())
            } else {
                Text(planet.status)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, CCSpace.space1)
        .background(CCColor.bgElev1, in: RoundedRectangle(cornerRadius: CCRadius.radiusXs))
    }
}

/// An item on a ring: its id on a chip in the ring's colours, a request's warning, a task In
/// Review's info, a task In Progress's raised ground, edged in warning while a request of its
/// waits on the person. Pressed, its page opens; VoiceOver reads its row's words in the room,
/// and the pointer shows its title.
struct OrbitItemButton: View {
    let item: OrbitPicture.Item
    let isFocused: Bool
    let press: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusSm)
        Button(action: press) {
            Text(item.label)
                .ccTextStyle(.mono, color: ink)
                .lineLimit(1)
                .padding(.horizontal, CCSpace.space2)
                .frame(width: item.frame.width, height: item.frame.height)
                .background(ground, in: shape)
                .overlay { if item.ring == .working && item.item.waitsOnPerson { shape.strokeBorder(CCColor.warning) } }
                .contentShape(shape)
        }
        .buttonStyle(OrbitButtonStyle(cornerRadius: CCRadius.radiusSm))
        .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: isFocused)
        .help(item.help)
        .accessibilityLabel(item.voiceOver)
    }

    /// The chip's words. No ring holds a question (CC-67): it needs the person now, as a request.
    private var ink: Color {
        switch item.ring {
        case .request, .question: CCColor.warning
        case .review: CCColor.info
        case .working: CCColor.textPrimary
        }
    }

    /// The chip's ground.
    private var ground: Color {
        switch item.ring {
        case .request, .question: CCColor.warningSoft
        case .review: CCColor.infoSoft
        case .working: CCColor.bgElev2
        }
    }
}

/// The end of a ring that leaves items out: how many, dashed as the rings are. Pressed, the list
/// that holds them all opens: the board's access requests, or its Board page.
struct OrbitMoreButton: View {
    let more: OrbitPicture.More
    let isFocused: Bool
    let press: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusSm)
        Button(action: press) {
            Text(more.text)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, CCSpace.space2)
                .frame(width: more.frame.width, height: more.frame.height)
                .background(CCColor.bgElev1, in: shape)
                .overlay { shape.strokeBorder(CCColor.borderStrong, style: CCStudioPage.emptyBorder) }
                .contentShape(shape)
        }
        .buttonStyle(OrbitButtonStyle(cornerRadius: CCRadius.radiusSm))
        .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: isFocused)
        .help(more.voiceOver)
        .accessibilityLabel(more.voiceOver)
    }
}

/// The picture's controls under the pointer and while pressed: edged in border-strong, as a
/// field is, over whatever ground the control has.
struct OrbitButtonStyle: ButtonStyle {
    let cornerRadius: Double

    func makeBody(configuration: Configuration) -> some View {
        OrbitButtonBody(configuration: configuration, cornerRadius: cornerRadius)
    }
}

private struct OrbitButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let cornerRadius: Double
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(isHovered || configuration.isPressed ? CCColor.borderStrong : Color.clear)
            }
            .onHover { isHovered = $0 }
    }
}
