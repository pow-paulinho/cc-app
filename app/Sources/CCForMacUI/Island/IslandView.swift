import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// The Island as the catalog and the app know it (CC-28): its sizes, and its states with
/// fixture data. The panel itself, at the top of the screen that has the menu bar, is
/// ``CCIslandPanel``; the catalog draws the Island on the canvas of a screen window, hanging
/// from the page's top edge as it hangs from the menu bar.
public enum CCIslandPage {
    /// The collapsed Island's width, in points, where the screen has no notch: the mark and
    /// '1,470 waiting' fit. Where it has one, the Island is at least as wide as the notch.
    public static let collapsedWidth: CGFloat = 168
    /// The opened Island's width: a board's name and its counts, or a title of some forty
    /// characters and its age, fit on one line.
    public static let openedWidth: CGFloat = 400
    /// The height of the band at the Island's top, which shows the mark and what waits.
    public static let band = CCSpace.space8
    /// The height of a board's row.
    static let boardRow = CCSpace.space8
    /// The height of the line under a board's row that says why its counts may not be current.
    static let statusRow = CCSpace.space6
    /// The height of a request's or a hand-in's row.
    static let latestRow = CCSpace.space8
    /// The height of a question's row (CC-67): its words, and Answer in its terminal under them.
    static let questionRow = CCSpace.space12
    /// The height of the line the opened Island shows while no board is paired.
    static let emptyRow = CCSpace.space10
    /// Room between boards, and above and below them.
    static let gap = CCSpace.space2
    /// The line under the band, as StudioDivider draws it.
    static let divider: CGFloat = 1
    /// The mark's size, in the band.
    static let markSize = CCSpace.space4

    /// The catalog's page: room for the opened Island with three boards, the canvas round it.
    static let pageSize = CGSize(width: openedWidth + 2 * CCSpace.space10, height: 440)

    public static let screen = CCScreen(id: "island", title: IslandPresenter.title, minimumSize: pageSize, isResizable: false)

    /// Every state of the Island, with fixture data, for RenderScreens: collapsed and opened
    /// with one board, three boards and nothing waiting, a row chosen from the keyboard, the
    /// questions of the sessions the owner started (CC-67), a board that cannot be reached, and
    /// no board paired.
    public static let entry = CCCatalogEntry(screen: screen, states: states)

    static let states: [CCCatalogState] = IslandFixtures.all.map { fixture in
        CCCatalogState(fixture.name) { CCIslandPicture(model: IslandFixtureModel(fixture)) }
    }

    /// The Island's height for what it shows: the band and, opened, the boards' rows. Each row
    /// has one height, so the panel knows its size before SwiftUI lays it out.
    public static func height(of screen: IslandScreen, isOpen: Bool) -> CGFloat {
        guard isOpen else { return band }
        var rows: CGFloat = 0
        if screen.empty != nil { rows += emptyRow }
        for (index, board) in screen.boards.enumerated() {
            if index > 0 { rows += gap }
            rows += boardRow
            if board.status != nil { rows += statusRow }
            for row in board.latest { rows += row.kind == .question ? questionRow : latestRow }
        }
        return band + divider + gap + rows + gap
    }
}

/// The Island in a fixture state, as the catalog draws it: on the canvas, hanging from the
/// page's top edge, at the width it has on a Mac without a notch.
struct CCIslandPicture: View {
    let model: IslandFixtureModel

