import CCBoardView
import Foundation

// The zone map with what is live on each zone and who answers for it, the owners' page, and
// the board's settings (CC-34), in the console's order and words: pow/commitcycle
// apps/dashboard/src/views/Zones.vue, Owners.vue, settings/SettingsAccess.vue and
// settings/SettingsGates.vue, with the owners' sentences of lib/zone-owners.ts. Read-only:
// a row that names a task opens its page, a zone the zone map and an owner the owners'
// page, all inside the app, and nothing here writes. Who is a member is changed on the board's
// Members page, under its Settings here (CC-75), and the pages link nowhere else.
extension PagePresenter {
    // MARK: - The zone map

    /// One part a zone, the riskiest first and then by name, as the console's table sorts
    /// them; above them, once, who cannot answer for their zones, or why the board could
    /// not say.
    static func zoneSections(_ zones: PageView.Rows<PageView.Zone>, read: PageView.Snapshot, board: BoardName, context: StudioContext) -> [PageSection] {
        guard !zones.rows.isEmpty else { return [] }
        var sections: [PageSection] = []
        if let line = whoAnswers(zones.rows, owners: read.zoneOwners) {
            sections.append(PageSection(id: "who-answers", title: "Who answers", blocks: [.text(line)]))
        }
        let tasksRead = read.tasksRead ?? false
        let ordered = zones.rows.sorted { a, b in
            a.risk == b.risk ? a.name.localizedStandardCompare(b.name) == .orderedAscending : rank(a.risk) > rank(b.risk)
        }
        sections += ordered.map { zoneSection($0, board: board, owners: read.zoneOwners, tasksRead: tasksRead, context: context) }
        // CC-72: every zone of the map, a page at a time, the riskiest first, as the core orders them.
        if let pager = ListPager.of(
            total: zones.rows.count + zones.leftOut, from: zones.from ?? 0, shown: zones.rows.count, size: zoneRows, noun: "zones",
            list: "Zone map", context: context, turn: { .list(.zones(board), page: $0) })
        {
            sections.append(PageSection(id: "zone-pages", title: "Zones on other pages", blocks: [.listPager(pager)]))
        }
        return sections
    }

    /// A zone: its rule, what is live on it now, its owner and whether they can answer, its
    /// paths, and the tasks that declared it, those with access open first.
    static func zoneSection(
        _ zone: PageView.Zone, board: BoardName, owners: PageView.ZoneOwners?, tasksRead: Bool, context: StudioContext
    ) -> PageSection {
        let risk = zone.risk.rawValue.uppercasedFirst
        let name = ownerName(zone.owner)
        let tag = owners?.determined == true && zone.resolution != .member ? OwnerWords.tag(zone.resolution) : nil
        let owner = tag.map { "\(name) · \($0)" } ?? name
        let policy = "\(zone.defaultPolicy.rawValue.uppercasedFirst) — \(OwnerWords.policyMeans(zone.defaultPolicy))"
        var facts = [
            PageFact(label: "Zone", value: zone.id),
            PageFact(label: "Policy", value: policy),
            PageFact(label: "Now", value: live(zone, owner: name, tasksRead: tasksRead, context: context)),
            PageFact(label: "Owner", value: owner, place: .owners(board), voiceOver: "Owner: \(owner.replacingOccurrences(of: " · ", with: ", ")). Opens the owners"),
            PageFact(label: "Address", value: zone.owner.isEmpty ? "Nobody answers for this zone" : zone.owner),
            PageFact(label: "Answers for", value: answersFor(zone, tasksRead: tasksRead, context: context)),
        ]
        if let membership = membership(zone, owners: owners, context: context) {
            facts.append(PageFact(label: "Membership", value: membership))
        }
        var blocks: [PageBlock] = [.facts(facts), .subheading("Paths")]
        if zone.paths.rows.isEmpty {
            blocks.append(.empty("No paths. A zone that matches nothing protects nothing — the gate has nothing to compare a diff against."))
        } else {
            let total = zone.paths.rows.count + zone.paths.leftOut
            var code = zone.paths.rows
            if zone.paths.leftOut > 0 { code.append("+ \(StudioPresenter.number(zone.paths.leftOut, context)) more paths") }
            let count = "\(StudioPresenter.number(total, context)) \(total == 1 ? "path" : "paths")"
            blocks.append(
                .rows([PageRow(id: "paths", title: count, code: code, voiceOver: "\(count): " + code.joined(separator: ", "))]))
        }
        blocks.append(.subheading("Tasks that declared it"))
        blocks += declared(zone, board: board, tasksRead: tasksRead, context: context)
        return PageSection(
            id: "zone-\(zone.id)", title: zone.name, chip: Chip(text: "\(risk) risk", tone: riskTone(zone.risk), voiceOver: "\(risk) risk"),
            blocks: blocks)
    }

