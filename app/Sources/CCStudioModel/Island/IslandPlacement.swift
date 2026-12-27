import Foundation

// CGRect's members, initializers and Equatable come from CoreGraphics on macOS, and Xcode 27.3
// does not see them through Foundation alone (CC-43). Linux has no CoreGraphics: there,
// Foundation declares CGRect whole.
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The screen that has the menu bar, as the Island needs to know it (CC-28): in AppKit's
/// coordinates, in points, the origin at the bottom left of the screen with the menu bar and y
/// growing up. The app reads it from NSScreen; the tests give it.
public struct IslandDisplay: Equatable, Sendable {
    /// The whole screen.
    public var frame: CGRect
    /// The part windows may use: below the menu bar, and clear of the Dock.
    public var visibleFrame: CGRect
    /// The widths of the menu bar left and right of the camera housing, where the screen has
    /// one (NSScreen's auxiliaryTopLeftArea and auxiliaryTopRightArea): nil without one.
    public var notchSides: (left: CGFloat, right: CGFloat)?
    /// How far down the screen's top edge the area that is always clear begins
    /// (NSScreen's safeAreaInsets.top): the notch's height, or zero without one.
    public var safeTop: CGFloat
    /// The menu bar's height (NSStatusBar's thickness).
    public var menuBarHeight: CGFloat

    public init(
        frame: CGRect, visibleFrame: CGRect, notchSides: (left: CGFloat, right: CGFloat)? = nil, safeTop: CGFloat = 0,
        menuBarHeight: CGFloat
    ) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.notchSides = notchSides
        self.safeTop = safeTop
        self.menuBarHeight = menuBarHeight
    }

    public static func == (lhs: IslandDisplay, rhs: IslandDisplay) -> Bool {
        lhs.frame == rhs.frame && lhs.visibleFrame == rhs.visibleFrame && lhs.notchSides?.left == rhs.notchSides?.left
            && lhs.notchSides?.right == rhs.notchSides?.right && lhs.safeTop == rhs.safeTop && lhs.menuBarHeight == rhs.menuBarHeight
    }
}

/// Where the Island sits, and the shape it takes there (CC-28, CC-78). Where the screen has a
/// notch, the Island is joined to it: its top lies on the screen's top edge, the closed Island
/// is the notch and the wings beside it, inside the menu bar's height, and the open Island grows
/// down and wider from there, centred on the notch. Without one, the same shape hangs from the
/// menu bar's bottom edge at the top centre of the screen, as wide as what it shows. The menus
/// the menu bar opens draw over it.
public enum IslandPlacement {
    /// The camera housing, where the screen has one: the gap in the menu bar between its two
    /// sides, from the screen's top edge down the notch's height. Nil without one.
    public static func notch(on display: IslandDisplay) -> CGRect? {
        guard let sides = display.notchSides, display.safeTop > 0 else { return nil }
        let width = display.frame.width - sides.left - sides.right
        guard width > 0, sides.left > 0, sides.right > 0 else { return nil }
        return CGRect(
            x: display.frame.minX + sides.left, y: display.frame.maxY - display.safeTop, width: width, height: display.safeTop)
    }

    /// The menu bar: across the screen's top, down to its bottom edge, which is the top of the
    /// part windows may use, or, while the menu bar hides itself and windows may use the whole
    /// screen, where its bottom edge is when it comes down. Beside a notch, it is the notch's
    /// height.
    public static func menuBar(on display: IslandDisplay) -> CGRect {
        let bottom = min(display.visibleFrame.maxY, display.frame.maxY - display.menuBarHeight)
        return CGRect(x: display.frame.minX, y: bottom, width: display.frame.width, height: display.frame.maxY - bottom)
    }

    /// Where the Island's top lies: the screen's top edge, which the notch hangs from, where the
    /// screen has one; else the menu bar's bottom edge.
    public static func top(on display: IslandDisplay) -> CGFloat {
        notch(on: display) != nil ? display.frame.maxY : menuBar(on: display).minY
    }

    /// The most height the Island may take: from its top down to the Dock, or the screen's
    /// bottom edge.
    public static func maxHeight(on display: IslandDisplay) -> CGFloat {
        max(0, top(on: display) - display.visibleFrame.minY)
    }

    /// The open Island's height under its band: its boards' lines, or the line that says no
    /// board is paired, with room above and below them. Each line has one height, so the panel
    /// knows the Island's size before SwiftUI lays it out.
    public static func rowsHeight(of screen: IslandScreen, metrics: IslandMetrics) -> CGFloat {
        var rows: CGFloat = 0
        if screen.empty != nil { rows += metrics.emptyRow }
        for (index, board) in screen.boards.enumerated() {
            if index > 0 { rows += metrics.gap }
            rows += metrics.boardRow
            if board.status != nil { rows += metrics.statusRow }
            for row in board.latest { rows += row.kind == .question ? metrics.questionRow : metrics.latestRow }
        }
        return metrics.gap + rows + metrics.gap
    }

