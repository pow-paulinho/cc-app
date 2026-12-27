import AppKit
import CCDesign
import CCStudioModel
import SwiftUI

/// A plan's form or editor's window (CC-39): an AppKit sheet over the Studio's window, or a
/// window of its own, centred, should the Studio have none open. It has no close button:
/// Cancel and Escape go through the form, and the app takes the sheet down when the form says
/// it closed. The confirmation sheet of the write it proposes hangs over it, from ``window``.
@MainActor
public final class CCPlanSheet {
    private let anchor: @MainActor () -> NSWindow?
    /// The sheet's window, while it is up: the confirmation sheet hangs from it.
    public private(set) var window: NSWindow?

    public init(over anchor: @escaping @MainActor () -> NSWindow?) {
        self.anchor = anchor
    }

    /// Shows the sheet of `model` over the Studio.
    public func present(_ model: any PlanSheetViewModel) {
        dismiss()
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: CCPlanSheetPage.size), styleMask: [.titled], backing: .buffered, defer: false)
        // A sheet draws no title: VoiceOver and the Window menu read it.
        window.title = model.screen.title
        window.identifier = NSUserInterfaceItemIdentifier(CCPlanSheetPage.screen.id)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.backgroundColor = CCNSColor.bgSolid
        // A sheet that opens shows no focus outline until a key moves its focus (CC-76).
        CCFocusVisibility.shared.windowOpened()
        window.contentView = NSHostingView(rootView: CCPlanSheetView(model: model))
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
