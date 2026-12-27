import AppKit
import CCBoardView
import CCCoreLink
import CCForMacUI
import CCPairing
import CCStudioModel
import Foundation
import Testing

/// The Studio's window: its keys, pressed with the key helper in a window the controller
/// opens, what each of its controls calls, and what a session with it leaves behind. In
/// ``WindowTests``, whose tests run one at a time: each brings the app forward and takes
/// the key window.
///
/// AppKit cannot name SwiftUI's buttons (see the pairing view's keys tests), so each stop Tab
/// reaches is told by what pressing it does: the Studio under test records each press, one
/// of its four actions or a board's room asked for, and changes nothing.
extension WindowTests {
    @Test func tabReachesEveryControlInReadingOrderAndEachCallsOneOfTheFourActions() async throws {
        guard try fullKeyboardAccess() else { return }
        for (name, state) in CCStudioStates.named {
            let studio = RecordedStudio(state)
            let expected = readingOrder(of: studio.screen)
            try await withStudio(studio, named: name) { keys in
                let walked = await walk(studio, with: keys, pressing: .space, stops: expected.count)
                check(walked, against: expected, in: name)
            }
        }
    }

    @Test func returnOpensARowsLinkCommandRReadsTheBoardAgainAndABoardShowsItsRoom() async throws {
        let counts = try #require(CCStudioStates.state(named: "counts"))
        let studio = RecordedStudio(counts)
        let expected = readingOrder(of: studio.screen)
        // Where focus was as the recorded Studio's window opened, which the walk with Return
        // proves is the first stop in reading order, the sidebar's top board; and where the walk
        // found pow/cc-app's board, by what its press asked for. The window the app's model opens
        // below lays them out the same.
        var openedAt: CGRect?
        var ccAppBoard: CGRect?
        try await withStudio(studio, named: "counts") { keys in
            // ⌘R reads the board shown again, wherever focus is.
            await keys.press(.r, modifiers: .command)
            _ = await poll(within: waitLimit) { !studio.presses.isEmpty }
            #expect(studio.presses == [.action(.readAgain(CCStudioStates.commitcycle))], "\(studio.presses)")
            studio.presses = []
            // Caps Lock on changes nothing: ⌘R still reads the board again.
            await keys.press(.r, modifiers: [.command, .capsLock])
            _ = await poll(within: waitLimit) { !studio.presses.isEmpty }
            #expect(studio.presses == [.action(.readAgain(CCStudioStates.commitcycle))], "⌘R with Caps Lock on: \(studio.presses)")
            studio.presses = []
            // Return on each control does what Space does: each row opens its own page.
            if try fullKeyboardAccess() {
                let walked = await walk(studio, with: keys, pressing: .return, stops: expected.count)
                check(walked, against: expected, in: "counts, with Return")
                openedAt = walked.start
                ccAppBoard = walked.stops.first { $0.presses == [.select(CCStudioStates.ccApp)] }?.frame
                // The walk's last Tab came back to its first stop: Return there with Caps Lock
                // on does what Return did there.
                studio.presses = []
                await keys.press(.return, modifiers: .capsLock)
                _ = await poll(within: waitLimit) { !studio.presses.isEmpty }
                #expect(
                    !studio.presses.isEmpty && studio.presses == walked.stops.first?.presses,
                    "Return with Caps Lock on did \(studio.presses), and without it \(walked.stops.first?.presses ?? [])")
            }
        }

