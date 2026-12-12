import Foundation

/// A board's name, `tenant/repo`, as the board writes it: lower-case letters, digits,
/// `.`, `_` and `-`, each part starting with a letter or a digit, at most 63 long. Never a
/// tenant that is one of the board's own routes under /v1, as the core refuses them.
public struct BoardName: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let tenant: String
    public let repo: String

    /// Tenants that are routes of the board's own: core/src/board/client.ts, RESERVED_TENANTS.
    static let reservedTenants: Set<String> = ["mcp", "auth", "me", "projects", "pair", "machines", "members", "github"]

    public init?(tenant: String, repo: String) {
        guard Self.isName(tenant), Self.isName(repo), !Self.reservedTenants.contains(tenant) else { return nil }
        self.tenant = tenant
        self.repo = repo
    }

    /// The name a person typed or pasted: spaces around it are dropped, and capitals read
    /// as the lower case the board writes.
    public init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        self.init(tenant: String(parts[0]), repo: String(parts[1]))
    }

    public var description: String { "\(tenant)/\(repo)" }

    public static func < (lhs: BoardName, rhs: BoardName) -> Bool {
        lhs.description < rhs.description
    }

    private static func isName(_ part: String) -> Bool {
        guard let first = part.unicodeScalars.first, (1...63).contains(part.unicodeScalars.count) else { return false }
        let lower = Unicode.Scalar("a")...Unicode.Scalar("z")
        let digit = Unicode.Scalar("0")...Unicode.Scalar("9")
        guard lower.contains(first) || digit.contains(first) else { return false }
        return part.unicodeScalars.allSatisfy { lower.contains($0) || digit.contains($0) || "._-".unicodeScalars.contains($0) }
    }
}
