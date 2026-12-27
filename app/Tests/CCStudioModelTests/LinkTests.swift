import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// Every link the presenters make (CC-21, criterion 1). Each presenter, the pages' among
/// them, runs over every state the catalog draws, and every value it returns is walked to its leaves: each
/// ``Place`` found is collected, and nothing else may lead anywhere. A place opens a page
/// inside the app, or, since CC-36, it is a ``GitHubLink``: a pull request or a commit of the
/// board's repository on github.com. No place opens the console (CC-41): New task is the app's
/// own form since CC-38, deciding a task in review its own moves since CC-40, and pairing's
/// Connect a machine went once the app confirms a pairing code itself, so ``Place`` has no case
/// for the console and the switch below names every case it has. A URL anywhere in a screen, a
/// console link's words, a third kind of GitHub link, or a new kind of place fails the test,
/// and so does a presenter that yields no place at all: the test cannot pass by seeing nothing.
@Suite @MainActor struct LinkTests {
    /// The words of the console links the app had, and of the line beside them: none may come
    /// back on a button, a row or a line (CC-41). The last went with Connect a machine.
    static let consoleWords = [
        "Decide in the console", "Open Connect a machine", "New task in the console", "Opens your browser",
        "Opens dash.commitcycle.com in your browser",
    ]

    /// The app opens no console page (CC-41): the places a presenter can make are pages in the
    /// app and github.com's, case by case. A new case of ``Place`` does not compile here until
    /// it is named, and one that leaves the app for anything but github.com fails.
    @Test func noPlaceOpensTheConsole() {
        let board = StudioFixtures.ccApp
        let places: [Place] = [
            .room(board), .task(board, "CC-1"), .requests(board), .zones(board), .plans(board), .plan(board, "P-1"),
            .board(board), .audit(board), .files(board), .file(board, "app/"), .owners(board), .settings(board),
            .github(board), .members(board), .machines(board), .sessions(board), .session(board, "CC-60"),
        ]
        for place in places {
            switch place {
            case .room, .task, .requests, .zones, .plans, .plan, .board, .audit, .files, .file, .owners, .settings, .github,
                .members, .machines, .sessions, .session:
                #expect(place.isInApp, "\(place)")
            case .githubLink:
                Issue.record("\(place) is github.com's")
            }
        }
    }

