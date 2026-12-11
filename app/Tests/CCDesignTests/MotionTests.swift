import AppKit
@testable import CCDesign
import CCTokens
import SwiftUI
import Testing

/// The motion helper: no animation under Reduce Motion or from the keyboard, and the
/// tokens' curve and duration otherwise. On the main actor, where AppKit hands out events
/// and SwiftUI draws.
@MainActor @Suite struct MotionTests {
    let calm = CCMotionSettings(reduceMotion: false)
    let reduced = CCMotionSettings(reduceMotion: true)

    @Test func noAnimationUnderReduceMotion() {
        for easing in CCEasingToken.allCases {
            for duration in CCDurationToken.allCases {
                for trigger in [CCMotionTrigger.pointer, .keyboard] {
                    #expect(CCMotion.spec(easing, duration, trigger: trigger, settings: reduced) == nil)
                    #expect(CCMotion.animation(easing, duration, trigger: trigger, settings: reduced) == nil)
                }
            }
        }
    }

    @Test func noAnimationForWhatTheKeyboardAskedFor() {
        for easing in CCEasingToken.allCases {
            for duration in CCDurationToken.allCases {
                #expect(CCMotion.spec(easing, duration, trigger: .keyboard, settings: calm) == nil)
                #expect(CCMotion.animation(easing, duration, trigger: .keyboard, settings: calm) == nil)
            }
        }
    }

    @Test func otherwiseTheTokensCurveOverTheTokensDuration() throws {
        for easing in CCEasingToken.allCases {
            for duration in CCDurationToken.allCases {
                let spec = try #require(CCMotion.spec(easing, duration, trigger: .pointer, settings: calm))
                #expect(spec.curve == easing.value.light)
                #expect(spec.duration == duration.value.light)
                let curve = easing.value.light
                let expected = Animation.timingCurve(curve.x1, curve.y1, curve.x2, curve.y2, duration: duration.value.light)
                #expect(CCMotion.animation(easing, duration, trigger: .pointer, settings: calm) == expected)
            }
        }
        // ease-out is cubic-bezier(0.23, 1, 0.32, 1) and dur-fast 120 ms, as tokens.json has them.
        let fast = try #require(CCMotion.spec(.easeOut, .durFast, trigger: .pointer, settings: calm))
        #expect(fast == CCMotionSpec(curve: CCCubicBezier(x1: 0.23, y1: 1, x2: 0.32, y2: 1), duration: 0.12))
    }

    @Test func keyEventsAreTheKeyboardAndEverythingElseThePointer() throws {
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        #expect(CCMotionTrigger(event: key) == .keyboard)
        let click = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0))
        #expect(CCMotionTrigger(event: click) == .pointer)
        #expect(CCMotionTrigger(event: nil) == .app)
    }

    /// What the app does on its own animates, as the pointer's changes do.
    @Test func theAppsOwnChangesAnimate() {
        for easing in CCEasingToken.allCases {
            for duration in CCDurationToken.allCases {
                #expect(CCMotion.spec(easing, duration, trigger: .app, settings: calm) == CCMotion.spec(easing, duration, trigger: .pointer, settings: calm))
                #expect(CCMotion.spec(easing, duration, trigger: .app, settings: reduced) == nil)
            }
        }
    }

    /// `.ccAnimation` without a trigger follows the event AppKit is handling: a key gives no
    /// animation, anything else the token's. A trigger named wins.
    @Test func withNoTriggerTheEventBeingHandledDecides() throws {
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        let click = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0))
        let tokens = CCMotion.animation(.easeOut, .durFast, trigger: .pointer, settings: calm)
        #expect(tokens != nil)
        #expect(CCMotion.animation(.easeOut, .durFast, trigger: nil, event: key, settings: calm) == nil)
        #expect(CCMotion.animation(.easeOut, .durFast, trigger: nil, event: click, settings: calm) == tokens)
        #expect(CCMotion.animation(.easeOut, .durFast, trigger: nil, event: nil, settings: calm) == tokens)
        #expect(CCMotion.animation(.easeOut, .durFast, trigger: .pointer, event: key, settings: calm) == tokens)
        #expect(CCMotion.animation(.easeOut, .durFast, trigger: nil, event: click, settings: reduced) == nil)
    }

    @Test func reduceMotionIsASettingTestsAndTheRendererSet() {
        var environment = EnvironmentValues()
        #expect(environment.ccMotionSettings == nil)
        #expect(environment.ccMotion == CCMotionSettings(reduceMotion: environment.accessibilityReduceMotion))
        environment.ccMotionSettings = reduced
        #expect(environment.ccMotionSettings == reduced)
        #expect(environment.ccMotion == reduced)
        environment.ccMotionSettings = calm
        #expect(environment.ccMotion == calm)
    }

    @Test func viewsReadTheSettingFromTheEnvironment() {
        let seen = Seen()
        _ = Pixels(Probe(seen: seen).environment(\.ccMotionSettings, reduced), width: 1, height: 1)
        #expect(seen.settings == reduced)
        #expect(seen.motion == reduced)
    }

    /// `perform` makes the change in a transaction that has the token's animation, or none
    /// and the views' own animations turned off, so a `.ccAnimation` below cannot animate
    /// what the keyboard asked for, or anything under Reduce Motion.
    @Test func performsTransactionTurnsOffTheViewsAnimationsWhenThereIsNoMotion() {
        for trigger in [CCMotionTrigger.pointer, .keyboard, .app] {
            for settings in [calm, reduced] {
                let transaction = CCMotion.transaction(.easeOut, .durBase, trigger: trigger, settings: settings)
                let motion = CCMotion.animation(.easeOut, .durBase, trigger: trigger, settings: settings)
                #expect(transaction.animation == motion)
                #expect(transaction.disablesAnimations == (motion == nil))
                #expect((motion == nil) == (trigger == .keyboard || settings.reduceMotion))
            }
        }
    }

    @Test func performMakesTheChangeEitherWay() {
        var changes = 0
        CCMotion.perform(.easeOut, .durFast, trigger: .keyboard, settings: calm) { changes += 1 }
        CCMotion.perform(.easeOut, .durFast, trigger: .pointer, settings: reduced) { changes += 1 }
        let result = CCMotion.perform(.easeInOut, .durBase, trigger: .pointer, settings: calm) { () -> Int in
            changes += 1
            return changes
        }
        #expect(result == 3)
    }
}

/// What a view saw in its environment.
@MainActor private final class Seen {
    var settings: CCMotionSettings?
    var motion: CCMotionSettings?
}

private struct Probe: View {
    let seen: Seen
    @Environment(\.ccMotionSettings) private var settings
    @Environment(\.ccMotion) private var motion

    var body: some View {
        seen.settings = settings
        seen.motion = motion
        return Rectangle().frame(width: 1, height: 1)
    }
}
