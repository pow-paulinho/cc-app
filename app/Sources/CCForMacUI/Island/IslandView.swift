import AppKit
import CCDesign
import CCFixtures
import CCStudioModel
import CCTokens
import SwiftUI

/// The Island as the catalog and the app know it (CC-28): its sizes, and its states with
/// fixture data. The panel itself, at the top of the screen that has the menu bar, is
/// ``CCIslandPanel``; the catalog draws the Island at the top of the page as it is at the top of
/// the screen, under a menu bar of its own (CC-78).
public enum CCIslandPage {
    /// The open Island's width: a board's name and its counts, or a title of some forty
    /// characters and its age, fit on one line.
    public static let openedWidth: CGFloat = 400

    /// The sizes the placement lays the Island out at (CC-78). The band is as tall as the
    /// notch where the screen has one, and 32 points without; each wing beside it is the band's
    /// height and 8 points wide. Its corners grow as it opens: radius-sm and radius-md closed,
    /// as the notch's, and radius-lg and radius-xl open.
    public static let metrics = IslandMetrics(
        band: CCSpace.space8, wingPadding: CCSpace.space2, openedWidth: openedWidth, boardRow: CCSpace.space8,
        statusRow: CCSpace.space6, latestRow: CCSpace.space8, questionRow: CCSpace.space12, emptyRow: CCSpace.space10,
        gap: CCSpace.space2, closedTopRadius: CCRadius.radiusSm, closedBottomRadius: CCRadius.radiusMd,
        openedTopRadius: CCRadius.radiusLg, openedBottomRadius: CCRadius.radiusXl)

    /// The rows' inset from the Island's sides.
    static let rowInset = CCSpace.space2
    /// A board's row: its symbol this far in from the row's leading edge.
    static let boardLeading = CCSpace.space3
    /// A symbol's width, and the room between it and the row's words.
    static let symbolWidth = CCSpace.space4
    static let symbolSpacing = CCSpace.space2
    /// A request's, a hand-in's or a question's row: its symbol under its board's name.
    static let childLeading = boardLeading + symbolWidth + symbolSpacing

    /// The catalog's page: room for the open Island with three boards, under the menu bar.
    static let pageSize = CGSize(width: openedWidth + 2 * CCSpace.space10, height: 440)

    public static let screen = CCScreen(id: "island", title: IslandPresenter.title, minimumSize: pageSize, isResizable: false)

    /// Every state of the Island, with fixture data, for RenderScreens: closed with nothing
    /// waiting, the notch alone; closed with a count, in the notch's wings; open with one board,
    /// three boards and nothing waiting; a row chosen from the keyboard; the questions of the
    /// sessions the owner started (CC-67); a board that cannot be reached; no board paired; and
    /// on a display without a notch, closed and open (CC-78).
    public static let entry = CCCatalogEntry(screen: screen, states: states)

    static let states: [CCCatalogState] = IslandFixtures.all.map { fixture in
        CCCatalogState(fixture.name) { CCIslandPicture(model: IslandFixtureModel(fixture), display: fixture.display) }
    }
}

/// Apple's notch UI, which the owner chose for the Island (CC-78): black, the notch's own
/// colour, so that the Island reads as the notch grown, in light and in dark alike; white and
/// the system's secondary grey on it; the system's font at macOS's sizes, and SF Symbols.
/// Every other screen keeps the CC tokens.
enum IslandStyle {
    static var ground: Color { Color.black }  // no-raw-values: the notch's own black, which the Island grows from (CC-78)
    static var text: Color { Color.white }  // no-raw-values: white on the notch's black, as Apple's notch UI (CC-78)
    /// The foreground at full strength and at the system's secondary level: white, and the
    /// system's secondary grey.
    static var primary: HierarchicalShapeStyle { .primary }
    static var secondary: HierarchicalShapeStyle { .secondary }
    static var chosen: Color { Color.white.opacity(0.16) }  // no-raw-values: the translucent white a chosen row lies on (CC-78)
    static var hovered: Color { Color.white.opacity(0.08) }  // no-raw-values: a fainter white under the pointer (CC-78)
    static var body: Font { Font.body }  // no-raw-values: the system font at the size macOS gives body text (CC-78)
    static var small: Font { Font.subheadline }  // no-raw-values: the system font at macOS's smaller size (CC-78)
    static var detail: Font { Font.subheadline.monospacedDigit() }  // no-raw-values: ages in the system font, digits aligned (CC-78)
    static var count: Font { Font.body.weight(.semibold).monospacedDigit() }  // no-raw-values: the count beside the notch, digits monospaced (CC-78)
}

