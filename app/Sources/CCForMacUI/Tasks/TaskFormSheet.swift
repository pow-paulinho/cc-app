import AppKit
import CCDesign
import CCStudioModel
import SwiftUI

/// A form's window (CC-38): an AppKit sheet over the Studio's window, or a window of its own,
/// centred, should the Studio have none open. It has no close button: Cancel and Escape go
/// through the form, and the app takes the sheet down when the form says it closed. The
/// confirmation sheet of its write hangs from it, so the form stays under the sheet and
/// learns how the write ended. One at a time: a second takes the first down, which the
/// desk never asks for.
@MainActor
public final class CCTaskFormSheet {
    /// The window the sheet hangs from: the Studio's, while it is open.
    private let anchor: @MainActor () -> NSWindow?
    /// The form's window, while it is up: the confirmation sheet hangs from it.
    public private(set) var window: NSWindow?
    /// The form the window shows.
    private weak var presented: AnyObject?

    public init(over anchor: @escaping @MainActor () -> NSWindow?) {
        self.anchor = anchor
    }

    /// Shows the form of `model` over the Studio, or brings it forward when it is up.
    public func present(_ model: any TaskFormViewModel) {
        if window != nil, presented === model {
            bringForward()
            return
        }
        dismiss()
        presented = model
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: CCTaskFormPage.size), styleMask: [.titled], backing: .buffered, defer: false)
        // A sheet draws no title: VoiceOver and the Window menu read the form's own.
        window.title = model.screen.title
        window.identifier = NSUserInterfaceItemIdentifier(CCTaskFormPage.screen.id)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.backgroundColor = CCNSColor.bgSolid
        // A sheet that opens shows no focus outline until a key moves its focus (CC-76).
        CCFocusVisibility.shared.windowOpened()
        window.contentView = NSHostingView(rootView: CCTaskFormView(model: model))
        self.window = window
        if let parent = anchor() {
            parent.beginSheet(window)
        } else {
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Brings the form forward, if it is up.
    public func bringForward() {
        guard let window else { return }
        if window.sheetParent == nil { window.makeKeyAndOrderFront(nil) } else { window.sheetParent?.makeKeyAndOrderFront(nil) }
    }

    /// Takes the form down, if it is up.
    public func dismiss() {
        guard let window else { return }
        self.window = nil
        presented = nil
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.orderOut(nil)
        }
    }
}
