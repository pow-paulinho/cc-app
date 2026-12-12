import CCCoreLink
import CCStudioModel
import Foundation

/// Pairing this Mac with a board, from the name the person types to the key in the
/// Keychain, and unpairing it: the one flow the menu's pairing view shows, and the
/// onboarding will host.
///
/// It asks the core for a code, waits for the key, stores it, hands the core the boards
/// again, and only then says Paired. A board that already had a key keeps the older one
/// until the board revokes it. Unpair deletes a key only once the board answered 200 or
/// 401 to its revoke. Foundation only: the app wraps it for SwiftUI.
@MainActor
public final class PairingFlow: PairingViewModel {
    public private(set) var phase: PairingPhase = .empty {
        didSet { changed() }
    }
    /// What the person typed in the board's field.
    public var boardText = "" {
        didSet {
            if case .invalidBoard = phase, boardText != oldValue {
                phase = .empty
            } else {
                changed()
            }
        }
    }
    public private(set) var core: CoreAvailability = .running {
        didSet { changed() }
    }
    /// Called on the main actor after every change.
    public var onChange: (@MainActor () -> Void)?
    /// Opens a console page in the browser: the app's NSWorkspace.
    public var openURL: (@MainActor (URL) -> Void)?
    /// Closes the view's window.
    public var close: (@MainActor () -> Void)?
    /// Called after every key the store gained or lost: the app's menu.
    public var keysChanged: (@MainActor () -> Void)?

    /// CC's address, where boards are paired and their keys revoked.
    public let base: String
    private let pairing: any PairingCore
    private let store: any KeyStore
    private let label: @Sendable () -> String
    private let now: @Sendable () -> Date
    private var ticker: Task<Void, Never>?

    /// - Parameters:
    ///   - label: what the console calls this Mac, made at each pairing (``MachineLabel``).
    public init(
        core: any PairingCore, store: any KeyStore, base: String, label: @escaping @Sendable () -> String,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.pairing = core
        self.store = store
        self.base = base
        self.label = label
        self.now = now
    }

    /// The screen to draw now.
    public var screen: PairingScreen {
        PairingPresenter.screen(phase: phase, boardText: boardText, core: core, now: now())
    }

    /// The page of the console where the person types the code, or removes a machine.
    public var consoleURL: URL? {
        PairingPresenter.consoleURL(base: base, board: phase.board ?? BoardName(boardText))
    }

    /// What the supervisor says of the core.
    public func coreChanged(_ availability: CoreAvailability) {
        if core != availability { core = availability }
    }

    /// Does what a button of the view does. One that the screen does not offer now, or
    /// offers disabled or busy, does nothing.
    public func perform(_ operation: PairingOperation) {
        guard screen.actions.contains(where: { $0.operation == operation && $0.enabled && !$0.busy }) else { return }
        switch operation {
        case .askForCode: askForCode()
        case .openConsole: if let url = consoleURL { openURL?(url) }
        case .cancelPairing: cancelPairing()
        case .pairAnother:
            boardText = ""
            phase = .empty
        case .revokeOldKeys:
            if case .oldKeyLive(let board, let typed, _) = phase { revokeOldKeys(of: board, typed: typed) }
        case .unpair:
            switch phase {
            case .confirmUnpair(let board), .unpairFailed(let board, _): unpair(board)
            default: break
            }
        case .keepPaired:
            phase = .empty
            close?()
        case .close: close?()
        }
    }

    /// Return in the board's field: asks for a code when that is what the view offers.
    public func submit() {
        perform(.askForCode)
    }

    /// The menu's Pair a board…: the view as it stands while work is under way, or ready
    /// for a board's name.
    public func showPairing() {
        switch phase {
        case .asking, .waiting, .revokingOld, .unpairing: return
        default: phase = .empty
        }
    }

    /// The menu's Unpair for a board: asks to confirm. A pairing under way is canceled.
    public func showUnpair(_ board: BoardName) {
        switch phase {
        case .asking, .revokingOld, .unpairing: return
        case .waiting(_, _, _, let id, _): cancel(id)
        default: break
        }
        phase = .confirmUnpair(board)
    }

    // MARK: - Pairing

    private func askForCode() {
        guard let board = BoardName(boardText) else {
            phase = .invalidBoard(boardText)
            return
        }
        phase = .asking(board)
        let label = label()
        Task {
            do {
                let started = try await pairing.pairStart(base: base, label: label, timeout: .seconds(15))
                guard started.status == .waiting, let id = started.pairing, let code = started.code,
                    let expiry = started.expiresAt.flatMap(PairingPresenter.date)
                else {
                    phase = .noCode(board, message: started.message ?? "The board gave no code.")
                    return
                }
                phase = .waiting(board, code: code, expiresAt: expiry, pairing: id, label: label)
                tick()
                await wait(for: id, typed: board, label: label)
            } catch {
                phase = .noCode(board, message: CoreTrouble.describe(error))
            }
        }
    }

    /// Asks the core how the pairing ended, again each time its wait runs out, until it has.
    private func wait(for id: String, typed: BoardName, label: String) async {
        while true {
            do {
                let outcome = try await pairing.pairWait(id, timeout: .seconds(30))
                await ended(outcome, typed: typed, label: label)
                return
            } catch where CoreTrouble.isTimeout(error) {
                continue
            } catch CoreProcess.Failure.timedOut, CoreSupervisor.Failure.notReady {
                // No answer from a core that is busy or starting: ask again, in a moment.
                try? await Task.sleep(for: .milliseconds(500))
                continue
            } catch CoreProcess.Failure.refused(let refusal) where refusal.code == .unknownPairing {
                // A core started again since: the one that held the pairing is gone.
                show(.lost(typed, .coreStopped, label: label), whileWaitingOn: id)
                return
            } catch where CoreTrouble.coreEnded(error) {
                show(.lost(typed, .coreStopped, label: label), whileWaitingOn: id)
                return
            } catch {
                show(.failed(typed, message: CoreTrouble.describe(error)), whileWaitingOn: id)
                return
            }
        }
    }