/// The Island in a fixture state, as the catalog draws it: at the top of the page as at the top
/// of its screen, the page's middle on the notch's, or on the screen's without one, under the
/// menu bar, and the notch itself in black.
struct CCIslandPicture: View {
    let model: IslandFixtureModel
    let display: IslandDisplay

    var body: some View {
        let metrics = CCIslandPage.metrics
        let canvas = IslandPlacement.canvas(on: display, metrics: metrics)
        let shape = IslandPlacement.geometry(of: model.screen, state: model.state, on: display, metrics: metrics)
        let snapshot = IslandSnapshot(screen: model.screen, state: model.state, shape: shape, canvas: canvas, generation: 0)
        let notch = IslandPlacement.notch(on: display)
        let menuBar = IslandPlacement.menuBar(on: display)
        GeometryReader { page in
            // The part of the screen the page shows: its middle on the Island's, its top the screen's.
            let shown = CGRect(
                x: (notch?.midX ?? display.frame.midX) - page.size.width / 2, y: display.frame.maxY - page.size.height,
                width: page.size.width, height: page.size.height)
            ZStack(alignment: .topLeading) {
                CCColor.bgSolid
                    .frame(width: page.size.width, height: menuBar.height)
                    .overlay(alignment: .bottom) { CCColor.border.frame(height: 1) }
                if let notch {
                    IslandOutline(
                        area: IslandPlacement.local(notch, in: shown), topRadius: metrics.closedTopRadius,
                        bottomRadius: metrics.closedBottomRadius
                    )
                    .fill(IslandStyle.ground)
                }
                CCIslandCanvas(model: model, snapshot: snapshot, mark: nil)
                    .offset(x: canvas.minX - shown.minX, y: shown.maxY - canvas.maxY)
            }
            .frame(width: page.size.width, height: page.size.height, alignment: .topLeading)
            .clipped()
        }
    }
}

/// What the Island draws at one moment: what it shows, its state, its shape on the screen and
/// the canvas it is drawn on, and how many times it has cross-faded, which makes each
/// cross-fade's two pictures two views.
struct IslandSnapshot {
    let screen: IslandScreen
    let state: IslandState
    let shape: IslandGeometry
    let canvas: CGRect
    let generation: Int
}

/// The Island on its canvas (CC-78): its black shape at its place, the band at the shape's top
/// with the mark and the count in the wings, and, open, the boards under it. The words, the rows
/// and the place each opens are the screen's; this lays them out at the shape the placement
/// gave and hands each click to the model. Its shape, its band and its rows move with the
/// change that drew them: Apple's spring, a cross-fade, or at once. The keys are the panel's
/// (``CCIslandPanel``).
struct CCIslandCanvas: View {
    let model: any IslandViewModel
    let snapshot: IslandSnapshot
    /// The menu bar's template image, drawn white; nil where the app's bundle is not, as in the
    /// catalog.
    let mark: NSImage?

