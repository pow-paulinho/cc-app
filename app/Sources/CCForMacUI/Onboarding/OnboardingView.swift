import AppKit
import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The onboarding's window: six steps from opening the app to a paired board's room in the
/// Studio, in the world picked (CC-68). One size fits every step, the pairing view in its
/// tallest state included, so a person cannot resize it.
public enum CCOnboardingPage {
    /// 720 points square: the pair step gives the pairing view the 600 points of its own
    /// window's height, under the step's note and over the footer, less the line on this Mac's
    /// boards where the step shows one, which its tallest state still fits above.
    public static let screen = CCScreen(
        id: "onboarding", title: OnboardingCopy.shared[.windowTitle], minimumSize: CGSize(width: 720, height: 720),
        isResizable: false)

    /// Every step, the pair step in the pairing view's states, the tools and the repositories
    /// found, not found and chosen, and each world chosen, with fixture data, for RenderScreens.
    public static let entry = CCCatalogEntry(screen: screen, states: CCOnboardingStates.all, showsFocus: true)
}

/// The onboarding of a model, the app's or a fixture of the catalog's: the step the model
/// shows, over the footer every step has. It draws them again each time the model says it
/// changed. Every word comes from the model's copy, by key.
public struct CCOnboardingView: View {
    @StateObject private var observer: OnboardingObserver

    public init(model: OnboardingModel) {
        _observer = StateObject(wrappedValue: OnboardingObserver(model))
    }

    public var body: some View {
        let model = observer.model
        VStack(spacing: 0) {
            step(of: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .focusSection()
            OnboardingFooterBar(footer: model.footer, copy: model.copy, back: model.back, next: model.next)
                .focusSection()
        }
        .font(CCTextStyle.body.font)
        .foregroundStyle(CCColor.textPrimary)
        .background(CCColor.canvas)
    }

    @ViewBuilder private func step(of model: OnboardingModel) -> some View {
        switch model.step {
        case .welcome:
            OnboardingWelcome(copy: model.copy)
        case .pair:
            OnboardingPair(pairing: model.pairing, boardsLine: model.boardsLine, copy: model.copy)
        case .tools:
            OnboardingMacStep(
                title: model.copy[.toolsTitle], lede: model.copy[.toolsLede], rows: model.tools, none: nil,
                later: model.copy[.toolsLater], actions: model.rowActions)
        case .repositories:
            OnboardingMacStep(
                title: model.copy[.repositoriesTitle], lede: model.copy[.repositoriesLede], rows: model.repositories,
                none: model.copy[.repositoriesNone], later: model.copy[.repositoriesLater], actions: model.rowActions)
        case .decisions:
            OnboardingDecisions(copy: model.copy)
        case .world:
            OnboardingWorld(
                world: model.world.world, appearance: model.appearance.appearance, copy: model.copy,
                chooseWorld: { model.choose($0) }, chooseAppearance: { model.choose($0) })
        }
    }
}

/// Passes a model's changes on to SwiftUI.
@MainActor
final class OnboardingObserver: ObservableObject {
    let model: OnboardingModel

    init(_ model: OnboardingModel) {
        self.model = model
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }
}

// MARK: - The steps

/// A step's page: its title, and its lede if it has one, over its content, inside the
/// window's margins, where the pairing view's page puts its own on the pair step.
struct OnboardingPage<Content: View>: View {
    let title: String
    let lede: String?
    let content: Content

