import CCBoardView
import Foundation

// A task's page, complete (CC-35): the parts the board returns for a task beyond the
// drawer of CC-21, in the console's words and in its order (pow/commitcycle
// apps/dashboard/src/views/TaskDetail.vue, components/task/TaskCode.vue and TaskCriteria.vue,
// lib/task-panel.ts and lib/use-board.ts). Each part is its own function, which
// ``PagePresenter/taskSections(_:board:context:)`` places.
extension PagePresenter {
    // MARK: The head

    /// 'Spike', after the state, as the console's drawer pills a spike.
    static func kindChip(_ task: PageView.TaskPage) -> Chip? {
        task.mode == .spike ? Chip(text: "Spike", tone: .neutral, voiceOver: "Kind: Spike") : nil
    }

    /// A signal of the board's, as the console's board flags a task from its task facts: the
    /// chip of its ``TaskFlag`` (CC-72).
    public static func signalChip(_ signal: BoardView.Signal) -> Chip {
        let flag = TaskFlag(signal)
        return Chip(text: flag.words, tone: flag.tone, voiceOver: "Flag: \(flag.spokenWords)")
    }

    /// 'PR merged', 'Needs attention', 'No PR in 14 days', '.md diverges': the console's flags,
    /// in sentence case.
    public static func signalText(_ signal: BoardView.Signal) -> String {
        TaskFlag(signal).words
    }

    /// Copy prompt for Claude Code and Copy branch, as the console's menu has them: the prompt
    /// in its words for the task's state, and the branch while the task has one.
    static func copies(_ place: Place, facts: PageView.Snapshot?) -> [PageCopy] {
        guard case .task = place, let task = facts?.task else { return [] }
        var copies = [
            PageCopy(
                id: "prompt", label: "Copy prompt for Claude Code", copied: "Copied", text: prompt(task),
                voiceOver: "Copy prompt for Claude Code: puts a prompt for \(task.id) on the pasteboard")
        ]
        if let branch = task.branch, !branch.isEmpty {
            copies.append(
                PageCopy(id: "branch", label: "Copy branch", copied: "Copied", text: branch, voiceOver: "Copy branch name \(branch)"))
        }
        return copies
    }

    /// The prompt the console's Copy prompt for Claude Code copies (lib/task-panel.ts, promptFor).
    public static func prompt(_ task: PageView.TaskPage) -> String {
        switch task.state {
        case "In Progress":
            "Continue \(task.id) (\(task.title)). Run `cycle status`, finish against its acceptance criteria, then hand it in with `cycle submit`."
        case "In Review":
            "Review \(task.id) (\(task.title)) against its acceptance criteria, then close it with `cycle verify \(task.id) --close`."
        default:
            "Start \(task.id) (\(task.title)) with `cycle start \(task.id)` and work to its acceptance criteria."
        }
    }

    // MARK: Details

    /// What the console's last section, Details, says of a task: its kind, what the close
    /// checks, its time box and whether auto-triage drafted answers for it.
    static func kindFacts(_ task: PageView.TaskPage, context: StudioContext) -> [PageFact] {
        let kind = task.mode == .spike ? "Spike (7-day time box)" : "Ordinary work (only the grant expires)"
        let gate = task.qualityGate.flatMap { $0.isEmpty || $0 == "none" ? nil : $0 } ?? "None"
        return [
            PageFact(label: "Kind", value: kind),
            PageFact(label: "Check at close", value: gate),
            PageFact(label: "Time box", value: timeBox(task.timeBox, context: context)),
            PageFact(label: "Triage draft", value: task.triageDraft ? "Yes" : "No"),
        ]
    }

    /// A time box: when it ends and how long is left, or that it ended; the board's own
    /// words when they are not a time; 'None'.
    static func timeBox(_ timeBox: String?, context: StudioContext) -> String {
        guard let timeBox, !timeBox.isEmpty else { return "None" }
        guard let end = PairingPresenter.date(timeBox) else { return timeBox }
        let day = MenuPresenter.clockTime(end, context: context)
        guard let left = StudioPresenter.left(until: end, now: context.now) else { return "Ended \(day)" }
        return "Ends \(day) · \(left)"
    }

    /// The Plan fact's value: 'P-1 #10', 'P-1 · unplanned work', and ' · on hold' while it is.
    static func planValue(_ task: PageView.TaskPage, plan: String) -> String {
        let item = task.planItem.flatMap { $0.isEmpty ? nil : "\(plan) #\($0)" } ?? "\(plan) · unplanned work"
        return task.plan?.hold == nil ? item : "\(item) · on hold"
    }

    // MARK: The plan

