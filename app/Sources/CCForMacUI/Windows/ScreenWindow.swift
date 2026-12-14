import AppKit
import CCDesign
import SwiftUI

/// The window a screen opens in: an AppKit window that shows the screen's SwiftUI view
/// through NSHostingView. The window controller opens screens in it, and RenderScreens
/// draws them in it, so a picture is the window a person sees.
///
/// It has no title bar of its own (CC-16). The canvas runs to the window's top edge, and
/// the window's three buttons sit inside it, in a band as tall as the title bar was: the
/// system's own buttons, in AppKit's own title bar, made transparent, with the title kept
/// but not drawn, so that the Window menu, Mission Control and VoiceOver still name the
/// window. The screen's view lies below the band, in the window's content layout guide, so
/// nothing is drawn under the buttons, and keeps the whole of its size there. The band
/// itself is a plain view of AppKit's, which lets a press there move the window, as a title
/// bar does.
@MainActor
public enum CCScreenWindow {
    /// A window for `screen`, titled, closable, miniaturizable and, unless the screen says
    /// otherwise, resizable, on the canvas colour, with the band at its top. Below the band,
    /// the screen has `contentSize`, or its minimum size, in points, and never less than
    /// its minimum: the window is the band taller, as it was the title bar taller. Not yet
    /// on screen.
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
        // The content view fills the whole window, under the title bar too.
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        if screen.isResizable { style.insert(.resizable) }
        let window: NSWindow =
            keepsFrame
            ? CCFixedFrameWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
            : NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
        window.title = screen.title
        // The title bar draws nothing of its own: no title, no ground and no line under it.
        // The window keeps its title, which the Window menu, Mission Control and VoiceOver read.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.identifier = NSUserInterfaceItemIdentifier(screen.id)
        // The controller keeps each window while it is open, and lets it go once it closes.
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.backgroundColor = CCNSColor.canvas
        let band = Self.band(of: window)

        // The content view is a plain view, which draws nothing, so the band shows the
        // window's canvas, and which lets a press in the band move the window, as a title
        // bar does. SwiftUI's hosting view takes a press for itself wherever it lies, the band
        // included: laid under the band, it kept the window from being dragged there.
        let container = NSView(frame: CGRect(origin: .zero, size: CGSize(width: size.width, height: size.height + band)))
        window.contentView = container
        // The screen fills whatever size the window has below the band, down to its minimum.
        // The hosting view holds the window to its content's minimum size, which is the
        // screen's, and to no ideal size: the window's size is the screen's to set. Once the
        // window is laid out, its minimum content size is what the hosting view's minimum
        // and the band make, whatever was set before. Laid out in the content layout guide,
        // the hosting view is never under the title bar, so SwiftUI finds no safe area to
        // keep clear on any macOS, and the guide follows the band as AppKit lays it out, as
        // it does in and out of full screen.
        let minimum = screen.minimumSize
        let host = NSHostingView(
            rootView: AnyView(
                content.frame(minWidth: minimum.width, maxWidth: .infinity, minHeight: minimum.height, maxHeight: .infinity)
            ))
        host.sizingOptions = [.minSize]
        // At the screen's size from the start, below the band, as it was when it was the
        // content view: the constraints keep it there, and a table lays its columns out at
        // the width it has first.
        host.frame = CGRect(origin: .zero, size: size)
        host.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(host)
        if let guide = window.contentLayoutGuide as? NSLayoutGuide {
            NSLayoutConstraint.activate([
                host.topAnchor.constraint(equalTo: guide.topAnchor),
                host.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
                host.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            ])
        } else {
            NSLayoutConstraint.activate([
                host.topAnchor.constraint(equalTo: container.topAnchor, constant: band),
                host.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        }
        // The hosting view takes the keys when the window first opens, as it did when it was
        // the content view: the plain view around it never does, and the window would keep
        // them, so that SwiftUI would focus nothing and Tab would go nowhere.
        window.initialFirstResponder = host
        window.contentMinSize = CGSize(width: minimum.width, height: minimum.height + band)
        window.setContentSize(CGSize(width: size.width, height: size.height + band))
        window.center()
        return window
    }

    /// The height of the band at the window's top, in points: what the title bar and the
    /// window's buttons take of it, as AppKit lays it out, and none in full screen, where
    /// the title bar is not in the window.
    public static func band(of window: NSWindow) -> CGFloat {
        // The content's layout rect is the window less its title bar, in window coordinates,
        // whose origin is the window's bottom left corner.
        max(0, window.frame.height - window.contentLayoutRect.maxY)
    }

    /// Where the window's three buttons, close, minimize and zoom, lie, in points from the
    /// window's top left corner.
    public static func buttonFrames(of window: NSWindow) -> [CGRect] {
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        return kinds.compactMap { window.standardWindowButton($0) }.map { button in
            let frame = button.convert(button.bounds, to: nil)
            return CGRect(x: frame.minX, y: window.frame.height - frame.maxY, width: frame.width, height: frame.height)
        }
    }

    /// The hosting view that shows the screen's SwiftUI view, below the band.
    public static func screenView(of window: NSWindow) -> NSView? {
        window.contentView?.subviews.first { $0 is NSHostingView<AnyView> }
    }
}

/// A window that keeps the frame it is given, past the screen's edges if need be.
final class CCFixedFrameWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
