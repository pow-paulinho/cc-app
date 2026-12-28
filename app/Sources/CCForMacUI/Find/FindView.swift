import AppKit
import CCBoardView
import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// ⌘K's panel as the catalog and the app know it (CC-24): its size, and its states with
/// fixture data. The panel itself, a borderless window that floats over the Studio, is
/// ``CCFindPanel``; the catalog draws its card on the canvas of a screen window.
public enum CCFindPage {
    /// The card's width, in points: an id, a title of some sixty characters, a board and a
    /// state fit on one line.
    static let cardWidth: CGFloat = 640
    /// The card's height, in points: the field, eight rows and the foot.
    static let cardHeight: CGFloat = 440
    /// Room round the card, inside the panel, for its shadow, shadow-lg.
    static let margin = CCSpace.space6

    /// The panel's whole size, its margin included. One size: the rows scroll.
    public static let size = CGSize(width: cardWidth + 2 * margin, height: cardHeight + 2 * margin)

    public static let screen = CCScreen(id: "find", title: FindPresenter.fieldLabel, minimumSize: size, isResizable: false)

    /// Every state of the panel, with fixture data, for RenderScreens: matches of every kind,
    /// what waits, none, a board not read yet, a board searched in its last good read, a long
    /// title, the core stopped, sessions found beside tasks, zones and plans (CC-69), and the
    /// boards' search offered, under way and answered (CC-73). The
    /// card's shadow fills its margin, which shows no one colour: RenderScreens finds the
    /// canvas in the band at the window's top (CC-44).
    public static let entry = CCCatalogEntry(screen: screen, states: states, showsFocus: true, marginShowsGround: false)

    static let states: [CCCatalogState] = FindFixtures.all.map { fixture in
        CCCatalogState(fixture.name) { CCFindView(model: FindFixtureModel(fixture)) }
    }
}

/// Passes the panel model's changes on to SwiftUI.
@MainActor
final class FindObserver: ObservableObject {
    let model: any FindViewModel

    init(_ model: any FindViewModel) {
        self.model = model
        model.onChange = { [weak self] in self?.objectWillChange.send() }
    }

    /// The field's text: the model's query, which it cuts to the length the core takes.
    var query: String {
        get { model.screen.query }
        set { model.type(newValue) }
    }
}

/// The panel's card: the field, which has focus from the start and keeps it, the matches
/// under it, and its foot. The words, the rows and the place each opens are the screen's;
/// this lays them out. Up, Down, Return and Escape are the panel's (``CCFindPanel``); a
/// click on a row opens it.
public struct CCFindView: View {
    @StateObject private var observer: FindObserver

    public init(model: any FindViewModel) {
        _observer = StateObject(wrappedValue: FindObserver(model))
    }

    public var body: some View {
        CCFindContent(screen: observer.model.screen, query: $observer.query, open: { observer.model.open($0) })
    }
}

/// A ``FindScreen`` as the person sees it.
struct CCFindContent: View {
    let screen: FindScreen
    @Binding var query: String
    let open: @MainActor (FindRow.Key) -> Void
    @FocusState private var fieldHasFocus: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusCard)
        VStack(spacing: 0) {
            field
            StudioDivider(isShown: true)
            list
            StudioDivider(isShown: true)
            foot
        }
        .frame(width: CCFindPage.cardWidth, height: CCFindPage.cardHeight)
        .background(CCColor.bgElev1, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(CCColor.border) }
        .ccShadow(.shadowLg, in: shape)
        .padding(CCFindPage.margin)
        .font(CCTextStyle.body.font)
        .defaultFocus($fieldHasFocus, true)
        // Focus goes to the field as the card appears: the panel makes a new card for each
        // opening, so each starts here. Unsure until it is seen on a Mac: if the field is
        // ever without focus as the panel opens, the panel makes the field first responder.
        .onAppear { fieldHasFocus = true }
        .onChange(of: screen.summary) { summary in
            if let summary { CCPairingContent.post(summary, asAlert: false) }
        }
    }

    private var field: some View {
        HStack(spacing: CCSpace.space3) {
            CCIconView(.search01)
                .frame(width: CCSpace.space5, height: CCSpace.space5)
                .foregroundStyle(CCColor.textSecondary)
            TextField(screen.placeholder, text: $query)
                .textFieldStyle(.plain)
                .font(CCTextStyle.h4.font)
                .autocorrectionDisabled()
                .focused($fieldHasFocus)
                // The design system's focus, as on every control: the field keeps it while the
                // panel is open.
                .ccFocusRing(cornerRadius: CCRadius.radiusSm, isFocused: fieldHasFocus)
                .accessibilityLabel(screen.fieldLabel)
        }
        .padding(.horizontal, CCSpace.space5)
        .padding(.vertical, CCSpace.space4)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let notice = screen.notice {
                        FindLine(text: notice, icon: .alertCircle, tone: CCColor.warning)
                    }
                    ForEach(screen.unread, id: \.self) { line in
                        FindLine(text: line, icon: .alertCircle, tone: CCColor.warning)
                    }
                    ForEach(screen.stale, id: \.self) { line in
                        FindLine(text: line, icon: .alertCircle, tone: CCColor.warning)
                    }
                    if let caption = screen.caption {
                        Text(caption)
                            .ccTextStyle(.small, color: CCColor.textSecondary)
                            .padding(.horizontal, CCSpace.space5)
                            .padding(.top, CCSpace.space3)
                            .padding(.bottom, CCSpace.space1)
                    }
                    ForEach(screen.rows) { row in
                        FindRowButton(row: row, isSelected: row.key == screen.selected) { open(row.key) }
                            .id(row.key)
                    }
                    if let empty = screen.empty {
                        Text(empty)
                            .ccTextStyle(.body, color: CCColor.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(CCSpace.space8)
                    }
                    // CC-73: the line that sends the words to the boards' search, a line a board
                    // once they answered, and the tasks they found.
                    if let search = screen.search {
                        FindRowButton(row: search, isSelected: search.key == screen.selected) { open(search.key) }
                            .id(search.key)
                        ForEach(screen.boardLines, id: \.self) { line in
                            FindLine(
                                text: line.text, icon: line.failed ? .alertCircle : .cloud,
                                tone: line.failed ? CCColor.warning : CCColor.textSecondary)
                        }
                        ForEach(screen.boardRows) { row in
                            FindRowButton(row: row, isSelected: row.key == screen.selected) { open(row.key) }
                                .id(row.key)
                        }
                    }
                }
                .padding(.vertical, CCSpace.space2)
            }
            .frame(maxHeight: .infinity)
            // The selection stays in view as Up and Down move it: at once, a key's change.
            .onChange(of: screen.selected) { key in
                if let key { proxy.scrollTo(key) }
            }
        }
    }

    private var foot: some View {
        HStack(spacing: CCSpace.space4) {
            if let more = screen.more {
                Text(more).ccTextStyle(.small, color: CCColor.textSecondary)
            }
            Spacer(minLength: CCSpace.space4)
            Text(FindPresenter.keys).ccTextStyle(.small, color: CCColor.textSecondary)
        }
        .lineLimit(1)
        .padding(.horizontal, CCSpace.space5)
        .padding(.vertical, CCSpace.space3)
    }
}

