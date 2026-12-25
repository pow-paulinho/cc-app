import CCBoardView
import CCStudioModel
import Foundation

/// The Studio's pages in each state the task names, with fixture data: a task, a board's
/// access requests, its zones, its plans and a plan, its zones' owners and its settings
/// (CC-34, PageFixturesOwners.swift), each loading, read, read with long
/// content, empty, not found, unreachable, refused and not paired any more. Each state is the
/// Studio's, with the page open over its board's room, at the fixtures' clock. Foundation
/// only, so that the tests on Linux read the same pages as the pictures.
public enum PageFixtures {
    /// The kinds of page, as the catalog names them.
    public enum Kind: String, CaseIterable, Sendable {
        case task, requests, zones, plans, plan
        case owners, settings
    }

    /// The states every page is drawn in, in order.
    public static let stateNames = ["loading", "content", "long", "empty", "not-found", "unreachable", "refused", "not-paired"]

    /// Every state of a kind of page, by name, in the order the catalog draws them.
    public static func named(_ kind: Kind) -> [(name: String, state: StudioState)] {
        stateNames.map { ($0, state(kind, $0)) }
    }

    /// Every state of every page.
    public static var all: [(name: String, state: StudioState)] {
        Kind.allCases.flatMap { kind in named(kind).map { ("\(kind.rawValue)-\($0.name)", $0.state) } }
    }

    static let board = StudioFixtures.ccApp
    static let lists = StudioFixtures.commitcycle

    /// The place each kind of page is drawn of.
    public static func place(_ kind: Kind, notFound: Bool = false) -> Place {
        switch kind {
        case .task: .task(board, notFound ? "CC-404" : "CC-14")
        case .requests: .requests(lists)
        case .zones: .zones(lists)
        case .plans: .plans(lists)
        case .plan: .plan(board, notFound ? "P-404" : "P-1")
        case .owners: .owners(lists)
        case .settings: .settings(lists)
        }
    }

