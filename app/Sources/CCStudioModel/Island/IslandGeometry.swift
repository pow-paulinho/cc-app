import Foundation

// CGRect's members, initializers and Equatable come from CoreGraphics on macOS, and Xcode 27.3
// does not see them through Foundation alone (CC-43). Linux has no CoreGraphics: there,
// Foundation declares CGRect whole.
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The sizes the Island is laid out at (CC-78). The panel takes them from the design system's
/// tokens, and the tests give their own: ``IslandPlacement`` places them, and how they look is
/// the panel's.
public struct IslandMetrics: Equatable, Sendable {
    /// The band's height where the screen has no notch. The band, at the Island's top, holds the
    /// mark and the count; where the screen has a notch, it is as tall as the notch.
    public var band: CGFloat
    /// What a wing has besides the band's height: each wing is the band's height and this wide,
    /// and never wider, so that it hides no item of the menu bar beside the notch.
    public var wingPadding: CGFloat
    /// The open Island's width: a board's name and its counts, or a title of some forty
    /// characters and its age, fit on one line. It is never narrower than the closed Island.
    public var openedWidth: CGFloat
    /// The height of a board's row in the open Island.
    public var boardRow: CGFloat
    /// The height of the line under a board's row that says why its counts may not be current.
    public var statusRow: CGFloat
    /// The height of a request's or a hand-in's row.
    public var latestRow: CGFloat
    /// The height of a question's row (CC-67): its words, and Answer in its terminal under them.
    public var questionRow: CGFloat
    /// The height of the line the open Island shows while no board is paired.
    public var emptyRow: CGFloat
    /// Room between boards, and above and below them.
    public var gap: CGFloat
    /// The radius of the curve at the closed Island's top corners, where it turns outward into
    /// the menu bar as the notch does, and of its round bottom corners.
    public var closedTopRadius: CGFloat
    public var closedBottomRadius: CGFloat
    /// The same of the open Island: its corners grow as it opens.
    public var openedTopRadius: CGFloat
    public var openedBottomRadius: CGFloat

    public init(
        band: CGFloat, wingPadding: CGFloat, openedWidth: CGFloat, boardRow: CGFloat, statusRow: CGFloat, latestRow: CGFloat,
        questionRow: CGFloat, emptyRow: CGFloat, gap: CGFloat, closedTopRadius: CGFloat, closedBottomRadius: CGFloat,
        openedTopRadius: CGFloat, openedBottomRadius: CGFloat
    ) {
        self.band = band
        self.wingPadding = wingPadding
        self.openedWidth = openedWidth
        self.boardRow = boardRow
        self.statusRow = statusRow
        self.latestRow = latestRow
        self.questionRow = questionRow
        self.emptyRow = emptyRow
        self.gap = gap
        self.closedTopRadius = closedTopRadius
        self.closedBottomRadius = closedBottomRadius
        self.openedTopRadius = openedTopRadius
        self.openedBottomRadius = openedBottomRadius
    }
}

/// The Island's shape at one moment (CC-78), in the screen's coordinates as AppKit has them: the
/// origin at the bottom left of the screen with the menu bar, y growing up. It is black, as the
/// notch is. Where the screen has a notch, its top lies on the screen's top edge and it is the
/// notch grown, with no seam; without one, it hangs from the menu bar's bottom edge at the top
/// centre. Either way its top corners turn outward into the menu bar, as the notch's do, and its
/// bottom corners are round.
public struct IslandGeometry: Equatable, Sendable {
    /// What the Island is.
    public enum Form: Hashable, Sendable {
        /// Closed while nothing waits: the notch alone. Nothing is drawn beside it, and it takes
        /// no click.
        case notchAlone
        /// Closed while something waits: the mark in the wing left of the notch and the count in
        /// the wing right of it, inside the menu bar's height.
        case glance
        /// Open: the band, and the boards under it.
        case open
    }

    public let form: Form
    /// The shape's body: the notch alone, the notch and its wings, or the open Island; without a
    /// notch, what it shows. Its top corners turn outward past it by ``topRadius``.
    public let body: CGRect
    /// The radius of the curve at its top corners, which turn outward into the menu bar.
    public let topRadius: CGFloat
    /// The radius of its round bottom corners.
    public let bottomRadius: CGFloat
    /// The band's height, at the body's top: the notch's, or the metrics' band without one.
    public let band: CGFloat
    /// Each wing's width: the band's height and the metrics' padding. The mark lies in the
    /// body's first `wing` points, and the count in its last.
    public let wing: CGFloat