    init(_ title: String, lede: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.lede = lede
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space6) {
            OnboardingHeading(title: title, lede: lede)
            content
        }
        .padding(CCSpace.space8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A step's title, and its lede, kept to the measure.
struct OnboardingHeading: View {
    let title: String
    let lede: String?

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space1) {
            Text(title).ccTextStyle(.h2).accessibilityAddTraits(.isHeader)
            if let lede {
                Text(lede)
                    .ccTextStyle(.body)
                    .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Step 1: the logo, still, what this version does, and the cycle's five words a line each.
struct OnboardingWelcome: View {
    let copy: OnboardingCopy

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space8) {
            StudioLogo(height: CCSpace.space10)
            OnboardingHeading(title: copy[.welcomeTitle], lede: copy[.welcomeLede])
            OnboardingList(title: copy[.welcomeCycle], lines: OnboardingText.cycle.map { copy[$0] })
        }
        .padding(CCSpace.space8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A titled list, a line to an item.
struct OnboardingList: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            CCSectionTitle(title).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                ForEach(lines, id: \.self) { line in
                    Text(line).ccTextStyle(.body, color: CCColor.textPrimary)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Step 2: the pairing view, the menu's Pair a board… as it is, over what the step says of
/// this Mac's boards, when it says anything (CC-18), and where the keys are kept. The line
/// stands over the keys' note, which keeps its place.
struct OnboardingPair: View {
    let pairing: any PairingViewModel
    let boardsLine: OnboardingBoardsLine?
    let copy: OnboardingCopy

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CCPairingView(model: pairing)
            if let boardsLine {
                OnboardingBoardsNote(line: boardsLine, copy: copy)
                    .padding(.horizontal, CCSpace.space8)
                    .padding(.bottom, CCSpace.space2)
            }
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                CCIconView(.key01)
                    .frame(width: CCSpace.space4, height: CCSpace.space4)
                    .foregroundStyle(CCColor.textSecondary)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
                Text(copy[.pairKeychain]).ccTextStyle(.small, color: CCColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, CCSpace.space8)
            .padding(.bottom, CCSpace.space6)
        }
    }
}

/// What the pair step says of this Mac's boards (CC-18), as the keys' note under it is drawn:
/// an icon, then a line of small text, here in text-primary. The icon is a tick in success
/// for the boards this Mac is paired with, and an alert in warning for none: the words say
/// it too, so the colour is never all that says it.
struct OnboardingBoardsNote: View {
    let line: OnboardingBoardsLine
    let copy: OnboardingCopy

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
            CCIconView(icon)
                .frame(width: CCSpace.space4, height: CCSpace.space4)
                .foregroundStyle(iconColor)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
            Text(copy.line(line))
                .ccTextStyle(.small, color: CCColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var icon: CCIcon {
        switch line {
        case .pairedWith: .checkmarkCircle02
        case .noLongerPaired: .alertCircle
        }
    }

    private var iconColor: Color {
        switch line {
        case .pairedWith: CCColor.success
        case .noLongerPaired: CCColor.warning
        }
    }
}

/// Steps 3 and 4 (CC-68): the tools, claude, codex (CC-65) and cycle, and the repositories, each
/// paired board's checkout on this Mac. Each is a row of each board's Agent sessions page, drawn
/// as the page draws it, in a card: where the program or the checkout is, or that it is not, and Choose…,
/// which opens the page's open panel over the onboarding. Under the card, that none of it is
/// needed to continue. With no row, `none` stands in the card's place: no board is paired. The
/// rows scroll, the card's Choose… brought into sight as Tab reaches it, in the room the pairing
/// view's tallest state leaves every step.
struct OnboardingMacStep: View {
    let title: String
    let lede: String
    let rows: [PageRow]
    let none: String?
    let later: String
    let actions: StudioActions

    var body: some View {
        OnboardingPage(title, lede: lede) {
            ScrollView {
                VStack(alignment: .leading, spacing: CCSpace.space4) {
                    if rows.isEmpty, let none {
                        Text(none).ccTextStyle(.body, color: CCColor.textSecondary)
                    } else {
                        StudioCard {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                StudioPageRow(row: row, isFirst: index == 0, actions: actions)
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(title)
                    }
                    Text(later)
                        .ccTextStyle(.body, color: CCColor.textSecondary)
                        .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Tab takes focus to a Choose… below the fold: the rows scroll to show where it went.
            .ccScrollsToFocus()
        }
    }
}

/// Step 5: how decisions work, as text: the grant, the ask, that decisions are made in the app
/// behind Touch ID (CC-41), and who answers an access request (CC-29, CC-37).
struct OnboardingDecisions: View {
    let copy: OnboardingCopy

    var body: some View {
        OnboardingPage(copy[.decisionsTitle]) {
            VStack(alignment: .leading, spacing: CCSpace.space6) {
                VStack(alignment: .leading, spacing: CCSpace.space3) {
                    ForEach(Array(OnboardingText.decisions.dropLast().enumerated()), id: \.offset) { index, text in
                        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                            Text("\(index + 1).").ccTextStyle(.body, color: CCColor.textSecondary).monospacedDigit()
                            Text(copy[text])
                                .ccTextStyle(.body, color: CCColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                if let never = OnboardingText.decisions.last {
                    Text(copy[never])
                        .ccTextStyle(.body, color: CCColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
        }
    }
}

/// Step 6 (CC-68): pick a world, beside the appearance. Rooms, Office, Orbit and Terminal, named
/// as the Studio's switcher names them, each a card over how it shows the boards; then System,
/// Light and Dark, each a card as the appearance step drew them. A person picks a card with a
/// click or with Space: the world is shown in the Studio at once, so that Open CC opens it there,
/// and the appearance is applied to every window at once.
struct OnboardingWorld: View {
    let world: World
    let appearance: Appearance
    let copy: OnboardingCopy
    let chooseWorld: @MainActor (World) -> Void
    let chooseAppearance: @MainActor (Appearance) -> Void
    @Environment(\.onboardingCardUnderPointer) private var underPointer

    var body: some View {
        OnboardingPage(copy[.worldTitle], lede: copy[.worldLede]) {
            VStack(alignment: .leading, spacing: CCSpace.space6) {
                OnboardingChoices(title: copy[.worldChoices]) {
                    ForEach(World.allCases, id: \.self) { choice in
                        OnboardingChoiceCard(
                            label: copy[OnboardingText.label(of: choice)], detail: copy[OnboardingText.detail(of: choice)],
                            isSelected: choice == world, showsHover: underPointer == .world(choice)
                        ) { chooseWorld(choice) }
                    }
                }
                OnboardingChoices(title: copy[.appearanceTitle]) {
                    ForEach(Appearance.allCases, id: \.self) { choice in
                        OnboardingChoiceCard(
                            label: copy[OnboardingText.label(of: choice)], detail: copy[OnboardingText.detail(of: choice)],
                            isSelected: choice == appearance, showsHover: underPointer == .appearance(choice)
                        ) { chooseAppearance(choice) }
                    }
                }
                Text(copy[.worldLater])
                    .ccTextStyle(.body, color: CCColor.textSecondary)
                    .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One choice among cards side by side, under its title: the worlds, or the appearances.
/// VoiceOver reads the cards as one group, named by the title, the one chosen selected. Every
/// card is as tall as the tallest, whose words wrap.
struct OnboardingChoices<Cards: View>: View {
    let title: String
    let cards: Cards

    init(title: String, @ViewBuilder cards: () -> Cards) {
        self.title = title
        self.cards = cards()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            CCSectionTitle(title).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: CCSpace.space3) { cards }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(title)
        }
    }
}

/// A world or an appearance to pick: its name and what it does. The one chosen is on the
/// brand's soft ground, inside the brand's border, with a tick: colour, ground and a mark,
/// never a heavier weight.
struct OnboardingChoiceCard: View {
    let label: String
    let detail: String
    let isSelected: Bool
    /// The catalog's: the card drawn as it is under the pointer.
    let showsHover: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                HStack(spacing: CCSpace.space2) {
                    Text(label).ccTextStyle(.body, color: CCColor.textPrimary)
                    Spacer(minLength: CCSpace.space2)
                    if isSelected {
                        CCIconView(.tick02)
                            .frame(width: CCSpace.space4, height: CCSpace.space4)
                            .foregroundStyle(CCColor.primaryText)
                    }
                }
                Text(detail)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(CCSpace.space4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(OnboardingCardStyle(isSelected: isSelected, showsHover: showsHover))
        .ccFocusRing(cornerRadius: CCRadius.radiusLg)
        .accessibilityLabel(label)
        .accessibilityHint(detail)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A world's or an appearance's card as a person points at it and presses it: on bg-elev-2,
/// as the design system's bordered button is, inside border-strong, as its field is, under
/// the pointer and while pressed, unless it is the one chosen, which keeps the brand's soft
/// ground and border. The ground shows it in dark and the border in light, where bg-elev-2
/// is two levels off white. Not bg-hover, a row's: in dark it is the same wash as bg, the
/// card's own ground. The keyboard's focus is the design system's outline round the card's
/// shape (`ccFocusRing`), as it is for every button.
struct OnboardingCardStyle: ButtonStyle {
    let isSelected: Bool
    /// The catalog's: the card drawn as it is under the pointer.
    let showsHover: Bool

    func makeBody(configuration: Configuration) -> some View {
        OnboardingCardBody(configuration: configuration, isSelected: isSelected, showsHover: showsHover)
    }

    /// The card's ground: the brand's soft one when it is the one chosen, bg-elev-2 under
    /// the pointer or pressed, and bg otherwise.
    static func ground(isSelected: Bool, isHovered: Bool, isPressed: Bool) -> CCColorToken {
        if isSelected { return .primarySoft }
        return isHovered || isPressed ? .bgElev2 : .bg
    }
}

private struct OnboardingCardBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    let showsHover: Bool
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        let isPointedAt = isHovered || showsHover || configuration.isPressed
        let ground = OnboardingCardStyle.ground(
            isSelected: isSelected, isHovered: isHovered || showsHover, isPressed: configuration.isPressed)
        configuration.label
            .background(Color.cc(ground), in: shape)
            .overlay {
                shape.strokeBorder(isSelected ? CCColor.borderBrand : isPointedAt ? CCColor.borderStrong : CCColor.border)
            }
            .contentShape(shape)
            .onHover { isHovered = $0 }
    }
}

/// A card of the world step: a world's, or an appearance's.
enum OnboardingCard: Hashable, Sendable {
    case world(World)
    case appearance(Appearance)
}

/// The card the catalog draws under the pointer: none in the app.
private struct OnboardingCardUnderPointer: EnvironmentKey {
    static let defaultValue: OnboardingCard? = nil
}

extension EnvironmentValues {
    /// The card drawn as it is under the pointer: the catalog's, for a picture of that state.
    var onboardingCardUnderPointer: OnboardingCard? {
        get { self[OnboardingCardUnderPointer.self] }
        set { self[OnboardingCardUnderPointer.self] = newValue }
    }
}

// MARK: - The footer

/// The footer of every step: Step N of 6, then why Continue cannot be pressed while it
/// cannot, Back, and Continue or Open CC. Continue is drawn as the window's primary button
/// unless the pairing view draws its own; Return presses the primary that can be pressed
/// (CCOnboardingWindow).
struct OnboardingFooterBar: View {
    let footer: OnboardingFooter
    let copy: OnboardingCopy
    let back: @MainActor () -> Void
    let next: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(CCColor.border).frame(height: 1)
            HStack(spacing: CCSpace.space3) {
                Text(copy.step(footer.step)).ccTextStyle(.small, color: CCColor.textSecondary)
                Spacer(minLength: CCSpace.space4)
                if let reason = footer.reason {
                    Text(copy[reason]).ccTextStyle(.small, color: CCColor.textSecondary)
                }
                if let label = footer.back {
                    Button(copy[label]) { back() }
                        .buttonStyle(.cc(.outline))
                }
                // The design system's primary while it is the window's one primary button,
                // its outline while the pairing view's own primary is.
                Button(copy[footer.next]) { next() }
                    .buttonStyle(.cc(footer.nextIsPrimary ? .primary : .outline))
                    .disabled(!footer.nextEnabled)
                    .accessibilityHint(footer.reason.map { copy[$0] } ?? "")
            }
            .padding(.horizontal, CCSpace.space8)
            .padding(.vertical, CCSpace.space4)
        }
    }
}
