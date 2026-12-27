import CCBoardView
import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// The Board page as the catalog knows it (CC-31): the Studio's window with the page open over
/// its board's room, in every state ``BoardPageFixtures`` names, filters off and on. The page
/// itself is ``StudioPage``, with ``StudioBoardBar`` over its columns.
public enum CCStudioBoardPage {
    public static let screen = CCScreen(
        id: "studio-board", title: CCStudioPage.screen.title, minimumSize: CCStudioPage.screen.minimumSize)

    public static let entry = CCCatalogEntry.studio(
        screen: screen,
        states: BoardPageFixtures.named.map { entry in
            CCCatalogState(entry.name) { CCStudioView(model: CCStudioStates.model(entry.state)) }
        })

    /// The search field's width, in points: the console's `.search` basis (Board.vue).
    static let searchWidth: CGFloat = 240
    /// A stat chip's narrowest, in points: the console's `.stat` minimum (Board.vue).
    static let statWidth: CGFloat = 120
}

/// The Board page's filter bar and stat chips, over its columns, as the console draws them:
/// the search field, the zone, owner, plan and topic choices, Stuck, how many filters narrow
/// the lists with Clear, and how many tasks they keep; then the counts, each a filter too.
/// Every control hands the filters it sets to `filter`, the model's, which asks the core for
/// the lists again: nothing here filters, and nothing writes to the board.
///
/// Each control is one Tab stop in reading order, with the design system's focus outline:
/// the field, each choice, Stuck, Clear, then each stat chip. A choice opens its menu with
/// Space, as every pop-up button does. A stat chip and Stuck read as selected while they
/// narrow the lists. VoiceOver hears how many tasks the filters keep as they change.
struct StudioBoardBar: View {
    let bar: BoardPageScreen
    let filter: @MainActor (BoardList.Filters) -> Void
    /// The search field has keyboard focus: the outline goes round the whole field, its icon
    /// with it.
    @FocusState private var searchHasFocus: Bool
    /// What the search field holds: what was typed, which goes to the model as the query, and
    /// the query the page shows, which Clear empties.
    @State private var typed: String

