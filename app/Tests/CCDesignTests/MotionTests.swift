import AppKit
import CCDesign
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
        #expect(CCMotionTrigger(event: nil) == .pointer)
    }

    @Test func reduceMotionIsASettingTestsAndTheRendererSet() {
        var environment = EnvironmentValues()
        #expect(environment.ccMotionSettings == nil)
        environment.ccMotionSettings = reduced
        #expect(environment.ccMotionSettings == reduced)
    }

    @Test func viewsReadTheSettingFromTheEnvironment() {
        let seen = Seen()
        _ = Pixels(Probe(seen: seen).environment(\.ccMotionSettings, reduced), width: 1, height: 1)
        #expect(seen.settings == reduced)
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
}

private struct Probe: View {
    let seen: Seen
    @Environment(\.ccMotionSettings) private var settings

    var body: some View {
        seen.settings = settings
        return Rectangle().frame(width: 1, height: 1)
    }
}
