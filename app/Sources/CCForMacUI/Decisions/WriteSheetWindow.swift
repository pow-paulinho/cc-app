import AppKit
import CCDesign
import CCStudioModel
import SwiftUI

/// The confirmation sheet's window (CC-29): an AppKit sheet over the Studio's window, or a
/// window of its own, centred, should the Studio have none open. It has no close button:
/// Cancel, Escape and, once the decision ended, Close go through the confirmation, and the
/// app takes the sheet down when the confirmation says it closed. One at a time: a second
/// takes the first down, which the desk never asks for.
@MainActor
public final class CCWriteSheet {
    /// The window the sheet hangs from: the Studio's, while it is open.
    private let anchor: @MainActor () -> NSWindow?
    private var window: NSWindow?

    public init(over anchor: @escaping @MainActor () -> NSWindow?) {
        self.anchor = anchor
    }

    /// The sheet, while it is up.
    public var isShown: Bool {
        window != nil
    }

    /// Shows the sheet of `model` over the Studio.
    public func present(_ model: any WriteConfirmationViewModel) {
        dismiss()
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: CCWriteSheetPage.size), styleMask: [.titled], backing: .buffered,
            defer: false)
        // A sheet draws no title: VoiceOver and the Window menu read it.
        window.title = CCWriteSheetPage.screen.title
        window.identifier = NSUserInterfaceItemIdentifier(CCWriteSheetPage.screen.id)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.backgroundColor = CCNSColor.bgSolid
        // A sheet that opens shows no focus outline until a key moves its focus (CC-76).
        CCFocusVisibility.shared.windowOpened()
        window.contentView = NSHostingView(rootView: CCWriteSheetView(model: model))
        self.window = window
        if let parent = anchor() {
            parent.beginSheet(window)
        } else {
            window.center()
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Takes the sheet down, if it is up.
    public func dismiss() {
        guard let window else { return }
        self.window = nil
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.orderOut(nil)
        }
    }
}
