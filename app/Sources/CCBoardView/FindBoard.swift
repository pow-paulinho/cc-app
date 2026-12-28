import Foundation

// ⌘K's search of the boards (CC-73), as core/PROTOCOL.md describes it under "Find": the
// person's words, sent to their boards' own search only when they choose the line that says
// so. The data only, with no core: CCCoreLink makes this the `find.board` method, and
// CCStudioModel's presenter draws it.

/// The boards' search: what each board the person chose found for their words, or why not.
public enum FindBoard: Sendable {
    /// One board's answer: the tasks its search found, best first, and whether it searched by
    /// meaning; or why it could not, in the board's words.
    public enum BoardAnswer: Codable, Sendable, Equatable {
        case found(board: String, rows: [PageView.RelatedTask], meaning: Bool)
        case failed(board: String, message: String)

        /// `tenant/repo`.
        public var board: String {
            switch self {
            case .found(let board, _, _), .failed(let board, _): board
            }
        }

        enum CodingKeys: String, CodingKey {
            case board, status, rows, meaning, message
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let board = try container.decode(String.self, forKey: .board)
            switch try container.decode(String.self, forKey: .status) {
            case "found":
                let meaning = try container.decode(String.self, forKey: .meaning)
                guard meaning == "on" || meaning == "off" else {
                    throw DecodingError.dataCorruptedError(forKey: .meaning, in: container, debugDescription: "meaning \(meaning)")
                }
                self = .found(board: board, rows: try container.decode([PageView.RelatedTask].self, forKey: .rows), meaning: meaning == "on")
            case "failed":
                self = .failed(board: board, message: try container.decode(String.self, forKey: .message))
            case let status:
                throw DecodingError.dataCorruptedError(forKey: .status, in: container, debugDescription: "a board's search \(status)")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .found(let board, let rows, let meaning):
                try container.encode(board, forKey: .board)
                try container.encode("found", forKey: .status)
                try container.encode(rows, forKey: .rows)
                try container.encode(meaning ? "on" : "off", forKey: .meaning)
            case .failed(let board, let message):
                try container.encode(board, forKey: .board)
                try container.encode("failed", forKey: .status)
                try container.encode(message, forKey: .message)
            }
        }
    }

    /// The core's answer: one result a board, in the order the boards were named.
    public struct Answer: Codable, Sendable, Equatable {
        public var results: [BoardAnswer]

        public init(results: [BoardAnswer]) {
            self.results = results
        }
    }

    /// The most tasks one board's search answers, as core/src/protocol/messages.ts has it.
    public static let rows = 10
}