    /// A page of a kind in a named state.
    public static func state(_ kind: Kind, _ name: String) -> StudioState {
        let place = place(kind, notFound: name == "not-found")
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: place.board ?? board)
        state.open(place)
        guard let address = place.page else { return state }
        switch name {
        case "loading":
            state.receive(PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .loading, updating: true))
        case "content":
            state.receive(snapshot(address, kind: kind, facts: .content))
        case "long":
            state.receive(snapshot(address, kind: kind, facts: .long))
        case "empty":
            state.receive(snapshot(address, kind: kind, facts: .empty))
        case "not-found":
            // The core says when the read that found nothing ended.
            let message = kind == .task || kind == .plan ? nil : "\(lists): No such board."
            state.receive(
                PageView.Snapshot(
                    page: "page-1", board: address.board, place: address.place, state: .notFound, message: message, lastOkAt: iso(-9)))
        case "unreachable":
            var read = snapshot(address, kind: kind, facts: .content, read: -4 * 60)
            read.state = .unreachable
            read.message = "Could not reach dash.commitcycle.com: this Mac could not look up its address."
            state.receive(read)
        case "refused":
            // An answer the app cannot read: the page keeps its last good read under the line.
            var read = snapshot(address, kind: kind, facts: .content, read: -4 * 60)
            read.state = .refused
            read.message = "\(address.board) answered in a shape this app cannot read."
            state.receive(read)
        case "not-paired":
            // The board refused the key: its room, its row in the sidebar and the page all say so.
            let message = "\(address.board) no longer accepts this Mac's key."
            var view = address.board == lists.description ? StudioFixtures.commitcycleView() : StudioFixtures.ccAppView()
            view.status = .notPaired
            view.message = message
            view.lastOkAt = iso(-12 * 60)
            state.receive(view)
            state.receive(
                PageView.Snapshot(
                    page: "page-1", board: address.board, place: address.place, state: .notPaired, message: message,
                    lastOkAt: iso(-12 * 60)))
        default:
            preconditionFailure("no page state \(name)")
        }
        return state
    }

    enum Facts {
        case content, long, empty
    }

    /// What the core would read of any page, as the content fixture of its kind: what the
    /// window tests answer with for a page a press opened.
    public static func read(_ place: Place) -> PageView.Snapshot? {
        guard let address = place.page else { return nil }
        let kind: Kind
        switch address.place {
        case .task: kind = .task
        case .requests: kind = .requests
        case .zones: kind = .zones
        case .plans: kind = .plans
        case .plan: kind = .plan
        case .owners: kind = .owners
        case .settings: kind = .settings
        }
        return snapshot(address, kind: kind, facts: .content)
    }

    /// A page read `read` seconds before the fixtures' clock.
    static func snapshot(_ address: PageAddress, kind: Kind, facts: Facts, read: TimeInterval = -9) -> PageView.Snapshot {
        var page = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: iso(read))
        switch kind {
        case .task:
            page.task = facts == .content ? task() : facts == .long ? longTask() : emptyTask()
        case .requests:
            page.requests = facts == .content ? requests() : facts == .long ? longRequests() : .init(rows: [])
        case .zones:
            page.zones = facts == .content ? zones() : facts == .long ? longZones() : .init(rows: [])
            page.zoneOwners = facts == .long ? longZoneOwners : zoneOwners
            page.tasksRead = true
        case .plans:
            page.plans = facts == .content ? plans() : facts == .long ? longPlans() : .init(rows: [])
        case .plan:
            page.plan = facts == .content ? plan() : facts == .long ? longPlan() : emptyPlan()
        case .owners:
            page.owners = facts == .content ? owners() : facts == .long ? longOwners() : .init(rows: [])
            page.zoneOwners = facts == .long ? longZoneOwners : zoneOwners
            page.tasksRead = true
        case .settings:
            page.settings = facts == .content ? settings() : facts == .long ? longSettings() : emptySettings()
        }
        return page
    }

    // MARK: - A task

    /// CC-14 under way: its spec, two of three criteria checked, its grant, its files, the
    /// agent's last reply, a pull request and its history.
    public static func task() -> PageView.TaskPage {
        PageView.TaskPage(
            id: "CC-14", title: "The Studio window: a room for each paired board, read-only", state: "In Progress", priority: .high,
            topics: .init(rows: ["swiftui", "design-system"]),
            goal: "A window that shows each paired board as the console's room does: its counts, its tasks In Progress with their grants, and what waits on a decision. Read-only: every decision stays in the console.",
            nonGoals: "No writes to the board. No web view. No sessions or terminals.", qualityGate: "standard",
            branch: "task/CC-14-the-studio-window", owner: "agent", requestedBy: "owner@example.com", planId: "P-1", planItem: "10",
            createdAt: iso(-2 * 86_400), updatedAt: iso(-20 * 60),
            criteria: .init(rows: [
                .init(
                    text: "Each state of the room is drawn, light and dark, at both sizes.", checkedBy: "owner@example.com",
                    checkedAt: iso(-3 * 3600), evidence: "RenderScreens draws 14 states at both sizes."),
                .init(
                    text: "Tab reaches every control in reading order.", checkedBy: "owner@example.com", checkedAt: iso(-3 * 3600),
                    evidence: "StudioTests walks every state."),
                .init(text: "Nothing read from the board is written to disk.", evidence: "A session test reads every file the app wrote."),
            ]),
            zones: .init(rows: [.init(id: "app", mode: .write), .init(id: "core", mode: .read)]),
            grant: .granted(expires: iso(2 * 3600 + 40 * 60), zones: .init(rows: [.init(id: "app", mode: .write, expires: iso(2 * 3600 + 40 * 60))])),
            files: .init(rows: [
                .init(path: "app/Sources/CCForMacUI/Studio/StudioView.swift", status: "added"),
                .init(path: "app/Sources/CCStudioModel/StudioPresenter.swift", status: "added"),
                .init(path: "app/Package.swift", status: "modified"),
            ]),
            note: .init(
                kind: .reply, at: iso(-25 * 60), author: "agent",
                parts: [
                    .init(part: .done, items: .init(rows: ["The room, its rows and its notices.", "The sidebar's boards, with what waits."])),
                    .init(part: .verification, items: .init(rows: ["swift test on Linux: 107 tests pass."])),
                ]),
            prs: .init(rows: [.init(number: 41, title: "CC-14: The Studio window", state: .open)]),
            history: .init(
                rows: [
                    .init(at: iso(-20 * 60), head: "mutation · Edit", note: "app/Sources/CCForMacUI/Studio/StudioView.swift", by: "agent"),
                    .init(at: iso(-26 * 3600), head: "Gate passed, grant issued", note: "expires in 2 h · zones: app", by: "owner@example.com"),
                    .init(at: iso(-26 * 3600 - 60), head: "Todo → In Progress", by: "agent"),
                    .init(at: iso(-2 * 86_400), head: "Created", by: "owner@example.com"),
                ], more: false))
    }

    /// A task whose every list runs to the core's caps: a title at its 300 characters, 40
    /// criteria and more, a hand-in note of every heading, 100 files and more, and a full
    /// page of history.
    static func longTask() -> PageView.TaskPage {
        var task = task()
        task.title = String(
            "Make every click that opens a console page open a read-only page inside the app instead: a task, the board's access requests, its zones, its plans and a plan's detail, each with its loading, empty, not found, unreachable and not paired states, drawn light and dark, at the smallest window and the widest"
                .prefix(299)) + "…"
        task.state = "In Review"
        task.topics = .init(
            rows: ["swiftui", "design-system", "core", "protocol", "keyboard", "voiceover", "budget", "pictures", "menu", "pages", "fixtures", "tests"],
            leftOut: 3)
        task.goal = String(repeating: "Every click that opened the console in the browser opens a native page inside the app, read-only, with the same facts the console's drawer shows. ", count: 6)
        task.nonGoals = String(repeating: "No writes to the board, no web view, and no second reader or cursor: pages read through the reader's budget. ", count: 4)
        let criteria: [PageView.Criterion] = (1...40).map(longCriterion)
        task.criteria = PageView.Rows(rows: criteria, leftOut: 3)
        let files: [PageView.File] = (0..<100).map(longFile)
        task.files = PageView.Rows(rows: files, leftOut: 40)
        let items: [String] = (1...4).map { index in
            "Item \(index) under this heading, long enough to wrap at the smallest window: what was done, how it was checked and where to look for it in the diff."
        }
        let parts: [PageView.NotePart] = PageView.NotePart.Part.allCases.map { part in
            PageView.NotePart(part: part, items: PageView.Rows(rows: items, leftOut: part == .done ? 8 : 0))
        }
        task.note = PageView.Note(kind: .handIn, at: iso(-15 * 60), author: "agent", parts: parts)
        let events: [PageView.HistoryLine] = (0..<25).map(longEvent)
        task.history = PageView.History(rows: events, more: true)
        return task
    }

    /// A file of the long task, deep in the tree: every fourth modified, the rest added.
    static func longFile(_ index: Int) -> PageView.File {
        let path: String = "app/Sources/CCForMacUI/Studio/Pages/A/Folder/Deep/In/The/Tree/PageViewNumber\(index).swift"
        let status: String = index % 4 == 0 ? "modified" : "added"
        return PageView.File(path: path, status: status)
    }

    /// An event of the long task's history, half an hour apart: every fifth a gate's.
    static func longEvent(_ index: Int) -> PageView.HistoryLine {
        let seconds: Double = Double(-index * 1_800 - 60)
        let head: String = index % 5 == 0 ? "Gate passed, grant issued" : "mutation · Edit"
        let note: String = "app/Sources/CCForMacUI/Studio/Pages/PageView\(index).swift"
        return PageView.HistoryLine(at: iso(seconds), head: head, note: note, by: "agent")
    }

    /// A criterion of the long task: every third checked, every second with what the hand-in said.
    static func longCriterion(_ index: Int) -> PageView.Criterion {
        let checked = index % 3 == 0
        return PageView.Criterion(
            text: "Criterion \(index): a page drawn in each of its seven states, light and dark, at the smallest window and at 1440 by 960 points, with every word in reach of the keyboard.",
            checkedBy: checked ? "owner-with-a-long-address@example.com" : nil, checkedAt: checked ? iso(-3600) : nil,
            evidence: index % 2 == 0 ? "The link test walks every presenter over every catalog state, and fails on a link that is in neither list." : nil)
    }

    /// A task just filed: a title and a state, and nothing else yet.
    static func emptyTask() -> PageView.TaskPage {
        PageView.TaskPage(id: "CC-14", title: "Show the plan's items in the menu", state: "Triage", priority: .noPriority, grant: .noGrant)
    }

    // MARK: - The board's lists

    static func requests() -> PageView.Rows<PageView.Request> {
        .init(rows: [
            .init(
                id: "REQ-88", taskId: "CC-1431", taskTitle: "Show a zone's risk in the task drawer", zoneId: "schema", zoneName: "Database schema",
                mode: .write, reason: "The drawer reads the zone's risk from a new column.", alternative: "Read it from the zone map instead.",
                requestedBy: "agent@example.com", state: .pending, createdAt: iso(-30 * 60)),
            .init(
                id: "REQ-91", taskId: "CC-1428", taskTitle: "Answer access requests from the review page", zoneId: "contracts",
                zoneName: "Shared contracts", mode: .write, reason: "The review page needs the request's shape.",
                requestedBy: "agent@example.com", state: .pending, createdAt: iso(-12 * 60)),
            .init(
                id: "REQ-80", taskId: "CC-1419", taskTitle: "Keep the board's filters in the address", zoneId: "brand", zoneName: "Brand and design system",
                mode: .read, reason: "The filters use the brand's chips.", requestedBy: "agent@example.com", state: .approved,
                decidedBy: "owner@example.com", decidedAt: iso(-5 * 3600), createdAt: iso(-6 * 3600)),
            .init(
                id: "REQ-77", taskId: "CC-1402", zoneId: "enforcement", zoneName: "Enforcement layers", mode: .write,
                reason: "The hook should name the zone.", alternative: "Leave the hook as it is.", requestedBy: "agent@example.com",
                state: .denied, decidedBy: "owner@example.com", decidedAt: iso(-26 * 3600), createdAt: iso(-27 * 3600)),
        ])
    }

    static func longRequests() -> PageView.Rows<PageView.Request> {
        PageView.Rows(rows: (0..<60).map(longRequest), leftOut: 14)
    }

    /// The `index`th of 60 requests whose every text runs long: 20 pending, the rest decided.
    static func longRequest(_ index: Int) -> PageView.Request {
        let state: PageView.Request.State = index < 20 ? .pending : index % 2 == 0 ? .approved : .denied
        let decidedAt: String? = index < 20 ? nil : iso(Double(-index * 600))
        let reason = String(repeating: "The task writes the tokens the console and the website both read, so it needs the zone. ", count: 3)
        return PageView.Request(
            id: "REQ-\(1_200 + index)", taskId: "CC-\(14_000 + index)",
            taskTitle: "Explain, beside each zone of the map, which paths it holds, who owns it, and what a person asks for to write",
            zoneId: "zone-\(index)", zoneName: "Brand, design system and every asset the website and the console share", mode: .write,
            reason: reason, alternative: "Leave the tokens as they are and draw the new state with the ones there.",
            requestedBy: "an-agent-with-a-long-name@example.com", state: state, decidedBy: decidedAt == nil ? nil : "owner@example.com",
            decidedAt: decidedAt, createdAt: iso(Double(-index * 700)))
    }

    /// The zone map with what is live on it (CC-34): a task writing the schema and one waiting
    /// on its owner, a zone owned by somebody who is not a member, and one still naming cycle
    /// init's placeholder. The same map as core/protocol/fixtures/pages/zones.json.
    static func zones() -> PageView.Rows<PageView.Zone> {
        .init(rows: [
            .init(
                id: "schema", name: "Database schema", risk: .high, owner: "owner@example.com", defaultPolicy: .deny,
                paths: .init(rows: ["apps/api/migrations/**", "apps/api/src/db/schema/**"]), resolution: .member, open: 1, waiting: 1,
                ownerZones: 2, ownerWaiting: 1,
                declared: .init(
                    rows: [
                        .init(taskId: "CC-1430", title: "Keep each zone's risk in its own column", state: "In Progress", mode: .write, granted: true),
                        .init(taskId: "CC-1431", title: "Show a zone's risk in the task drawer", state: "In Progress", mode: .write, waiting: true),
                        .init(taskId: "CC-1200", title: "The first schema", state: "Done", mode: .write),
                    ], leftOut: 2)),
            .init(
                id: "contracts", name: "Shared contracts", risk: .high, owner: "owner@example.com", defaultPolicy: .readOnly,
                paths: .init(rows: ["packages/contracts/**"]), resolution: .member, ownerZones: 2, ownerWaiting: 1),
            .init(
                id: "enforcement", name: "Enforcement layers", risk: .medium, owner: "TODO@example.com", defaultPolicy: .readOnly,
                paths: .init(rows: ["packages/hook/**", "packages/action/**"]), resolution: .unowned, ownerZones: 1,
                declared: .init(rows: [.init(taskId: "CC-1402", title: "Name the zone in the hook's refusal", state: "Done", mode: .write)])),
            .init(
                id: "brand", name: "Brand and design system", risk: .low, owner: "design@example.com", defaultPolicy: .open,
                paths: .init(rows: [".claude/skills/cc-brand/assets/brand/**"], leftOut: 1), resolution: .stranger, waiting: 1, ownerZones: 1,
                ownerWaiting: 1,
                declared: .init(rows: [.init(taskId: "CC-1419", title: "Keep the board's filters in the address", state: "In Progress", mode: .read, waiting: true)])),
        ])
    }

    static func longZones() -> PageView.Rows<PageView.Zone> {
        PageView.Rows(rows: (0..<60).map(longZone), leftOut: 5)
    }

    /// A zone whose every text runs long, with 12 paths and 20 more, three tasks that
    /// declared it and more, each owner's verdict unchecked: the board could not say (CC-34).
    static func longZone(_ index: Int) -> PageView.Zone {
        let risks: [BoardView.Risk] = [.high, .medium, .low]
        let policies: [BoardView.Policy] = [.deny, .readOnly, .open]
        let paths: [String] = (0..<12).map { "packages/a-long-package-name-\(index)/src/components/brand/assets/\($0)/**" }
        let declared: [PageView.DeclaredTask] = (0..<3).map { task in
            PageView.DeclaredTask(
                taskId: "CC-\(14_000 + index * 10 + task)",
                title: "Explain, beside each zone of the map, which paths it holds, who owns it, and what a person asks for to write",
                state: task == 0 ? "In Progress" : "In Review", mode: task == 2 ? .read : .write, granted: task == 0, waiting: task == 1)
        }
        return PageView.Zone(
            id: "zone-with-a-long-id-\(index)", name: "Brand, design system and every asset the website and the console share \(index)",
            risk: risks[index % 3], owner: "an-owner-with-a-long-address@example.com", defaultPolicy: policies[index % 3],
            paths: PageView.Rows(rows: paths, leftOut: 20), resolution: .unknown, open: 1, waiting: 12, ownerZones: 65, ownerWaiting: 740,
            declared: PageView.Rows(rows: declared, leftOut: 37))
    }

    static func plans() -> PageView.Rows<PageView.PlanRow> {
        .init(rows: [
            .init(
                id: "P-3", title: "Zones a person can read at a glance", state: .active, counts: counts(items: 9, proved: 2),
                currentPhase: "Phase 2 · The drawer", updatedAt: iso(-3600)),
            .init(id: "P-4", title: "Plans the board can check", state: .draft, counts: counts(items: 6, proved: 0), updatedAt: iso(-86_400)),
            .init(id: "P-1", title: "The board's first release", state: .closed, outcome: .achieved, counts: counts(items: 14, proved: 14), updatedAt: iso(-20 * 86_400)),
            .init(id: "P-2", title: "A second board for the website", state: .closed, outcome: .abandoned, counts: counts(items: 4, proved: 1), updatedAt: iso(-30 * 86_400)),
        ])
    }

    static func longPlans() -> PageView.Rows<PageView.PlanRow> {
        PageView.Rows(rows: (0..<50).map(longPlanRow), leftOut: 25)
    }

    static func longPlanRow(_ index: Int) -> PageView.PlanRow {
        let states: [BoardView.PlanState] = [.active, .draft, .closed]
        let outcome: PageView.Outcome? = index % 3 == 2 ? .achieved : nil
        let phase: String? = index % 3 == 0 ? "Phase 12 · Every page in the window, light and dark, at both sizes" : nil
        return PageView.PlanRow(
            id: "P-\(100 + index)",
            title: "Make every click that opens a console page open a read-only page inside the app instead, with every state drawn \(index)",
            state: states[index % 3], outcome: outcome, counts: counts(items: 60, proved: index), currentPhase: phase)
    }

    static func counts(items: Int, proved: Int) -> BoardView.PlanCounts {
        let left = items - proved
        return BoardView.PlanCounts(
            unfiled: 0, open: max(left - 3, 0), inProgress: min(left, 2), inReview: left > 2 ? 1 : 0, stale: 0, declared: 0, proved: proved,
            items: items, unplanned: 0, holds: 0, proposals: 0)
    }

    // MARK: - A plan

    /// P-1 in its second phase: each item with its state and its tasks.
    static func plan() -> PageView.Plan {
        PageView.Plan(
            id: "P-1", title: "CC for Mac: all of CC in the menu bar", state: .active,
            goal: "A Mac app that shows each paired board from the menu bar and the Studio, read-only, through one core.",
            owner: "owner@example.com", currentPhase: "studio", counts: counts(items: 12, proved: 5),
            phases: .init(rows: [
                .init(
                    key: "reader", heading: "Phase 1 · The reader", goal: "The core reads each board within its budget.", complete: true,
                    items: .init(rows: [
                        .init(key: "1", ref: "1", text: "The core reads a board's tasks and its requests", state: .proved, tasks: .init(rows: [.init(taskId: "CC-4", title: "The board reader", state: "Done")])),
                        .init(key: "2", ref: "2", text: "Pairing with a code the person types in the console", state: .proved, tasks: .init(rows: [.init(taskId: "CC-5", title: "Pair this Mac with a board", state: "Done")])),
                    ])),
                .init(
                    key: "studio", heading: "Phase 2 · The Studio", goal: "A window with a room for each board, and its pages.",
                    items: .init(rows: [
                        .init(
                            key: "10", ref: "10", text: "The Studio window", state: .inProgress, why: "CC-14 is In Progress.",
                            tasks: .init(rows: [.init(taskId: "CC-14", title: "The Studio window: a room for each paired board", state: "In Progress")])),
                        .init(
                            key: "11", ref: "11", text: "The onboarding", state: .inReview,
                            tasks: .init(rows: [
                                .init(taskId: "CC-15", title: "The onboarding: from the first launch to a paired board", state: "In Review"),
                                .init(taskId: "CC-9", title: "A first onboarding, sent back", state: "Canceled", current: false),
                            ])),
                        .init(key: "12", ref: "12", text: "Every click opens inside the app", state: .open),
                    ])),
            ]),
            unplanned: .init(rows: [.init(taskId: "CC-19", title: "Flaky tests in the window suite", state: "Todo")]))
    }

    static func longPlan() -> PageView.Plan {
        var plan = plan()
        plan.title = "Make every click that opens a console page open a read-only page inside the app instead, with every state drawn light and dark"
        plan.goal = String(repeating: "Every page the console shows a person reading the board is drawn inside the app, read-only, from the core's reads. ", count: 5)
        plan.phases = PageView.Rows(rows: (1...5).map(longPhase))
        let unplanned: [PageView.PlanTask] = (0..<30).map {
            PageView.PlanTask(taskId: "CC-\(15_000 + $0)", title: "A task on no item of the plan, with a long title", state: "Todo")
        }
        plan.unplanned = PageView.Rows(rows: unplanned, leftOut: 4)
        plan.currentPhase = "phase-3"
        return plan
    }

    /// A phase of six items whose texts run long, each with its tasks.
    static func longPhase(_ phase: Int) -> PageView.Phase {
        let items: [PageView.Item] = (1...6).map { longItem($0, phase: phase) }
        return PageView.Phase(
            key: "phase-\(phase)", heading: "Phase \(phase) · Every page in the window, light and dark, at both sizes, with its seven states",
            goal: "The pages of this phase, each read through the reader's budget and drawn at both sizes.", complete: phase < 3,
            items: PageView.Rows(rows: items, leftOut: phase == 1 ? 4 : 0))
    }

    static func longItem(_ item: Int, phase: Int) -> PageView.Item {
        let states: [PageView.ItemState] = [.proved, .inProgress, .inReview, .open, .stale, .declared]
        let tasks: [PageView.ItemTask] = (0..<(item % 3 + 1)).map { task in
            PageView.ItemTask(
                taskId: "CC-\(14_000 + phase * 100 + item * 10 + task)",
                title: "A task filed on the item, with a title as long as the board allows it to be", state: "In Progress", current: task == 0)
        }
        return PageView.Item(
            key: "\(phase)-\(item)", ref: "\(phase * 10 + item)",
            text: "An item whose text runs long: the page of a task, with its criteria, its grant, its files, its hand-in note and its history",
            state: states[item - 1], why: item == 5 ? "The task's branch has not moved in 14 days." : nil,
            tasks: PageView.Rows(rows: tasks, leftOut: item == 1 ? 3 : 0))
    }

    /// A plan just made: its title, and no phases yet.
    static func emptyPlan() -> PageView.Plan {
        PageView.Plan(id: "P-1", title: "CC for Mac: all of CC in the menu bar", state: .draft, counts: counts(items: 0, proved: 0), phases: .init(rows: []))
    }

    static func iso(_ seconds: TimeInterval) -> String {
        StudioFixtures.iso(seconds)
    }
}
