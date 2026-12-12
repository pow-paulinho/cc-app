import AppKit
import CCDesign
import SwiftUI

/// The window a screen opens in: an AppKit window that shows the screen's SwiftUI view
/// through NSHostingView. The window controller opens screens in it, and RenderScreens
/// draws them in it, so a picture is the window a person sees.
@MainActor
public enum CCScreenWindow {
    /// A window for `screen`, titled, closable, miniaturizable and, unless the screen says
    /// otherwise, resizable, on the canvas colour, never smaller than the screen's minimum
    /// size. Its content is `contentSize`, or the minimum size, in points. Not yet on screen.
    ///
    /// With `keepsFrame`, the window keeps its size and place even where they run past the
    /// screen, which AppKit would otherwise shrink it to fit: RenderScreens draws 1440×960
    /// on whatever display the Mac has.
    public static func make<Content: View>(
        _ screen: CCScreen, contentSize: CGSize? = nil, keepsFrame: Bool = false, content: Content
    ) -> NSWindow {
        // AppKit expects its application before any window.
        _ = NSApplication.shared
        let size = contentSize ?? screen.minimumSize
        let frame = CGRect(origin: .zero, size: size)
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if screen.isResizable { style.insert(.resizable) }
        let window: NSWindow =
            keepsFrame
            ? CCFixedFrameWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
            : NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        window.title = screen.title
        window.identifier = NSUserInterfaceItemIdentifier(screen.id)
        // The controller keeps each window while it is open, and lets it go once it closes.
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.backgroundColor = CCNSColor.canvas
        // The screen fills whatever size the window has, down to its minimum. The hosting
        // view holds the window to its content's minimum size, which is the screen's, and
        // to no ideal size: the window's size is the screen's to set. Once the window is
        // laid out, its minimum content size is the hosting view's, whatever was set
        // before: with no minimum in the hosting view, it was zero.
        let minimum = screen.minimumSize
        let host = NSHostingView(
            rootView: AnyView(
                content.frame(minWidth: minimum.width, maxWidth: .infinity, minHeight: minimum.height, maxHeight: .infinity)
            ))
        host.sizingOptions = [.minSize]
        window.contentView = host
        window.contentMinSize = minimum
        window.setContentSize(size)
        window.center()
        return window
    }
}

/// A window that keeps the frame it is given, past the screen's edges if need be.
final class CCFixedFrameWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
