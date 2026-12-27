import CCBoardView
import CCSessions
import Foundation

/// What the Studio's view draws, and what its controls do: the app's ``StudioModel``, or a
/// catalog fixture held in one state.
@MainActor
public protocol StudioViewModel: AnyObject {
    /// The window's content now.
    var screen: StudioScreen { get }
    /// The nine things the window's controls do.
    var actions: StudioActions { get }
    /// Shows a board's room: the window's own way between its boards, which leaves it for
    /// nothing.
    func select(_ board: BoardName)
    /// Lists more of a board's room's lists, in place: 'Show 30 more'.
    func showMore(_ list: BoardView.GrowingList, of board: BoardName)
    /// Goes back from the page shown, to the page under it or the room: Back, ⌘[ and Escape.
    func back()
    /// Narrows a board's Board page to the filters a person chose (CC-31): the window's own
    /// way through the board's lists, which writes nothing.
    func filter(_ board: BoardName, _ filters: BoardList.Filters)
    /// Turns a list to one of its pages, as its Previous and Next do (CC-72): a column of the
    /// Board page, or a page's list. The window's own way through what the core holds, which
    /// writes nothing.
    func turn(_ turn: ListTurn)
    /// Called after every change of the screen: the view's, to draw it again.
    var onChange: (@MainActor () -> Void)? { get set }
}

extension StudioViewModel {
    /// A model that shows no page has none to go back from.
    public func back() {}

    /// A model that shows no Board page has nothing to filter.
    public func filter(_ board: BoardName, _ filters: BoardList.Filters) {}

    /// A model that shows no list a page at a time has none to turn (CC-72).
    public func turn(_ turn: ListTurn) {}
}

/// The Studio's model: it holds what the app hands it, the Keychain's boards, the board
/// reader's views and the core's state, and makes the screen from it with the presenters.
/// It reads nothing itself, and every control's work goes to the app's ``StudioActions``.
@MainActor
public final class StudioModel: StudioViewModel {
    public private(set) var state: StudioState {
        didSet {
            guard state != oldValue else { return }
            onChange?()
            for observer in observers { observer() }
        }
    }
    /// The appearance chosen, which the appearance control sets.
    public let appearance: AppearanceStore
    /// The world chosen, which the switcher sets (CC-50): the state shows it.
    public let world: WorldStore
    public var onChange: (@MainActor () -> Void)?
    /// Called after every change of the state, as ``onChange`` is: the menu's, which shows
    /// the same state as the window.
    private var observers: [@MainActor () -> Void] = []

    private let links: StudioLinks
    private let app: StudioActions
    private let clock: @MainActor () -> Date
    private let locale: Locale
    private let timeZone: TimeZone

    /// A model whose controls call `actions`, the app's. The clock, the locale and the time
    /// zone are the Mac's unless given, as tests and the catalog give them. `world`: the store
    /// of the world chosen, whose world the state shows from the start; without one, the
    /// state's world is kept in memory only.
    public init(
        links: StudioLinks, appearance: AppearanceStore, world: WorldStore? = nil, actions: StudioActions,
        state: StudioState = StudioState(), clock: @escaping @MainActor () -> Date = { Date() },
        locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent
    ) {
        let world = world ?? WorldStore(holding: state.world)
        var state = state
        if state.world != world.world { state.show(world.world) }
        self.links = links
        self.appearance = appearance
        self.world = world
        self.app = actions
        self.state = state
        self.clock = clock
        self.locale = locale
        self.timeZone = timeZone
    }

    /// What the presenters read the time, numbers and links by, now.
    public var context: StudioContext {
        StudioContext(now: clock(), locale: locale, timeZone: timeZone, links: links)
    }

    public var screen: StudioScreen {
        StudioPresenter.screen(state, appearance: appearance.appearance, context: context)
    }

    /// CC's menu, from the same state as the window. `keyed`: every board this Mac holds a
    /// key for, which Unpair… lists. `notificationsDenied`: System Settings has notifications
    /// off for CC.
    public func menu(keyed: [BoardName], notificationsDenied: Bool = false) -> MenuScreen {
        MenuPresenter.screen(state, keyed: keyed, context: context, notificationsDenied: notificationsDenied)
    }

    /// The Island (CC-28), from the same state as the window and the menu.
    public func island() -> IslandScreen {
        IslandPresenter.screen(state, context: context)
    }

    /// Calls `observer` after every change of the state, from now on.
    public func observe(_ observer: @escaping @MainActor () -> Void) {
        observers.append(observer)
    }

    /// The app's actions, with the appearance kept in the store before the app applies it, and
    /// the world kept and shown before the app hears of it (CC-50).
    public var actions: StudioActions {
        let app = app
        return StudioActions(
            open: app.open, readAgain: app.readAgain, showPairing: app.showPairing,
            setAppearance: { [weak self] appearance in
                self?.appearance.appearance = appearance
                app.setAppearance(appearance)
                self?.onChange?()
            }, showNotifications: app.showNotifications, decide: app.decide, showMore: app.showMore, copy: app.copy,
            exportBoard: app.exportBoard, compose: app.compose, plan: app.plan,
            showWorld: { [weak self] world in
                self?.show(world)
                app.showWorld(world)
            }, choose: app.choose,
            // CC-64
            hosts: app.hosts)
    }

    public func select(_ board: BoardName) {
        state.select(board)
    }

    public func showMore(_ list: BoardView.GrowingList, of board: BoardName) {
        state.showMore(list, of: board)
    }

    /// Shows a place inside the app: a room, or a page over the room of its board. The app's
    /// ``StudioActions/open`` comes here for every place but github.com's.
    public func open(_ place: Place) {
        state.open(place)
    }

