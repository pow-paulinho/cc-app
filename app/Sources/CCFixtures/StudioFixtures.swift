import CCBoardView
import CCStudioModel
import Foundation

/// The Studio in each state the task names, with fixture data, through the app's own
/// model and presenters, at a pinned clock, locale and time zone: what the catalog draws,
/// what the window tests open and press, and what the link test runs every presenter over.
/// Foundation only, so that the tests on Linux read the same states as the pictures.
public enum StudioFixtures {
    /// The time the fixtures are drawn at: 2026-12-12 10:00 UTC.
    public static let now = Date(timeIntervalSince1970: 1_797_069_600)
    public static let locale = Locale(identifier: "en_US")
    public static let timeZone = TimeZone(identifier: "UTC") ?? .current
    /// The console the fixtures' rows open.
    public static let base = "https://dash.commitcycle.com"
    public static let commitcycle = BoardName(tenant: "pow", repo: "commitcycle")!
    public static let ccApp = BoardName(tenant: "pow", repo: "cc-app")!
    public static let long = BoardName(tenant: "pow-paulinho", repo: "commitcycle-desktop-companion-for-the-whole-team")!
    public static let version = "0.1.0"

    /// Every state, by name, in the order the catalog draws them.
    public static let named: [(name: String, state: StudioState)] = [
        ("no-board-paired", StudioState(core: .running(version: version))),
        ("loading", StudioState(paired: [ccApp], core: .running(version: version))),
        ("counts", read([commitcycleView(), ccAppView()], showing: commitcycle)),
        ("long-titles", read([longView(), ccAppView()], showing: long)),
        ("1500-tasks", read([bigView(), ccAppView()], showing: commitcycle)),
        ("no-zones-no-requests", read([commitcycleView(), ccAppView()], showing: ccApp)),
        (
            "cannot-be-reached",
            read(
                [
                    // What the core says with this Mac offline.
                    commitcycleView(
                        status: .unreachable, message: "Could not reach dash.commitcycle.com: this Mac could not look up its address.",
                        read: -4 * 60),
                    ccAppView(),
                ], showing: commitcycle)
        ),
        (
            "not-paired",
            read(
                [
                    commitcycleView(status: .notPaired, message: "pow/commitcycle no longer accepts this Mac's key.", read: -12 * 60),
                    ccAppView(),
                ], showing: commitcycle)
        ),
        (
            "paused",
            read(
                [
                    commitcycleView(
                        status: .paused, message: "pow/commitcycle is rate limited; reading it again in 60 s.", until: iso(60),
                        read: -40),
                    ccAppView(),
                ], showing: commitcycle)
        ),
        (
            "wrong-board",
            read(
                [commitcycleView(status: .wrongBoard, message: "pow/commitcycle: No such board.", read: -2 * 3600), ccAppView()],
                showing: commitcycle)
        ),
        (
            "too-old",
            read(
                [
                    commitcycleView(status: .tooOld, message: "pow/commitcycle no longer speaks this app's protocol.", read: -3 * 3600),
                    ccAppView(),
                ], showing: commitcycle)
        ),
        (
            "outside-perimeter",
            read(
                [
                    commitcycleView(
                        status: .outsidePerimeter,
                        message: "dash.commitcycle.com redirected to sso.example.com: something stands in front of the board, such as a sign-in.",
                        read: -9 * 60),
                    ccAppView(),
                ], showing: commitcycle)
        ),
        ("core-not-running", coreStopped()),
        ("stale-after-restart", coreStartedAgain()),
        // Export (CC-36): under way, failed, and saved.
        ("exporting", exported(.exporting)),
        ("export-failed", exported(.failed("pow/commitcycle predates the export. Update it."))),
        ("export-saved", exported(.saved("commitcycle-board.md"))),
        // CC-67: the questions of the sessions the person started, in pow/cc-app's Waiting list.
        ("questions", QuestionFixtures.twoBoards()),
    ]

    /// The app's model in a fixture state, at the fixtures' clock, locale and time zone,
    /// whose controls call `actions`. Its appearance is kept in memory unless a store is given.
    @MainActor
    public static func model(_ state: StudioState, actions: StudioActions = .none, appearance: AppearanceStore? = nil) -> StudioModel {
        StudioModel(
            links: StudioLinks(base: base)!, appearance: appearance ?? AppearanceStore(holding: .system), actions: actions,
            state: state, clock: { now }, locale: locale, timeZone: timeZone)
    }

    /// The state of a fixture, by name.
    public static func state(named name: String) -> StudioState? {
        named.first { $0.name == name }?.state
    }

    // MARK: - States

    /// Boards read by a running core, one of them shown.
    public static func read(_ views: [BoardView.Snapshot], showing board: BoardName) -> StudioState {
        var state = StudioState(paired: views.compactMap { BoardName($0.board) })
        state.coreChanged(.running(version: version))
        for view in views {
            state.receive(view)
        }
        state.select(board)
        return state
    }

