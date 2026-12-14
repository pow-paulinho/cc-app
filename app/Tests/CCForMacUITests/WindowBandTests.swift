import AppKit
import CCDesign
import CCForMacUI
import Testing

/// Every window without a title bar of its own (CC-16): the canvas to its top edge, the
/// system's three buttons in the band there, the title kept for the Window menu, Mission
/// Control and VoiceOver, and a press in the band still moves the window. In
/// ``WindowTests``, whose tests run one at a time: they share the application and its key
/// window.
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

    /// A press in the band moves the window as a press in a title bar does: in the window
    /// server, not in this process. On CI's runner, a drag posted on the app's own queue, as
    /// ``WindowKeys`` posts keys, reached the view in the band and moved nothing, so this test
    /// checks what decides that the band drags: the window can move, and a press in the band,
    /// clear of the buttons, goes to a view that lets it move the window, never to SwiftUI's
    /// hosting view, which takes every press for itself. The owner drags a window by hand.
    @Test func aPressInTheBandAtTheTopOfEveryWindowCanMoveIt() async throws {
        for entry in CCCatalog.entries {
            let screen = entry.screen
            let name = screen.id
            let state = try #require(entry.states.first, "\(name) has no state")
            let window = CCScreenWindow.make(screen, content: state.view())
            defer { CCScreenRenderer.nested { window.close() } }
            CCScreenRenderer.nested { window.orderFrontRegardless() }
            await CCScreenRenderer.settle(for: .milliseconds(200))

            #expect(window.isMovable, "\(name)")
            #expect(!window.isMovableByWindowBackground, "\(name)")
            let band = CCScreenWindow.band(of: window)
            let screenView = try #require(CCScreenWindow.screenView(of: window), "\(name): no hosting view")
            let buttons = CCScreenWindow.buttonFrames(of: window)
            let clear = (buttons.map(\.maxX).max() ?? 0) + CCSpace.space4
            // Beside the buttons, in the middle and near the right edge, halfway down the band.
            let across = [clear, window.frame.width / 2, window.frame.width - CCSpace.space4]
            for x in across {
                let point = CGPoint(x: x, y: window.frame.height - band / 2)
                let hit = window.contentView?.superview?.hitTest(point)
                let hitName = hit.map { String(describing: type(of: $0)) } ?? "nothing"
                note("\(name): the band at \(point) hits \(hitName), which can move the window: \(hit?.mouseDownCanMoveWindow ?? false)")
                #expect(hit != nil && hit?.isDescendant(of: screenView) == false, "\(name): the band at \(point) hits \(hitName)")
                #expect(hit?.mouseDownCanMoveWindow == true, "\(name): the band at \(point) hits \(hitName), which keeps the window still")
            }
            // Below the band, the screen's own view takes the press.
            let below = CGPoint(x: window.frame.width / 2, y: window.frame.height - band - CCSpace.space4)
            let inside = window.contentView?.superview?.hitTest(below)
            #expect(inside?.isDescendant(of: screenView) == true, "\(name): below the band, \(below) hits \(String(describing: inside))")
        }
    }
}

/// A line in the test log, for a run that needs reading.
private func note(_ line: String) {
    FileHandle.standardError.write(Data("WindowBandTests: \(line)\n".utf8))
}
