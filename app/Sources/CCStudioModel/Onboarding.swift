import Foundation

/// The onboarding's six steps, in their order (CC-68): what CC for Mac is, pairing a board, the
/// tools CC runs on this Mac, each paired board's checkout on it, how decisions work, and the
/// world the Studio opens in, beside the appearance. Each is a page of the onboarding's window.
/// Only pairing is needed to continue.
public enum OnboardingStep: Int, CaseIterable, Sendable {
    case welcome = 1
    case pair
    /// claude and cycle, as each board's Agent sessions page shows them (CC-57).
    case tools
    /// Each paired board's checkout on this Mac, as its Agent sessions page shows it (CC-57).
    case repositories
    case decisions
    /// Rooms, Office, Orbit or Terminal (CC-50), beside System, Light or Dark.
    case world

    /// The step's short name, as the catalog's pictures and the app's log name it.
    public var name: String {
        switch self {
        case .welcome: "welcome"
        case .pair: "pair"
        case .tools: "tools"
        case .repositories: "repositories"
        case .decisions: "decisions"
        case .world: "world"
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
/// onboarding and opens the Studio, apply an appearance to every window, show a world in the
/// Studio, and open the open panel of a tool or a checkout (CC-68). Pairing is the pairing flow's
/// own; the onboarding hosts its view.
public struct OnboardingActions: Sendable {
    /// Open CC, on the last step: closes the onboarding's window and opens the Studio's.
    public var finish: @MainActor @Sendable () -> Void
    /// Applies an appearance to every window of the app, at once.
    public var setAppearance: @MainActor @Sendable (Appearance) -> Void
    /// Shows a world in the Studio, as its switcher does (CC-50): the Studio's model keeps it and
    /// shows it, whether its window is open or not, so Open CC opens the Studio in it (CC-68).
    public var showWorld: @MainActor @Sendable (World) -> Void
    /// Choose… on the tools or the repositories (CC-68): the sessions page's open panel, over the
    /// onboarding, whose choice the app checks and keeps as the page's (CC-57).
    public var choose: @MainActor @Sendable (MacChoice) -> Void
    /// Looks for claude and cycle again in their usual places, with a stat, as the Studio's
    /// window does as it opens and comes forward (CC-57): as the tools show, one installed since
    /// is found (CC-68).
    public var lookForPrograms: @MainActor @Sendable () -> Void

    public init(
        finish: @escaping @MainActor @Sendable () -> Void, setAppearance: @escaping @MainActor @Sendable (Appearance) -> Void,
        showWorld: @escaping @MainActor @Sendable (World) -> Void = { _ in },
        choose: @escaping @MainActor @Sendable (MacChoice) -> Void = { _ in },
        lookForPrograms: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        self.finish = finish
        self.setAppearance = setAppearance
        self.showWorld = showWorld
        self.choose = choose
        self.lookForPrograms = lookForPrograms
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
/// every press here; the app hands it the pairing's phase, the boards with a key in use, and
/// this Mac's programs and checkouts as the Studio holds them (CC-68).
///
/// What a person enters stays as they go back and forth, because none of it is the
/// onboarding's: the board's name is the pairing flow's, which neither Back nor Continue
/// touches; claude, cycle and the checkouts are chosen through the sessions page's open panel
/// and kept where the page keeps them (``MacSetupStore``); the world is the store the Studio's
/// switcher sets, and the appearance the one the Studio's control and CC's menu set. Open CC,
/// on the last step, writes ``AppDefaults/onboardingFinished`` and asks the app to close the
/// onboarding and open the Studio. That flag is all the onboarding keeps of its own, and a
/// second run starts from what the other stores kept.
@MainActor
public final class OnboardingModel {
    /// The step shown. As the tools show, the app looks for claude and cycle again.
    public private(set) var step: OnboardingStep {
        didSet {
            guard step != oldValue else { return }
            onStepChange?(step)
            onChange?()
            if step == .tools { actions.lookForPrograms() }
        }
    }
    /// The pairing view the pair step hosts: CC-5's, of the app's one pairing flow.
    public let pairing: any PairingViewModel
    /// The appearance chosen: the app's one store, which the Studio and CC's menu share.
    public let appearance: AppearanceStore
    /// The world chosen (CC-68): the app's one store, which the Studio's switcher sets (CC-50).
    public let world: WorldStore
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
    /// What the app knows of this Mac for its sessions, as the Studio holds it and the sessions
    /// page shows it (CC-57): each board's checkout, where claude and cycle are, the choices the
    /// core is checking and the last one refused of each. The tools and the repositories show it.
    public private(set) var mac: MacSetup

    private let defaults: UserDefaults?
    private let actions: OnboardingActions
    /// Continue, Open CC or a reopen brought the person back to the pair step with no board:
    /// the step says why, while no board is paired, until Set up CC for Mac… starts again.
    private var broughtBack = false
    /// The world the window last drew as chosen: a change of the Studio's draws it again only
    /// when its world is another.
    private var shownWorld: World

    /// - Parameters:
    ///   - world: the app's store of the world chosen, the Studio's own; without one, the world
    ///     is held in memory only, as the catalog's and tests' are.
    ///   - mac: this Mac as the Studio holds it when the onboarding opens.
    ///   - defaults: where Open CC writes that the onboarding ran to its end: the app's,
    ///     `.standard`; nil for the catalog's fixtures, which write nothing.
    public init(
        pairing: any PairingViewModel, phase: PairingPhase = .empty, boards: [BoardName] = [],
        appearance: AppearanceStore, world: WorldStore? = nil, mac: MacSetup = MacSetup(), copy: OnboardingCopy = .shared,
        defaults: UserDefaults?, actions: OnboardingActions, step: OnboardingStep = .welcome
    ) {
        let world = world ?? WorldStore(holding: .rooms)
        self.pairing = pairing
        self.pairingPhase = phase
        self.boards = boards
        self.mac = mac
        self.appearance = appearance
        self.world = world
        self.shownWorld = world.world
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

    // MARK: - The world and the appearance

    /// Picks a world (CC-68): kept in the store the Studio's switcher sets, under the world's own
    /// key, and shown in the Studio at once, so that Open CC opens it there.
    public func choose(_ choice: World) {
        world.world = choice
        shownWorld = choice
        actions.showWorld(choice)
        onChange?()
    }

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

    /// The Studio's state changed, its world perhaps, chosen in its switcher: the view draws the
    /// choice again, once, when the world the store holds is another than the one it drew.
    public func worldChanged() {
        guard world.world != shownWorld else { return }
        shownWorld = world.world
        onChange?()
    }

    // MARK: - The tools and the repositories (CC-68)

    /// Choose… on a row of the tools or the repositories: the app opens the sessions page's open
    /// panel over the onboarding, and checks and keeps the choice as the page does. A choice the
    /// core is still checking opens nothing, as on the page.
    public func choose(_ choice: MacChoice) {
        guard mac.checking[choice] == nil else { return }
        actions.choose(choice)
    }

    /// This Mac as the Studio holds it now: drawn again when it changed.
    public func macChanged(_ mac: MacSetup) {
        guard mac != self.mac else { return }
        self.mac = mac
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
