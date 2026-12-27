import AppKit
import CCForMacUI
import CCStudioModel

/// The sessions page's open panel (CC-57): the person chooses a board's checkout on this Mac, a
/// folder, or the claude or the cycle the app names, a file, in the words
/// ``SessionsPresenter/panel(_:mac:)`` gives. It answers the absolute path chosen and reads
/// nothing of it: the core checks a checkout, and a stat a program. A link is kept as chosen, as
/// Claude Code's installer makes `~/.local/bin/claude` one.
@MainActor
enum OpenPanel {
    /// Asks for the choice, over `window` while it is open, and answers the path chosen, or nil
    /// when the person canceled.
    static func choose(_ words: SessionsPresenter.Panel, over window: NSWindow?) async -> String? {
        let panel = NSOpenPanel()
        panel.title = words.title
        panel.message = words.message
        panel.prompt = words.prompt
        panel.canChooseDirectories = words.choosesFolder
        panel.canChooseFiles = !words.choosesFolder
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.resolvesAliases = false
        panel.showsHiddenFiles = words.showsHidden
        if let folder = words.opensIn {
            panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        }
        let response: NSApplication.ModalResponse
        if let window {
            response = await panel.beginSheetModal(for: window)
        } else {
            // The app comes forward first, so that the panel takes the keyboard.
            CCWindowController.bringForward(NSApplication.shared)
            response = panel.runModal()
        }
        guard response == .OK, let url = panel.url else { return nil }
        return url.path
    }
}
