import Foundation

/// Where the app keeps each board's machine key: the Keychain, in the app (macOS only),
/// and a fake in the tests. Nothing else holds a key: no file, no defaults, no
/// environment, no log.
///
/// A board has one key in use, which the core gets in boards.set, and may hold older
/// ones: a key replaced by a new pairing stays here until the board confirms it revoked
/// it, so that a key that still opens the board is never dropped.
public protocol KeyStore: Sendable {
    /// Every key held, without its value. Reading these never asks the person anything.
    func entries() throws -> [KeyEntry]
    /// One key's value. In the Keychain, each new ad hoc build of the app asks the person
    /// once per key.
    func value(of entry: KeyEntry) throws -> String
    /// Adds the key, or replaces the one held in its place.
    func save(_ entry: KeyEntry, value: String) throws
    /// Moves a key to another place among its board's keys, without reading its value.
    func rename(_ entry: KeyEntry, to place: KeyEntry) throws
    /// Deletes the key. Deleting one that is not held is no error.
    func delete(_ entry: KeyEntry) throws
}

/// One key a store holds, without its value: the board it opens, the board's address, and
/// its place among the board's keys.
public struct KeyEntry: Hashable, Sendable, CustomStringConvertible {
    public let board: BoardName
    /// 0 for the key in use; 1 and up for older keys whose revoke the board has not confirmed.
    public let generation: Int
    /// The board's address, where its key is revoked.
    public let base: String

    /// The highest place an older key can have: a name past it is one the app never writes.
    public static let maxGeneration = 1000

    public init(board: BoardName, generation: Int = 0, base: String) {
        self.board = board
        self.generation = max(0, generation)
        self.base = base
    }

    /// The name the Keychain item has: `tenant/repo` for the key in use,
    /// `tenant/repo#previous` for the older one, then `tenant/repo#previous-2` and on, to
    /// `#previous-1000`.
    public var account: String {
        switch generation {
        case 0: "\(board)"
        case 1: "\(board)#previous"
        default: "\(board)#previous-\(generation)"
        }
    }

    /// The entry an account names, or nil for a name the app never writes.
    public init?(account: String, base: String) {
        let parts = account.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first, let board = BoardName(String(first)), "\(board)" == first else { return nil }
        var generation = 0
        if parts.count == 2 {
            let suffix = parts[1]
            if suffix == "previous" {
                generation = 1
            } else if suffix.hasPrefix("previous-"), let number = Int(suffix.dropFirst("previous-".count)),
                (2...Self.maxGeneration).contains(number), "previous-\(number)" == suffix
            {
                generation = number
            } else {
                return nil
            }
        }
        self.init(board: board, generation: generation, base: base)
    }

    public var description: String { "\(account) at \(base)" }
}
