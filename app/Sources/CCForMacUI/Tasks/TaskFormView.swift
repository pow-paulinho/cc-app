import AppKit
import CCBoardView
import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// CC-38's forms as the catalog and the app know them: their size, and their states with
/// fixture data; and the Studio's pages with what they write (Scope it…, Move to Todo, Ask
/// for access…, File a task…). The form itself, over the Studio's window, is ``CCTaskFormSheet``.
public enum CCTaskFormPage {
    /// The form's size, in points: the confirmation sheet's, so that it fits under the
    /// Studio's title bar at the Studio's smallest, and its fields scroll past it.
    public static let size = CCWriteSheetPage.size

    public static let screen = CCScreen(id: "task-form", title: "A task's form", minimumSize: size, isResizable: false)

    /// Every state of the forms, with fixture data, for RenderScreens: a new task, empty, with
    /// its error, with the address known and with no answer; a task filed on an item and the
    /// difference of a stale one; the scoping form with the board's draft as choices, refused
    /// under its field, with a field the page cut, waiting on its sheet, drafted, and with no
    /// model to draft; and asking for access, as it opens and refused. CC-74: the scoping form
    /// with its title and the files the task expects to touch, and with the task's spec not read;
    /// and the amendment of a started task's ask, signed in and signed out. CC-85: the scoping
    /// form saying how near its task is to the gate: answers missing, a zone waiting on its owner,
    /// and ready.
    public static let entry = CCCatalogEntry(
        screen: screen,
        states: TaskFormFixtures.names.map { name in
            CCCatalogState(name) { CCTaskFormView(model: TaskFormFixtureModel(named: name)) }
        }, showsFocus: true, ground: .bgSolid)

    /// The Studio's pages that write a task: one in Triage, one in Todo, and a plan with an
    /// item unfiled and one stale.
    public static let pagesScreen = CCScreen(
        id: "studio-task-writes", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    public static let pages = CCCatalogEntry.studio(
        screen: pagesScreen,
        states: TaskFormFixtures.pageStates.map { entry in
            CCCatalogState(entry.name) { CCStudioView(model: CCStudioStates.model(entry.state)) }
        })
}

/// Passes the form's changes on to SwiftUI, and each control's value back to the form: a
/// field's text, a choice, an option on or off, how a zone is touched. The values are the
/// form's screen's; each change goes to the form, which says what it makes of it.
@MainActor
final class TaskFormObserver: ObservableObject {
    let model: any TaskFormViewModel

    init(_ model: any TaskFormViewModel) {
        self.model = model
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }

    /// An option of a field of several.
    struct Option: Hashable, Sendable {
        let field: TaskFormFieldID
        let id: String
    }

    /// A text, paragraph or lines field's text.
    subscript(text id: TaskFormFieldID) -> String {
        get {
            switch field(id)?.input {
            case .text(let value, _), .paragraph(let value, _), .lines(let value, _): value
            default: ""
            }
        }
        set { model.edit(id, newValue) }
    }

    /// The option chosen of a choice.
    subscript(choice id: TaskFormFieldID) -> String {
        get {
            guard case .choice(let options) = field(id)?.input else { return "" }
            return options.first(where: \.isChosen)?.id ?? ""
        }
        set { model.choose(id, newValue) }
    }

    /// Whether an option of several is on.
    subscript(option key: Option) -> Bool {
        get {
            guard case .several(let options) = field(key.field)?.input else { return false }
            return options.contains { $0.id == key.id && $0.isChosen }
        }
        set {
            if newValue != self[option: key] { model.choose(key.field, key.id) }
        }
    }

    /// How the task touches a zone: its mode, or "" for not at all.
    subscript(zone id: String) -> String {
        get {
            guard case .zones(let zones) = field(.zones)?.input else { return "" }
            return zones.first { $0.id == id }?.mode?.rawValue ?? ""
        }
        set { model.setZone(id, BoardView.Mode(rawValue: newValue)) }
    }

    private func field(_ id: TaskFormFieldID) -> TaskFormField? {
        model.screen.fields.first { $0.id == id }
    }
}

/// A form: what it is of, its title and what it does, the board's words when it said some,
/// its questions, who the board records, and Cancel, the draft, and the button that opens the
/// confirmation sheet. The words are the model's; this lays them out and hands each change to it.
public struct CCTaskFormView: View {
    @StateObject private var observer: TaskFormObserver

