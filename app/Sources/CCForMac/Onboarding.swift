import AppKit
import CCForMacUI
import CCPairing
import CCStudioModel
import Combine
import os

/// What the app says of the onboarding: when it opens and finishes, and whether its copy
/// came whole from the bundle. smoke.sh reads it.
@MainActor private let log = Logger(subsystem: "com.commitcycle.mac", category: "onboarding")

/// The onboarding's window, and what feeds it: the app's one pairing flow, through a view
/// of its own without Close, the boards with a key in use, as the Studio lists them, and
/// the app's appearance. It opens at launch while no board has a key in use, and from CC's
/// menu, Set up CC for Mac…, at its first step; on a reopen from the Dock or Finder while no
/// board has one, at the step ``ReopenWindow`` chooses. Open CC, on its last step, opens the
/// Studio and closes it.
///
/// The tools, the repositories and the world are the Studio's (CC-68): this Mac as the Studio
/// holds it, which the sessions page's open panel changes, here over the onboarding; and the
/// store of the world its switcher sets, shown in the Studio as it is picked.
@MainActor
final class AppOnboarding {
    let model: OnboardingModel
    private let window: CCOnboardingWindow
    private var boards: AnyCancellable?

    init(core: CoreModel, pairing: AppPairing, appearance: AppAppearance, windows: CCWindowController, studio: AppStudio) {
        let flow = pairing.flow
        let over: @MainActor @Sendable () -> NSWindow? = { [weak windows] in windows?.window(for: CCOnboardingPage.screen) }
        let model = OnboardingModel(
            pairing: pairing.views.view(leavingOut: [.close]), phase: flow.phase, boards: core.boardsInUse,
            appearance: appearance.store, world: studio.model.world, mac: studio.model.state.mac, defaults: .standard,
            actions: OnboardingActions(
                finish: { [weak windows, weak studio] in
                    // The Studio first, so that the app keeps a window open, and its Dock icon.
                    studio?.show()
                    windows?.close(CCOnboardingPage.screen)
                    log.notice("onboarding: finished; the Studio opened")
                },
                setAppearance: { [weak appearance] in appearance?.applied($0, in: .onboarding) },
                showWorld: { [weak studio] in studio?.showWorld($0) },
                choose: { [weak studio] in studio?.choose($0, over: over) },
                lookForPrograms: { [weak studio] in studio?.lookForPrograms() }))
        self.model = model
        window = CCOnboardingWindow(model: model, windows: windows)
        pairing.views.listen { [weak model, weak flow] in
            if let flow { model?.pairingChanged(flow.phase) }
        }
        appearance.listen(as: .onboarding) { [weak model] in model?.appearanceChanged() }
        // CC-68: each change of the Studio's state, a choice the open panel gave or a world its
        // switcher showed among them, draws the steps that show it again.
        let shown = studio.model
        shown.observe { [weak model, weak shown] in
            guard let model, let shown else { return }
            model.macChanged(shown.state.mac)
            model.worldChanged()
        }
        // CoreModel sets its boards on the main actor, and @Published hands each value on
        // where it was set, before the property holds it.
        boards = core.$boardsInUse.sink { [weak model] boards in
            MainActor.assumeIsolated { model?.paired(boards) }
        }
        if !model.copy.isComplete {
            let missing = OnboardingText.allCases.filter { model.copy.words[$0.rawValue] == nil }.map(\.rawValue)
            log.error("onboarding: Onboarding.strings lacks \(missing.joined(separator: ", "), privacy: .public)")
        }
    }

    /// At launch, with no board paired: the first step.
    func showAtLaunch() {
        window.show()
        log.notice(
            "onboarding: opened at launch, titled \(CCOnboardingPage.screen.title, privacy: .public), at step \(self.model.step.rawValue, privacy: .public) of \(OnboardingStep.allCases.count, privacy: .public), as no board is paired")
    }

    /// A reopen from the Dock or Finder while no board is paired (CC-18): the step
    /// ``ReopenWindow`` chose, the pair step once the onboarding ran to its end and the first
    /// before. An onboarding open already comes forward as it stands, at its step.
    func showOnReopen(at step: OnboardingStep) {
        let isOpen = window.window != nil
        if !isOpen { model.reopen(at: step) }
        window.show()
        log.notice(
            "onboarding: \(isOpen ? "brought forward" : "opened", privacy: .public) on a reopen, at step \(self.model.step.rawValue, privacy: .public) of \(OnboardingStep.allCases.count, privacy: .public), as no board is paired; finished before: \(self.model.isFinished, privacy: .public)")
    }

    /// CC's menu, Set up CC for Mac…: the first step again, whether or not it ran to its end
    /// before. The pairing step shows the flow as it stands.
    func showFromTheStart() {
        model.restart()
        window.show()
        log.notice("onboarding: opened from the menu, at step 1; finished before: \(self.model.isFinished, privacy: .public)")
    }
}
