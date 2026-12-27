import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// A key store in memory: what the app's Keychain store does, without the Keychain. A
/// test can make its next save fail, as a Keychain that refuses does, and a listing.
final class MemoryKeyStore: KeyStore, @unchecked Sendable {
    struct Refused: Error, CustomStringConvertible {
        var description: String { "the store refused the key" }
    }

    /// What the Keychain answers when it cannot list: a search that errs.
    struct ListingFailed: Error, CustomStringConvertible {
        var description: String { "The Keychain answered -25308: User interaction is not allowed." }
    }

    private let lock = NSLock()
    private var items: [String: (entry: KeyEntry, value: String)] = [:]
    private var refusesSaves = false
    private var listings = 0
    private var failingListings: Set<Int> = []

    init(_ keys: [(KeyEntry, String)] = []) {
        for (entry, value) in keys {
            items[entry.account] = (entry, value)
        }
    }

    /// Every key held, by its item's name.
    var values: [String: String] {
        lock.locked { items.mapValues(\.value) }
    }

    func refuseSaves(_ refuses: Bool) {
        lock.locked { refusesSaves = refuses }
    }

    /// Makes these listings fail, counted from now: 1 is the next.
    func failListings(_ calls: Set<Int>) {
        lock.locked {
            listings = 0
            failingListings = calls
        }
    }

    func entries() throws -> [KeyEntry] {
        try lock.locked {
            listings += 1
            if failingListings.contains(listings) { throw ListingFailed() }
            return items.values.map(\.entry).sorted { $0.account < $1.account }
        }
    }

    func value(of entry: KeyEntry) throws -> String {
        try lock.locked {
            guard let item = items[entry.account] else { throw Refused() }
            return item.value
        }
    }

    func save(_ entry: KeyEntry, value: String) throws {
        try lock.locked {
            if refusesSaves { throw Refused() }
            items[entry.account] = (entry, value)
        }
    }

    func rename(_ entry: KeyEntry, to place: KeyEntry) throws {
        try lock.locked {
            guard let item = items.removeValue(forKey: entry.account) else { throw Refused() }
            items[place.account] = (place, item.value)
        }
    }

    func delete(_ entry: KeyEntry) throws {
        lock.locked { _ = items.removeValue(forKey: entry.account) }
    }
}

/// A Keychain whose search list holds a board's item in two keychains, as when an old login
/// keychain is added back: its listing names that board twice. Its value, read by account,
/// is the same for both, as the Keychain's first match is.
final class TwiceListedKeyStore: KeyStore {
    let keys: MemoryKeyStore
    let twice: BoardName

    init(_ keys: MemoryKeyStore, twice: BoardName) {
        self.keys = keys
        self.twice = twice
    }

    func entries() throws -> [KeyEntry] {
        let entries = try keys.entries()
        return entries + entries.filter { $0.board == twice && $0.generation == 0 }
    }

    func value(of entry: KeyEntry) throws -> String { try keys.value(of: entry) }
    func save(_ entry: KeyEntry, value: String) throws { try keys.save(entry, value: value) }
    func rename(_ entry: KeyEntry, to place: KeyEntry) throws { try keys.rename(entry, to: place) }
    func delete(_ entry: KeyEntry) throws { try keys.delete(entry) }
}

/// A core for the flow, which answers as the test says: pair.start at once, pair.wait
/// when the test hands it an outcome, pair.revoke by the key it is given. A test can hold
/// pair.cancel, boards.set and pair.revoke until it lets them go, as a poll on its way, a
/// Keychain prompt or a slow board holds them.
final class ScriptedPairingCore: PairingCore, @unchecked Sendable {
    private let lock = NSLock()
    private var start: Result<PairStart.Result, any Error> = .success(
        PairStart.Result(status: .waiting, pairing: "pairing-1", code: "KX7P-M3QH", expiresAt: "2026-11-30T01:03:20Z"))
    private var outcomes: [Result<PairWait.Result, any Error>] = []
    private var revokes: [String: PairRevoke.Result] = [:]
    private var log: [String] = []
    private var cancelBrings: PairWait.Result?
    private var held: Set<String> = []
    private var boardsRefusal: (any Error)?
    private var ticket: Result<PairTicket.Result, any Error> = .success(PairTicket.Result(status: .waiting, pairing: "pairing-1"))
    private var ticketsHanded: [String] = []

    /// What pair.start answers next.
    func answerStart(_ answer: Result<PairStart.Result, any Error>) {
        lock.locked { start = answer }
    }

    /// What the waiting pair.wait answers.
    func endWait(_ outcome: Result<PairWait.Result, any Error>) {
        lock.locked { outcomes.append(outcome) }
    }

    /// What pair.revoke answers for this key: revoked unless the test says otherwise.
    func answerRevoke(of key: String, _ answer: PairRevoke.Result) {
        lock.locked { revokes[key] = answer }
    }

