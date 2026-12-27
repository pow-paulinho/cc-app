import CCFixtures
import CCStudioModel
import Foundation
import SwiftUI

/// The catalog's states of the onboarding: each step, the pair step in the pairing view's
/// states, from an empty field to a key stored or a pairing stopped, with a board paired
/// before and with every board unpaired since (CC-18); the tools and the repositories found,
/// not found, chosen and refused, the repositories also being checked (CC-68); and the world
/// step with each world chosen, the appearances among them, and with a card under the pointer.
/// The pair step's view is the app's: the pairing view's fixture, seen through the flow's views
/// without Close, as the app shows it. Nothing is written, and the buttons go nowhere.
enum CCOnboardingStates {
    static let board = CCPairingStates.board
    static let now = CCPairingStates.now
    /// The boards the tools and the repositories are drawn for: pow/cc-app and pow/commitcycle.
    static let boards = OnboardingFixtures.boards

    static let all: [CCCatalogState] = [
        state("welcome", step: .welcome),
        state("pair-empty", step: .pair, phase: .empty, boardText: ""),
        state("pair-asking", step: .pair, phase: .asking(board)),
        state(
            "pair-code", step: .pair,
            phase: .waiting(
                board, code: "KX7P-M3QH", expiresAt: now + 9 * 60 + 30, pairing: "0b7e4c1a-5d2f-4e8b-9a61-3f2c7d9e1b40",
                label: CCPairingStates.label)),
        state("pair-storing-the-key", step: .pair, phase: .storing(board, typed: board)),
        state("pair-paired", step: .pair, phase: .paired(board, typed: board, replaced: 0)),
        state(
            "pair-failed", step: .pair,
            phase: .failed(board, message: "dash.commitcycle.com did not hand over a key before the code expired: ask for a new code.")),
        // Set up CC for Mac… with pow/cc-app paired before: the step names it, Continue can be
        // pressed, and the pairing view still pairs another board.
        state("pair-already-paired", step: .pair, phase: .empty, boardText: "", boards: [board]),
        // pow/cc-app unpaired in CC's menu on the last step, then Open CC: back at the pair
        // step, which says why, the flow as the menu's Unpair… left it.
        CCCatalogState("pair-no-board-any-more") {
            CCOnboardingView(model: openCCWithNoBoard())
        },
        // CC-68: claude and cycle, as the sessions page shows them.
        state("tools-found", step: .tools, boards: boards, mac: OnboardingFixtures.toolsFound),
        state("tools-not-found", step: .tools, boards: boards, mac: OnboardingFixtures.toolsNotFound),
        state("tools-chosen", step: .tools, boards: boards, mac: OnboardingFixtures.toolsChosen),
        state("tools-refused", step: .tools, boards: boards, mac: OnboardingFixtures.toolsRefused),
        // CC-68: each paired board's checkout, as its sessions page shows it.
        state("repositories-not-chosen", step: .repositories, boards: boards, mac: OnboardingFixtures.repositoriesNotChosen),
        state("repositories-chosen", step: .repositories, boards: boards, mac: OnboardingFixtures.repositoriesChosen),
        state("repositories-checking", step: .repositories, boards: boards, mac: OnboardingFixtures.repositoriesChecking),
        state("repositories-refused", step: .repositories, boards: boards, mac: OnboardingFixtures.repositoriesRefused),
        state("decisions", step: .decisions),
        // CC-68: each world chosen, beside each appearance.
        state("world-rooms", step: .world, appearance: .system, world: .rooms),
        state("world-office", step: .world, appearance: .light, world: .office),
        state("world-orbit", step: .world, appearance: .dark, world: .orbit),
        state("world-terminal", step: .world, appearance: .system, world: .terminal),
        // Rooms and System chosen, and Dark under the pointer, as it is while pressed too.
        CCCatalogState("world-hover") {
            CCOnboardingView(model: model(step: .world, appearance: .system))
                .environment(\.onboardingCardUnderPointer, .appearance(.dark))
        },
    ]

    /// An onboarding at a step, its pairing in a phase, with these boards paired, holding an
    /// appearance and a world, on a Mac set up as `mac` says.
    @MainActor static func model(
        step: OnboardingStep, phase: PairingPhase = .empty, boardText: String = "pow/cc-app", boards: [BoardName] = [],
        appearance: Appearance = .system, world: World = .rooms, mac: MacSetup = OnboardingFixtures.toolsFound
    ) -> OnboardingModel {
        let views = PairingViews(CCPairingFixture(phase, boardText: boardText))
        return OnboardingModel(
            pairing: views.view(leavingOut: [.close]), phase: phase, boards: boards, appearance: AppearanceStore(holding: appearance),
            world: WorldStore(holding: world), mac: mac, defaults: nil, actions: .none, step: step)
    }

    /// The last step after pow/cc-app was unpaired in CC's menu, and Open CC pressed: the
    /// machine itself takes it back to the pair step.
    @MainActor static func openCCWithNoBoard() -> OnboardingModel {
        let onboarding = model(step: .world, phase: .unpaired(board))
        onboarding.next()
        return onboarding
    }

    private static func state(
        _ name: String, step: OnboardingStep, phase: PairingPhase = .empty, boardText: String = "pow/cc-app",
        boards: [BoardName] = [], appearance: Appearance = .system, world: World = .rooms,
        mac: MacSetup = OnboardingFixtures.toolsFound
    ) -> CCCatalogState {
        CCCatalogState(name) {
            CCOnboardingView(
                model: model(
                    step: step, phase: phase, boardText: boardText, boards: boards, appearance: appearance, world: world, mac: mac))
        }
    }
}
