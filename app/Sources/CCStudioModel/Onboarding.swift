import Foundation

/// The onboarding's four steps, in their order: what CC for Mac is, pairing a board, how
/// decisions work, and the appearance. Each is a page of the onboarding's window.
public enum OnboardingStep: Int, CaseIterable, Sendable {
    case welcome = 1
    case pair
    case decisions
    case appearance

    /// The step's short name, as the catalog's pictures and the app's log name it.
    public var name: String {
        switch self {
        case .welcome: "welcome"
        case .pair: "pair"
        case .decisions: "decisions"
        case .appearance: "appearance"
        }
    }

    /// The step before this one; none before the first.
    public var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }
    /// The step after this one; none after the last.
    public var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
}

/// The window the app opens at launch: the Studio while the Keychain holds a board's key,
/// and the onboarding while it holds none, whether or not the onboarding ran before.
public enum LaunchWindow: String, Sendable {
    case studio, onboarding

    /// The window for a launch with these boards paired.
    public init(boards: [BoardName]) {
        self = boards.isEmpty ? .onboarding : .studio
    }
}

/// The window a reopen from the Dock or Finder opens (CC-18): the Studio while a board has a
/// key in use; while none has, the onboarding instead of an empty Studio, at the pair step
/// if it ran to its end before, which then says this Mac is no longer paired, and at the
/// first step if it never did.
public enum ReopenWindow: Equatable, Sendable {
    case studio
    case onboarding(OnboardingStep)

    /// The window for a reopen with these boards paired, the onboarding finished or not.
    public init(boards: [BoardName], onboardingFinished: Bool) {
        if !boards.isEmpty {
            self = .studio
        } else {
            self = .onboarding(onboardingFinished ? .pair : .welcome)
        }
    }

    /// The window, as the app's log names it: "the Studio", "the onboarding at step 2".
    public var name: String {
        switch self {
        case .studio: "the Studio"
        case .onboarding(let step): "the onboarding at step \(step.rawValue)"
        }
    }
}

/// What the pair step says of this Mac's boards, under the pairing view, in one line (CC-18).
public enum OnboardingBoardsLine: Equatable, Sendable {
    /// The boards with a key in use, paired before the step showed them: through Set up CC for
    /// Mac…, or with Pair another board. Once the pairing view says Paired, it says it alone.
    case pairedWith([BoardName])
    /// No board has a key in use any more: every board was unpaired past the pair step, and
    /// Continue, Open CC or a reopen brought the person back to it.
    case noLongerPaired
}

/// Everything the onboarding asks of the app, and nothing else: open CC, which closes the
/// onboarding and opens the Studio, and apply an appearance to every window. Pairing is the
/// pairing flow's own; the onboarding hosts its view.
public struct OnboardingActions: Sendable {
    /// Open CC, on the last step: closes the onboarding's window and opens the Studio's.
    public var finish: @MainActor @Sendable () -> Void
    /// Applies an appearance to every window of the app, at once.
    public var setAppearance: @MainActor @Sendable (Appearance) -> Void

    public init(
        finish: @escaping @MainActor @Sendable () -> Void, setAppearance: @escaping @MainActor @Sendable (Appearance) -> Void
    ) {
        self.finish = finish
        self.setAppearance = setAppearance
    }

    /// Actions that do nothing: the catalog's, whose buttons go nowhere.
    public static let none = OnboardingActions(finish: {}, setAppearance: { _ in })
}

/// The footer every step has: where the person is, Back, and Continue or, on the last step,
/// Open CC, the window's default button. While Continue cannot be pressed, the footer says
/// why beside it. Words by their keys in the onboarding's copy.
public struct OnboardingFooter: Equatable, Sendable {
    public let step: OnboardingStep
    /// Back, on every step but the first.
    public let back: OnboardingText?
    /// Continue, or Open CC on the last step.
    public let next: OnboardingText
    public let nextEnabled: Bool
    /// Whether Continue is drawn as the window's one primary button: always, but on the pair
    /// step while the pairing view draws a primary button of its own.
    public let nextIsPrimary: Bool
    /// Why Continue cannot be pressed, while it cannot.
    public let reason: OnboardingText?
}

