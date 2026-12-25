import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

// A page's plan steps (CC-39): under the title, the page's own; under a row, the row's. Each
// opens a form, the plan's editor or the confirmation sheet, through the Studio's one action
// for them, ``StudioActions/plan``: nothing is sent from here, and nothing before Touch ID or
// the Mac's password passed in the confirmation sheet.

private struct StudioPlanControlsKey: EnvironmentKey {
    static let defaultValue: PlanControls? = nil
}

private struct StudioPlanSectionKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// The page's plan steps, which its rows read theirs from.
    var studioPlanControls: PlanControls? {
        get { self[StudioPlanControlsKey.self] }
        set { self[StudioPlanControlsKey.self] = newValue }
    }

    /// The part of the page a row is in, which names its steps.
    var studioPlanSection: String? {
        get { self[StudioPlanSectionKey.self] }
        set { self[StudioPlanSectionKey.self] = newValue }
    }
}

/// The page's own steps, its first the primary button, and the line on a person's steps.
struct StudioPlanSteps: View {
    let controls: PlanControls
    let actions: StudioActions

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            StudioFlow(spacing: CCSpace.space2) {
                ForEach(controls.steps) { step in
                    Button {
                        actions.plan(step.step)
                    } label: {
                        StudioPlanStepLabel(step: step)
                    }
                    .buttonStyle(.cc(step.isPrimary ? .primary : .outline, size: .small))
                    .fixedSize()
                    .accessibilityLabel(step.voiceOver)
                }
            }
            if let note = controls.note {
                Text(note)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: CCStudioPage.measure, alignment: .leading)
            }
        }
    }
}

/// A row's steps, under it, at its trailing edge: what the page says the row's part and the
/// row offer.
struct StudioPlanRowSteps: View {
    let row: PageRow
    let actions: StudioActions
    @Environment(\.studioPlanControls) private var controls
    @Environment(\.studioPlanSection) private var section

    var body: some View {
        if let controls, let section {
            let steps = controls.steps(section: section, row: row.id)
            if !steps.isEmpty {
                HStack(spacing: CCSpace.space2) {
                    ForEach(steps) { step in
                        Button {
                            actions.plan(step.step)
                        } label: {
                            StudioPlanStepLabel(step: step)
                        }
                        .buttonStyle(.cc(.outline, size: .small))
                        .fixedSize()
                        .accessibilityLabel(step.voiceOver)
                    }
                }
                .padding(.horizontal, CCSpace.space4)
                .padding(.bottom, CCSpace.space3)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
}

/// A step's words, with the person icon a person's step carries: it is sent as the person
/// signed in on this Mac, never with this Mac's key.
struct StudioPlanStepLabel: View {
    let step: PlanStepButton

    var body: some View {
        if step.isPerson {
            HStack(spacing: CCSpace.space1) {
                CCIconView(.user).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize).accessibilityHidden(true)
                Text(step.text)
            }
        } else {
            Text(step.text)
        }
    }
}