    /// The core stopped after both boards were read.
    static func coreStopped() -> StudioState {
        var state = read([commitcycleView(read: -6 * 60), ccAppView()], showing: commitcycle)
        state.coreChanged(.stopped)
        return state
    }

    /// The core started again, and has read nothing yet: the rows are the old core's.
    static func coreStartedAgain() -> StudioState {
        var state = read([commitcycleView(read: -5 * 60), ccAppView()], showing: commitcycle)
        state.coreChanged(.starting)
        state.coreChanged(.running(version: version))
        state.receive(BoardView.Snapshot(board: commitcycle.description, status: .unchecked))
        return state
    }

    // MARK: - Views

    /// pow/commitcycle, read `read` seconds before the fixtures' clock: what waits, its
    /// zones, and three tasks In Progress, with a grant, an expired one and none. No task
    /// was updated after the read that carried it.
    public static func commitcycleView(
        status: BoardView.Status = .ok, message: String? = nil, until: String? = nil, read: TimeInterval = -12
    ) -> BoardView.Snapshot {
        BoardView.Snapshot(
            board: commitcycle.description, status: status, message: message, until: until, lastOkAt: iso(read),
            counts: BoardView.Counts(triage: 4, todo: 23, inProgress: 3, inReview: 2, done: 412, canceled: 9),
            inProgress: BoardView.Rows(rows: [
                BoardView.InProgressTask(
                    id: "CC-1431", title: "Show a zone's risk in the task drawer", planId: "P-3", planItem: "7",
                    grant: .granted(
                        expires: iso(5 * 3600),
                        zones: BoardView.Rows(rows: [BoardView.GrantZone(id: "schema", mode: .write, expires: iso(3 * 3600 + 12 * 60))]))),
                BoardView.InProgressTask(
                    id: "CC-1428", title: "Answer access requests from the review page", planId: "P-3", planItem: "4",
                    grant: .granted(expires: iso(-25 * 60), zones: BoardView.Rows(rows: []))),
                BoardView.InProgressTask(id: "CC-1440", title: "The gate's refusal names the field it checked", grant: .noGrant),
            ]),
            inReview: BoardView.Rows(rows: [
                // CC-35: the board's signals from its task facts.
                BoardView.ReviewTask(
                    id: "CC-1419", title: "Keep the board's filters in the address", updatedAt: iso(min(read, -2 * 3600)), signals: [.merged]),
                BoardView.ReviewTask(
                    id: "CC-1425", title: "Hand-in notes keep their headings in review", updatedAt: iso(min(read, -26 * 60)),
                    signals: [.attention]),
            ]),
            requests: BoardView.Rows(rows: [
                request("REQ-88", task: "CC-1431", zone: "schema"), request("REQ-91", task: "CC-1428", zone: "contracts"),
            ]),
            zones: BoardView.Rows(rows: [
                zone("schema", "Database schema"), zone("contracts", "Shared contracts"), zone("enforcement", "Enforcement layers"),
                zone("brand", "Brand and design system"),
            ]),
            plans: BoardView.Rows(rows: [
                plan("P-3", "Zones a person can read at a glance", .active, items: 9, phase: "Phase 2 · The drawer"),
                plan("P-1", "The board's first release", .closed, items: 14),
            ]))
    }

    /// A plan of the board's list, its items counted.
    static func plan(_ id: String, _ title: String, _ state: BoardView.PlanState, items: Int, phase: String? = nil) -> BoardView.Plan {
        BoardView.Plan(
            id: id, title: title, state: state,
            counts: BoardView.PlanCounts(
                unfiled: 1, open: 2, inProgress: 2, inReview: 1, stale: 0, declared: 1, proved: items - 7, items: items, unplanned: 0,
                holds: 0, proposals: 0),
            currentPhase: phase)
    }

    /// pow/cc-app, as it is: no zones agreed and no requests.
    public static func ccAppView() -> BoardView.Snapshot {
        BoardView.Snapshot(
            board: ccApp.description, status: .ok, lastOkAt: iso(-8),
            counts: BoardView.Counts(triage: 0, todo: 4, inProgress: 2, inReview: 1, done: 13, canceled: 0),
            inProgress: BoardView.Rows(rows: [
                BoardView.InProgressTask(
                    id: "CC-14", title: "The Studio window: a room for each paired board, read-only, where every row opens its page in the console",
                    planId: "P-1", planItem: "10", grant: .granted(expires: iso(2 * 3600 + 40 * 60), zones: BoardView.Rows(rows: []))),
                BoardView.InProgressTask(
                    id: "CC-15", title: "The onboarding: from the first launch to a paired board", planId: "P-1", planItem: "11",
                    grant: .unread),
            ]),
            inReview: BoardView.Rows(rows: [
                BoardView.ReviewTask(id: "CC-5", title: "Pair this Mac with a board: a code the person types in the console", updatedAt: iso(-3 * 3600))
            ]),
            requests: BoardView.Rows(rows: []), zones: BoardView.Rows(rows: []),
            plans: BoardView.Rows(rows: [plan("P-1", "CC for Mac: all of CC in the menu bar", .active, items: 12, phase: "Phase 2 · The Studio")]))
    }