    public init(form: Form, body: CGRect, topRadius: CGFloat, bottomRadius: CGFloat, band: CGFloat, wing: CGFloat) {
        self.form = form
        self.body = body
        self.topRadius = topRadius
        self.bottomRadius = bottomRadius
        self.band = band
        self.wing = wing
    }

    /// The panel's frame at rest: the body, and the curve its top corners turn out in.
    public var frame: CGRect {
        body.insetBy(dx: -topRadius, dy: 0)
    }

    /// Whether anything is drawn and the pointer reaches it: not while it is the notch alone.
    public var isShown: Bool {
        form != .notchAlone
    }

    /// The wing at the body's left, where the mark lies: the band's height, `wing` wide, or half
    /// the body where it is narrower.
    public var leftWing: CGRect {
        CGRect(x: body.minX, y: body.maxY - band, width: min(wing, body.width / 2), height: band)
    }

    /// The wing at the body's right, where the count lies.
    public var rightWing: CGRect {
        let width = min(wing, body.width / 2)
        return CGRect(x: body.maxX - width, y: body.maxY - band, width: width, height: band)
    }
}

/// How the Island moves from one shape to the next (CC-78). The owner chose Apple's notch UI for
/// it: it grows and shrinks with a spring, as the Dynamic Island does, close to critically
/// damped; under Reduce Motion it cross-fades instead; and a change the keyboard asked for
/// happens at once, as every such change in the app does.
public enum IslandMotion: Hashable, Sendable {
    /// At once.
    case atOnce
    /// A cross-fade, from one shape to the next, as Reduce Motion asks.
    case fade
    /// Apple's spring.
    case spring

    /// The spring's response, in seconds: about how long it takes to reach where it goes.
    public static let response: TimeInterval = 0.4  // no-raw-values: Apple's notch spring, which the owner chose for the Island (CC-78)
    /// Its damping fraction: 1 is critically damped, and anything under it overshoots. At this,
    /// close to 1, the overshoot is under a fifth of a percent: no bounce one can see.
    public static let dampingFraction = 0.9  // no-raw-values: Apple's notch spring, close to critically damped (CC-78)
    /// How long after a change the spring is at rest, within a point of where it goes for a
    /// change as tall as any screen: the panel then takes the shape's own frame again.
    public static let settle: TimeInterval = 0.6

    /// The motion from `old` to `new`, `moving` the one still under way, if any. At once for the
    /// first shape and for what the keyboard asked for. A change of form cross-fades under
    /// Reduce Motion, and springs otherwise. A change within one form, as what the open Island
    /// shows or the count beside the notch, is at once, but while the spring is under way, which
    /// it joins, so that a board read as the Island opens does not stop it short.
    public static func between(
        _ old: IslandGeometry?, _ new: IslandGeometry, keyboard: Bool, reduceMotion: Bool, moving: IslandMotion? = nil
    ) -> IslandMotion {
        guard let old, !keyboard else { return .atOnce }
        if old.form != new.form { return reduceMotion ? .fade : .spring }
        return moving == .spring && !reduceMotion ? .spring : .atOnce
    }

    /// What is left of a change `time` seconds into the spring, as a share of the whole: 1 at
    /// the start, then toward 0, crossing it no further than the overshoot. The spring's closed
    /// form from rest, which SwiftUI's spring of this response and damping fraction follows.
    static func remaining(after time: TimeInterval) -> Double {
        let natural = 2 * Double.pi / response
        let zeta = dampingFraction
        guard zeta < 1 else { return (1 + natural * time) * exp(-natural * time) }
        let damped = natural * (1 - zeta * zeta).squareRoot()
        return exp(-zeta * natural * time) * (cos(damped * time) + zeta * natural / damped * sin(damped * time))
    }

    /// The most that can be left of a change `time` seconds into the spring, wherever it is in
    /// its swing: the envelope ``remaining(after:)`` stays inside, which only shrinks.
    static func envelope(after time: TimeInterval) -> Double {
        let natural = 2 * Double.pi / response
        let zeta = dampingFraction
        guard zeta < 1 else { return (1 + natural * time) * exp(-natural * time) }
        return exp(-zeta * natural * time) / (1 - zeta * zeta).squareRoot()
    }
}
