import AppKit
import CCCoreLink
import CCForMacUI
import CCPairing
import CCStudioModel

/// The Studio window, and what feeds it: the boards the Keychain holds a key in use for,
/// each board's view and the boards the core holds from the board reader, and the core's
/// state. The window reads nothing itself: the reader polls the core while the window is
/// open, and while it is not, for CC's menu, which shows the same model; only the core
/// reads the boards.
///
/// ``show()`` is every way in: Open CC, a reopen from Finder or the Dock, a launch with a
/// board paired, and the end of the onboarding. ``find()`` opens the find panel over it:
/// ⌘K in the window, Find… in the main menu and in CC's menu (CC-24).
///
/// A pending request's Approve or Deny opens the confirmation sheet over the window (CC-29):
/// one at a time, sent by the core once Touch ID or the Mac's password passed, and never
/// before. New task…, File a task…, Scope it… and Ask for access… open a form over the window
/// (CC-38), whose write goes through the same sheet, which hangs from the form. A plan's steps
/// (CC-39) open their form or the plan's editor over the window, and the confirmation sheet
/// of the write it proposes over that.
///
/// This Mac's agent sessions (CC-57) come from the core while the window is open, and while it
/// is closed every 5 seconds, naming no claude, while the app wants them (CC-67); the sessions
/// page's Choose… opens an open panel over the window: a board's checkout, which the core checks,
/// or the claude or the cycle the app names, which a stat checks. What is taken is kept in the
/// app's defaults.
///
/// The SSH hosts the person names in the sessions page's Machines (CC-64) are kept in the app's
/// defaults, and while the window is open the core reads their sessions through /usr/bin/ssh, one
/// host at a time; the close ends once the round under way is over.
///
/// A session's page holds its terminal (CC-61): the attach the core names for the session's
/// herdr-core terminal, which the page's view runs, and where only the person's keys and paste
/// reach the session.
///
/// The guided setup on the Machines page (CC-82): once a connector is made for a client, the core
/// reads the machines list until the board saw it call, then what the setup wrote, only while the
/// window is open and for 15 minutes at most each; the close stops the wait, and the page says so.
@MainActor
final class AppStudio {
    let model: StudioModel
    private let link: StudioLink
    private let sessions: SessionsLink
    // CC-64
    private let hosts: HostsLink
    // CC-82
    private let setup: SetupLink
    private let window: CCStudioWindow
    private let findPanel: CCFindPanel
    private let desk: WriteDesk
    private let sheet: CCWriteSheet
    private let forms: TaskFormDesk
    private let formSheet: CCTaskFormSheet
    private let plans: PlanDesk
    private let planSheet: CCPlanSheet

