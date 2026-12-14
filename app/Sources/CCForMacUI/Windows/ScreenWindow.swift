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
/// window. The band still drags the window and zooms it on a double-click, as the Mac's
/// setting says. The screen's view starts below the band, so nothing is drawn under the
/// buttons, and keeps the whole of its size there.
@MainActor
public enum CCScreenWindow {
    /// TRIAL, to compare pictures: windows made from now on have an empty unified toolbar.
    public static var trialToolbar = false

    /// A window for `screen`, titled, closable, miniaturizable and, unless the screen says
    /// otherwise, resizable, on the canvas colour, with the band at its top. Below the band,
    /// the screen has `contentSize`, or its minimum size, in points, and never less than
    /// its minimum: the window is the band taller. Not yet on screen.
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
        if trialToolbar {
            // TRIAL, to compare pictures: an empty toolbar of the system's unified style,
            // which insets the buttons further, in a taller band.
            window.toolbar = NSToolbar(identifier: "CCScreenWindow.trial")
            window.toolbarStyle = .unified
            window.layoutIfNeeded()
        }
        window.identifier = NSUserInterfaceItemIdentifier(screen.id)
        // The controller keeps each window while it is open, and lets it go once it closes.
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.backgroundColor = CCNSColor.canvas
        // The screen fills whatever size the window has below the band, down to its minimum.
        // The hosting view holds the window to its content's minimum size, which is the
        // screen's and the band's, and to no ideal size: the window's size is the screen's to
        // set. Once the window is laid out, its minimum content size is the hosting view's,
        // whatever was set before: with no minimum in the hosting view, it was zero.
        let band = CCWindowBand(window)
        let minimum = screen.minimumSize
        let host = NSHostingView(rootView: AnyView(CCBandedScreen(band: band, minimum: minimum, content: content)))
        host.sizingOptions = [.minSize]
        window.contentView = host
        window.contentMinSize = CGSize(width: minimum.width, height: minimum.height + band.height)
        window.setContentSize(CGSize(width: size.width, height: size.height + band.height))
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
}

/// The band at a window's top, where its buttons sit: its height, as AppKit has it, and
/// again whenever AppKit lays the title bar out anew, as it does in and out of full screen.
@MainActor
final class CCWindowBand: ObservableObject {
    @Published private(set) var height: CGFloat
    private var observation: NSKeyValueObservation?

    init(_ window: NSWindow) {
        height = CCScreenWindow.band(of: window)
        observation = window.observe(\.contentLayoutRect, options: [.new]) { [weak self] window, _ in
            MainActor.assumeIsolated {
                self?.update(CCScreenWindow.band(of: window))
            }
        }
    }

    private func update(_ height: CGFloat) {
        if height != self.height { self.height = height }
    }
}

/// A screen in its window: the canvas over the whole window, and the screen's view below
/// the band, at least its minimum size. SwiftUI lays it out over the whole window, title bar
/// included, on every macOS: the band, read from the window, is the one inset it gets.
struct CCBandedScreen<Content: View>: View {
    @ObservedObject var band: CCWindowBand
    let minimum: CGSize
    let content: Content

    var body: some View {
        content
            .frame(minWidth: minimum.width, maxWidth: .infinity, minHeight: minimum.height, maxHeight: .infinity)
            .padding(.top, band.height)
            .background(CCColor.canvas)
            .ignoresSafeArea()
    }
}

/// A window that keeps the frame it is given, past the screen's edges if need be.
final class CCFixedFrameWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