    var body: some View {
        let shape = snapshot.shape
        let area = IslandPlacement.local(shape.body, in: snapshot.canvas)
        let outline = IslandOutline(area: area, topRadius: shape.topRadius, bottomRadius: shape.bottomRadius)
        ZStack(alignment: .topLeading) {
            outline.fill(IslandStyle.ground)
            IslandBand(collapsed: snapshot.screen.collapsed, isOpen: snapshot.state.isOpen, wing: shape.wing, mark: mark) {
                model.toggle()
            }
            .frame(width: area.width, height: shape.band)
            .offset(x: area.minX, y: area.minY)
            if snapshot.state.isOpen {
                IslandBoards(model: model, screen: snapshot.screen, selected: snapshot.state.selected)
                    .frame(width: area.width, height: max(0, area.height - shape.band))
                    .offset(x: area.minX, y: area.minY + shape.band)
                    .transition(.opacity)
            }
        }
        .frame(width: snapshot.canvas.width, height: snapshot.canvas.height, alignment: .topLeading)
        .clipShape(outline)
        // The notch alone: nothing drawn beside it.
        .opacity(shape.isShown ? 1 : 0)
        .font(IslandStyle.body)
        .foregroundStyle(IslandStyle.text)
        // White on black in light and in dark: the system's grey and scroll bars for a dark ground.
        .environment(\.colorScheme, .dark)
    }
}