    public init(model: any TaskFormViewModel) {
        _observer = StateObject(wrappedValue: TaskFormObserver(model))
    }

    public var body: some View {
        CCTaskFormContent(observer: observer)
    }
}

/// A ``TaskFormScreen`` as the person sees it. Tab moves through the questions and the
/// buttons; Escape is Cancel; ⌘Return opens the confirmation sheet, as Return does in the
/// one-line field of a new task.
struct CCTaskFormContent: View {
    @ObservedObject var observer: TaskFormObserver
    @FocusState private var focus: TaskFormFieldID?

    private var screen: TaskFormScreen { observer.model.screen }
    private var model: any TaskFormViewModel { observer.model }

    var body: some View {
        let screen = self.screen
        VStack(alignment: .leading, spacing: CCSpace.space4) {
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text(screen.eyebrow)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(screen.title)
                    .ccTextStyle(.h3, color: CCColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let lede = screen.lede {
                    Text(lede)
                        .ccTextStyle(.body, color: CCColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let notice = screen.notice {
                TaskFormNoticeView(notice: notice)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: CCSpace.space5) {
                    ForEach(screen.fields) { field in
                        TaskFormFieldView(field: field, observer: observer, focus: $focus)
                    }
                    if let footer = screen.footer {
                        Text(footer)
                            .ccTextStyle(.small, color: CCColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, CCSpace.space1)
                .padding(.horizontal, CCSpace.space1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            // CC-85: how near the task is to the gate, in sight as the person types.
            if let readiness = screen.readiness {
                TaskFormReadinessStrip(readiness: readiness)
            }
            buttons
        }
        .padding(CCSpace.space6)
        .frame(width: CCTaskFormPage.size.width, height: CCTaskFormPage.size.height, alignment: .topLeading)
        .background(CCColor.bgSolid)
        .font(CCTextStyle.body.font)
        .onAppear { focus = screen.fields.first { $0.isEditable }?.id }
        // CC-74: the scope form and the amendment show their fields once the spec is read.
        .onChange(of: screen.fields.first { $0.isEditable }?.id) { first in
            if focus == nil { focus = first }
        }
        .onChange(of: screen.voiceOver) { text in
            if !text.isEmpty { CCPairingContent.post(text, asAlert: screen.notice?.tone == .danger) }
        }
        // CC-85: the preview of the gate says, politely, each change of what the task lacks.
        .onChange(of: screen.readiness?.voiceOver) { text in
            if let text { CCPairingContent.post(text, asAlert: false) }
        }
    }

    private var buttons: some View {
        HStack(spacing: CCSpace.space3) {
            if let extra = screen.extra {
                Button {
                    model.extra()
                } label: {
                    Text(extra.text)
                }
                .buttonStyle(.cc(.ghost))
                .disabled(!extra.isEnabled)
                .fixedSize()
                .accessibilityLabel(extra.voiceOver)
            }
            Spacer(minLength: 0)
            if screen.isBusy {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            }
            Button {
                model.cancel()
            } label: {
                Text(screen.cancel)
            }
            .buttonStyle(.cc(.outline))
            .keyboardShortcut(.cancelAction)
            .disabled(screen.isBusy)
            .fixedSize()
            Button {
                model.submit()
            } label: {
                Text(screen.submit.text)
            }
            .buttonStyle(.cc(.primary))
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!screen.submit.isEnabled)
            .fixedSize()
            .accessibilityLabel(screen.submit.voiceOver)
        }
    }
}

extension TaskFormField {
    /// The field takes typing: where the form puts focus as it opens.
    var isEditable: Bool {
        switch input {
        case .text, .paragraph, .lines: true
        case .choice, .several, .zones, .readOnly: false
        }
    }
}

/// CC-85: how near the task is to the gate with the answers as they stand, over the buttons,
/// so that it stays in sight as the person types: the count, and where it stands and what it
/// lacks, in a line or two; or why the core said nothing of it. The gate's own words about each
/// answer are under its field.
struct TaskFormReadinessStrip: View {
    let readiness: TaskFormReadiness

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
            if case .said(let summary) = readiness {
                Text(summary.score)
                    .ccTextStyle(.small, color: summary.tone.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, CCSpace.space2)
                    .background(summary.tone.ground, in: Capsule())
            }
            Text(readiness.line)
                .ccTextStyle(.small, color: isSaid ? CCColor.textPrimary : CCColor.textSecondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .help(readiness.line)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(readiness.voiceOver)
    }

    private var isSaid: Bool {
        if case .said = readiness { true } else { false }
    }
}

/// One question: its label, what a person enters, the board's words or the hint under it,
/// and the draft's answer with Use.
struct TaskFormFieldView: View {
    let field: TaskFormField
    @ObservedObject var observer: TaskFormObserver
    var focus: FocusState<TaskFormFieldID?>.Binding

    private var model: any TaskFormViewModel { observer.model }

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            Text(field.label)
                .ccTextStyle(.body, color: CCColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            input
            if let error = field.error {
                Text(error)
                    .ccTextStyle(.small, color: CCColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else {
                if let hint = field.hint {
                    Text(hint)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                }
                // CC-85: the gate's own words about this answer as it stands. An input that
                // speaks the field's hint speaks them too; under the zones, VoiceOver reads them here.
                if let gate = field.gate {
                    Text(gate)
                        .ccTextStyle(.small, color: CCColor.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityHidden(inputSpeaksHint)
                }
            }
            if let suggestion = field.suggestion {
                TaskFormSuggestionView(suggestion: suggestion) { model.use(field.id) }
            }
        }
    }

    /// The input says the field's hint, and the gate's words, as VoiceOver's hint.
    private var inputSpeaksHint: Bool {
        switch field.input {
        case .text, .paragraph, .lines, .choice: true
        case .several, .zones, .readOnly: false
        }
    }

    @ViewBuilder
    private var input: some View {
        switch field.input {
        case .text(_, let placeholder):
            TextField(placeholder, text: $observer[text: field.id])
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .focused(focus, equals: field.id)
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: focus.wrappedValue == field.id)
                .onSubmit { model.submit() }
                .accessibilityLabel(field.label)
                .accessibilityHint(field.spokenHint)
        case .paragraph(_, let placeholder), .lines(_, let placeholder):
            // Several lines: Option-Return starts a new one, and Tab moves on, as in any of the
            // Mac's fields.
            TextField(placeholder, text: $observer[text: field.id], axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .focused(focus, equals: field.id)
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: focus.wrappedValue == field.id)
                .accessibilityLabel(field.label)
                .accessibilityHint(field.spokenHint)
        case .choice(let options):
            TaskFormChoice(field: field, options: options, chosen: $observer[choice: field.id])
        case .several(let options):
            StudioFlow(spacing: CCSpace.space2) {
                ForEach(options) { option in
                    Toggle(isOn: $observer[option: TaskFormObserver.Option(field: field.id, id: option.id)]) {
                        Text(option.text).ccTextStyle(.small, color: CCColor.textPrimary)
                    }
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("\(field.label): \(option.text)")
                }
            }
        case .zones(let zones):
            if !zones.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(zones.enumerated()), id: \.element.id) { index, zone in
                        TaskFormZoneRow(zone: zone, isFirst: index == 0, mode: $observer[zone: zone.id])
                    }
                }
                .background(CCColor.bgElev1, in: RoundedRectangle(cornerRadius: CCRadius.radiusCard))
                .overlay { RoundedRectangle(cornerRadius: CCRadius.radiusCard).strokeBorder(CCColor.border) }
            }
        case .readOnly(let value):
            Text(value)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(CCSpace.space3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CCColor.bgElev1, in: RoundedRectangle(cornerRadius: CCRadius.radiusSm))
                .accessibilityLabel("\(field.label): \(value)")
        }
    }
}

/// One of a few options, as segments; one of many, as a pop-up button. The chosen option's
/// hint under it, where it has one.
struct TaskFormChoice: View {
    let field: TaskFormField
    let options: [TaskFormOption]
    /// The id of the option chosen: each choice goes to the form.
    @Binding var chosen: String

    var body: some View {
        let option = options.first(where: \.isChosen)
        VStack(alignment: .leading, spacing: CCSpace.space1) {
            if options.isEmpty {
                EmptyView()
            } else if options.count <= 3 {
                picker(option).pickerStyle(.segmented)
            } else {
                picker(option).pickerStyle(.menu)
            }
            if let hint = option?.hint {
                Text(hint).ccTextStyle(.small, color: CCColor.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func picker(_ option: TaskFormOption?) -> some View {
        Picker(field.label, selection: $chosen) {
            ForEach(options) { option in
                Text(option.text).tag(option.id)
            }
        }
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(field.label)
        .accessibilityValue(option?.text ?? "")
        .accessibilityHint(field.spokenHint)
    }
}

/// A zone of the board's map: its name and risk, and how the task touches it.
struct TaskFormZoneRow: View {
    let zone: TaskFormZone
    let isFirst: Bool
    /// The zone's mode, or "" for not touched: each change goes to the form.
    @Binding var mode: String

    var body: some View {
        HStack(alignment: .center, spacing: CCSpace.space3) {
            VStack(alignment: .leading, spacing: 0) {
                Text(zone.name).ccTextStyle(.body, color: CCColor.textPrimary)
                if let detail = zone.detail {
                    Text(detail).ccTextStyle(.small, color: CCColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
            Picker(zone.name, selection: $mode) {
                Text("None").tag("")
                Text("Read").tag(BoardView.Mode.read.rawValue)
                Text("Write").tag(BoardView.Mode.write.rawValue)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel(zone.voiceOver)
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space2)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
    }
}

/// The draft's answer for a field, on the brand's soft ground, with Use: never applied by itself.
struct TaskFormSuggestionView: View {
    let suggestion: TaskFormSuggestion
    let use: @MainActor () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusSm)
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space3) {
            Text(suggestion.text)
                .ccTextStyle(.small, color: CCColor.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            Button {
                use()
            } label: {
                Text(suggestion.use)
            }
            .buttonStyle(.cc(.outline, size: .small))
            .fixedSize()
            .accessibilityLabel(suggestion.voiceOver)
        }
        .padding(.horizontal, CCSpace.space3)
        .padding(.vertical, CCSpace.space2)
        .background(CCColor.primarySoft, in: shape)
        .overlay { shape.strokeBorder(CCColor.borderBrand) }
    }
}

/// The line over a form's fields: the design system's alert, toned, with the board's words
/// whole under it.
struct TaskFormNoticeView: View {
    let notice: TaskFormNotice

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusLg)
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
            CCIconView(notice.tone == .success ? .checkmarkCircle02 : .alertCircle)
                .frame(width: CCSpace.space4, height: CCSpace.space4)
                .foregroundStyle(color)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                Text(notice.text).ccTextStyle(.body, color: color)
                ForEach(Array(notice.detail.enumerated()), id: \.offset) { _, words in
                    Text(words)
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

    private var color: Color {
        switch notice.tone {
        case .neutral, .busy: CCColor.info
        case .success: CCColor.success
        case .warning: CCColor.warning
        case .danger: CCColor.danger
        }
    }

    private var soft: Color {
        switch notice.tone {
        case .neutral, .busy: CCColor.infoSoft
        case .success: CCColor.successSoft
        case .warning: CCColor.warningSoft
        case .danger: CCColor.dangerSoft
        }
    }
}

/// What a page or a row writes inside the app (CC-38): Scope it…, Move to Todo, Ask for
/// access…, File a task… Each goes through the Studio's own action for it: a form, or the
/// confirmation sheet. Nothing is sent from here.
struct CCTaskActionButtons: View {
    let buttons: [ActionButton]
    let actions: StudioActions
    let size: CCButtonStyle.Size

    var body: some View {
        StudioFlow(spacing: CCSpace.space2) {
            ForEach(buttons) { button in
                Button {
                    actions.perform(button.action)
                } label: {
                    Text(button.text)
                }
                .buttonStyle(.cc(button.isPrimary ? .primary : .outline, size: size))
                .fixedSize()
                .accessibilityLabel(button.voiceOver)
            }
        }
    }
}
