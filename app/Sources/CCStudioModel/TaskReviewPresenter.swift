import CCBoardView
import Foundation

// The review page shows what the board saw beside the hand-in (CC-51), in the console's words
// (pow/commitcycle apps/dashboard/src/components/task/TaskReview.vue, TaskCriteria.vue,
// TaskHandIn.vue and TaskCode.vue, views/TaskDetail.vue, lib/task-panel.ts): each criterion's
// state, where the task left main, what its .md record says, the next step on its pull requests
// while it is in review, and the board's review packet. Each line only reads: none decides, and
// nothing is written. ``PagePresenter/taskSections(_:board:context:canMove:signedIn:)`` places them.
extension PagePresenter {
    // MARK: How we know it is done

    /// A criterion's state, as the console's "How we know it is done" words it.
    struct CriterionState: Equatable {
        /// The line under the criterion.
        let line: String
        /// The state as VoiceOver says it, before the criterion's text.
        let spoken: String
        let mark: PageMark
    }

    /// Checked by a person; else declared in the hand-in, by what it said of the criterion; else
    /// met at close, on a Done task; else declared in the hand-in note, the agent's last reply or
    /// the note on the move, on a task In Review or Done that has one; else not checked yet.
    static func criterionState(_ criterion: PageView.Criterion, of task: PageView.TaskPage, context: StudioContext) -> CriterionState {
        if let by = criterion.checkedBy {
            let check = ["Checked by \(by)", criterion.checkedAt.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }]
                .compactMap { $0 }.joined(separator: " · ")
            return CriterionState(line: check, spoken: check.lowercasedFirst, mark: .checked)
        }
        if let evidence = criterion.evidence {
            return CriterionState(line: "Hand-in: \(evidence)", spoken: "declared in the hand-in", mark: .declared)
        }
        if task.state == "Done" { return CriterionState(line: "Met at close", spoken: "met at close", mark: .checked) }
        if task.state == "In Review", let note = declaredIn(task) {
            return CriterionState(line: "Declared in \(note)", spoken: "declared in \(note)", mark: .declared)
        }
        return CriterionState(line: "Not checked yet", spoken: "not checked yet", mark: .open)
    }

    /// What the task's criteria were declared in, as the console names it: its hand-in note, the
    /// agent's last reply, or else the note its move into review carried. Nil when it has none.
    static func declaredIn(_ task: PageView.TaskPage) -> String? {
        if let note = task.note { return note.kind == .handIn ? "the hand-in note" : "the agent's last reply" }
        return task.history.rows.contains { $0.head.contains("→ In Review") && $0.note != nil } ? "the note on the move" : nil
    }

    /// '2 of 3 checked · 1 declared', or '2 of 3 checked' when none is declared: met at close
    /// counts among the checked, as the console counts it.
    static func criteriaCount(_ states: [CriterionState], total: Int, context: StudioContext) -> String? {
        guard total > 0 else { return nil }
        let checked = "\(StudioPresenter.number(states.filter { $0.mark == .checked }.count, context)) of \(StudioPresenter.number(total, context)) checked"
        let declared = states.filter { $0.mark == .declared }.count
        return declared == 0 ? checked : "\(checked) · \(StudioPresenter.number(declared, context)) declared"
    }

    // MARK: The code

    /// While the task is in review, the console's next step on its pull requests: none linked,
    /// every one on main, or how many are still open. Nil in any other state. A task with more
    /// pull requests than its page holds counts as open only those it holds.
    static func reviewStep(_ task: PageView.TaskPage, context: StudioContext) -> String? {
        guard task.state == "In Review" else { return nil }
        let gate = task.qualityGate.flatMap { $0.isEmpty || $0 == "none" ? nil : $0 } ?? "review"
        let prs = task.prs
        guard prs.total > 0 else {
            return "No pull request is linked to this task. Check the branch before reviewing; what is left is the \(gate)."
        }
        // Only GitHub's word counts as a merge; the board's signal counts every one, held here or not.
        let onMain = task.signals.contains(.merged) || (prs.leftOut == 0 && prs.rows.allSatisfy { $0.state == .merged && $0.verified == true })
        if onMain {
            let which = prs.total == 1 ? "The PR is" : "The \(StudioPresenter.number(prs.total, context)) PRs are"
            return "\(which) on main. What is left is the \(gate): check the criteria against the evidence and close."
        }
        let open = prs.rows.filter { $0.state == .open || $0.state == .draft }.count
        return "\(StudioPresenter.number(open, context)) of \(StudioPresenter.number(prs.total, context)) PRs still open. Review and merge before closing."
    }

    /// 'Left main at 4f2a9c1', as the console's Code says it: the commit the task's branch left
    /// main at, short.
    static func leftMain(_ task: PageView.TaskPage) -> String? {
        task.baseSha.map { "Left main at \($0.prefix(7))" }
    }

    // MARK: The record

    /// The console's notice when the task's .md record says another state than the board.
    static func recordNotice(_ task: PageView.TaskPage) -> String? {
        guard let record = task.recordState, record != task.state else { return nil }
        return "The .md record says \(record), the board says \(task.state). The record was not updated on the last move."
    }

    // MARK: What the board saw

    /// The board's review packet, after the hand-in as the console sets it: whether the hook
    /// watched the task, and memory mode; each file of the diff with its status, the zone it
    /// landed in, in warning where the task did not declare it while zones are judged, how the
    /// board knows it and its events; what nothing watched, counted; claims for criteria the task
    /// does not have, flagged; the ask's amendments; the plan; and the decisions cited. Nil
    /// without a packet: the page then reads as it did before it.
    static func boardSaw(_ task: PageView.TaskPage, context: StudioContext) -> PageSection? {
        guard let packet = task.packet else { return nil }
        var lead =
            packet.watched
            ? "The hook watched this task." : "The hook never watched this task: no file can read observed from its own events."
        if !packet.zonesJudged { lead += " Memory mode: zones are placed, not judged." }
        var blocks: [PageBlock] = [.more(lead)]
        let files = packet.files.rows.enumerated().map { index, file in
            packetFile(file, at: index, judged: packet.zonesJudged, context: context)
        }
        if !files.isEmpty { blocks.append(.rows(files)) }
        if packet.files.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(packet.files.leftOut, context)) more files not listed here"))
        }
        blocks.append(
            .more(
                "Unwitnessed files: \(StudioPresenter.number(packet.unwitnessed, context)) · tool calls let through unwatched: "
                    + StudioPresenter.number(packet.unwatched, context)))
        if !packet.orphanClaims.rows.isEmpty {
            blocks.append(.subheading("Claims for criteria the task does not have"))
            blocks.append(
                .rows(
                    packet.orphanClaims.rows.enumerated().map { index, claim in
                        var row = PageRow(
                            id: "claim-\(index)", title: "\(claim.n). \(claim.claim)",
                            voiceOver: "A claim for criterion \(claim.n), which the task does not have: \(claim.claim)")
                        row.titleTone = .warning
                        return row
                    }))
            blocks += notListed(packet.orphanClaims.leftOut, context: context)
        }
        if !packet.amended.rows.isEmpty {
            blocks.append(.subheading("The ask was amended"))
            blocks.append(.rows(packet.amended.rows.enumerated().map { index, amendment in amended(amendment, at: index, context: context) }))
            blocks += notListed(packet.amended.leftOut, context: context)
        }
        // The packet's plan is the page's own, from the same plan context: only a plan the board read has a revision.
        if let plan = task.plan, let rev = plan.rev {
            let line = (["\(plan.id) rev \(rev)", plan.title].compactMap { $0 } + [plan.item.map { "\($0.ref): \($0.text)" }].compactMap { $0 })
                .joined(separator: " · ")
            blocks.append(.subheading("Plan"))
            blocks.append(.rows([PageRow(id: "packet-plan", title: line, voiceOver: "Plan: \(line)")]))
        }
        if !packet.decisions.rows.isEmpty {
            blocks.append(.text("Decisions cited: \(packet.decisions.rows.joined(separator: ", "))"))
            blocks += notListed(packet.decisions.leftOut, context: context)
        }
        return PageSection(id: "board-saw", title: "What the board saw", count: reviewHint(packet, context: context), blocks: blocks)
    }

    /// The console's summary of what the board saw: never all observed unless the hook watched
    /// and nothing was asserted, unwitnessed or let through unwatched.
    static func reviewHint(_ packet: PageView.ReviewPacket, context: StudioContext) -> String {
        let total = packet.files.total
        guard total > 0 else { return "No diff recorded" }
        let files = "\(StudioPresenter.number(total, context)) file\(total == 1 ? "" : "s")"
        guard packet.watched else { return "\(files), the hook never watched" }
        guard packet.asserted > 0 || packet.unwitnessed > 0 || packet.unwatched > 0 else { return "\(files), all observed" }
        return [(packet.asserted, "asserted"), (packet.unwitnessed, "unwitnessed"), (packet.unwatched, "unwatched")]
            .map { "\(StudioPresenter.number($0.0, context)) \($0.1)" }.joined(separator: " · ")
    }

    /// A file of the diff: its status over its name, its path, its events; the zone it landed in
    /// and how the board knows it, tagged as the console tags them.
    static func packetFile(_ file: PageView.PacketFile, at index: Int, judged: Bool, context: StudioContext) -> PageRow {
        let name = file.path.split(separator: "/").last.map(String.init) ?? file.path
        let events = file.events == 0 ? nil : "\(StudioPresenter.number(file.events, context)) event\(file.events == 1 ? "" : "s")"
        let zone: Chip
        switch file.zone {
        case .some(let id) where judged && file.declared == nil:
            zone = Chip(text: "\(id) · not declared", tone: .warning, voiceOver: "Zone \(id), not declared")
        case .some(let id):
            zone = Chip(text: id, tone: .neutral, voiceOver: "Zone \(id)")
        case .none:
            zone = Chip(text: "No zone", tone: .neutral)
        }
        let label =
            file.label == .observed ? Chip(text: "Observed", tone: .success) : Chip(text: "Asserted", tone: .info)
        var row = PageRow(
            id: "packet-file-\(index)", eyebrow: file.status, title: name, lines: [events].compactMap { $0 }, code: [file.path],
            chip: label,
            voiceOver: ([file.path, "status \(file.status)", zone.voiceOver.lowercasedFirst, label.voiceOver.lowercased()] + [events].compactMap { $0 })
                .joined(separator: ", "))
        row.tag = zone
        return row
    }

    /// An amendment of the ask: the board's words for it, then who made it and when.
    static func amended(_ amendment: PageView.Amendment, at index: Int, context: StudioContext) -> PageRow {
        let when = amendment.at.flatMap(PairingPresenter.date).map { StudioPresenter.ago($0, context: context) }
        let by = [amendment.by.map { "By \($0)" }, when].compactMap { $0 }.joined(separator: " · ")
        let lines = by.isEmpty ? [] : [by]
        return PageRow(id: "amended-\(index)", title: amendment.reason, lines: lines, voiceOver: ([amendment.reason] + lines).joined(separator: ", "))
    }

    /// '3 more not listed here', after a list that left rows out; nothing after one that did not.
    static func notListed(_ leftOut: Int, context: StudioContext) -> [PageBlock] {
        leftOut > 0 ? [.more("\(StudioPresenter.number(leftOut, context)) more not listed here")] : []
    }
}
