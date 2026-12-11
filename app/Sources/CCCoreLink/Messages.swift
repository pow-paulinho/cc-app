import Foundation

/// The protocol this app speaks. The core reports its own at hello; the two must match.
public let appProtocolVersion = 1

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

/// An error the core answered with, in its own words.
public struct CoreError: Codable, Sendable, Equatable, Error {
    public let code: String
    public let message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

/// The first request the app sends, to learn which core it started.
public struct HelloRequest: Encodable, Sendable {
    public let id: Int
    public let method = "hello"

    public init(id: Int) {
        self.id = id
    }
}

/// The part of any answer the app reads before it knows which request it answers.
struct Envelope: Decodable {
    let id: Int?
}

/// An answer to hello: a result or an error.
struct HelloAnswer: Decodable {
    let id: Int?
    let result: HelloResult?
    let error: CoreError?
}

public enum CoreMessages {
    /// One message as one line: compact JSON, keys sorted, ending in a newline.
    public static func encode<Message: Encodable>(_ message: Message) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var line = try encoder.encode(message)
        line.append(0x0A)
        return line
    }
}