    /// The tasks that declared a zone, each opening its page; or why there are none.
    static func declared(_ zone: PageView.Zone, board: BoardName, tasksRead: Bool, context: StudioContext) -> [PageBlock] {
        guard tasksRead else { return [.empty("Which tasks declared it shows once CC has read the board's tasks.")] }
        guard !zone.declared.rows.isEmpty else {
            return [
                .empty(
                    "No task has declared this zone. Nothing on the board has asked to touch it. A zone with no declarations is not unused — it is a fence nobody has walked into."
                )
            ]
        }
        let rows = zone.declared.rows.map { task in
            let line = "\(task.mode.rawValue) · \(task.state)"
            let chip: Chip? =
                task.granted
                ? Chip(text: "Access open", tone: .warning) : task.waiting ? Chip(text: "Waiting", tone: .info) : nil
            let live = task.granted ? " Write access open." : task.waiting ? " Waiting on the owner." : ""
            return PageRow(
                id: task.taskId, eyebrow: task.taskId, title: task.title, lines: [line], chip: chip,
                voiceOver: "\(task.taskId), \(task.title). \(task.mode.rawValue.uppercasedFirst), \(task.state).\(live)",
                place: .task(board, task.taskId))
        }
        var blocks: [PageBlock] = [.rows(rows)]
        if zone.declared.leftOut > 0 {
            let more = zone.declared.leftOut
            blocks.append(.more("\(StudioPresenter.number(more, context)) more \(more == 1 ? "task" : "tasks") declared it"))
        }
        return blocks
    }

    /// What is live on a zone now: the tasks with write access open, the requests waiting on
    /// its owner, or that it is closed.
    static func live(_ zone: PageView.Zone, owner: String, tasksRead: Bool, context: StudioContext) -> String {
        guard tasksRead else { return "Not known yet: CC has not read the board's tasks." }
        var parts: [String] = []
        if zone.open > 0 {
            parts.append("\(StudioPresenter.number(zone.open, context)) \(zone.open == 1 ? "task has" : "tasks have") write access open")
        }
        if zone.waiting > 0 { parts.append("\(StudioPresenter.number(zone.waiting, context)) waiting on \(owner)") }
        return parts.isEmpty ? "Closed — nothing has access right now" : parts.joined(separator: " · ")
    }

    /// 'Answers for 2 zones · 1 request waiting across all of them', without its first words,
    /// which are the fact's label.
    static func answersFor(_ zone: PageView.Zone, tasksRead: Bool, context: StudioContext) -> String {
        let zones = "\(StudioPresenter.number(zone.ownerZones, context)) \(zone.ownerZones == 1 ? "zone" : "zones")"
        guard tasksRead else { return zones }
        let waiting = zone.ownerWaiting
        return "\(zones) · \(StudioPresenter.number(waiting, context)) \(waiting == 1 ? "request" : "requests") waiting across all of them"
    }

    /// Whether a zone's owner can answer: the board's verdict on them, or the seats when they
    /// are a member; nil for a member when the board gave no seats.
    static func membership(_ zone: PageView.Zone, owners: PageView.ZoneOwners?, context: StudioContext) -> String? {
        switch zone.resolution {
        case .member:
            guard let seats = owners?.seats else { return nil }
            return "On the board · \(StudioPresenter.number(seats, context)) \(seats == 1 ? "seat" : "seats") in this organization"
        case .unknown:
            return owners?.reason ?? OwnerWords.note(.unknown, owner: zone.owner)
        case .stranger, .unowned:
            return OwnerWords.note(zone.resolution, owner: zone.owner)
        }
    }