        // With the app's own model, pow/cc-app's board pressed shows its room, and calls none of
        // the four. Tab goes to the board, where the walk with Return found it, and Space presses
        // it alone: with the app's model, Space on a world's button in the sidebar shows that
        // world, where no room is (CC-50), and no board's press brings the room back (CC-79).
        let recorded = RecordedActions()
        let model = CCStudioStates.model(counts, actions: recorded.actions)
        try await withStudio(model, named: "counts, the app's model") { keys in
            #expect(model.screen.room?.board == CCStudioStates.commitcycle)
            guard try fullKeyboardAccess() else { return }
            let first = try #require(openedAt, "focus was on nothing as the recorded Studio's window opened")
            let board = try #require(ccAppBoard, "the walk with Return reached no board that shows pow/cc-app's room")
            // The window opens with focus where the recorded Studio's did: on the first board in
            // reading order, the sidebar's top row, which is not always the board whose room shows
            // (CC-81). In the window, y grows upward.
            let opened = await poll(within: waitLimit) { stop(keys.focus) == first }
            let at = describe(stop(keys.focus))
            #expect(
                opened,
                "focus was at \(at) as the window opened, not on the first board, where the recorded Studio's window opened it, at \(describe(first)): \(keys.diagnosis)"
            )
            var reached: [CGRect?] = []
            for _ in 0..<expected.count where stop(keys.focus) != board {
                await keys.press(.tab)
                reached.append(stop(keys.focus))
            }
            let path = reached.map(describe).joined(separator: ", ")
            try #require(stop(keys.focus) == board, "Tab never reached pow/cc-app's board at \(describe(board)): it went to \(path); \(keys.diagnosis)")
            await keys.press(.space)
            _ = await poll(within: waitLimit) { model.screen.room?.board == CCStudioStates.ccApp }
            #expect(model.screen.room?.board == CCStudioStates.ccApp, "Space on pow/cc-app's board did not show its room: \(keys.diagnosis)")
            #expect(recorded.presses.isEmpty, "the board's press called \(recorded.presses)")
        }
    }

    @Test func commandWClosesTheWindowAndLeavesTheMenuBarItemAndTheCoreRunning() async throws {
        let application = NSApplication.shared
        // The main menu as SwiftUI gives this app, whose only scene is a menu bar extra:
        // Edit with Paste, and no Close anywhere.
        let menu = application.mainMenu
        application.mainMenu = swiftUIMainMenu()
        defer { application.mainMenu = menu }
        #expect(!CCMainMenu.hasClose(application.mainMenu))

        // The menu bar item, which stays, and the core with the board reader on it through
        // the app's own link, when this run has a core. What the reader tells the core is noted.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.title = "CC"
        defer { NSStatusBar.system.removeStatusItem(item) }
        let core = try await startCore()
        defer { core?.stopAndWait(timeout: .seconds(2)) }
        let told = core.map { ToldCore(core: $0) }
        let link = StudioLink(reader: told.map { BoardViewPoller(core: $0) })
        let heard = HeardEvents()
        let events = CCStudioWindow.Events(
            opened: {
                heard.list.append("opened")
                await link.events.opened()
            },
            cameForward: {
                heard.list.append("came forward")
                await link.events.cameForward()
            },
            closed: {
                heard.list.append("closed")
                await link.events.closed()
            })

        let controller = CCWindowController()
        let counts = try #require(CCStudioStates.state(named: "counts"))
        let studio = CCStudioWindow(model: CCStudioStates.model(counts), windows: controller, events: events)
        let window = CCScreenRenderer.nested { studio.show() }
        defer { CCScreenRenderer.nested { controller.closeAll() } }
        // Opening it gave the main menu Close, Command-W.
        #expect(CCMainMenu.hasClose(application.mainMenu), "\(CCMainMenu.describe(application.mainMenu))")
        report("the main menu with the Studio open: \(CCMainMenu.describe(application.mainMenu))")
        let keys = WindowKeys(window: window)
        let isKey = await keys.makeKey()
        try #require(isKey, "the Studio's window never became key: \(keys.diagnosis)")
        await studio.eventsHandled()
        let forward = heard.list.filter { $0 == "came forward" }.count

        // Another window takes the keys, and closes: the Studio came forward, once.
        let other = NSWindow(
            contentRect: CGRect(origin: .zero, size: CCCanary.screen.minimumSize), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        CCScreenRenderer.nested { other.makeKeyAndOrderFront(nil) }
        _ = await poll(within: waitLimit) { other.isKeyWindow }
        #expect(!window.isKeyWindow, "\(keys.diagnosis)")
        CCScreenRenderer.nested { other.close() }
        let isKeyAgain = await keys.makeKey()
        try #require(isKeyAgain, "the Studio's window did not become key again: \(keys.diagnosis)")
        await studio.eventsHandled()
        #expect(heard.list.filter { $0 == "came forward" }.count == forward + 1, "\(heard.list)")

        // SwiftUI makes its main menu again as the app runs, with no File menu: Close is back
        // in it once the main run loop has done its work, before any key comes.
        application.mainMenu = swiftUIMainMenu()
        #expect(!CCMainMenu.hasClose(application.mainMenu))
        let isBack = await poll(within: waitLimit) { CCMainMenu.hasClose(application.mainMenu) }
        #expect(isBack, "\(CCMainMenu.describe(application.mainMenu))")
        report("the main menu made again while the Studio is open: \(CCMainMenu.describe(application.mainMenu))")

        // ⌘W, through the key helper, closes the window through the main menu's Close.
        await keys.press(.w, modifiers: .command)
        _ = await poll(within: waitLimit) { studio.window == nil }
        #expect(
            studio.window == nil && !window.isVisible,
            "⌘W did not close the Studio: \(keys.diagnosis); main menu \(CCMainMenu.describe(application.mainMenu))")
        #expect(controller.openScreens.isEmpty)
        #expect(application.activationPolicy() == .accessory)
        await studio.eventsHandled()
        // Each event once, in order: opened first, closed last.
        #expect(heard.list.first == "opened" && heard.list.last == "closed", "\(heard.list)")
        #expect(heard.list.filter { $0 != "came forward" } == ["opened", "closed"], "\(heard.list)")
        // The core was told the window is open, and last that it closed: it reads no more.
        if let told {
            #expect(told.visibles.first == true && told.visibles.last == false, "reader.visible: \(told.visibles)")
        }
        // The menu bar item stays, and the core still answers.
        #expect(item.isVisible)
        if let core {
            let hello = try await core.call(Hello.self, Hello.Params(), timeout: .seconds(5))
            #expect(hello.name == "cc-core")
            report("⌘W closed the Studio, and the core still answers: \(hello.name) \(hello.version)")
        }
    }

    @Test func aSessionWritesOnlyTheAppsOwnDefaultsAndNoTaskTitleToDisk() async throws {
        let titles = CCStudioStates.named.flatMap { taskTitles(in: $0.state) }
        try #require(titles.count > 50)
        let defaults = UserDefaults.standard
        let appearanceBefore = defaults.object(forKey: AppDefaults.appearance)
        defer {
            defaults.set(appearanceBefore, forKey: AppDefaults.appearance)
            NSApplication.shared.appearance = nil
        }
        // This process's domain outlives the run. On a Mac that ran the tests before, it can
        // hold the appearance the session ends on, System, and the session's write would then
        // change nothing the comparison below sees (CC-47). The session starts with no
        // appearance kept, and the domain is read after that.
        if let appearanceBefore {
            report("the domain held the appearance \(appearanceBefore) before the session, which starts with none")
        }
        defaults.removeObject(forKey: AppDefaults.appearance)
        // CC-57: the sessions page's choices start from none too, and are put back as they were;
        // so do the SSH hosts named in Machines (CC-64), and the codex chosen (CC-65).
        let choiceKeys = [AppDefaults.checkouts, AppDefaults.claudePath, AppDefaults.cyclePath, AppDefaults.sshHosts, AppDefaults.codexPath]
        let choicesBefore = choiceKeys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(choiceKeys, choicesBefore) { defaults.set(value, forKey: key) } }
        for key in choiceKeys { defaults.removeObject(forKey: key) }
        let before = AppDefaultsDomain.values()
        // The menu bar item, as the app has one, about which AppKit keeps keys of its own.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.title = "CC"
        defer { NSStatusBar.system.removeStatusItem(item) }

        // A person opens the Studio in each state, reads the board again, tries each
        // appearance, opens a page, and closes the window.
        let store = AppearanceStore(defaults: defaults)
        let opened = OpenedPages()
        for (name, state) in CCStudioStates.named {
            let actions = StudioActions(
                open: { place in
                    // A pull request or a commit on github.com is the one place that leaves the app (CC-41).
                    if case .githubLink(let link) = place { opened.urls.append(link.url) }
                }, readAgain: { _ in }, showPairing: {},
                setAppearance: { $0.apply(to: NSApplication.shared) })
            let model = CCStudioStates.model(state, actions: actions, appearance: store)
            try await withStudio(model, named: name) { keys in
                await keys.press(.r, modifiers: .command)
                for appearance in [Appearance.dark, .light, .system] {
                    CCScreenRenderer.nested { model.actions.setAppearance(appearance) }
                    await CCScreenRenderer.settle(for: .milliseconds(100))
                }
                await keys.press(.w, modifiers: .command)
            }
        }
        // Nothing the session pressed opened the browser: no place is the console's (CC-41).
        #expect(opened.urls.isEmpty)

        // The defaults the session wrote are the app's own, and AppKit's for the menu bar item.
        let after = AppDefaultsDomain.values()
        let written = after.keys.filter { after[$0] != before[$0] }.sorted()
        report("the session wrote these defaults: \(written)")
        #expect(written.contains(AppDefaults.appearance))
        // Opening pages chooses nothing: no checkout, claude, codex or cycle is written, and no host.
        #expect(choiceKeys.allSatisfy { after[$0] == nil }, "\(written)")
        // The last choice the session made, System, is the one kept.
        #expect(after[AppDefaults.appearance] == Appearance.system.rawValue, "appearance: \(after[AppDefaults.appearance] ?? "none")")
        for key in written where !AppDefaults.owned.contains(key) {
            let reason = AppDefaultsDomain.appKitKeys.first { key.hasPrefix($0.prefix) }?.reason
            #expect(reason != nil, "the session wrote \(key), which is neither the app's key nor one of AppKit's listed")
        }
        // No value of the app's defaults holds a task's title.
        for (key, value) in after {
            for title in titles where value.contains(title) {
                Issue.record("the defaults key \(key) holds a task's title: \(title)")
            }
        }
        // No file under the app's Application Support or Caches holds one.
        var read = 0
        for folder in AppDefaultsDomain.folders() {
            for file in files(under: folder) {
                read += 1
                guard let data = try? Data(contentsOf: file) else { continue }
                for title in titles where data.range(of: Data(title.utf8)) != nil {
                    Issue.record("\(file.path) holds a task's title: \(title)")
                }
            }
        }
        report("read \(read) files under \(AppDefaultsDomain.folders().map(\.path))")
    }
}

