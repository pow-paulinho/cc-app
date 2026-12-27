import CCBoardView
import CCSessions
import Foundation

/// The app's notifications: it watches the Studio's model, which the board reader feeds, and
/// after each change hands ``NotificationPresenter`` every paired board's view, the ledger and
/// the settings, keeps the ledger the decision leaves before anything is posted, and hands
/// the notification center what to take back, post and schedule, in that order. It reads
/// nothing of its own and links no core: the views are the reader's, the only reader. Since
/// CC-67 it hands it this Mac's sessions too, as the sessions' poll last brought them, for the
/// questions of the sessions the person started.
///
/// It asks the person once whether CC may notify them, at the first notification, or when
/// they turn a kind on, and never while `mayAsk` says no: the app's says no while the
/// onboarding is open. Nothing waits on the answer, which may come an hour later: what to
/// take back and schedule goes to the center at once, and the grants still to show are handed
/// to it again once it allows them. Only what to post waits, for a minute at most: posted
/// once the person allows it within a minute of it, and dropped after, stale.
@MainActor
public final class Notifier {
    /// What System Settings allows, as last read: not determined until it is read.
    public var authorization: NotificationAuthorization { read ?? .notDetermined }
    /// The settings, which the Notifications window sets through ``set(_:on:for:)``.
    public let settings: NotificationSettingsStore
    /// How long what to post waits for the person's answer, while macOS asks: a minute.
    public static let postsWaitAtMost: TimeInterval = 60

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
    /// The decisions this Mac sent that the ledger has had (CC-37), in memory: the Studio keeps
    /// them only while the app runs.
    private var handedOver: Set<SentWrite> = []
    /// The boards paired at the last decision: one that leaves is forgotten.
    private var paired: Set<BoardName>?
    /// Whether the person was asked since the app started.
    private var asked = false
    /// While macOS asks the person: what to post, decided since it asked, with when.
    private var waiting: [(notification: CCNotification, at: Date)]?
    /// The ask under way, if any: nothing else waits on it.
    private var asking: Task<Void, Never>?
    private var stopped = false
    /// The last hand-over to the center, which the next waits for: they arrive in order.
    private var delivery: Task<Void, Never>?
    private var observers: [@MainActor () -> Void] = []
    /// What System Settings allows, once read.
    private var read: NotificationAuthorization?
    /// The sessions seen since the core last started, by id (CC-67): the core learns a session
    /// again after it starts, with a new `since`, and this tells that wait from a new one.
    private var heard: Set<String> = []
    /// The sessions' view the model held when the core last stopped (CC-67): what the core
    /// reported before it started again, which its next view replaces. Not read meanwhile.
    private var before: SessionsView.Snapshot?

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

    /// What a click on one of CC's notifications opens: its place, while its board is paired;
    /// nothing once it is not, as after an unpair, and nothing but a place a notification opens.
    public func opens(_ place: Place) -> Place? {
        guard NotificationPayload.strings(place) != nil, let board = place.board, boards.contains(board) else { return nil }
        return place
    }

    /// Turns a kind on or off for a board, from the next decision, which it makes now. Turning
    /// one on asks the person whether CC may notify them, if macOS has not asked yet and
    /// `mayAsk` says it may. Turning one off also drops what of it waits for the person's
    /// answer: it stops at once.
    public func set(_ kind: NotificationKind, on: Bool, for board: BoardName) {
        var next = settings.settings
        next.set(kind, on: on, for: board)
        guard next != settings.settings else { return }
        settings.settings = next
        if !on { waiting?.removeAll { $0.notification.kind == kind && $0.notification.board == board } }
        if on, authorization == .notDetermined, !asked, mayAsk() { ask() }
        decide()
        changed()
    }

    /// Reads again what System Settings allows: as the window opens, as the menu opens, and as
    /// the app comes forward, back from System Settings perhaps.
    public func refreshAuthorization() async {
        apply(await center.authorization())
    }

    /// Reads again what System Settings allows, without waiting for it: from the app's
    /// observers.
    public func rereadAuthorization() {
        Task { await refreshAuthorization() }
    }

    /// Waits until the center has been handed everything decided so far, what waits for the
    /// person's answer included: until they answer, if macOS asks them.
    public func settled() async {
        if let asking { await asking.value }
        await handed()
    }

    /// Waits until the center has been handed everything decided so far, but what waits for
    /// the person's answer.
    public func handed() async {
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
        // The decisions this Mac sent that the ledger has not had yet (CC-37): their events are its own.
        let sent = state.sent.filter { !handedOver.contains($0) }
        let sessions = sessionsRead(state)
        let decision = NotificationPresenter.decide(
            views, ledger: ledger, settings: settings.settings, launching: pairedNow.subtracting(decided),
            registered: registered, now: now, sent: sent, sessions: sessions)
        if let sessions { heard.formUnion(sessions.rows.map(\.id)) }
        handedOver.formUnion(sent)
        decided.formUnion(decision.decided)
        // Kept before anything is posted: a notification posted is never posted again.
        keep(decision.ledger)
        registered.subtract(decision.cancel)
        registered.formUnion(decision.schedule.map(\.notification.id))
        deliver(decision)
    }