/// A line that says why the panel shows less than it might, or older matches: the core not
/// running, a board not read yet, a board searched in its last good read. Its icon and its
/// words, never colour alone.
struct FindLine: View {
    let text: String
    let icon: CCIcon
    let tone: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CCSpace.space2) {
            CCIconView(icon)
                .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                .foregroundStyle(tone)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
            Text(text)
                .ccTextStyle(.small, color: CCColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, CCSpace.space5)
        .padding(.vertical, CCSpace.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A match: its kind's icon, its id, its title, its board while more than one is paired, and a
/// task's state; a session (CC-69), under who it is, what runs it and where; a task a board's
/// search found (CC-73), under why. The selected row sits on primary-soft; a click opens it,
/// and the search line's sends its words.
struct FindRowButton: View {
    let row: FindRow
    let isSelected: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: CCSpace.space3) {
                CCIconView(Self.icon(row.kind))
                    .frame(width: CCStudioPage.iconSize, height: CCStudioPage.iconSize)
                    .foregroundStyle(isSelected ? CCColor.primaryText : CCColor.textSecondary)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - CCSpace.space1 }
                Text(row.code)
                    .ccTextStyle(.small, color: isSelected ? CCColor.primaryText : CCColor.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.title)
                        .ccTextStyle(.body, color: CCColor.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    // A session's second line (CC-69): what runs it and where; CC-73: why a board's
                    // search found a task.
                    if let second = row.runs ?? row.why {
                        Text(second)
                            .ccTextStyle(.small, color: CCColor.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let board = row.board {
                    Text(board)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let detail = row.detail {
                    Text(detail)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, CCSpace.space3)
            .padding(.vertical, CCSpace.space2)
            .contentShape(Rectangle())
        }
        .buttonStyle(FindRowStyle(isSelected: isSelected))
        // Focus stays in the field, where typing goes: Up and Down choose the row and Return
        // opens it, so Tab has no row to reach, and Return never opens a row other than the
        // one shown chosen. VoiceOver still reads each row and presses it. Unsure until it is
        // seen on a Mac with Keyboard navigation on: should Tab still reach a row, the panel
        // takes Tab and Shift-Tab as Down and Up.
        .focusable(false)
        .padding(.horizontal, CCSpace.space2)
        .accessibilityLabel(row.voiceOver)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The vendored icon of a kind: a task, a zone's shield, a plan's queue, a request's key, a
    /// session's terminal, as the room's Agent sessions row has it; the field's magnifier for the
    /// line that searches the boards, and a task for what they found (CC-73).
    static func icon(_ kind: FindRow.Kind) -> CCIcon {
        switch kind {
        case .task, .related: .task01
        case .zone: .shield01
        case .plan: .queue01
        case .request: .key01
        case .session: .computerTerminal01
        case .search: .search01
        }
    }
}

/// A row of the panel: primary-soft while selected, bg-hover under the pointer and while
/// pressed, on radius-md.
struct FindRowStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        FindRowBody(configuration: configuration, isSelected: isSelected)
    }
}

private struct FindRowBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        let fill =
            isSelected ? CCColor.primarySoft : isHovered || configuration.isPressed ? CCColor.bgHover : Color.clear
        configuration.label
            .background(fill, in: RoundedRectangle(cornerRadius: CCRadius.radiusMd))
            .onHover { isHovered = $0 }
    }
}
