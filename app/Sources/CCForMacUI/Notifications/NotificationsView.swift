import CCDesign
import CCFixtures
import CCStudioModel
import SwiftUI

/// The Notifications window (CC-7): CC's menu, Notifications…, and the Studio's This Mac
/// card open it. Per paired board, a switch for each kind of notification, in two groups
/// (CC-32), every one on
/// until a person turns it off; while System Settings has notifications off for CC, one line
/// that says so, and a button that opens System Settings at Notifications.
public enum CCNotificationsPage {
    public static let screen = CCScreen(
        id: "notifications", title: NotificationsPresenter.title, minimumSize: CGSize(width: 520, height: 600))

    /// Every state of the window, with fixture data, for RenderScreens.
    public static let entry = CCCatalogEntry(screen: screen, states: CCNotificationsStates.all, showsFocus: true)

    /// The widest the window's column gets, in points: the window's minimum width, inside
    /// the page's margins, so that a wide window keeps its lines short.
    static let column: CGFloat = 456
}

/// The window held in one state, with fixture data: what the catalog draws. Its switches
/// and its button do nothing.
@MainActor
public final class CCNotificationsFixture: NotificationsViewModel {
    public let screen: NotificationsScreen
    public var onChange: (@MainActor () -> Void)?

    public init(_ screen: NotificationsScreen) {
        self.screen = screen
    }

    public func perform(_ action: NotificationsAction) {}
}

/// The catalog's states of the window: ``NotificationFixtures``', each in the view.
enum CCNotificationsStates {
    static let all: [CCCatalogState] = NotificationFixtures.all.map { state in
        CCCatalogState(state.name) { CCNotificationsView(model: CCNotificationsFixture(state.screen)) }
    }
}

/// The window of a model: the app's, around its notifier, or a fixture of the catalog. It
/// draws the model's screen again each time the model says it changed.
public struct CCNotificationsView: View {
    @StateObject private var observer: NotificationsObserver

    public init(model: any NotificationsViewModel) {
        _observer = StateObject(wrappedValue: NotificationsObserver(model))
    }

    public var body: some View {
        let model = observer.model
        CCNotificationsContent(screen: model.screen) { model.perform($0) }
    }
}

/// Passes a model's changes on to SwiftUI.
@MainActor
final class NotificationsObserver: ObservableObject {
    let model: any NotificationsViewModel

    init(_ model: any NotificationsViewModel) {
        self.model = model
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }
}

/// The window's content: a ``NotificationsScreen`` as the person sees it. The words, the
/// switches and the button are the screen's; this lays them out and hands each flip and
/// press to `perform`. Tab moves through the button and the switches, Space flips a switch.
///
/// Open System Settings and the list of boards are each a focus section (CC-46), as the
/// Studio's sidebar and room are (CC-14). SwiftUI orders Tab by where each control is in the
/// window at that moment, a control scrolled out of sight included. In one section, a list
/// scrolled down puts its first switches above the button, so after the last switch Tab went
/// to the first switch, and never to Open System Settings again. Each section's controls now
/// come together, and Tab goes from the last switch to the next section, the button's.
public struct CCNotificationsContent: View {
    let screen: NotificationsScreen
    let perform: @MainActor (NotificationsAction) -> Void

    public init(screen: NotificationsScreen, perform: @escaping @MainActor (NotificationsAction) -> Void) {
        self.screen = screen
        self.perform = perform
    }

    public var body: some View {
        CCPage(screen.title, lede: screen.lede) {
            VStack(alignment: .leading, spacing: CCSpace.space5) {
                if let denied = screen.denied {
                    VStack(alignment: .leading, spacing: CCSpace.space3) {
                        NotificationsDeniedLine(text: denied.text)
                        Button(denied.button) { perform(denied.action) }
                            .buttonStyle(.cc(.outline))
                            .fixedSize()
                    }
                    .focusSection()
                }
                if let empty = screen.empty {
                    Text(empty)
                        .ccTextStyle(.body, color: CCColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !screen.boards.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: CCSpace.space4) {
                            ForEach(screen.boards) { board in
                                NotificationsBoardCard(board: board, perform: perform)
                            }
                        }
                    }
                    .ccScrollsToFocus()
                    .focusSection()
                }
            }
            .frame(maxWidth: CCNotificationsPage.column, alignment: .leading)
        }
    }
}

