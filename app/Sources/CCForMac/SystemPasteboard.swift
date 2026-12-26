import AppKit
import CCStudioModel

/// The Mac's general pasteboard, where a task's Copy prompt for Claude Code and Copy branch
/// put their text (CC-35), and a confirmation sheet's Copy a credential the board made
/// (CC-41): plain text, in place of what it held. Nothing else in the app writes to it, and
/// nothing reads it. It names CCStudioModel's Pasteboard in full: the macOS 27.3 SDK declares a
/// Pasteboard of its own (CC-43).
@MainActor
final class SystemPasteboard: CCStudioModel.Pasteboard {
    /// nspasteboard.org's marker of a secret: clipboard histories that honour it keep no copy.
    private static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// A credential the board made, marked as a secret (CC-41).
    func copySecret(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, Self.concealed], owner: nil)
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: Self.concealed)
    }
}
