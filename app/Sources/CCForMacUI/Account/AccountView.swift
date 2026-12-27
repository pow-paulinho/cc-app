import AppKit
import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// The Account window (CC-37): CC's menu, Sign in…, or the row that names who is signed in,
/// opens it. Sign in with an emailed code; signed in, who, at which service, in which
/// organizations, Sign out, and the person's sessions, each but this Mac's with Revoke.
public enum CCAccountPage {
    public static let screen = CCScreen(id: "account", title: AccountPresenter.title, minimumSize: CGSize(width: 560, height: 640))

    /// Every state of the window, with fixture data, for RenderScreens: the address, a code
    /// asked for, the code, a wrong code, an expired code, signing in, signed in with the
    /// sessions, a revoke on its way, the sessions being read, a session the board no longer
    /// takes, and signed out.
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
                if let sessions = screen.sessions {
                    AccountSessionsView(part: sessions, perform: perform)
                }
            }
            .frame(maxWidth: CCAccountPage.column, alignment: .leading)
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
            if !part.rows.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: CCSpace.space2) {
                        ForEach(part.rows) { row in
                            AccountSessionRowView(row: row, perform: perform)
                        }
                    }
                }
                .ccScrollsToFocus()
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
