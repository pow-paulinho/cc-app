import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// Every link the presenters make (CC-21, criterion 1). Each presenter, the pages' among
/// them, runs over every state the catalog draws, and every value it returns is walked to its leaves: each
/// ``Place`` found is collected, and nothing else may lead anywhere. A place opens a page
/// inside the app, or it is a ``ConsoleLink`` of one of the two named kinds, the things
/// that write and the app does not: deciding (New task is the app's own form since CC-38, and
/// pairing's Connect a machine went once the app confirms a pairing code itself, CC-41); or,
/// since CC-36, a ``GitHubLink``: a pull request or a commit of the board's repository on
/// github.com. A URL anywhere in a screen, a second kind of console link, a third kind of
/// GitHub link, or a new kind of place fails the test, and so does a presenter that yields no
/// place at all: the test cannot pass by seeing nothing.
@Suite @MainActor struct LinkTests {
    /// The console links the app keeps, by kind: exactly this one, until its server task lands
    /// (CC-1486). New task went when the app learned to file one itself (CC-38), and Connect a
    /// machine when it learned to confirm a pairing code (CC-41).
    static let consoleKinds: [ConsoleLink.Kind] = [.decide]

    @Test func theConsoleLinksAreExactlyTheTwoNamedKinds() {
        #expect(ConsoleLink.Kind.allCases == Self.consoleKinds)
    }

    /// The console's page each link opens, case by case: its path and its fragment. A new
    /// case of ``ConsoleLink`` does not compile here until it is named, and a link's URL that
    /// moves fails the walk below.
    static func consolePage(_ link: ConsoleLink) -> (path: String, fragment: String?) {
        switch link {
        case .decide(_, .task(let id)): ("/board", id)
        }
    }

    @Test func eachConsoleLinkOpensTheConsolesPageForItAndNoOther() throws {
        let links = try #require(PairingFixtures.console)
        let board = StudioFixtures.ccApp
        let pinned: [(ConsoleLink, String, String)] = [
            (.decide(board, .task("CC-14")), "https://dash.commitcycle.com/board?board=pow/cc-app#CC-14", "Decide in the console"),
        ]
        for (link, url, label) in pinned {
            #expect(links.url(link).absoluteString == url, "\(link)")
            #expect(link.label == label, "\(link)")
        }
        #expect(Set(pinned.map(\.0.kind.rawValue)) == Set(Self.consoleKinds.map(\.rawValue)))
    }

