import Foundation

// Every message the app and the core exchange, as core/PROTOCOL.md describes them.
// core/protocol/fixtures/ holds one example of each: the tests decode every fixture
// with these types, encode it again, and fail on a field they do not know.

/// The protocol this app speaks. It names it at hello, and a core that speaks another refuses.
public let appProtocolVersion = 1

// MARK: - Methods

/// One method of the core's protocol: its name, the params its request carries and the
/// result its answer holds. Methods are types without values, so any task may name one.
public protocol CoreMethod: Sendable {
    associatedtype Params: Codable & Sendable & Equatable
    associatedtype Result: Codable & Sendable & Equatable
    static var name: String { get }
    /// Whether the request carries a key. A secret request is never logged, by either side.
    static var isSecret: Bool { get }
    /// Whether the result carries a key. A secret result is never logged, by either side.
    static var resultIsSecret: Bool { get }
    /// Whether the result carries a secret with no prefix ``CoreMessages/redacted(_:)`` finds,
    /// such as a person's session (CC-37): an answer of the wrong shape is then never quoted.
    static var resultHasUnmarkedSecret: Bool { get }
}

extension CoreMethod {
    public static var isSecret: Bool { false }
    public static var resultIsSecret: Bool { false }
    public static var resultHasUnmarkedSecret: Bool { false }
}

/// Who are you? The app names its own protocol, and a core that speaks another refuses.
public enum Hello: CoreMethod {
    public static let name = "hello"

    public struct Params: Codable, Sendable, Equatable {
        public var `protocol`: Int

        public init(protocol: Int = appProtocolVersion) {
            self.protocol = `protocol`
        }
    }

    public typealias Result = HelloResult
}

/// What the core answers to hello: who it is, and which protocol it speaks.
public struct HelloResult: Codable, Sendable, Equatable {
    public let name: String
    public let version: String
    public let `protocol`: Int

    public init(name: String, version: String, protocol: Int) {
        self.name = name
        self.version = version
        self.protocol = `protocol`
    }
}

/// Every paired board, with its key: the only message that carries one. It replaces
/// what the core held, and the core keeps it in memory only.
public enum BoardsSet: CoreMethod {
    public static let name = "boards.set"
    public static let isSecret = true

    public struct Params: Codable, Sendable, Equatable {
        public var boards: [BoardCredential]

        public init(boards: [BoardCredential]) {
            self.boards = boards
        }
    }

    /// The state of every board the core holds, without keys.
    public struct Result: Codable, Sendable, Equatable {
        public var boards: [BoardState]

        public init(boards: [BoardState]) {
            self.boards = boards
        }
    }
}

/// What does the core know of each board? It answers from what it holds, and calls no board.
public enum BoardsStatus: CoreMethod {
    public static let name = "boards.status"

    public struct Params: Codable, Sendable, Equatable {
        public init() {}
    }

    public typealias Result = BoardsSet.Result
}

/// Read one board once, with its key.
public enum BoardCheck: CoreMethod {
    public static let name = "board.check"

    public struct Params: Codable, Sendable, Equatable {
        /// `tenant/repo`.
        public var board: String

        public init(board: String) {
            self.board = board
        }
    }

    public typealias Result = BoardState
}

/// Read what CC's service says of itself, at `GET <base>/health`, which takes no key.
public enum ServiceHealth: CoreMethod {
    public static let name = "service.health"

    public struct Params: Codable, Sendable, Equatable {
        public var base: String

        public init(base: String) {
            self.base = base
        }
    }

    public struct Result: Codable, Sendable, Equatable {
        public enum Status: String, Codable, Sendable, CaseIterable {
            case ok
            case tooOld = "too_old"
            case outsidePerimeter = "outside_perimeter"
            case unreachable
        }

        public var base: String
        public var status: Status
        public var message: String?
        public var `protocol`: Int?
        public var minProtocol: Int?
        public var latest: String?
        public var ref: String?
        public var commit: String?
        public var startedAt: String?

        enum CodingKeys: String, CodingKey {
            case base, status, message, `protocol`, latest, ref, commit
            case minProtocol = "min_protocol"
            case startedAt = "started_at"
        }
    }
}

// MARK: - Boards

/// A paired board and its machine key, as the app hands it to the core in boards.set.
///
/// The key is a full key to the board, and it does not expire. It comes from the
/// Keychain and goes to the core alone: printed, in a log line or in a debugger, this
/// value shows the board and never the key.
public struct BoardCredential: Codable, Sendable, Equatable, CustomStringConvertible,
    CustomDebugStringConvertible, CustomReflectable
{
    public var tenant: String
    public var repo: String
    /// The board's address, such as https://dash.commitcycle.com.
    public var base: String
    public var key: String

    public init(tenant: String, repo: String, base: String, key: String) {
        self.tenant = tenant
        self.repo = repo
        self.base = base
        self.key = key
    }

    public var description: String { "\(tenant)/\(repo) at \(base)" }
    public var debugDescription: String { "BoardCredential(\(tenant)/\(repo) at \(base), key redacted)" }
    public var customMirror: Mirror {
        Mirror(self, children: ["board": "\(tenant)/\(repo)", "base": base, "key": "redacted"])
    }
}