    var body: some View {
        let state = model.state
        let width = state.isOpen ? CCIslandPage.openedWidth : CCIslandPage.collapsedWidth
        CCIslandContent(model: model, screen: model.screen, state: state, width: width, maxHeight: nil)
            .modifier(CCIslandGround())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// The Island's content at its own size: the band and, opened, the boards. The words, the rows
/// and the place each opens are the screen's; this lays them out and hands each click to the
/// model. The keys are the panel's (``CCIslandPanel``).
struct CCIslandContent: View {
    let model: any IslandViewModel
    let screen: IslandScreen
    let state: IslandState
    /// Its width: the collapsed or the opened width, at least the notch's.
    let width: CGFloat
    /// The most height it may take, from under the menu bar to the Dock: the boards scroll past
    /// it. Nil for none, as in the catalog.
    let maxHeight: CGFloat?

    var body: some View {
        let height = CCIslandPage.height(of: screen, isOpen: state.isOpen)
        VStack(spacing: 0) {
            IslandBand(collapsed: screen.collapsed, isOpen: state.isOpen) { model.toggle() }
            if state.isOpen {
                StudioDivider(isShown: true)
                IslandBoards(model: model, screen: screen, selected: state.selected)
            }
        }
        .frame(width: width, height: maxHeight.map { min(height, $0) } ?? height, alignment: .top)
        .font(CCTextStyle.body.font)
    }
}

/// The Island's ground: bg-solid, the design system's opaque surface for what floats over
/// whatever lies under it, with its border down the sides and along the bottom, and none along
/// the top, where it hangs from the menu bar.
struct CCIslandGround: ViewModifier {
    func body(content: Content) -> some View {
        let shape = IslandShape(radius: CCRadius.radiusLg)
        content
            .background(CCColor.bgSolid, in: shape)
            .clipShape(shape)
            .overlay { IslandEdge(radius: CCRadius.radiusLg).strokeBorder(CCColor.border) }
    }
}

/// The band at the Island's top: the CC mark and, while something waits, how many things, in
/// the design system's count chip. A click opens the Island, or closes it once it has the
/// keyboard. VoiceOver reads 'CC, 7 waiting'.
struct IslandBand: View {
    let collapsed: IslandCollapsed
    let isOpen: Bool
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(spacing: CCSpace.space2) {
                IslandMark()
                    .frame(width: CCIslandPage.markSize, height: CCIslandPage.markSize)
                if let count = collapsed.count {
                    Text(count)
                        .ccTextStyle(.small, color: CCColor.primaryText)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, CCSpace.space2)
                        .padding(.vertical, CCSpace.space1)
                        .background(CCColor.primarySoft, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: CCIslandPage.band)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandBandStyle())
        // The panel takes the keys: no control of it takes focus, so Tab never leaves the
        // rows the panel moves through.
        .focusable(false)
        .accessibilityLabel(collapsed.voiceOver)
        .accessibilityHint(Text(isOpen ? IslandPresenter.closeHint : IslandPresenter.openHint))
    }
}

/// The band draws no press of its own: the Island opening or closing is what a click does.
struct IslandBandStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

/// The CC mark, from the logo's own file for the theme it is drawn in: the brand's purple in
/// light, white in dark. Decorative: the band carries the words.
struct IslandMark: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let logo: CCLogo = colorScheme == .dark ? .logoOnDark : .logo
        CCVectorView(logo.mark)
            .accessibilityHidden(true)
    }
}

/// The opened Island's boards: each its row, the line that says why its counts may not be
/// current, and its newest request and hand-in; or the line that says no board is paired.
struct IslandBoards: View {
    let model: any IslandViewModel
    let screen: IslandScreen
    let selected: IslandRow.Key?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: CCIslandPage.gap) {
                    if let empty = screen.empty {
                        Text(empty)
                            .ccTextStyle(.small, color: CCColor.textSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: CCIslandPage.emptyRow)
                    }
                    ForEach(screen.boards) { board in
                        IslandBoardView(model: model, board: board, selected: selected)
                    }
                }
                .padding(.vertical, CCIslandPage.gap)
            }
            .frame(maxHeight: .infinity)
            // The row chosen stays in view as Up and Down move it: at once, a key's change.
            .onChange(of: selected) { key in
                if let key { proxy.scrollTo(key) }
            }
        }
    }
}