    /// After each screen it walks, the test lets the main actor's other work take a turn: on
    /// macOS every target's tests run in one process, and the whole walk at once held up the
    /// pairing tests' five-second waits.
    @Test func everyLinkOpensAPageInTheAppOrIsANamedConsoleLink() async {
        var found = Found()

        // The Studio: every state, with each of its boards shown.
        let context = StudioFixtures.model(StudioState()).context
        for (name, state) in StudioFixtures.named {
            for board in [nil] + state.boards.map(Optional.some) {
                var shown = state
                if let board { shown.select(board) }
                let screen = StudioPresenter.screen(shown, appearance: .system, context: context)
                found.walk(screen, from: "Studio, \(name), \(board?.description ?? "first board")")
                await Task.yield()
            }
        }

        // The pages: every kind in every state, and each again with the core stopped.
        for (name, state) in PageFixtures.all {
            var stopped = state
            stopped.coreChanged(.stopped)
            for (shown, label) in [(state, ""), (stopped, ", the core stopped")] {
                let screen = StudioPresenter.screen(shown, appearance: .system, context: context)
                #expect(screen.page != nil, "page \(name) shows no page")
                found.walk(screen, from: "page, \(name)\(label)")
                await Task.yield()
            }
        }

        // The board's access requests' page once a team board refused a decision from this
        // Mac (CC-29), and with the zone's owner signed in (CC-37): no console link decides a
        // request any more. Where the app can decide, the rows carry Approve and Deny, which
        // open no place: the confirmation sheet.
        found.walk(
            StudioPresenter.screen(WriteFixtures.teamBoardRequests(), appearance: .system, context: context),
            from: "page, requests, a team board refused a decision")
        found.walk(
            StudioPresenter.screen(WriteFixtures.signedInRequests(), appearance: .system, context: context),
            from: "page, requests, signed in as the zone's owner")

        // The menu: every state, every board paired.
        for (name, state) in StudioFixtures.named {
            found.walk(MenuPresenter.screen(state, keyed: state.boards, context: context), from: "menu, \(name)")
            await Task.yield()
        }

        // Find (CC-24): every state the catalog draws, and the menu's Find… row.
        for fixture in FindFixtures.all {
            found.walk(FindFixtures.screen(fixture), from: "find, \(fixture.name)")
            await Task.yield()
        }

        // The Island (CC-28): every state of the Studio, and every state the catalog draws.
        for (name, state) in StudioFixtures.named {
            found.walk(IslandPresenter.screen(state, context: context), from: "island, \(name)")
            await Task.yield()
        }
        for fixture in IslandFixtures.all {
            found.walk(IslandFixtures.screen(fixture), from: "island, \(fixture.name)")
            await Task.yield()
        }

        // The Board page (CC-31): every state the catalog draws, and each with the core stopped.
        for (name, state) in BoardPageFixtures.named {
            var stopped = state
            stopped.coreChanged(.stopped)
            for (shown, label) in [(state, ""), (stopped, ", the core stopped")] {
                let screen = StudioPresenter.screen(shown, appearance: .system, context: context)
                #expect(screen.page?.place == .board(BoardPageFixtures.board), "board page \(name) shows no Board page")
                found.walk(screen, from: "board page, \(name)\(label)")
                await Task.yield()
            }
        }

        // Pairing: every phase the catalog draws.
        for state in PairingFixtures.all {
            let screen = PairingPresenter.screen(
                phase: state.phase, boardText: state.boardText, core: state.core, now: PairingFixtures.now,
                console: PairingFixtures.console, signedIn: state.signedIn)
            found.walk(screen, from: "pairing, \(state.name)")
            await Task.yield()
        }

        // An owner's administration (CC-41): every state the catalog draws of the Settings,
        // Members and Machines pages, and each with the core stopped.
        for (name, state) in AdminFixtures.named {
            var stopped = state
            stopped.coreChanged(.stopped)
            for (shown, label) in [(state, ""), (stopped, ", the core stopped")] {
                let screen = StudioPresenter.screen(shown, appearance: .system, context: context)
                #expect(screen.page != nil, "admin page \(name) shows no page")
                found.walk(screen, from: "admin page, \(name)\(label)")
                await Task.yield()
            }
        }

        // Each presenter yielded places: a presenter the test did not reach would yield none.
        for source in ["Studio", "page", "menu", "find", "island", "board page", "pairing", "admin page"] {
            #expect(found.places.contains { $0.source.hasPrefix(source) }, "\(source) yielded no place")
        }
        // Find and the Island open pages in the app, and never the console: nothing in them
        // decides or writes.
        for (source, place) in found.places where source.hasPrefix("find") || source.hasPrefix("island") {
            #expect(place.isInApp, "\(source): \(place)")
        }
        #expect(found.places.count > 100, "only \(found.places.count) places")
        // Nothing but a place leads anywhere: no URL, and no address written out as text.
        #expect(found.strays.isEmpty, "\(found.strays.prefix(10))")

        // Each place is a page in the app, or a console link of a named kind.
        var kinds: Set<String> = []
        for (source, place) in found.places {
            switch place {
            case .room: kinds.insert("room")
            case .task(_, let id):
                kinds.insert("task")
                #expect(!id.isEmpty, "\(source): a task with no id")
            case .requests: kinds.insert("requests")
            case .zones: kinds.insert("zones")
            case .plans: kinds.insert("plans")
            case .plan(_, let id):
                kinds.insert("plan")
                #expect(!id.isEmpty, "\(source): a plan with no id")
            case .board: kinds.insert("board")
            case .console(let link):
                kinds.insert("console \(link.kind)")
                #expect(Self.consoleKinds.contains(link.kind), "\(source): \(link) is not a named console link")
                // It opens the console's page for it, on the board it is of.
                if let links = PairingFixtures.console {
                    let url = URLComponents(url: links.url(link), resolvingAgainstBaseURL: false)
                    let page = Self.consolePage(link)
                    #expect(url?.host == links.host && url?.path == page.path && url?.fragment == page.fragment, "\(source): \(link)")
                    #expect(url?.queryItems?.first { $0.name == "board" }?.value == link.board?.description, "\(source): \(link)")
                }
            // CC-33: the audit trail, the recent files and a file's history.
            case .audit: kinds.insert("audit")
            case .files: kinds.insert("files")
            case .file(_, let path):
                kinds.insert("file")
                #expect(!path.isEmpty, "\(source): a file with no path")
            case .owners: kinds.insert("owners")
            case .settings: kinds.insert("settings")
            case .github: kinds.insert("github")
            case .githubLink(let link):
                kinds.insert("github \(link.kind)")
                #expect(GitHubLink.Kind.allCases.contains(link.kind), "\(source): \(link)")
                // A pull request or a commit of the repository the board names, on github.com, and nothing else.
                let url = URLComponents(url: link.url, resolvingAgainstBaseURL: false)
                #expect(url?.scheme == "https" && url?.host == "github.com" && url?.query == nil && url?.fragment == nil, "\(source): \(link)")
                #expect(GitHubLink(link.url, board: link.board, repository: link.repository) == link, "\(source): \(link)")
            // CC-41
            case .members: kinds.insert("members")
            case .machines: kinds.insert("machines")
            }
            #expect(place.isInApp == (place.console == nil && place.githubLink == nil), "\(source): \(place)")
        }
        // Every kind of place is reached from somewhere, and every named console link is used.
        for kind in [
            "room", "task", "requests", "zones", "plans", "plan", "board", "console decide",
            "audit", "files", "file", "owners", "settings",
            "github", "github pullRequest", "github commit",
            "members", "machines",
        ] {
            #expect(kinds.contains(kind), "no presenter opens \(kind): \(kinds.sorted())")
        }
    }