/// The Studio's catalog entry: every state the task names, in its frame.
@Suite struct StudioCatalogTests {
    @Test func everyStateOfTheStudioIsInTheCatalogAtItsMinimumSize() {
        #expect(CCCatalog.entry("studio")?.screen == CCStudioPage.screen)
        #expect(CCStudioPage.entry.showsFocus)
        #expect(
            CCStudioPage.entry.states.map(\.name) == [
                "no-board-paired", "loading", "counts", "long-titles", "1500-tasks", "no-zones-no-requests",
                "cannot-be-reached", "not-paired", "paused", "wrong-board", "too-old", "outside-perimeter",
                "core-not-running", "stale-after-restart", "exporting", "export-failed", "export-saved", "questions",
            ])
        // The console's frame: a 250-point sidebar, in a window wider than 880 points.
        #expect(CCStudioPage.screen.minimumSize.width > 880)
    }

    @Test func noFixtureShowsATaskUpdatedAfterTheReadThatCarriedIt() {
        var checked = 0
        for (name, state) in CCStudioStates.named {
            for held in state.views.values {
                guard let read = held.view.lastOkAt.flatMap(PairingPresenter.date) else { continue }
                for task in held.view.inReview?.rows ?? [] {
                    guard let updated = task.updatedAt.flatMap(PairingPresenter.date) else { continue }
                    checked += 1
                    #expect(updated <= read, "\(name): \(task.id) was updated after the read of \(held.view.board) that carried it")
                }
            }
        }
        #expect(checked > 30)
    }
}

