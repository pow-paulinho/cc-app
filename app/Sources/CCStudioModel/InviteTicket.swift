import Foundation

// A one-time link from the console's Settings › Connect a machine, From the board (CC-36):
// the console shows it as the line `cycle connect pair_…`, which the person pastes in Pair a
// board's field. It works once, for ten minutes, and anyone holding it can connect a machine
// to the board until then: it is a password, and nothing here prints it.

/// An invite ticket, taken out of what the person pasted: `pair_` and its token, alone or
/// in the console's line `cycle connect pair_…`. Printed, it never shows the token.
public struct InviteTicket: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable
{
    /// `pair_` and its token, which collects a key once.
    public let value: String

    /// The ticket in `text`, or nil when it holds none, or more than the one: a token of 8 to
    /// 200 letters, digits, hyphens and underscores, as the core takes it, alone or after
    /// `cycle connect`, with spaces around it.
    public init?(_ text: String) {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init)
        let tokens = words.filter { $0.hasPrefix("pair_") }
        guard tokens.count == 1, let token = tokens.first else { return nil }
        let others = words.filter { $0 != token }
        guard others.isEmpty || others == ["cycle", "connect"] else { return nil }
        let body = token.dropFirst("pair_".count)
        guard (8...200).contains(body.count),
            body.unicodeScalars.allSatisfy({ CharacterSet.inviteToken.contains($0) })
        else { return nil }
        value = token
    }

    /// Whether `text` looks like the person is pasting a ticket rather than typing a board's
    /// name: it holds `pair_`, or starts with `cycle`.
    public static func looksLikeOne(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains("pair_") || trimmed.hasPrefix("cycle ")
    }

    public var description: String { "an invite ticket" }
    public var debugDescription: String { "InviteTicket(redacted)" }
    public var customMirror: Mirror { Mirror(self, children: ["value": "redacted"]) }
}

extension CharacterSet {
    /// What a ticket's token is made of, after `pair_`.
    fileprivate static let inviteToken = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
}