    /// A Studio fed by `core`, whose Pair a board… and Pair again call `showPairing`, whose
    /// This Mac card's Notifications… calls `showNotifications`, which opens Settings at its
    /// Notifications tab (CC-77), and whose appearance is the app's one choice, which Settings
    /// and the onboarding make: the Studio offers none of its own.
    init(
        core: CoreModel, windows: CCWindowController, appearance: AppAppearance,
        showPairing: @escaping @MainActor @Sendable () -> Void,
        showNotifications: @escaping @MainActor @Sendable () -> Void
    ) {
        guard let links = StudioLinks(base: CCAddress.base) else {
            preconditionFailure("CC's address is not a web address: \(CCAddress.base)")
        }
        let link = StudioLink(reader: core.supervisor.map { BoardViewPoller(core: $0) }, handOvers: core.supervisor?.handOvers)
        self.link = link
        // CC-57: this Mac's sessions, and the sessions page's choices, kept in the app's defaults.
        let sessions = SessionsLink(core: core.supervisor, store: MacSetupStore(defaults: .standard), home: NSHomeDirectory())
        self.sessions = sessions
        // CC-64: the SSH hosts named in Machines, kept in the app's defaults, and their sessions.
        let hosts = HostsLink(core: core.supervisor, store: HostsStore(defaults: .standard))
        self.hosts = hosts
        // CC-82: the guided setup's reads, which keep nothing in the defaults.
        let setup = SetupLink(core: core.supervisor)
        self.setup = setup
        // Every place opens here: a pull request or a commit on github.com in the browser, any
        // other in this window. No place is the console's (CC-41).
        let inApp = InAppPlaces()
        // Approve and Deny propose here: the desk, once it exists, which needs the model.
        let decisions = Decisions()
        let exports = Exports()
        // New task… and the other forms open here: the forms' desk, once it exists (CC-38).
        let composer = Composer()
        // A plan's steps go here: the plan desk, once it exists, which needs the model too.
        let steps = PlanSteps()
        let actions = link.actions(
            open: { place in
                if case .githubLink(let github) = place {
                    // CC-36: a pull request or a commit of the board's repository, on github.com.
                    GitHubPage.open(github)
                } else {
                    inApp.show?(place)
                }
            },
            showPairing: showPairing,
            // CC-77: no control of the Studio's sets the appearance any more: Settings' does.
            setAppearance: { _ in },
            showNotifications: showNotifications,
            decide: { decisions.propose?($0) },
            pasteboard: SystemPasteboard(),
            exportBoard: { exports.exporter?.export($0) },
            compose: { composer.open?($0) },
            plan: { steps.perform?($0) },
            choose: { [weak sessions] in sessions?.choose($0) },
            // CC-64: Machines' Add and Remove.
            hosts: { [weak hosts] in hosts?.change($0) })
        // The world a person chose, kept in the app's defaults (CC-50): Rooms until they choose another.
        let model = StudioModel(links: links, appearance: appearance.store, world: WorldStore(defaults: .standard), actions: actions)
        self.model = model
        // CC-61: a session's terminal on its page, the attach the core names for it, which the
        // page's view runs. With no core, the page says where claude runs, and shows no terminal.
        var terminal = StudioSessionTerminal.words
        if let supervisor = core.supervisor {
            terminal = .attach { try await supervisor.terminalAttach($0) }
        }
        // The window's events go to the reader one at a time, in the order they came, then to
        // this Mac's sessions (CC-57), then to the SSH hosts' (CC-64), and then to the guided
        // setup's wait (CC-82).
        let window = CCStudioWindow(
            model: model, windows: windows,
            events: link.events.followed(by: sessions.events).followed(by: hosts.events).followed(by: setup.events),
            terminal: terminal)
        self.window = window
        // CC-57: Choose… opens its open panel over the window.
        sessions.panel = { [weak window, weak model] choice in
            await OpenPanel.choose(SessionsPresenter.panel(choice, mac: model?.state.mac ?? MacSetup()), over: window?.window)
        }
        // Export (CC-36): the core reads the board's export, and the save panel, over the
        // window, writes it where the person chooses.
        exports.exporter = BoardExporter(core: core.supervisor, model: model) { [weak window] export in
            await ExportPanel.save(export, over: window?.window)
        }
        // A room, or a page over its board's room: the window comes forward at it.
        inApp.show = { [weak model, weak window] place in
            model?.open(place)
            window?.show()
        }
        // ⌘K: the find panel, its model asking the core's find, which answers from what the
        // core already read. Return opens a place through the Studio's own action, above.
        let holder = FindPanelHolder()
        let find = FindLink.model(asking: core.supervisor, studio: model, close: { holder.panel?.hide() })
        let findPanel = CCFindPanel(model: find, over: { [weak window] in window?.window })
        holder.panel = findPanel
        self.findPanel = findPanel

        // Decisions: one confirmation at a time, its sheet over the window, Touch ID before the
        // core sends it. The sheet goes as the confirmation closes: Cancel, Escape or Close.
        let desk = WriteLink.desk(core: core.supervisor, studio: model, authenticator: TouchIDAuthenticator())
        // A form's write hangs its sheet from the form, which waits under it (CC-38); so does a
        // plan's form's or editor's (CC-39).
        let formSheet = CCTaskFormSheet(over: { [weak window] in window?.window })
        let planSheet = CCPlanSheet(over: { [weak window] in window?.window })
        let sheet = CCWriteSheet(over: { [weak window, weak formSheet, weak planSheet] in
            planSheet?.window ?? formSheet?.window ?? window?.window
        })
        desk.onOpen = { [weak sheet] in sheet?.present($0) }
        desk.onClose = { [weak sheet] _ in sheet?.dismiss() }
        decisions.propose = { [weak desk] in _ = desk?.propose($0) }
        // CC-41: a credential the board made is copied from its sheet, as a secret.
        desk.pasteboard = SystemPasteboard()
        self.desk = desk
        self.sheet = sheet

        // The forms (CC-38): one at a time, its sheet over the window. Each proposes its write
        // to the desk above, and learns how it ended as the confirmation closes. CC-74: the scope
        // form and the amendment read the task's spec whole through the core first. CC-85: the
        // scope form asks the core how near its task is to the gate as the person types.
        let forms = TaskFormDesk(
            studio: model, propose: { [weak desk] write, closed in desk?.propose(write, closed: closed) != nil },
            reader: CoreTaskSpecReader(core: core.supervisor), readiness: CoreGateReadinessReader(core: core.supervisor))
        forms.onOpen = { [weak formSheet] in formSheet?.present($0) }
        forms.onClose = { [weak formSheet] _ in formSheet?.dismiss() }
        composer.open = { [weak forms, weak window] kind in
            window?.show()
            forms?.open(kind)
        }
        self.forms = forms
        self.formSheet = formSheet

        // A plan's steps (CC-39): one form or editor at a time, its writes through the desk above.
        let plans = PlanLink.desk(core: core.supervisor, writes: desk, studio: model)
        plans.onOpen = { [weak planSheet] in planSheet?.present($0) }
        plans.onClose = { [weak planSheet] _ in planSheet?.dismiss() }
        steps.perform = { [weak plans] in plans?.perform($0) }
        self.plans = plans
        self.planSheet = planSheet

        // The boards with a key in use: those the core is handed, and reads.
        model.paired(core.boardsInUse)
        model.coreChanged(core.studioCore)
        core.boardsInUseChanged = { [weak model] in model?.paired($0) }
        core.studioCoreChanged = { [weak model] in model?.coreChanged($0) }
        link.feed(model)
        sessions.feed(model)
        // CC-64
        hosts.feed(model)
        // CC-82
        setup.feed(model)
        // CC's menu shows every board whenever the app runs: the poll follows from launch,
        // and the core keeps each board current from its events feed while no window is open.
        if let reader = link.reader { Task { await reader.follow(true) } }
        // ⌘K in the window, and Find… with ⌘K in the main menu while any window is open.
        window.onFind = { [weak self] in self?.find() }
        CCMainMenu.find = CCMenuCommand { [weak self] in self?.find() }
    }