    /// The plan the task serves, as GET tasks/<id> gives it: its title, its phase, the item
    /// the task is on, whether the plan changed it since, and its hold, which a person settles.
    static func planContext(_ task: PageView.TaskPage, board: BoardName, context: StudioContext) -> PageSection? {
        guard let plan = task.plan else { return nil }
        let name = plan.title.map { "\(plan.id) · \($0)" } ?? plan.id
        var facts = [PageFact(label: "Plan", value: name, place: .plan(board, plan.id), voiceOver: "Plan: \(name). Opens the plan")]
        if let phase = plan.phase { facts.append(PageFact(label: "Phase", value: phase)) }
        if let item = plan.item {
            facts.append(PageFact(label: "Item", value: "\(item.ref) · \(item.text)"))
        } else {
            facts.append(PageFact(label: "Item", value: "None: the task is in the plan as unplanned work"))
        }
        var blocks: [PageBlock] = [.facts(facts)]
        if plan.changed {
            blocks.append(.text("The plan changed this item after the task was bound to it: the text above is the new one."))
        }
        if let hold = plan.hold {
            blocks.append(
                .rows([
                    PageRow(
                        id: "hold", title: hold, lines: ["A person settles it; renewal is refused until then."],
                        chip: Chip(text: "On hold", tone: .warning),
                        voiceOver: "On hold: \(hold). A person settles it; renewal is refused until then.")
                ]))
        }
        return PageSection(id: "plan", title: "Plan", chip: plan.hold == nil ? nil : Chip(text: "On hold", tone: .warning), blocks: blocks)
    }

    // MARK: Auto-triage's suggestion

    /// What the page says over auto-triage's draft (CC-74): the person chooses it in the app's
    /// own scope form, which offers each answer beside its field, as the form itself says.
    public static let suggestionText = "Auto-triage drafted answers for this spec. Nothing is applied until you choose it in the scope form."

    /// What auto-triage drafted, while the task is in Triage: nothing is applied until a
    /// person chooses it in the scope form, which offers each answer beside its field (CC-74).
    static func suggestion(_ task: PageView.TaskPage, context: StudioContext) -> PageSection? {
        guard let suggestion = task.suggestion else { return nil }
        var blocks: [PageBlock] = [
            .text(suggestionText)
        ]
        if let goal = suggestion.goal {
            blocks += [.subheading("Goal"), .text(goal)]
        }
        if let nonGoals = suggestion.nonGoals {
            blocks += [.subheading("Non-goals"), .text(nonGoals)]
        }
        if !suggestion.criteria.rows.isEmpty {
            blocks.append(.subheading("Criteria"))
            blocks.append(
                .rows(
                    suggestion.criteria.rows.enumerated().map { index, text in
                        PageRow(id: "suggested-\(index)", title: text, voiceOver: "Suggested criterion \(index + 1): \(text)")
                    }))
            if suggestion.criteria.leftOut > 0 {
                blocks.append(.more("\(StudioPresenter.number(suggestion.criteria.leftOut, context)) more not listed here"))
            }
        }
        return PageSection(id: "suggestion", title: "Suggested by auto-triage", blocks: blocks)
    }

    // MARK: Code

    /// Why the closing gate refused a merge the board saw, as the console says it under the
    /// pull requests of a task In Review.
    static func attention(_ task: PageView.TaskPage) -> PageRow? {
        guard task.state == "In Review", let attention = task.attention else { return nil }
        return PageRow(
            id: "attention", title: attention, chip: Chip(text: "Needs attention", tone: .warning),
            voiceOver: "Needs attention: \(attention)")
    }

    /// A pull request GitHub has not confirmed, as the console's 'not verified' says.
    static func unverified(_ pr: PageView.PullRequest) -> String? {
        pr.verified == false ? "Not verified: GitHub has not confirmed it" : nil
    }

    /// The files the task named at intake as the ones it expects to touch.
    static func expectedFiles(_ task: PageView.TaskPage, context: StudioContext) -> PageSection {
        let rows = task.expectedFiles.rows.enumerated().map { index, path in
            PageRow(id: "expected-\(index)", title: path, voiceOver: "Expected: \(path)")
        }
        let total = task.expectedFiles.total
        var blocks: [PageBlock] = [rows.isEmpty ? .empty("The task named no files it expects to touch.") : .rows(rows)]
        if task.expectedFiles.leftOut > 0 {
            blocks.append(.more("\(StudioPresenter.number(task.expectedFiles.leftOut, context)) more not listed here"))
        }
        return PageSection(
            id: "expected-files", title: "Files expected", count: total == 0 ? nil : StudioPresenter.number(total, context), blocks: blocks)
    }

