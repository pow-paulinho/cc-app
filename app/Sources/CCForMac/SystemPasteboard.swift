import AppKit
import CCStudioModel

/// The Mac's general pasteboard, where a task's Copy prompt for Claude Code and Copy branch
/// put their text (CC-35): plain text, in place of what it held. Nothing else in the app
/// writes to it, and nothing reads it.
@MainActor
final class SystemPasteboard: Pasteboard {
    func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
