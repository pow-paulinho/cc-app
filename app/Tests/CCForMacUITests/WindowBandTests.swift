import AppKit
import CCForMacUI
import Testing

/// Every window without a title bar of its own (CC-16): the canvas to its top edge, the
/// system's three buttons in the band there, the title kept for the Window menu, Mission
/// Control and VoiceOver, and the band still drags the window. In ``WindowTests``, whose
/// tests run one at a time: they share the application and its key window.
extension WindowTests {
    @Test func everyCatalogScreenOpensWithTheCanvasToItsTopEdgeAndKeepsItsTitle() async throws {
        for entry in CCCatalog.entries {
            let screen = entry.screen
            let name = screen.id
            let state = try #require(entry.states.first, "\(name) has no state")
            let window = CCScreenWindow.make(screen, content: state.view())
            defer { CCScreenRenderer.nested { window.close() } }
            CCScreenRenderer.nested { window.orderFrontRegardless() }
            await CCScreenRenderer.settle(for: .milliseconds(200))

            // No title bar of its own: the content view runs under it, and it draws nothing.
            let style = window.styleMask
            #expect(style.contains(.fullSizeContentView), "\(name): \(style)")
            #expect(window.titlebarAppearsTransparent, "\(name)")
            #expect(window.titleVisibility == .hidden, "\(name)")
            // The title is kept, not drawn: the Window menu, Mission Control and VoiceOver read it.
            #expect(window.title == screen.title, "\(name): titled \(window.title)")
            #expect(!window.isExcludedFromWindowsMenu, "\(name)")
            #expect(window.accessibilityTitle() == screen.title, "\(name): \(String(describing: window.accessibilityTitle()))")
            // Still a window that closes, minimizes and, where the screen is, resizes, and moves.
            #expect(style.contains(.titled), "\(name): \(style)")
            #expect(style.contains(.closable), "\(name): \(style)")
            #expect(style.contains(.miniaturizable), "\(name): \(style)")
            #expect(style.contains(.resizable) == screen.isResizable, "\(name): \(style)")
            #expect(window.isMovable, "\(name)")

            // The canvas to the top edge, and the screen's whole size below the band.
            let band = CCScreenWindow.band(of: window)
            let layout = "frame \(window.frame), content view \(String(describing: window.contentView?.frame)), "
                + "layout rect \(window.contentLayoutRect), band \(band)"
            #expect(band > 0, "\(name): \(layout)")
            #expect(window.contentView?.frame.size == window.frame.size, "\(name): \(layout)")
            #expect(window.contentLayoutRect.size == screen.minimumSize, "\(name): \(layout)")
            // The screen's view lies below the band, and only there: nothing it draws is under
            // the buttons.
            let screenView = try #require(CCScreenWindow.screenView(of: window), "\(name): no hosting view")
            #expect(screenView.convert(screenView.bounds, to: nil) == window.contentLayoutRect, "\(name): \(screenView.frame), \(layout)")

            // The system's own three buttons, inside the band, inset from the window's corner.
            let buttons = CCScreenWindow.buttonFrames(of: window)
            #expect(buttons.count == 3, "\(name): \(buttons)")
            for frame in buttons {
                #expect(frame.minX > 0 && frame.minY > 0 && frame.maxY <= band, "\(name): a button at \(frame), \(layout)")
            }
            note("\(name): \(layout); buttons \(buttons.map { describe($0) }.joined(separator: ", "))")
        }
    }