// MARK: - What a press did

/// What one press in the Studio did: one of its fourteen actions, a board's room asked for,
/// more of a room's lists, or Back from a page.
enum StudioPress: Equatable, CustomStringConvertible {
    case action(StudioAction)
    case select(BoardName)
    case showMore(BoardName, BoardView.GrowingList)
    /// Back, from a page.
    case back
    /// CC-72: a list's Previous or Next, turning it to its page.
    case turn(ListTurn)

    var description: String {
        switch self {
        case .action(.open(let place)): "open \(place)"
        case .action(.readAgain(let board)): "read \(board) again"
        case .action(.showPairing): "open the pairing window"
        case .action(.setAppearance(let appearance)): "set \(appearance.rawValue)"
        case .action(.showNotifications): "open the Notifications window"
        case .action(.decide(let write)):
            if let decision = write.decision, let request = write.request {
                "confirm \(decision.rawValue) \(request.id) on \(write.board)"
            } else {
                "confirm \(write.authenticationReason)"
            }
        case .action(.showMore(let place, let part)): "read more of \(place): \(part.rawValue)"
        case .action(.copy(let text)): "copy \(text)"
        case .action(.exportBoard(let board)): "export \(board)"
        case .action(.compose(let kind)): "open the form \(kind)"
        case .action(.plan(let step)): "open the plan step \(step)"
        case .action(.showWorld(let world)): "show the world \(world.rawValue)"
        case .action(.choose(let choice)): "choose \(choice)"
        // CC-64
        case .action(.hosts(let change)): "change Machines: \(change)"
        case .select(let board): "show \(board)'s room"
        case .showMore(let board, let list): "show more of \(board)'s \(list.rawValue)"
        case .back: "go back"
        case .turn(let turn): "turn \(turn)"
        }
    }
}