/// The band at the Island's top: the CC mark in the left wing and, while something waits, how
/// many things in the right one. Where the screen has a notch, the notch lies between them. A
/// click opens the Island, or closes it once it has the keyboard. VoiceOver reads
/// 'CC, 7 waiting'.
struct IslandBand: View {
    let collapsed: IslandCollapsed
    let isOpen: Bool
    let wing: CGFloat
    let mark: NSImage?
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            ZStack {
                IslandMark(image: mark)
                    .frame(width: wing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let glance = collapsed.glance {
                    Text(glance)
                        .font(IslandStyle.count)
                        .foregroundStyle(IslandStyle.primary)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: wing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

/// The CC mark: the menu bar's own template image, drawn white as a template, at its own size.
/// Where the app's bundle is not, as in the catalog, the logo's white mark stands for it.
/// Decorative: the band carries the words.
struct IslandMark: View {
    let image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .foregroundStyle(IslandStyle.primary)
            } else {
                CCVectorView(CCLogo.logoOnDark.mark)
                    .frame(width: CCSpace.space4, height: CCSpace.space4)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The open Island's boards: each its row, the line that says why its counts may not be
/// current, and its newest request and hand-in; or the line that says no board is paired.
struct IslandBoards: View {
    let model: any IslandViewModel
    let screen: IslandScreen
    let selected: IslandRow.Key?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: CCIslandPage.metrics.gap) {
                    if let empty = screen.empty {
                        Text(empty)
                            .font(IslandStyle.small)
                            .foregroundStyle(IslandStyle.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: CCIslandPage.metrics.emptyRow)
                    }
                    ForEach(screen.boards) { board in
                        IslandBoardView(model: model, board: board, selected: selected)
                    }
                }
                .padding(.vertical, CCIslandPage.metrics.gap)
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
            IslandRowButton(row: board.header, isSelected: board.header.key == selected, height: CCIslandPage.metrics.boardRow) {
                model.open(board.header.key)
            }
            if let status = board.status {
                Text(status)
                    .font(IslandStyle.small)
                    .foregroundStyle(IslandStyle.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, CCIslandPage.rowInset + CCIslandPage.childLeading)
                    .padding(.trailing, CCIslandPage.rowInset + CCIslandPage.boardLeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: CCIslandPage.metrics.statusRow)
            }
            ForEach(board.latest) { row in
                IslandRowButton(
                    row: row, isSelected: row.key == selected,
                    height: row.kind == .question ? CCIslandPage.metrics.questionRow : CCIslandPage.metrics.latestRow
                ) {
                    model.open(row.key)
                }
            }
        }
    }
}

/// A row: a board's name and its counts, or a request's, a hand-in's or a question's words and
/// age, and under a question's words Answer in its terminal (CC-67), each after its kind's SF
/// Symbol. The row chosen from the keyboard lies on a translucent white; a click opens its page
/// in the app.
struct IslandRowButton: View {
    let row: IslandRow
    let isSelected: Bool
    let height: CGFloat
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: CCIslandPage.symbolSpacing) {
                Image(systemName: Self.symbol(row.kind))
                    .font(IslandStyle.body)
                    .foregroundStyle(isSelected ? IslandStyle.primary : IslandStyle.secondary)
                    .frame(width: CCIslandPage.symbolWidth, height: CCIslandPage.symbolWidth)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.title)
                        .font(IslandStyle.body)
                        .foregroundStyle(IslandStyle.primary)
                        .lineLimit(1)
                        .truncationMode(row.kind == .board ? .middle : .tail)
                    if let note = row.note {
                        Text(note)
                            .font(IslandStyle.small)
                            .foregroundStyle(IslandStyle.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let detail = row.detail {
                    Text(detail)
                        .font(IslandStyle.detail)
                        .foregroundStyle(IslandStyle.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.leading, row.kind == .board ? CCIslandPage.boardLeading : CCIslandPage.childLeading)
            .padding(.trailing, CCIslandPage.boardLeading)
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandRowStyle(isSelected: isSelected))
        // The panel takes the keys: Up and Down choose the row and Return opens it, so no row
        // takes focus, and Return never opens a row other than the one shown chosen. VoiceOver
        // still reads each row and presses it.
        .focusable(false)
        .padding(.horizontal, CCIslandPage.rowInset)
        .id(row.key)
        .accessibilityLabel(row.voiceOver)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Each kind's SF Symbol, in macOS 13's set: a board's columns, beside the counts of what
    /// waits and what is at work; a request's key; a hand-in's tray; a question's mark (CC-67).
    static func symbol(_ kind: IslandRow.Kind) -> String {
        switch kind {
        case .board: "rectangle.split.3x1.fill"
        case .request: "key.fill"
        case .handIn: "tray.and.arrow.down.fill"
        case .question: "questionmark.circle.fill"
        }
    }
}

/// A row of the Island: a translucent white while chosen, a fainter one under the pointer and
/// while pressed, on radius-md, which sits inside the open Island's radius-xl corners.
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
        let fill = isSelected ? IslandStyle.chosen : isHovered || configuration.isPressed ? IslandStyle.hovered : Color.clear
        configuration.label
            .background(fill, in: RoundedRectangle(cornerRadius: CCRadius.radiusMd))
            .onHover { isHovered = $0 }
    }
}

/// The Island's outline (CC-78), in the coordinates it is drawn in: `area`, its body, with its
/// top corners curving outward into the menu bar by `topRadius`, concave, as the notch's do,
/// and its bottom corners rounded by `bottomRadius`. Its body and both radii move together as
/// the Island grows and shrinks.
struct IslandOutline: Shape {
    var area: CGRect
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGRect.AnimatableData, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(area.animatableData, topRadius), bottomRadius) }
        set {
            area.animatableData = newValue.first.first
            topRadius = newValue.first.second
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let box = area.standardized
        // The curve at the top fits the body's height twice over, and the bottom corners fit
        // under it and side by side.
        let top = max(0, min(topRadius, box.height / 2))
        let bottom = max(0, min(bottomRadius, box.width / 2, box.height - top))
        var path = Path()
        path.move(to: CGPoint(x: box.minX - top, y: box.minY))
        // Each arc is tangent to the edge it leaves and to the one it joins: at the top, the
        // menu bar's edge and the body's side, so it curves outward; at the bottom, the body's
        // side and its bottom edge.
        path.addArc(tangent1End: CGPoint(x: box.minX, y: box.minY), tangent2End: CGPoint(x: box.minX, y: box.maxY), radius: top)
        path.addArc(tangent1End: CGPoint(x: box.minX, y: box.maxY), tangent2End: CGPoint(x: box.maxX, y: box.maxY), radius: bottom)
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.maxY), tangent2End: CGPoint(x: box.maxX, y: box.minY), radius: bottom)
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.minY), tangent2End: CGPoint(x: box.maxX + top, y: box.minY), radius: top)
        path.closeSubpath()
        return path
    }
}