    public func back() {
        state.back()
    }

    /// Shows a world, with no page over it, and keeps it as the person's choice (CC-50).
    public func show(_ world: World) {
        self.world.world = world
        state.show(world)
    }

    public func filter(_ board: BoardName, _ filters: BoardList.Filters) {
        state.filter(board, filters)
    }

    // CC-72
    public func turn(_ turn: ListTurn) {
        state.turn(turn)
    }

    /// The appearance was set elsewhere, in the onboarding or in CC's menu: the control
    /// draws the choice again.
    public func appearanceChanged() {
        onChange?()
    }

    // MARK: - What the app hands the Studio

    /// The boards the Keychain holds a key for.
    public func paired(_ boards: [BoardName]) {
        state.pair(boards)
    }

    /// A board's view from the board reader.
    public func received(_ view: BoardView.Snapshot) {
        state.receive(view)
    }

    /// What the core read of a page, from the board reader.
    public func received(_ page: PageView.Snapshot) {
        state.receive(page)
    }

    /// A board's lists, from the board reader (CC-31).
    public func received(_ list: BoardList.Snapshot) {
        state.receive(list)
    }

    /// How a decision sent from this Mac ended (CC-29): its board's pages say it at once. One
    /// the board did, or may have, is kept with the time it was sent, so that the notifications
    /// do not announce it back (CC-37). A person's session the board no longer takes ends the
    /// sign-in: ``onSessionEnded`` hears it.
    public func wrote(_ write: ProposedWrite, _ outcome: WriteOutcome) {
        state.wrote(write, outcome, at: clock())
        if write.decider != .pairedMac, case .refused(401, let message, _) = outcome {
            onSessionEnded?(message)
        }
    }

    // MARK: Signing in (CC-37)

    /// Called when a board refused a decision, or a plan's step (CC-39), made as the signed-in
    /// person with 401: the
    /// app's Account, which forgets the session and says so.
    public var onSessionEnded: (@MainActor (String) -> Void)?

    /// Who is signed in on this Mac, as the app's Account holds them: nil once nobody is.
    public func signedIn(_ person: SignedInPerson?) {
        state.signedIn = person
    }

    /// The core holds a board no more.
    public func removed(_ board: String) {
        state.remove(board)
    }

    /// A pairing again stored a new key for a board, which the core is being handed.
    public func keyStored(_ board: BoardName) {
        state.keyStored(board)
    }

    /// The core's state, from its supervisor.
    public func coreChanged(_ core: StudioCore) {
        state.coreChanged(core)
    }

    /// The boards the core holds a key for, from the board reader.
    public func coreHolds(_ boards: [String]) {
        state.coreHolds(boards)
    }

    /// The core was handed the boards: what it answered it holds, or nil when it answered
    /// nothing.
    public func handedOver(_ boards: [String]?) {
        state.handedOver(boards)
    }

    /// A person asked to read a board again, and the core is being asked.
    public func asked(_ board: BoardName) {
        state.ask(board)
    }

    /// The core answered the ask without a read to show for it.
    public func answered(_ board: BoardName) {
        state.answered(board)
    }

    /// What a board's export came to (CC-36): under way, failed, saved, or nothing to say.
    public func exportChanged(_ board: BoardName, _ status: BoardExportStatus?) {
        state.exportChanged(board, status)
    }

    // MARK: - An owner's administration (CC-41)

    /// What the core answered of one of a board's lists, read with the person's session. A
    /// session the board no longer takes ends the sign-in, as a decision's 401 does (CC-37).
    public func receivedAdmin(_ answer: AdminRead.Answer) {
        state.receivedAdmin(answer)
        if answer.status == .refused, answer.http == 401, state.signedIn != nil { onSessionEnded?(answer.message ?? "") }
    }

    // MARK: - This Mac's sessions (CC-57)

    /// This Mac's sessions, as the core reported them last.
    public func receivedSessions(_ view: SessionsView.Snapshot) {
        state.receiveSessions(view)
    }

    /// What the app knows of this Mac for its sessions: the checkouts, claude and cycle, and how
    /// the last choice of each went.
    public func macChanged(_ mac: MacSetup) {
        state.macChanged(mac)
    }

    // MARK: - SSH machines (CC-64)

    /// The SSH hosts the person named in Machines, and the last name refused.
    public func machinesChanged(hosts: [String], refusal: HostRefusal?) {
        state.machinesChanged(hosts: hosts, refusal: refusal)
    }

    /// The sessions on the hosts, as the core read them last.
    public func receivedHosts(_ view: HostsView.Snapshot) {
        state.receiveHosts(view)
    }

    // MARK: - The guided setup (CC-82)

    /// The reads the guided setup's waits ask for now, by the model's clock: a wait past its
    /// limit stops, and says so.
    public func setupReads() -> [SetupWaitRead] {
        state.setupReads(at: clock())
    }

    /// What the core answered of a board's setup; `waiting`: for the wait of the setup.
    public func receivedSetup(_ answer: SetupRead.Answer, waiting: Bool = false) {
        state.receivedSetup(answer, waiting: waiting)
    }

    /// What the core answered of the machines list for the wait of a connector's first call. A
    /// session the board no longer takes ends the sign-in, as any read's 401 does.
    public func waited(_ answer: AdminRead.Answer) {
        state.waited(answer)
        if answer.status == .refused, answer.http == 401, state.signedIn != nil { onSessionEnded?(answer.message ?? "") }
    }

    /// The Studio's window closed: every wait of the guided setup stops, and says so.
    public func setupWindowClosed() {
        state.setupWindowClosed()
    }
}
