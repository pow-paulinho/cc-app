import AppKit
import CCCoreLink
import CCDesign
import CCForMacUI
import CCPairing
import CCStudioModel
import os
import SwiftUI

/// The app's own log, in the unified log under the subsystem com.commitcycle.mac.
@MainActor private let log = Logger(subsystem: "com.commitcycle.mac", category: "lifecycle")

/// What the app says of its keys, from any thread: which board's key could not be read,
/// and why. Never a key.
private let keysLog = Logger(subsystem: "com.commitcycle.mac", category: "keys")

/// The handler of the signals the app answers, SIGTERM, SIGUSR1 and SIGUSR2, which does
/// nothing: the app answers each from a dispatch source instead.
private func catchSignal(_: Int32) {}

/// CC for Mac: a menu bar item backed by the core.
///
/// It starts the core, hands it the key of every paired board, asks it who it is, and
/// shows the answer. The menu opens the Studio, the window with a room for each paired
/// board, and shows each paired board's parts, 'N waiting · M working', with the requests
/// and tasks that wait or are under way, each opening its page of the console; then Pair a
/// board… and Unpair; Set up CC for Mac… opens the onboarding again, and Settings…, with ⌘,,
/// opens Settings, where the appearance sets how every window looks (CC-77). The Island, at the
/// top of the screen, shows what waits until Show the Island is turned off.
/// Quitting closes the core's input and waits for it to exit before the app goes.
@main
struct CCForMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            CoreMenu(core: appDelegate.core, menu: appDelegate.menu, onboarding: appDelegate.onboarding, island: appDelegate.island)
        } label: {
            MenuBarLabel(icon: MenuBarIcon.image)
        }
    }
}

/// The CC mark for the menu bar item, from the bundle's Resources.
///
/// make-app.sh copies MenuBarIcon.png and MenuBarIcon@2x.png there. tools/brand renders
/// them from the design system's small-size master, so the mark is never drawn here.
enum MenuBarIcon {
    /// The item's size, in points: 18 px at 1x, 36 px at 2x.
    static let points = 18

    /// A template image, which macOS draws black on a light menu bar and white on a dark
    /// one; nil when the app runs outside its bundle, as from `swift run`.
    @MainActor static let image: NSImage? = {
        guard let image = Bundle.main.image(forResource: "MenuBarIcon") else { return nil }
        image.isTemplate = true
        image.size = NSSize(width: points, height: points)
        return image
    }()
}

/// The menu bar item: the CC mark, which VoiceOver reads as "CC", or the text "CC"
/// when the mark is not in the bundle. The core's version is in the menu.
struct MenuBarLabel: View {
    let icon: NSImage?

