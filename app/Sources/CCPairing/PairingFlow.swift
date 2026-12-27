import CCCoreLink
import CCStudioModel
import Foundation

/// Pairing this Mac with a board, from the name the person types to the key in the
/// Keychain, and unpairing it: the one flow the menu's pairing view shows, and the
/// onboarding will host.
///
/// It asks the core for a code, waits for the key, stores it, hands the core the boards
/// again, and only then says Paired. A one-time link from the console's From the board,
/// pasted in the board's field, takes the same way from the key on (CC-36): the core
/// collects it, and the key goes from the core's answer into the Keychain. A board that already had a key keeps the older one
/// until the board revokes it. Unpair deletes a key only once the board answered 200 or
/// 401 to its revoke. One piece of work at a time touches the store: while one is under
/// way (``PairingPhase/isUnderWay``), or while the view shows a key the person still has to
/// act on, the menu's Pair a board… and Unpair… bring the view forward as it stands.
/// Foundation only: the app wraps it for SwiftUI.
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
    /// The person signed in to CC on this Mac, who can confirm the code in the app (CC-41):
    /// the app's Account sets it (CC-37). Signed out, the view says to sign in.
    public var signedIn: SignedInPerson? = nil {
        didSet { if signedIn != oldValue { changed() } }
    }
    /// Confirm the code: proposes the confirmation of the code for the board, which the
    /// Studio's confirmation sheet sends behind Touch ID, once (CC-41).
    public var confirmCode: (@MainActor (ProposedWrite) -> Void)?
    /// Opens a place in the Studio: the board's Machines, where a lost key is revoked (CC-41).
    public var open: (@MainActor (Place) -> Void)?
    /// Closes the view's window.
    public var close: (@MainActor () -> Void)?
    /// Called after every key the store gained or lost: the app's menu.
    public var keysChanged: (@MainActor () -> Void)?
    /// Called once a new key for a board is stored as the one in use, before the core is
    /// handed it: the Studio's, so that a key the board refused is not still said to be.
    public var keyStored: (@MainActor (BoardName) -> Void)?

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
        PairingPresenter.screen(
            phase: phase, boardText: boardText, core: core, now: now(), console: StudioLinks(base: base), signedIn: signedIn != nil)
    }

    /// What Confirm the code proposes while the view shows a code: confirming it for the
    /// board, with this Mac's service, which the core needs for a board it holds no key for
    /// yet, as the person signed in, whose session it goes with (CC-41).
    public var codeConfirmation: ProposedWrite? {
        guard case .waiting(let board, let code, _, _, _) = phase else { return nil }
        return ProposedWrite(board: board, admin: .approveCode(code, base: base), decider: .admin(board, signedIn: signedIn))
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
        case .confirmCode: if let write = codeConfirmation { confirmCode?(write) }
        case .openMachines: if let board = phase.board { open?(.machines(board)) }
        case .cancelPairing: cancelPairing()
        case .pairAnother:
            boardText = ""
            phase = .empty
        case .revokeOldKeys:
            if case .oldKeyLive(let board, let typed, _, let unread) = phase { revokeOldKeys(of: board, typed: typed, unread: unread) }
        case .unpair:
            switch phase {
            case .confirmUnpair(let board), .unpairFailed(let board, _): unpair(board)
            default: break
            }
        case .keepPaired:
            phase = .empty
            close?()
        case .close: close?()
        case .pairWithLink: pairWithLink()
        }
    }

    /// Return in the board's field: asks for a code, or pairs with the one-time link pasted
    /// there, when that is what the view offers.
    public func submit() {
        perform(screen.actions.contains { $0.operation == .pairWithLink } ? .pairWithLink : .askForCode)
    }

    /// The menu's Pair a board…: ready for a board's name, unless the view stays as it stands.
    public func showPairing() {
        if !staysAsItStands { phase = .empty }
    }

    /// CC-75: Pair a board with `board` typed in, from a sheet's offer once the board was made,
    /// unless the view stays as it stands. Nothing is asked: the person asks for a code.
    public func showPairing(_ board: BoardName) {
        guard !staysAsItStands else { return }
        phase = .empty
        boardText = board.description
    }

    /// The menu's Unpair for a board: asks to confirm, unless the view stays as it stands.
    /// The menu brings the view forward either way.
    public func showUnpair(_ board: BoardName) {
        if !staysAsItStands { phase = .confirmUnpair(board) }
    }

    /// Whether the menu leaves the view as it stands: while work is under way, a pairing
    /// included, and while it shows a key the person still has to act on, live in the board
    /// or lost, which only the view's own buttons take away.
    private var staysAsItStands: Bool {
        switch phase {
        case .oldKeyLive, .lost, .ticketLost: true
        default: phase.isUnderWay
        }
    }

    // MARK: - Pairing

    private func askForCode() {
        guard let board = BoardName(boardText) else {
            phase = .invalidBoard(boardText)
            return
        }
        let held: [KeyEntry]
        do {
            held = try store.entries()
        } catch {
            phase = .noCode(board, message: "The Keychain did not list this Mac's keys: \(CoreMessages.redacted("\(error)"))")
            return
        }
        // A board past the most the core reads would stop it reading any: none is asked for.
        if Self.isPastTheLimit(board, held) {
            phase = .boardLimit(board)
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

    /// Hands the core the one-time link pasted in the field, and waits for its key. The field
    /// is emptied at once: the link opens the board until it is used or expires, and it is
    /// kept nowhere but in the one request that hands it to the core.
    private func pairWithLink() {
        guard let ticket = InviteTicket(boardText) else {
            phase = .invalidBoard(boardText)
            return
        }
        boardText = ""
        phase = .collecting(pairing: nil)
        Task {
            do {
                let started = try await pairing.pairTicket(base: base, ticket: ticket.value, timeout: .seconds(15))
                guard started.status == .waiting, let id = started.pairing else {
                    phase = .ticketRefused(message: started.message ?? "The core did not take the link.", used: false)
                    return
                }
                phase = .collecting(pairing: id)
                await wait(for: id, typed: nil, label: PairingPhase.linkedMachine)
            } catch {
                phase = .ticketRefused(message: CoreTrouble.describe(error), used: false)
            }
        }
    }

    /// How a pairing that went wrong ends: for a board named, or for a link's (nil).
    private func lost(_ typed: BoardName?, _ loss: KeyLoss, label: String) -> PairingPhase {
        typed.map { .lost($0, loss, label: label) } ?? .ticketLost(loss)
    }

    private func failed(_ typed: BoardName?, _ message: String) -> PairingPhase {
        typed.map { .failed($0, message: message) } ?? .ticketRefused(message: message, used: false)
    }

    /// Asks the core how the pairing ended, again each time its wait runs out, until it has.
    /// `typed`: the board the person named; nil for a one-time link's.
    private func wait(for id: String, typed: BoardName?, label: String) async {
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
                show(lost(typed, .coreStopped, label: label), whileWaitingOn: id)
                return
            } catch where CoreTrouble.coreEnded(error) {
                show(lost(typed, .coreStopped, label: label), whileWaitingOn: id)
                return
            } catch {
                show(failed(typed, CoreTrouble.describe(error)), whileWaitingOn: id)
                return
            }
        }
    }

    /// Shows how a pairing ended, unless the view moved on to something else meanwhile.
    private func show(_ next: PairingPhase, whileWaitingOn id: String) {
        switch phase {
        case .waiting(_, _, _, let shown, _), .canceling(_, _, _, let shown, _):
            if shown == id { phase = next }
        case .collecting(let shown):
            if shown == id { phase = next }
        default:
            break
        }
    }

    /// Shows that the board may hold a key nobody has, whatever the view moved on to: the
    /// person has a machine to remove. A pairing's view stays until its end, so this only
    /// matters if that ever changes; work under way keeps its own view meanwhile.
    private func showLoss(_ loss: PairingPhase, of id: String) {
        show(loss, whileWaitingOn: id)
        if phase != loss, !phase.isUnderWay { phase = loss }
    }

    private func ended(_ outcome: PairWait.Result, typed: BoardName?, label: String) async {
        switch outcome.status {
        case .paired:
            guard let key = outcome.key, let tenant = outcome.tenant, let repo = outcome.repo,
                let board = BoardName(tenant: tenant, repo: repo)
            else {
                show(failed(typed, "The core's answer held no key."), whileWaitingOn: outcome.pairing)
                return
            }
            // A key in hand is always stored and shown, whatever the view moved on to. A
            // link's board is the one it was made for.
            await keep(key, for: board, typed: typed ?? board, label: label)
        case .gone:
            if let typed {
                show(.gone(typed, message: outcome.message ?? "The board no longer knows this code."), whileWaitingOn: outcome.pairing)
            } else {
                let message = outcome.message ?? "That link has already been used or has expired."
                show(.ticketRefused(message: message, used: true), whileWaitingOn: outcome.pairing)
            }
        case .lost:
            let message = outcome.message ?? ""
            let loss: KeyLoss = outcome.unconfirmed == true ? .unconfirmed(message) : .answerLost(message)
            showLoss(lost(typed, loss, label: label), of: outcome.pairing)
        case .failed:
            show(failed(typed, outcome.message ?? "The pairing stopped."), whileWaitingOn: outcome.pairing)
        case .canceled:
            show(.empty, whileWaitingOn: outcome.pairing)
        }
    }

    /// Stores the new key as the one in use, after moving the key it replaces aside as an
    /// older one; hands the core the boards; and only then says Paired, once the older keys
    /// are revoked or kept. Nothing else touches the store meanwhile: the view says Storing.
    private func keep(_ key: String, for board: BoardName, typed: BoardName, label: String) async {
        phase = .storing(board, typed: typed)
        // A store that cannot say what it holds is not written to: a key in use it did not
        // list would be overwritten, and never revoked.
        let entries: [KeyEntry]
        do {
            entries = try store.entries()
        } catch {
            let reason = "The Keychain did not list the keys it holds: \(CoreMessages.redacted("\(error)"))"
            phase = .lost(board, .notStored(reason), label: label)
            return
        }
        // The console may have chosen a board this Mac holds no key for, past the most CC reads.
        if Self.isPastTheLimit(board, entries) {
            let reason = "This Mac holds keys for \(PairingPhase.maxBoards) boards, the most CC reads: unpair one in CC's menu first."
            phase = .lost(board, .notStored(reason), label: label)
            return
        }
        let held = entries.filter { $0.board == board }
        let current = held.first { $0.generation == 0 }
        let place = (held.map(\.generation).max() ?? 0) + 1
        if current != nil, place > KeyEntry.maxGeneration {
            let reason = "This Mac holds too many older keys for \(board): unpair the board in CC's menu first."
            phase = .lost(board, .notStored(reason), label: label)
            return
        }
        var moved: KeyEntry?
        do {
            if let current {
                let older = KeyEntry(board: board, generation: place, base: current.base)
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
        keyStored?(board)
        keysChanged?()
        // The core's refusal, or the store's failure to list, is shown with Paired.
        var unread: String?
        do {
            _ = try await pairing.boardsChanged(timeout: .seconds(10))
        } catch {
            unread = CoreTrouble.describe(error)
        }
        // The older keys: those the store held, and the one moved aside, as listed above.
        let older = (held.filter { $0.generation > 0 } + (moved.map { [$0] } ?? [])).sorted { $0.generation < $1.generation }
        if older.isEmpty {
            phase = .paired(board, typed: typed, replaced: 0, unread: unread)
        } else {
            await revoke(older, of: board, typed: typed, unread: unread)
        }
    }

    /// Whether a key for `board` would be one more board than the core reads: the store
    /// holds keys in use for that many others.
    static func isPastTheLimit(_ board: BoardName, _ entries: [KeyEntry]) -> Bool {
        let inUse = Set(entries.filter { $0.generation == 0 }.map(\.board))
        return !inUse.contains(board) && inUse.count >= PairingPhase.maxBoards
    }

    /// Revoke the older key, again. `unread` is why the core did not take the boards, when it
    /// did not: they are handed to it again first, so that it never holds a key the board
    /// has just revoked.
    private func revokeOldKeys(of board: BoardName, typed: BoardName, unread: String?) {
        let entries: [KeyEntry]
        do {
            entries = try store.entries()
        } catch {
            let message = "The Keychain did not list this Mac's keys, so nothing was revoked: \(CoreMessages.redacted("\(error)"))"
            phase = .oldKeyLive(board, typed: typed, message: message, unread: unread)
            return
        }
        let older = entries.filter { $0.board == board && $0.generation > 0 }.sorted { $0.generation < $1.generation }
        phase = .revokingOld(board, typed: typed, unread: unread)
        Task {
            var unread = unread
            if unread != nil {
                do {
                    _ = try await pairing.boardsChanged(timeout: .seconds(10))
                    unread = nil
                } catch {
                    unread = CoreTrouble.describe(error)
                }
            }
            await revoke(older, of: board, typed: typed, unread: unread)
        }
    }

    private func revoke(_ older: [KeyEntry], of board: BoardName, typed: BoardName, unread: String?) async {
        phase = .revokingOld(board, typed: typed, unread: unread)
        let failures = await revokeAndDelete(older)
        if let message = failures.first {
            phase = .oldKeyLive(board, typed: typed, message: message, unread: unread)
        } else {
            phase = .paired(board, typed: typed, replaced: older.count, unread: unread)
        }
    }

    /// Takes the code back. A poll on its way may still bring the key: the core answers once
    /// its answer has come, and until then Cancel is busy. canceled true ends the pairing
    /// here; anything else, a key included, comes through the pairing's own wait, and shows.
    private func cancelPairing() {
        guard case .waiting(let board, let code, let expiresAt, let id, let label) = phase else { return }
        phase = .canceling(board, code: code, expiresAt: expiresAt, pairing: id, label: label)
        let core = pairing
        Task {
            let answer = try? await core.pairCancel(id, timeout: .seconds(15))
            guard answer?.canceled == true, case .canceling(_, _, _, let shown, _) = phase, shown == id else { return }
            phase = .empty
        }
    }

    // MARK: - Unpairing

    private func unpair(_ board: BoardName) {
        // A store that cannot say what it holds has nothing revoked: a key it did not list
        // would stay live, and the view would say unpaired.
        let held: [KeyEntry]
        do {
            held = try store.entries().filter { $0.board == board }.sorted { $0.generation < $1.generation }
        } catch {
            let message = "The Keychain did not list this Mac's keys, so nothing was revoked: \(CoreMessages.redacted("\(error)"))"
            phase = .unpairFailed(board, message: message)
            return
        }
        phase = .unpairing(board)
        Task {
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
