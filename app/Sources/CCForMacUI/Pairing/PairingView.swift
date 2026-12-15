import AppKit
import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The pairing view's window: the menu's Pair a board… and Unpair… open it, and the
/// onboarding will host its view.
public enum CCPairingPage {
    public static let screen = CCScreen(id: "pairing", title: "Pairing", minimumSize: CGSize(width: 560, height: 600))

    /// Every state of the view, with fixture data, for RenderScreens.
    public static let entry = CCCatalogEntry(screen: screen, states: CCPairingStates.all, showsFocus: true)

    /// The widest the view's column gets, in points: the window's minimum width, inside the
    /// page's margins, so that a wide window keeps the lines a person reads short.
    static let column: CGFloat = 496
}

/// The pairing view of a model: the app's flow, or a fixture of the catalog. It draws the
/// model's screen again each time the model says it changed.
public struct CCPairingView: View {
    @StateObject private var observer: PairingObserver

    public init(model: any PairingViewModel) {
        _observer = StateObject(wrappedValue: PairingObserver(model))
    }

    public var body: some View {
        let model = observer.model
        CCPairingContent(
            screen: model.screen, boardText: $observer.boardText,
            announce: { text, asAlert in model.announce(text, asAlert: asAlert, through: CCPairingContent.post(_:asAlert:)) }
        ) { operation in
            model.perform(operation)
        }
    }
}

/// Passes a model's changes on to SwiftUI.
@MainActor
final class PairingObserver: ObservableObject {
    let model: any PairingViewModel

    init(_ model: any PairingViewModel) {
        self.model = model
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }

    var boardText: String {
        get { model.boardText }
        set { model.boardText = newValue }
    }
}

/// The pairing view: a ``PairingScreen`` as the person sees it. The words, the notices and
/// the buttons are the screen's; this lays them out, takes the board's name, and hands
/// each button press to `perform`. The field has focus whenever it is there to type in;
/// Return presses the primary button, Escape the cancel one.
public struct CCPairingContent: View {
    let screen: PairingScreen
    @Binding var boardText: String
    let perform: @MainActor (PairingOperation) -> Void
    /// Says the screen's announcement as it changes, and whether it is a failure's: through
    /// the model, which says it once however many views show its flow.
    let announce: @MainActor (_ text: String?, _ asAlert: Bool) -> Void
    @FocusState private var fieldHasFocus: Bool

    public init(
        screen: PairingScreen, boardText: Binding<String>,
        announce: @escaping @MainActor (_ text: String?, _ asAlert: Bool) -> Void,
        perform: @escaping @MainActor (PairingOperation) -> Void
    ) {
        self.screen = screen
        _boardText = boardText
        self.announce = announce
        self.perform = perform
    }

