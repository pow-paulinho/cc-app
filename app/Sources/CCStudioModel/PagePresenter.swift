import CCBoardView
import Foundation

/// The pages' words: what the core read of a task, a board's access requests, its zones,
/// its plans or a plan, and its zones' owners and its settings (CC-34), as the Studio shows
/// it. Every row that leads somewhere opens another page inside the app. A pending access
/// request carries Approve and Deny, which open the confirmation sheet: the one decision the
/// app makes, each confirmed behind Touch ID or the Mac's password (CC-29), as the paired Mac
/// or as the person signed in on this Mac (CC-37). A task's page moves it through the same
/// sheet (CC-40), so no button of a page leaves the app for the console any more: Decide in
/// the console went once close and send back worked here. A task's Copy prompt and Copy
/// branch put text on the pasteboard (CC-35).
public enum PagePresenter {
    /// What the page needs to know besides what the core read of it.
    public struct Around: Sendable {
        /// The page or the room under this one, which Back shows.
        public var under: Place
        public var core: StudioCore
        /// The board's key stopped working, as the room and the menu say it.
        public var isNotPaired: Bool
        /// Nothing reads the board any more: the core holds no key for it
        /// (``StudioState/isUnheld(_:)``), as the room says it.
        public var isUnheld: Bool
        /// A person asked to read the board again, and the read is not over.
        public var asked: Bool
        /// What the board said of the decisions sent from this Mac (CC-29).
        public var decisions: BoardDecisions
        /// The person signed in on this Mac (CC-37): a pending request on a board of their
        /// organizations is decided as them, and a plan's person steps go with their session (CC-39).
        public var signedIn: SignedInPerson?
        /// Who is signed in, and how the last change of an owner's administration ended (CC-41).
        public var admin = PageAdmin()
        /// This Mac's checkout, programs and sessions, and how each start ended (CC-60).
        public var sessions = PageSessions()

        public init(
            under: Place, core: StudioCore, isNotPaired: Bool = false, isUnheld: Bool = false, asked: Bool = false,
            decisions: BoardDecisions = BoardDecisions(), signedIn: SignedInPerson? = nil
        ) {
            self.under = under
            self.core = core
            self.isNotPaired = isNotPaired
            self.isUnheld = isUnheld
            self.asked = asked
            self.decisions = decisions
            self.signedIn = signedIn
        }
    }

    /// The page of a place, from what the core read of it: nil for a room or the console,
    /// which are not pages.
    public static func screen(_ place: Place, read: PageView.Snapshot?, around: Around, context: StudioContext) -> PageScreen? {
        guard let board = place.board, place.page != nil else { return nil }
        // Nothing reads the board: the core holds no key for it, and its page is read no more.
        // The core says so of a page it would not open as not paired, which this says better.
        let unheld = !around.isNotPaired && around.isUnheld && around.core.isRunning
        let notPaired = !unheld && (around.isNotPaired || read?.state == .notPaired)
        // A board that stopped taking the key, or that nothing reads, shows none of what was read of it.
        let facts = notPaired || unheld || read?.state == .notFound ? nil : read
        let header = header(place, facts: facts)
        let hasFacts = hasFacts(facts)
        let notFound = !notPaired && !unheld && read?.state == .notFound
        var loading: RoomLoading?
        if !hasFacts, !notPaired, !unheld, !notFound {
            let reading = around.core.isRunning && [nil, .loading].contains(read?.state)
            loading = RoomLoading(
                text: reading ? "Reading \(header.what) from \(board)…" : "Nothing has been read of \(header.what) yet.",
                isBusy: reading)
        }
        let page = PageScreen(
            place: place, back: back(to: around.under), eyebrow: header.eyebrow, title: header.title,
            voiceOver: "\(header.eyebrow). \(header.title)",
            lastRead: lastRead(read, holdsNothing: notPaired || unheld, core: around.core, context: context),
            chips: hasFacts ? chips(facts, context: context) : [],
            notice: unheld ? unheldNotice(board) : notice(board, read: read, notPaired: notPaired, around: around, context: context),
            loading: loading,
            empty: notFound
                ? self.notFound(place, message: read?.message)
                : hasFacts ? historyEmpty(place, facts: facts) ?? empty(facts, board: board) : nil,
            sections: hasFacts
                ? historySections(place, facts: facts, context: context)
                    ?? sections(
                        board, facts: facts, context: context, decisions: around.core.isRunning ? around.decisions : nil,
                        signedIn: around.signedIn, admin: around.admin) : [],
            copies: hasFacts ? copies(place, facts: facts) : [])
        var screen = withTaskWrites(page, read: facts, around: around)  // CC-38
        screen = SessionOfferPresenter.withOffer(screen, read: facts, around: around, context: context)  // CC-60
        // The plans' steps (CC-39), on what was read of them.
        screen.plan = hasFacts ? PlanStepsPresenter.controls(place, facts: facts, signedIn: around.signedIn, running: around.core.isRunning) : nil
        return screen
    }

    // MARK: - The head of a page

    /// The eyebrow and the title, from the place until the core has read what it is, and
    /// what the loading line calls it. Until then a task's or a plan's title is its id, and
    /// the eyebrow says only what it is, so that the id is not said twice.
    static func header(_ place: Place, facts: PageView.Snapshot?) -> (eyebrow: String, title: String, what: String) {
        switch place {
        case .task(_, let id):
            guard let title = facts?.task?.title else { return ("Task", id, id) }
            return ("\(id) · Task", title, id)
        case .plan(_, let id):
            guard let title = facts?.plan?.title else { return ("Plan", id, id) }
            return ("\(id) · Plan", title, id)
        case .requests(let board):
            return (board.description, "Access requests", "the access requests")
        case .zones(let board):
            return (board.description, "Zone map", "the zone map")
        case .plans(let board):
            return (board.description, "Plans", "the plans")
        case .room(let board):
            return (board.description, board.description, board.description)
        case .board(let board):
            return (board.description, BoardPagePresenter.title, "the board")
        case .audit, .files, .file:
            return historyHeader(place)
        case .owners(let board):
            return (board.description, "Owners", "the owners")
        case .settings(let board):
            return (board.description, "Settings", "the board's settings")
        case .github(let board):
            return (board.description, "GitHub", "the GitHub page")
        case .githubLink(let link):
            return (link.board.description, link.label, link.label)
        case .members(let board):
            return (board.description, "Members", "the members")
        case .machines(let board):
            return (board.description, "Machines", "the machines")
        case .sessions(let board):
            return (board.description, SessionsPresenter.title, "this Mac's sessions")
        case .session(_, let id):
            return SessionPlacePresenter.header(id, title: nil)
        }
    }

    static func hasFacts(_ read: PageView.Snapshot?) -> Bool {
        guard let read else { return false }
        return read.task != nil || read.requests != nil || read.zones != nil || read.plans != nil || read.plan != nil
            || read.audit != nil || read.recentFiles != nil || read.file != nil
            || read.owners != nil || read.settings != nil
            || read.github != nil
    }

    /// Back, named by what it shows: the room's board, or the page under this one.
    public static func back(to under: Place) -> BackButton {
        let name: String
        switch under {
        case .room(let board): name = board.description
        case .task(_, let id), .plan(_, let id): name = id
        case .requests: name = "Access requests"
        case .zones: name = "Zone map"
        case .plans: name = "Plans"
        case .board: name = BoardPagePresenter.title
        case .audit: name = "Audit trail"
        case .files: name = "File history"
        case .file(_, let path): name = path
        case .owners: name = "Owners"
        case .settings: name = "Settings"
        case .github: name = "GitHub"
        case .githubLink(let link): name = link.label
        case .members: name = "Members"
        case .machines: name = "Machines"
        case .sessions: name = SessionsPresenter.title
        case .session(_, let id): name = "\(id)'s session"
        }
        return BackButton(text: "Back", voiceOver: "Back to \(name)")
    }