    /// After each screen it walks, the test lets the main actor's other work take a turn: on
    /// macOS every target's tests run in one process, and the whole walk at once held up the
    /// pairing tests' five-second waits.
    @Test func everyLinkOpensAPageInTheAppOrAPullRequestOrACommitOnGitHub() async {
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
        // Mac (CC-29), and with the zone's owner signed in (CC-37): nothing opens the console
        // for a request. Where the app can decide, the rows carry Approve and Deny, which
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

        // A world (CC-50): every state of the Studio, every board at once, as a world shows it.
        for (name, state) in StudioFixtures.named {
            found.walk(WorldPresenter.screen(state, context: context), from: "world, \(name)")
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

        // This Mac's agent sessions (CC-57): every state the catalog draws, and each with the core stopped.
        for (name, state) in SessionsFixtures.named {
            var stopped = state
            stopped.coreChanged(.stopped)
            for (shown, label) in [(state, ""), (stopped, ", the core stopped")] {
                found.walk(StudioPresenter.screen(shown, appearance: .system, context: context), from: "sessions, \(name)\(label)")
                await Task.yield()
            }
        }

        // Each presenter yielded places: a presenter the test did not reach would yield none.
        for source in ["Studio", "page", "menu", "find", "island", "world", "board page", "pairing", "admin page", "sessions"] {
            #expect(found.places.contains { $0.source.hasPrefix(source) }, "\(source) yielded no place")
        }
        // Find, the Island and a world open pages in the app: nothing in them decides or writes.
        // Find's one offer, a session's start under a task in Todo (CC-60), opens the confirmation
        // sheet, which decides (SessionStartPresenterTests).
        for (source, place) in found.places where ["find", "island", "world"].contains(where: { source.hasPrefix($0) }) {
            #expect(place.isInApp, "\(source): \(place)")
        }
        #expect(found.places.count > 100, "only \(found.places.count) places")
        // Nothing but a place leads anywhere: no URL, and no address written out as text.
        #expect(found.strays.isEmpty, "\(found.strays.prefix(10))")
        // And nothing says it opens the console: no console link's words are left (CC-41).
        let console = found.texts.filter { text in Self.consoleWords.contains { text.contains($0) } }
        #expect(console.isEmpty, "\(console.sorted().prefix(10))")

        // Each place is a page in the app, or a pull request or a commit on github.com.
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
            // CC-57
            case .sessions: kinds.insert("sessions")
            // CC-60
            case .session(_, let task):
                kinds.insert("session")
                #expect(!task.isEmpty, "\(source): a session with no task")
            }
            #expect(place.isInApp == (place.githubLink == nil), "\(source): \(place)")
        }
        // Every kind of place is reached from somewhere.
        for kind in [
            "room", "task", "requests", "zones", "plans", "plan", "board",
            "audit", "files", "file", "owners", "settings",
            "github", "github pullRequest", "github commit",
            "members", "machines", "sessions", "session",
        ] {
            #expect(kinds.contains(kind), "no presenter opens \(kind): \(kinds.sorted())")
        }
    }

    /// Notifications (CC-7, criterion 3): the presenter runs over every board view the
    /// Studio's states hold, each request, hand-in and grant new to it, at clocks that post
    /// some grants and schedule others, and over a burst that ends in a summary; every
    /// notification it posts or schedules is walked. Each opens a page inside the app: a
    /// task, a board's access requests or its room, and since CC-67 a question its session's
    /// place or the board's agent sessions; never github.com. The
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

        // CC-67: the questions of the sessions the person started, one with a task and one without.
        var noTask = QuestionFixtures.question
        noTask.id = "pid:48800"
        noTask.task = nil
        noTask.branch = "main"
        noTask.cwd = "\(SessionsFixtures.home)/code/cc-app"
        let questions = NotificationPresenter.decide(
            [:], ledger: NotificationLedger(), settings: NotificationSettings(), launching: [], registered: [], now: StudioFixtures.now,
            sessions: NotificationPresenter.Sessions(rows: QuestionFixtures.view.sessions.rows + [noTask], boards: [board]))
        #expect(questions.post.map(\.kind) == [.questions, .questions, .questions])
        notifications += questions.post
        found.walk(questions.post, from: "notifications, questions")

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
            case .zones, .plans, .plan, .board, .audit, .files, .file:
                Issue.record("\(source): a notification opens \(place), not a task, the requests or the room")
            // CC-67: a question opens its session's place, or the board's agent sessions.
            case .session(_, let task):
                kinds.insert("session")
                #expect(!task.isEmpty, "\(source): a session with no task")
            case .sessions: kinds.insert("sessions")
            case .owners, .settings, .members, .machines:
                Issue.record("\(source): a notification opens \(place), not a task, the requests or the room")
            case .github, .githubLink:
                Issue.record("\(source): a notification opens \(place), not a task, the requests or the room")
            }
            #expect(place.isInApp, "\(source): \(place)")
        }
        // Every kind of notification is reached: requests, hand-ins, grants posted and
        // scheduled, the summary, what happened (CC-32), and the questions (CC-67).
        #expect(kinds == ["room", "task", "requests", "session", "sessions"], "\(kinds.sorted())")
        #expect(Set(notifications.compactMap(\.kind)) == Set(NotificationKind.allCases))
        #expect(notifications.contains { $0.kind == nil })
        #expect(notifications.contains { $0.kind == .grants && $0.title == "Grant ends in 15 minutes" })
        #expect(notifications.contains { $0.kind == .grants && $0.title != "Grant ends in 15 minutes" })
        // What the click reads back is the same page, as plain strings.
        for notification in notifications {
            #expect(NotificationPayload.place(notification.payload) == notification.place, "\(notification.id)")
        }
    }

    /// Decide in the console is gone (CC-40, criterion 3): a task in review is closed or sent
    /// back in the app, so no task's page says it opens the console in any state, In Review among
    /// them, and none links to a renew (CC-35's false renew link went before it): a grant is
    /// renewed by the app's own move, on a board with one member. Every state of the task page
    /// is walked, and the content task in each state the board has.
    @Test func noTaskLinksToTheConsoleInAnyStateAndAReviewIsTheAppsOwn() async throws {
        let context = StudioFixtures.model(StudioState()).context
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
            let inReview = screen.page?.chips.first?.text == "In Review"
            let console = found.texts.filter { text in Self.consoleWords.contains { text.contains($0) } }
            #expect(console.isEmpty, "\(name): \(console)")
            if inReview {
                reviewed += 1
                // The review is the app's: Close the task and Send back, each through the sheet.
                let moves = screen.page?.sections.first { $0.id == "moves" }
                let buttons = moves?.blocks.flatMap { block -> [String] in
                    guard case .rows(let rows) = block else { return [] }
                    return rows.flatMap { $0.decisions.map(\.text) }
                }
                #expect(buttons == nil || buttons == ["Close the task", "Send back"], "\(name): \(buttons ?? [])")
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
    /// Every text the walk passed, for words that must not come back.
    var texts: Set<String> = []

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
            texts.insert(text)
            return
        }
        for child in Mirror(reflecting: value).children {
            walk(child.value, from: source)
        }
    }
}
