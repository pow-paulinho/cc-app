import Foundation

// What a setup wrote into a board's repository (CC-82), as core/PROTOCOL.md describes it under
// "The guided setup": the three files `cc_setup` hands an agent, as the board renders them from
// the zone map it holds now, read by the core with this Mac's key. The data only: CCCoreLink
// makes this the `setup.read` method.

/// setup.read: what a setup wrote, as the board renders it.
public enum SetupRead: Sendable {
    public struct Params: Codable, Sendable, Hashable {
        /// `tenant/repo`.
        public var board: String

        public init(board: String) {
            self.board = board
        }
    }

    /// One file a setup wrote, by its path in the repository.
    public struct File: Codable, Sendable, Equatable, Hashable {
        /// `.zones/zones.yml`, `.zones/board.json`, `AGENTS.md`: the last a block inside the file.
        public var path: String
        /// As the board renders it, cut to the core's length.
        public var content: String
        /// The content was longer: the rest is in the repository's own file.
        public var cut: Bool?

        public init(path: String, content: String, cut: Bool? = nil) {
            self.path = path
            self.content = content
            self.cut = cut
        }
    }

    public struct Answer: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            case read
            /// The board's service predates the route.
            case notFound = "not_found"
            case unreachable
            case notPaired = "not_paired"
            /// The board refused the read, or answered in a shape the core cannot read.
            case refused
        }

        public var board: String
        public var status: Status
        /// Read: how many zones the board's map holds. None: the setup has not run.
        public var zones: Int?
        /// Read: the files, none while the map holds no zone.
        public var files: BoardView.Rows<File>?
        public var message: String?

        public init(board: String, status: Status, zones: Int? = nil, files: BoardView.Rows<File>? = nil, message: String? = nil) {
            self.board = board
            self.status = status
            self.zones = zones
            self.files = files
            self.message = message
        }
    }
}
