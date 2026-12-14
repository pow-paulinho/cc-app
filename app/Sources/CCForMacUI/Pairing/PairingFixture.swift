import CCStudioModel
import Foundation
import SwiftUI

/// The pairing view held in one state, with fixture data: what the catalog draws. Its
/// field takes typing, and its buttons do nothing.
@MainActor
public final class CCPairingFixture: PairingViewModel {
    public let phase: PairingPhase
    public let core: CoreAvailability
    public var boardText: String {
        didSet { onChange?() }
    }
    public var onChange: (@MainActor () -> Void)?

    public init(_ phase: PairingPhase, boardText: String = "pow/cc-app", core: CoreAvailability = .running) {
        self.phase = phase
        self.boardText = boardText
        self.core = core
    }

    public var screen: PairingScreen {
        PairingPresenter.screen(phase: phase, boardText: boardText, core: core, now: CCPairingStates.now)
    }

    public func perform(_ operation: PairingOperation) {}
}

/// The catalog's states of the pairing view: every phase of a pairing, and the view with
/// no core, with the fixture data a reviewer needs to see each.
enum CCPairingStates {
    /// The time the fixtures are drawn at: the code's minutes are counted from it.
    static let now = Date(timeIntervalSince1970: 1_796_000_000)
    static let board = BoardName(tenant: "pow", repo: "cc-app")!
    static let label = "CC for Mac · Mac15,6 · 2026-11-30"
    static let noAnswer = "dash.commitcycle.com answered 503, and nothing was sent again."
    /// What the core says when this Mac is offline as it asks for a code (CC-17): the board
    /// client's words, never a JavaScript error's name.
    static let offline = "Could not reach dash.commitcycle.com: this Mac could not look up its address, and nothing was sent again."

    static let all: [CCCatalogState] = [
        state("empty", .empty, boardText: ""),
        state("not-a-board", .invalidBoard("pow"), boardText: "pow"),
        state("twenty-boards", .boardLimit(board)),
        state("asking", .asking(board)),
        state("no-code", .noCode(board, message: "Too many attempts from here. Wait a minute and try again.")),
        state("no-code-offline", .noCode(board, message: offline)),
        state(
            "code",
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
    ]

    private static func state(
        _ name: String, _ phase: PairingPhase, boardText: String = "pow/cc-app", core: CoreAvailability = .running
    ) -> CCCatalogState {
        CCCatalogState(name) { CCPairingView(model: CCPairingFixture(phase, boardText: boardText, core: core)) }
    }
}