    /// The Island's form for what it shows and its state: open; closed, the glance while
    /// something waits, and the notch alone while nothing does, or before a board is read.
    public static func form(of screen: IslandScreen, state: IslandState) -> IslandGeometry.Form {
        if state.isOpen { return .open }
        return screen.collapsed.glance == nil ? .notchAlone : .glance
    }

    /// The Island's shape on `display` for what it shows and its state.
    public static func geometry(
        of screen: IslandScreen, state: IslandState, on display: IslandDisplay, metrics: IslandMetrics
    ) -> IslandGeometry {
        geometry(form(of: screen, state: state), rows: rowsHeight(of: screen, metrics: metrics), on: display, metrics: metrics)
    }

    /// Room the panel keeps beside and under the Island while it moves: for the spring's
    /// overshoot, under a fifth of a percent of the change, and its edges' antialiasing. None
    /// above it, which is the screen's top edge or the menu bar's bottom one.
    public static let motionRoom: CGFloat = 4

    /// Where the Island is drawn on `display`: every shape it can take there, from the notch
    /// alone to open as tall as the room under its top allows, with ``motionRoom`` beside and
    /// under them, on the screen. The panel's content lies there whatever the panel's own frame,
    /// so that the Island stays where it is on the screen as the panel grows and shrinks round
    /// it.
    public static func canvas(on display: IslandDisplay, metrics: IslandMetrics) -> CGRect {
        let forms: [IslandGeometry.Form] = [.notchAlone, .glance, .open]
        let frames = forms.map { geometry($0, rows: maxHeight(on: display), on: display, metrics: metrics).frame }
        let shapes = frames.dropFirst().reduce(frames[0]) { $0.union($1) }
        return room(around: shapes).intersection(display.frame)
    }

    /// The panel's frame while the Island moves from where the panel is to `shape`: both, with
    /// ``motionRoom`` beside and under them, inside the canvas. Once the Island has stopped, the
    /// panel takes the shape's own frame.
    public static func motionFrame(from current: CGRect, to shape: IslandGeometry, canvas: CGRect) -> CGRect {
        room(around: current.union(shape.frame)).intersection(canvas)
    }

    /// `rect`, a part of the screen, in `canvas`'s own coordinates, as SwiftUI draws there: from
    /// its top left corner, y growing down.
    public static func local(_ rect: CGRect, in canvas: CGRect) -> CGRect {
        CGRect(x: rect.minX - canvas.minX, y: canvas.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func room(around rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX - motionRoom, y: rect.minY - motionRoom, width: rect.width + 2 * motionRoom,
            height: rect.height + motionRoom)
    }

    /// The shape of a form, `rows` points of lines under the open Island's band. Where the screen
    /// has a notch: the notch alone; the notch with a wing on either side, each the notch's
    /// height and the padding wide; or open, at least as wide as that, its band the notch's
    /// height. Without one, the same, with nothing between the wings, and no width at all while
    /// nothing waits. It never runs past the Dock, nor past the screen's sides with the curve
    /// at its top corners, and it lies centred on the notch, or on the screen without one.
    public static func geometry(
        _ form: IslandGeometry.Form, rows: CGFloat, on display: IslandDisplay, metrics: IslandMetrics
    ) -> IslandGeometry {
        let notch = self.notch(on: display)
        let band = notch?.height ?? metrics.band
        let wing = band + metrics.wingPadding
        // What lies between the wings: the notch, or nothing.
        let between = notch?.width ?? 0
        let closed = between + 2 * wing
        let size: CGSize
        let topRadius: CGFloat
        let bottomRadius: CGFloat
        switch form {
        case .notchAlone:
            size = CGSize(width: between, height: band)
            (topRadius, bottomRadius) = (metrics.closedTopRadius, metrics.closedBottomRadius)
        case .glance:
            size = CGSize(width: closed, height: band)
            (topRadius, bottomRadius) = (metrics.closedTopRadius, metrics.closedBottomRadius)
        case .open:
            size = CGSize(width: max(metrics.openedWidth, closed), height: band + rows)
            (topRadius, bottomRadius) = (metrics.openedTopRadius, metrics.openedBottomRadius)
        }
        let width = max(0, min(size.width, display.frame.width - 2 * topRadius))
        let height = min(size.height, maxHeight(on: display))
        let middle = notch?.midX ?? display.frame.midX
        let x = min(max(middle - width / 2, display.frame.minX + topRadius), display.frame.maxX - topRadius - width)
        let top = self.top(on: display)
        return IslandGeometry(
            form: form, body: CGRect(x: x, y: top - height, width: width, height: height), topRadius: topRadius,
            bottomRadius: bottomRadius, band: band, wing: wing, notch: notch)
    }
}