/// The onboarding's step machine: the step shown, what was entered, whether Continue can
/// be pressed and why not, and what Back and Continue do. The views lay it out and hand
/// every press here; the app hands it the pairing's phase and the boards with a key in use.
///
/// What a person enters stays as they go back and forth: the board's name is the pairing
/// flow's, which neither Back nor Continue touches, and the appearance is the app's one
/// store. Open CC, on the last step, writes ``AppDefaults/onboardingFinished`` and asks the
/// app to close the onboarding and open the Studio. That flag and the appearance are all
/// the onboarding keeps.
@MainActor
public final class OnboardingModel {
    /// The step shown.
    public private(set) var step: OnboardingStep {
        didSet {
            guard step != oldValue else { return }
            onStepChange?(step)
            onChange?()
        }
    }
    /// The pairing view the pair step hosts: CC-5's, of the app's one pairing flow.
    public let pairing: any PairingViewModel
    /// The appearance chosen: the app's one store, which the Studio and CC's menu share.
    public let appearance: AppearanceStore
    /// Every word the onboarding shows.
    public let copy: OnboardingCopy
    /// Called after every change of what the window shows: the view's, to draw it again.
    public var onChange: (@MainActor () -> Void)?
    /// Called with the new step each time the step changes, before the view hears of it:
    /// the window's, which gives the pair step's board field the focus.
    public var onStepChange: (@MainActor (OnboardingStep) -> Void)?

    /// Where the pairing stands, as its flow said last.
    public private(set) var pairingPhase: PairingPhase
    /// The boards the Keychain holds a key in use for, as the app said last: those the core
    /// reads and the Studio lists. A board with only an older key is not one of them.
    public private(set) var boards: [BoardName]

    private let defaults: UserDefaults?
    private let actions: OnboardingActions
    /// Continue, Open CC or a reopen brought the person back to the pair step with no board:
    /// the step says why, while no board is paired, until Set up CC for Mac… starts again.
    private var broughtBack = false

    /// - Parameters:
    ///   - defaults: where Open CC writes that the onboarding ran to its end: the app's,
    ///     `.standard`; nil for the catalog's fixtures, which write nothing.
    public init(
        pairing: any PairingViewModel, phase: PairingPhase = .empty, boards: [BoardName] = [],
        appearance: AppearanceStore, copy: OnboardingCopy = .shared, defaults: UserDefaults?,
        actions: OnboardingActions, step: OnboardingStep = .welcome
    ) {
        self.pairing = pairing
        self.pairingPhase = phase
        self.boards = boards
        self.appearance = appearance
        self.copy = copy
        self.defaults = defaults
        self.actions = actions
        self.step = step
    }

    // MARK: - Continue and Back

    /// Whether a board's key is collected: the pairing stored one, or the Keychain held one
    /// already. Nothing pressed in the onboarding makes it so, and while the key the board
    /// handed over is still being stored, it is not yet.
    public var keyCollected: Bool {
        if pairingPhase.keyIsStored { return true }
        if case .storing = pairingPhase { return false }
        return !boards.isEmpty
    }

    /// Whether Continue, or Open CC, can be pressed now: on the pair step, only once a
    /// board's key is collected. Past it, always: with no board paired any more, they take
    /// the person back to the pair step.
    public var canContinue: Bool {
        step != .pair || keyCollected
    }

    /// Whether this Mac holds a board's key: one in use, or the one the pairing just stored.
    public var hasBoard: Bool {
        pairingPhase.keyIsStored || !boards.isEmpty
    }

    /// What the pair step says of this Mac's boards, if anything: the boards it is paired
    /// with, while the pairing view does not say Paired itself; or, with none, that it is no
    /// longer paired, once Continue, Open CC or a reopen brought the person back. Nothing on
    /// the other steps.
    public var boardsLine: OnboardingBoardsLine? {
        guard step == .pair, !pairingPhase.keyIsStored else { return nil }
        if !boards.isEmpty { return .pairedWith(boards) }
        return broughtBack ? .noLongerPaired : nil
    }

