import AppKit
import CCDesign
import CCTokens
import SwiftUI

/// Draws a screen the way a window shows it: in an AppKit window, through NSHostingView,
/// into pixels with cacheDisplay. Never ImageRenderer, which lays a view out on its own
/// and draws no AppKit control the way a window does.
@MainActor
public enum CCScreenRenderer {
    /// Opens a screen's window for a picture: its content `size` points, in `theme`, with no
    /// motion, in front of every other window and key, so a focused field shows its focus.
    /// The window keeps its size on any display. Close it when done.
    public static func window<Content: View>(
        _ screen: CCScreen, theme: CCTheme, size: CGSize, content: Content
    ) -> NSWindow {
        let view = content.environment(\.ccMotionSettings, CCMotionSettings(reduceMotion: true))
        let window = CCScreenWindow.make(screen, contentSize: size, keepsFrame: true, content: view)
        window.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)
        window.orderFrontRegardless()
        window.makeKey()
        return window
    }

    /// Lets AppKit and SwiftUI catch up for a while: AppKit's events are handed on, the run
    /// loop runs, where SwiftUI lays out and draws, and the main actor runs what waits for it.
    public static func settle(for duration: Duration) async {
        let application = NSApplication.shared
        let clock = ContinuousClock()
        let end = clock.now.advanced(by: duration)
        while clock.now < end {
            if let event = application.nextEvent(
                matching: .any, until: Date(timeIntervalSinceNow: 0.01), inMode: .default, dequeue: true)
            {
                application.sendEvent(event)
            }
            takeUpStop()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Takes up a stop of the main run loop that was meant for a loop of AppKit's own that
    /// has already returned, before the main actor hands the thread back to the loop below.
    /// Where that loop is the async `main`'s, as in a test run, its return ends the process
    /// with status 0, mid-run. True when there was one.
    @discardableResult
    public static func takeUpStop() -> Bool {
        guard CFRunLoopRunInMode(.defaultMode, 0, true) == .stopped else { return false }
        FileHandle.standardError.write(Data("CCScreenRenderer: took up a stop of the main run loop\n".utf8))
        return true
    }

    /// Draws a window's content into a picture, at ``CCPicture/scale`` pixels a point, in
    /// sRGB. Fails when the content is not `size` points.
    public static func draw(_ window: NSWindow, size: CGSize) throws -> CCPicture {
        guard let view = window.contentView else { throw CCPictureError("the window has no content view") }
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        guard view.bounds.size == size else {
            throw CCPictureError("the content is \(view.bounds.width)x\(view.bounds.height) points, not \(size.width)x\(size.height)")
        }
        let scale = CCPicture.scale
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
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let image = rep.cgImage else { throw CCPictureError("the bitmap holds no image") }
        return CCPicture(image: image, points: size)
    }

    /// Draws a state of a catalog entry, in a theme, at a size: opens its window, lets it
    /// settle, draws it and closes it.
    public static func render(
        _ entry: CCCatalogEntry, state: CCCatalogState, theme: CCTheme, size: CGSize,
        settle: Duration = .milliseconds(600)
    ) async throws -> CCPicture {
        let window = Self.window(entry.screen, theme: theme, size: size, content: state.view())
        defer { window.close() }
        await Self.settle(for: settle)
        return try draw(window, size: size)
    }
}