    public var body: some View {
        CCPage(screen.title, lede: screen.lede) {
            VStack(alignment: .leading, spacing: CCSpace.space5) {
                ForEach(Array(screen.notices.enumerated()), id: \.offset) { _, notice in
                    PairingNotice(notice: notice)
                }
                if let field = screen.field {
                    fieldView(field)
                }
                if let code = screen.code {
                    PairingCode(code: code)
                }
                if let progress = screen.progress {
                    HStack(spacing: CCSpace.space2) {
                        ProgressView().controlSize(.small)
                        Text(progress).ccTextStyle(.small, color: CCColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                // In a row, or one over the other when the row is wider than the column: the
                // three buttons of a lost key come close to it.
                VStack(alignment: .leading, spacing: CCSpace.space2) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: CCSpace.space3) { buttons }
                        VStack(alignment: .leading, spacing: CCSpace.space3) { buttons }
                    }
                    // What a button that leaves the app does, before it does it.
                    if let hint = screen.actions.lazy.compactMap(\.hint).first {
                        Text(hint)
                            .ccTextStyle(.small, color: CCColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: CCPairingPage.column, alignment: .leading)
        }
        .font(CCTextStyle.body.font)
        .defaultFocus($fieldHasFocus, true)
        .onAppear { focusField() }
        .onChange(of: screen.field?.isEnabled) { _ in focusField() }
        .onChange(of: screen.announcement) { text in announce(text, screen.announcesAFailure) }
    }

    private var buttons: some View {
        ForEach(screen.actions) { action in
            PairingButton(action: action, perform: perform)
        }
    }

    private func fieldView(_ field: PairingScreen.Field) -> some View {
        VStack(alignment: .leading, spacing: CCSpace.space1) {
            Text(field.label).ccTextStyle(.small, color: CCColor.textSecondary)
            TextField(field.placeholder, text: $boardText)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .autocorrectionDisabled()
                .focused($fieldHasFocus)
                // The design system's focus, in the place of the system's ring: the field's
                // bezel has the system's corners, which radius-sm matches.
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: fieldHasFocus)
                .disabled(!field.isEnabled)
                .accessibilityLabel(field.label)
                .accessibilityHint(field.error ?? field.hint)
            // The error takes the hint's place, under the field, and names the fix.
            Text(field.error ?? field.hint)
                .ccTextStyle(.small, color: field.error == nil ? CCColor.textSecondary : CCColor.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func focusField() {
        if screen.field?.isEnabled == true { fieldHasFocus = true }
    }

    /// Says a change of state aloud, as the console's live regions do: a failure as an
    /// alert, which interrupts, and progress or a result as a status, which waits its turn.
    static func post(_ text: String, asAlert: Bool) {
        let priority: NSAccessibilityPriorityLevel = asAlert ? .high : .medium
        NSAccessibility.post(
            element: NSApplication.shared, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: priority.rawValue])
    }
}

/// A notice: the design system's alert, toned, with its icon and words, on its soft ground.
struct PairingNotice: View {
    let notice: PairingScreen.Notice

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        let tone = notice.tone.color
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
            CCIconView(notice.tone == .success ? .checkmarkCircle02 : .alertCircle)
                .frame(width: CCSpace.space4, height: CCSpace.space4)
                .foregroundStyle(tone)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text(notice.title).ccTextStyle(.body, color: tone)
                Text(notice.detail).ccTextStyle(.small, color: tone)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(notice.tone.soft, in: shape)
        .overlay { shape.strokeBorder(tone) }
        .accessibilityElement(children: .combine)
    }
}

/// The code the board gave, the minutes it has left, and the steps that use it.
struct PairingCode: View {
    let code: PairingScreen.Code

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusCard)
        VStack(alignment: .leading, spacing: CCSpace.space4) {
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space4) {
                Text(code.code)
                    .ccTextStyle(.h1)
                    .monospacedDigit()
                    .textSelection(.enabled)
                    .accessibilityLabel("The code: \(code.spoken)")
                Spacer(minLength: CCSpace.space4)
                Text(code.timeLeft).ccTextStyle(.small, color: CCColor.textSecondary)
            }
            VStack(alignment: .leading, spacing: CCSpace.space2) {
                ForEach(Array(code.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                        Text("\(index + 1).").ccTextStyle(.body, color: CCColor.textSecondary).monospacedDigit()
                        Text(step).ccTextStyle(.body, color: CCColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(CCSpace.space5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CCColor.bg, in: shape)
        .overlay { shape.strokeBorder(CCColor.border) }
    }
}

/// A button of the screen's, in its role, in the design system's button: the primary one,
/// which Return presses; one a person can take back, outlined, which Escape presses; a
/// destructive one, the danger outline, which only a click, or Space once Tab has reached
/// it, presses. Busy, it keeps its look, with a spinner beside it.
struct PairingButton: View {
    let action: PairingScreen.Action
    let perform: @MainActor (PairingOperation) -> Void

    var body: some View {
        HStack(spacing: CCSpace.space2) {
            styled
                .disabled(!action.enabled)
                .accessibilityHint(action.hint ?? "")
            if action.busy {
                ProgressView().controlSize(.small).accessibilityLabel(action.label)
            }
        }
    }

    @ViewBuilder private var styled: some View {
        let press = { perform(action.operation) }
        switch action.role {
        case .primary:
            Button(action.label, action: press)
                .buttonStyle(CCButtonStyle(.primary, isBusy: action.busy))
                .keyboardShortcut(.defaultAction)
        case .secondary:
            Button(action.label, action: press)
                .buttonStyle(CCButtonStyle(.outline, isBusy: action.busy))
        case .destructive:
            // The danger outline, never the primary's fill, and not the default: Return
            // does not unpair. Its words and the page's say what it does.
            Button(action.label, role: .destructive, action: press)
                .buttonStyle(CCButtonStyle(.danger, isBusy: action.busy))
        case .cancel:
            Button(action.label, role: .cancel, action: press)
                .buttonStyle(CCButtonStyle(.outline, isBusy: action.busy))
                .keyboardShortcut(.cancelAction)
        }
    }
}

extension PairingScreen.Tone {
    /// The tone's colour: its words, its icon and its border.
    var color: Color {
        switch self {
        case .success: CCColor.success
        case .warning: CCColor.warning
        case .danger: CCColor.danger
        case .info: CCColor.info
        }
    }

    /// The tone's soft ground.
    var soft: Color {
        switch self {
        case .success: CCColor.successSoft
        case .warning: CCColor.warningSoft
        case .danger: CCColor.dangerSoft
        case .info: CCColor.infoSoft
        }
    }
}