    /// Notifications (CC-7, criterion 3): the presenter runs over every board view the
    /// Studio's states hold, each request, hand-in and grant new to it, at clocks that post
    /// some grants and schedule others, and over a burst that ends in a summary; every
    /// notification it posts or schedules is walked. Each opens a page inside the app: a
    /// task, a board's access requests or its room, and never a ``ConsoleLink``. The
    /// Notifications window is walked too, in every state the catalog draws: its Open System
    /// Settings button is an action, ``NotificationsAction/openSystemSettings``, not a place,
    /// and no presenter value holds its address, which only the macOS layer writes out.
    @Test func everyNotificationOpensAPageInTheAppAndNoneTheConsole() async {
        var found = Found()
        var notifications: [CCNotification] = []
        for (name, state) in StudioFixtures.named {
            var views: [BoardName: BoardView.Snapshot] = [:]
            var ledger = NotificationLedger()
            for (board, held) in state.views {
                views[board] = held.view
                // The lists were read before, empty: everything in them is new.
                ledger.boards[board.description] = NotificationLedger.Board(requests: [:], inReview: [:])
            }
            for now in [StudioFixtures.now - 30 * 24 * 3_600, StudioFixtures.now, StudioFixtures.now + 3 * 3_600] {
                let decision = NotificationPresenter.decide(
                    views, ledger: ledger, settings: NotificationSettings(), launching: Set(views.keys), registered: [], now: now)
                let shown = decision.post + decision.schedule.map(\.notification)
                notifications += shown
                found.walk(shown, from: "notifications, \(name), \(now)")
            }
            await Task.yield()
        }
        // A burst: more than five new at once, and the summary that opens the room.
        let board = StudioFixtures.ccApp
        let requests = (1...8).map {
            BoardView.AccessRequest(id: "REQ-\($0)", taskId: "CC-1", zoneId: "schema", mode: .write, reason: "r", alternative: "a", requestedBy: "agent")
        }
        let burst = BoardView.Snapshot(
            board: board.description, status: .ok, lastOkAt: "2026-12-12T09:59:00.000Z", inProgress: nil, inReview: nil,
            requests: BoardView.Rows(rows: requests))
        let decision = NotificationPresenter.decide(
            [board: burst], ledger: NotificationLedger(boards: [board.description: NotificationLedger.Board(requests: [:])]),
            settings: NotificationSettings(), launching: [board], registered: [], now: StudioFixtures.now)
        notifications += decision.post
        found.walk(decision.post, from: "notifications, a burst")

        // What happened (CC-32): an event of each kind, new since the board's first read, a
        // minute old; and a grant that expired a minute ago, after that read.
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let minuteAgo = iso.string(from: StudioFixtures.now - 60)
        let firstRead = NotificationLedger.Board(requests: [:], inReview: [:], since: StudioFixtures.now - 3_600, events: [:])
        for kind in BoardView.EventKind.allCases {
            let event = BoardView.Event(
                t: minuteAgo, kind: kind, taskId: "CC-7", taskTitle: "A task", zoneName: "The core", mode: .write)
            let happened = BoardView.Snapshot(board: board.description, status: .ok, events: BoardView.Rows(rows: [event]))
            let decision = NotificationPresenter.decide(
                [board: happened], ledger: NotificationLedger(boards: [board.description: firstRead]),
                settings: NotificationSettings(), launching: [], registered: [], now: StudioFixtures.now)
            #expect(decision.post.count == 1, "\(kind)")
            notifications += decision.post
            found.walk(decision.post, from: "notifications, \(kind.rawValue)")
        }
        let lapsed = BoardView.Snapshot(
            board: board.description, status: .ok,
            inProgress: BoardView.Rows(rows: [
                BoardView.InProgressTask(id: "CC-8", title: "A task", grant: .granted(expires: minuteAgo, zones: BoardView.Rows(rows: [])))
            ]))
        let expired = NotificationPresenter.decide(
            [board: lapsed], ledger: NotificationLedger(boards: [board.description: firstRead]), settings: NotificationSettings(),
            launching: [], registered: [], now: StudioFixtures.now)
        #expect(expired.post.map(\.kind) == [.expired])
        notifications += expired.post
        found.walk(expired.post, from: "notifications, a grant expired")

        // The window, in every state the catalog draws: no place, and no address.
        for state in NotificationFixtures.all {
            found.walk(state.screen, from: "notifications window, \(state.name)")
        }
        #expect(!found.places.contains { $0.source.hasPrefix("notifications window") })

        #expect(found.strays.isEmpty, "\(found.strays.prefix(10))")
        #expect(found.places.count == notifications.count)
        var kinds: Set<String> = []
        for (source, place) in found.places {
            switch place {
            case .room: kinds.insert("room")
            case .task(_, let id):
                kinds.insert("task")
                #expect(!id.isEmpty, "\(source): a task with no id")
            case .requests: kinds.insert("requests")
            case .zones, .plans, .plan, .board, .console, .audit, .files, .file:
                Issue.record("\(source): a notification opens \(place), not a task, the requests or the room")
            case .owners, .settings, .members, .machines:
                Issue.record("\(source): a notification opens \(place), not a task, the requests or the room")
            case .github, .githubLink:
                Issue.record("\(source): a notification opens \(place), not a task, the requests or the room")
            }
            #expect(place.isInApp && place.console == nil, "\(source): \(place)")
        }
        // Every kind of notification is reached: requests, hand-ins, grants posted and
        // scheduled, the summary, and what happened (CC-32).
        #expect(kinds == ["room", "task", "requests"], "\(kinds.sorted())")
        #expect(Set(notifications.compactMap(\.kind)) == Set(NotificationKind.allCases))
        #expect(notifications.contains { $0.kind == nil })
        #expect(notifications.contains { $0.kind == .grants && $0.title == "Grant ends in 15 minutes" })
        #expect(notifications.contains { $0.kind == .grants && $0.title != "Grant ends in 15 minutes" })
        // What the click reads back is the same page, as plain strings.
        for notification in notifications {
            #expect(NotificationPayload.place(notification.payload) == notification.place, "\(notification.id)")
        }
    }

