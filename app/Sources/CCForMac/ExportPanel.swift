import AppKit
import CCForMacUI
import CCPairing
import UniformTypeIdentifiers

/// Export's save panel (CC-36): the person chooses where the board's export goes, and it is
/// written there and nowhere else, the one file the app writes with what it read from a board,
/// as the owner chose (2026-12-25). The core writes nothing: it hands the export over in
/// parts, which ``BoardExporter`` joins in memory. The panel suggests the board's own file
/// name, `cc-app-board.md`.
@MainActor
enum ExportPanel {
    /// Asks where to save `export`, over `window` while it is open, and writes it there.
    static func save(_ export: BoardExporter.Export, over window: NSWindow?) async -> BoardExporter.Saved {
        let panel = NSSavePanel()
        panel.title = "Export"
        panel.message = "Every task, its history and the files it touched, as one Markdown file."
        panel.prompt = "Save"
        panel.nameFieldStringValue = export.filename
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let response: NSApplication.ModalResponse
        if let window {
            response = await panel.beginSheetModal(for: window)
        } else {
            // The app comes forward first, so that the panel takes the keyboard.
            CCWindowController.bringForward(NSApplication.shared)
            response = panel.runModal()
        }
        guard response == .OK, let url = panel.url else { return .canceled }
        do {
            try export.data.write(to: url, options: .atomic)
            return .saved(url.lastPathComponent)
        } catch {
            return .failed("CC could not write \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}