/// The fourteen actions, each recording its call and doing nothing else.
@MainActor
final class RecordedActions {
    var presses: [StudioPress] = []

    var actions: StudioActions {
        StudioActions(
            open: { [weak self] in self?.presses.append(.action(.open($0))) },
            readAgain: { [weak self] in self?.presses.append(.action(.readAgain($0))) },
            showPairing: { [weak self] in self?.presses.append(.action(.showPairing)) },
            setAppearance: { [weak self] in self?.presses.append(.action(.setAppearance($0))) },
            showNotifications: { [weak self] in self?.presses.append(.action(.showNotifications)) },
            decide: { [weak self] in self?.presses.append(.action(.decide($0))) },
            showMore: { [weak self] place, part in self?.presses.append(.action(.showMore(place, part))) },
            copy: { [weak self] in self?.presses.append(.action(.copy($0))) },
            exportBoard: { [weak self] in self?.presses.append(.action(.exportBoard($0))) },
            compose: { [weak self] in self?.presses.append(.action(.compose($0))) },
            plan: { [weak self] in self?.presses.append(.action(.plan($0))) },
            showWorld: { [weak self] in self?.presses.append(.action(.showWorld($0))) },
            choose: { [weak self] in self?.presses.append(.action(.choose($0))) },
            // CC-64
            hosts: { [weak self] in self?.presses.append(.action(.hosts($0))) })
    }
}

/// A Studio held in one of the catalog's states: every press is recorded, the board a
/// press asks for included, and none changes what the window shows.
@MainActor
final class RecordedStudio: StudioViewModel {
    private let fixture: StudioModel
    private let recorded = RecordedActions()
    var onChange: (@MainActor () -> Void)?

    init(_ state: StudioState) {
        fixture = CCStudioStates.model(state)
    }

    var presses: [StudioPress] {
        get { recorded.presses }
        set { recorded.presses = newValue }
    }

    var screen: StudioScreen { fixture.screen }
    var actions: StudioActions { recorded.actions }

    func select(_ board: BoardName) {
        recorded.presses.append(.select(board))
    }

    func showMore(_ list: BoardView.GrowingList, of board: BoardName) {
        recorded.presses.append(.showMore(board, list))
    }

    func back() {
        recorded.presses.append(.back)
    }

    // CC-72
    func turn(_ turn: ListTurn) {
        recorded.presses.append(.turn(turn))
    }
}