    /// The false renew link is gone (CC-35, criterion 3): the console offers no renew, so a
    /// task's page links to it only to close or send back a task in review. A task in any
    /// other state, under way among them, has no console link at all, and nothing on its page
    /// offers to renew its grant. Every state of the task page is walked, and the content
    /// task in each state the board has.
    @Test func onlyATaskInReviewLinksToTheConsoleAndNoTaskOffersToRenewItsGrant() async throws {
        let context = StudioFixtures.model(StudioState()).context
        let board = StudioFixtures.ccApp
        let address = try #require(PageFixtures.place(.task).page)
        var states = PageFixtures.named(.task).map { (name: "task \($0.name)", state: $0.state) }
        for taskState in ["Triage", "Todo", "In Progress", "In Review", "Done", "Canceled"] {
            var state = PageFixtures.state(.task, "content")
            var read = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9))
            var task = PageFixtures.task()
            task.state = taskState
            read.task = task
            state.receive(read)
            states.append(("a task \(taskState)", state))
        }
        var reviewed = 0
        for (name, state) in states {
            let screen = StudioPresenter.screen(state, appearance: .system, context: context)
            var found = Found()
            found.walk(screen.page as Any, from: name)
            let consoles = found.places.compactMap(\.place.console)
            let inReview = screen.page?.chips.first?.text == "In Review"
            if inReview {
                reviewed += 1
                #expect(consoles == [.decide(board, .task("CC-14"))], "\(name): \(consoles)")
                #expect(screen.page?.console?.voiceOver.contains("close or send back") == true, "\(name)")
            } else {
                #expect(consoles.isEmpty, "\(name): \(consoles)")
            }
            #expect(!String(describing: screen.page as Any).contains("renew the grant"), "\(name)")
            await Task.yield()
        }
        #expect(reviewed >= 2, "only \(reviewed) pages of a task in review were walked")
    }

    @Test func aWalkThatFindsAURLOrAnAddressFailsIt() {
        struct Smuggled { let row: LinkRow; let url: URL; let text: String }
        var found = Found()
        found.walk(
            Smuggled(
                row: LinkRow(text: "x", voiceOver: "x", place: .zones(StudioFixtures.ccApp)),
                url: URL(string: "https://dash.commitcycle.com/zones")!, text: "see https://dash.commitcycle.com"),
            from: "test")
        #expect(found.places.map(\.place) == [.zones(StudioFixtures.ccApp)])
        #expect(found.strays.count == 2)
    }
}

extension Place {
    /// The console link, when the place is one.
    var console: ConsoleLink? {
        if case .console(let link) = self { return link }
        return nil
    }

    /// The GitHub link, when the place is one.
    var githubLink: GitHubLink? {
        if case .githubLink(let link) = self { return link }
        return nil
    }
}

/// What a walk of the presenters' values found: every place, and anything else that leads
/// somewhere.
struct Found {
    var places: [(source: String, place: Place)] = []
    var strays: [String] = []

    /// Walks a value to its leaves: the fields of a struct, the payload of an enum's case,
    /// the members of a collection.
    mutating func walk(_ value: Any, from source: String) {
        if let place = value as? Place {
            places.append((source, place))
            return
        }
        if let url = value as? URL {
            strays.append("\(source): a URL, \(url.absoluteString)")
            return
        }
        if let text = value as? String {
            if text.contains("://") { strays.append("\(source): an address in \"\(text)\"") }
            return
        }
        for child in Mirror(reflecting: value).children {
            walk(child.value, from: source)
        }
    }
}
