import Foundation

// The board's export (CC-36), as core/PROTOCOL.md describes it under "The board's export":
// the core reads it with export.start and hands it over in parts, each within the app's
// 1 MiB line, with export.part; export.close lets it go. The core writes nothing to disk:
// the app writes the file, where the person chooses.

/// Read a board's export. The core reads `GET export` with two tries of 25 seconds at most.
public enum ExportStart: CoreMethod {
    public static let name = "export.start"

    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String

        public init(board: String) {
            self.board = board
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            /// The core holds the export: export.part hands it over.
            case ready
            /// It could not be read: `message` says why.
            case failed
        }

        /// The core's name for the export.
        public var export: String?
        public var status: Status
        /// The file name the board gives its export, such as `cc-app-board.md`.
        public var filename: String?
        /// Its length in UTF-8, which the parts joined must have.
        public var bytes: Int?
        /// How many parts it comes in, one at least.
        public var parts: Int?
        public var message: String?

        public init(
            export: String? = nil, status: Status, filename: String? = nil, bytes: Int? = nil, parts: Int? = nil,
            message: String? = nil
        ) {
            self.export = export
            self.status = status
            self.filename = filename
            self.bytes = bytes
            self.parts = parts
            self.message = message
        }
    }
}

/// One part of an export the core holds, from 0. One it no longer holds is `unknown_export`.
public enum ExportPart: CoreMethod {
    public static let name = "export.part"

    public struct Params: Codable, Sendable, Equatable {
        public var export: String
        public var part: Int

        public init(export: String, part: Int) {
            self.export = export
            self.part = part
        }
    }

    /// A part. Printed, it shows its size and never its text: the board's tasks are the owner's.
    public struct Result: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
        public var export: String
        public var part: Int
        public var text: String

        public init(export: String, part: Int, text: String) {
            self.export = export
            self.part = part
            self.text = text
        }

        public var description: String { "part \(part) of \(export), \(text.utf8.count) bytes" }
        public var debugDescription: String { "ExportPart.Result(\(description))" }
    }
}

/// Lets go of an export.
public enum ExportClose: CoreMethod {
    public static let name = "export.close"

    public struct Params: Codable, Sendable, Equatable {
        public var export: String

        public init(export: String) {
            self.export = export
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public var export: String
        /// Whether the core held the export.
        public var closed: Bool

        public init(export: String, closed: Bool) {
            self.export = export
            self.closed = closed
        }
    }
}

extension CoreCalling {
    /// Reads a board's export: two tries of 25 seconds at most, so a minute.
    public func exportStart(board: String, timeout: Duration = .seconds(60)) async throws -> ExportStart.Result {
        try await call(ExportStart.self, ExportStart.Params(board: board), timeout: timeout)
    }

    /// One part of an export the core holds.
    public func exportPart(_ export: String, part: Int, timeout: Duration = .seconds(10)) async throws
        -> ExportPart.Result
    {
        try await call(ExportPart.self, ExportPart.Params(export: export, part: part), timeout: timeout)
    }

    /// Lets go of an export.
    public func exportClose(_ export: String, timeout: Duration = .seconds(10)) async throws -> ExportClose.Result {
        try await call(ExportClose.self, ExportClose.Params(export: export), timeout: timeout)
    }
}
