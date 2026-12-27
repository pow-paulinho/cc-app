import AppKit
import CCBoardView
import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// The confirmation sheet as the catalog and the app know it (CC-29): its size, and its states
/// with fixture data. The sheet itself, over the Studio's window, is ``CCWriteSheet``.
public enum CCWriteSheetPage {
    /// The sheet's size, in points: it fits under the Studio's title bar at the Studio's
    /// smallest, and its facts scroll past it.
    public static let size = CGSize(width: 600, height: 600)

    public static let screen = CCScreen(id: "write-sheet", title: "Confirm a decision", minimumSize: size, isResizable: false)

    /// Every state of the sheet, with fixture data, for RenderScreens: an approval and a
    /// denial waiting for the person, Touch ID cancelled, waiting for Touch ID, sending,
    /// done, refused by a team board in its own words, and with no answer.
    public static let entry = CCCatalogEntry(screen: screen, states: states, showsFocus: true, ground: .bgSolid)

    /// CC-38's sheets follow CC-29's: a task's writes before the gate, and asking for access;
    /// and the amendment of a started task's ask, signed in, signed out and done (CC-74).
    static let states: [CCCatalogState] = (WriteFixtures.all + TaskFormFixtures.sheets).map { fixture in
        CCCatalogState(fixture.name) { CCWriteSheetView(model: WriteFixtureModel(fixture)) }
    }
}

/// Passes the confirmation's changes on to SwiftUI.
@MainActor
final class WriteSheetObserver: ObservableObject {
    let model: any WriteConfirmationViewModel

    init(_ model: any WriteConfirmationViewModel) {
        self.model = model
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }
}

/// The confirmation sheet: what the decision is and where it goes, then where the
/// confirmation is, over Cancel and the button that asks for Touch ID. The words are the
/// model's; this lays them out and hands each press to it.
public struct CCWriteSheetView: View {
    @StateObject private var observer: WriteSheetObserver

    public init(model: any WriteConfirmationViewModel) {
        _observer = StateObject(wrappedValue: WriteSheetObserver(model))
    }

    public var body: some View {
        let model = observer.model
        CCWriteSheetContent(
            screen: model.screen, confirm: { model.confirm() }, cancel: { model.cancel() }, choose: { model.choose($0) },
            edit: { model.edit($0, $1) },
            copyMade: { model.copyMade() }, openPlace: { model.openPlace() }, chooseEngine: { model.choose(engine: $0) },
            takeOffer: { model.takeOffer() })
    }
}

