import Foundation

/// Where a pairing stands: everything the pairing view shows comes from this, through
/// ``PairingPresenter``.
public enum PairingPhase: Equatable, Sendable {
    /// Nothing under way: the board's name, and Ask for a code.
    case empty
    /// What the person typed is not a board's name.
    case invalidBoard(String)
    /// This Mac holds keys in use for as many other boards as CC reads, ``maxBoards``: one
    /// is to be unpaired before this one is paired.
    case boardLimit(BoardName)
    /// POST /v1/pair is on its way.
    case asking(BoardName)
    /// The board gave no code: its words, or the core's.
    case noCode(BoardName, message: String)
    /// The code, shown while the core asks the board every 2 seconds whether it was typed.
    /// `label` is what the console will call this Mac.
    case waiting(BoardName, code: String, expiresAt: Date, pairing: String, label: String)
    /// Cancel was pressed: the core stops asking, and waits for a poll on its way, whose
    /// answer may carry the key.
    case canceling(BoardName, code: String, expiresAt: Date, pairing: String, label: String)
    /// The board handed over the key, for the board the console chose: it goes into the
    /// Keychain, and the core is handed the boards again.
    case storing(BoardName, typed: BoardName)
    /// The key is in the Keychain. `typed` is the board the person named, which the
    /// console may have changed; `replaced`, how many older keys the board revoked;
    /// `unread`, why the core did not take the boards again, when it did not.
    case paired(BoardName, typed: BoardName, replaced: Int, unread: String? = nil)
    /// The key is in the Keychain, and the older ones are being revoked. `unread`, as for
    /// ``paired(_:typed:replaced:unread:)``.
    case revokingOld(BoardName, typed: BoardName, unread: String? = nil)
    /// The key is in the Keychain, and the board did not revoke the older one: both are kept.
    /// `unread`, as for ``paired(_:typed:replaced:unread:)``.
    case oldKeyLive(BoardName, typed: BoardName, message: String, unread: String? = nil)
    /// 410: the code expired, or the board does not know it.
    case gone(BoardName, message: String)
    /// The board may have made a key that never reached the Keychain: the machine named
    /// `label` is to be removed in the console.
    case lost(BoardName, KeyLoss, label: String)
    /// Something else ended the pairing.
    case failed(BoardName, message: String)
    /// Unpair, to confirm.
    case confirmUnpair(BoardName)
    case unpairing(BoardName)
    /// The board did not revoke a key: it stays in the Keychain.
    case unpairFailed(BoardName, message: String)
    /// The board revoked every key, or held none of them open, and the Keychain holds none.
    case unpaired(BoardName)
    /// A one-time link from the console's From the board was pasted in the field (CC-36):
    /// the core collects the key it holds, once. `pairing`: the core's name for it, once the
    /// core took the link. The board is the one the link was made for, unknown until the key
    /// comes; it is then stored as a code's is, and the phases from ``storing(_:typed:)`` on
    /// are the same.
    case collecting(pairing: String?)
    /// The link gave no key: the board's words, or the core's. `used`: the board no longer
    /// knows it, used or expired.
    case ticketRefused(message: String, used: Bool)
    /// The board may have made a key for the link that never reached the Keychain: the
    /// machine it made is to be removed in the console.
    case ticketLost(KeyLoss)

    /// The most boards CC reads: the core takes at most 20 in boards.set
    /// (core/src/protocol/messages.ts, MAX_BOARDS).
    public static let maxBoards = 20

    /// What the console calls a machine paired with a one-time link, which names none: the
    /// board's own word (pow/commitcycle apps/api/src/pairing.ts).
    public static let linkedMachine = "a machine"

    /// The board the phase is about, if it is about one.
    public var board: BoardName? {
        switch self {
        case .empty, .invalidBoard: nil
        case .boardLimit(let board), .asking(let board), .noCode(let board, _), .waiting(let board, _, _, _, _),
            .canceling(let board, _, _, _, _), .storing(let board, _), .paired(let board, _, _, _),
            .revokingOld(let board, _, _), .oldKeyLive(let board, _, _, _), .gone(let board, _), .lost(let board, _, _),
            .failed(let board, _), .confirmUnpair(let board), .unpairing(let board), .unpairFailed(let board, _),
            .unpaired(let board):
            board
        case .collecting, .ticketRefused, .ticketLost: nil
        }
    }

    /// Whether work is under way that only its own end may leave: asking for a code, waiting
    /// for it to be typed, canceling, storing the key, revoking keys.
    public var isUnderWay: Bool {
        switch self {
        case .asking, .waiting, .canceling, .storing, .revokingOld, .unpairing: true
        case .collecting: true
        default: false
        }
    }

    /// Whether the key the board handed over is in the Keychain: paired, revoking the older
    /// keys, or keeping an older one the board did not revoke. What enables the onboarding's
    /// Continue (CC-15).
    public var keyIsStored: Bool {
        switch self {
        case .paired, .revokingOld, .oldKeyLive: true
        default: false
        }
    }
}

/// How a key the board made can fail to reach the Keychain.
public enum KeyLoss: Equatable, Sendable {
    /// The board's 410 "already collected": it made the key, and its answer never arrived.
    case answerLost(String)
    /// The core stopped while it waited, and whatever it held went with it.
    case coreStopped
    /// This Mac did not keep the key: why, as a sentence that names this Mac or the Keychain.
    case notStored(String)
    /// The core could not say: a poll went unanswered, and the pairing then ended before the
    /// board said whether it made the key. The core's words.
    case unconfirmed(String)
}

/// Whether the core can be asked anything.
public enum CoreAvailability: Equatable, Sendable {
    case running
    /// No core runs: the supervisor's reason.
    case notRunning(String)
}

/// What the person can do in the pairing view.
public enum PairingOperation: Hashable, Sendable {
    case askForCode
    /// Confirms the code in the app, with the person's session, through the confirmation
    /// sheet (CC-41): the console's Connect a machine went with it.
    case confirmCode
    /// Opens the board's Machines in the Studio, where a lost key is revoked (CC-41).
    case openMachines
    /// Stops waiting for the code.
    case cancelPairing
    case pairAnother
    /// Revokes the older keys again.
    case revokeOldKeys
    case unpair
    /// Leaves Unpair without unpairing.
    case keepPaired
    case close
    /// Pairs with the one-time link pasted in the field (CC-36).
    case pairWithLink
}

/// What the pairing view draws and what its buttons do: the app's `PairingFlow` (in
/// CCPairing), or a fixed state of the catalog's.
@MainActor
public protocol PairingViewModel: AnyObject {
    /// The screen to draw now.
    var screen: PairingScreen { get }
    /// What the board's field holds.
    var boardText: String { get set }
    /// Does what a button does.
    func perform(_ operation: PairingOperation)
    /// Called after every change of the screen: the view's, to draw it again.
    var onChange: (@MainActor () -> Void)? { get set }
    /// Says the screen's announcement through `post`, as a view sees it change: a flow shown
    /// in more than one view says it once for all of them.
    func announce(_ text: String?, asAlert: Bool, through post: @MainActor (_ text: String, _ asAlert: Bool) -> Void)
}

extension PairingViewModel {
    /// A model shown in one view says each announcement that view sees.
    public func announce(_ text: String?, asAlert: Bool, through post: @MainActor (_ text: String, _ asAlert: Bool) -> Void) {
        guard let text, !text.isEmpty else { return }
        post(text, asAlert)
    }
}