    // MARK: How we know it is done

    /// 'Passed', 'Failed', 'Unclear': the console's words for a verdict.
    public static func verdict(_ verdict: PageView.Verdict) -> String {
        switch verdict {
        case .pass: "Passed"
        case .fail: "Failed"
        case .unclear: "Unclear"
        }
    }

    static func tone(of verdict: PageView.Verdict) -> PageTone {
        switch verdict {
        case .pass: .success
        case .fail: .danger
        case .unclear: .warning
        }
    }

    /// The verifier's verdict on one criterion: its chip, and its line, 'Failed — its note · 1 capture'.
    static func criterionProof(_ proof: PageView.CriterionProof?, context: StudioContext) -> (chip: Chip, line: String)? {
        guard let proof else { return nil }
        let word = verdict(proof.verdict)
        let captures = proof.captures == 0 ? nil : "\(StudioPresenter.number(proof.captures, context)) capture\(proof.captures == 1 ? "" : "s")"
        let line = [[word, proof.note].compactMap { $0 }.joined(separator: " — "), captures].compactMap { $0 }.joined(separator: " · ")
        return (Chip(text: word, tone: tone(of: proof.verdict), voiceOver: "Verifier: \(word.lowercased())"), "Verifier: \(line)")
    }

    /// The proof's whole, under the criteria, as the console words it: 'Failed by verifier
    /// for agent on Dec 11, 2026: its summary'.
    static func proofSummary(_ task: PageView.TaskPage, context: StudioContext) -> PageBlock? {
        guard let proof = task.proof else { return nil }
        var head = verdict(proof.verdict)
        if let verifier = proof.verifier { head += " by \(verifier)" }
        if let by = proof.by { head += " for \(by)" }
        if let at = proof.at.flatMap(PairingPresenter.date) {
            let formatter = DateFormatter()
            formatter.locale = context.locale
            formatter.timeZone = context.timeZone
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            head += " on \(formatter.string(from: at))"
        }
        return .more(proof.summary.map { "\(head): \($0)" } ?? head)
    }

    // MARK: Risky areas

    /// What the grant says besides its time and its zones: the branch it binds, the worktree
    /// that holds it, who issued it and when.
    static func grantFacts(_ task: PageView.TaskPage, context: StudioContext) -> [PageFact] {
        guard let details = task.grantDetails else { return [] }
        var facts: [PageFact] = []
        if let branch = details.branch { facts.append(PageFact(label: "Branch", value: branch)) }
        if let holder = details.holder {
            let value = holder.branch.map { "\(holder.path) (on \($0))" } ?? holder.path
            facts.append(PageFact(label: "Holder", value: value))
        }
        if let by = details.issuedBy { facts.append(PageFact(label: "Issued by", value: by)) }
        if let at = details.issuedAt.flatMap(PairingPresenter.date) {
            facts.append(PageFact(label: "Issued", value: StudioPresenter.ago(at, context: context)))
        }
        return facts
    }

    // MARK: Related tasks

    /// The tasks the board's search found related to this one, asked once when the page
    /// opened: each opens its page in the app.
    static func related(_ task: PageView.TaskPage, board: BoardName, context: StudioContext) -> PageSection {
        var blocks: [PageBlock]
        var count: String?
        switch task.related {
        case .unread:
            blocks = [.empty("Looking for related tasks on \(board)…")]
        case .failed(let message):
            let sentence = PairingPresenter.sentence(message)
            blocks = [.empty("CC could not read the related tasks: \(sentence.isEmpty ? "\(board) refused the read." : sentence)")]
        case .read(let related):
            let rows = related.rows.map { found -> PageRow in
                var lines = [found.state]
                if !found.shared.isEmpty { lines.append("Shares \(found.shared.joined(separator: ", "))") }
                if let why = found.why { lines.append(why) }
                return PageRow(
                    id: "related-\(found.taskId)", eyebrow: found.taskId, title: found.title, lines: lines,
                    voiceOver: ([found.taskId, found.title] + lines).joined(separator: ", "),
                    place: .task(board, found.taskId))
            }
            blocks = rows.isEmpty ? [.empty("No related task on \(board).")] : [.rows(rows)]
            // CC-73: every related task the board answers, a page at a time.
            if !rows.isEmpty { blocks += window(related, of: .related, noun: "related tasks", place: .task(board, task.id), context: context) }
            if related.total > 0 { count = StudioPresenter.number(related.total, context) }
        }
        return PageSection(id: "related", title: "Related tasks", count: count, blocks: blocks)
    }
}
