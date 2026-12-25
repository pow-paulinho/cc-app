import Foundation

// A task's mentions (CC-42), as core/PROTOCOL.md describes them under "A task's mentions and
// the organization's plan": what another task's agent told this one through the board, that no
// acknowledgement discharged. The data only: the app reads them, and sends or acknowledges none.

extension PageView {
    /// A mention addressed to a task.
    public struct Mention: Codable, Sendable, Equatable, Hashable {
        /// When the board wrote it, ISO 8601.
        public var at: String?
        /// The task that sent it, when the board's sentence names one the app can open.
        public var fromTask: String?
        /// The rest of the board's sentence, word for word: the fact, its zone, and the checkout
        /// the sender claims, which the board marks "claims" itself.
        public var words: String
        /// Who the board stamped it as: a person's address, or `machine:<label>`.
        public var by: String?

        public init(at: String? = nil, fromTask: String? = nil, words: String, by: String? = nil) {
            self.at = at
            self.fromTask = fromTask
            self.words = words
            self.by = by
        }

        enum CodingKeys: String, CodingKey {
            case at, words, by
            case fromTask = "from_task"
        }
    }

    /// A task's mentions as its page holds them: not read yet, read, or why not.
    public enum Mentions: Codable, Sendable, Equatable {
        case unread
        /// Newest first, 10 at most.
        case read(Rows<Mention>)
        case failed(String)

        enum CodingKeys: String, CodingKey {
            case state, rows, message
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(String.self, forKey: .state) {
            case "unread": self = .unread
            case "read": self = .read(try container.decode(Rows<Mention>.self, forKey: .rows))
            case "failed": self = .failed(try container.decode(String.self, forKey: .message))
            case let state:
                throw DecodingError.dataCorruptedError(forKey: .state, in: container, debugDescription: "mentions in state \(state)")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .unread:
                try container.encode("unread", forKey: .state)
            case .read(let rows):
                try container.encode("read", forKey: .state)
                try container.encode(rows, forKey: .rows)
            case .failed(let message):
                try container.encode("failed", forKey: .state)
                try container.encode(message, forKey: .message)
            }
        }
    }
}