/// Every control of a screen, in reading order, by what pressing it does: a column at a
/// time, the sidebar's boards, then at its foot the This Mac card's two buttons, the worlds'
/// switcher while it shows (CC-50, CC-55) and the appearance control, then the room's top bar,
/// its line and its rows from the top; in the Office, its controls room by room, then the
/// person's own office's, as ``OfficeLayout`` orders them in the window at its smallest. The
/// places are the presenters'.
@MainActor
func readingOrder(of screen: StudioScreen) -> [StudioPress] {
    var stops = screen.boards.map { StudioPress.select($0.board) }
    stops.append(.action(.showPairing))
    stops.append(.action(.showNotifications))
    stops += (screen.worlds?.options ?? []).map { StudioPress.action($0.intent.action) }
    stops += Appearance.allCases.map { StudioPress.action(.setAppearance($0)) }
    if let world = screen.world, world.world == .office {
        let floor = CCStudioOffice.floor(in: CCStudioPage.screen.minimumSize)
        stops += OfficeLayout(world, size: floor).controls.map { StudioPress.action(.open($0.place)) }
    } else if let room = screen.room {
        if let newTask = room.newTask {
            stops.append(.action(newTask.action))
        }
        if let button = room.notice?.button {
            stops.append(.action(button.action))
        }
        if let list = room.inProgress {
            stops += list.rows.map { StudioPress.action(.open($0.place)) }
            if let more = list.more, more.canShowMore {
                stops.append(.showMore(more.board, more.list))
            }
        }
        if let waiting = room.waiting {
            if let requests = waiting.requests {
                stops.append(.action(.open(requests.place)))
            }
            // CC-67: the questions of the sessions the person started, after the requests.
            stops += waiting.questions.map { StudioPress.action(.open($0.place)) }
            stops += waiting.review.map { StudioPress.action(.open($0.place)) }
            if let more = waiting.more, more.canShowMore {
                stops.append(.showMore(more.board, more.list))
            }
        }
        // The Board page (CC-31), first in the card of the board's pages.
        if let board = room.boardPage {
            stops.append(.action(.open(board.place)))
        }
        if let zones = room.zones {
            stops.append(.action(.open(zones.place)))
        }
        if let plans = room.plans {
            stops.append(.action(.open(plans.place)))
        }
        // CC-33: the audit trail and the files' history.
        if let audit = room.audit {
            stops.append(.action(.open(audit.place)))
        }
        if let files = room.files {
            stops.append(.action(.open(files.place)))
        }
        // CC-57: this Mac's agent sessions, in a card of their own.
        if let sessions = room.sessions {
            stops.append(.action(.open(sessions.place)))
        }
        // The zones' owners and the board's settings (CC-34).
        if let owners = room.owners {
            stops.append(.action(.open(owners.place)))
        }
        if let settings = room.settings {
            stops.append(.action(.open(settings.place)))
        }
        // CC-36: the GitHub page, then Export while it can be pressed.
        if let github = room.github {
            stops.append(.action(.open(github.place)))
        }
        if let export = room.export, export.isEnabled, !export.isBusy {
            stops.append(.action(export.action))
        }
    } else if screen.empty != nil {
        stops.append(.action(.showPairing))
    }
    return stops
}

// MARK: - Walking the window with the keys

/// The stops Tab reached, each with what the key pressed there did.
struct Walk: CustomStringConvertible {
    struct Stop {
        let frame: CGRect?
        let presses: [StudioPress]
        /// The keys of the stop, the Tab to it and the key pressed there, pressed while the app
        /// had no key window, each of which went to none (CC-81).
        var lost: [String] = []
    }

    /// What had focus before the first Tab.
    let start: CGRect?
    var stops: [Stop] = []
    /// Where the Tab after the last stop went.
    var end: CGRect?
    /// That Tab, if it was pressed while the app had no key window.
    var endLost: [String] = []

    var description: String {
        stops.enumerated().map { index, stop in
            let lost = stop.lost.isEmpty ? "" : " (pressed while the app had no key window: \(stop.lost.joined(separator: ", ")))"
            return "\(index): \(describe(stop.frame)): \(stop.presses.map(\.description).joined(separator: "; "))\(lost)"
        }.joined(separator: "\n")
    }

    /// For a failure to end with: nothing, or how many of the walk's keys went to no window, as
    /// another app had the front or a person at the Mac clicked one.
    var lostKeys: String {
        let count = stops.reduce(0) { $0 + $1.lost.count } + endLost.count
        return count == 0 ? "" : "\n\(count) of the walk's keys were pressed while the app had no key window, and went to none"
    }
}

/// Presses Tab, then `key`, `stops` times, recording what each press did, then Tab once more.
@MainActor
func walk(_ studio: RecordedStudio, with keys: WindowKeys, pressing key: WindowKeys.Key, stops: Int) async -> Walk {
    var walk = Walk(start: stop(keys.focus))
    for _ in 0..<stops {
        let lost = keys.lost.keys.count
        await keys.press(.tab)
        let frame = stop(keys.focus)
        let pressed = studio.presses.count
        await keys.press(key)
        walk.stops.append(Walk.Stop(frame: frame, presses: Array(studio.presses[pressed...]), lost: Array(keys.lost.keys[lost...])))
    }
    let lostBeforeEnd = keys.lost.keys.count
    await keys.press(.tab)
    walk.end = stop(keys.focus)
    walk.endLost = Array(keys.lost.keys[lostBeforeEnd...])
    return walk
}

