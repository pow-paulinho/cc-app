import AppKit
import CCDesign
import CCTokens
import SwiftUI

/// Opens a screen's window the way the app does, in an AppKit window through NSHostingView,
/// and draws it into pixels with cacheDisplay. Never ImageRenderer, which lays a view out on
/// its own and draws no AppKit control the way a window does. RenderScreens takes its
/// pictures from the live windows instead, on a display of its own at 2x: cacheDisplay
/// leaves out the focus ring, scroll bars that are always shown and SwiftUI's blur.
@MainActor
public enum CCScreenRenderer {
    /// Opens a screen's window for a picture: the screen `size` points below the window's
    /// band, in `theme`, with no motion, at the top left of `display`, or where AppKit puts it
    /// without one, in front of every other window and made key. A field shows its focus only
    /// in the key window of the active app, which a caller makes this one if it can. The
    /// window keeps its size on any display. Close it when done.
    public static func window<Content: View>(
        _ screen: CCScreen, theme: CCTheme, size: CGSize, on display: NSScreen? = nil, content: Content
    ) -> NSWindow {
        let view = content.environment(\.ccMotionSettings, CCMotionSettings(reduceMotion: true))
        let window = CCScreenWindow.make(screen, contentSize: size, keepsFrame: true, content: view)
        window.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
        if let display {
            let visible = display.visibleFrame
            window.setFrameTopLeftPoint(CGPoint(x: visible.minX, y: visible.maxY))
        }
        nested {
            window.orderFrontRegardless()
            window.makeKey()
        }
        return window
    }

    /// Runs `body` in an activation of the main run loop of its own, nested in whatever runs
    /// now, and gives back what it returns.
    ///
    /// A stop of the main run loop ends its innermost activation. AppKit may stop the loop
    /// while it brings the app forward or hands on an event. Called from code the loop runs
    /// directly, as the main actor's code is, such a stop ends that loop's activation, and
    /// where that is the async `main`'s, as in a test process, the process exits with status
    /// 0. Inside an activation of its own, the stop ends that one, which ends with `body`
    /// anyway. Run each call that may stop the loop this way: activating the app, ordering a
    /// window front, making it key, and sending it an event. A stop that comes later, from a
    /// block on the main queue, is not caught here: the window tests keep the loop under
    /// activations of their own for that.
    @discardableResult
    public static func nested<Value>(_ body: @escaping @MainActor () -> Value) -> Value {
        let run = NestedRun(body)
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            MainActor.assumeIsolated {
                run.value = run.body()
                run.isDone = true
            }
        }
        // The block runs as the activation starts, unless the mode was stopped first, which
        // ends the activation at once: then the next one runs it.
        while !run.isDone {
            _ = CFRunLoopRunInMode(.defaultMode, 0, true)
        }
        return run.value!
    }

    /// Lets AppKit and SwiftUI catch up for a while: AppKit's events are handed on, each in
    /// an activation of its own, the run loop runs, where SwiftUI lays out and draws, and the
    /// main actor runs what waits for it.
    public static func settle(for duration: Duration) async {
        let application = NSApplication.shared
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: duration)
        while clock.now < end {
            if let event = application.nextEvent(
                matching: .any, until: Date(timeIntervalSinceNow: 0.01), inMode: .default, dequeue: true)
            {
                nested { application.sendEvent(event) }
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Draws a window's screen, below its band, into a picture with cacheDisplay, at
    /// ``CCPicture/scale`` pixels a point, in sRGB: without the band, whose buttons are
    /// AppKit's title bar's, which the content view does not hold. Fails when the screen is
    /// not `size` points, and when the window does not draw at that scale itself: on a 1x
    /// display, cacheDisplay would put SwiftUI's text into the picture at 1x, doubled.
    public static func draw(_ window: NSWindow, size: CGSize) throws -> CCPicture {
        guard let view = window.contentView else { throw CCPictureError("the window has no content view") }
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        // The content view runs under the band: the screen is its part below it, in the view's
        // own coordinates, flipped or not.
        let screen = view.convert(window.contentLayoutRect, from: nil)
        guard screen.size == size else {
            throw CCPictureError(
                "the content below the band is \(screen.width)x\(screen.height) points, not \(size.width)x\(size.height)")
        }
        let scale = CCPicture.scale
        guard window.backingScaleFactor == CGFloat(scale) else {
            throw CCPictureError(
                "the window draws at \(window.backingScaleFactor)x, on \(window.screen?.localizedName ?? "no display"), not \(scale)x")
        }
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0),
            // Tagged sRGB before anything is drawn, so the tokens' sRGB colours go in as they are.
            let rep = bitmap.retagging(with: .sRGB)
        else { throw CCPictureError("AppKit could not make a bitmap of \(size.width)x\(size.height) points") }
        // Points, so the bitmap holds `scale` pixels for each.
        rep.size = size
        view.cacheDisplay(in: screen, to: rep)
        guard let image = rep.cgImage else { throw CCPictureError("the bitmap holds no image") }
        return CCPicture(image: image, points: size)
    }
}

/// What ``CCScreenRenderer/nested(_:)`` runs, and what it gives back. Touched on the main
/// thread only: by the block the main run loop runs, and by the caller around it.
private final class NestedRun<Value>: @unchecked Sendable {
    let body: @MainActor () -> Value
    var value: Value?
    var isDone = false

    init(_ body: @escaping @MainActor () -> Value) {
        self.body = body
    }
}