/// What the core knows of one board. Never its key.
public struct BoardState: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable, CaseIterable {
        case unchecked
        case ok
        case notPaired = "not_paired"
        case wrongBoard = "wrong_board"
        case rejected
        case tooOld = "too_old"
        case paused
        case outsidePerimeter = "outside_perimeter"
        case unreachable
    }

    /// `tenant/repo`.
    public var board: String
    public var base: String
    public var status: Status
    /// Why the board is in this state, fit to show a person.
    public var message: String?
    /// While the board is paused: when the core reads it again. ISO 8601, in UTC.
    public var until: String?
    public var checkedAt: String?
    public var lastOkAt: String?

    public init(
        board: String, base: String, status: Status, message: String? = nil, until: String? = nil,
        checkedAt: String? = nil, lastOkAt: String? = nil
    ) {
        self.board = board
        self.base = base
        self.status = status
        self.message = message
        self.until = until
        self.checkedAt = checkedAt
        self.lastOkAt = lastOkAt
    }

    enum CodingKeys: String, CodingKey {
        case board, base, status, message, until
        case checkedAt = "checked_at"
        case lastOkAt = "last_ok_at"
    }
}

// MARK: - Envelopes

/// A request, as the app sends it: `{"id", "method", "params"?, "timeout_ms"?}`.
public struct CoreRequest<Method: CoreMethod>: Codable, Sendable, Equatable {
    /// The app's ids run from 1. The core echoes the id in its answer.
    public let id: Int
    public let params: Method.Params?
    /// How long the core may work on it, in milliseconds, from 100 to 60,000. The core
    /// answers with the error `timeout` when its work outlasts it.
    public let timeoutMs: Int?

    public init(id: Int, params: Method.Params?, timeoutMs: Int? = nil) {
        self.id = id
        self.params = params
        self.timeoutMs = timeoutMs
    }

    enum CodingKeys: String, CodingKey {
        case id, method, params
        case timeoutMs = "timeout_ms"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let method = try container.decode(String.self, forKey: .method)
        guard method == Method.name else {
            throw DecodingError.dataCorruptedError(
                forKey: .method, in: container, debugDescription: "a \(method) request, not \(Method.name)")
        }
        id = try container.decode(Int.self, forKey: .id)
        params = try container.decodeIfPresent(Method.Params.self, forKey: .params)
        timeoutMs = try container.decodeIfPresent(Int.self, forKey: .timeoutMs)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(Method.name, forKey: .method)
        try container.encodeIfPresent(params, forKey: .params)
        try container.encodeIfPresent(timeoutMs, forKey: .timeoutMs)
    }
}

/// An answer that carries its request's result.
public struct CoreResult<Method: CoreMethod>: Codable, Sendable, Equatable {
    public let id: Int
    public let result: Method.Result

    public init(id: Int, result: Method.Result) {
        self.id = id
        self.result = result
    }
}

/// An answer that is an error, for any method.
public struct CoreErrorAnswer: Codable, Sendable, Equatable {
    public let id: Int
    public let error: CoreError

    public init(id: Int, error: CoreError) {
        self.id = id
        self.error = error
    }
}

/// An error the core answered with, in its own words, fit to show a person.
public struct CoreError: Codable, Sendable, Equatable, Error {
    public enum Code: String, Codable, Sendable, CaseIterable {
        case malformed
        case unknownMethod = "unknown_method"
        case invalidParams = "invalid_params"
        case protocolMismatch = "protocol_mismatch"
        case unknownBoard = "unknown_board"
        case unknownPairing = "unknown_pairing"
        case unknownPage = "unknown_page"
        case overBudget = "over_budget"
        case timeout
        case `internal`
        /// The core holds no such export, or no such part of it (CC-36).
        case unknownExport = "unknown_export"
    }

    public let code: Code
    public let message: String

    public init(code: Code, message: String) {
        self.code = code
        self.message = message
    }
}

/// The part of any answer the app reads before it knows which request it answers.
struct Envelope: Decodable {
    let id: Int?
}

// MARK: - Lines

public enum CoreMessages {
    /// A message carried a field this app does not know.
    public struct UnknownField: Error, Equatable, CustomStringConvertible {
        /// Where, as `$.params.boards[0].name`.
        public let path: String

        public var description: String { "\(path) is not a field this app knows" }
    }

