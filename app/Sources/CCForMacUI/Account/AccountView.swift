import AppKit
import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// The Account window (CC-37): CC's menu, Sign in…, or the row that names who is signed in,
/// opens it. Sign in with an emailed code; signed in, who, at which service, in which
/// organizations, Sign out, the person's projects as the board holds them now, with a new
/// project or repository (CC-75), and the person's sessions, each but this Mac's with Revoke.
public enum CCAccountPage {
    public static let screen = CCScreen(id: "account", title: AccountPresenter.title, minimumSize: CGSize(width: 560, height: 640))

    /// Every state of the window, with fixture data, for RenderScreens: the address, a code
    /// asked for, the code, a wrong code, an expired code, signing in, signed in with the
    /// sessions, a revoke on its way, the sessions being read, a session the board no longer
    /// takes, and signed out; and CC-75's projects, read, being read and failed, and the forms of
    /// a new project and a new repository.
    public static let entry = CCCatalogEntry(screen: screen, states: states, showsFocus: true)

    /// The widest the window's column gets, in points: the window's minimum width, inside
    /// the page's margins, so that a wide window keeps its lines short.
    static let column: CGFloat = 496

    static let states: [CCCatalogState] = AccountFixtures.all.map { fixture in
        CCCatalogState(fixture.name) { CCAccountView(model: AccountFixtureModel(fixture)) }
    }
}

/// Passes a model's changes on to SwiftUI.
@MainActor
final class AccountObserver: ObservableObject {
    let model: any AccountViewModel

    init(_ model: any AccountViewModel) {
        self.model = model
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }
}

/// The window of a model: the app's flow, or a fixture of the catalog. It draws the model's
/// screen again each time the model says it changed.
public struct CCAccountView: View {
    @StateObject private var observer: AccountObserver

    public init(model: any AccountViewModel) {
        _observer = StateObject(wrappedValue: AccountObserver(model))
    }

    public var body: some View {
        let model = observer.model
        CCAccountContent(screen: model.screen) { model.perform($0) }
    }
}

/// The window's content: an ``AccountScreen`` as the person sees it. The words, the fields
/// and the buttons are the screen's; this lays them out, hands what is typed and each press
/// to `perform`, and says each change of status aloud. Return presses the primary button.
struct CCAccountContent: View {
    let screen: AccountScreen
    let perform: @MainActor (AccountAction) -> Void
    /// What is typed in the field shown: the screen's, until the person types.
    @State private var typed = ""
    @FocusState private var fieldHasFocus: Bool

    init(screen: AccountScreen, perform: @escaping @MainActor (AccountAction) -> Void) {
        self.screen = screen
        self.perform = perform
    }

    var body: some View {
        CCPage(screen.title, lede: screen.lede) {
            // CC-75: one scroll for the whole window, the projects over the sessions; the focus
            // outline's reach of room round it, so that no control's outline is cut.
            ScrollView {
                VStack(alignment: .leading, spacing: CCSpace.space5) {
                    if !screen.facts.isEmpty {
                        WriteSheetFacts(facts: screen.facts)
                            .background(CCColor.bgElev1, in: RoundedRectangle(cornerRadius: CCRadius.radiusCard))
                            .overlay { RoundedRectangle(cornerRadius: CCRadius.radiusCard).strokeBorder(CCColor.border) }
                    }
                    if let field = screen.email ?? screen.code {
                        fieldView(field)
                    }
                    if let status = screen.status {
                        WriteSheetStatusView(status: status)
                    }
                    buttons
                    if let projects = screen.projects {
                        AccountProjectsView(part: projects, perform: perform)
                    }
                    if let sessions = screen.sessions {
                        AccountSessionsView(part: sessions, perform: perform)
                    }
                }
                .frame(maxWidth: CCAccountPage.column, alignment: .leading)
                .padding(CCFocusRing.reach)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .ccScrollsToFocus()
        }
        .font(CCTextStyle.body.font)
        .onAppear {
            typed = field?.value ?? ""
            focusField()
        }
        .onChange(of: field?.kind) { _ in
            typed = field?.value ?? ""
            focusField()
        }
        .onChange(of: field?.value) { value in
            if let value, value != typed { typed = value }
        }
        .onChange(of: field?.isEnabled) { _ in focusField() }
        .onChange(of: typed) { text in
            guard let field, text != field.value else { return }
            perform(field.kind == .email ? .setEmail(text) : .setCode(text))
        }
        .onChange(of: screen.voiceOver) { text in
            if !text.isEmpty { CCPairingContent.post(text, asAlert: screen.status?.tone == .danger) }
        }
        // CC-75: how a read of the projects or a proposal went, said aloud as it changes.
        .onChange(of: screen.projects?.status) { status in
            guard let status else { return }
            CCPairingContent.post([status.text, status.detail].compactMap { $0 }.joined(separator: " "), asAlert: status.tone == .danger)
        }
    }

    /// The field shown: the address, or the code.
    private var field: AccountField? {
        screen.email ?? screen.code
    }

    private func fieldView(_ field: AccountField) -> some View {
        VStack(alignment: .leading, spacing: CCSpace.space1) {
            Text(field.label).ccTextStyle(.small, color: CCColor.textSecondary)
            TextField(field.prompt, text: $typed)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .autocorrectionDisabled()
                .focused($fieldHasFocus)
                // The design system's focus, in the place of the system's ring: the field's
                // bezel has the system's corners, which radius-sm matches.
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: fieldHasFocus)
                .disabled(!field.isEnabled)
                .accessibilityLabel(field.label)
                .accessibilityHint(field.voiceOver)
        }
    }

