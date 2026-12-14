import CCCoreLink
import CCStudioModel
import Foundation

/// What the app tells the core, and the menu, of the keys a store holds.
public enum PairedBoards {
    /// Why a key the store holds was not handed to the core.
    public struct Skipped: Error, CustomStringConvertible {
        public let description: String
    }

    /// Every board's key in use, with its address, for boards.set: at launch and after each
    /// restart of the core. The core refuses the whole list for one entry it cannot take, so
    /// an entry it would refuse is left out and named in `skipped`: a key the store cannot
    /// read, one not in a machine key's form, an address the core does not call, a board
    /// handed over already, and every board past the most it reads. A store can list a board
    /// twice, as a Keychain does whose search list holds its item in two keychains: the first
    /// is kept. Throws when the store cannot list its keys: a list made from a failed listing
    /// would drop every board.
    public static func credentials(in store: any KeyStore, skipped: (@Sendable (KeyEntry, any Error) -> Void)? = nil)
        throws -> [BoardCredential]
    {
        let inUse = try store.entries().filter { $0.generation == 0 }.sorted { $0.board < $1.board }
        var boards: [BoardCredential] = []
        for entry in inUse {
            guard isBase(entry.base) else {
                skipped?(entry, Skipped(description: "its address is not one the core calls"))
                continue
            }
            guard !boards.contains(where: { $0.tenant == entry.board.tenant && $0.repo == entry.board.repo }) else {
                skipped?(entry, Skipped(description: "the store lists the board twice"))
                continue
            }
            guard boards.count < PairingPhase.maxBoards else {
                skipped?(entry, Skipped(description: "the core reads at most \(PairingPhase.maxBoards) boards"))
                continue
            }
            let key: String
            do {
                key = try store.value(of: entry)
            } catch {
                skipped?(entry, error)
                continue
            }
            guard isMachineKey(key) else {
                skipped?(entry, Skipped(description: "its value is not in a machine key's form"))
                continue
            }
            boards.append(BoardCredential(tenant: entry.board.tenant, repo: entry.board.repo, base: entry.base, key: key))
        }
        return boards
    }

    /// Every board this Mac holds a key for, in use or older, in order: what the menu lists.
    public static func boards(in store: any KeyStore) -> [BoardName] {
        Array(Set(((try? store.entries()) ?? []).map(\.board))).sorted()
    }

    /// Every board with a key in use, once each, in order: what the Studio lists, the boards
    /// the core is handed a key for. A board with only an older key is left out, as the core
    /// reads it with none.
    public static func inUse(in store: any KeyStore) -> [BoardName] {
        Array(Set(((try? store.entries()) ?? []).filter { $0.generation == 0 }.map(\.board))).sorted()
    }

    /// A machine key as the core takes it: `ccm_` and at least 8 of `A-Z a-z 0-9 _ -`, at
    /// most 200 in all (core/src/protocol/messages.ts, machineKey).
    static func isMachineKey(_ key: String) -> Bool {
        guard key.hasPrefix("ccm_"), key.utf8.count <= 200 else { return false }
        let rest = key.unicodeScalars.dropFirst(4)
        return rest.count >= 8 && rest.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-") }
    }

    /// A board's address in the plain form the app writes, which the core calls
    /// (core/src/board/client.ts, isBase, and core/src/protocol/messages.ts, baseUrl): https,
    /// or http on this machine's loopback; a host of letters, digits, hyphens and dots, and
    /// four numbers to 255 if its last label is a number; a port to 65535; no user, path,
    /// query or fragment; at most 200 long. Any other form is left out, even one the core
    /// might read: one it refused would stop every board.
    static func isBase(_ base: String) -> Bool {
        let secure = base.hasPrefix("https://")
        guard base.utf8.count <= 200, secure || base.hasPrefix("http://") else { return false }
        var authority = base.utf8.dropFirst(secure ? 8 : 7)
        if authority.last == UInt8(ascii: "/") { authority = authority.dropLast() }
        let digit = UInt8(ascii: "0")...UInt8(ascii: "9")
        let parts = authority.split(separator: UInt8(ascii: ":"), maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2 {
            guard (1...5).contains(parts[1].count), parts[1].allSatisfy(digit.contains),
                let port = Int(String(decoding: parts[1], as: UTF8.self)), port <= 65535
            else { return false }
        }
        let host = String(decoding: parts[0], as: UTF8.self).lowercased()
        let labels = host.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        let letter = UInt8(ascii: "a")...UInt8(ascii: "z")
        // Punycode the core's URL parser may refuse is left out with the rest.
        guard labels.allSatisfy({ label in
            !label.isEmpty && !label.starts(with: "xn--".utf8)
                && label.allSatisfy { digit.contains($0) || letter.contains($0) || $0 == UInt8(ascii: "-") }
        })
        else { return false }
        // To the URL parser, a host whose last label reads as a number is an IPv4 address.
        if let last = labels.last, last.allSatisfy(digit.contains) || last.starts(with: "0x".utf8) {
            let numbers = labels.map { String(decoding: $0, as: UTF8.self) }
            guard numbers.count == 4, numbers.allSatisfy({ UInt8($0).map(String.init) == $0 }) else { return false }
        }
        return secure || host == "127.0.0.1" || host == "localhost"
    }
}
