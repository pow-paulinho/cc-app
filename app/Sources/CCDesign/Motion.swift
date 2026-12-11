import AppKit
import CCTokens
import SwiftUI

// The motion helper: the one place the app animates. Every animation takes its curve and
// its duration from the motion tokens, and there is none at all when Reduce Motion is on
// or when the keyboard asked for the change (ui-craft.md, Motion). tools/guards/no-raw-values
// fails on `.animation(` and `withAnimation` anywhere else in app/Sources.

/// What asked for a change.
public enum CCMotionTrigger: Sendable, Hashable {
    /// The pointer, or nothing the person did: the app changing on its own.
    case pointer
    /// A key: a shortcut, Tab, Return, the arrows. The change happens at once.
    case keyboard

    /// The trigger of an event: the keyboard for key events, the pointer for any other.
    @MainActor public init(event: NSEvent?) {
        switch event?.type {
        case .keyDown?, .keyUp?, .flagsChanged?:
            self = .keyboard
        default:
            self = .pointer
        }
    }

    /// The trigger of the event AppKit is handling now, as in a button's action.
    @MainActor public static var current: CCMotionTrigger {
        CCMotionTrigger(event: NSApp?.currentEvent)
    }
}

/// The settings motion follows. The app's views read them from the environment, where the
/// renderer and the tests set them; nothing in the helper reads the system on its own.
public struct CCMotionSettings: Sendable, Hashable {
    /// Reduce Motion: changes happen at once.
    public var reduceMotion: Bool

    public init(reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
    }

    /// What System Settings asks for (Accessibility, Display, Reduce motion).
    @MainActor public static var system: CCMotionSettings {
        CCMotionSettings(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
}

private struct CCMotionSettingsKey: EnvironmentKey {
    static let defaultValue: CCMotionSettings? = nil
}

extension EnvironmentValues {
    /// The settings the motion helper follows here. Nil, the default, follows SwiftUI's own
    /// accessibilityReduceMotion; the renderer and the tests set their own.
    public var ccMotionSettings: CCMotionSettings? {
        get { self[CCMotionSettingsKey.self] }
        set { self[CCMotionSettingsKey.self] = newValue }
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

    /// Makes a change with the motion it should have. The trigger defaults to the event
    /// AppKit is handling, and the settings to the system's.
    @MainActor
    public static func perform<Result>(
        _ easing: CCEasingToken, _ duration: CCDurationToken, trigger: CCMotionTrigger? = nil,
        settings: CCMotionSettings? = nil, _ change: () throws -> Result
    ) rethrows -> Result {
        let motion = animation(easing, duration, trigger: trigger ?? .current, settings: settings ?? .system)
        return try withAnimation(motion, change)
    }
}

extension View {
    /// Animates the view when `value` changes, with the motion tokens' curve and duration;
    /// at once under Reduce Motion, or when `trigger` is the keyboard.
    public func ccAnimation<Value: Equatable>(
        _ easing: CCEasingToken, _ duration: CCDurationToken, value: Value, trigger: CCMotionTrigger = .pointer
    ) -> some View {
        modifier(CCAnimationModifier(easing: easing, duration: duration, value: value, trigger: trigger))
    }
}

private struct CCAnimationModifier<Value: Equatable>: ViewModifier {
    let easing: CCEasingToken
    let duration: CCDurationToken
    let value: Value
    let trigger: CCMotionTrigger

    @Environment(\.ccMotionSettings) private var settings
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    func body(content: Content) -> some View {
        let followed = settings ?? CCMotionSettings(reduceMotion: systemReduceMotion)
        return content.animation(CCMotion.animation(easing, duration, trigger: trigger, settings: followed), value: value)
    }
}