/// A board: its row, then its line, its newest request and hand-in, and its questions (CC-67).
struct IslandBoardView: View {
    let model: any IslandViewModel
    let board: IslandBoard
    let selected: IslandRow.Key?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            IslandRowButton(row: board.header, isSelected: board.header.key == selected, height: CCIslandPage.boardRow) {
                model.open(board.header.key)
            }
            if let status = board.status {
                Text(status)
                    .ccTextStyle(.small, color: CCColor.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, CCSpace.space5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: CCIslandPage.statusRow)
            }
            ForEach(board.latest) { row in
                IslandRowButton(
                    row: row, isSelected: row.key == selected,
                    height: row.kind == .question ? CCIslandPage.questionRow : CCIslandPage.latestRow
                ) {
                    model.open(row.key)
                }
            }
        }
    }
}

/// A row: a board's name and its counts, or a request's, a hand-in's or a question's icon, words
/// and age, and under a question's words Answer in its terminal (CC-67). The row chosen from the
/// keyboard sits on primary-soft; a click opens its page in the app.
struct IslandRowButton: View {
    let row: IslandRow
    let isSelected: Bool
    let height: CGFloat
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: CCSpace.space3) {
                if let icon = Self.icon(row.kind) {
                    CCIconView(icon)
                        .frame(width: CCSpace.space4, height: CCSpace.space4)
                        .foregroundStyle(isSelected ? CCColor.primaryText : CCColor.textSecondary)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.title)
                        .ccTextStyle(.body, color: CCColor.textPrimary)
                        .lineLimit(1)
                        .truncationMode(row.kind == .board ? .middle : .tail)
                    if let note = row.note {
                        Text(note)
                            .ccTextStyle(.small, color: CCColor.textSecondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let detail = row.detail {
                    Text(detail)
                        .ccTextStyle(.small, color: CCColor.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.leading, row.kind == .board ? CCSpace.space3 : CCSpace.space6)
            .padding(.trailing, CCSpace.space3)
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandRowStyle(isSelected: isSelected))
        // The panel takes the keys: Up and Down choose the row and Return opens it, so no row
        // takes focus, and Return never opens a row other than the one shown chosen. VoiceOver
        // still reads each row and presses it.
        .focusable(false)
        .padding(.horizontal, CCSpace.space2)
        .id(row.key)
        .accessibilityLabel(row.voiceOver)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// A request's key and a hand-in's task, as the find panel marks them, and a question's mark
    /// (CC-67); a board has none.
    static func icon(_ kind: IslandRow.Kind) -> CCIcon? {
        switch kind {
        case .board: nil
        case .request: .key01
        case .handIn: .task01
        case .question: .helpCircle
        }
    }
}

/// A row of the Island: primary-soft while chosen, bg-hover under the pointer and while
/// pressed, on radius-md.
struct IslandRowStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        IslandRowBody(configuration: configuration, isSelected: isSelected)
    }
}

private struct IslandRowBody: View {
    let configuration: ButtonStyleConfiguration
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        let fill = isSelected ? CCColor.primarySoft : isHovered || configuration.isPressed ? CCColor.bgHover : Color.clear
        configuration.label
            .background(fill, in: RoundedRectangle(cornerRadius: CCRadius.radiusMd))
            .onHover { isHovered = $0 }
    }
}

/// The Island's outline: square along the top, where it hangs from the menu bar, its bottom
/// corners rounded.
struct IslandShape: InsettableShape {
    var radius: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        let corner = max(0, min(radius - inset, box.width / 2, box.height))
        var path = Path()
        path.move(to: CGPoint(x: box.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: box.maxX, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.maxY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: box.minX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: rect.minY), radius: corner)
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> IslandShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}

/// The Island's border: its outline less the top, down one side, along the bottom and up the
/// other.
struct IslandEdge: InsettableShape {
    var radius: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        let corner = max(0, min(radius - inset, box.width / 2, box.height))
        var path = Path()
        path.move(to: CGPoint(x: box.minX, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: box.minX, y: box.maxY), tangent2End: CGPoint(x: box.maxX, y: box.maxY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.maxY), tangent2End: CGPoint(x: box.maxX, y: rect.minY), radius: corner)
        path.addLine(to: CGPoint(x: box.maxX, y: rect.minY))
        return path
    }

    func inset(by amount: CGFloat) -> IslandEdge {
        var shape = self
        shape.inset += amount
        return shape
    }
}
