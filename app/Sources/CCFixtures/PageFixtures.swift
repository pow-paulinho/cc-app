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
        // CC-33: the audit trail, the recent files, a folder's history, and a Done task's
        // whole history with its audit record.
        case audit, files, file
        case taskHistory = "task-history"
        case owners, settings
        /// The board's GitHub page and its proof queue (CC-36).
        case github
    }

    /// The states every page is drawn in, in order.
    public static let stateNames = ["loading", "content", "long", "empty", "not-found", "unreachable", "refused", "not-paired"]

    /// The states a plan's page is drawn in besides, after the others (CC-30): a draft an
    /// agent made, and a closed plan with its outcome. CC-72: the second page of a plan longer
    /// than a page, turned to with Next.
    public static let planStateNames = ["draft", "closed", "next-page"]

    /// The task page's own states, after those every page has (CC-35): a spike in its time
    /// box, a task its plan holds, a task whose proof failed, and one in Triage with what
    /// auto-triage drafted; and the review page, a task In Review with its hand-in (CC-40).
    /// CC-51: what the board saw beside the hand-in, of a task In Review whose pull requests are
    /// on main, of one the hook never watched, and of a task closed.
    public static let taskStateNames = ["spike", "held", "failed-proofs", "triage", "review", "review-merged", "review-unwatched", "done"]

    /// The states the access requests' page is drawn in besides, after the others (CC-37): a
    /// board that refused the paired Mac's decision, and the same with the zone's owner signed in.
    public static let requestStateNames = ["team-refused", "team-signed-in"]

    /// The names of a kind of page's states, in the order the catalog draws them.
    public static func names(_ kind: Kind) -> [String] {
        switch kind {
        case .plan: stateNames + planStateNames
        case .task: stateNames + taskStateNames + historyStateNames(kind) + completeTaskStateNames + gateTaskStateNames
        // The access requests' page on a team board besides (CC-37).
        case .requests: stateNames + requestStateNames
        default: stateNames + historyStateNames(kind)
        }
    }

    /// Every state of a kind of page, by name, in the order the catalog draws them.
    public static func named(_ kind: Kind) -> [(name: String, state: StudioState)] {
        names(kind).map { ($0, state(kind, $0)) }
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
        case .audit, .files, .file, .taskHistory: historyPlace(kind, notFound: notFound)
        case .owners: .owners(lists)
        case .settings: .settings(lists)
        case .github: .github(lists)
        }
    }

    /// A page of a kind in a named state.
    public static func state(_ kind: Kind, _ name: String) -> StudioState {
        if let state = historyState(kind, name) { return state }
        if let state = completeTaskState(kind, name) { return state }  // CC-73
        if let state = gateTaskState(kind, name) { return state }  // CC-85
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
        case "draft":
            state.receive(snapshot(address, kind: kind, facts: .draft))
        case "closed":
            state.receive(snapshot(address, kind: kind, facts: .closed))
        // CC-72: PageFixtures+Lists.swift.
        case "next-page":
            state.turn(.list(place, page: 1))
            state.receive(nextPage(address, kind: kind))
        case "team-refused":
            state.receive(snapshot(address, kind: kind, facts: .content))
            state.wrote(WriteFixtures.approve, .refused(http: 403, message: WriteFixtures.teamBoardRefusal))
        case "team-signed-in":
            state.receive(snapshot(address, kind: kind, facts: .content))
            state.wrote(WriteFixtures.approve, .refused(http: 403, message: WriteFixtures.teamBoardRefusal))
            state.signedIn = WriteFixtures.person
        case "not-found":
            // The core says when the read that found nothing ended.
            let message = kind == .task || kind == .plan || kind == .taskHistory ? nil : "\(lists): No such board."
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
        case _ where kind == .task && taskStateNames.contains(name):
            var page = PageView.Snapshot(page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: iso(-9))
            page.task = completeTask(name)
            state.receive(page)
        default:
            preconditionFailure("no page state \(name)")
        }
        return state
    }

    enum Facts {
        case content, long, empty
        /// A plan's own (CC-30): a draft, and a closed plan.
        case draft, closed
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
        case .audit: kind = .audit
        case .files: kind = .files
        case .file: kind = .file
        case .owners: kind = .owners
        case .settings: kind = .settings
        case .github: kind = .github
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
            page.plan = plan(facts)
        case .audit, .files, .file, .taskHistory:
            history(&page, kind: kind, facts: facts)
        case .owners:
            page.owners = facts == .content ? owners() : facts == .long ? longOwners() : .init(rows: [])
            page.zoneOwners = facts == .long ? longZoneOwners : zoneOwners
            page.tasksRead = true
        case .settings:
            page.settings = facts == .content ? settings() : facts == .long ? longSettings() : emptySettings()
        case .github:
            page.github = facts == .content ? github() : facts == .long ? longGithub() : emptyGithub()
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
                ], more: false),
            // CC-35: what else the console's drawer shows of it.
            expectedFiles: .init(rows: ["app/Sources/CCForMacUI/Studio/**", "app/Sources/CCStudioModel/StudioPresenter.swift"]),
            plan: .init(
                id: "P-1", title: "CC for Mac", state: "active", rev: 3, phase: "The Studio", item: .init(ref: "10", text: "The Studio window")),
            grantDetails: .init(
                branch: "task/CC-14-the-studio-window", holder: .init(path: "/Users/owner/code/cc-app", branch: "task/CC-14-the-studio-window"),
                issuedBy: "owner@example.com", issuedAt: iso(-26 * 3600)),
            related: .read(
                .init(rows: [
                    .init(
                        taskId: "CC-12", title: "The menu bar's list of tasks", state: "Done", why: "The menu lists the same tasks.",
                        shared: ["app/Sources/CCStudioModel/StudioPresenter.swift"], via: [.files, .words]),
                    .init(taskId: "CC-21", title: "Open the console's pages inside the app", state: "Done", via: [.meaning]),
                ])),
            // CC-42: what another task's agent told it, not acknowledged yet.
            mentions: .read(
                .init(rows: [
                    .init(
                        at: iso(-35 * 60), fromTask: "CC-13",
                        words: "the board reader's view adds left_out_ids to every list; read them before you draw Show 30 more · zone app",
                        by: "machine:cycle on build-runner-2"),
                    .init(
                        at: iso(-5 * 3600), fromTask: "CC-12", words: "the menu's rows move to the reader; do not read them from the page",
                        by: "owner@example.com"),
                ])))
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
        longParts(&task)
        return task
    }

    /// The long task's CC-35 parts, each at the core's caps: a spike's time box, twelve
    /// expected files and more, a verdict on every criterion, the proof's whole, a held plan
    /// whose item changed, a refused merge, every signal it can have and five related tasks.
    static func longParts(_ task: inout PageView.TaskPage) {
        task.mode = .spike
        task.timeBox = iso(-2 * 3600)
        task.triageDraft = true
        task.expectedFiles = PageView.Rows(rows: (0..<12).map { "app/Sources/CCForMacUI/Studio/Pages/A/Folder/Deep/In/The/Tree/Expected\($0)/**" }, leftOut: 6)
        let verdicts: [PageView.Verdict] = [.pass, .fail, .unclear]
        task.criteria.rows = task.criteria.rows.enumerated().map { index, criterion in
            var criterion = criterion
            criterion.proof = PageView.CriterionProof(
                verdict: verdicts[index % 3], note: String("The verifier's note on this criterion, cut at the core's eighty characters, as here".prefix(80)),
                captures: index % 4)
            return criterion
        }
        task.proof = PageView.Proof(
            verdict: .unclear, verifier: "verifier-with-a-long-address@example.com", by: "agent-with-a-long-address@example.com", at: iso(-30 * 60),
            summary: String(repeating: "Some criteria were met, some failed and some could not be judged from the captures. ", count: 4).prefix(300).description,
            captures: 9)
        task.attention = String(repeating: "The closing gate refused the merge: the proof is unclear. ", count: 5)
        task.signals = [.merged, .attention]
        task.prs = PageView.Rows(
            rows: (0..<10).map { index in
                PageView.PullRequest(
                    number: 100 + index, title: "CC-14: part \(index + 1) of the pages, long enough to wrap at the smallest window",
                    state: index == 0 ? .merged : .open, verified: index % 2 == 0)
            }, leftOut: 3)
        task.plan = PageView.TaskPlan(
            id: "P-1", title: "CC for Mac: all of CC in the menu bar, with every page of the console inside the app", state: "active", rev: 12,
            phase: "Phase 2 · The Studio and its pages, each drawn light and dark at every size",
            item: .init(ref: "10", text: String(repeating: "Every page of the console inside the app, read-only. ", count: 5)), changed: true,
            hold: String(repeating: "The owner holds this item while the phase is reordered. ", count: 3))
        task.grantDetails = PageView.GrantDetails(
            branch: "task/CC-14-make-every-click-that-opens-a-console-page-open-a-read-only-page",
            holder: .init(path: "/Users/owner-with-a-long-name/code/a/deep/folder/cc-app", branch: "task/CC-14-make-every-click"),
            issuedBy: "owner-with-a-long-address@example.com", issuedAt: iso(-26 * 3600))
        task.related = .read(
            PageView.Rows(
                rows: (0..<5).map { index in
                    PageView.RelatedTask(
                        taskId: "CC-\(1_200 + index)", title: String(repeating: "A related task whose title runs long ", count: 3).prefix(120).description,
                        state: index % 2 == 0 ? "Done" : "In Progress", why: "It touched the same pages and the same presenter, and its spec says why.",
                        shared: ["app/Sources/CCStudioModel/PagePresenter.swift", "app/Sources/CCForMacUI/Studio/StudioPageView.swift"],
                        via: [.meaning, .files, .words])
                }))
        // CC-42: ten mentions, each its sentence at length, and more the core left out.
        task.mentions = .read(PageView.Rows(rows: (0..<10).map(longMention), leftOut: 3))
    }

    /// A mention of the long task, an hour apart, its words long enough to wrap twice.
    static func longMention(_ index: Int) -> PageView.Mention {
        let words =
            String(repeating: "The zone map changed under this task while it was In Progress, and the files it expects now sit in another zone. ", count: 4)
            + "· zone a-zone-with-a-long-id-\(index) · claims checkout /Users/owner-with-a-long-name/code/a/deep/folder/cc-app-\(index)"
        return PageView.Mention(
            at: iso(Double(-index * 3_600 - 120)), fromTask: "CC-\(1_300 + index)", words: words,
            by: index % 2 == 0 ? "machine:cycle on build-runner-with-a-long-label-\(index)" : "owner-with-a-long-address@example.com")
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

    /// A task just filed: a title and a state, and nothing else yet: no plan, no pull
    /// request, no proof, and no task related to it (CC-35).
    static func emptyTask() -> PageView.TaskPage {
        PageView.TaskPage(
            id: "CC-14", title: "Show the plan's items in the menu", state: "Triage", priority: .noPriority, grant: .noGrant,
            related: .read(.init(rows: [])), mentions: .read(.init(rows: [])))
    }

    // MARK: - A task's page, complete (CC-35)

    /// The task page's own states: `spike`, `held`, `failed-proofs`, `triage`, `review`, and CC-51's
    /// `review-merged`, `review-unwatched` and `done`.
    public static func completeTask(_ name: String) -> PageView.TaskPage {
        switch name {
        case "spike": spikeTask()
        case "held": heldTask()
        case "failed-proofs": failedTask()
        case "triage": triageTask()
        case "review": reviewTask()
        // CC-51
        case "review-merged": mergedReviewTask()
        case "review-unwatched": unwatchedReviewTask()
        case "done": closedTask()
        default: preconditionFailure("no task state \(name)")
        }
    }

    /// A spike under way, three days into its seven: its time box, the files it expects,
    /// and its related tasks and mentions still being looked for.
    static func spikeTask() -> PageView.TaskPage {
        var task = task()
        task.title = "Try reading the board's activity feed in the Island"
        task.mode = .spike
        task.timeBox = iso(4 * 86_400)
        task.branch = "task/CC-14-try-reading-the-boards-activity-feed"
        task.planId = nil
        task.planItem = nil
        task.plan = nil
        task.expectedFiles = .init(rows: ["app/Sources/CCForMacUI/Island/**", "core/src/board/feed.ts", "core/test/board/feed.test.ts"])
        task.grantDetails = .init(branch: task.branch, issuedBy: "owner@example.com", issuedAt: iso(-3 * 86_400))
        task.prs = .init(rows: [])
        task.related = .unread
        task.mentions = .unread
        return task
    }

    /// A task its plan holds: the item it was bound to changed since, the plan's hold says
    /// why, and its related tasks and mentions could not be read.
    static func heldTask() -> PageView.TaskPage {
        var task = task()
        task.planItem = "12"
        task.plan = .init(
            id: "P-1", title: "CC for Mac", state: "active", rev: 4, phase: "The Studio",
            item: .init(ref: "12", text: "The task page, complete: every part the console's drawer shows"), changed: true,
            hold: "The plan's phase was reordered: the owner decides whether this item still comes first.")
        task.related = .failed("pow/cc-app answered related in a shape this app cannot read.")
        task.mentions = .failed("pow/cc-app has no mentions route to read.")
        return task
    }

    /// A task In Review whose proof failed: a verdict on each criterion, the proof's whole,
    /// a merge the closing gate refused, a pull request GitHub has not confirmed, and the
    /// board's signals.
    static func failedTask() -> PageView.TaskPage {
        var task = task()
        task.state = "In Review"
        task.criteria = .init(rows: [
            .init(
                text: "Each state of the room is drawn, light and dark, at both sizes.", checkedBy: "owner@example.com", checkedAt: iso(-3 * 3600),
                evidence: "RenderScreens draws 14 states at both sizes.", proof: .init(verdict: .pass, note: "Drawn in light and dark.", captures: 2)),
            .init(
                text: "Tab reaches every control in reading order.", evidence: "StudioTests walks every state.",
                proof: .init(verdict: .fail, note: "Shift-Tab skips the chips.")),
            .init(
                text: "Nothing read from the board is written to disk.", evidence: "A session test reads every file the app wrote.",
                proof: .init(verdict: .unclear, note: "No session test was run.")),
        ])
        task.proof = .init(
            verdict: .fail, verifier: "verifier", by: "agent", at: iso(-40 * 60), summary: "One of three criteria met; Tab order fails.",
            captures: 2)
        task.attention = "The closing gate refused the merge: a criterion failed its proof."
        task.signals = [.attention]
        task.prs = .init(rows: [
            .init(number: 41, title: "CC-14: The Studio window", state: .merged, verified: true),
            .init(number: 44, title: "CC-14: Tab order on the room", state: .open, verified: false),
        ])
        task.grantDetails = nil
        task.grant = .noGrant
        return task
    }

    /// A task in Triage, with what auto-triage drafted for its spec, which nothing applies
    /// until a person chooses it in the scope form.
    static func triageTask() -> PageView.TaskPage {
        var task = emptyTask()
        task.triageDraft = true
        task.requestedBy = "owner@example.com"
        task.createdAt = iso(-15 * 60)
        task.updatedAt = iso(-14 * 60)
        task.suggestion = .init(
            goal: "The menu lists each active plan's next items under its board, each opening the plan's page.",
            nonGoals: "No writes to the plan. No items of draft plans.",
            criteria: .init(rows: [
                "The menu shows at most three items per board.", "Each item opens its plan's page in the Studio.",
                "VoiceOver reads each item with its plan.",
            ]))
        return task
    }

    /// The review page (CC-40): a task In Review with its hand-in note, one criterion of three
    /// checked, and its pull request open: Close, Send back and Check on each criterion. CC-51:
    /// what the hand-in says is different from the ask, the note whole, where the task left main,
    /// a record the last move did not update, and what the board saw: a file only the agent
    /// named, one in a zone the task did not declare, a claim for a criterion it does not have,
    /// and an amendment of the ask.
    static func reviewTask() -> PageView.TaskPage {
        var task = task()
        task.state = "In Review"
        task.grant = .noGrant
        task.criteria = .init(rows: [
            .init(
                text: "Each state of the room is drawn, light and dark, at both sizes.", checkedBy: "owner@example.com", checkedAt: iso(-20 * 60),
                evidence: "RenderScreens draws 14 states at both sizes."),
            .init(text: "Tab reaches every control in reading order.", evidence: "StudioTests walks every state."),
            .init(text: "Nothing read from the board is written to disk.", evidence: "A session test reads every file the app wrote."),
        ])
        task.note = .init(
            kind: .handIn, at: iso(-40 * 60), author: "agent",
            parts: [
                .init(part: .done, items: .init(rows: ["The room, its rows and its notices.", "The sidebar's boards, with what waits."])),
                .init(part: .different, items: .init(rows: ["The sidebar counts each board's tasks from the view, not from a page of its own."])),
                .init(part: .verification, items: .init(rows: ["swift test on Linux: 107 tests pass."])),
            ],
            text: """
                ## Done
                - The room, its rows and its notices.
                - The sidebar's boards, with what waits.

                ## Different from the ask
                - The sidebar counts each board's tasks from the view, not from a page of its own.

                ## Verification
                - swift test on Linux: 107 tests pass.
                """)
        task.baseSha = "4f2a9c1e8b7d6a5f4e3d2c1b0a9f8e7d6c5b4a39"
        task.recordState = "In Progress"
        task.packet = .init(
            files: .init(rows: [
                .init(path: "docs/studio.md", status: "A", label: .asserted),
                .init(path: "tools/tokens/icons.txt", status: "M", zone: "brand", label: .observed, events: 1),
                .init(path: "app/Sources/CCForMacUI/Studio/StudioView.swift", status: "A", zone: "app", declared: .write, label: .observed, events: 6),
                .init(path: "app/Sources/CCStudioModel/StudioPresenter.swift", status: "A", zone: "app", declared: .write, label: .observed, events: 3),
                .init(path: "app/Package.swift", status: "M", zone: "app", declared: .write, label: .observed, events: 1),
            ]),
            asserted: 1, unwitnessed: 1, unwatched: 2,
            orphanClaims: .init(rows: [.init(n: 4, claim: "The Island opens the room of its board.")]),
            amended: .init(rows: [
                .init(at: iso(-26 * 3600), by: "owner@example.com", reason: "Ask amended — the goal was \"A window that shows each paired board.\"")
            ]),
            decisions: .init(rows: ["D-12", "D-69"]))
        return task
    }

    /// CC-51: a task In Review whose two pull requests GitHub confirmed on main, so what is left
    /// is the check at close; one criterion declared in the hand-in note alone, and what the board
    /// saw all observed.
    static func mergedReviewTask() -> PageView.TaskPage {
        var task = reviewTask()
        task.criteria = .init(rows: [
            .init(
                text: "Each state of the room is drawn, light and dark, at both sizes.", checkedBy: "owner@example.com", checkedAt: iso(-20 * 60),
                evidence: "RenderScreens draws 14 states at both sizes."),
            .init(text: "Tab reaches every control in reading order.", checkedBy: "owner@example.com", checkedAt: iso(-15 * 60)),
            .init(text: "Nothing read from the board is written to disk."),
        ])
        task.note?.parts.removeAll { $0.part == .different }
        task.note?.text = """
            ## Done
            - The room, its rows and its notices.
            - The sidebar's boards, with what waits.

            ## Verification
            - swift test on Linux: 107 tests pass.
            """
        task.prs = .init(rows: [
            .init(number: 41, title: "CC-14: The Studio window", state: .merged, verified: true),
            .init(number: 44, title: "CC-14: Tab order on the room", state: .merged, verified: true),
        ])
        task.signals = [.merged]
        task.recordState = "In Review"
        task.packet = .init(
            files: .init(rows: [
                .init(path: "app/Sources/CCForMacUI/Studio/StudioView.swift", status: "A", zone: "app", declared: .write, label: .observed, events: 6),
                .init(path: "app/Sources/CCStudioModel/StudioPresenter.swift", status: "A", zone: "app", declared: .write, label: .observed, events: 3),
                .init(path: "app/Package.swift", status: "M", zone: "app", declared: .write, label: .observed, events: 1),
            ]),
            decisions: .init(rows: ["D-69"]))
        return task
    }

    /// CC-51: a task In Review the hook never watched, on a board in memory mode, with no pull
    /// request linked: its criteria declared in the agent's last reply, and every file of its
    /// diff asserted, its zones placed and none judged.
    static func unwatchedReviewTask() -> PageView.TaskPage {
        var task = reviewTask()
        task.criteria = .init(rows: [
            .init(text: "Each state of the room is drawn, light and dark, at both sizes."),
            .init(text: "Tab reaches every control in reading order."),
            .init(text: "Nothing read from the board is written to disk."),
        ])
        task.note = .init(
            kind: .reply, at: iso(-40 * 60), author: "agent",
            text: "The room and the sidebar are drawn in every state. swift test passes on Linux; the pictures wait for the Mac.")
        task.prs = .init(rows: [])
        task.baseSha = nil
        task.recordState = nil
        task.packet = .init(
            watched: false, zonesJudged: false,
            files: .init(rows: [
                .init(path: "app/Sources/CCForMacUI/Studio/StudioView.swift", status: "A", zone: "app", label: .asserted),
                .init(path: "app/Sources/CCStudioModel/StudioPresenter.swift", status: "A", zone: "app", label: .asserted),
                .init(path: "tools/tokens/icons.txt", status: "M", zone: "brand", label: .asserted),
            ]),
            asserted: 3)
        return task
    }

    /// CC-51: a task closed: one criterion a person checked, one the hand-in declared and one met
    /// at close; its pull requests on main, and what the board saw of its hand-in.
    static func closedTask() -> PageView.TaskPage {
        var task = mergedReviewTask()
        task.state = "Done"
        task.criteria = .init(rows: [
            .init(text: "Each state of the room is drawn, light and dark, at both sizes.", checkedBy: "owner@example.com", checkedAt: iso(-3 * 3600)),
            .init(text: "Tab reaches every control in reading order.", evidence: "StudioTests walks every state."),
            .init(text: "Nothing read from the board is written to disk."),
        ])
        task.signals = []
        task.recordState = "Done"
        task.updatedAt = iso(-2 * 3600)
        return task
    }

    // MARK: - The board's lists

    static func requests() -> PageView.Rows<PageView.Request> {
        .init(rows: [
            .init(
                id: "REQ-88", taskId: "CC-1431", taskTitle: "Show a zone's risk in the task drawer", zoneId: "schema", zoneName: "Database schema",
                mode: .write, reason: "The drawer reads the zone's risk from a new column.", alternative: "Read it from the zone map instead.",
                requestedBy: "agent@example.com", state: .pending, createdAt: iso(-30 * 60), zoneOwner: "owner@example.com"),
            .init(
                id: "REQ-91", taskId: "CC-1428", taskTitle: "Answer access requests from the review page", zoneId: "contracts",
                zoneName: "Shared contracts", mode: .write, reason: "The review page needs the request's shape.",
                requestedBy: "agent@example.com", state: .pending, createdAt: iso(-12 * 60), zoneOwner: "owner@example.com"),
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
    /// init's placeholder. The same map as core/protocol/fixtures/page.view/zones.result.json.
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

    /// The plan a named state of a plan's page shows: content, long, empty, draft or closed.
    public static func plan(named name: String) -> PageView.Plan {
        switch name {
        case "long": plan(.long)
        case "empty": plan(.empty)
        case "draft": plan(.draft)
        case "closed": plan(.closed)
        case "next-page": nextPagePlan()  // CC-72
        default: plan(.content)
        }
    }

    /// P-1's page showing `plan`, read as the content state is: what a test makes of a plan
    /// it changed.
    public static func state(plan: PageView.Plan) -> StudioState {
        let place = place(.plan)
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: board)
        state.open(place)
        guard let address = place.page else { return state }
        var read = snapshot(address, kind: .plan, facts: .content)
        read.plan = plan
        state.receive(read)
        return state
    }

    /// The plan of each of its states.
    static func plan(_ facts: Facts) -> PageView.Plan {
        switch facts {
        case .content: plan()
        case .long: longPlan()
        case .empty: emptyPlan()
        case .draft: draftPlan()
        case .closed: closedPlan()
        }
    }

    /// P-1 at r3, active and its phases enforced, in its second phase: each item with its
    /// state and its tasks, each phase's exit criteria with who checked them and what it
    /// leaves for later, what the plan leaves for later, a task on hold, two proposals from a
    /// hand-in, two decided ones, and its three revisions with what each did to the work.
    static func plan() -> PageView.Plan {
        PageView.Plan(
            id: "P-1", title: "CC for Mac: all of CC in the menu bar", state: .active, rev: 3, stageGate: .enforce,
            goal: "A Mac app that shows each paired board from the menu bar and the Studio, read-only, through one core.",
            owner: "owner@example.com", currentPhase: "studio",
            counts: planCounts(),
            notYet: .init(rows: ["Windows and Linux", "AI code review"]),
            phases: .init(rows: [readerPhase(), studioPhase()]),
            unplanned: .init(rows: [.init(taskId: "CC-19", title: "Flaky tests in the window suite", state: "In Progress")]),
            holds: .init(rows: [
                .init(
                    taskId: "CC-7", title: "Notifications for a new request", state: "Todo",
                    hold: "P-1 r3 removed item 13 (\"Notifications for a new request\") — notifications wait for the decisions")
            ]),
            proposals: .init(rows: [
                .init(n: 5, kind: .beyond, taskId: "CC-15", itemRef: "P-1#11", text: "- The onboarding also offers to pair a second board.", author: "owner@example.com"),
                .init(
                    n: 4, kind: .different, taskId: "CC-14", itemRef: "P-1#10",
                    text: "- The sidebar lists the boards by name, not by when they were paired.\n- The room's counts link to the lists.",
                    author: "owner@example.com"),
            ]),
            decided: .init(rows: [
                .init(n: 3, state: .accepted, decidedBy: "owner@example.com", rev: 2),
                .init(n: 2, state: .rejected, decidedBy: "owner@example.com", reason: "The zones have a page of their own."),
            ]),
            revisions: .init(rows: [
                .init(
                    rev: 3, author: "owner@example.com", at: iso(-2 * 86_400), note: "Notifications wait for the decisions.",
                    impact: .init(rows: [.init(taskId: "CC-7", consequence: .deferred, why: .removed)])),
                .init(
                    rev: 2, author: "owner@example.com", at: iso(-5 * 86_400), note: "From proposal #3 (CC-9): the onboarding ends on the board's room.",
                    impact: .init(rows: [.init(taskId: "CC-9", consequence: .stale, why: .changed)])),
                .init(rev: 1, author: "owner@example.com", at: iso(-24 * 86_400)),
            ]))
    }

    /// The counts of the content plan: 5 items, 2 proved, a task on hold, two proposals open.
    static func planCounts() -> BoardView.PlanCounts {
        BoardView.PlanCounts(
            unfiled: 0, open: 1, inProgress: 1, inReview: 1, stale: 0, declared: 0, proved: 2, items: 5, unplanned: 1, holds: 1,
            proposals: 2)
    }

    /// Phase 1, complete: its two items proved, its two exit criteria checked.
    static func readerPhase() -> PageView.Phase {
        PageView.Phase(
            key: "reader", heading: "Phase 1 · The reader", goal: "The core reads each board within its budget.", complete: true,
            exit: .init(rows: [
                .init(
                    text: "Ten minutes of the Studio stay under 20 requests a minute", checkedBy: "owner@example.com", checkedAt: iso(-14 * 86_400),
                    hash: "db8bc82094b7436dcaf19d7080786b79"),
                .init(
                    text: "The owner paired a board on a clean Mac", checkedBy: "owner@example.com", checkedAt: iso(-13 * 86_400),
                    hash: "7c4505da4d748525eaec55d346dae574"),
            ]),
            items: .init(rows: [
                .init(
                    key: "1", ref: "P-1#1", text: "The core reads a board's tasks and its requests", state: .proved,
                    why: "CC-4 closed through the gate; #6 merged, verified by GitHub.",
                    tasks: .init(rows: [.init(taskId: "CC-4", title: "The board reader", state: "Done")])),
                .init(
                    key: "2", ref: "P-1#2", text: "Pairing with a code the person types in the console", state: .proved,
                    why: "CC-5 closed through the gate; #8 merged, verified by GitHub.",
                    tasks: .init(rows: [.init(taskId: "CC-5", title: "Pair this Mac with a board", state: "Done")])),
            ]))
    }

    /// Phase 2, the current one: one exit criterion of three checked, and two things it leaves for later.
    static func studioPhase() -> PageView.Phase {
        PageView.Phase(
            key: "studio", heading: "Phase 2 · The Studio", goal: "A window with a room for each board, and its pages.",
            exit: .init(rows: [
                .init(
                    text: "Every page is drawn light and dark, at both sizes", checkedBy: "owner@example.com", checkedAt: iso(-3 * 86_400),
                    hash: "90d07cc7334749e6e829cdfb9684076b"),
                .init(text: "VoiceOver reads every row of every page", hash: "207438e12ed2bc5603321594840e253d"),
                .init(text: "The owner opened each page from the menu", hash: "8a4302195bb14078739fdc3dd4b0b161"),
            ]),
            notYet: .init(rows: ["Deciding from the app", "A queue of tasks to start"]),
            items: .init(rows: [
                .init(
                    key: "10", ref: "P-1#10", text: "The Studio window", state: .inProgress, why: "CC-14 in progress.",
                    tasks: .init(rows: [.init(taskId: "CC-14", title: "The Studio window: a room for each paired board", state: "In Progress")])),
                .init(
                    key: "11", ref: "P-1#11", text: "The onboarding", state: .inReview, why: "CC-15 in review.",
                    tasks: .init(rows: [
                        .init(taskId: "CC-15", title: "The onboarding: from the first launch to a paired board", state: "In Review"),
                        .init(taskId: "CC-9", title: "A first onboarding, done against the item's earlier text", state: "Done", current: false),
                    ])),
                .init(key: "12", ref: "P-1#12", text: "Every click opens inside the app", state: .open, why: "CC-21 not started."),
            ]))
    }

    /// The content plan with every list at the core's caps and every text long: ten lines of
    /// not yet, five phases with their exit criteria and not yet, twelve holds, ten proposals
    /// open and ten decided, eight revisions of three tasks each, and thirty tasks on no item,
    /// each list saying what it left out.
    static func longPlan() -> PageView.Plan {
        var plan = plan()
        plan.title = "Make every click that opens a console page open a read-only page inside the app instead, with every state drawn light and dark"
        plan.goal = String(repeating: "Every page the console shows a person reading the board is drawn inside the app, read-only, from the core's reads. ", count: 5)
        plan.notYet = PageView.Rows(rows: (1...10).map(longLater), leftOut: 4)
        plan.phases = PageView.Rows(rows: (1...5).map(longPhase))
        let unplanned: [PageView.PlanTask] = (0..<30).map {
            PageView.PlanTask(taskId: "CC-\(15_000 + $0)", title: "A task on no item of the plan, with a long title", state: "Todo")
        }
        plan.unplanned = PageView.Rows(rows: unplanned, leftOut: 4)
        plan.holds = PageView.Rows(rows: (0..<12).map(longHold), leftOut: 3)
        plan.proposals = PageView.Rows(rows: (0..<10).map(longProposal), leftOut: 5)
        plan.decided = PageView.Rows(rows: (0..<10).map(longDecided), leftOut: 5)
        plan.revisions = PageView.Rows(rows: (0..<8).map(longRevision), leftOut: 2)
        plan.currentPhase = "phase-3"
        return plan
    }

    /// A line of what a long plan or phase leaves for later.
    static func longLater(_ index: Int) -> String {
        "Something left for a later plan, \(index): deciding from the app, with Touch ID before each decision is sent to the board"
    }

    /// A phase of six items whose texts run long, each with its tasks, four exit criteria and
    /// two lines of not yet; the first leaves some of its not yet out, and the last exit criteria.
    static func longPhase(_ phase: Int) -> PageView.Phase {
        let items: [PageView.Item] = (1...6).map { longItem($0, phase: phase) }
        let exit: [PageView.ExitCriterion] = (1...4).map { longExit($0, phase: phase) }
        let later: [String] = (1...2).map(longLater)
        return PageView.Phase(
            key: "phase-\(phase)", heading: "Phase \(phase) · Every page in the window, light and dark, at both sizes, with its seven states",
            goal: "The pages of this phase, each read through the reader's budget and drawn at both sizes.", complete: phase < 3,
            exit: PageView.Rows(rows: phase == 5 ? [] : exit, leftOut: phase == 5 ? 6 : 0),
            notYet: PageView.Rows(rows: later, leftOut: phase == 1 ? 3 : 0),
            // CC-72: every item of each phase, as the plan's page shows them a page at a time.
            items: PageView.Rows(rows: items))
    }

    /// An exit criterion of a long phase: those of the phases before the current one checked.
    static func longExit(_ index: Int, phase: Int) -> PageView.ExitCriterion {
        let checked = phase < 3 || index == 1
        return PageView.ExitCriterion(
            text: "Exit criterion \(index) of phase \(phase): every page of the phase drawn in each of its states, light and dark, at both sizes, and read by VoiceOver row by row",
            checkedBy: checked ? "owner-with-a-long-address@example.com" : nil, checkedAt: checked ? iso(Double(-phase * 86_400)) : nil)
    }

    static func longItem(_ item: Int, phase: Int) -> PageView.Item {
        let states: [PageView.ItemState] = [.proved, .inProgress, .inReview, .open, .stale, .declared]
        let tasks: [PageView.ItemTask] = (0..<(item % 3 + 1)).map { task in
            PageView.ItemTask(
                taskId: "CC-\(14_000 + phase * 100 + item * 10 + task)",
                title: "A task filed on the item, with a title as long as the board allows it to be", state: "In Progress", current: task == 0,
                unbound: task == 2)
        }
        return PageView.Item(
            key: "\(phase)-\(item)", ref: "P-1#\(phase * 10 + item)",
            text: "An item whose text runs long: the page of a task, with its criteria, its grant, its files, its hand-in note and its history",
            state: states[item - 1], why: item == 5 ? "CC-14051 closed against an earlier text of this item; confirm it or file the difference." : nil,
            tasks: PageView.Rows(rows: tasks, leftOut: item == 1 ? 3 : 0))
    }

    /// A task on hold, its reason as long as the board writes one.
    static func longHold(_ index: Int) -> PageView.Hold {
        PageView.Hold(
            taskId: "CC-\(16_000 + index)", title: "A task whose item a change removed, with a title as long as the board allows",
            state: index % 2 == 0 ? "Todo" : "In Progress",
            hold: "P-1 r\(20 + index) removed item \(40 + index) (\"An item whose text runs long: the page of a task, with its criteria, its…\") — the decisions come first, then the notifications that announce them")
    }

    /// An open proposal of three long lines.
    static func longProposal(_ index: Int) -> PageView.Proposal {
        let lines: [String] = (1...3).map { "- Line \($0) of what the hand-in did beyond the ask: the page also lists the decided proposals, ten of them." }
        return PageView.Proposal(
            n: 40 - index, kind: index % 3 == 0 ? .different : index % 3 == 1 ? .beyond : .note,
            taskId: index % 3 == 2 ? nil : "CC-\(17_000 + index)", itemRef: index % 3 == 2 ? nil : "P-1#\(10 + index)",
            text: lines.joined(separator: "\n"), author: "an-agent-with-a-long-name@example.com")
    }

    /// A decided proposal, every second one rejected with a long reason.
    static func longDecided(_ index: Int) -> PageView.DecidedProposal {
        let rejected = index % 2 == 1
        return PageView.DecidedProposal(
            n: 29 - index, state: rejected ? .rejected : .accepted, decidedBy: "owner-with-a-long-address@example.com",
            reason: rejected ? "Not in this plan: the zones have a page of their own, and the room shows only what waits on a person." : nil,
            rev: rejected ? nil : 20 - index)
    }

    /// A revision that touched three tasks and more, each in another way.
    static func longRevision(_ index: Int) -> PageView.Revision {
        let consequences: [PageView.Impact.Consequence] = PageView.Impact.Consequence.allCases
        let impact: [PageView.Impact] = (0..<3).map { task in
            let consequence = consequences[(index * 3 + task) % consequences.count]
            return PageView.Impact(
                taskId: "CC-\(18_000 + index * 10 + task)", consequence: consequence, why: task == 0 ? .removed : .changed,
                moveTo: consequence == .move ? "P-1#\(30 + task)" : nil, followUp: consequence == .followUp ? "CC-\(19_000 + index)" : nil)
        }
        return PageView.Revision(
            rev: 30 - index, author: "owner-with-a-long-address@example.com", at: iso(Double(-index * 86_400 - 3600)),
            note: "Why the plan changed, as long as the board keeps it on the revision: the decisions come first, and the notifications that announce them wait for them.",
            impact: PageView.Rows(rows: impact, leftOut: index == 0 ? 4 : 0))
    }

    /// A plan just made: its title, and no phases yet.
    static func emptyPlan() -> PageView.Plan {
        PageView.Plan(
            id: "P-1", title: "CC for Mac: all of CC in the menu bar", state: .draft, rev: 1, counts: counts(items: 0, proved: 0),
            phases: .init(rows: []), revisions: .init(rows: [.init(rev: 1, author: "machine:mac-mini", at: iso(-3600))]))
    }

    /// P-1 as a draft an agent made, at r2: the work the import put on its items, which no
    /// person has confirmed, its exit criteria unchecked, and what it leaves for later.
    static func draftPlan() -> PageView.Plan {
        PageView.Plan(
            id: "P-1", title: "The plan page, complete", state: .draft, rev: 2,
            goal: "Read every part of a plan in the app, as the console shows it.", currentPhase: "page",
            counts: BoardView.PlanCounts(
                unfiled: 2, open: 0, inProgress: 1, inReview: 0, stale: 1, declared: 0, proved: 0, items: 4, unplanned: 0, holds: 0, proposals: 0),
            notYet: .init(rows: ["Writing to a plan from the app", "Plans on more than one board at once"]),
            phases: .init(rows: [
                PageView.Phase(
                    key: "page", heading: "Phase 1 — The plan page", goal: "The plan page shows what the board computed.",
                    exit: .init(rows: [
                        .init(text: "The owner read the plan page on the Mac", hash: "d6b31981cfde84929db7a773f1f1c847"),
                        .init(text: "VoiceOver reads every row", hash: "44497b6922dcef0ebd107ec52b9d4286"),
                    ]),
                    notYet: .init(rows: ["Exit criteria checked from the app"]),
                    items: .init(rows: [
                        .init(
                            key: "1", ref: "P-7#1", text: "Exit criteria and who checked them", state: .inProgress, why: "CC-30 in progress.",
                            tasks: .init(rows: [.init(taskId: "CC-30", title: "The plan page, complete", state: "In Progress", current: false, unbound: true)])),
                        .init(
                            key: "2", ref: "P-7#2", text: "Holds and proposals", state: .stale,
                            why: "CC-21 put on this item without a person's confirmation; confirm it, or file the difference once the plan is active.",
                            tasks: .init(rows: [.init(taskId: "CC-21", title: "Every click opens inside the app", state: "Done", current: false, unbound: true)])),
                    ])),
                PageView.Phase(
                    key: "history", heading: "Phase 2 — The history",
                    items: .init(rows: [
                        .init(key: "3", ref: "P-7#3", text: "Revisions and what each did to the work", state: .unfiled, why: "No task is filed for it yet."),
                        .init(key: "4", ref: "P-7#4", text: "A closed plan's outcome", state: .unfiled, why: "No task is filed for it yet."),
                    ])),
            ]),
            revisions: .init(rows: [
                .init(rev: 2, author: "machine:mac-mini", at: iso(-30 * 60), note: "A closed plan's outcome is its own item."),
                .init(rev: 1, author: "machine:mac-mini", at: iso(-60 * 60)),
            ]))
    }

    /// P-1 closed as achieved, with the summary the person wrote: its phase complete, one
    /// item proved and one declared, and its proposals decided.
    static func closedPlan() -> PageView.Plan {
        PageView.Plan(
            id: "P-1", title: "The board's first release", state: .closed, outcome: .achieved, rev: 2, goal: "The board's first release.",
            owner: "owner@example.com",
            summary: "Shipped to the first two boards.\nThe grant's renewal moved to P-3, with the decisions.",
            counts: BoardView.PlanCounts(
                unfiled: 0, open: 0, inProgress: 0, inReview: 0, stale: 0, declared: 1, proved: 1, items: 2, unplanned: 0, holds: 0, proposals: 0),
            phases: .init(rows: [
                PageView.Phase(
                    key: "gate", heading: "Phase 1 — The gate", complete: false,
                    exit: .init(rows: [.init(text: "A task without four answers cannot start", checkedBy: "owner@example.com", checkedAt: iso(-26 * 86_400))]),
                    items: .init(rows: [
                        .init(
                            key: "1", ref: "P-1#1", text: "The gate refuses an incomplete spec", state: .proved,
                            why: "CC-2 closed through the gate; #2 merged, verified by GitHub.",
                            tasks: .init(rows: [.init(taskId: "CC-2", title: "The gate", state: "Done")])),
                        .init(
                            key: "2", ref: "P-1#2", text: "A grant for each task", state: .declared, why: "CC-3's merge is claimed, not verified by GitHub",
                            tasks: .init(rows: [.init(taskId: "CC-3", title: "The grant", state: "Done")])),
                    ])),
            ]),
            decided: .init(rows: [.init(n: 1, state: .accepted, decidedBy: "owner@example.com", reason: "Renewal goes to P-3.", rev: 2)]),
            revisions: .init(rows: [
                .init(
                    rev: 2, author: "owner@example.com", at: iso(-27 * 86_400), note: "Renewal goes to P-3.",
                    impact: .init(rows: [.init(taskId: "CC-6", consequence: .unplanned, why: .removed)])),
                .init(rev: 1, author: "owner@example.com", at: iso(-55 * 86_400)),
            ]))
    }

    static func iso(_ seconds: TimeInterval) -> String {
        StudioFixtures.iso(seconds)
    }
}