    /// 'Updating…' while the core reads the page, 'Updated 12 s ago' from its last read that
    /// worked, 'Read 12 s ago' from the read that found nothing, or 'Not read yet'. Nil on a
    /// page that holds nothing of what was read, its board's key stopped or nothing reading it:
    /// a time would say the page shows that read.
    static func lastRead(_ read: PageView.Snapshot?, holdsNothing: Bool, core: StudioCore, context: StudioContext) -> String? {
        if holdsNothing { return nil }
        if core.isRunning, read == nil || read?.state == .loading || read?.updating == true { return "Updating…" }
        guard let at = read?.lastOkAt.flatMap(PairingPresenter.date) else { return "Not read yet" }
        let ago = StudioPresenter.ago(at, context: context)
        return read?.state == .notFound ? "Read \(ago)" : "Updated \(ago)"
    }

    /// The line of a page whose board nothing reads, as the room says it, with Pair again.
    static func unheldNotice(_ board: BoardName) -> Notice {
        Notice(
            tone: .warning, text: "CC's core has no key it can use for \(board), so nothing reads it. Pair it again to read it.",
            button: NoticeButton(label: "Pair again", action: .showPairing))
    }

    /// The task's state, a spike, its review signals, its priority and its topics; a plan's
    /// state, and how it ended.
    static func chips(_ read: PageView.Snapshot?, context: StudioContext) -> [Chip] {
        if let task = read?.task {
            var chips = [Chip(text: task.state, tone: tone(ofTask: task.state), voiceOver: "State: \(task.state)")]
            // CC-35: the console's spike pill, and the board's flags of a task In Review.
            if let kind = kindChip(task) { chips.append(kind) }
            // CC-72: every one of the console's card flags that applies, in its order.
            chips += flags(task, context: context).chips(context)
            if let priority = priority(task.priority) {
                chips.append(Chip(text: priority.text, tone: priority.tone, voiceOver: "Priority: \(priority.text)"))
            }
            chips += task.topics.rows.map { Chip(text: $0, tone: .neutral, voiceOver: "Topic: \($0)") }
            if task.topics.leftOut > 0 {
                let more = StudioPresenter.number(task.topics.leftOut, context)
                chips.append(Chip(text: "+\(more)", tone: .neutral, voiceOver: "\(more) more topics"))
            }
            return chips
        }
        if let plan = read?.plan {
            return planChips(plan.state, outcome: plan.outcome) + [stageGate(plan.stageGate)].compactMap { $0 }
        }
        return []
    }

    static func planChips(_ state: BoardView.PlanState, outcome: PageView.Outcome?) -> [Chip] {
        switch (state, outcome) {
        case (.active, _): [Chip(text: "Active", tone: .primary, voiceOver: "State: Active")]
        case (.draft, _): [Chip(text: "Draft", tone: .neutral, voiceOver: "State: Draft")]
        case (.closed, .achieved): [Chip(text: "Closed · Achieved", tone: .success, voiceOver: "State: Closed, achieved")]
        case (.closed, .abandoned): [Chip(text: "Closed · Abandoned", tone: .neutral, voiceOver: "State: Closed, abandoned")]
        case (.closed, nil): [Chip(text: "Closed", tone: .neutral, voiceOver: "State: Closed")]
        }
    }

    /// A task's state, in the tone the room gives it: under way in the brand's own, waiting
    /// on a person in info, done in success.
    static func tone(ofTask state: String) -> PageTone {
        switch state {
        case "In Progress": .primary
        case "In Review": .info
        case "Done": .success
        default: .neutral
        }
    }

    static func priority(_ priority: BoardView.Priority) -> (text: String, tone: PageTone)? {
        switch priority {
        case .urgent: ("Urgent", .danger)
        case .high: ("High priority", .warning)
        case .medium: ("Medium priority", .neutral)
        case .low: ("Low priority", .neutral)
        case .noPriority: nil
        }
    }

    // MARK: - The line under the head

    /// The page's one line: the board's key no longer works; the core stopped or starts
    /// again; or the page's last read met no answer, or a refusal. Each says what happened,
    /// that the page is from the last read that worked, and what to do now.
    static func notice(
        _ board: BoardName, read: PageView.Snapshot?, notPaired: Bool, around: Around, context: StudioContext
    ) -> Notice? {
        if notPaired { return StudioPresenter.notPairedNotice(board) }
        let at = read?.lastOkAt.flatMap(PairingPresenter.date)
        let fromLastRead = at.map { "This page is from the last read, \(StudioPresenter.ago($0, context: context))." }
        switch around.core {
        case .stopped:
            let restart = "Quit CC and open it again to start the core."
            guard let fromLastRead else {
                return Notice(tone: .warning, text: "The core stopped before it read this page. \(restart)", button: nil)
            }
            return Notice(tone: .warning, text: "Not updating while the core is stopped. \(fromLastRead) \(restart)", button: nil)
        case .starting:
            guard let fromLastRead else { return nil }
            return Notice(tone: .warning, text: "Not updating while the core starts again. \(fromLastRead)", button: nil)
        case .running:
            break
        }
        guard let read else { return nil }
        let message = read.message.map(PairingPresenter.sentence).flatMap { $0.isEmpty ? nil : $0 }
        let last = at.map { "Showing the last good read, from \(StudioPresenter.ago($0, context: context))." }
            ?? "Nothing has been read of this page yet."
        let retry = NoticeButton(label: "Retry", action: .readAgain(board), isBusy: around.asked || read.updating)
        switch read.state {
        case .loading, .content, .notFound, .notPaired:
            return nil
        case .unreachable:
            return Notice(tone: .warning, text: "\(message ?? "\(board) did not answer.") \(last)", button: retry)
        case .refused:
            return Notice(
                tone: .danger,
                text: "CC cannot read this page: \(message ?? "\(board) refused the read.") \(last)",
                button: retry)
        }
    }

    /// What a page of something the board has not says: the core's words when it sent some,
    /// a board not at its address.
    static func notFound(_ place: Place, message: String?) -> PageEmpty {
        let board = place.board?.description ?? ""
        if let message = message.map(PairingPresenter.sentence), !message.isEmpty {
            return PageEmpty(
                title: "\(board) is not at its address",
                text: "\(message) If the board was renamed, pair it again under its new name.", isNotFound: true)
        }
        switch place {
        case .task(_, let id):
            return PageEmpty(title: "No task \(id) on \(board)", text: "The board has no task by this id. Its room lists the tasks it holds.", isNotFound: true)
        case .plan(_, let id):
            return PageEmpty(title: "No plan \(id) on \(board)", text: "The board has no plan by this id. Its plans page lists the plans it holds.", isNotFound: true)
        case .audit, .file:
            return historyRefused(place)
        default:
            return PageEmpty(title: "\(board) is not at its address", text: "If the board was renamed, pair it again under its new name.", isNotFound: true)
        }
    }

