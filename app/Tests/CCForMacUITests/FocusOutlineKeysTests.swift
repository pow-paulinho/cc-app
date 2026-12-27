import AppKit
import CCDesign
import CCForMacUI
import Testing

/// CC-76: the app's focus visibility hears what AppKit hands on in a window the controller
/// opens, the canary's, whose title field has focus as it opens: no outline then, none after
/// Return, round whatever has focus once Tab is pressed, round a text being edited alone after
/// a click, and round whatever has focus again at the next Tab. It reads where the outline
/// shows, not a picture of it. In ``WindowTests``, whose tests run one at a time.
extension WindowTests {
    @Test func theOutlineFollowsTheKeysAndTheClicksAppKitHandsOn() async throws {
        let visibility = CCFocusVisibility.shared
        let outline = CCFocusOutline.shared
        visibility.listen()
        defer { visibility.stopListening() }
        let controller = CCWindowController()
        let window = try #require(CCScreenRenderer.nested { controller.show(CCCanary.entry) })
        defer { CCScreenRenderer.nested { controller.closeAll() } }
        #expect(outline.showing == .nowhere, "the canary's window opened with the outline round \(outline.showing)")

        let keys = WindowKeys(window: window)
        let isKey = await keys.makeKey()
        try #require(isKey, "the canary's window never became key: \(keys.diagnosis)")
        #expect(outline.showing == .nowhere, "the window became key with the outline round \(outline.showing)")

        // Return presses the default button, and moves no focus.
        await keys.press(.return)
        #expect(outline.showing == .nowhere, "Return showed the outline round \(outline.showing): \(keys.diagnosis)")

        await keys.press(.tab)
        #expect(outline.showing == .everywhere, "Tab showed the outline round \(outline.showing): \(keys.diagnosis)")

        // The middle button, which no view of the canary's takes, in the page's left margin.
        await middleClick(in: window)
        let afterAClick = CCFocusRing.Showing(roundControls: false, roundText: true)
        #expect(outline.showing == afterAClick, "a click left the outline round \(outline.showing): \(keys.diagnosis)")

        await keys.press(.tab)
        #expect(outline.showing == .everywhere, "Tab after a click showed the outline round \(outline.showing)")
    }

    /// The middle mouse button going down and coming up in the page's left margin, 16 points in
    /// and halfway down, through this app's own queue and `NSApp.sendEvent`, as ``WindowKeys``
    /// hands on a key.
    private func middleClick(in window: NSWindow) async {
        let application = NSApplication.shared
        let place = CGPoint(x: 16, y: window.contentLayoutRect.midY)
        let events: [(type: NSEvent.EventType, mask: NSEvent.EventTypeMask)] = [
            (.otherMouseDown, .otherMouseDown), (.otherMouseUp, .otherMouseUp),
        ]
        for (type, mask) in events {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else {
                Issue.record("AppKit made no \(type) event")
                continue
            }
            application.postEvent(event, atStart: true)
            guard
                let taken = application.nextEvent(
                    matching: mask, until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true)
            else {
                Issue.record("the \(type) event did not come off the queue")
                continue
            }
            CCScreenRenderer.nested { application.sendEvent(taken) }
        }
        await CCScreenRenderer.settle(for: .milliseconds(300))
    }
}
