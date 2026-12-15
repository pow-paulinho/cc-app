import CCBoardView
import CCFixtures
import CCStudioModel
import Foundation
import Testing

/// Every link the presenters make (CC-21, criterion 1). Each presenter, the pages' among
/// them, runs over every state the catalog draws, and every value it returns is walked to its leaves: each
/// ``Place`` found is collected, and nothing else may lead anywhere. A place opens a page
/// inside the app, or it is a ``ConsoleLink`` of one of the three named kinds, the things
/// that write: deciding, pairing's Connect a machine, and New task. A URL anywhere in a
/// screen, a fourth kind of console link, or a new kind of place fails the test, and so
/// does a presenter that yields no place at all: the test cannot pass by seeing nothing.
@Suite @MainActor struct LinkTests {
    /// The console links the app keeps, by kind: exactly these three, until their server
    /// tasks land (CC-1486, CC-1487).
    static let consoleKinds: [ConsoleLink.Kind] = [.decide, .connectMachine, .newTask]

    @Test func theConsoleLinksAreExactlyTheThreeNamedKinds() {
        #expect(ConsoleLink.Kind.allCases == Self.consoleKinds)
    }

    /// The console's page each link opens, case by case: its path and its fragment. A new
    /// case of ``ConsoleLink`` does not compile here until it is named, and a link's URL that
    /// moves fails the walk below.
    static func consolePage(_ link: ConsoleLink) -> (path: String, fragment: String?) {
        switch link {
        case .decide(_, .request): ("/requests", nil)
        case .decide(_, .task(let id)): ("/board", id)
        case .connectMachine: ("/settings", "connect")
        case .newTask: ("/board", "new")
        }
    }

    @Test func eachConsoleLinkOpensTheConsolesPageForItAndNoOther() throws {
        let links = try #require(PairingFixtures.console)
        let board = StudioFixtures.ccApp
        let pinned: [(ConsoleLink, String, String)] = [
            (.decide(board, .request("REQ-7")), "https://dash.commitcycle.com/requests?board=pow/cc-app", "Decide in the console"),
            (.decide(board, .task("CC-14")), "https://dash.commitcycle.com/board?board=pow/cc-app#CC-14", "Decide in the console"),
            (.connectMachine(board), "https://dash.commitcycle.com/settings?board=pow/cc-app#connect", "Open Connect a machine"),
            (.connectMachine(nil), "https://dash.commitcycle.com/settings#connect", "Open Connect a machine"),
            (.newTask(board), "https://dash.commitcycle.com/board?board=pow/cc-app#new", "New task in the console"),
        ]
        for (link, url, label) in pinned {
            #expect(links.url(link).absoluteString == url, "\(link)")
            #expect(link.label == label, "\(link)")
        }
        #expect(Set(pinned.map(\.0.kind.rawValue)) == Set(Self.consoleKinds.map(\.rawValue)))
        // Pairing's Connect a machine is the console link's URL, for a board and for none.
        #expect(PairingPresenter.consoleURL(base: links.base, board: board) == links.url(.connectMachine(board)))
        #expect(PairingPresenter.consoleURL(base: links.base, board: nil) == links.url(.connectMachine(nil)))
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

        // The menu: every state, every board paired.
        for (name, state) in StudioFixtures.named {
            found.walk(MenuPresenter.screen(state, keyed: state.boards, context: context), from: "menu, \(name)")
            await Task.yield()
        }

        // Pairing: every phase the catalog draws.
        for state in PairingFixtures.all {
            let screen = PairingPresenter.screen(
                phase: state.phase, boardText: state.boardText, core: state.core, now: PairingFixtures.now,
                console: PairingFixtures.console)
            found.walk(screen, from: "pairing, \(state.name)")
            await Task.yield()
        }

        // Each presenter yielded places: a presenter the test did not reach would yield none.
        for source in ["Studio", "page", "menu", "pairing"] {
            #expect(found.places.contains { $0.source.hasPrefix(source) }, "\(source) yielded no place")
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
            }
            #expect(place.isInApp == !(place.console != nil), "\(source): \(place)")
        }
        // Every kind of place is reached from somewhere, and every named console link is used.
        for kind in ["room", "task", "requests", "zones", "plans", "plan", "console decide", "console newTask", "console connectMachine"] {
            #expect(kinds.contains(kind), "no presenter opens \(kind): \(kinds.sorted())")
        }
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