    /// What a board's list says with nothing in it.
    static func empty(_ read: PageView.Snapshot?, board: BoardName) -> PageEmpty? {
        if let requests = read?.requests, requests.rows.isEmpty, requests.leftOut == 0 {
            return PageEmpty(title: "No access requests", text: "No agent has asked to work in a zone of \(board) it was not granted.")
        }
        if let zones = read?.zones, zones.rows.isEmpty, zones.leftOut == 0 {
            return PageEmpty(title: "No zones agreed yet", text: "\(board) has no zone map: the board judges each task by what it declared.")
        }
        if let plans = read?.plans, plans.rows.isEmpty, plans.leftOut == 0 {
            return PageEmpty(title: "No plans yet", text: "A plan made on \(board) shows here, with its phases, its items and their tasks.")
        }
        // The console's words for a board with no zone map (Owners.vue, CC-34).
        if let owners = read?.owners, owners.rows.isEmpty, owners.leftOut == 0 {
            return PageEmpty(
                title: "Nobody owns anything here yet",
                text: "This board has no zone map, so there is nothing for an owner to answer for and no approval anyone can be waiting on.")
        }
        return nil
    }

    // MARK: - The parts of a page

    /// `decisions`: what the board said of this Mac's decisions, while the app can send one;
    /// nil while it cannot, the core not running. `signedIn`: the person signed in (CC-37).
    /// `admin`: what an owner's changes of the zone map and the settings need (CC-41).
    static func sections(
        _ board: BoardName, facts: PageView.Snapshot?, context: StudioContext, decisions: BoardDecisions? = nil,
        signedIn: SignedInPerson? = nil, admin: PageAdmin = PageAdmin()
    ) -> [PageSection] {
        if let task = facts?.task {
            return taskSections(task, board: board, context: context, canMove: decisions != nil, signedIn: signedIn)
        }
        if let requests = facts?.requests {
            return requestSections(requests, board: board, context: context, decisions: decisions, signedIn: signedIn)
        }
        if let facts, let zones = facts.zones {
            return zoneSections(zones, read: facts, board: board, context: context) + zoneChanges(zones, board: board, admin: admin)
        }
        if let plans = facts?.plans { return planListSections(plans, board: board, context: context) }
        if let plan = facts?.plan { return planSections(plan, board: board, context: context) }
        // The zones' owners and the board's settings (CC-34): PagePresenterOwners.swift.
        if let facts, let owners = facts.owners { return ownerSections(owners, read: facts, board: board, context: context) }
        if let settings = facts?.settings { return settingsSections(settings, board: board, context: context, admin: admin) }
        if let github = facts?.github { return githubSections(github, board: board, context: context) }
        return []
    }

    // MARK: A task

    /// A task's parts in the console's order (CC-35): its facts; in Triage or Todo, how near it
    /// is to the gate (CC-85); the plan it serves and what auto-triage drafted; its code, and the
    /// open tasks that expect the same files (CC-73); how we know it is done; the hand-in and what
    /// the board saw (CC-51); the scope; the risky areas; the mentions waiting on it (CC-42) and
    /// the tasks related to it; a Done task's audit records (CC-33); and its history.
    /// `canMove`: the app can send a move now, the core running (CC-40). `signedIn`: the person
    /// signed in (CC-37), whose session a reviewer's move goes with.
    static func taskSections(
        _ task: PageView.TaskPage, board: BoardName, context: StudioContext, canMove: Bool = false, signedIn: SignedInPerson? = nil
    ) -> [PageSection] {
        var sections = [details(task, board: board, context: context)]
        // CC-40: the moves the task's state allows, after its facts.
        let reviewer = decider(board, signedIn: signedIn)
        if canMove, let moves = moves(task, board: board, context: context, reviewer: reviewer) { sections.append(moves) }
        // CC-85: how near a task in Triage or Todo is to the gate, after what can be done with it.
        if let readiness = task.readiness { sections.append(GateReadinessSummary(readiness).section()) }
        if let plan = planContext(task, board: board, context: context) { sections.append(plan) }
        if let suggestion = suggestion(task, context: context) { sections.append(suggestion) }
        sections.append(pullRequests(task, board: board, context: context))
        sections.append(files(task, board: board, context: context))
        sections.append(expectedFiles(task, context: context))
        // CC-73: the open tasks that expect or touched the same files (TaskPageComplete.swift).
        if let overlaps = overlaps(task, board: board, context: context) { sections.append(overlaps) }
        sections.append(criteria(task, context: context, checks: canMove ? board : nil, reviewer: reviewer))
        sections.append(note(task, context: context))
        // CC-51: what the board saw, after the hand-in (TaskReviewPresenter.swift).
        if let saw = boardSaw(task, context: context) { sections.append(saw) }
        sections.append(
            PageSection(id: "goal", title: "Goal", blocks: [task.goal.map(PageBlock.text) ?? .empty("The task has no goal written yet.")]))
        if let nonGoals = task.nonGoals {
            sections.append(PageSection(id: "non-goals", title: "Non-goals", blocks: [.text(nonGoals)]))
        }
        sections.append(grant(task, context: context))
        // CC-42: what other tasks told it, before the tasks related to it (TaskMentions.swift).
        if let mentions = mentions(task, board: board, context: context) { sections.append(mentions) }
        sections.append(related(task, board: board, context: context))
        // CC-33: a Done task's audit records, before its history.
        if let records = auditRecords(task, board: board, context: context) {
            sections.append(records)
        }
        sections.append(history(task, board: board, context: context))
        return sections
    }

    /// The console's facts of a task, in its order: who asked, who owns it, when, its branch
    /// and its plan; then its own Details: its kind, the check at close, its time box and
    /// whether auto-triage drafted it (CC-35).
    static func details(_ task: PageView.TaskPage, board: BoardName, context: StudioContext) -> PageSection {
        var facts: [PageFact] = []
        if let by = task.requestedBy { facts.append(PageFact(label: "Requested by", value: by)) }
        if let owner = task.owner { facts.append(PageFact(label: "Owner", value: owner)) }
        if let created = task.createdAt.flatMap(PairingPresenter.date) {
            facts.append(PageFact(label: "Created", value: StudioPresenter.ago(created, context: context)))
        }
        if let updated = task.updatedAt.flatMap(PairingPresenter.date) {
            facts.append(PageFact(label: "Updated", value: StudioPresenter.ago(updated, context: context)))
        }
        if let branch = task.branch { facts.append(PageFact(label: "Branch", value: branch)) }
        if let plan = task.planId, !plan.isEmpty {
            let value = planValue(task, plan: plan)
            facts.append(PageFact(label: "Plan", value: value, place: .plan(board, plan), voiceOver: "Plan: \(value). Opens the plan"))
        }
        facts += kindFacts(task, context: context)
        // CC-51: first, the console's notice when the task's .md record disagrees with the board.
        let notice = recordNotice(task).map { [PageBlock.text($0)] } ?? []
        return PageSection(id: "details", title: "Details", blocks: notice + [.facts(facts)])
    }

