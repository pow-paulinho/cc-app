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

/// Where the Island sits (CC-28). Always under the menu bar, so that it never covers a menu or
/// an item of the menu bar: hanging from the notch, centred on it and at least as wide as it,
/// where the screen has one; else at the top centre of the screen, just under the menu bar. The
/// menus the menu bar opens draw over it.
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

    /// The menu bar's bottom edge, where the Island's top lies: the notch's bottom, where the
    /// screen has one; else the top of the part windows may use, or, while the menu bar hides
    /// itself and windows may use the whole screen, where it shows when it comes down.
    public static func top(on display: IslandDisplay) -> CGFloat {
        if let notch = notch(on: display) { return notch.minY }
        return min(display.visibleFrame.maxY, display.frame.maxY - display.menuBarHeight)
    }

    /// The Island's width: `wanted`, and never narrower than the notch, which it hangs from.
    public static func width(_ wanted: CGFloat, on display: IslandDisplay) -> CGFloat {
        max(wanted, notch(on: display)?.width ?? 0)
    }

    /// The most height the Island may take: from under the menu bar down to the Dock, or the
    /// screen's bottom edge.
    public static func maxHeight(on display: IslandDisplay) -> CGFloat {
        max(0, top(on: display) - display.visibleFrame.minY)
    }

    /// The Island's frame for a size: its top on the menu bar's bottom edge, centred on the
    /// notch, or on the screen without one, and inside the screen's edges. A width under the
    /// notch's grows to it, and a height past ``maxHeight(on:)`` stops there.
    public static func frame(_ size: CGSize, on display: IslandDisplay) -> CGRect {
        let width = min(self.width(size.width, on: display), display.frame.width)
        let height = min(size.height, maxHeight(on: display))
        let middle = notch(on: display)?.midX ?? display.frame.midX
        let x = min(max(middle - width / 2, display.frame.minX), display.frame.maxX - width)
        return CGRect(x: x, y: self.top(on: display) - height, width: width, height: height)
    }
}
