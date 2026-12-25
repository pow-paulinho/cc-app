import CCBoardView
import Foundation

// What CC-36 adds to a board's room: the row that opens its GitHub page and proof queue,
// and Export, which saves the board's export to a file the person chooses, as the console's
// Board page does (pow/commitcycle apps/dashboard/src/views/Board.vue: "Export", busy
// "Exporting…", "Download every task, its history and the files it touched as one Markdown
// file").

/// A board's export, as its room's Export says it.
public enum BoardExportStatus: Equatable, Sendable {
    /// The core is reading it, or the save panel is open.
    case exporting
    /// It could not be read, or written: why, fit to show a person.
    case failed(String)
    /// It was written to a file of this name.
    case saved(String)
}

/// The room's Export button and its line.
public struct RoomExport: Equatable, Sendable {
    /// 'Export', or 'Exporting…' while it works.
    public let label: String
    /// What it does, for its help tag and VoiceOver.
    public let help: String
    public let voiceOver: String
    /// An export is under way: the button shows it is working, and pressing it asks for nothing more.
    public let isBusy: Bool
    /// The core runs and holds the board's key: there is something to export from.
    public let isEnabled: Bool
    /// What the last export came to: saved, or why it failed. Nil before one, and while one works.
    public let line: String?
    /// The line's colour: the danger tone for a failure.
    public let lineTone: StudioTone?
    /// What pressing it does.
    public let action: StudioAction
}

extension StudioPresenter {
    /// The board's GitHub page, from its room: 'GitHub', which opens what merged, what needs a
    /// person and the proof queue. Nil until the board has been read.
    public static func github(_ view: BoardView.Snapshot) -> LinkRow? {
        guard view.lastOkAt != nil, let board = BoardName(view.board) else { return nil }
        return LinkRow(text: "GitHub", voiceOver: "GitHub: what merged, what needs you, and the proof queue", place: .github(board))
    }

    /// The console's words for Export.
    static let exportHelp = "Download every task, its history and the files it touched as one Markdown file"

    /// The room's Export: busy while an export works, with the line of the last one.
    public static func export(_ board: BoardName, status: BoardExportStatus?, core: StudioCore, held: Bool) -> RoomExport {
        let busy = status == .exporting
        var line: String?
        var tone: StudioTone?
        switch status {
        case .failed(let message):
            line = "The export failed: \(PairingPresenter.sentence(message))"
            tone = .danger
        case .saved(let name):
            line = "Saved the export as \(name)."
        case .exporting, nil:
            break
        }
        let label = busy ? "Exporting…" : "Export"
        return RoomExport(
            label: label, help: exportHelp, voiceOver: "\(label) \(board): \(exportHelp.lowercasedFirst)", isBusy: busy,
            isEnabled: core.isRunning && held, line: line, lineTone: tone, action: .exportBoard(board))
    }
}

extension StudioState {
    /// What a board's export came to, or nil to say nothing of it: the save panel was closed
    /// without saving.
    public mutating func exportChanged(_ board: BoardName, _ status: BoardExportStatus?) {
        exports[board] = status
    }
}