    /// The line above the map, once: the zones whose requests wait on somebody who cannot
    /// answer, and those still naming cycle init's placeholder; or, when the board could not
    /// say who is a member, its reason. Nil when every owner answers.
    static func whoAnswers(_ zones: [PageView.Zone], owners: PageView.ZoneOwners?) -> String? {
        guard let owners else { return nil }
        guard owners.determined else { return owners.reason }
        let flagged = zones.filter { $0.resolution == .stranger || $0.resolution == .unowned }
        let unanswerable = flagged.filter { !OwnerWords.isPlaceholder($0.owner) }.map(\.name)
        let placeholders = flagged.filter { OwnerWords.isPlaceholder($0.owner) }.map(\.name)
        var sentences: [String] = []
        if !unanswerable.isEmpty {
            let one = unanswerable.count == 1
            sentences.append(
                "\(unanswerable.count) \(one ? "zone routes" : "zones route") approvals to somebody who cannot answer: "
                    + "\(unanswerable.joined(separator: ", ")). Nothing is blocked by it — the gate refuses and grants exactly as before — "
                    + "but a request filed against \(one ? "it" : "them") waits on nobody. Add the address on the board's Members page, "
                    + "under its Settings here, or re-own the zone in .zones/zones.yml and run cycle sync.")
        }
        if !placeholders.isEmpty {
            let one = placeholders.count == 1
            sentences.append(
                "\(placeholders.count) \(one ? "zone still names" : "zones still name") cycle init's TODO@ placeholder as owner: "
                    + "\(placeholders.joined(separator: ", ")). A request filed against \(one ? "it" : "them") is answered by an owner of "
                    + "this organization — the board takes the decision on it from nobody else. To send the next one to a person "
                    + "instead, name the owner in .zones/zones.yml and run cycle sync.")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    // MARK: - The owners

    /// One part a person who owns zones, and one for the zones nobody owns, the longest queue
    /// first; above them, once, who is not a member, or why the board could not say.
    static func ownerSections(_ owners: PageView.Rows<PageView.Owner>, read: PageView.Snapshot, board: BoardName, context: StudioContext) -> [PageSection] {
        guard !owners.rows.isEmpty else { return [] }
        var sections: [PageSection] = []
        let determined = read.zoneOwners?.determined == true
        let strangers = determined ? owners.rows.filter { !$0.owner.isEmpty && $0.resolution == .stranger }.map(\.owner) : []
        if !strangers.isEmpty {
            let lead = strangers.count == 1 ? "One of these people is" : "\(strangers.count) of these people are"
            sections.append(
                PageSection(
                    id: "who-answers", title: "Who answers",
                    blocks: [
                        .text(
                            "\(lead) not a member of this organization, so nothing routed to them can be answered: "
                                + "\(strangers.joined(separator: ", ")). Add the address on the board's Members page, under its Settings here, or re-own "
                                + "those zones in .zones/zones.yml and run cycle sync. Nothing is blocked by it — the gate refuses and grants "
                                + "exactly as before.")
                    ]))
        } else if let zoneOwners = read.zoneOwners, !zoneOwners.determined, let reason = zoneOwners.reason {
            sections.append(PageSection(id: "who-answers", title: "Who answers", blocks: [.text(reason)]))
        }
        let tasksRead = read.tasksRead ?? false
        sections += owners.rows.map { ownerSection($0, board: board, determined: determined, tasksRead: tasksRead, context: context) }
        if owners.leftOut > 0 {
            sections.append(
                PageSection(
                    id: "more-owners", title: "More owners",
                    blocks: [.more("\(StudioPresenter.number(owners.leftOut, context)) more owners not listed here")]))
        }
        return sections
    }

    /// A person, or nobody: their zones and how many are high risk, then each zone with how
    /// many tasks declared it and what waits on it, then their queue, each request opening
    /// its task.
    static func ownerSection(_ owner: PageView.Owner, board: BoardName, determined: Bool, tasksRead: Bool, context: StudioContext) -> PageSection {
        let orphan = owner.owner.isEmpty
        let name = orphan ? "Unassigned" : ownerName(owner.owner)
        let zoneCount = owner.zones.rows.count + owner.zones.leftOut
        let waitingCount = owner.waiting.rows.count + owner.waiting.leftOut
        let stranger = determined && !orphan && owner.resolution == .stranger
        let facts = [
            PageFact(label: "Address", value: orphan ? "No owner declared for these zones" : owner.owner),
            PageFact(label: "Zones", value: StudioPresenter.number(zoneCount, context)),
            PageFact(label: "High risk", value: owner.highRisk > 0 ? StudioPresenter.number(owner.highRisk, context) : "None"),
            PageFact(label: "Waiting", value: !tasksRead ? "Not read yet" : waitingCount > 0 ? StudioPresenter.number(waitingCount, context) : "None"),
        ]
        var blocks: [PageBlock] = [.facts(facts), .subheading(orphan ? "What nobody owns" : "What \(name) owns")]
        let zones = owner.zones.rows.map { zone in
            let risk = zone.risk.rawValue.uppercasedFirst
            let declared = tasksRead ? "\(StudioPresenter.number(zone.declared, context)) \(zone.declared == 1 ? "task" : "tasks") declared it" : nil
            let lines = ["\(risk) risk · \(zone.defaultPolicy.rawValue)", declared].compactMap { $0 }
            let chip = tasksRead && zone.waiting > 0 ? Chip(text: "\(StudioPresenter.number(zone.waiting, context)) waiting", tone: .warning) : nil
            return PageRow(
                id: zone.id, eyebrow: zone.id, title: zone.name, lines: lines, chip: chip,
                voiceOver: "\(zone.name), \(risk.lowercased()) risk, \(zone.defaultPolicy.rawValue). "
                    + [declared, chip?.text].compactMap { $0 }.joined(separator: ", ") + ". Opens the zone map",
                place: .zones(board))
        }
        blocks.append(zones.isEmpty ? .empty("Its zones are past what this page lists.") : .rows(zones))
        if owner.zones.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(owner.zones.leftOut, context)) more zones not listed here"))
        }
        blocks.append(.subheading("Waiting on \(name)"))
        blocks += queue(owner, name: name, board: board, tasksRead: tasksRead, context: context)
        let chip = stranger ? Chip(text: "Not a member", tone: .warning, voiceOver: "Not a member of this organization") : nil
        return PageSection(id: orphan ? "owner-none" : "owner-\(owner.owner)", title: name, chip: chip, blocks: blocks)
    }