    /// pair.cancel then finds a poll on its way that brings this outcome: it waits until the
    /// test lets "pair.cancel" go, then ends the wait with it, and answers whether it was canceled.
    func cancelFindsAPollThatBrings(_ outcome: PairWait.Result) {
        lock.locked {
            cancelBrings = outcome
            held.insert("pair.cancel")
        }
    }

    /// Holds every call of this method, "pair.cancel", "boards.set" or "pair.revoke", until
    /// ``letGo(_:)``.
    func hold(_ method: String) {
        lock.locked { _ = held.insert(method) }
    }

    func letGo(_ method: String) {
        lock.locked { _ = held.remove(method) }
    }

    /// What boards.set answers from now: the core's refusal, or another failure; with nil,
    /// the boards.
    func refuseBoardsSet(_ error: (any Error)?) {
        lock.locked { boardsRefusal = error }
    }

    private func waitWhileHeld(_ method: String) async throws {
        while lock.locked({ held.contains(method) }) {
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Every call, in order: its method, and the key for a revoke.
    var calls: [String] {
        lock.locked { log }
    }

    private func note(_ call: String) {
        lock.locked { log.append(call) }
    }

    func pairStart(base: String, label: String, timeout: Duration) async throws -> PairStart.Result {
        note("pair.start \(label)")
        return try lock.locked { start }.get()
    }

    /// What pair.ticket answers next: the core takes the link, as pairing-1, unless the test
    /// says otherwise. The call is noted without the ticket, which nothing records.
    func answerTicket(_ answer: Result<PairTicket.Result, any Error>) {
        lock.locked { ticket = answer }
    }

    /// The tickets pair.ticket was handed, in order: kept apart from ``calls``, so that a test
    /// can check the one place it went.
    var tickets: [String] {
        lock.locked { ticketsHanded }
    }

    func pairTicket(base: String, ticket: String, timeout: Duration) async throws -> PairTicket.Result {
        note("pair.ticket \(base)")
        lock.locked { ticketsHanded.append(ticket) }
        try await waitWhileHeld("pair.ticket")
        return try lock.locked { self.ticket }.get()
    }

    func pairWait(_ pairing: String, timeout: Duration) async throws -> PairWait.Result {
        note("pair.wait \(pairing)")
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            let next: Result<PairWait.Result, any Error>? = lock.locked { outcomes.isEmpty ? nil : outcomes.removeFirst() }
            if let next { return try next.get() }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw CoreProcess.Failure.refused(CoreError(code: .timeout, message: "The wait ran out."))
    }

    func pairCancel(_ pairing: String, timeout: Duration) async throws -> PairCancel.Result {
        note("pair.cancel \(pairing)")
        try await waitWhileHeld("pair.cancel")
        // As the core does: a pairing that ended already keeps its outcome for pair.wait.
        let outcome: PairWait.Result? = lock.locked {
            cancelBrings ?? (outcomes.isEmpty ? PairWait.Result(pairing: pairing, status: .canceled) : nil)
        }
        guard let outcome else { return PairCancel.Result(pairing: pairing, canceled: false) }
        endWait(.success(outcome))
        return PairCancel.Result(pairing: pairing, canceled: outcome.status == .canceled)
    }

    func pairRevoke(base: String, key: String, timeout: Duration) async throws -> PairRevoke.Result {
        note("pair.revoke \(key)")
        try await waitWhileHeld("pair.revoke")
        return lock.locked { revokes[key] } ?? PairRevoke.Result(status: .revoked, tenant: "pow", repo: "cc-app")
    }

    func boardsChanged(timeout: Duration) async throws -> [BoardState] {
        note("boards.set")
        try await waitWhileHeld("boards.set")
        if let refusal = lock.locked({ boardsRefusal }) { throw refusal }
        return []
    }
}

/// Waits until `condition` holds of the flow, letting the main actor run meanwhile. The limit
/// only stops a hang: a flow that gets there returns at once. It is `waitLimit` because every
/// test in the package shares the main actor, and the link walk over every screen (LinkTests)
/// holds it for seconds at a time: a fake core's unpair, a few hops on the main actor,
/// took 3.5 to 4.4 s beside it on main and passed 5 s once the walk grew (CC-41).
@MainActor
func waitUntil(
    _ flow: PairingFlow, within limit: Duration = waitLimit, sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: (PairingPhase) -> Bool
) async throws {
    let deadline = ContinuousClock.now + limit
    while !condition(flow.phase) {
        try #require(ContinuousClock.now < deadline, "still \(flow.phase)", sourceLocation: sourceLocation)
        try await Task.sleep(for: .milliseconds(5))
    }
}

extension NSLock {
    /// Runs `body` holding the lock.
    func locked<Value>(_ body: () throws -> Value) rethrows -> Value {
        lock()
        defer { unlock() }
        return try body()
    }
}