    private func focusField() {
        if field?.isEnabled == true { fieldHasFocus = true }
    }

    /// The primary button, Return's, then the others, in a row, or one over the other when
    /// the row is wider than the column.
    private var buttons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: CCSpace.space3) { buttonList }
            VStack(alignment: .leading, spacing: CCSpace.space3) { buttonList }
        }
    }

    @ViewBuilder private var buttonList: some View {
        if let primary = screen.primary {
            AccountButtonView(button: primary, isBusy: screen.isBusy, perform: perform)
        }
        ForEach(screen.secondary) { button in
            AccountButtonView(button: button, isBusy: screen.isBusy, perform: perform)
        }
        if screen.isBusy {
            ProgressView().controlSize(.small).accessibilityHidden(true)
        }
    }
}

/// A button of the window, in the design system's variant of its role: the primary is
/// Return's, the danger one an outline in the danger colour, and never the default.
struct AccountButtonView: View {
    let button: AccountButton
    let isBusy: Bool
    let perform: @MainActor (AccountAction) -> Void

    var body: some View {
        styled
            .disabled(!button.isEnabled)
            .accessibilityLabel(button.voiceOver)
            .fixedSize()
    }

    @ViewBuilder private var styled: some View {
        let press = { perform(button.action) }
        switch button.role {
        case .primary:
            Button(button.text, action: press)
                .buttonStyle(CCButtonStyle(.primary, isBusy: isBusy))
                .keyboardShortcut(.defaultAction)
        case .outline:
            Button(button.text, action: press)
                .buttonStyle(CCButtonStyle(.outline, isBusy: isBusy))
        case .danger:
            Button(button.text, role: .destructive, action: press)
                .buttonStyle(CCButtonStyle(.danger, isBusy: isBusy))
        }
    }
}

/// The person's sessions: a card per session, this Mac's first with its Current chip and no
/// Revoke, then how the last revoke went, and Read again.
struct AccountSessionsView: View {
    let part: AccountSessionsPart
    let perform: @MainActor (AccountAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            CCSectionTitle(part.title)
                .accessibilityAddTraits(.isHeader)
            if let status = part.status {
                WriteSheetStatusView(status: status)
            }
            // The window's own scroll holds the rows (CC-75).
            if !part.rows.isEmpty {
                VStack(alignment: .leading, spacing: CCSpace.space2) {
                    ForEach(part.rows) { row in
                        AccountSessionRowView(row: row, perform: perform)
                    }
                }
            }
            if let again = part.readAgain {
                AccountButtonView(button: again, isBusy: false, perform: perform)
            }
        }
    }
}

/// One session: what signed in, when, when it was last used and when it ends, and Revoke.
struct AccountSessionRowView: View {
    let row: AccountSessionRow
    let perform: @MainActor (AccountAction) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusCard)
        HStack(alignment: .top, spacing: CCSpace.space3) {
            VStack(alignment: .leading, spacing: CCSpace.space1) {
                HStack(spacing: CCSpace.space2) {
                    Text(row.title).ccTextStyle(.body, color: CCColor.textPrimary)
                    if let chip = row.chip {
                        StudioChip(chip: chip)
                    }
                }
                ForEach(Array(row.lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.voiceOver)
            if let revoke = row.revoke {
                AccountButtonView(button: revoke, isBusy: false, perform: perform)
            }
        }
        .padding(CCSpace.space4)
        .background(CCColor.bgElev1, in: shape)
        .overlay { shape.strokeBorder(CCColor.border) }
    }
}