    /// The requests waiting on an owner, newest first, each opening its task; or that every
    /// one has been decided.
    static func queue(_ owner: PageView.Owner, name: String, board: BoardName, tasksRead: Bool, context: StudioContext) -> [PageBlock] {
        guard tasksRead else { return [.empty("What waits on \(name) shows once CC has read the board's pending requests.")] }
        guard !owner.waiting.rows.isEmpty else {
            if owner.waiting.leftOut > 0 {
                return [.more("\(StudioPresenter.number(owner.waiting.leftOut, context)) requests waiting, past what this page lists")]
            }
            let whose = owner.owner.isEmpty ? "these zones" : "\(name)'s zones"
            return [.empty("Nothing waiting. Every request against \(whose) has been decided.")]
        }
        let rows = owner.waiting.rows.map { request in
            let title = request.taskTitle ?? request.taskId
            let lines = [
                "\(request.mode.rawValue) on \(request.zoneName ?? request.zoneId)",
                request.createdAt.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) },
            ].compactMap { $0 }
            return PageRow(
                id: request.id, eyebrow: request.taskId, title: title, lines: lines,
                voiceOver: "\(request.taskId), \(title). " + lines.joined(separator: ", ") + ". Opens the task",
                place: .task(board, request.taskId))
        }
        var blocks: [PageBlock] = [.rows(rows)]
        if owner.waiting.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(owner.waiting.leftOut, context)) more requests not listed here"))
        }
        return blocks
    }

    // MARK: - The settings

    /// The board's settings in the console's order: Access defaults' three decisions, then
    /// the quality gates; then the proof settings, which the console has no page for. Each
    /// part says what the board holds, or why it could not be read. An owner signed in
    /// changes them here, and the members and machines open from the next part (CC-41,
    /// PagePresenterAdmin.swift); the last shows the organization's plan to a person signed in
    /// (CC-42, OrganizationPlan.swift).
    static func settingsSections(
        _ settings: PageView.Settings, board: BoardName, context: StudioContext, admin: PageAdmin = PageAdmin()
    ) -> [PageSection] {
        [
            settingsChanges(board, admin: admin),
            editableMode(modeSection(settings.mode), settings.mode, board: board, admin: admin),
            editableFailurePolicy(failurePolicySection(settings.failurePolicy), settings.failurePolicy, board: board, admin: admin),
            editablePrPolicy(prPolicySection(settings.prPolicy), settings.prPolicy, board: board, admin: admin),
            gatesSection(settings.gates, context: context),
            editableProof(proofSection(settings.proof), settings.proof, board: board, admin: admin),
            peopleAndMachines(board),
            organizationPlan(board, admin: admin, context: context),
        ]
    }

    /// An option of a setting, with 'This board' on the one the board holds.
    static func option(_ id: String, label: String, cost: String, isBoards: Bool) -> PageRow {
        PageRow(
            id: id, title: label, lines: [cost], chip: isBoards ? Chip(text: "This board", tone: .primary) : nil,
            voiceOver: "\(label).\(isBoards ? " This board's choice." : "") \(cost)")
    }

    static func modeSection(_ part: PageView.Part<PageView.RepoMode>) -> PageSection {
        let held = part.value
        var lede =
            "A person's choice, read by every machine and changed by none. It reaches the hook inside the grant the board signs, so it applies from the next task started."
        if let held, !held.chosen {
            lede += " Nobody has chosen yet: this is the default for a repository \(held.mode == .memory ? "with no zones" : "that has a zone map")."
        }
        var blocks: [PageBlock] = [.text(lede)]
        blocks.append(
            .rows([
                option(
                    "memory", label: "Memory — tasks and records, no zones",
                    cost: "Every request becomes a task with a goal, non-goals and criteria; states, notes and records are kept. The only rule at the edit: it needs an active task. Zones, approvals and containment are not judged.",
                    isBoards: held?.mode == .memory),
                option(
                    "governance", label: "Governance — zones with owners",
                    cost: "Everything in memory, plus zones with owners: approvals before work in a protected zone, grants bound to a branch, and Bash containment. For repositories where a write in the wrong place costs more than a stop.",
                    isBoards: held?.mode == .governance),
            ]))
        if case .unread(let message) = part {
            blocks.append(.empty("The mode this board holds could not be read, so neither option above is its answer: \(message)"))
        }
        return PageSection(id: "mode", title: "How this repository works", blocks: blocks)
    }

    static func failurePolicySection(_ part: PageView.Part<PageView.FailurePolicy>) -> PageSection {
        let held = part.value?.policy
        let options: [(PageView.FailurePolicy.Policy, String, String)] = [
            (
                .open, "Open — continue, and say so",
                "The default (CC-1143). Calls proceed under each person’s own permission settings, nothing is granted, and the first call of every session names the repair. Nothing enforces zones until the core returns."
            ),
            (
                .closed, "Closed — deny everything",
                "Work stops until the core answers, in every session on this repository. Choose it where a stopped session costs less than an unchecked one."
            ),
            (
                .reads, "Reads stay open",
                "Read, Glob and Grep pass by tool name — with no core there are no zones, so a repository holding secrets is accepting unrevocable reads while down."
            ),
            (
                .journal, "Allow and journal",
                "Everything passes and every call lands on the unwitnessed record. Nothing is enforced until the core returns; the audit says so."
            ),
        ]
        var blocks: [PageBlock] = [
            .text(
                "By default a downed core lets calls through and says so (CC-1143); closed denies every tool instead. Whether that is right for this repository is the owners' call — what is not configurable is honesty: every degraded call lands on the unwitnessed record, whatever they choose. cycle sync carries the choice to each machine."
            ),
            .rows(options.map { option($0.0.rawValue, label: $0.1, cost: $0.2, isBoards: held == $0.0) }),
        ]
        if case .unread(let message) = part {
            blocks.append(.empty("The failure policy this board holds could not be read, so it is unknown rather than open: \(message)"))
        }
        return PageSection(id: "failure-policy", title: "When the hook cannot answer", blocks: blocks)
    }

    static func prPolicySection(_ part: PageView.Part<PageView.PrPolicy>) -> PageSection {
        var blocks: [PageBlock] = [
            .text(
                "Whether cc_submit may open this repo's task pull requests. A person's switch, off unless someone signed in turns it on: a machine token can read it and never write it, because an agent opening its own publish channel is the thing the gate exists to refuse. cycle sync carries the choice to each machine."
            )
        ]
        switch part {
        case .unread(let message):
            blocks.append(.empty("\(message) This row is unknown rather than off — nothing here says what the board holds."))
        case .read(let policy):
            blocks.append(
                .rows([
                    option(
                        "off", label: "Off — no agent-opened pull requests",
                        cost: "The default, and what absent means. cc_submit reports the hand-in and stops; publishing a branch stays a person's move.",
                        isBoards: !policy.prOpen),
                    option(
                        "on",
                        label: "On — a session may push its own task branch, and cc_submit opens the pull request with recorded-issuance provenance",
                        cost: "That is the whole exemption: the bound branch only, from an open task, and the permitted push lands in the task's event log.",
                        isBoards: policy.prOpen),
                ]))
            if !policy.never.rows.isEmpty {
                let never = "Never turns on, whichever you choose"
                blocks.append(
                    .rows([
                        PageRow(
                            id: "never", title: never, lines: ["The board states this list beside the switch on every read."],
                            code: policy.never.rows,
                            voiceOver: "\(never). The board states this list beside the switch on every read: "
                                + policy.never.rows.joined(separator: ", "))
                    ]))
            }
            var facts = [
                PageFact(label: "GitHub repository", value: policy.githubRepo ?? "Not set", voiceOver: "GitHub repository: \(policy.githubRepo ?? "not set")")
            ]
            if let credential = policy.credential {
                facts.append(
                    PageFact(label: "Credential", value: credential, voiceOver: "Credential, a name and never a secret: \(credential)"))
            }
            blocks.append(.facts(facts))
        }
        return PageSection(id: "pr-policy", title: "Agent pull requests", blocks: blocks)
    }

    /// The five profiles a task can carry, strongest last (apps/dashboard/src/lib/board.ts,
    /// `QUALITY_GATES`), and the topics that suggest each (apps/api/src/rules.ts,
    /// `SUGGESTED_GATE`).
    static let qualityGates: [(gate: String, suggestedBy: [String])] = [
        ("none", []),
        ("visual review", ["design", "frontend"]),
        ("API contract check", []),
        ("regression suite", ["qa"]),
        ("QA sign-off", ["security"]),
    ]

    static func gatesSection(_ part: PageView.Part<PageView.Gates>, context: StudioContext) -> PageSection {
        var blocks: [PageBlock] = [
            .text(
                "The five profiles a task can carry, strongest last, and how many tasks on this board carry each. Every profile except none makes the closing gate ask for evidence — cycle verify --close --evidence <url|path> — and a task whose declared topics want a stronger profile than it closes with gets a warning in the record, never a refusal."
            ),
            .text(
                "A task's gate is chosen when the task is scoped, on the task itself — there is no board-wide default to set, so this page does not offer one."
            ),
        ]
        switch part {
        case .unread(let message):
            blocks.append(.empty(message))
        case .read(let gates):
            let counts = Dictionary(gates.counts.rows.map { ($0.gate, $0.tasks) }, uniquingKeysWith: +)
            let rows = qualityGates.map { profile in
                let count = counts[profile.gate] ?? 0
                let by: String
                if profile.gate == "none" {
                    by = "No evidence at the close; the change manifest is the whole record."
                } else if !profile.suggestedBy.isEmpty {
                    let topics = profile.suggestedBy.count == 1 ? profile.suggestedBy[0] : profile.suggestedBy.joined(separator: " and ")
                    by = "Suggested by the \(topics) topic\(profile.suggestedBy.count == 1 ? "" : "s")."
                } else {
                    by = "Chosen by hand — no topic suggests it."
                }
                let share = gates.tasks > 0 ? Int((Double(count) / Double(gates.tasks) * 100).rounded()) : 0
                let tasks = "\(StudioPresenter.number(count, context)) \(count == 1 ? "task" : "tasks")"
                return PageRow(
                    id: profile.gate, title: profile.gate, lines: [by, "\(share)% of the board's tasks"],
                    chip: Chip(text: tasks, tone: .neutral),
                    voiceOver: "\(profile.gate): \(tasks), \(share)% of the board's \(StudioPresenter.number(gates.tasks, context)). \(by)")
            }
            blocks.append(.rows(rows))
        }
        return PageSection(id: "gates", title: "Quality gates", blocks: blocks)
    }

    /// Where a verifier looks, by its labels, and the checks a CI close requires: the board's
    /// proof settings (apps/api/src/proofs.ts), which the console has no page for. The board
    /// keeps an address for each label; the app shows none.
    static func proofSection(_ part: PageView.Part<PageView.ProofConfig>) -> PageSection {
        var blocks: [PageBlock] = [
            .text(
                "Where a verifier looks to prove a task, and the checks that must be present and green before CI closes one. An owner sets them on the board, and here; the console has no page for them."
            )
        ]
        switch part {
        case .unread(let message):
            blocks.append(.empty("The proof settings this board holds could not be read, so they are unknown rather than empty: \(message)"))
        case .read(let proof):
            var facts = [
                PageFact(
                    label: "Where a verifier looks",
                    value: proof.urlLabels.rows.isEmpty ? "Nowhere set" : proof.urlLabels.rows.joined(separator: ", "))
            ]
            if let notes = proof.notes { facts.append(PageFact(label: "Notes", value: notes)) }
            blocks.append(.facts(facts))
            blocks.append(.subheading("Required checks"))
            if proof.ciRequired.rows.isEmpty {
                blocks.append(.empty("None: a CI close requires no check by name."))
            } else {
                let count = proof.ciRequired.rows.count
                let title = "\(count) \(count == 1 ? "check" : "checks"), by name or prefix"
                blocks.append(
                    .rows([
                        PageRow(
                            id: "ci-required", title: title, code: proof.ciRequired.rows,
                            voiceOver: "Required checks, \(title): " + proof.ciRequired.rows.joined(separator: ", "))
                    ]))
            }
        }
        return PageSection(id: "proof", title: "Proof and required checks", blocks: blocks)
    }

    // MARK: - Words

    /// An owner as the console names them: their address's local part, or 'unassigned'.
    static func ownerName(_ address: String) -> String {
        guard !address.isEmpty else { return "unassigned" }
        return address.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? address
    }

    static func rank(_ risk: BoardView.Risk) -> Int {
        switch risk {
        case .high: 3
        case .medium: 2
        case .low: 1
        }
    }

    static func riskTone(_ risk: BoardView.Risk) -> PageTone {
        switch risk {
        case .high: .danger
        case .medium: .warning
        case .low: .neutral
        }
    }
}

