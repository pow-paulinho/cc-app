import CCCoreLink
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// A key store in memory: what the app's Keychain store does, without the Keychain. A
/// test can make its next save fail, as a Keychain that refuses does.
final class MemoryKeyStore: KeyStore, @unchecked Sendable {
    struct Refused: Error, CustomStringConvertible {
        var description: String { "the store refused the key" }
    }

    private let lock = NSLock()
    private var items: [String: (entry: KeyEntry, value: String)] = [:]
    private var refusesSaves = false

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

    func entries() throws -> [KeyEntry] {
        lock.locked { items.values.map(\.entry).sorted { $0.account < $1.account } }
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

/// A core for the flow, which answers as the test says: pair.start at once, pair.wait
/// when the test hands it an outcome, pair.revoke by the key it is given.
final class ScriptedPairingCore: PairingCore, @unchecked Sendable {
    private let lock = NSLock()
    private var start: Result<PairStart.Result, any Error> = .success(
        PairStart.Result(status: .waiting, pairing: "pairing-1", code: "KX7P-M3QH", expiresAt: "2026-11-30T01:03:20Z"))
    private var outcomes: [Result<PairWait.Result, any Error>] = []
    private var revokes: [String: PairRevoke.Result] = [:]
    private var log: [String] = []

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
        endWait(.success(PairWait.Result(pairing: pairing, status: .canceled)))
        return PairCancel.Result(pairing: pairing, canceled: true)
    }

    func pairRevoke(base: String, key: String, timeout: Duration) async throws -> PairRevoke.Result {
        note("pair.revoke \(key)")
        return lock.locked { revokes[key] } ?? PairRevoke.Result(status: .revoked, tenant: "pow", repo: "cc-app")
    }

    func boardsChanged(timeout: Duration) async throws -> [BoardState] {
        note("boards.set")
        return []
    }
}

/// Waits until `condition` holds of the flow, letting the main actor run meanwhile.
@MainActor
func waitUntil(
    _ flow: PairingFlow, within limit: Duration = .seconds(5), sourceLocation: SourceLocation = #_sourceLocation,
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
