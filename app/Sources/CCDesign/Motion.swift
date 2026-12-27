import AppKit
import CCTokens
import QuartzCore
import SwiftUI

// The motion helper: the one place the app animates. Every animation takes its curve and
// its duration from the motion tokens, and there is none at all when Reduce Motion is on
// or when the keyboard asked for the change (ui-craft.md, Motion). tools/guards/no-raw-values
// fails on `.animation(` and `withAnimation` anywhere else in app/Sources.

/// What asked for a change.
public enum CCMotionTrigger: Sendable, Hashable {
    /// The pointer: a click, a drag, a scroll.
    case pointer
    /// A key: a shortcut, Tab, Return, the arrows. The change happens at once.
    case keyboard
    /// Nothing the person did: the app changing on its own, as when the core reports.
    case app

    /// The trigger of an event: the keyboard for key events, the pointer for any other,
    /// and the app when there is no event.
    @MainActor public init(event: NSEvent?) {
        switch event?.type {
        case nil:
            self = .app
        case .keyDown?, .keyUp?, .flagsChanged?:
            self = .keyboard
        default:
            self = .pointer
        }
    }

    /// The trigger of the event AppKit is handling now. Read it while handling that event,
    /// in a button's action or a key handler and before any `await`: AppKit keeps the last
    /// event it took until it takes another, so read later it names an older event. A
    /// change made after an `await` passes the trigger read before it, or `.app`.
    @MainActor public static var current: CCMotionTrigger {
        CCMotionTrigger(event: NSApp?.currentEvent)
    }
}

/// The settings motion follows. Views read them from the environment as `ccMotion`, where
/// the renderer and the tests set them, and hand them to the helper: nothing in the helper
/// reads the system's setting on its own.
public struct CCMotionSettings: Sendable, Hashable {
    /// Reduce Motion: changes happen at once.
    public var reduceMotion: Bool

    public init(reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
    }