    /// Shows how a pairing ended, unless the view moved on to something else meanwhile.
    private func show(_ next: PairingPhase, whileWaitingOn id: String) {
        if case .waiting(_, _, _, let shown, _) = phase, shown == id { phase = next }
    }

    private func ended(_ outcome: PairWait.Result, typed: BoardName, label: String) async {
        switch outcome.status {
        case .paired:
            guard let key = outcome.key, let tenant = outcome.tenant, let repo = outcome.repo,
                let board = BoardName(tenant: tenant, repo: repo)
            else {
                show(.failed(typed, message: "The core's answer held no key."), whileWaitingOn: outcome.pairing)
                return
            }
            // A key in hand is always stored and shown, whatever the view moved on to.
            await keep(key, for: board, typed: typed, label: label)
        case .gone:
            show(.gone(typed, message: outcome.message ?? "The board no longer knows this code."), whileWaitingOn: outcome.pairing)
        case .lost:
            show(.lost(typed, .answerLost(outcome.message ?? ""), label: label), whileWaitingOn: outcome.pairing)
        case .failed:
            show(.failed(typed, message: outcome.message ?? "The pairing stopped."), whileWaitingOn: outcome.pairing)
        case .canceled:
            show(.empty, whileWaitingOn: outcome.pairing)
        }
    }

    /// Stores the new key as the one in use, after moving the key it replaces aside as an
    /// older one; hands the core the boards; and only then says Paired, once the older keys
    /// are revoked or kept.
    private func keep(_ key: String, for board: BoardName, typed: BoardName, label: String) async {
        let held = (try? store.entries())?.filter { $0.board == board } ?? []
        let current = held.first { $0.generation == 0 }
        var moved: KeyEntry?
        do {
            if let current {
                let older = KeyEntry(board: board, generation: (held.map(\.generation).max() ?? 0) + 1, base: current.base)
                try store.rename(current, to: older)
                moved = older
            }
            try store.save(KeyEntry(board: board, base: base), value: key)
        } catch {
            // The key in use stays as it was, and the new one is lost: the person removes
            // its machine in the console.
            if let moved, let current { try? store.rename(moved, to: current) }
            phase = .lost(board, .notStored(CoreMessages.redacted("\(error)")), label: label)
            return
        }
        keysChanged?()
        _ = try? await pairing.boardsChanged(timeout: .seconds(10))
        let older = (try? store.entries())?.filter { $0.board == board && $0.generation > 0 } ?? []
        if older.isEmpty {
            phase = .paired(board, typed: typed, replaced: 0)
        } else {
            await revoke(older, of: board, typed: typed)
        }
    }

    private func revokeOldKeys(of board: BoardName, typed: BoardName) {
        let older = (try? store.entries())?.filter { $0.board == board && $0.generation > 0 } ?? []
        Task { await revoke(older, of: board, typed: typed) }
    }

    private func revoke(_ older: [KeyEntry], of board: BoardName, typed: BoardName) async {
        phase = .revokingOld(board, typed: typed)
        let failures = await revokeAndDelete(older)
        if let message = failures.first {
            phase = .oldKeyLive(board, typed: typed, message: message)
        } else {
            phase = .paired(board, typed: typed, replaced: older.count)
        }
    }

    private func cancelPairing() {
        guard case .waiting(_, _, _, let id, _) = phase else { return }
        cancel(id)
        phase = .empty
    }

    /// Stops the core's wait. A key the board already handed over still comes, through
    /// the pairing's own wait, and is stored.
    private func cancel(_ id: String) {
        let core = pairing
        Task { _ = try? await core.pairCancel(id, timeout: .seconds(5)) }
    }

    // MARK: - Unpairing

    private func unpair(_ board: BoardName) {
        phase = .unpairing(board)
        Task {
            let held = ((try? store.entries()) ?? []).filter { $0.board == board }.sorted { $0.generation < $1.generation }
            let failures = await revokeAndDelete(held)
            _ = try? await pairing.boardsChanged(timeout: .seconds(10))
            if let message = failures.first {
                phase = .unpairFailed(board, message: message)
            } else {
                phase = .unpaired(board)
            }
        }
    }

    /// Revokes each key, and deletes from the store each one the board answered 200 or 401
    /// for: revoked, or never held open. Any other answer keeps the key. The reasons of the
    /// keys kept.
    private func revokeAndDelete(_ entries: [KeyEntry]) async -> [String] {
        var failures: [String] = []
        for entry in entries {
            let key: String
            do {
                key = try store.value(of: entry)
            } catch {
                failures.append("The Keychain did not give the key: \(CoreMessages.redacted("\(error)"))")
                continue
            }
            do {
                let answer = try await pairing.pairRevoke(base: entry.base, key: key, timeout: .seconds(15))
                switch answer.status {
                case .revoked, .notHeld:
                    do {
                        try store.delete(entry)
                    } catch {
                        failures.append(
                            "The board revoked the key, and the Keychain did not delete it: \(CoreMessages.redacted("\(error)"))")
                    }
                case .failed:
                    failures.append(answer.message ?? "The board did not revoke the key.")
                }
            } catch {
                failures.append(CoreTrouble.describe(error))
            }
        }
        keysChanged?()
        return failures
    }

    // MARK: - The clock

    /// While the code is shown, says so again each second, for the minutes left.
    private func tick() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, case .waiting = self.phase else { return }
                self.changed()
            }
        }
    }

    private func changed() {
        onChange?()
    }
}