// MARK: - The person's projects (CC-75)

/// The person's projects: a card a project, with their role, its address and its repositories,
/// those this Mac is paired with marked, and Add a repository…; or the form of a new project or
/// repository, its fields over its buttons. Return presses the form's button.
struct AccountProjectsView: View {
    let part: AccountProjectsPart
    let perform: @MainActor (AccountAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            CCSectionTitle(part.title)
                .accessibilityAddTraits(.isHeader)
            Text(part.lede)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !part.fields.isEmpty {
                AccountProjectFieldsView(fields: part.fields, perform: perform)
            }
            if let status = part.status {
                WriteSheetStatusView(status: status)
            }
            if !part.rows.isEmpty {
                VStack(alignment: .leading, spacing: CCSpace.space2) {
                    ForEach(part.rows) { row in
                        AccountProjectRowView(row: row, perform: perform)
                    }
                }
            }
            if !part.buttons.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: CCSpace.space3) { buttonList }
                    VStack(alignment: .leading, spacing: CCSpace.space3) { buttonList }
                }
            }
        }
    }

    @ViewBuilder private var buttonList: some View {
        ForEach(part.buttons) { button in
            AccountButtonView(button: button, isBusy: false, perform: perform)
        }
    }
}

/// The form's fields: a new project's name and its first repository's, or a repository's name,
/// each with what it makes under it, or what is wrong with what was typed.
struct AccountProjectFieldsView: View {
    let fields: [AccountField]
    let perform: @MainActor (AccountAction) -> Void
    @FocusState private var focus: AccountField.Kind?

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space3) {
            ForEach(fields, id: \.label) { field in
                VStack(alignment: .leading, spacing: CCSpace.space1) {
                    Text(field.label)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .accessibilityHidden(true)
                    TextField(field.prompt, text: Binding(get: { field.value }, set: { perform(Self.action(field.kind, $0)) }))
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .autocorrectionDisabled()
                        .focused($focus, equals: field.kind)
                        .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: focus == field.kind)
                        .disabled(!field.isEnabled)
                        .accessibilityLabel(field.label)
                        .accessibilityHint([field.voiceOver, field.hint].compactMap { $0 }.joined(separator: ". "))
                    if let hint = field.hint {
                        Text(hint)
                            .ccTextStyle(.small, color: field.isWrong ? CCColor.danger : CCColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .onAppear {
            if let first = fields.first(where: \.isEnabled) { focus = first.kind }
        }
    }

    /// What typing into a field of `kind` does.
    static func action(_ kind: AccountField.Kind, _ text: String) -> AccountAction {
        switch kind {
        case .projectName: .setProjectName(text)
        case .repository: .setRepository(text)
        case .email: .setEmail(text)
        case .code: .setCode(text)
        }
    }
}

/// One project: its name and the person's role, its address, its repositories, each a board,
/// marked when this Mac is paired with it, and Add a repository….
struct AccountProjectRowView: View {
    let row: AccountProjectRow
    let perform: @MainActor (AccountAction) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusCard)
        VStack(alignment: .leading, spacing: CCSpace.space2) {
            HStack(alignment: .top, spacing: CCSpace.space3) {
                VStack(alignment: .leading, spacing: CCSpace.space1) {
                    HStack(spacing: CCSpace.space2) {
                        Text(row.title).ccTextStyle(.body, color: CCColor.textPrimary)
                        StudioChip(chip: row.chip)
                    }
                    ForEach(Array(row.lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .ccTextStyle(.small, color: CCColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.voiceOver)
                if let add = row.add {
                    AccountButtonView(button: add, isBusy: false, perform: perform)
                }
            }
            ForEach(row.repos) { repo in
                HStack(spacing: CCSpace.space2) {
                    Text(repo.title).ccTextStyle(.mono, color: CCColor.textPrimary)
                    if let detail = repo.detail {
                        Text(detail).ccTextStyle(.small, color: CCColor.textSecondary)
                    }
                    if let chip = repo.chip {
                        StudioChip(chip: chip)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(repo.voiceOver)
            }
        }
        .padding(CCSpace.space4)
        .background(CCColor.bgElev1, in: shape)
        .overlay { shape.strokeBorder(CCColor.border) }
    }
}