    /// This Mac's sessions for a decision (CC-67): the view the model holds while the core runs,
    /// on the boards paired whose key works; none while the core does not run, nor, once it
    /// started again, until the core reports a view of its own.
    private func sessionsRead(_ state: StudioState) -> NotificationPresenter.Sessions? {
        guard state.core.isRunning else {
            heard = []
            before = state.sessions
            return nil
        }
        guard let view = state.sessions, view != before else { return nil }
        before = nil
        let boards = Set(state.paired.filter { !state.isNotPaired($0) })
        return NotificationPresenter.Sessions(rows: view.sessions.rows, boards: boards, heard: heard)
    }

    /// Forgets a board: its ledger, its grants still to show, and every notification of it in
    /// Notification Center. Its settings are kept: they are the person's, not the board's.
    private func forget(_ board: BoardName, now: Date) {
        waiting?.removeAll { $0.notification.board == board }
        decided.remove(board)
        let record = ledger.boards[board.description]
        let expiredOn = settings.settings.isOn(.expired, for: board)
        let pending =
            (record?.grants ?? [:]).filter { $0.value.fires > now }.keys.sorted()
            .map { NotificationPresenter.grantID(board, $0) }
            // The grants expired still to show that were handed to the center (CC-32).
            + (record?.ends ?? [:]).filter { $0.value.fires > now }.keys.sorted()
            .map { NotificationPresenter.expiredID(board, $0) }
            .filter { expiredOn || registered.contains($0) }
        if record != nil {
            var next = ledger
            next.boards[board.description] = nil
            keep(next)
        }
        registered.subtract(pending)
        hand { center in
            if !pending.isEmpty { center.cancel(pending) }
            await center.removeAll(of: board)
        }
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

    /// Hands a decision to the center, after what was handed before it; asks whether CC may
    /// notify, if macOS has not asked yet and it may ask now. While macOS asks, what to post
    /// waits for the answer; what to take back and schedule does not.
    private func deliver(_ decision: NotificationPresenter.Decision) {
        guard !decision.isEmpty else { return }
        let shows = !decision.post.isEmpty || !decision.schedule.isEmpty
        if shows, authorization == .notDetermined, !asked, mayAsk() { ask() }
        var posts = decision.post
        if waiting != nil {
            let now = clock()
            waiting?.append(contentsOf: posts.map { (notification: $0, at: now) })
            posts = []
        }
        let cancel = decision.cancel
        let schedule = decision.schedule
        guard !cancel.isEmpty || !posts.isEmpty || !schedule.isEmpty else { return }
        hand { center in
            if !cancel.isEmpty { center.cancel(cancel) }
            for notification in posts { center.post(notification) }
            for scheduled in schedule { center.schedule(scheduled.notification, at: scheduled.at) }
        }
    }

    /// Asks the person whether CC may notify them, on its own: nothing handed to the center
    /// waits for the answer, but what to post from now until it comes.
    private func ask() {
        asked = true
        waiting = []
        let center = center
        asking = Task { [weak self] in
            let before = await center.authorization()
            let allowed = await center.requestAuthorization()
            let now = await center.authorization()
            self?.answered(allowed: allowed, prompted: before == .notDetermined, now: now)
        }
    }

    /// The person answered, or macOS answered for them: what System Settings allows now, and
    /// whether macOS `prompted` the person, which it does only while it had not asked. Once
    /// allowed, the grants still to show are handed again, and what waited to be posted is,
    /// if it waited a minute at most: past that it is stale, and dropped.
    private func answered(allowed: Bool, prompted: Bool, now: NotificationAuthorization) {
        let held = waiting ?? []
        waiting = nil
        apply(now, handAgain: allowed && prompted)
        guard allowed, !stopped else { return }
        let time = clock()
        let posts = held.filter { time.timeIntervalSince($0.at) <= Self.postsWaitAtMost }.map(\.notification)
        guard !posts.isEmpty else { return }
        hand { center in
            for notification in posts { center.post(notification) }
        }
    }

    /// What System Settings allows, as just read. macOS refuses what it is handed before it
    /// allows it: once it allows it, after it did not, or after it asked, the grants still to
    /// show are handed to it again.
    private func apply(_ now: NotificationAuthorization, handAgain: Bool = false) {
        let before = read
        read = now
        if now == .allowed, handAgain || (before != nil && before != .allowed) {
            registered.removeAll()
            decide()
        }
        if now != before { changed() }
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