    /// A board whose names and titles run to the reader's caps: 120 characters a title.
    static func longView() -> BoardView.Snapshot {
        let titles = [
            "Make the gate's refusal name the field it checked, the value it found there and the rule that refused it, in one sentence",
            "Keep every capture of the board's columns, light and dark, at the narrowest and the widest the console draws them today",
            "Explain, beside each zone of the map, which paths it holds, who owns it, and what a person asks for to write inside of it",
        ].map(asRead)
        return BoardView.Snapshot(
            board: long.description, status: .ok, lastOkAt: iso(-47),
            counts: BoardView.Counts(triage: 12, todo: 230, inProgress: 2, inReview: 1, done: 1_204, canceled: 31),
            inProgress: BoardView.Rows(rows: [
                BoardView.InProgressTask(
                    id: "CC-14099", title: titles[0], planId: "P-12", planItem: "140",
                    grant: .granted(expires: iso(40), zones: BoardView.Rows(rows: []))),
                BoardView.InProgressTask(
                    id: "CC-14102", title: titles[1], planId: "P-12", planItem: "141",
                    grant: .granted(expires: iso(26 * 3600 + 30 * 60), zones: BoardView.Rows(rows: []))),
            ]),
            inReview: BoardView.Rows(rows: [BoardView.ReviewTask(id: "CC-14077", title: titles[2], updatedAt: iso(-50 * 3600))]),
            requests: BoardView.Rows(rows: [request("REQ-1204", task: "CC-14099", zone: "schema")]),
            zones: BoardView.Rows(rows: [zone("schema", "Database schema")]))
    }

    /// A title as the reader sends it: cut to 120 characters when longer, the last of them an
    /// ellipsis (the core's `ellipsize`).
    static func asRead(_ title: String) -> String {
        guard title.count > 120 else { return title }
        var head = String(title.prefix(119))
        while head.last?.isWhitespace == true {
            head.removeLast()
        }
        return head + "…"
    }

    /// pow/commitcycle with 1,500 tasks: every list at the reader's caps, the rest left out.
    static func bigView() -> BoardView.Snapshot {
        let subjects = [
            "Show a zone's risk in the task drawer", "Answer access requests from the review page",
            "The gate's refusal names the field it checked", "Keep the board's filters in the address",
            "Hand-in notes keep their headings in review", "Plans show their phases in order",
            "The zone map lists who owns each path", "Grants say when they end, in the drawer",
            "Search finds a task by its plan item", "The audit trail names who closed a task",
        ]
        let grants: [BoardView.Grant] = [
            .granted(expires: iso(3 * 3600 + 12 * 60), zones: BoardView.Rows(rows: [])), .noGrant, .unread,
            .granted(expires: iso(-90), zones: BoardView.Rows(rows: [])),
            .granted(expires: iso(12 * 60), zones: BoardView.Rows(rows: [])),
        ]
        let working = (0..<30).map { index in
            BoardView.InProgressTask(
                id: "CC-\(1_400 + index)", title: subjects[index % subjects.count], planId: index % 3 == 0 ? nil : "P-\(index % 4 + 1)",
                planItem: index % 3 == 0 ? nil : "\(index + 1)", grant: grants[index % grants.count])
        }
        let review = (0..<30).map { index in
            BoardView.ReviewTask(id: "CC-\(1_300 + index)", title: subjects[(index + 3) % subjects.count], updatedAt: iso(Double(-(index + 1) * 1_500)))
        }
        return BoardView.Snapshot(
            board: commitcycle.description, status: .ok, lastOkAt: iso(-20),
            counts: BoardView.Counts(triage: 61, todo: 402, inProgress: 128, inReview: 64, done: 845, canceled: 23),
            inProgress: BoardView.Rows(rows: working, leftOut: 98),
            inReview: BoardView.Rows(rows: review, leftOut: 34),
            requests: BoardView.Rows(rows: (0..<20).map { request("REQ-\(500 + $0)", task: "CC-\(1_400 + $0)", zone: "schema") }, leftOut: 7),
            zones: BoardView.Rows(rows: (0..<30).map { zone("zone-\($0)", "Zone \($0)") }, leftOut: 12))
    }

    static func request(_ id: String, task: String, zone: String) -> BoardView.AccessRequest {
        BoardView.AccessRequest(
            id: id, taskId: task, zoneId: zone, mode: .write, reason: "The task writes there.", alternative: "Leave that part out.",
            requestedBy: "agent@example.com", createdAt: iso(-30 * 60))
    }

    static func zone(_ id: String, _ name: String) -> BoardView.Zone {
        BoardView.Zone(id: id, name: name, risk: .high, owner: "owner@example.com", defaultPolicy: .open, pathCount: 2)
    }

    /// An ISO 8601 time, `seconds` from the fixtures' clock.
    public static func iso(_ seconds: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: now.addingTimeInterval(seconds))
    }
}