    /// Whether Continue is the window's one primary button. On the pair step, the pairing
    /// view draws a primary button of its own in most phases, Ask for a code or Open Connect
    /// a machine, and a window has one: Continue is the primary only where the view draws
    /// none, as once it is paired, or where the view's is disabled and Continue is not.
    public var continueIsPrimary: Bool {
        guard step == .pair else { return true }
        let primary = pairing.screen.actions.filter { $0.role == .primary }
        if primary.contains(where: \.enabled) { return false }
        return primary.isEmpty || canContinue
    }

    /// Whether Return presses Continue: wherever the focus is, while Continue is the primary
    /// button and can be pressed. Otherwise Return is the pairing view's, as in its own
    /// window: in the board's field it asks for a code.
    public var returnPressesContinue: Bool {
        canContinue && continueIsPrimary
    }

    /// The footer of the step shown.
    public var footer: OnboardingFooter {
        OnboardingFooter(
            step: step, back: step.previous == nil ? nil : .footerBack,
            next: step.next == nil ? .footerOpen : .footerContinue, nextEnabled: canContinue,
            nextIsPrimary: continueIsPrimary, reason: canContinue ? nil : .footerPairFirst)
    }

    /// Continue: the next step, once ``canContinue``. On the last step, Open CC: the flag
    /// goes into the app's defaults, then the app closes the onboarding and opens the Studio.
    /// Past the pair step with no board paired any more, both go back to the pair step
    /// instead, which says why, and nothing is written.
    public func next() {
        guard canContinue else { return }
        if step.rawValue > OnboardingStep.pair.rawValue, !hasBoard {
            broughtBack = true
            step = .pair
        } else if let next = step.next {
            step = next
        } else {
            defaults?.set(true, forKey: AppDefaults.onboardingFinished)
            actions.finish()
        }
    }

    /// Back: the step before, keeping everything entered. Nothing on the first step.
    public func back() {
        if let previous = step.previous { step = previous }
    }

    /// The menu's Set up CC for Mac…: the first step again, whether or not the onboarding
    /// ran to its end before. What was entered stays.
    public func restart() {
        broughtBack = false
        step = .welcome
    }

    /// A reopen from the Dock or Finder while no board is paired (``ReopenWindow``): the
    /// onboarding at `step`. A reopen opens the pair step only once the onboarding ran to its
    /// end, with a board paired, so there the step says this Mac is no longer paired.
    public func reopen(at step: OnboardingStep) {
        if step == .pair { broughtBack = true }
        if self.step == step {
            onChange?()
        } else {
            self.step = step
        }
    }

    /// Whether the onboarding ran to its end, as the app's defaults say.
    public var isFinished: Bool {
        defaults?.bool(forKey: AppDefaults.onboardingFinished) ?? false
    }

    // MARK: - The appearance

    /// Picks an appearance: kept in the store, and applied by the app to every window at once.
    public func choose(_ choice: Appearance) {
        appearance.appearance = choice
        actions.setAppearance(choice)
        onChange?()
    }

    /// The appearance was set elsewhere, in the Studio or in CC's menu: the view draws the
    /// choice again.
    public func appearanceChanged() {
        onChange?()
    }

    // MARK: - What the app hands the onboarding

    /// Where the pairing stands, after each change of the flow. The footer is drawn again
    /// even when the phase is the same: a name typed in the field changes no phase, and
    /// makes Ask for a code the window's primary button, in Continue's place.
    public func pairingChanged(_ phase: PairingPhase) {
        pairingPhase = phase
        onChange?()
    }

    /// The boards the Keychain holds a key in use for.
    public func paired(_ boards: [BoardName]) {
        guard boards != self.boards else { return }
        self.boards = boards
        onChange?()
    }
}