    var body: some View {
        if let icon {
            Image(nsImage: icon)
                .renderingMode(.template)
                .accessibilityLabel("CC")
        } else {
            Text("CC")
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Where the machine keys live: the login keychain, and nowhere else.
    let keys = KeychainKeyStore()
    /// Where the person's session lives once they sign in (CC-37): the login keychain, an item
    /// of its own, and nowhere else.
    let sessions = KeychainSessionStore()
    lazy var core: CoreModel = CoreModel(keys: keys, sessions: sessions)
    /// Every window the app opens, and the activation policy that goes with them.
    let windows = CCWindowController()
    /// The pairing view's window, and the flow behind it.
    lazy var pairing: AppPairing = {
        let model = self.core
        let link: any PairingCore = if let supervisor = model.supervisor { supervisor } else { NoCore() }
        let pairing = AppPairing(core: link, keys: self.keys, windows: self.windows) {
            model.refreshBoards()
        }
        // A key a board refused is not still said to be once a pairing again stores another.
        pairing.flow.keyStored = { [weak self] board in self?.studio.model.keyStored(board) }
        // CC-41: Confirm the code opens the Studio's confirmation sheet, and Open Machines the
        // board's machines; who is signed in is the Account's to say (below).
        pairing.flow.confirmCode = { [weak self] write in self?.studio.propose(write) }
        pairing.flow.open = { [weak self] place in self?.studio.open(place) }
        pairing.flow.coreChanged(model.availability)
        model.availabilityChanged = { [weak pairing] in pairing?.flow.coreChanged($0) }
        return pairing
    }()
    /// The app's appearance, which Settings and the onboarding set (CC-77).
    lazy var appearance: AppAppearance = AppAppearance(defaults: .standard, windows: windows)
    /// The Studio window, and what feeds it. Its ``AppStudio/show()`` is every way in: Open
    /// CC, a reopen from Finder or the Dock, a launch with a board paired, and the onboarding.
    // Each lazy property names its type: the Studio's closures and the notifications' refer to
    // each other, and Swift cannot infer either type from the other.
    lazy var studio: AppStudio = AppStudio(
        core: core, windows: windows, appearance: appearance, showPairing: { [weak self] in self?.pairing.showPairing() },
        showNotifications: { [weak self] in self?.settings.show(.notifications) })
    /// CC's notifications (CC-7), on the Studio's model, and the model of Settings' Notifications
    /// tab. macOS asks whether CC may notify never while the onboarding is open.
    lazy var notifications: AppNotifications = AppNotifications(model: studio.model) { [weak self] in
        self?.windows.window(for: CCOnboardingPage.screen) == nil
    }
    /// A click on one of CC's notifications: its page, in the Studio.
    private lazy var clicks: NotificationClicks = NotificationClicks { [weak self] place in self?.clicked(place) }
    /// A click that came before the app finished launching, opened once it has.
    private var clickedAtLaunch: Place?
    private var launched = false
    /// CC's menu, from the Studio's model: one state for the window and the menu.
    lazy var menu: AppMenu = AppMenu(
        core: core, studio: studio, pairing: pairing, notifications: notifications, island: island, settings: settings)
    /// The account flow (CC-37), which Settings' Account tab shows: sign in with an emailed code,
    /// and the person's sessions. Made at launch, so that the Studio decides as the person kept in
    /// the Keychain from the start.
    lazy var account: AppAccount = {
        let account = AppAccount(core: self.core, store: self.sessions, studio: self.studio.model)
        // CC-41: the pairing view confirms a code as the person signed in, as the Studio's
        // pages change a board's settings, members and machines as them.
        let flow = account.flow
        self.pairing.flow.signedIn = flow.person
        flow.observe { [weak self, weak flow] in self?.pairing.flow.signedIn = flow?.person }
        // CC-75: a new project or repository is confirmed in the Studio's sheet, as every write
        // is; its offer to pair the board made opens Pair a board with it typed in.
        flow.propose = { [weak self] write, closed in self?.studio.propose(write, closed: closed) ?? false }
        self.studio.pairOffered { [weak self] board in self?.pairing.showPairing(board) }
        return account
    }()
    /// The Island (CC-28), on the Studio's model, at the top of the screen with the menu bar.
    lazy var island: AppIsland = AppIsland(studio: studio, defaults: .standard)
    /// CC-77: Settings, one window of four tabs, General, Account, Notifications and Tools: ⌘,
    /// from any of the app's windows, Settings… and the account and notifications rows in CC's
    /// menu, and This Mac's Notifications… in the Studio. Made at launch, so that ⌘, opens it from
    /// the first window.
    lazy var settings: AppSettings = AppSettings(
        appearance: appearance, island: island, account: account, notifications: notifications, studio: studio, windows: windows)
    /// The onboarding's window: at launch while no board is paired, and from the menu's
    /// Set up CC for Mac…. Its Open CC opens the Studio, in the world it picked (CC-68).
    lazy var onboarding: AppOnboarding = AppOnboarding(
        core: core, pairing: pairing, appearance: appearance, windows: windows, studio: studio)
    private var terminationSignal: DispatchSourceSignal?
    private var windowSignals: [DispatchSourceSignal] = []
    /// Whether the sessions' poll asks while the window is closed, as last told (CC-67).
    private var pollsWhileClosed: Bool?

    /// macOS hands the click that launched the app to the delegate set by now.
    func applicationWillFinishLaunching(_ notification: Notification) {
        AppNotifications.listen(clicks)
    }

    /// A click on one of CC's notifications opens its page in the Studio, while its board is
    /// paired; one of a board unpaired since opens nothing. One that launched the app waits
    /// until the boards are read.
    private func clicked(_ place: Place) {
        guard launched else {
            clickedAtLaunch = place
            return
        }
        guard let opened = notifications.notifier.opens(place) else {
            log.notice("notifications: a click on a board not paired any more opened nothing")
            return
        }
        studio.open(opened)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The bundle's Info.plist sets LSUIElement. Run with `swift run`, there is no
        // bundle, so say it here too: a menu bar item, no Dock icon, until a window opens.
        NSApp.setActivationPolicy(.accessory)

        // smoke.sh's way to open and close a window in the built app: SIGUSR1 opens the
        // catalog's first screen and SIGUSR2 closes every window. Only a process of the
        // same user, or root, can send them; they open what the catalog draws, with its
        // fixture data, and nothing else. Before anything is logged, so a script that waits for the log
        // finds them answered.
        answer(SIGUSR1) { $0.openCatalogWindow() }
        answer(SIGUSR2) { $0.closeWindows() }

        log.notice("launched")
        logMenuBarIcon()
        registerFonts()
        // CC-76: the focus outline follows every key and click in CC's windows, from the first.
        CCFocusVisibility.shared.listen()
        core.refreshBoards()
        _ = appearance
        _ = pairing
        _ = studio
        _ = notifications
        _ = island
        _ = account
        // CC-77
        _ = settings
        _ = menu
        _ = onboarding
        core.start()
        island.start()
        pollSessionsWhileClosed()
        // A launch while a board is paired opens the Studio; one while none is, the
        // onboarding, whether or not it ran to its end before. Paired is a key in use, as the
        // Studio lists them, so the Studio never opens on "No board is paired".
        switch LaunchWindow(boards: core.boardsInUse) {
        case .studio:
            studio.show()
            log.notice("studio: opened at launch; boards paired: \(self.core.boardsInUse.count, privacy: .public)")
        case .onboarding:
            log.notice("studio: no board is paired, so the window stays closed at launch")
            onboarding.showAtLaunch()
        }
        appearance.logLaunch()
        launched = true
        if let place = clickedAtLaunch {
            clickedAtLaunch = nil
            clicked(place)
        }

        // SIGTERM quits the way the menu does, so the core is stopped before the app goes.
        // The signal is caught by a handler that does nothing, not ignored: exec resets a
        // caught signal to its default but keeps an ignored one ignored, so every core the
        // app starts, now or later, can still be ended by SIGTERM. The dispatch source
        // below sees the signal either way.
        signal(SIGTERM, catchSignal)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                log.notice("SIGTERM received: quitting")
                // From the run loop, not from inside this dispatch block: terminating
                // inside a block on the main queue can stall anything else queued there.
                // In the common modes, so it runs while the menu is open too.
                NSApp.perform(
                    #selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0, inModes: [.common])
            }
        }
        source.resume()
        terminationSignal = source
    }

    /// CC-67: the sessions' poll asks while the window is closed, every 5 seconds naming no claude,
    /// while the Island shows or a paired board's Questions notifications are on, and otherwise
    /// not at all. Decided now, and again at each change of the Island's setting, of the
    /// notifications' settings and of the Studio's state, which holds the boards paired; the poll
    /// is told of a change only.
    private func pollSessionsWhileClosed() {
        let decide: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            let wanted = QuestionsPoll.whileClosed(
                paired: self.studio.model.state.paired, islandShown: self.island.isShown,
                settings: self.notifications.notifier.settings.settings)
            guard wanted != self.pollsWhileClosed else { return }
            self.pollsWhileClosed = wanted
            self.studio.pollSessionsWhileClosed(wanted)
        }
        island.onChange = decide
        notifications.notifier.observe(decide)
        studio.model.observe(decide)
        decide()
    }