/// Notifications are off for CC in System Settings: the design system's alert, in warning,
/// with its icon, on its soft ground, as the pairing view's notices are.
struct NotificationsDeniedLine: View {
    let text: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
            CCIconView(.alertCircle)
                .frame(width: CCSpace.space4, height: CCSpace.space4)
                .foregroundStyle(CCColor.warning)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
            Text(text)
                .ccTextStyle(.body, color: CCColor.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CCColor.warningSoft, in: shape)
        .overlay { shape.strokeBorder(CCColor.warning) }
        .accessibilityElement(children: .combine)
    }
}

/// A board's card: its name, and a row for each kind of notification with its switch, under
/// the heading of its group: what needs you, and what happened (CC-32).
struct NotificationsBoardCard: View {
    let board: NotificationsBoard
    let perform: @MainActor (NotificationsAction) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusCard)
        VStack(alignment: .leading, spacing: CCSpace.space4) {
            Text(board.title)
                .ccTextStyle(.h4)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            ForEach(board.groups) { group in
                VStack(alignment: .leading, spacing: CCSpace.space4) {
                    Text(group.title)
                        .ccTextStyle(.micro, color: CCColor.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.switches) { item in
                        NotificationsSwitchRow(item: item, perform: perform)
                    }
                }
            }
        }
        .padding(CCSpace.space5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { shape.fill(CCColor.bgElev1) }
        .overlay { shape.strokeBorder(CCColor.border) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(board.title)
    }
}

/// A kind of notification on a board: its name and what turns it on, and its switch, in the
/// brand's colour while on. VoiceOver reads the switch by the kind and the board, 'Hand-ins
/// on pow/cc-app', and what turns it on as its hint.
struct NotificationsSwitchRow: View {
    let item: NotificationSwitch
    let perform: @MainActor (NotificationsAction) -> Void
    /// What the switch shows: the screen's, and a flip at once, until the screen follows it.
    @State private var isOn: Bool

    init(item: NotificationSwitch, perform: @escaping @MainActor (NotificationsAction) -> Void) {
        self.item = item
        self.perform = perform
        _isOn = State(initialValue: item.isOn)
    }

    var body: some View {
        HStack(alignment: .center, spacing: CCSpace.space4) {
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text(item.label).ccTextStyle(.body, color: CCColor.textPrimary)
                Text(item.detail)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The switch carries the words for VoiceOver.
            .accessibilityHidden(true)
            NotificationsSwitch(isOn: $isOn, label: item.voiceOver, hint: item.detail)
        }
        // A flip hands the screen's action on; a change of the screen's brings the switch along.
        .onChange(of: isOn) { on in
            if on != item.isOn { perform(item.action) }
        }
        .onChange(of: item.isOn) { on in
            isOn = on
        }
    }
}

/// The window's switch (CC-45): a SwiftUI button drawn as a switch, which Tab and Space reach
/// as they reach every other control of the app's windows. CC-45 drew it in the place of the
/// system's switch, an AppKit view, taking that switch for why Tab never came back out of the
/// list. Tab went round this switch the same way, and the cause was the list's place in the
/// Tab order (CC-46, ``CCNotificationsContent``). The track is primary while on and ink-500
/// while off, each at 3:1 or more on the board's card in both themes; the knob is ink-50, as a
/// primary button's label is, at the trailing end while on and at the leading end while off.
/// VoiceOver reads it as the system's switch, by `label`, with `hint`, and flips it as it flips
/// that one.
struct NotificationsSwitch: View {
    @Binding var isOn: Bool
    let label: String
    let hint: String

    /// The track: space-10 by space-6, the space tokens nearest the system's switch.
    static let width = CCSpace.space10
    static let height = CCSpace.space6
    /// The knob: space-5 across, as far from the track's end as from its top and bottom.
    static let knob = CCSpace.space5
    static var inset: CGFloat { (height - knob) / 2 }

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Capsule()
                .fill(isOn ? CCColor.primary : CCColor.ink500)
                .frame(width: Self.width, height: Self.height)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(CCColor.ink50)
                        .frame(width: Self.knob, height: Self.knob)
                        .padding(.horizontal, Self.inset)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .ccFocusRing(cornerRadius: CCRadius.radiusPill)
        .accessibilityRepresentation {
            Toggle(label, isOn: $isOn)
                .toggleStyle(.switch)
                .accessibilityHint(hint)
        }
    }
}
