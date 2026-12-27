import CCCoreLink
import CCStudioModel
import Foundation

/// The room's Export (CC-36), as the app makes it and the tests make it too: the core reads
/// the board's export with the key it holds and hands it over in parts, each within the
/// protocol's line; this joins them, checks they add up to what the core said, and hands the
/// whole to `save`, which in the app asks the person where to put it, in a save panel, and
/// writes it there. The key never leaves the core, and the export goes nowhere else: it is
/// kept in memory only, until it is saved or the panel closes.
@MainActor
public final class BoardExporter {
    /// What the save panel came to.
    public enum Saved: Equatable, Sendable {
        /// Written to a file of this name.
        case saved(String)
        /// The panel closed without saving.
        case canceled
        /// It could not be written: why, fit to show a person.
        case failed(String)
    }

    /// An export read whole: the file name the board gives it, and its text in UTF-8.
    public struct Export: Equatable, Sendable {
        public let filename: String
        public let data: Data

        public init(filename: String, data: Data) {
            self.filename = filename
            self.data = data
        }
    }

    /// The most parts this app takes: the board's largest export, 64 MiB, in parts of
    /// 131,072 UTF-16 units of one byte each, with room to spare.
    nonisolated static let maxParts = 1024
    /// What the file is called when the core's name for it is not one a file can safely have.
    nonisolated static let fallbackName = "board-export.md"

    private let core: (any CoreCalling)?
    private weak var model: StudioModel?
    private let save: @MainActor (Export) async -> Saved
    /// Each board's export under way: a second press asks for nothing more.
    private var working: [BoardName: Task<Void, Never>] = [:]

    /// An exporter asking `core`, the supervisor, or nothing when the build has none, that
    /// tells `model` how each export goes and hands each one read to `save`.
    public init(core: (any CoreCalling)?, model: StudioModel?, save: @escaping @MainActor (Export) async -> Saved) {
        self.core = core
        self.model = model
        self.save = save
    }

    /// Export: reads the board's export, and hands it to the save panel.
    public func export(_ board: BoardName) {
        guard working[board] == nil else { return }
        model?.exportChanged(board, .exporting)
        working[board] = Task { [weak self] in
            guard let self else { return }
            let status: BoardExportStatus?
            switch await Self.read(board, from: self.core) {
            case .failure(let failure):
                status = .failed(failure.message)
            case .success(let export):
                switch await self.save(export) {
                case .saved(let name): status = .saved(name)
                case .canceled: status = nil
                case .failed(let message): status = .failed(message)
                }
            }
            self.working[board] = nil
            self.model?.exportChanged(board, status)
        }
    }

    /// Waits until every export under way is over.
    public func exportsOver() async {
        while let task = working.values.first {
            await task.value
        }
    }

    /// Why an export could not be read, fit to show a person.
    public struct Failure: Error, Equatable, Sendable {
        public let message: String
    }

    /// Reads a board's export through `core`: export.start, each part in order, and
    /// export.close, whatever came of the parts.
    public nonisolated static func read(_ board: BoardName, from core: (any CoreCalling)?) async -> Result<Export, Failure> {
        guard let core else { return .failure(Failure(message: "CC's core has not started.")) }
        let started: ExportStart.Result
        do {
            started = try await core.exportStart(board: board.description)
        } catch {
            return .failure(Failure(message: CoreTrouble.describe(error)))
        }
        guard started.status == .ready, let id = started.export, let bytes = started.bytes, let parts = started.parts,
            (1...maxParts).contains(parts), bytes >= 0
        else {
            return .failure(Failure(message: started.message ?? "The core did not hand over the export."))
        }
        let joined = await Self.parts(of: id, count: parts, from: core)
        _ = try? await core.exportClose(id)
        switch joined {
        case .failure(let failure):
            return .failure(failure)
        case .success(let text):
            let data = Data(text.utf8)
            guard data.count == bytes else {
                return .failure(Failure(message: "The export's parts did not add up to what the core read: export it again."))
            }
            return .success(Export(filename: filename(started.filename), data: data))
        }
    }

    private nonisolated static func parts(of id: String, count: Int, from core: any CoreCalling) async -> Result<String, Failure> {
        var text = ""
        for index in 0..<count {
            do {
                let part = try await core.exportPart(id, part: index)
                guard part.export == id, part.part == index else {
                    return .failure(Failure(message: "The core handed over a part of another export: export it again."))
                }
                text += part.text
            } catch {
                return .failure(Failure(message: CoreTrouble.describe(error)))
            }
        }
        return .success(text)
    }

    /// The file name the save panel suggests: the board's, `cc-app-board.md`, when it is one
    /// a file can safely have, letters, digits, dots, hyphens and underscores, ending in .md.
    nonisolated static func filename(_ name: String?) -> String {
        guard let name, name.utf8.count <= 100, name.hasSuffix(".md"), let first = name.first, first.isASCII,
            first.isLetter || first.isNumber,
            name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) })
        else { return fallbackName }
        return name
    }
}
