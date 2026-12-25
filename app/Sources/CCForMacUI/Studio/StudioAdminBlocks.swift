import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

// The controls of an owner's administration (CC-41), inside a part's card: changes side by
// side, and a form whose button proposes the change its values make. Each opens the
// confirmation sheet through the Studio's one action for it, ``StudioActions/decide``:
// nothing is sent from here, and nothing before Touch ID or the Mac's password passed in the
// sheet. Tab reaches each control in reading order, with the design system's focus outline.

extension DecisionProminence {
    /// The button style of a change.
    var variant: CCButtonStyle.Variant {
        switch self {
        case .primary: .primary
        case .outline: .outline
        case .danger: .danger
        }
    }
}

/// Changes side by side, wrapping where the card is narrow: Make an invite ticket, Make a
/// connector.
struct StudioWrites: View {
    let buttons: [DecisionButton]
    let isFirst: Bool
    let actions: StudioActions

    var body: some View {
        StudioFlow(spacing: CCSpace.space2) {
            ForEach(buttons) { button in
                Button {
                    actions.decide(button.write)
                } label: {
                    Text(button.text)
                }
                .buttonStyle(.cc(button.prominence.variant, size: .small))
                .fixedSize()
                .accessibilityLabel(button.voiceOver)
            }
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
    }
}

/// A form: each field with its label, and its button, off until the values make a change.
/// What is wrong with what was typed shows under it. The values stay as typed until the page
/// shows another form, or the change is proposed.
struct StudioPageFormView: View {
    let form: PageForm
    let isFirst: Bool
    let actions: StudioActions
    @State private var values: [String: String]
    @FocusState private var focused: String?

    init(form: PageForm, isFirst: Bool, actions: StudioActions) {
        self.form = form
        self.isFirst = isFirst
        self.actions = actions
        _values = State(initialValue: form.initialValues)
    }

    var body: some View {
        let proposal = form.proposal(values)
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            ForEach(form.fields) { field in
                VStack(alignment: .leading, spacing: CCSpace.space1) {
                    Text(field.label)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .accessibilityHidden(true)
                    control(field)
                    if let hint = field.hint {
                        Text(hint)
                            .ccTextStyle(.small, color: CCColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
            }
            if let problem = proposal.problem {
                Text(problem)
                    .ccTextStyle(.small, color: CCColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Problem: \(problem)")
            }
            Button(action: submit) {
                Text(form.submit)
            }
            .buttonStyle(.cc(.primary, size: .small))
            .fixedSize()
            .disabled(proposal.write == nil)
            .accessibilityLabel(form.voiceOver)
        }
        .padding(.horizontal, CCSpace.space4)
        .padding(.vertical, CCSpace.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { StudioDivider(isShown: !isFirst) }
        .onChange(of: form) { shown in values = shown.initialValues }
    }

    @ViewBuilder
    private func control(_ field: PageFormField) -> some View {
        let binding = Binding<String>(
            get: { values[field.id] ?? field.initial },
            set: { values[field.id] = $0 })
        switch field.kind {
        case .text(let placeholder):
            TextField(placeholder, text: binding)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .focused($focused, equals: field.id)
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: focused == field.id)
                .onSubmit(submit)
                .accessibilityLabel(field.label)
        case .choice(let choices):
            Picker(field.label, selection: binding) {
                ForEach(choices) { choice in
                    Text(choice.label).tag(choice.id)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel(field.label)
        }
    }

    /// Proposes the change to the confirmation sheet, when the values make one.
    private func submit() {
        guard let write = form.proposal(values).write else { return }
        actions.decide(write)
    }
}