/// The walk pressed every control once, each calling one thing, in reading order, and the Tab
/// after the last came back to the first: Tab goes round the window's controls in reading
/// order. Focus starts on the first of them: the sidebar's first board, or with no board
/// paired, This Mac's Pair a board….
@MainActor
func check(_ walk: Walk, against expected: [StudioPress], in name: String) {
    let did = walk.stops.map { $0.presses.count == 1 ? $0.presses[0] : nil }
    let shown = expected.enumerated().map { "\($0.offset): \($0.element)" }.joined(separator: "\n")
    #expect(!did.contains(nil), "\(name): a stop did not do one thing:\n\(walk)\(walk.lostKeys)")
    #expect(walk.end == walk.stops.first?.frame, "\(name): the Tab after the last stop went to \(describe(walk.end))\(walk.lostKeys)")
    // The order round the window is the reading order.
    let turn = (0..<max(did.count, 1)).first { offset in
        Array(did[offset...] + did[..<offset]) == expected.map(Optional.some)
    }
    #expect(turn != nil, "\(name): Tab and the key pressed did\n\(walk)\nand reading order is\n\(shown)\(walk.lostKeys)")
    if let turn {
        // Focus was on the first stop in reading order as the window opened.
        let first = walk.stops[turn].frame
        #expect(
            walk.start != nil && walk.start == first,
            "\(name): focus was at \(describe(walk.start)) as the window opened, not on the first stop, \(expected[0]), at \(describe(first))")
        report("\(name): \(expected.count) stops in reading order, from stop \(turn), with focus first at \(describe(walk.start))")
    }
}

/// Opens a Studio of `model` in a window of its own, makes it key, runs `body`, and closes it.
@MainActor
func withStudio(
    _ model: any StudioViewModel, named name: String, _ body: @MainActor (WindowKeys) async throws -> Void
) async throws {
    let controller = CCWindowController()
    let studio = CCStudioWindow(model: model, windows: controller, events: .none)
    let window = CCScreenRenderer.nested { studio.show() }
    defer { CCScreenRenderer.nested { controller.closeAll() } }
    let keys = WindowKeys(window: window)
    let isKey = await keys.makeKey()
    try #require(isKey, "\(name): the Studio's window never became key: \(keys.diagnosis)")
    // The window opens at its smallest, which the reading order lays the Office out at. One that
    // something resized as it opened, as a window manager or a person at the Mac can, is given
    // that size back (CC-81).
    let minimum = CCStudioPage.screen.minimumSize
    if window.contentLayoutRect.size != minimum {
        report("\(name): the Studio's window was \(window.contentLayoutRect.size) as it opened, not \(minimum): it is given that size back")
        CCScreenRenderer.nested {
            window.setContentSize(CGSize(width: minimum.width, height: minimum.height + CCScreenWindow.band(of: window)))
        }
    }
    await CCScreenRenderer.settle(for: .milliseconds(300))
    try await body(keys)
    _ = await poll(within: waitLimit) { studio.window == nil || !window.isVisible }
}

// MARK: - The app's surroundings

