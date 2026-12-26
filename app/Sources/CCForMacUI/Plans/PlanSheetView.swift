import AppKit
import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// A plan's forms and its editor as the catalog and the app know them (CC-39): their size, and
/// their states with fixture data; the confirmation sheet of each plan write; and the plans'
/// pages with their steps. The form itself, over the Studio's window, is ``CCPlanSheet``.
public enum CCPlanSheetPage {
    /// The confirmation sheet's size: it fits under the Studio's title bar at the Studio's
    /// smallest, and the fields scroll past it.
    public static let size = CCWriteSheetPage.size

    public static let screen = CCScreen(id: "plan-sheet", title: "A plan's form", minimumSize: size, isResizable: false)

    /// Every form and the editor, with fixture data, for RenderScreens: New plan from Markdown
    /// empty, filled, refused and past a limit; a proposal, a link, a close without and with a
    /// person signed in, a rejection and a move; and the editor reading, unreadable, editing a
    /// draft, an active plan with nobody signed in, the board's refusal, and what a change does.
    public static let entry = CCCatalogEntry(
        screen: screen,
        states: PlanWriteFixtures.forms.map { fixture in
            CCCatalogState(fixture.name) { CCPlanSheetView(model: fixture.model()) }
        }
            + PlanWriteFixtures.editors.map { fixture in
                CCCatalogState(fixture.name) { CCPlanSheetView(model: fixture.model()) }
            },
        showsFocus: true, ground: .bgSolid)

    /// The confirmation sheet of each of a plan's writes.
    public static let writeScreen = CCScreen(
        id: "plan-write-sheet", title: "Confirm a plan's step", minimumSize: CCWriteSheetPage.size, isResizable: false)

    public static let writes = CCCatalogEntry(
        screen: writeScreen,
        states: PlanWriteFixtures.sheets.map { fixture in
            CCCatalogState(fixture.name) { CCWriteSheetView(model: WriteFixtureModel(fixture)) }
        },
        showsFocus: true, ground: .bgSolid)
}

/// Passes the form's changes on to SwiftUI, and each control's value back to it.
@MainActor
final class PlanSheetObserver: ObservableObject {
    let model: any PlanSheetViewModel

    init(_ model: any PlanSheetViewModel) {
        self.model = model
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }

    /// A field's value, as the form holds it: each change goes to the form.
    subscript(value id: String) -> String {
        get { model.screen.groups.lazy.flatMap(\.fields).first { $0.id == id }?.value ?? "" }
        set { model.set(id, to: newValue) }
    }

    /// A toggle's value.
    subscript(on id: String) -> Bool {
        get { self[value: id] == "on" }
        set { model.set(id, to: newValue ? "on" : "off") }
    }
}

/// A plan's form or its editor: its title and what it does, what it is about, its fields in
/// groups, the board's words, and Cancel with the button that goes on. The words are the
/// model's; this lays them out and hands each change and press to it.
public struct CCPlanSheetView: View {
    @StateObject private var observer: PlanSheetObserver

    public init(model: any PlanSheetViewModel) {
        _observer = StateObject(wrappedValue: PlanSheetObserver(model))
    }

    public var body: some View {
        CCPlanSheetContent(observer: observer)
    }
}

/// A ``PlanSheetScreen`` as the person sees it. Tab moves through the fields and the buttons;
/// Escape is Cancel; ⌘Return presses the button that goes on.
struct CCPlanSheetContent: View {
    @ObservedObject var observer: PlanSheetObserver
    @FocusState private var focus: String?

    private var model: any PlanSheetViewModel { observer.model }

    var body: some View {
        let screen = model.screen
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
                VStack(alignment: .leading, spacing: CCSpace.space5) {
                    if !screen.facts.isEmpty {
                        WriteSheetFacts(facts: screen.facts)
                            .background(CCColor.bgElev1, in: RoundedRectangle(cornerRadius: CCRadius.radiusCard))
                            .overlay { RoundedRectangle(cornerRadius: CCRadius.radiusCard).strokeBorder(CCColor.border) }
                    }
                    ForEach(screen.groups) { group in
                        PlanFieldGroupView(group: group, observer: observer, focus: $focus, isBusy: screen.isBusy)
                    }
                }
                .padding(CCSpace.space1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            if let status = screen.status {
                WriteSheetStatusView(status: status)
            }
            buttons(screen)
        }
        .padding(CCSpace.space6)
        .frame(width: CCPlanSheetPage.size.width, height: CCPlanSheetPage.size.height, alignment: .topLeading)
        .background(CCColor.bgSolid)
        .font(CCTextStyle.body.font)
        .onChange(of: screen.voiceOver) { text in
            if !text.isEmpty { CCPairingContent.post(text, asAlert: screen.status?.tone == .danger) }
        }
    }