    init(bar: BoardPageScreen, filter: @escaping @MainActor (BoardList.Filters) -> Void) {
        self.bar = bar
        self.filter = filter
        _typed = State(initialValue: bar.search.query)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CCSpace.space4) {
            StudioFlow(spacing: CCSpace.space2) {
                search
                ForEach(bar.pickers) { picker in
                    StudioBoardPicker(picker: picker, filter: filter)
                }
                StudioBoardToggle(toggle: bar.stuck) { filter(bar.stuck.filters) }
                if let active = bar.active {
                    Text(active)
                        .ccTextStyle(.micro, color: CCColor.primaryText)
                        .lineLimit(1)
                        .padding(.horizontal, CCSpace.space3)
                        .padding(.vertical, CCSpace.space1)
                        .background(CCColor.primarySoft, in: Capsule())
                        .fixedSize()
                }
                if let clear = bar.clear {
                    Button {
                        filter(clear.filters)
                    } label: {
                        HStack(spacing: CCSpace.space1) {
                            CCIconView(.cancel01).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                            Text(clear.text)
                        }
                    }
                    .buttonStyle(.cc(.ghost, size: .small))
                    .fixedSize()
                    .accessibilityLabel(clear.voiceOver)
                    .ccFocusRing(cornerRadius: CCRadius.radiusButton)
                }
                if let shown = bar.shown {
                    Text(shown)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            StudioFlow(spacing: CCSpace.space2) {
                ForEach(bar.stats) { stat in
                    StudioBoardStat(stat: stat) { filter(stat.filters) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(bar.statsLabel)
        }
        // The lists the filters keep, said as they change: the console's live 'N of M shown'.
        .onChange(of: bar.summary) { summary in
            CCPairingContent.post(summary, asAlert: false)
        }
        .onChange(of: typed) { text in
            if text != bar.search.query { filter(bar.searching(text)) }
        }
        .onChange(of: bar.search.query) { query in
            if query != typed { typed = query }
        }
    }

    /// The search field: what is typed is the query, which the core matches with each task's
    /// id and title, case and diacritics aside.
    private var search: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusInput)
        return HStack(spacing: CCSpace.space2) {
            CCIconView(.search01)
                .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                .foregroundStyle(CCColor.textSecondary)
                .accessibilityHidden(true)
            TextField(bar.search.placeholder, text: $typed)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .focused($searchHasFocus)
                .accessibilityLabel(bar.search.label)
        }
        .padding(.horizontal, CCSpace.space3)
        .padding(.vertical, CCSpace.space2)
        .frame(width: CCStudioBoardPage.searchWidth)
        .overlay { shape.strokeBorder(CCColor.border) }
        .ccFocusRing(cornerRadius: CCRadius.radiusInput, isFocused: searchHasFocus)
    }
}

/// One of the console's choices, as a pop-up button: its value shown, its choices in its menu,
/// the one chosen checked. VoiceOver reads what it filters by and the choice. Each choice is
/// one the board's tasks use, as the console's are.
struct StudioBoardPicker: View {
    let picker: BoardPicker
    let filter: @MainActor (BoardList.Filters) -> Void
    /// The choice the menu shows checked: the page's, until another is chosen.
    @State private var chosen: String

    init(picker: BoardPicker, filter: @escaping @MainActor (BoardList.Filters) -> Void) {
        self.picker = picker
        self.filter = filter
        _chosen = State(initialValue: Self.selected(in: picker))
    }

    /// The id of the choice the page has chosen: the first, 'All zones' and the like, when none.
    private static func selected(in picker: BoardPicker) -> String {
        picker.choices.first(where: \.isSelected)?.id ?? picker.choices.first?.id ?? ""
    }

    var body: some View {
        Picker(picker.label, selection: $chosen) {
            ForEach(picker.choices) { choice in
                Text(choice.text).tag(choice.id)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        // The choices the core left out, under the pointer: the search field finds their tasks.
        .help(picker.more.map { "\(picker.label): \($0)" } ?? picker.label)
        .accessibilityLabel(picker.label)
        .accessibilityValue(picker.value)
        .onChange(of: chosen) { id in
            guard id != Self.selected(in: picker), let choice = picker.choices.first(where: { $0.id == id }) else { return }
            filter(choice.filters)
        }
        .onChange(of: picker) { picker in
            let selected = Self.selected(in: picker)
            if selected != chosen { chosen = selected }
        }
    }
}

/// A two-state filter, as the console's `.toggle` is drawn: an outline button at rest, and
/// on, the brand's soft ground with its border, as the sidebar's board chosen is.
struct StudioBoardToggle: View {
    let toggle: BoardToggle
    let press: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusButton)
        Button(action: press) {
            HStack(spacing: CCSpace.space1) {
                CCIconView(.alertCircle).frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                Text(toggle.text).ccTextStyle(.small, color: toggle.isOn ? CCColor.primaryText : CCColor.textSecondary)
            }
            .foregroundStyle(toggle.isOn ? CCColor.primaryText : CCColor.textSecondary)
            .padding(.horizontal, CCSpace.space3)
            .frame(height: CCSpace.space8)
            .background(toggle.isOn ? CCColor.primarySoft : Color.clear, in: shape)
            .overlay { shape.strokeBorder(toggle.isOn ? CCColor.borderBrand : CCColor.borderStrong) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(toggle.voiceOver)
        .accessibilityAddTraits(toggle.isOn ? .isSelected : [])
        .ccFocusRing(cornerRadius: CCRadius.radiusButton)
    }
}

/// A stat chip: the count over its label, with a border on the panel, and on the brand's
/// soft ground with the brand's border while it narrows the lists, as the console's `.stat`
/// is drawn; the merged chip's count in the warning colour while it counts any task, as the
/// console's `.stat.warn` (CC-72).
struct StudioBoardStat: View {
    let stat: BoardStat
    let press: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusMd)
        Button(action: press) {
            VStack(alignment: .leading, spacing: 0) {
                Text(stat.value)
                    .ccTextStyle(.h4, color: valueColor)
                    .monospacedDigit()
                Text(stat.label)
                    .ccTextStyle(.small, color: stat.isOn ? CCColor.primaryText : CCColor.textSecondary)
            }
            .padding(.horizontal, CCSpace.space3)
            .padding(.vertical, CCSpace.space2)
            .frame(minWidth: CCStudioBoardPage.statWidth, alignment: .leading)
            .background(stat.isOn ? CCColor.primarySoft : Color.clear, in: shape)
            .overlay { shape.strokeBorder(stat.isOn ? CCColor.primary : CCColor.border) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(stat.voiceOver)
        .accessibilityAddTraits(stat.isOn ? .isSelected : [])
        .ccFocusRing(cornerRadius: CCRadius.radiusMd)
    }

    /// The count's colour: the warning colour where the presenter says so (CC-72), else the
    /// brand's while the chip narrows the lists.
    private var valueColor: Color {
        if stat.isWarning { return CCColor.warning }
        return stat.isOn ? CCColor.primaryText : CCColor.textPrimary
    }
}