    /// The criteria, each with its state in the console's words (CC-51: checked, declared in the
    /// hand-in, met at close, or not checked yet), what the hand-in said of it and the verifier's
    /// verdict (CC-35); then the proof's whole. `checks`: the board, while the app can send a
    /// move: a task in review then offers Check on each (CC-40).
    static func criteria(
        _ task: PageView.TaskPage, context: StudioContext, checks board: BoardName? = nil, reviewer: ProposedWrite.Decider = .pairedMac
    ) -> PageSection {
        let rows = task.criteria.rows
        let total = rows.count + task.criteria.leftOut
        let states = rows.map { criterionState($0, of: task, context: context) }
        let shown = rows.enumerated().map { index, criterion in
            let state = states[index]
            let proof = criterionProof(criterion.proof, context: context)
            // What the hand-in said of a checked criterion stays under the check; an unchecked one's state says it.
            let evidence = criterion.checkedBy == nil ? nil : criterion.evidence.map { "Hand-in: \($0)" }
            let lines = [state.line, evidence, proof?.line].compactMap { $0 }
            return PageRow(
                id: "criterion-\(index)", title: criterion.text, lines: lines, chip: proof?.chip, mark: state.mark,
                voiceOver: "Criterion \(index + 1) of \(total), \(state.spoken): \(criterion.text)"
                    + (criterion.evidence.map { ". Hand-in: \($0)" } ?? "") + (proof.map { ". \($0.line)" } ?? ""),
                decisions: board.map { criterionChecks(task, criterion: criterion, at: index, board: $0, context: context, reviewer: reviewer) }
                    ?? [])
        }
        var blocks: [PageBlock] = [shown.isEmpty ? .empty("The task has no criteria yet.") : .rows(shown)]
        if task.criteria.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(task.criteria.leftOut, context)) more not listed here"))
        }
        if let summary = proofSummary(task, context: context) { blocks.append(summary) }
        return PageSection(id: "criteria", title: "Criteria", count: criteriaCount(states, total: total, context: context), blocks: blocks)
    }

    /// The grant as the reader holds it, and each zone the task declared, with its own grant.
    static func grant(_ task: PageView.TaskPage, context: StudioContext) -> PageSection {
        let held = StudioPresenter.grant(task.grant, now: context.now)
        var granted: [String: String] = [:]
        if case .granted(_, let zones) = task.grant {
            for zone in zones.rows {
                let until = zone.expires.flatMap(PairingPresenter.date)
                granted[zone.id] = "Granted \(zone.mode.rawValue)" + (until.map { " · \(left($0, context: context))" } ?? "")
            }
        }
        let rows = task.zones.rows.map { zone in
            let mode = zone.mode == .write ? "Write" : "Read"
            let line = granted[zone.id] ?? "Not granted"
            return PageRow(
                id: "zone-\(zone.id)", title: zone.id, lines: [line], chip: Chip(text: mode, tone: .neutral, voiceOver: "Declared \(mode.lowercased())"),
                voiceOver: "Zone \(zone.id), declared \(mode.lowercased()), \(line.lowercasedFirst)")
        }
        let value: String
        switch task.grant {
        case .unread: value = "Not read yet"
        case .noGrant: value = "No grant"
        case .granted: value = held.tone == .warning ? "Expired" : held.text.replacingOccurrences(of: "Grant · ", with: "").uppercasedFirst
        }
        var blocks: [PageBlock] = [.facts([PageFact(label: "Grant", value: value)] + grantFacts(task, context: context))]
        blocks.append(rows.isEmpty ? .empty("The task declared no zones.") : .rows(rows))
        if task.zones.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(task.zones.leftOut, context)) more zones not listed here"))
        }
        return PageSection(id: "grant", title: "Grant and zones", blocks: blocks)
    }

    /// '3h 12m left', or 'expired'.
    static func left(_ end: Date, context: StudioContext) -> String {
        StudioPresenter.left(until: end, now: context.now) ?? "expired"
    }

    /// The files the task touched; each opens that file's history (CC-33).
    static func files(_ task: PageView.TaskPage, board: BoardName, context: StudioContext) -> PageSection {
        let rows = task.files.rows.enumerated().map { index, file in
            let name = file.path.split(separator: "/").last.map(String.init) ?? file.path
            let status = file.status.uppercasedFirst
            return PageRow(
                id: "file-\(index)", title: name, code: [file.path], chip: Chip(text: status, tone: .neutral),
                voiceOver: "\(file.path), \(file.status). Opens its history", place: .file(board, file.path))
        }
        let total = task.files.rows.count + task.files.leftOut
        var blocks: [PageBlock] = [rows.isEmpty ? .empty("The task has touched no files yet.") : .rows(rows)]
        // CC-73: every file, a page at a time.
        blocks += window(task.files, of: .files, noun: "files", place: .task(board, task.id), context: context)
        return PageSection(id: "files", title: "Files touched", count: total == 0 ? nil : StudioPresenter.number(total, context), blocks: blocks)
    }

    /// The hand-in note by its headings, the review among them, what is different from the ask
    /// flagged, and the note whole after them (CC-51); or, while the task is under way, the
    /// agent's last reply.
    static func note(_ task: PageView.TaskPage, context: StudioContext) -> PageSection {
        guard let note = task.note else {
            return PageSection(id: "note", title: "Hand-in", blocks: [.empty("No hand-in yet.")])
        }
        let isHandIn = note.kind == .handIn
        let when = note.at.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
        let by = [note.author.map { "By \($0)" }, when].compactMap { $0 }.joined(separator: " · ")
        var blocks: [PageBlock] = []
        if !isHandIn {
            blocks.append(.text("No hand-in yet: this is the agent's last reply."))
        }
        if !by.isEmpty { blocks.append(.more(by)) }
        for part in note.parts {
            blocks.append(.subheading(heading(part.part)))
            blocks.append(
                .rows(
                    part.items.rows.enumerated().map { index, item in
                        var row = PageRow(id: "\(part.part.rawValue)-\(index)", title: item, voiceOver: item)
                        // CC-51: the console flags what is different from the ask.
                        if part.part == .different { row.titleTone = .warning }
                        return row
                    }))
            if part.items.leftOut > 0 {
                blocks.append(.more("\(StudioPresenter.number(part.items.leftOut, context)) more not listed here"))
            }
        }
        if let text = note.text {
            // CC-51: a note read by its headings keeps its whole text, after its parts.
            if !note.parts.isEmpty { blocks.append(.subheading("The full note")) }
            blocks.append(.text(text))
        }
        if note.parts.isEmpty, note.text == nil { blocks.append(.empty("The note is empty.")) }
        return PageSection(id: "note", title: isHandIn ? "Hand-in" : "Last reply", blocks: blocks)
    }

    /// A hand-in note's heading, as the note writes it.
    public static func heading(_ part: PageView.NotePart.Part) -> String {
        switch part {
        case .done: "Done"
        case .beyond: "Beyond the ask"
        case .different: "Different from the ask"
        case .verification: "Verification"
        case .review: "Review against the ask"
        case .danger: "Merge danger"
        }
    }

    /// The task's pull requests, whether GitHub confirmed each, and why the closing gate
    /// refused a merge (CC-35); with none, the console's words. CC-51: in review, the console's
    /// next step on them first; and where the task left main, before the gate's refusal. CC-73:
    /// each that is a pull request of the board's repository on github.com opens there.
    static func pullRequests(_ task: PageView.TaskPage, board: BoardName, context: StudioContext) -> PageSection {
        var rows = task.prs.rows.map { pr in
            let state = pr.state.rawValue.uppercasedFirst
            let tone: PageTone = pr.state == .merged ? .success : pr.state == .open ? .primary : .neutral
            let lines = [unverified(pr)].compactMap { $0 }
            return PageRow(
                id: "pr-\(pr.number)", eyebrow: "#\(pr.number)", title: pr.title, lines: lines, chip: Chip(text: state, tone: tone),
                voiceOver: (["Pull request \(pr.number), \(pr.title), \(state)"] + lines).joined(separator: ", "),
                links: pullRequestLink(pr, of: task, board: board))
        }
        let step = reviewStep(task, context: context)
        let left = leftMain(task)
        let attention = attention(task)
        if left == nil, let attention { rows.append(attention) }
        let total = task.prs.rows.count + task.prs.leftOut
        var blocks: [PageBlock] = rows.isEmpty ? [] : [.rows(rows)]
        if task.prs.rows.isEmpty {
            blocks.insert(.empty(step ?? "No pull request linked to \(task.id)."), at: 0)
        } else if let step {
            blocks.insert(.text(step), at: 0)
        }
        if let left {
            blocks.append(.more(left))
            if let attention { blocks.append(.rows([attention])) }
        }
        return PageSection(id: "prs", title: "Pull requests", count: total == 0 ? nil : StudioPresenter.number(total, context), blocks: blocks)
    }

    /// The newest events first: the newest page, and the older pages asked for since.
    static func history(_ task: PageView.TaskPage, board: BoardName, context: StudioContext) -> PageSection {
        let rows = task.history.rows.enumerated().map { index, line in
            let when = line.at.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
            let by = [line.by, when].compactMap { $0 }.joined(separator: " · ")
            let lines = [line.note, by.isEmpty ? nil : by].compactMap { $0 }
            return PageRow(id: "event-\(index)", title: line.head, lines: lines, voiceOver: ([line.head] + lines).joined(separator: ", "))
        }
        // CC-73: over them, once the page paged back past its newest events, that they are not listed.
        var blocks = newerEvents(task, board: board)
        blocks.append(rows.isEmpty ? .empty("Nothing has happened to the task yet.") : .rows(rows))
        blocks += earlierEvents(task, board: board, shown: rows.count, context: context)
        return PageSection(id: "history", title: "History", blocks: blocks)
    }

    // MARK: The board's access requests

    static func requestSections(
        _ requests: PageView.Rows<PageView.Request>, board: BoardName, context: StudioContext, decisions: BoardDecisions? = nil,
        signedIn: SignedInPerson? = nil
    ) -> [PageSection] {
        let pending = requests.rows.filter { $0.state == .pending }
        let decided = requests.rows.filter { $0.state != .pending }
        // CC-72: the board's every request, a page at a time, those waiting on a decision first:
        // each part counts all of its own, and a page past them shows the decided alone.
        let waiting = requests.pending ?? pending.count
        let total = requests.rows.count + requests.leftOut
        var sections: [PageSection] = []
        if !requests.rows.isEmpty, !pending.isEmpty || waiting == 0 {
            var blocks: [PageBlock] = []
            let decider = decider(board, signedIn: signedIn)
            // The board refused a decision from the paired Mac: its words, whole, over the
            // requests, and how to decide them instead, signed in as the zone's owner (CC-37).
            if let refusal = decisions?.refusal, !pending.isEmpty, decider == .pairedMac {
                blocks.append(.text("\(board) refused a decision sent from this Mac, in its words: \(refusal)"))
                blocks.append(.text(signInWords(board, signedIn: signedIn)))
            }
            blocks.append(
                pending.isEmpty
                    ? .empty("No request waits on a decision.")
                    : .rows(pending.map { request($0, board: board, context: context, decisions: decisions, signedIn: signedIn) }))
            sections.append(
                PageSection(
                    id: "pending", title: "Waiting on a decision", count: StudioPresenter.number(waiting, context),
                    blocks: blocks))
        }
        if !decided.isEmpty {
            sections.append(
                PageSection(
                    id: "decided", title: "Decided", count: StudioPresenter.number(max(total - waiting, decided.count), context),
                    blocks: [.rows(decided.map { request($0, board: board, context: context) })]))
        }
        // CC-72: Previous and Next under the last part shown, while one page does not hold every request.
        if let pager = ListPager.of(
            total: total, from: requests.from ?? 0, shown: requests.rows.count, size: requestRows, noun: "requests",
            list: "Access requests", context: context, turn: { .list(.requests(board), page: $0) }),
            let last = sections.popLast()
        {
            sections.append(
                PageSection(id: last.id, title: last.title, count: last.count, chip: last.chip, blocks: last.blocks + [.listPager(pager)]))
        }
        return sections
    }

    /// CC-72: the rows of a page of the access requests, as the core pages them
    /// (core/PROTOCOL.md, page.view).
    public static let requestRows = 60

    /// A request: who asked, for which task and zone, why, and its state. Pressed, the task's
    /// page opens. A pending one carries Approve and Deny, each opening the confirmation sheet,
    /// while the app can decide: `decisions` holds what the board said of this Mac's decisions,
    /// the core running, and either the person signed in belongs to the board's organization,
    /// who decides as themself (CC-37), or the board has not refused the paired Mac's. Where
    /// the app cannot, the page says why: nothing opens the console for it (CC-41).
    static func request(
        _ request: PageView.Request, board: BoardName, context: StudioContext, decisions: BoardDecisions? = nil,
        signedIn: SignedInPerson? = nil
    ) -> PageRow {
        let zone = request.zoneName ?? request.zoneId
        let mode = request.mode == .write ? "write" : "read"
        let title = "\(request.taskId) asks to \(mode) in \(zone)"
        let when = request.createdAt.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
        var lines = [request.taskTitle, "Reason: \(request.reason)"].compactMap { $0 }
        if !request.alternative.isEmpty { lines.append("Otherwise: \(request.alternative)") }
        lines.append([request.requestedBy, when].compactMap { $0 }.joined(separator: " · "))
        let decided = [request.decidedBy, request.decidedAt.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }]
            .compactMap { $0 }.joined(separator: " · ")
        let state: Chip
        switch request.state {
        case .pending: state = Chip(text: "Pending", tone: .warning)
        case .approved: state = Chip(text: "Approved", tone: .success)
        case .denied: state = Chip(text: "Denied", tone: .danger)
        }
        if request.state != .pending, !decided.isEmpty { lines.append("\(state.text) by \(decided)") }
        let decider = decider(board, signedIn: signedIn)
        let here =
            request.state == .pending && decisions != nil && (decider != .pairedMac || decisions?.refusal == nil)
        return PageRow(
            id: request.id, eyebrow: request.id, title: title, lines: lines, chip: state,
            voiceOver: "\(request.id), \(state.text): \(title). " + lines.joined(separator: ". ") + ". Opens \(request.taskId)",
            place: .task(board, request.taskId),
            decisions: here ? decisionButtons(request, board: board, decider: decider) : [])
    }

    /// Approve and Deny on a pending request: each proposes its one decision, which the
    /// confirmation sheet shows and sends only once the person confirmed it. `decider`: the
    /// paired Mac, or the person signed in (CC-37).
    static func decisionButtons(
        _ request: PageView.Request, board: BoardName, decider: ProposedWrite.Decider = .pairedMac
    ) -> [DecisionButton] {
        let proposed = ProposedWrite.Request(request)
        let who = decider.email.map { " as \($0)" } ?? ""
        return [BoardWrite.Decision.approved, .denied].map { decision in
            let text = decision == .approved ? "Approve" : "Deny"
            return DecisionButton(
                text: text,
                voiceOver: "\(text) \(request.id)\(who). Opens a sheet to confirm it with \(WriteSheetPresenter.confirmation) first",
                write: ProposedWrite(board: board, request: proposed, decision: decision, decider: decider))
        }
    }

    // MARK: Deciding as the signed-in person (CC-37)

    /// Who decides on `board`: the person signed in, when they belong to its organization;
    /// otherwise the paired Mac.
    public static func decider(_ board: BoardName, signedIn: SignedInPerson?) -> ProposedWrite.Decider {
        guard let person = signedIn, person.belongs(to: board) else { return .pairedMac }
        return .person(email: person.email, ownsOrganization: person.ownsOrganization(of: board))
    }

    /// What the page says under the board's refusal of the paired Mac: decide signed in as the
    /// zone's owner, from CC's menu.
    public static func signInWords(_ board: BoardName, signedIn: SignedInPerson?) -> String {
        if let person = signedIn {
            return "You are signed in as \(person.email), who is not a member of \(board.tenant) as of that sign-in, "
                + "so CC cannot decide these as you. Sign in again from \(AccountPresenter.menuSignedIn(person.email)) in CC's menu if that changed."
        }
        return "To decide these, sign in as the zone's owner: \(AccountPresenter.menuSignIn) in CC's menu. "
            + "CC then decides as you, with your own session, each decision behind \(WriteSheetPresenter.confirmation)."
    }

    // MARK: The zone map

    // What is live on each zone, and its owner: PagePresenterOwners.swift (CC-34).

    // MARK: The plans

    static func planListSections(_ plans: PageView.Rows<PageView.PlanRow>, board: BoardName, context: StudioContext) -> [PageSection] {
        guard !plans.rows.isEmpty else { return [] }
        let rows = plans.rows.map { plan in
            let chip = planChips(plan.state, outcome: plan.outcome)[0]
            let progress = progress(plan.counts, context: context)
            let lines = [plan.currentPhase, progress].compactMap { $0 }
            return PageRow(
                id: plan.id, eyebrow: plan.id, title: plan.title, lines: lines, chip: chip,
                voiceOver: "\(plan.id), \(plan.title), \(chip.text). " + lines.joined(separator: ". "), place: .plan(board, plan.id))
        }
        var blocks: [PageBlock] = [.rows(rows)]
        // CC-72: every plan, a page at a time.
        if let pager = ListPager.of(
            total: plans.rows.count + plans.leftOut, from: plans.from ?? 0, shown: plans.rows.count, size: planRows, noun: "plans",
            list: "Plans", context: context, turn: { .list(.plans(board), page: $0) })
        {
            blocks.append(.listPager(pager))
        }
        return [PageSection(id: "plans", title: "Plans", count: StudioPresenter.number(plans.rows.count + plans.leftOut, context), blocks: blocks)]
    }

    /// CC-72: the rows of a page of the plans, as the core pages them (core/PROTOCOL.md, page.view).
    public static let planRows = 50

    /// '5 of 12 items proved · 2 In Progress · 1 In Review'.
    static func progress(_ counts: BoardView.PlanCounts, context: StudioContext) -> String {
        var parts = ["\(StudioPresenter.number(counts.proved, context)) of \(StudioPresenter.number(counts.items, context)) items proved"]
        if counts.inProgress > 0 { parts.append("\(StudioPresenter.number(counts.inProgress, context)) In Progress") }
        if counts.inReview > 0 { parts.append("\(StudioPresenter.number(counts.inReview, context)) In Review") }
        return parts.joined(separator: " · ")
    }

    // MARK: A plan

    /// A plan's parts in the console's order (CC-30): its details, its goal, what it leaves
    /// for later and a closed plan's summary; what waits on a person, the tasks on hold and
    /// the proposals; each phase with its items and their tasks, its exit criteria and what
    /// it leaves for later; the unplanned work; the decided proposals; and its changes, newest
    /// first. Every row that names a task opens that task's page.
    static func planSections(_ plan: PageView.Plan, board: BoardName, context: StudioContext) -> [PageSection] {
        var sections = [planDetails(plan, context: context)]
        if let goal = plan.goal {
            sections.append(PageSection(id: "goal", title: "Goal", blocks: [.text(goal)]))
        }
        if !plan.notYet.rows.isEmpty {
            sections.append(
                notYet(
                    plan.notYet, id: "not-yet", title: "Not in this plan", spoken: "Not in this plan", context: context))
        }
        if plan.state == .closed {
            sections.append(
                PageSection(
                    id: "summary", title: "Closing summary",
                    blocks: [plan.summary.map(PageBlock.text) ?? .empty("No summary was written as the plan closed.")]))
        }
        // What waits on a person first: the holds, then the proposals. An active plan says
        // when none waits; a draft or a closed plan shows them only when some do.
        if plan.state == .active || !plan.holds.rows.isEmpty || plan.holds.leftOut > 0 {
            sections.append(holds(plan.holds, board: board, context: context))
        }
        if plan.state == .active || !plan.proposals.rows.isEmpty || plan.proposals.leftOut > 0 {
            sections.append(proposals(plan.proposals, board: board, context: context))
        }
        if plan.phases.rows.isEmpty {
            sections.append(PageSection(id: "phases", title: "Phases", blocks: [.empty("The plan has no phases yet.")]))
        }
        for phase in plan.phases.rows {
            sections.append(self.phase(phase, plan: plan, board: board, context: context))
        }
        // CC-72: every phase and item, a page at a time, Previous and Next after the page's phases.
        if let pages = plan.itemPages {
            sections.append(
                PageSection(id: "item-pages", title: "Items on other pages", blocks: [.listPager(itemPager(pages, plan: plan, board: board, context: context))]))
        } else if plan.phases.leftOut > 0 {
            sections.append(
                PageSection(
                    id: "phases-more", title: "More phases",
                    blocks: [.more("\(StudioPresenter.number(plan.phases.leftOut, context)) more phases not listed here")]))
        }
        sections.append(unplanned(plan.unplanned, board: board, context: context))
        if !plan.decided.rows.isEmpty {
            sections.append(decided(plan.decided, context: context))
        }
        sections.append(changes(plan.revisions, board: board, context: context))
        return sections
    }

    /// The plan's details, under the console's line for a draft: who owns it, its revision,
    /// its items and where the work is.
    static func planDetails(_ plan: PageView.Plan, context: StudioContext) -> PageSection {
        var facts: [PageFact] = []
        if let owner = plan.owner { facts.append(PageFact(label: "Owner", value: owner)) }
        if let rev = plan.rev {
            facts.append(PageFact(label: "Revision", value: "r\(rev)", voiceOver: "Revision: \(rev)"))
        }
        facts.append(PageFact(label: "Items", value: progress(plan.counts, context: context)))
        if let current = plan.phases.rows.first(where: { $0.key == plan.currentPhase }) {
            facts.append(PageFact(label: "Current phase", value: current.heading))
        }
        var blocks: [PageBlock] = []
        if plan.state == .draft {
            blocks.append(
                .text(
                    "This plan is a draft: an agent made it, and a draft changes nothing until a person activates it. "
                        + "Activating it also confirms the work it already puts on its items, as this page shows them."))
        }
        blocks.append(.facts(facts))
        return PageSection(id: "details", title: "Details", blocks: blocks)
    }

    /// 'Phases enforced', beside the plan's state, as the console says it: a task waits until
    /// the phases before it are complete. A plan that only advises says nothing of it.
    static func stageGate(_ gate: PageView.StageGate) -> Chip? {
        guard gate == .enforce else { return nil }
        return Chip(
            text: "Phases enforced", tone: .neutral,
            voiceOver: "Phases enforced: a task waits until the phases before it are complete")
    }

    /// What a plan or a phase leaves for later, a line each.
    static func notYet(_ lines: PageView.Rows<String>, id: String, title: String, spoken: String, context: StudioContext) -> PageSection {
        var blocks: [PageBlock] = [
            .rows(lines.rows.enumerated().map { index, line in PageRow(id: "\(id)-\(index)", title: line, voiceOver: "\(spoken): \(line)") })
        ]
        if lines.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(lines.leftOut, context)) more not listed here"))
        }
        return PageSection(id: id, title: title, blocks: blocks)
    }

    /// The tasks on hold, each with why: pressed, the task's page opens.
    static func holds(_ holds: PageView.Rows<PageView.Hold>, board: BoardName, context: StudioContext) -> PageSection {
        let rows = holds.rows.map { task in
            PageRow(
                id: "hold-\(task.taskId)", eyebrow: task.taskId, title: task.title, lines: [task.hold],
                chip: Chip(text: task.state, tone: tone(ofTask: task.state)),
                voiceOver: "\(task.taskId), \(task.title), \(task.state). On hold: \(task.hold)", place: .task(board, task.taskId))
        }
        var blocks: [PageBlock] = []
        if rows.isEmpty {
            blocks.append(.empty("No task is on hold."))
        } else {
            blocks.append(.text("Start and renew refuse these until a person settles them."))
            blocks.append(.rows(rows))
        }
        if holds.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(holds.leftOut, context)) more not listed here"))
        }
        let total = holds.rows.count + holds.leftOut
        return PageSection(id: "holds", title: "On hold", count: total == 0 ? nil : StudioPresenter.number(total, context), blocks: blocks)
    }

    /// A proposal's kind, as the console words it.
    static func proposalKind(_ kind: PageView.Proposal.Kind) -> String {
        switch kind {
        case .different: "Done differently"
        case .beyond: "Done beyond the ask"
        case .note: "Note"
        }
    }

    /// Text as its lines, list markers dropped: how the console shows a proposal.
    static func listLines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { raw in
            var line = Substring(raw).drop { $0 == " " || $0 == "\t" }
            for marker in ["- ", "* ", "• ", "[ ] ", "[x] ", "[X] "] where line.hasPrefix(marker) {
                line = line.dropFirst(marker.count)
                break
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    /// Lines read as sentences: each ends in a full stop unless it already ends in one.
    static func sentences(_ lines: [String]) -> String {
        lines.map { line in [".", "!", "?", ":"].contains { line.hasSuffix($0) } ? line : line + "." }.joined(separator: " ")
    }

    /// The open proposals from finished work, newest first: what each task's hand-in said it
    /// did differently or beyond the ask. Pressed, a proposal's task opens.
    static func proposals(_ proposals: PageView.Rows<PageView.Proposal>, board: BoardName, context: StudioContext) -> PageSection {
        let rows = proposals.rows.map { proposal in
            let kind = proposalKind(proposal.kind)
            let from = proposal.taskId.map { task in proposal.itemRef.map { "\(task) on \($0)" } ?? task } ?? proposal.author
            let lines = listLines(proposal.text)
            let eyebrow = ["#\(proposal.n)", from].compactMap { $0 }.joined(separator: " · ")
            let spoken =
                "Proposal \(proposal.n), \(kind.lowercasedFirst)" + (from.map { ", from \($0)" } ?? "") + ": "
                + sentences(lines) + (proposal.taskId.map { " Opens \($0)" } ?? "")
            return PageRow(
                id: "proposal-\(proposal.n)", eyebrow: eyebrow, title: kind, lines: lines, voiceOver: spoken,
                place: proposal.taskId.map { .task(board, $0) })
        }
        var blocks: [PageBlock] = [rows.isEmpty ? .empty("No proposal waits on a person.") : .rows(rows)]
        if proposals.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(proposals.leftOut, context)) more not listed here"))
        }
        let total = proposals.rows.count + proposals.leftOut
        return PageSection(
            id: "proposals", title: "Proposals from finished work", count: total == 0 ? nil : StudioPresenter.number(total, context),
            blocks: blocks)
    }

    /// A phase: its goal, its items and their tasks, its exit criteria with who checked each,
    /// and what it leaves for later.
    static func phase(_ phase: PageView.Phase, plan: PageView.Plan, board: BoardName, context: StudioContext) -> PageSection {
        var blocks: [PageBlock] = []
        if let goal = phase.goal { blocks.append(.text(goal)) }
        // CC-72: a phase that goes on from the page before says how many of its items come before.
        let earlier = min(phase.items.from ?? 0, phase.items.leftOut)
        if earlier > 0 {
            blocks.append(.more("\(StudioPresenter.number(earlier, context)) earlier \(earlier == 1 ? "item" : "items") of this phase \(earlier == 1 ? "comes" : "come") before this page"))
        }
        var rows: [PageRow] = []
        for item in phase.items.rows {
            rows.append(self.item(item, phase: phase.key))
            rows += item.tasks.rows.map { itemTask($0, board: board, item: item.key) }
            if item.tasks.leftOut > 0 {
                let more = StudioPresenter.number(item.tasks.leftOut, context)
                rows.append(
                    PageRow(
                        id: "\(phase.key)-\(item.key)-more", title: "\(more) earlier tasks", isIndented: true,
                        voiceOver: "\(more) earlier tasks not listed here"))
            }
        }
        blocks.append(rows.isEmpty ? .empty("No items in this phase yet.") : .rows(rows))
        // CC-72: and how many come after.
        let later = phase.items.leftOut - earlier
        if later > 0 {
            blocks.append(.more("\(StudioPresenter.number(later, context)) more \(later == 1 ? "item" : "items") of this phase \(later == 1 ? "comes" : "come") after this page"))
        }
        blocks += exitCriteria(phase, context: context)
        if !phase.notYet.rows.isEmpty || phase.notYet.leftOut > 0 {
            blocks.append(.subheading("Not in this phase"))
            let lines = notYet(phase.notYet, id: "\(phase.key)-later", title: "", spoken: "Not in this phase", context: context)
            blocks += lines.blocks
        }
        let chip: Chip? =
            phase.key == plan.currentPhase
            ? Chip(text: "Current", tone: .primary, voiceOver: "the current phase")
            : phase.complete ? Chip(text: "Complete", tone: .success, voiceOver: "complete") : nil
        return PageSection(
            id: "phase-\(phase.key)", title: phase.heading,
            count: StudioPresenter.number(phase.items.rows.count + phase.items.leftOut, context), chip: chip, blocks: blocks)
    }

    /// A phase's exit criteria, each with the person who checked it and when, or not yet.
    static func exitCriteria(_ phase: PageView.Phase, context: StudioContext) -> [PageBlock] {
        let total = phase.exit.rows.count + phase.exit.leftOut
        var blocks: [PageBlock] = [.subheading("Exit criteria")]
        guard total > 0 else {
            blocks.append(.empty("No exit criteria: the phase is complete once its items are proved."))
            return blocks
        }
        let rows = phase.exit.rows.enumerated().map { index, criterion in
            let check = criterion.checkedBy.map { by in
                ["Checked by \(by)", criterion.checkedAt.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }]
                    .compactMap { $0 }.joined(separator: " · ")
            }
            return PageRow(
                id: "\(phase.key)-exit-\(index)", title: criterion.text, lines: [check ?? "Not checked yet"],
                mark: criterion.checkedBy == nil ? .open : .checked,
                voiceOver: "Exit criterion \(index + 1) of \(total), \(check?.lowercasedFirst ?? "not checked yet"): \(criterion.text)")
        }
        blocks.append(.rows(rows))
        if phase.exit.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(phase.exit.leftOut, context)) more exit criteria not listed here"))
        }
        return blocks
    }

    /// The tasks in the plan that no item names: work the plan did not foresee.
    static func unplanned(_ tasks: PageView.Rows<PageView.PlanTask>, board: BoardName, context: StudioContext) -> PageSection {
        let total = tasks.rows.count + tasks.leftOut
        guard total > 0 else {
            return PageSection(id: "unplanned", title: "Unplanned work", blocks: [.empty("No unplanned work: every task in the plan is on an item.")])
        }
        var blocks: [PageBlock] = [.text("In the plan, on no item: work the plan did not foresee.")]
        blocks.append(
            .rows(
                tasks.rows.map { task in
                    PageRow(
                        id: "unplanned-\(task.taskId)", eyebrow: task.taskId, title: task.title,
                        chip: Chip(text: task.state, tone: tone(ofTask: task.state)),
                        voiceOver: "\(task.taskId), \(task.title), \(task.state)", place: .task(board, task.taskId))
                }))
        if tasks.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(tasks.leftOut, context)) more not listed here"))
        }
        return PageSection(id: "unplanned", title: "Unplanned work", count: StudioPresenter.number(total, context), blocks: blocks)
    }

    /// The decided proposals, newest first: who decided each, why, and the revision it became.
    static func decided(_ decided: PageView.Rows<PageView.DecidedProposal>, context: StudioContext) -> PageSection {
        let rows = decided.rows.map { proposal in
            let state = proposal.state == .accepted ? "Accepted" : "Rejected"
            let title = proposal.decidedBy.map { "\(state) by \($0)" } ?? state
            let lines = [proposal.reason, proposal.rev.map { "Became r\($0)" }].compactMap { $0 }
            return PageRow(
                id: "decided-\(proposal.n)", eyebrow: "#\(proposal.n)", title: title, lines: lines,
                voiceOver: "Proposal \(proposal.n), \(title.lowercasedFirst)." + (lines.isEmpty ? "" : " " + sentences(lines)))
        }
        var blocks: [PageBlock] = [.rows(rows)]
        if decided.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(decided.leftOut, context)) more not listed here"))
        }
        return PageSection(
            id: "decided", title: "Decided proposals", count: StudioPresenter.number(decided.rows.count + decided.leftOut, context),
            blocks: blocks)
    }

    /// What a change did to a task, as the console words it.
    static func consequence(_ consequence: PageView.Impact.Consequence) -> String {
        switch consequence {
        case .cancel: "Cancel it"
        case .unplanned: "Keep it, as unplanned work"
        case .move: "Move it to another item"
        case .rebind: "Keep it, against the new text"
        case .stale: "Keep it on the old text — stale, not proof of the new one"
        case .confirm: "It already satisfies the new text"
        case .followUp: "File a task for the difference"
        case .deferred: "Decide later (start and renew wait)"
        }
    }

    /// Every revision, newest first: who made it, when and why, and under it what it did to
    /// each task it touched, each opening that task's page.
    static func changes(_ revisions: PageView.Rows<PageView.Revision>, board: BoardName, context: StudioContext) -> PageSection {
        var rows: [PageRow] = []
        for revision in revisions.rows {
            let when = revision.at.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
            let by = [revision.author, when].compactMap { $0 }.joined(separator: " · ")
            var lines = [by.isEmpty ? nil : by, revision.note].compactMap { $0 }
            let untouched = revision.rev > 1 && revision.impact.rows.isEmpty && revision.impact.leftOut == 0
            if untouched { lines.append("No task was touched.") }
            let spoken = [revision.author.map { "by \($0)" }, when].compactMap { $0 }.joined(separator: ", ")
            let head = "Revision \(revision.rev)" + (spoken.isEmpty ? "" : ", \(spoken)")
            let rest = Array(lines.dropFirst(by.isEmpty ? 0 : 1))
            rows.append(
                PageRow(
                    id: "rev-\(revision.rev)", title: "r\(revision.rev)", lines: lines,
                    voiceOver: rest.isEmpty ? head : "\(head). " + sentences(rest)))
            for (index, entry) in revision.impact.rows.enumerated() {
                let done = consequence(entry.consequence)
                var said = ["Item \(entry.why.rawValue)"]
                if let to = entry.moveTo { said.append("To #\(to)") }
                if let filed = entry.followUp { said.append("\(filed) filed") }
                rows.append(
                    PageRow(
                        id: "rev-\(revision.rev)-\(index)-\(entry.taskId)", eyebrow: entry.taskId, title: done, lines: said, isIndented: true,
                        voiceOver: "\(entry.taskId): \(done.lowercasedFirst). " + said.joined(separator: ". ") + ". Opens \(entry.taskId)",
                        place: .task(board, entry.taskId)))
            }
            if revision.impact.leftOut > 0 {
                let more = StudioPresenter.number(revision.impact.leftOut, context)
                rows.append(
                    PageRow(
                        id: "rev-\(revision.rev)-more", title: "\(more) more tasks touched", isIndented: true,
                        voiceOver: "\(more) more tasks touched, not listed here"))
            }
        }
        var blocks: [PageBlock] = [rows.isEmpty ? .empty("The board sent no revisions of this plan.") : .rows(rows)]
        if revisions.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(revisions.leftOut, context)) older revisions not listed here"))
        }
        let total = revisions.rows.count + revisions.leftOut
        return PageSection(id: "changes", title: "Changes", count: total == 0 ? nil : StudioPresenter.number(total, context), blocks: blocks)
    }

    /// An item of a plan: its reference, its text, its state and, once work is under way,
    /// why, as the console shows it.
    static func item(_ item: PageView.Item, phase: String) -> PageRow {
        let state = itemState(item.state)
        // The board's reference names the plan, 'P-1#5'; a bare key reads '#5'.
        let ref = item.ref.map { $0.contains("#") ? $0 : "#\($0)" } ?? "#\(item.key)"
        let spoken = ref.hasPrefix("#") ? String(ref.dropFirst()) : ref
        let why = item.state == .unfiled || item.state == .open ? nil : item.why
        return PageRow(
            id: "\(phase)-\(item.key)", eyebrow: ref, title: item.text, lines: why.map { [$0] } ?? [], chip: state,
            voiceOver: "Item \(spoken), \(state.text): \(item.text)" + (why.map { ". \($0)" } ?? ""))
    }

    /// A task filed on an item: pressed, its page opens. One bound to an earlier text of the
    /// item, or put on it without a person's confirmation, says so.
    static func itemTask(_ task: PageView.ItemTask, board: BoardName, item: String) -> PageRow {
        let binding: String? = task.current ? nil : task.unbound ? "Not confirmed by a person" : "Bound to an earlier text"
        return PageRow(
            id: "\(item)-\(task.taskId)", eyebrow: task.taskId, title: task.title, lines: binding.map { [$0] } ?? [],
            chip: Chip(text: task.state, tone: tone(ofTask: task.state)), isIndented: true,
            voiceOver: "\(task.taskId), \(task.title), \(task.state)" + (binding.map { ", \($0.lowercasedFirst)" } ?? ""),
            place: .task(board, task.taskId))
    }

    /// An item's state, as the board words it.
    static func itemState(_ state: PageView.ItemState) -> Chip {
        switch state {
        case .unfiled: Chip(text: "Unfiled", tone: .neutral)
        case .open: Chip(text: "Open", tone: .neutral)
        case .inProgress: Chip(text: "In Progress", tone: .primary)
        case .inReview: Chip(text: "In Review", tone: .info)
        case .stale: Chip(text: "Stale", tone: .warning)
        case .declared: Chip(text: "Declared", tone: .info)
        case .proved: Chip(text: "Proved", tone: .success)
        }
    }
}

extension String {
    /// The string with its first letter in lower case: 'Checked by…' inside a sentence.
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }

    /// The string with its first letter in upper case: 'Added', from the board's 'added'.
    var uppercasedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