    /// What System Settings asks for (Accessibility, Display, Reduce motion), for code that
    /// has no view to read `ccMotion` from. Only a caller that passes it reads it.
    @MainActor public static var system: CCMotionSettings {
        CCMotionSettings(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

private struct CCMotionSettingsKey: EnvironmentKey {
    static let defaultValue: CCMotionSettings? = nil
}

extension EnvironmentValues {
    /// The settings the motion helper follows here, as the renderer and the tests set them.
    /// Nil, the default, follows SwiftUI's own accessibilityReduceMotion: see `ccMotion`.
    public var ccMotionSettings: CCMotionSettings? {
        get { self[CCMotionSettingsKey.self] }
        set { self[CCMotionSettingsKey.self] = newValue }
    }

    /// The settings to hand the motion helper here: those set as `ccMotionSettings`, or else
    /// SwiftUI's accessibilityReduceMotion, which can only be read.
    public var ccMotion: CCMotionSettings {
        ccMotionSettings ?? CCMotionSettings(reduceMotion: accessibilityReduceMotion)
    }
}

/// A motion as the tokens give it: a cubic-bezier curve over a duration.
public struct CCMotionSpec: Sendable, Hashable {
    public let curve: CCCubicBezier
    /// In seconds.
    public let duration: TimeInterval

    public init(curve: CCCubicBezier, duration: TimeInterval) {
        self.curve = curve
        self.duration = duration
    }

    /// The motion as a SwiftUI animation.
    public var animation: Animation {
        .timingCurve(curve.x1, curve.y1, curve.x2, curve.y2, duration: duration)
    }
}

extension CCMotion {
    /// The motion for a change: the easing token's curve over the duration token's time, or
    /// none, when Reduce Motion is on or the keyboard asked for the change.
    public static func spec(
        _ easing: CCEasingToken, _ duration: CCDurationToken, trigger: CCMotionTrigger, settings: CCMotionSettings
    ) -> CCMotionSpec? {
        if settings.reduceMotion || trigger == .keyboard { return nil }
        return CCMotionSpec(curve: easing.value.light, duration: .cc(duration))
    }

    /// `spec` as a SwiftUI animation: nil is no animation.
    public static func animation(
        _ easing: CCEasingToken, _ duration: CCDurationToken, trigger: CCMotionTrigger, settings: CCMotionSettings
    ) -> Animation? {
        spec(easing, duration, trigger: trigger, settings: settings)?.animation
    }

    /// The animation for a change that names no trigger: the trigger of `event`, the event
    /// AppKit is handling, so a change a key started happens at once.
    @MainActor static func animation(
        _ easing: CCEasingToken, _ duration: CCDurationToken, trigger: CCMotionTrigger?, event: NSEvent?,
        settings: CCMotionSettings
    ) -> Animation? {
        animation(easing, duration, trigger: trigger ?? CCMotionTrigger(event: event), settings: settings)
    }

    /// The transaction `perform` makes a change in. With no motion it also turns off the
    /// views' own animations (`.ccAnimation`), which would otherwise animate the change.
    public static func transaction(
        _ easing: CCEasingToken, _ duration: CCDurationToken, trigger: CCMotionTrigger, settings: CCMotionSettings
    ) -> Transaction {
        let motion = animation(easing, duration, trigger: trigger, settings: settings)
        var transaction = Transaction(animation: motion)
        transaction.disablesAnimations = motion == nil
        return transaction
    }

    /// Makes a change with the motion it should have. The trigger is the caller's to say:
    /// `.current` while handling the event that asked for the change, `.app` for a change
    /// the person did not ask for. The settings too: a view passes its `ccMotion`.
    @MainActor
    public static func perform<Result>(
        _ easing: CCEasingToken, _ duration: CCDurationToken, trigger: CCMotionTrigger, settings: CCMotionSettings,
        _ change: () throws -> Result
    ) rethrows -> Result {
        try withTransaction(transaction(easing, duration, trigger: trigger, settings: settings), change)
    }
}

extension CCMotion {
    /// Moves or resizes a window to `frame` with the motion it should have: AppKit's own
    /// animation of the frame, on the easing token's curve over the duration token's time, or
    /// at once, when Reduce Motion is on or the keyboard asked for the change. The Island grows
    /// and shrinks with it (CC-28).
    @MainActor
    public static func setFrame(
        _ frame: CGRect, of window: NSWindow, _ easing: CCEasingToken, _ duration: CCDurationToken, trigger: CCMotionTrigger,
        settings: CCMotionSettings
    ) {
        guard let motion = spec(easing, duration, trigger: trigger, settings: settings) else {
            window.setFrame(frame, display: true)
            return
        }
        let curve = motion.curve
        NSAnimationContext.runAnimationGroup { context in
            context.duration = motion.duration
            context.timingFunction = CAMediaTimingFunction(
                controlPoints: Float(curve.x1), Float(curve.y1), Float(curve.x2), Float(curve.y2))
            window.animator().setFrame(frame, display: true)
        }
    }
}

extension View {
    /// Animates the view when `value` changes, with the motion tokens' curve and duration; at
    /// once under Reduce Motion, when the keyboard asked for the change, or when the change
    /// was made by `perform` with no motion. Without a `trigger`, the event AppKit is
    /// handling as the view updates decides: right for a change made in that event's
    /// handler. A change made after an `await` goes through `perform` with its trigger.
    public func ccAnimation<Value: Equatable>(
        _ easing: CCEasingToken, _ duration: CCDurationToken, value: Value, trigger: CCMotionTrigger? = nil
    ) -> some View {
        modifier(CCAnimationModifier(easing: easing, duration: duration, value: value, trigger: trigger))
    }
}

private struct CCAnimationModifier<Value: Equatable>: ViewModifier {
    let easing: CCEasingToken
    let duration: CCDurationToken
    let value: Value
    let trigger: CCMotionTrigger?

    @Environment(\.ccMotion) private var settings

    func body(content: Content) -> some View {
        let motion = CCMotion.animation(easing, duration, trigger: trigger, event: NSApp?.currentEvent, settings: settings)
        return content.animation(motion, value: value)
    }
}