    /// Opens the find panel over the Studio, or over the screen the pointer is on while the
    /// Studio is closed: the app comes forward first, so the panel takes the keyboard, as
    /// Find… in CC's menu needs. Unsure until it is seen on a Mac: should the panel ever open
    /// without the keyboard after Find… in CC's menu, give it the nonactivatingPanel style,
    /// which takes keys without the app being active.
    func find() {
        CCWindowController.bringForward(NSApplication.shared)
        findPanel.show()
    }

    /// Opens a place through the Studio's own action, as its rows do: the menu's rows come
    /// here, and the Studio comes forward at the place's page.
    func open(_ place: Place) {
        model.actions.open(place)
    }

    /// Opens a form of CC-38's over the Studio, as the menu's New task… does: the Studio comes
    /// forward first.
    func compose(_ kind: TaskFormKind) {
        model.actions.compose(kind)
    }

    /// Opens the window, or brings it forward.
    func show() {
        window.show()
    }

    /// Whether the sessions' poll asks while the window is closed (CC-67): the app's choice, from
    /// the Island and the Questions notifications.
    func pollSessionsWhileClosed(_ wanted: Bool) {
        Task { [sessions] in await sessions.pollWhileClosed(wanted) }
    }

    // MARK: - CC-41

    /// Proposes a write from outside the window, as the pairing window's Confirm the code:
    /// the window comes forward with the confirmation sheet over it, sent behind Touch ID.
    func propose(_ write: ProposedWrite) {
        window.show()
        _ = desk.propose(write)
    }

    // MARK: - CC-75

    /// Proposes a write from the Account window, a new project or a repository: the window comes
    /// forward with the confirmation sheet over it. True when the desk took it, and then
    /// `closed` is called as its sheet closes; false while another write's sheet is open.
    func propose(_ write: ProposedWrite, closed: @escaping @MainActor (WriteOutcome?) -> Void) -> Bool {
        window.show()
        return desk.propose(write, closed: closed) != nil
    }

    /// Where a sheet's offer to pair this Mac with a board it made goes, once the person chose
    /// it: the app's Pair a board, with the board typed in.
    func pairOffered(_ pair: @escaping @MainActor (BoardName) -> Void) {
        desk.onPair = pair
    }

    // MARK: - CC-68

    /// Shows a world, as the switcher does: the onboarding's last step, so that Open CC opens
    /// the Studio in it.
    func showWorld(_ world: World) {
        model.actions.showWorld(world)
    }

    /// Choose… on the onboarding's tools or repositories, or on Settings' Tools tab (CC-77): the
    /// sessions page's open panel, over `window` while it is open, and the choice checked and kept
    /// as the page's.
    func choose(_ choice: MacChoice, over window: @escaping @MainActor () -> NSWindow?) {
        let model = model
        sessions.choose(choice) { [weak model] choice in
            await OpenPanel.choose(SessionsPresenter.panel(choice, mac: model?.state.mac ?? MacSetup()), over: window())
        }
    }

    /// Looks for claude and cycle again, as the window does as it opens: the onboarding's tools,
    /// as they show, and Settings' Tools tab (CC-77).
    func lookForPrograms() {
        let sessions = sessions
        Task { [weak sessions] in await sessions?.lookForProgramsAgain() }
    }
}

/// Where the Studio's action sends a place inside the app: set once the window exists.
@MainActor
private final class InAppPlaces {
    var show: ((Place) -> Void)?
}

/// Where the Studio's Approve and Deny send a decision: the desk, set once it exists.
@MainActor
private final class Decisions {
    var propose: ((ProposedWrite) -> Void)?
}

/// Export's exporter, for the Studio's action: set once the model exists, which it tells.
@MainActor
private final class Exports {
    var exporter: BoardExporter?
}

/// Where the Studio's New task… and the other forms open: the forms' desk, set once it exists.
@MainActor
private final class Composer {
    var open: ((TaskFormKind) -> Void)?
}

/// Where the Studio's plan steps go: the plan desk, set once it exists.
@MainActor
private final class PlanSteps {
    var perform: ((PlanStep) -> Void)?
}

/// The find panel, for its model's close: set once the panel exists, which needs the model.
@MainActor
private final class FindPanelHolder {
    weak var panel: CCFindPanel?
}