    /// Answers a signal on the main queue, as SIGTERM is answered: caught by a handler that
    /// does nothing, so the signal does not end the app, and seen by a dispatch source.
    private func answer(_ number: Int32, with action: @escaping @MainActor @Sendable (AppDelegate) -> Void) {
        signal(number, catchSignal)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        }
        source.resume()
        windowSignals.append(source)
    }

    /// SIGUSR1: opens the catalog's first screen, the token specimen, and says what the app
    /// became, which smoke.sh checks.
    private func openCatalogWindow() {
        guard let entry = CCCatalog.entries.first, let window = windows.show(entry) else {
            log.error("window: the catalog has no screen to open")
            return
        }
        let screen = entry.screen.id
        let title = window.title
        let policy = NSApp.activationPolicy().name
        let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") == nil ? "none in the bundle" : "AppIcon.icns"
        let menu = CCMainMenu.describe(NSApp.mainMenu)
        log.notice(
            "window: opened \(screen, privacy: .public), titled \(title, privacy: .public); activation policy \(policy, privacy: .public); Dock icon \(icon, privacy: .public); main menu \(menu, privacy: .public)")
    }

    /// SIGUSR2: closes every window, says what the app became, and asks the core who it is,
    /// which smoke.sh checks: the menu bar item and the core carry on without a window. It
    /// says first what the main menu holds by then, Close included.
    private func closeWindows() {
        let menu = CCMainMenu.describe(NSApp.mainMenu)
        log.notice("window: closing every window; main menu \(menu, privacy: .public)")
        windows.closeAll()
        let count = windows.openScreens.count
        let policy = NSApp.activationPolicy().name
        log.notice("window: closed every window; open: \(count, privacy: .public); activation policy \(policy, privacy: .public)")
        core.logHello(after: "the window closed")
    }

    /// The app stays in the menu bar when its last window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Opening the app again, from Finder or the Dock, opens the Studio while a board is
    /// paired, and the onboarding while none is (CC-18).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let choice = ReopenWindow(boards: core.boardsInUse, onboardingFinished: onboarding.model.isFinished)
        log.notice("reopen: \(choice.name, privacy: .public); boards paired: \(self.core.boardsInUse.count, privacy: .public)")
        switch choice {
        case .studio: studio.show()
        case .onboarding(let step): onboarding.showOnReopen(at: step)
        }
        return false
    }

    /// Says how the menu bar item is drawn, which smoke.sh checks in CI.
    private func logMenuBarIcon() {
        guard let icon = MenuBarIcon.image else {
            log.notice("menu bar icon: missing, showing the text CC")
            return
        }
        let kind = icon.isTemplate ? "template" : "not a template"
        let pixels = icon.representations
            .map { "\($0.pixelsWide)x\($0.pixelsHigh)" }
            .sorted()
            .joined(separator: " and ")
        log.notice(
            "menu bar icon: \(kind, privacy: .public), \(Int(icon.size.width), privacy: .public)x\(Int(icon.size.height), privacy: .public) pt, \(pixels, privacy: .public) px")
    }

    /// Registers the fonts make-app.sh bundles, at launch, and says whether every face
    /// resolves, which CI checks in the app's log. Run with `swift run`, outside a bundle,
    /// there are none, and text falls back to the system's font.
    private func registerFonts() {
        Task {
            let fonts = await CCFontRegistry.registerBundledFonts()
            let resolved = fonts.resolved.map(\.postScriptName).joined(separator: ", ")
            if fonts.isComplete {
                log.notice("fonts: registered \(resolved, privacy: .public)")
            } else {
                let missing = fonts.missing.map(\.postScriptName).joined(separator: ", ")
                let errors = fonts.errors.joined(separator: "; ")
                log.error("fonts: missing \(missing, privacy: .public): \(errors, privacy: .public)")
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The last thing the app does. Nothing async runs after this, so the core is
        // stopped here, synchronously.
        core.stopBeforeExit()
    }
}

@MainActor
final class CoreModel: ObservableObject {
    @Published private(set) var status = "Starting the core…"
    /// The core's version, from its answer to hello, while a core that has answered runs.
    @Published private(set) var version: String?
    /// Every board this Mac holds a key for, in order: what the menu lists.
    @Published private(set) var boards: [BoardName] = [] {
        didSet { if boards != oldValue { boardsChanged?(boards) } }
    }
    var boardsChanged: (@MainActor ([BoardName]) -> Void)?
    /// Every board with a key in use, in order: what the core is handed, the Studio lists,
    /// and the onboarding counts as paired.
    @Published private(set) var boardsInUse: [BoardName] = [] {
        didSet { if boardsInUse != oldValue { boardsInUseChanged?(boardsInUse) } }
    }
    var boardsInUseChanged: (@MainActor ([BoardName]) -> Void)?
    /// The core as the Studio shows it: starting, running with its version, or stopped.
    private(set) var studioCore: StudioCore = .starting {
        didSet { if studioCore != oldValue { studioCoreChanged?(studioCore) } }
    }
    var studioCoreChanged: (@MainActor (StudioCore) -> Void)?
    /// Whether the core can be asked anything: what the pairing view offers depends on it.
    private(set) var availability: CoreAvailability = .running {
        didSet { if availability != oldValue { availabilityChanged?(availability) } }
    }
    var availabilityChanged: (@MainActor (CoreAvailability) -> Void)?

    /// The supervisor, made with the app; nil when the build has no core.
    let supervisor: CoreSupervisor?
    private let keys: any KeyStore

    init(keys: any KeyStore, sessions: any SessionStore) {
        self.keys = keys
        // Each core the supervisor starts gets every paired board's key in use, read from
        // the Keychain as it starts: at launch, and again after each restart. And the person's
        // session, once they signed in (CC-37), after it answered hello.
        supervisor = Self.coreExecutable().map { executable in
            CoreSupervisor(
                executable: executable,
                boards: {
                    do {
                        return try PairedBoards.credentials(in: keys) { entry, error in
                            keysLog.error(
                                "the key of \(entry.board.description, privacy: .public) was left out: \(String(describing: error), privacy: .public)")
                        }
                    } catch {
                        keysLog.error("the Keychain did not list the keys, and the core was not handed them: \(String(describing: error), privacy: .public)")
                        throw error
                    }
                },
                sessions: {
                    do {
                        return try SessionHandOver.credentials(from: sessions)
                    } catch {
                        keysLog.error("the Keychain did not hand over the session, and the core holds none: \(String(describing: error), privacy: .public)")
                        throw error
                    }
                })
        }
        if supervisor == nil {
            availability = .notRunning("The core is missing from this build.")
            studioCore = .stopped
        }
    }

    /// Starts the core through the supervisor, which hands it the boards before anything
    /// else and starts it again if it stops, at most three times a minute.
    func start() {
        guard let supervisor else {
            status = "The core is missing from this build"
            log.error("no core to start")
            return
        }
        Task {
            for await state in supervisor.states {
                show(state)
            }
        }
        Task {
            await supervisor.start()
        }
    }

    /// Reads again which boards the Keychain holds a key for, and which of them a key in
    /// use: their names only, which the Keychain gives without asking.
    func refreshBoards() {
        boards = PairedBoards.boards(in: keys)
        boardsInUse = PairedBoards.inUse(in: keys)
    }

    private func show(_ state: CoreSupervisor.State) {
        switch state {
        case .notStarted:
            version = nil
            studioCore = .starting
        case .stopped:
            version = nil
            availability = .notRunning("CC's core was stopped.")
            studioCore = .stopped
        case .starting(let restart):
            version = nil
            status = "Starting the core…"
            studioCore = .starting
            if restart > 0 {
                log.error("the core stopped while the app runs: starting it again, restart \(restart, privacy: .public) in the last minute")
            }
        case .ready(let hello):
            availability = .running
            version = hello.version
            studioCore = .running(version: hello.version)
            status = "\(hello.name) \(hello.version)"
            log.notice("core answered: \(hello.name, privacy: .public) \(hello.version, privacy: .public), protocol \(hello.protocol, privacy: .public)")
        case .failed(let reason):
            version = nil
            status = reason
            availability = .notRunning(reason)
            studioCore = .stopped
            // The reason is the supervisor's own words, with the core's last stderr line
            // stripped of any key.
            log.error("the core failed: \(reason, privacy: .public)")
        }
    }

    /// Asks the core who it is and logs its answer, as smoke.sh checks once a window has
    /// opened and closed.
    func logHello(after event: String) {
        guard let supervisor else {
            log.error("core not asked after \(event, privacy: .public): no core runs")
            return
        }
        Task {
            do {
                let hello = try await supervisor.call(Hello.self, Hello.Params(), timeout: .seconds(5))
                log.notice("core answered after \(event, privacy: .public): \(hello.name, privacy: .public) \(hello.version, privacy: .public)")
            } catch {
                log.error("core did not answer after \(event, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Closes the core's input and waits up to a second for it to exit; past that, ends it.
    /// No core starts after this.
    func stopBeforeExit() {
        guard let supervisor else { return }
        if supervisor.stopAndWait(timeout: .seconds(1)) {
            log.notice("core stopped before the app exits")
        } else {
            log.notice("core still running a second after the app stopped it: ended with SIGKILL")
        }
    }

    /// The core inside the app bundle. Run from `swift run`, there is no bundle, so
    /// CC_CORE_BIN names the core instead; a bundled app never reads it.
    static func coreExecutable() -> URL? {
        if Bundle.main.bundleURL.pathExtension == "app" {
            return Bundle.main.url(forAuxiliaryExecutable: "cc-core")
        }
        guard let path = ProcessInfo.processInfo.environment["CC_CORE_BIN"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }
}