    @Test func theWindowDragsByTheBandAtItsTop() async throws {
        let controller = CCWindowController()
        let window = try #require(CCScreenRenderer.nested { controller.show(CCStudioPage.entry, state: "counts") })
        defer { CCScreenRenderer.nested { controller.closeAll() } }
        let keys = WindowKeys(window: window)
        let isKey = await keys.makeKey()
        try #require(isKey, "the Studio's window never became key: \(keys.diagnosis)")
        await CCScreenRenderer.settle(for: .milliseconds(300))

        // Points in the band, clear of the buttons, over the sidebar and over the room: a
        // press there goes to a view that lets it move the window, never to SwiftUI's
        // hosting view, which takes every press for itself.
        let band = CCScreenWindow.band(of: window)
        let screenView = try #require(CCScreenWindow.screenView(of: window))
        #expect(window.isMovable)
        let across: [CGFloat] = [150, window.frame.width * 3 / 4]
        let points = across.map { CGPoint(x: $0, y: window.frame.height - band / 2) }
        var hitName = "nothing"
        for point in points {
            let hit = window.contentView?.superview?.hitTest(point)
            hitName = hit.map { String(describing: type(of: $0)) } ?? "nothing"
            note("the band at \(point) hits \(hitName), which can move the window: \(hit?.mouseDownCanMoveWindow ?? false)")
            #expect(hit != nil && hit?.isDescendant(of: screenView) == false, "the band at \(point) hits \(hitName)")
            #expect(hit?.mouseDownCanMoveWindow == true, "the band at \(point) hits \(hitName), which keeps the window still")
        }
        let start = points[1]

        let before = window.frame
        let offset = CGVector(dx: 40, dy: -30)
        let said = await WindowMouse(window: window).drag(from: start, by: offset)
        await CCScreenRenderer.settle(for: .milliseconds(400))
        let after = window.frame
        note("dragged from \(start) by \(offset): \(said); frame \(before) to \(after)")
        #expect(after.size == before.size)
        #expect(
            after.origin == CGPoint(x: before.minX + offset.dx, y: before.minY + offset.dy),
            "the window did not move with the drag in its band: \(before) to \(after); \(said); the band hits \(hitName)")
    }
}

/// Presses the mouse in a window of this process, as AppKit delivers a press a person makes:
/// each event goes on this app's own queue and comes off it before `NSApp.sendEvent` hands it
/// on, as ``WindowKeys`` does with keys. It reaches only this process's own windows.
@MainActor
struct WindowMouse {
    let window: NSWindow

    /// Presses the left button at `start`, in the window's coordinates, moves the pointer by
    /// `offset` in `steps`, and lets go. Every event is on the queue, in order, before the
    /// press is handed on, so that a loop AppKit runs while it handles the press, as a title
    /// bar's drag does, finds the moves and the release there. Whatever it leaves on the
    /// queue is handed on after, in order. Says what happened, for the test's log.
    func drag(from start: CGPoint, by offset: CGVector, steps: Int = 8) async -> String {
        let application = NSApplication.shared
        let number = window.windowNumber
        func event(_ type: NSEvent.EventType, at point: CGPoint) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        }
        let end = CGPoint(x: start.x + offset.dx, y: start.y + offset.dy)
        var events = [event(.leftMouseDown, at: start)]
        for step in 1...steps {
            let share = CGFloat(step) / CGFloat(steps)
            events.append(event(.leftMouseDragged, at: CGPoint(x: start.x + offset.dx * share, y: start.y + offset.dy * share)))
        }
        events.append(event(.leftMouseUp, at: end))
        let made = events.compactMap { $0 }
        guard made.count == events.count else { return "AppKit made \(made.count) of \(events.count) mouse events" }

        let moves = Count()
        let center = NotificationCenter.default
        // Posted on the main thread. No queue, so each runs before the call that posted it returns.
        let watching = [NSWindow.willMoveNotification, NSWindow.didMoveNotification].map { name in
            center.addObserver(forName: name, object: window, queue: nil) { _ in
                MainActor.assumeIsolated { moves.value += 1 }
            }
        }
        defer {
            for observer in watching {
                center.removeObserver(observer)
            }
        }

        for posted in made {
            application.postEvent(posted, atStart: false)
        }
        guard
            let press = application.nextEvent(
                matching: .leftMouseDown, until: Date(timeIntervalSinceNow: 1), inMode: .default, dequeue: true)
        else { return "the press did not come off the queue" }
        CCScreenRenderer.nested { application.sendEvent(press) }
        var after = 0
        while let next = application.nextEvent(
            matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.2), inMode: .default, dequeue: true)
        {
            after += 1
            CCScreenRenderer.nested { application.sendEvent(next) }
            if next.type == .leftMouseUp { break }
        }
        await CCScreenRenderer.settle(for: .milliseconds(200))
        return "\(made.count - 1 - after) of \(made.count - 1) moves and the release taken while the press was handed on, "
            + "\(after) after; window move notices: \(moves.value)"
    }
}

/// A count kept on the main actor.
@MainActor
private final class Count {
    var value = 0
}

/// A line in the test log, for a run that needs reading.
private func note(_ line: String) {
    FileHandle.standardError.write(Data("WindowBandTests: \(line)\n".utf8))
}