    private func buttons(_ screen: PlanSheetScreen) -> some View {
        HStack(spacing: CCSpace.space3) {
            ForEach(screen.secondary) { button in
                Button {
                    model.perform(button.action)
                } label: {
                    Text(button.text)
                }
                .buttonStyle(.cc(.ghost))
                .disabled(!button.isEnabled)
                .fixedSize()
                .accessibilityLabel(button.voiceOver)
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
            if let primary = screen.primary {
                Button {
                    model.perform(primary.action)
                } label: {
                    Text(primary.text)
                }
                .buttonStyle(.cc(.primary))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!primary.isEnabled || screen.isBusy)
                .fixedSize()
                .accessibilityLabel(primary.voiceOver)
            }
        }
    }
}

/// A group of fields under its heading: the editor's plan, a phase, the preview's changes and
/// the tasks it touches. Its lines read; its buttons add and remove.
struct PlanFieldGroupView: View {
    let group: PlanFieldGroup
    @ObservedObject var observer: PlanSheetObserver
    var focus: FocusState<String?>.Binding
    let isBusy: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            if let heading = group.heading {
                Text(heading)
                    .ccTextStyle(.h4, color: CCColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(Array(group.lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .ccTextStyle(.body, color: CCColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            ForEach(group.fields) { field in
                PlanFieldView(field: field, observer: observer, focus: focus, isBusy: isBusy)
            }
            if !group.buttons.isEmpty {
                PlanSheetButtons(buttons: group.buttons, model: observer.model, isBusy: isBusy)
            }
        }
    }
}

/// One field: its label, what the person types or chooses, its buttons, and why it cannot go
/// as it is, under it.
struct PlanFieldView: View {
    let field: PlanFieldRow
    @ObservedObject var observer: PlanSheetObserver
    var focus: FocusState<String?>.Binding
    let isBusy: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            if field.kind != .toggle {
                Text(field.label)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
                input
                if !field.buttons.isEmpty {
                    PlanSheetButtons(buttons: field.buttons, model: observer.model, isBusy: isBusy)
                }
            }
            if let error = field.error {
                Text(error)
                    .ccTextStyle(.small, color: CCColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.leading, field.isIndented ? CCSpace.space6 : 0)
        .disabled(isBusy)
    }

    @ViewBuilder
    private var input: some View {
        switch field.kind {
        case .line:
            TextField(field.placeholder, text: $observer[value: field.id])
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .focused(focus, equals: field.id)
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: focus.wrappedValue == field.id)
                .accessibilityLabel(field.voiceOver)
                .accessibilityHint(field.error ?? "")
        case .text:
            // Several lines: Option-Return starts a new one, and Tab moves on.
            TextField(field.placeholder, text: $observer[value: field.id], axis: .vertical)
                .lineLimit(2...10)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .focused(focus, equals: field.id)
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: focus.wrappedValue == field.id)
                .accessibilityLabel(field.voiceOver)
                .accessibilityHint(field.error ?? "")
        case .choice(let choices):
            Picker(field.label, selection: $observer[value: field.id]) {
                ForEach(choices) { choice in
                    Text(choice.text).tag(choice.value)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(field.voiceOver)
            .accessibilityValue(choices.first { $0.value == field.value }?.text ?? "")
        case .toggle:
            Toggle(isOn: $observer[on: field.id]) {
                Text(field.label).ccTextStyle(.body, color: CCColor.textPrimary)
            }
            .toggleStyle(.checkbox)
            .accessibilityLabel(field.voiceOver)
        }
    }
}

/// A row of a form's small buttons: Move up, Move down, Remove; Add an item.
struct PlanSheetButtons: View {
    let buttons: [PlanSheetButton]
    let model: any PlanSheetViewModel
    let isBusy: Bool

    var body: some View {
        HStack(spacing: CCSpace.space1) {
            ForEach(buttons) { button in
                Button {
                    model.perform(button.action)
                } label: {
                    PlanSheetButtonLabel(button: button)
                }
                .buttonStyle(.cc(.ghost, size: .small))
                .disabled(!button.isEnabled || isBusy)
                .fixedSize()
                .help(button.voiceOver)
                .accessibilityLabel(button.voiceOver)
            }
        }
    }
}

/// A small button's label: its icon where it has one, its words otherwise.
struct PlanSheetButtonLabel: View {
    let button: PlanSheetButton

    var body: some View {
        switch button.action {
        case .moveItem(_, _, let by):
            CCIconView(by < 0 ? .arrowUp01 : .arrowDown01).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
        case .removeItem:
            CCIconView(.cancel01).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
        case .addItem, .addPhase:
            HStack(spacing: CCSpace.space1) {
                CCIconView(.plusSign).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                Text(button.text)
            }
        default:
            Text(button.text)
        }
    }
}