/// A ``WriteSheet`` as the person sees it.
struct CCWriteSheetContent: View {
    let screen: WriteSheet
    let confirm: @MainActor () -> Void
    let cancel: @MainActor () -> Void
    /// The time box of an approval made as a person (CC-37).
    var choose: @MainActor (BoardWrite.TimeBox) -> Void = { _ in }
    /// What the person types into a move's fields (CC-40).
    var edit: @MainActor (TaskMove.Field, String) -> Void = { _, _ in }
    /// Copy, beside a credential the board made (CC-41).
    var copyMade: @MainActor () -> Void = {}
    /// Open the session, once a start started it (CC-60): the sheet closes onto its place.
    var openPlace: @MainActor () -> Void = {}
    /// What a session's start runs, Claude Code or Codex, while the app names both (CC-65).
    var chooseEngine: @MainActor (SessionsView.Engine) -> Void = { _ in }
    /// The next step once a project or a repository was made (CC-75): the sheet closes first.
    var takeOffer: @MainActor () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space4) {
            VStack(alignment: .leading, spacing: CCSpace.space2) {
                Text(screen.title)
                    .ccTextStyle(.h3, color: CCColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(screen.lede)
                    .ccTextStyle(.body, color: CCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                // CC-62: what cycle printed, first, once a close, a send-back or a hand-in ran as cycle.
                if let printed = screen.printed {
                    WriteSheetPrintedView(printed: printed)
                    Rectangle().fill(CCColor.border).frame(height: 1)
                }
                WriteSheetFacts(facts: screen.facts)
                // CC-40: what a move asks for, under its facts.
                if !screen.fields.isEmpty {
                    Rectangle().fill(CCColor.border).frame(height: 1)
                    WriteSheetFieldsView(fields: screen.fields, edit: edit)
                }
            }
            .frame(maxHeight: .infinity)
            .background(CCColor.bgElev1, in: RoundedRectangle(cornerRadius: CCRadius.radiusCard))
            .overlay { RoundedRectangle(cornerRadius: CCRadius.radiusCard).strokeBorder(CCColor.border) }
            // A decision made as a person (CC-37): the owner and placeholder checks, then how
            // long an approval opens the zone for, before anything is sent.
            if !screen.checks.isEmpty {
                WriteSheetChecks(checks: screen.checks)
            }
            if !screen.timeBoxes.isEmpty {
                WriteSheetTimeBoxes(choices: screen.timeBoxes, choose: choose)
            }
            // CC-65: what a session's start runs, while the app names both claude and codex.
            if !screen.engines.isEmpty {
                WriteSheetEngines(choices: screen.engines, choose: chooseEngine)
            }
            if let status = screen.status {
                WriteSheetStatusView(status: status)
            }
            // CC-41: a credential the board made, once, with Copy.
            if let made = screen.made {
                WriteSheetMadeView(made: made, copy: copyMade)
            }
            buttons
        }
        .padding(CCSpace.space6)
        .frame(width: CCWriteSheetPage.size.width, height: CCWriteSheetPage.size.height, alignment: .topLeading)
        .background(CCColor.bgSolid)
        .font(CCTextStyle.body.font)
        .onChange(of: screen.voiceOver) { text in
            if !text.isEmpty { CCPairingContent.post(text, asAlert: screen.status?.tone == .danger) }
        }
    }

    private var buttons: some View {
        HStack(spacing: CCSpace.space3) {
            Spacer(minLength: 0)
            if screen.isBusy {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
            // Escape presses Cancel, while Cancel does anything: not while the write is on its way.
            Button {
                cancel()
            } label: {
                Text(screen.cancel)
            }
            .buttonStyle(.cc(.outline))
            .keyboardShortcut(.cancelAction)
            .disabled(!screen.canCancel)
            .fixedSize()
            // Not the default button: Return does not ask for Touch ID, a press does.
            if let title = screen.confirm {
                Button {
                    confirm()
                } label: {
                    HStack(spacing: CCSpace.space2) {
                        CCIconView(.lock).frame(width: CCSpace.space4, height: CCSpace.space4)
                        Text(title)
                    }
                }
                .buttonStyle(.cc(.primary))
                // CC-40: and until a move's fields say what it needs.
                .disabled(screen.isBusy || !screen.canConfirm)
                .fixedSize()
            }
            // CC-60: the session a start started, beside Close.
            if let opens = screen.opens {
                Button {
                    openPlace()
                } label: {
                    Text(opens.text)
                }
                .buttonStyle(.cc(.primary))
                .fixedSize()
                .accessibilityLabel(opens.voiceOver)
            }
            // CC-75: the next step once a project or a repository was made, beside Close: the
            // person's to take, and nothing takes it on its own.
            if let offer = screen.offer {
                Button {
                    takeOffer()
                } label: {
                    Text(offer.text)
                }
                .buttonStyle(.cc(.primary))
                .fixedSize()
                .accessibilityLabel(offer.voiceOver)
            }
        }
    }
}

/// The sheet's facts: each label beside its value, the values wrapped whole.
struct WriteSheetFacts: View {
    let facts: [PageFact]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: CCSpace.space4, verticalSpacing: CCSpace.space2) {
            ForEach(facts) { fact in
                GridRow {
                    Text(fact.label)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityHidden(true)
                    Text(fact.value)
                        .ccTextStyle(.body, color: CCColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityLabel(fact.voiceOver)
                }
            }
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Where the confirmation is: the design system's alert, toned, with its icon, its line and,
/// under it, the board's words whole.
struct WriteSheetStatusView: View {
    let status: WriteSheetStatus

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
            CCIconView(icon)
                .frame(width: CCSpace.space4, height: CCSpace.space4)
                .foregroundStyle(color)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text(status.text).ccTextStyle(.body, color: color)
                if let detail = status.detail {
                    Text(detail)
                        .ccTextStyle(.small, color: CCColor.textPrimary)
                        .textSelection(.enabled)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(soft, in: shape)
        .overlay { shape.strokeBorder(color) }
        .accessibilityElement(children: .combine)
    }

    private var icon: CCIcon {
        switch status.tone {
        case .success: .checkmarkCircle02
        case .neutral, .busy: .lock
        case .warning, .danger: .alertCircle
        }
    }

    private var color: Color {
        switch status.tone {
        case .neutral, .busy: CCColor.info
        case .success: CCColor.success
        case .warning: CCColor.warning
        case .danger: CCColor.danger
        }
    }

    private var soft: Color {
        switch status.tone {
        case .neutral, .busy: CCColor.infoSoft
        case .success: CCColor.successSoft
        case .warning: CCColor.warningSoft
        case .danger: CCColor.dangerSoft
        }
    }
}

// MARK: - Deciding as the signed-in person (CC-37)

/// The owner and placeholder checks of a decision made as a person: each with its icon, toned
/// passed, failed or not read, and its words, as the presenter made them.
struct WriteSheetChecks: View {
    let checks: [WriteSheetCheck]

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            Text(WriteSheetPresenter.checksLabel)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(checks) { check in
                HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                    CCIconView(icon(check.tone))
                        .frame(width: CCSpace.space4, height: CCSpace.space4)
                        .foregroundStyle(color(check.tone))
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
                    VStack(alignment: .leading, spacing: CCSpace.space1) {
                        Text(check.label).ccTextStyle(.small, color: CCColor.textSecondary)
                        Text(check.text)
                            .ccTextStyle(.body, color: CCColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func icon(_ tone: WriteSheetStatus.Tone) -> CCIcon {
        switch tone {
        case .success: .checkmarkCircle02
        case .warning, .danger: .alertCircle
        case .neutral, .busy: .lock
        }
    }

    private func color(_ tone: WriteSheetStatus.Tone) -> Color {
        switch tone {
        case .success: CCColor.success
        case .warning: CCColor.warning
        case .danger: CCColor.danger
        case .neutral, .busy: CCColor.info
        }
    }
}

/// How long an approval made as a person opens the zone for: the four time boxes side by side,
/// the one chosen selected. A choice is the person's until Touch ID is asked; then they hold.
struct WriteSheetTimeBoxes: View {
    let choices: [WriteSheetChoice]
    let choose: @MainActor (BoardWrite.TimeBox) -> Void
    /// The time box the control shows chosen: the sheet's, until another is chosen.
    @State private var chosen: BoardWrite.TimeBox

    init(choices: [WriteSheetChoice], choose: @escaping @MainActor (BoardWrite.TimeBox) -> Void) {
        self.choices = choices
        self.choose = choose
        _chosen = State(initialValue: Self.selected(in: choices))
    }

    private static func selected(in choices: [WriteSheetChoice]) -> BoardWrite.TimeBox {
        choices.first(where: \.isSelected)?.timeBox ?? choices.first?.timeBox ?? ProposedWrite.defaultTimeBox
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space1) {
            Text(WriteSheetPresenter.timeBoxLabel)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .accessibilityHidden(true)
            Picker(WriteSheetPresenter.timeBoxLabel, selection: $chosen) {
                ForEach(choices) { choice in
                    Text(choice.text).tag(choice.timeBox)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(choices.contains { !$0.isEnabled })
            .accessibilityLabel(WriteSheetPresenter.timeBoxLabel)
            .accessibilityValue(choices.first { $0.timeBox == chosen }?.text ?? "")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: chosen) { box in
            if box != Self.selected(in: choices) { choose(box) }
        }
        .onChange(of: choices) { choices in
            let selected = Self.selected(in: choices)
            if selected != chosen { chosen = selected }
        }
    }
}

/// What a session's start runs (CC-65): Claude Code or Codex, in the segmented control a time box
/// is chosen in, while the app names both programs. The words are the model's.
struct WriteSheetEngines: View {
    let choices: [WriteSheetEngine]
    let choose: @MainActor (SessionsView.Engine) -> Void
    /// The engine the control shows chosen: the sheet's, until another is chosen.
    @State private var chosen: SessionsView.Engine

    init(choices: [WriteSheetEngine], choose: @escaping @MainActor (SessionsView.Engine) -> Void) {
        self.choices = choices
        self.choose = choose
        _chosen = State(initialValue: Self.selected(in: choices))
    }

    private static func selected(in choices: [WriteSheetEngine]) -> SessionsView.Engine {
        choices.first(where: \.isSelected)?.engine ?? choices.first?.engine ?? .claude
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space1) {
            Text(SessionStartSheetPresenter.engineLabel)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .accessibilityHidden(true)
            Picker(SessionStartSheetPresenter.engineLabel, selection: $chosen) {
                ForEach(choices) { choice in
                    Text(choice.text).tag(choice.engine)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(choices.contains { !$0.isEnabled })
            .accessibilityLabel(SessionStartSheetPresenter.engineLabel)
            .accessibilityValue(choices.first { $0.engine == chosen }?.text ?? "")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: chosen) { engine in
            if engine != Self.selected(in: choices) { choose(engine) }
        }
        .onChange(of: choices) { choices in
            let selected = Self.selected(in: choices)
            if selected != chosen { chosen = selected }
        }
    }
}

/// A credential the board made (CC-41): its value once, selectable, with Copy beside it and
/// what to do with it under it. VoiceOver reads what it is, never the secret itself; Copy
/// puts it on the pasteboard as a secret. It goes with the sheet.
struct WriteSheetMadeView: View {
    let made: WriteSheetMade
    let copy: @MainActor () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            Text(made.label)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space3) {
                Text(made.value)
                    .font(CCTextStyle.mono.font)
                    .foregroundStyle(CCColor.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(made.voiceOver)
                Button {
                    copy()
                } label: {
                    HStack(spacing: CCSpace.space2) {
                        CCIconView(.copy01).frame(width: CCSpace.space4, height: CCSpace.space4)
                        Text(made.copy)
                    }
                }
                .buttonStyle(.cc(.outline, size: .small))
                .fixedSize()
                .accessibilityLabel("\(made.copy) the \(made.label.lowercased())")
            }
            Text(made.note)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CCColor.bgElev1, in: shape)
        .overlay { shape.strokeBorder(CCColor.border) }
    }
}

// MARK: - CC-41

/// The confirmation sheet of each change of an owner's administration, with fixture data
/// (CC-41): a setting, a zone, a member added, refused and removed, a machine revoked, a code
/// confirmed and signed out, an invite ticket made and a connector copied. The ticket and the
/// connector are made up, and say so.
public enum CCAdminSheetPage {
    public static let screen = CCScreen(
        id: "admin-sheet", title: "Confirm a change", minimumSize: CCWriteSheetPage.size, isResizable: false)

    public static let entry = CCCatalogEntry(screen: screen, states: states, showsFocus: true, ground: .bgSolid)

    static let states: [CCCatalogState] = AdminFixtures.sheets.map { fixture in
        CCCatalogState(fixture.name) { CCWriteSheetView(model: WriteFixtureModel(fixture)) }
    }
}

// MARK: - CC-75

/// The confirmation sheet of a new project and of a repository added, with fixture data
/// (CC-75): each waiting for the person, refused in the board's words, made with the next step
/// beside Close (the repository, then the offer to pair this Mac with its board), an address
/// another project had, a session the board no longer takes, and no answer.
public enum CCProjectSheetPage {
    public static let screen = CCScreen(
        id: "project-sheet", title: "Confirm a project", minimumSize: CCWriteSheetPage.size, isResizable: false)

    public static let entry = CCCatalogEntry(screen: screen, states: states, showsFocus: true, ground: .bgSolid)

    static let states: [CCCatalogState] = ProjectFixtures.sheets.map { fixture in
        CCCatalogState(fixture.name) { CCWriteSheetView(model: WriteFixtureModel(fixture)) }
    }
}