/// The main menu SwiftUI gives an app whose only scene is a menu bar extra: the app menu,
/// Edit with its shortcuts, View, Window without Close, and Help.
@MainActor
func swiftUIMainMenu() -> NSMenu {
    let menu = NSMenu()
    func add(_ title: String, _ items: [NSMenuItem]) {
        let submenu = NSMenu(title: title)
        for item in items {
            submenu.addItem(item)
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
    }
    add("CC for Mac", [NSMenuItem(title: "Quit CC for Mac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")])
    add(
        "Edit",
        CCMainMenu.editShortcuts.map { shortcut in
            let item = NSMenuItem(title: NSStringFromSelector(shortcut.action), action: shortcut.action, keyEquivalent: shortcut.key)
            item.keyEquivalentModifierMask = shortcut.modifiers
            return item
        })
    add("View", [])
    add("Window", [NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")])
    add("Help", [])
    return menu
}

/// The core at CC_CORE_BIN, started by a supervisor with no board, as the app starts it,
/// once it has answered. Nil where the run has no core; CI always gives one.
@MainActor
func startCore() async throws -> CoreSupervisor? {
    guard let path = ProcessInfo.processInfo.environment["CC_CORE_BIN"], !path.isEmpty else {
        try #require(ProcessInfo.processInfo.environment["CI"] != "true", "CI runs the window tests with CC_CORE_BIN set")
        report("CC_CORE_BIN is not set, so whether the core still runs was not checked")
        return nil
    }
    let supervisor = CoreSupervisor(executable: URL(fileURLWithPath: path)) { [] }
    await supervisor.start()
    let hello = try await supervisor.call(Hello.self, Hello.Params(), timeout: .seconds(15))
    report("the core answers before the window opens: \(hello.name) \(hello.version)")
    return supervisor
}

/// The window's events, as the app hears them, in order.
@MainActor
final class HeardEvents {
    var list: [String] = []
}

/// A core whose every call goes through, with a note of what each `reader.visible` said.
final class ToldCore: CoreCalling, @unchecked Sendable {
    private let core: any CoreCalling
    private let lock = NSLock()
    private var said: [Bool] = []

    init(core: any CoreCalling) {
        self.core = core
    }

    /// Each `reader.visible`'s `visible`, in the order it was sent.
    var visibles: [Bool] {
        lock.withLock { said }
    }

    func call<Method: CoreMethod>(_ method: Method.Type, _ params: Method.Params?, timeout: Duration) async throws -> Method.Result {
        if let visible = params as? ReaderVisible.Params {
            lock.withLock { said.append(visible.visible) }
        }
        return try await core.call(method, params, timeout: timeout)
    }
}

/// Every task title a fixture state holds.
func taskTitles(in state: StudioState) -> [String] {
    state.views.values.flatMap { held in
        (held.view.inProgress?.rows.map(\.title) ?? []) + (held.view.inReview?.rows.map(\.title) ?? [])
    }
}

/// The defaults of this process, which a session with the Studio writes as the app writes its
/// own, and the folders the app could keep files in.
enum AppDefaultsDomain {
    /// The keys AppKit writes of its own for an app with a menu bar item, by exact prefix,
    /// each with its reason.
    static let appKitKeys: [(prefix: String, reason: String)] = [
        ("NSStatusItem Preferred Position ", "AppKit keeps where in the menu bar the menu bar item sits"),
        ("NSStatusItem Visible", "AppKit keeps whether the menu bar item is shown in the menu bar"),
    ]

    /// Every key of this process's own domain, for the current user on any host, with its
    /// value written out as text: a string's, a number's, data's as UTF-8, and every value in
    /// an array or a dictionary.
    static func values() -> [String: String] {
        let app = kCFPreferencesCurrentApplication
        CFPreferencesAppSynchronize(app)
        let keys = (CFPreferencesCopyKeyList(app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]) ?? []
        var values: [String: String] = [:]
        for key in keys {
            values[key] = text(of: CFPreferencesCopyValue(key as CFString, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
        }
        return values
    }

    /// The app's Application Support and Caches folders, under its bundle identifier and
    /// under this process's.
    static func folders() -> [URL] {
        let names = Set(["com.commitcycle.mac", Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName])
        let bases = [FileManager.SearchPathDirectory.applicationSupportDirectory, .cachesDirectory].flatMap {
            FileManager.default.urls(for: $0, in: .userDomainMask)
        }
        return bases.flatMap { base in names.sorted().map { base.appendingPathComponent($0, isDirectory: true) } }
    }

    private static func text(of value: Any?) -> String {
        switch value {
        case let data as Data: String(decoding: data, as: UTF8.self)
        case let array as [Any]: array.map(text(of:)).joined(separator: "\n")
        case let dictionary as [String: Any]: dictionary.map { "\($0.key)=\(text(of: $0.value))" }.joined(separator: "\n")
        case let value?: String(describing: value)
        case nil: ""
        }
    }
}

/// Every file under a folder, if it exists.
func files(under folder: URL) -> [URL] {
    guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else {
        return []
    }
    return enumerator.compactMap { $0 as? URL }.filter { url in
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
}

/// A line in the test log, for the run's record of what the keys did.
private func report(_ line: String) {
    FileHandle.standardError.write(Data("StudioTests: \(line)\n".utf8))
}
