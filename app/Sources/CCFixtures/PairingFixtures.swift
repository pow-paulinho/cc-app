import CCStudioModel
import Foundation

/// The pairing view's states: every phase of a pairing, and the view with no core, with the
/// fixture data a reviewer needs to see each. Foundation only: the catalog draws them, and
/// the link test runs the pairing presenter over them on Linux.
public enum PairingFixtures {
    /// One state: its name, the flow's phase, what the field holds, and the core.
    public struct State: Sendable {
        public let name: String
        public let phase: PairingPhase
        public let boardText: String
        public let core: CoreAvailability
        /// Whether a person is signed in, who confirms the code in the app (CC-41).
        public var signedIn = false
    }

    /// The time the fixtures are drawn at: the code's minutes are counted from it.
    public static let now = Date(timeIntervalSince1970: 1_796_000_000)
    public static let board = BoardName(tenant: "pow", repo: "cc-app")!
    public static let label = "CC for Mac · Mac15,6 · 2026-11-30"
    static let noAnswer = "dash.commitcycle.com answered 503, and nothing was sent again."
    /// What the core says when this Mac is offline as it asks for a code (CC-17): the board
    /// client's words, never a JavaScript error's name.
    static let offline = "Could not reach dash.commitcycle.com: this Mac could not look up its address, and nothing was sent again."

    public static let all: [State] = [
        state("empty", .empty, boardText: ""),
        state("not-a-board", .invalidBoard("pow"), boardText: "pow"),
        state("twenty-boards", .boardLimit(board)),
        state("asking", .asking(board)),
        state("no-code", .noCode(board, message: "Too many attempts from here. Wait a minute and try again.")),
        state("no-code-offline", .noCode(board, message: offline)),
        state(
            "code",
            .waiting(board, code: "KX7P-M3QH", expiresAt: now + 9 * 60 + 30, pairing: "0b7e4c1a-5d2f-4e8b-9a61-3f2c7d9e1b40", label: label)),
        // CC-41: signed in, the code is confirmed in the app, behind Touch ID.
        signedIn(
            "code-signed-in",
            .waiting(board, code: "KX7P-M3QH", expiresAt: now + 9 * 60 + 30, pairing: "0b7e4c1a-5d2f-4e8b-9a61-3f2c7d9e1b40", label: label)),
        state(
            "canceling",
            .canceling(board, code: "KX7P-M3QH", expiresAt: now + 9 * 60 + 30, pairing: "0b7e4c1a-5d2f-4e8b-9a61-3f2c7d9e1b40", label: label)),
        state("storing-the-key", .storing(board, typed: board)),
        state("paired", .paired(board, typed: board, replaced: 0)),
        state("paired-core-did-not-take-it", .paired(board, typed: board, replaced: 0, unread: "CC's core did not answer in time.")),
        state("revoking-the-older-key", .revokingOld(board, typed: board)),
        state("older-key-still-live", .oldKeyLive(board, typed: board, message: noAnswer)),
        state("code-gone", .gone(board, message: "That pairing expired — codes last 10 minutes. Run it again.")),
        state("answer-lost", .lost(board, .answerLost("That pairing was already collected."), label: label)),
        state(
            "answer-maybe-lost",
            .lost(
                board,
                .unconfirmed(
                    "A poll of dash.commitcycle.com got no answer the core could read, so the board may have made a key that never arrived. Then the pairing was canceled."
                ), label: label)),
        state("key-lost-with-the-core", .lost(board, .coreStopped, label: label)),
        state(
            "key-not-stored",
            .lost(board, .notStored("The Keychain answered -25308: User interaction is not allowed."), label: label)),
        state(
            "pairing-stopped",
            .failed(board, message: "dash.commitcycle.com did not hand over a key before the code expired: ask for a new code.")),
        state("unpair", .confirmUnpair(board)),
        state("unpairing", .unpairing(board)),
        state("unpair-failed", .unpairFailed(board, message: noAnswer)),
        state("unpaired", .unpaired(board)),
        state(
            "core-not-running", .empty,
            core: .notRunning(
                "The core stopped (status 3): cc-core: something broke. It was started again 3 times in a minute, and CC for Mac stopped trying."
            )),
        // A one-time link from the console's From the board (CC-36).
        state("link-pasted", .empty, boardText: "cycle connect \(link)"),
        state("link-not-whole", .invalidBoard("cycle connect pair_3f9c"), boardText: "cycle connect pair_3f9c"),
        state("collecting-the-key", .collecting(pairing: "7d1e9a40-2c6b-4f3e-8a15-9b0c4d2e6f71"), boardText: ""),
        state(
            "link-used",
            .ticketRefused(message: "That link has already been used or has expired. Mint a new one from the board.", used: true),
            boardText: ""),
        state(
            "link-refused", .ticketRefused(message: "That link is not a connection invite. Copy it again from the board.", used: false),
            boardText: ""),
        state("link-key-lost", .ticketLost(.answerLost("That pairing was already collected.")), boardText: ""),
    ]

    /// A one-time link as the console gives it, made up: it opens no board.
    public static let link = "pair_3f9c2a7d1e8b4c6a9d0e5f1a2b3c4d5e"

    private static func state(
        _ name: String, _ phase: PairingPhase, boardText: String = "pow/cc-app", core: CoreAvailability = .running
    ) -> State {
        State(name: name, phase: phase, boardText: boardText, core: core)
    }

    /// A state with a person signed in (CC-41).
    private static func signedIn(_ name: String, _ phase: PairingPhase) -> State {
        var state = state(name, phase)
        state.signedIn = true
        return state
    }

    /// The console the fixtures' words name, where the code is typed without signing in.
    public static let console = StudioLinks(base: "https://dash.commitcycle.com")
}
