import CCFixtures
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
    /// Whether a person is signed in, who confirms the code in the app (CC-41).
    public let signedIn: Bool

    public init(_ phase: PairingPhase, boardText: String = "pow/cc-app", core: CoreAvailability = .running, signedIn: Bool = false) {
        self.phase = phase
        self.boardText = boardText
        self.core = core
        self.signedIn = signedIn
    }

    public var screen: PairingScreen {
        PairingPresenter.screen(
            phase: phase, boardText: boardText, core: core, now: CCPairingStates.now,
            console: PairingFixtures.console, signedIn: signedIn)
    }

    public func perform(_ operation: PairingOperation) {}
}

/// The catalog's states of the pairing view: ``PairingFixtures``', each in the view.
enum CCPairingStates {
    static let now = PairingFixtures.now
    static let board = PairingFixtures.board
    static let label = PairingFixtures.label

    static let all: [CCCatalogState] = PairingFixtures.all.map { state in
        CCCatalogState(state.name) {
            CCPairingView(model: CCPairingFixture(state.phase, boardText: state.boardText, core: state.core, signedIn: state.signedIn))
        }
    }
}