/// The console's words for an owner and a policy (pow/commitcycle
/// apps/dashboard/src/lib/zone-owners.ts and lib/board.ts), one copy for the pages.
enum OwnerWords {
    /// What a zone's policy means, in the zone map's words (`POLICY_MEANS`).
    static func policyMeans(_ policy: BoardView.Policy) -> String {
        switch policy {
        case .deny: "No writes without an approved request, even inside an active task."
        case .readOnly: "Read freely. Writing needs the owner to open it."
        case .open: "Writable inside any active task. No approval needed."
        }
    }

    /// The word beside an owner who is not a member (`OWNER_TAG`).
    static func tag(_ resolution: PageView.Resolution) -> String? {
        switch resolution {
        case .member: nil
        case .stranger: "not a member"
        case .unowned: "no owner"
        case .unknown: "unchecked"
        }
    }

    /// Whether an address is cycle init's placeholder rather than a person (`isPlaceholderOwner`).
    static func isPlaceholder(_ owner: String) -> Bool {
        owner.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("todo@")
    }

    /// The sentence for one zone's owner (`ownerNote`): the placeholder's, when that is what
    /// the owner is.
    static func note(_ resolution: PageView.Resolution, owner: String) -> String? {
        switch resolution {
        case .member: nil
        case .stranger: "Not a member of this organization. A request filed against this zone routes to somebody who cannot answer it."
        case .unowned where isPlaceholder(owner):
            "No owner yet: this address is cycle init's placeholder rather than a person, so a request filed against this zone is answered by an owner of this organization — the board takes the decision on it from them and nobody else. To send the next one to a person instead, name the zone's owner in .zones/zones.yml and run cycle sync."
        case .unowned: "No owner declared. A request filed against this zone routes to nobody."
        case .unknown: "Whether this address belongs to a member could not be established."
        }
    }
}