    /// One message as one line: compact JSON, keys sorted, ending in a newline.
    public static func encode<Message: Encodable>(_ message: Message) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var line = try encoder.encode(message)
        line.append(0x0A)
        return line
    }

    /// Decodes one message, and fails on any field its type does not have, at any depth:
    /// the message is decoded and encoded again, and every key of the original must come
    /// through. A key the type does not know is dropped on the way, and named.
    public static func decode<Message: Codable>(_ type: Message.Type, from data: Data) throws -> Message {
        let message = try JSONDecoder().decode(Message.self, from: data)
        let original = try JSONSerialization.jsonObject(with: data)
        let again = try JSONSerialization.jsonObject(with: encode(message))
        if let path = firstUnknownField(in: original, keptIn: again, at: "$") {
            throw UnknownField(path: path)
        }
        return message
    }

    /// The first key in `original` that `again` lacks, depth first, keys in order.
    static func firstUnknownField(in original: Any, keptIn again: Any, at path: String) -> String? {
        if let original = original as? [String: Any], let again = again as? [String: Any] {
            for key in original.keys.sorted() {
                guard let kept = again[key], let value = original[key] else { return "\(path).\(key)" }
                if let found = firstUnknownField(in: value, keptIn: kept, at: "\(path).\(key)") { return found }
            }
        } else if let original = original as? [Any], let again = again as? [Any] {
            for (index, (value, kept)) in zip(original, again).enumerated() {
                if let found = firstUnknownField(in: value, keptIn: kept, at: "\(path)[\(index)]") { return found }
            }
        }
        return nil
    }

    /// The result an answer carries, for a request of `method`. An answer that is an
    /// error throws it as ``CoreError``; one that fits neither, or carries a field this
    /// app does not know, throws ``UnknownField`` or a decoding error.
    static func result<Method: CoreMethod>(of method: Method.Type, from line: Data) throws -> Method.Result {
        let object = try JSONSerialization.jsonObject(with: line) as? [String: Any]
        if object?["error"] != nil {
            throw try decode(CoreErrorAnswer.self, from: line).error
        }
        return try decode(CoreResult<Method>.self, from: line).result
    }

    /// Every method of the protocol.
    static let methods: [any CoreMethod.Type] = [
        Hello.self, BoardsSet.self, BoardsStatus.self, BoardCheck.self, ServiceHealth.self,
        ReaderVisible.self, ReaderFollow.self, BoardView.self, BoardRefresh.self,
        PageOpen.self, PageView.self, PageClose.self,
        PairStart.self, PairWait.self, PairCancel.self, PairRevoke.self,
        Find.self,
        BoardList.self,
        // CC-85: how near a task is to the gate, from what the core holds.
        GateReadiness.self,
        BoardWrite.self,
        // CC-33
        PageMore.self,
        // Pairing with an invite ticket, and the board's export (CC-36).
        PairTicket.self, ExportStart.self, ExportPart.self, ExportClose.self,
        // Signing a person in (CC-37).
        AuthCode.self, AuthVerify.self, SessionSet.self, SessionList.self, SessionRevoke.self, AuthLogout.self,
        // CC-39.
        BoardPreview.self, PlanBodyRead.self,
        // CC-41
        BoardMint.self, AdminRead.self,
        // CC-52
        SessionsView.self,
        // CC-57
        CheckoutCheck.self,
        // CC-60: a session's start, which only a confirmed write sends.
        SessionStart.self,
        // CC-62
        WorktreeFind.self, CycleRun.self, CycleWait.self,
        // CC-64
        HostsView.self,
        // CC-61
        TerminalAttach.self,
        // CC-73
        FindBoard.self,
        // CC-75: who the person signed in is, and a project or a repository, which only a confirmed write sends.
        AccountRead.self, AccountWrite.self,
        // CC-82: what a setup wrote.
        SetupRead.self,
        // CC-74
        TaskSpecRead.self,
    ]

    /// Every message type, by the name its fixture and its row in PROTOCOL.md use, with
    /// a strict decoder that hands back the message encoded again.
    static let types: [String: @Sendable (Data) throws -> Data] = {
        var types: [String: @Sendable (Data) throws -> Data] = [
            "error": { try encode(decode(CoreErrorAnswer.self, from: $0)) }
        ]
        func add<Method: CoreMethod>(_: Method.Type) {
            types["\(Method.name).request"] = { try encode(decode(CoreRequest<Method>.self, from: $0)) }
            types["\(Method.name).result"] = { try encode(decode(CoreResult<Method>.self, from: $0)) }
        }
        for method in methods {
            add(method)
        }
        return types
    }()

    /// The message types that carry a key, which nothing logs.
    static var secretTypes: Set<String> {
        Set(methods.filter { $0.isSecret }.map { "\($0.name).request" })
            .union(methods.filter { $0.resultIsSecret }.map { "\($0.name).result" })
    }

    /// The text with every machine key and pairing token cut down to its kind, for text
    /// the app shows or logs that it did not write itself, such as the core's stderr.
    public static func redacted(_ text: String) -> String {
        text.replacing(/(ccm|pair)_[A-Za-z0-9_\-]+/) { match in "\(match.1)_[redacted]" }
    }
}
