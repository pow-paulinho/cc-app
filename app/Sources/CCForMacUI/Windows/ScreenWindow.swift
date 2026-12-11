import AppKit
import CCDesign
import SwiftUI

/// The window a screen opens in: an AppKit window that shows the screen's SwiftUI view
/// through NSHostingView. The window controller opens screens in it, and RenderScreens
/// draws them in it, so a picture is the window a person sees.
@MainActor
public enum CCScreenWindow {
    /// A window for `screen`, titled, closable, miniaturizable and resizable, on the canvas
    /// colour, never smaller than the screen's minimum size. Its content is `contentSize`,
    /// or the minimum size, in points. Not yet on screen.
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
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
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
        let host = NSHostingView(rootView: content)
        // The window's size is the screen's to set, not the view's ideal size: the screen
        // fills whatever size the window has, down to its minimum.
        host.sizingOptions = []
        window.contentView = host
        window.contentMinSize = screen.minimumSize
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
