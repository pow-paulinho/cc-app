import CCBoardView
import Foundation

/// The app's notifications: it watches the Studio's model, which the board reader feeds, and
/// after each change hands ``NotificationPresenter`` every paired board's view, the ledger and
/// the settings, keeps the ledger the decision leaves before anything is posted, and hands
/// the notification center what to take back, post and schedule, in that order. It reads
/// nothing of its own and links no core: the views are the reader's, the only reader.
///
/// It asks the person once whether CC may notify them, at the first notification, or when
/// they turn a kind on, and never while `mayAsk` says no: the app's says no while the
/// onboarding is open.
@MainActor
public final class Notifier {
    /// What System Settings allows, as last read: not determined until it is read.
    public var authorization: NotificationAuthorization { read ?? .notDetermined }
    /// The settings, which the Notifications window sets through ``set(_:on:for:)``.
    public let settings: NotificationSettingsStore

    private let center: any CCNotificationCenter
    private let store: any NotificationLedgerStore
    private let clock: @MainActor () -> Date
    private let mayAsk: @MainActor () -> Bool
    private var ledger: NotificationLedger
    private weak var model: StudioModel?
    /// The boards whose lists a decision has read since the app started.
    private var decided: Set<BoardName> = []
    /// The grants' identifiers handed to the center to schedule since the app started.
    private var registered: Set<String> = []
    /// The boards paired at the last decision: one that leaves is forgotten.
    private var paired: Set<BoardName>?
    /// Whether the person was asked since the app started.
    private var asked = false
    private var stopped = false
    /// The last hand-over to the center, which the next waits for: they arrive in order.
    private var delivery: Task<Void, Never>?
    private var observers: [@MainActor () -> Void] = []
    /// What System Settings allows, once read.
    private var read: NotificationAuthorization?

    /// A notifier that posts through `center` and keeps its ledger in `store`. The clock is
    /// the Mac's unless given, as the tests give it.
    public init(
        center: any CCNotificationCenter, store: any NotificationLedgerStore, settings: NotificationSettingsStore,
        clock: @escaping @MainActor () -> Date = { Date() }, mayAsk: @escaping @MainActor () -> Bool = { true }
    ) {
        self.center = center
        self.store = store
        self.settings = settings
        self.clock = clock
        self.mayAsk = mayAsk
        ledger = store.load() ?? NotificationLedger()
    }

    /// Decides after every change of the model's state, from now on, and once now; and reads
    /// what System Settings allows.
    public func watch(_ model: StudioModel) {
        self.model = model
        model.observe { [weak self] in self?.decide() }
        decide()
        Task { await self.refreshAuthorization() }
    }

    /// Decides nothing more: the app quits, or a test starts it again.
    public func stop() {
        stopped = true
    }

    /// Calls `observer` after every change of what the Notifications window and the menu
    /// show: the settings, the boards, and what System Settings allows.
    public func observe(_ observer: @escaping @MainActor () -> Void) {
        observers.append(observer)
    }

    /// The boards the Notifications window lists: every board paired.
    public var boards: [BoardName] {
        model?.state.paired ?? []
    }

    /// The Notifications window's content now.
    public var screen: NotificationsScreen {
        NotificationsPresenter.screen(boards: boards, settings: settings.settings, authorization: authorization)
    }

    /// Turns a kind on or off for a board, from the next decision, which it makes now. Turning
    /// one on asks the person whether CC may notify them, if macOS has not asked yet.
    public func set(_ kind: NotificationKind, on: Bool, for board: BoardName) {
        var next = settings.settings
        next.set(kind, on: on, for: board)
        guard next != settings.settings else { return }
        settings.settings = next
        if on, authorization == .notDetermined, !asked {
            asked = true
            hand { [weak self] center in
                _ = await center.requestAuthorization()
                await self?.refreshAuthorization()
            }
        }
        decide()
        changed()
    }

    /// Reads again what System Settings allows: as the window opens, and as the app comes
    /// forward, back from System Settings perhaps.
    public func refreshAuthorization() async {
        let now = await center.authorization()
        let before = read
        read = now
        guard now != before else { return }
        if now == .allowed, before != nil {
            // macOS refuses what it is handed before it allows it: the grants still to show
            // are handed to it again.
            registered.removeAll()
            decide()
        }
        changed()
    }

    /// Waits until the center has been handed everything decided so far.
    public func settled() async {
        while let current = delivery {
            await current.value
            if delivery == current { return }
        }
    }

    /// Decides on the model's state now.
    public func decide() {
        guard !stopped, let model else { return }
        let state = model.state
        let now = clock()
        let pairedNow = Set(state.paired)
        if let paired, paired != pairedNow {
            // A board unpaired takes what was kept of it, and its scheduled grants, along:
            // paired again, its next read is a first read.
            for board in paired.subtracting(pairedNow) { forget(board, now: now) }
            changed()
        }
        paired = pairedNow
        var views: [BoardName: BoardView.Snapshot] = [:]
        for board in state.paired {
            // A board whose key stopped working: nothing read of it before counts.
            guard let held = state.views[board], !held.isNotPaired else { continue }
            views[board] = held.view
        }
        let decision = NotificationPresenter.decide(
            views, ledger: ledger, settings: settings.settings, launching: pairedNow.subtracting(decided),
            registered: registered, now: now)
        decided.formUnion(decision.decided)
        // Kept before anything is posted: a notification posted is never posted again.
        keep(decision.ledger)
        registered.subtract(decision.cancel)
        registered.formUnion(decision.schedule.map(\.notification.id))
        deliver(decision)
    }

    /// Forgets a board: its ledger, and its grants still to show.
    private func forget(_ board: BoardName, now: Date) {
        guard let record = ledger.boards[board.description] else { return }
        let pending = record.grants.filter { $0.value.fires > now }.keys.sorted()
            .map { NotificationPresenter.grantID(board, $0) }
        var next = ledger
        next.boards[board.description] = nil
        keep(next)
        decided.remove(board)
        registered.subtract(pending)
        if !pending.isEmpty { hand { $0.cancel(pending) } }
    }

    private func keep(_ next: NotificationLedger) {
        guard next != ledger else { return }
        ledger = next
        do {
            try store.save(next)
        } catch {
            // Kept in memory: the next change writes it again. A restart before that may
            // notify these items again, never miss one.
        }
    }

    /// Hands a decision to the center, after what was handed before it, asking first whether
    /// CC may notify, if macOS has not asked yet and it may ask now.
    private func deliver(_ decision: NotificationPresenter.Decision) {
        guard !decision.isEmpty else { return }
        let shows = !decision.post.isEmpty || !decision.schedule.isEmpty
        let ask = shows && authorization == .notDetermined && !asked && mayAsk()
        if ask { asked = true }
        hand { [weak self] center in
            if ask {
                _ = await center.requestAuthorization()
                await self?.refreshAuthorization()
            }
            if !decision.cancel.isEmpty { center.cancel(decision.cancel) }
            for notification in decision.post { center.post(notification) }
            for scheduled in decision.schedule { center.schedule(scheduled.notification, at: scheduled.at) }
        }
    }

    /// Runs `work` with the center once the work handed before it is done.
    private func hand(_ work: @escaping @MainActor (any CCNotificationCenter) async -> Void) {
        let previous = delivery
        let center = center
        delivery = Task { @MainActor in
            await previous?.value
            await work(center)
        }
    }

    private func changed() {
        for observer in observers { observer() }
    }
}
