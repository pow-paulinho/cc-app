import CCBoardView
import Foundation

// What a plan's editor shows (CC-39), stage by stage: the read, the fields, what the board
// says the change does with a choice for each task it touches, then the write proposed to
// the confirmation sheet. The words are the console's where it has them.

@MainActor
public enum PlanEditorPresenter {
    static func screen(_ editor: PlanEditor) -> PlanSheetScreen {
        let title = "Change \(editor.plan)"
        let facts = [PageFact(label: "Plan", value: "\(editor.plan) · \(editor.draft.title.isEmpty ? editor.pageTitle : editor.draft.title)")]
        let blocked = editor.isPerson && !editor.signedIn
        let signIn = WriteSheetStatus(
            tone: .warning, text: "Sign in to change \(editor.plan). Nothing is sent from the editor until then.",
            detail:
                "\(editor.plan) is active: changing it is a person's step, sent with the session of a member of \(editor.board.tenant) signed in on this Mac. "
                + "To sign in: \(AccountPresenter.menuSignIn) in CC's menu.")
        switch editor.stage {
        case .reading:
            return PlanSheetScreen(
                title: title, lede: lede(editor), facts: facts, groups: [],
                status: WriteSheetStatus(tone: .busy, text: "Reading \(editor.plan) from \(editor.board)…", detail: nil), primary: nil, isBusy: true)
        case .unreadable(let message):
            return PlanSheetScreen(
                title: title, lede: lede(editor), facts: facts, groups: [],
                status: WriteSheetStatus(tone: .danger, text: "\(editor.plan) cannot be changed here.", detail: message),
                primary: PlanSheetButton(text: "Read again", action: .readAgain), cancel: "Close")
        case .editing, .reviewing:
            let reviewing = editor.stage == .reviewing
            let problems = problems(editor)
            let status: WriteSheetStatus? =
                reviewing
                ? WriteSheetStatus(tone: .busy, text: "Asking \(editor.board) what the change does…", detail: nil)
                : blocked ? signIn : editor.status
            return PlanSheetScreen(
                title: title, lede: lede(editor),
                facts: facts + [PageFact(label: "Against", value: "r\(editor.rev), the revision you read", voiceOver: "Against revision \(editor.rev), the revision you read")],
                groups: groups(editor, problems: problems), status: status,
                primary: PlanSheetButton(
                    text: "Review and apply", voiceOver: "Review and apply: see what the change does before anything is sent", action: .review,
                    isEnabled: !reviewing && !blocked && (problems.isEmpty || !editor.tried)),
                isBusy: reviewing)
        case .preview(let answer), .confirming(let answer):
            let confirming: Bool
            if case .confirming = editor.stage { confirming = true } else { confirming = false }
            let next = (answer.rev ?? editor.rev) + 1
            let moveNeedsTarget = editor.choices.values.contains { $0.consequence == .move && $0.to == nil }
            var status: WriteSheetStatus? = confirming ? WriteSheetStatus(tone: .busy, text: "Waiting on the confirmation…", detail: nil) : nil
            if !confirming, blocked { status = signIn }
            if !confirming, !blocked, moveNeedsTarget {
                status = WriteSheetStatus(tone: .warning, text: "A move needs an item to go to: the plan has none with a key yet.", detail: nil)
            }
            return PlanSheetScreen(
                title: "What the change does", lede: previewLede(editor, answer), facts: facts, groups: previewGroups(editor, answer), status: status,
                primary: PlanSheetButton(
                    text: "Apply r\(next)", voiceOver: "Apply revision \(next): confirm it behind \(WriteSheetPresenter.confirmation)", action: .apply,
                    isEnabled: !confirming && !blocked && !moveNeedsTarget),
                secondary: [PlanSheetButton(text: "Back to editing", action: .backToEditing, isEnabled: !confirming)], isBusy: confirming)
        }
    }

    static func lede(_ editor: PlanEditor) -> String {
        editor.isPerson
            ? "\(editor.plan) is active. Before anything is sent, \(editor.board) shows what the change does, and you choose what happens to each task it touches."
            : "\(editor.plan) is a draft: a change to it touches no task. \(editor.board) shows what it does before anything is sent."
    }

    static func previewLede(_ editor: PlanEditor, _ answer: BoardPreview.Answer) -> String {
        let touched = (answer.impact?.rows.count ?? 0) + (answer.impact?.leftOut ?? 0)
        if touched == 0 { return "\(editor.board) wrote nothing yet. No task is touched." }
        return "\(editor.board) wrote nothing yet. Each task the change touches takes the choice beside it; one you leave takes the board's default."
    }

    // MARK: The fields

    static func groups(_ editor: PlanEditor, problems: [String: String]) -> [PlanFieldGroup] {
        let draft = editor.draft
        let shown = { (id: String) in editor.tried ? problems[id] : problems[id].flatMap { $0.hasSuffix("needs words.") ? nil : $0 } }
        var groups = [
            PlanFieldGroup(
                id: "plan", heading: "The plan",
                fields: [
                    PlanFieldRow(id: "title", label: "Title", value: draft.title, error: shown("title")),
                    PlanFieldRow(id: "goal", label: "Goal", value: draft.goal, placeholder: "What the plan is for", kind: .text, error: shown("goal")),
                    PlanFieldRow(
                        id: "enforce", label: "Enforce the phases' order", value: draft.enforce ? "on" : "off", kind: .toggle,
                        voiceOver: "Enforce the phases' order: a task cannot start on a later phase before the earlier ones are done"),
                    PlanFieldRow(
                        id: "not_yet", label: "Not yet", value: draft.notYet, placeholder: "What the whole plan leaves for later, one per line",
                        kind: .text, error: shown("not_yet")),
                ],
                buttons: [PlanSheetButton(text: "Add a phase", action: .addPhase, isEnabled: draft.phases.count < PlanLimits.phases)])
        ]
        for (index, phase) in draft.phases.enumerated() {
            let name = phase.title.isEmpty ? "Phase \(index + 1)" : phase.title
            var fields = [
                PlanFieldRow(id: "phase.\(index).title", label: "Phase title", value: phase.title, error: shown("phase.\(index).title"), voiceOver: "Phase \(index + 1) title"),
                PlanFieldRow(id: "phase.\(index).goal", label: "Goal", value: phase.goal, kind: .text, error: shown("phase.\(index).goal"), voiceOver: "\(name): goal"),
            ]
            for (item, entry) in phase.items.enumerated() {
                let id = "phase.\(index).item.\(item)"
                let label = entry.key.map { "#\($0)" } ?? "New item"
                let first = index == 0 && item == 0
                let last = index == draft.phases.count - 1 && item == phase.items.count - 1
                fields.append(
                    PlanFieldRow(
                        id: id, label: label, value: entry.text, placeholder: "What this item delivers", error: shown(id),
                        buttons: [
                            PlanSheetButton(text: "Move up", voiceOver: "Move \(label) up", action: .moveItem(phase: index, item: item, by: -1), isEnabled: !first),
                            PlanSheetButton(text: "Move down", voiceOver: "Move \(label) down", action: .moveItem(phase: index, item: item, by: 1), isEnabled: !last),
                            PlanSheetButton(text: "Remove", voiceOver: "Remove \(label)", action: .removeItem(phase: index, item: item)),
                        ], isIndented: true, voiceOver: "\(name): \(entry.key.map { "item \($0)" } ?? "new item")"))
            }
            fields.append(
                PlanFieldRow(
                    id: "phase.\(index).exit", label: "Exit criteria", value: phase.exit, placeholder: "One per line", kind: .text,
                    error: shown("phase.\(index).exit"), voiceOver: "\(name): exit criteria, one per line"))
            fields.append(
                PlanFieldRow(
                    id: "phase.\(index).not_yet", label: "Not yet", value: phase.notYet, placeholder: "One per line", kind: .text,
                    error: shown("phase.\(index).not_yet"), voiceOver: "\(name): not yet, one per line"))
            groups.append(
                PlanFieldGroup(
                    id: "phase.\(index)", heading: phase.key.map { "\(name) · \($0)" } ?? name, fields: fields,
                    buttons: [
                        PlanSheetButton(
                            text: "Add an item", voiceOver: "Add an item to \(name)", action: .addItem(phase: index),
                            isEnabled: phase.items.count < PlanLimits.itemsPerPhase),
                        PlanSheetButton(text: "Remove this phase", voiceOver: "Remove \(name)", action: .removePhase(index)),
                    ]))
        }
        if let problem = problems["phases"] {
            groups.append(PlanFieldGroup(id: "phases", lines: [problem]))
        }
        groups.append(
            PlanFieldGroup(
                id: "note", heading: "Why",
                fields: [
                    PlanFieldRow(
                        id: "note", label: "Note", value: editor.note, placeholder: "Why this change — kept on the revision", kind: .text,
                        error: shown("note"))
                ]))
        return groups
    }

    /// Why the change cannot go as it is, by field: what the board would refuse, checked here
    /// so the person sees it at the field. The app never cuts what they wrote.
    static func problems(_ editor: PlanEditor) -> [String: String] {
        let draft = editor.draft
        var problems: [String: String] = [:]
        problems["title"] = PlanText.problem(draft.title, max: PlanLimits.title, required: true, what: "The title")
        problems["goal"] = PlanText.problem(draft.goal, max: PlanLimits.goal, required: false, what: "The goal")
        problems["not_yet"] = PlanText.linesProblem(draft.notYet, max: PlanLimits.text, rows: PlanLimits.notYetPerPhase, what: "Not yet")
        problems["note"] = PlanText.problem(editor.note, max: PlanLimits.note, required: false, what: "The note")
        if draft.phases.count > PlanLimits.phases {
            problems["phases"] = "The plan has \(draft.phases.count) phases: the board takes \(PlanLimits.phases) at most."
        }
        let items = draft.phases.reduce(0) { $0 + $1.items.count }
        if items > PlanLimits.items {
            problems["phases"] = "The plan has \(items) items: the board takes \(PlanLimits.items) at most."
        }
        for (index, phase) in draft.phases.enumerated() {
            problems["phase.\(index).title"] = PlanText.problem(phase.title, max: PlanLimits.title, required: true, what: "The phase's title")
            problems["phase.\(index).goal"] = PlanText.problem(phase.goal, max: PlanLimits.goal, required: false, what: "The phase's goal")
            problems["phase.\(index).exit"] = PlanText.linesProblem(phase.exit, max: PlanLimits.text, rows: PlanLimits.exitPerPhase, what: "Exit criteria")
            problems["phase.\(index).not_yet"] = PlanText.linesProblem(phase.notYet, max: PlanLimits.text, rows: PlanLimits.notYetPerPhase, what: "Not yet")
            for (item, entry) in phase.items.enumerated() {
                problems["phase.\(index).item.\(item)"] = PlanText.problem(entry.text, max: PlanLimits.text, required: true, what: "The item")
            }
        }
        return problems
    }

    // MARK: What it does

    /// The items a moved task can go to: those of the changed plan that already have a key.
    static func moveTargets(_ editor: PlanEditor) -> [PlanItemChoice] {
        editor.draft.phases.flatMap { phase in
            phase.items.compactMap { item in
                item.key.map { PlanItemChoice(key: $0, text: PlanText.trimmed(item.text), phase: PlanText.trimmed(phase.title)) }
            }
        }
    }

    /// One line of what a change does, as the console words it.
    static func line(_ change: BoardPreview.Change) -> String {
        let key = change.key.map { "#\($0) " } ?? ""
        let text = change.text ?? ""
        let phase = change.phase.map { " in \($0)" } ?? ""
        let was = "\(change.before ?? "") → \(change.after ?? "")"
        switch change.what {
        case .title: return "Title: \(was)"
        case .goal: return "Goal changed"
        case .stageGate: return "Phase order: \(was)"
        case .itemAdded: return "Added \(key)\(text)\(phase)".trimmingCharacters(in: .whitespaces)
        case .itemRemoved: return "Removed \(key)\(text)".trimmingCharacters(in: .whitespaces)
        case .itemChanged: return "Changed \(key)\(was)".trimmingCharacters(in: .whitespaces)
        case .itemMoved: return "Moved \(key)\(text)\(phase)".trimmingCharacters(in: .whitespaces)
        case .phaseAdded: return "Added phase \(text)"
        case .phaseRemoved: return "Removed phase \(text)"
        case .phaseRenamed: return "Renamed phase: \(was)"
        case .exitAdded: return "Exit criterion added\(phase): \(text)"
        case .exitRemoved: return "Exit criterion removed\(phase): \(text)"
        case .notYetAdded: return "Not yet added\(phase): \(text)"
        case .notYetRemoved: return "Not yet removed\(phase): \(text)"
        case .planNotYetAdded: return "Not yet added to the plan: \(text)"
        case .planNotYetRemoved: return "Not yet removed from the plan: \(text)"
        }
    }

    static func previewGroups(_ editor: PlanEditor, _ answer: BoardPreview.Answer) -> [PlanFieldGroup] {
        var lines = (answer.changes?.rows ?? []).map(line)
        if let more = answer.changes?.leftOut, more > 0 { lines.append("And \(more) more \(more == 1 ? "change" : "changes") the board listed.") }
        if lines.isEmpty { lines = ["The text changes, and nothing else the board lists."] }
        var groups = [PlanFieldGroup(id: "changes", heading: "Changes", lines: lines)]
        let impact = answer.impact?.rows ?? []
        let targets = moveTargets(editor)
        var fields: [PlanFieldRow] = []
        for row in impact {
            let choice = editor.choices[row.taskId]
            let why = row.why == .removed ? "its item #\(row.item) is removed" : "its item #\(row.item) changed"
            let choices = row.options.map { option in
                PlanChoice(value: option.rawValue, text: PagePresenter.consequence(option) + (option == row.default ? " (default)" : ""))
            }
            fields.append(
                PlanFieldRow(
                    id: "impact.\(row.taskId).do", label: "\(row.taskId) · \(row.title)", value: (choice?.consequence ?? row.default).rawValue,
                    kind: .choice(choices), voiceOver: "\(row.taskId), \(row.title), \(row.state): \(why). What happens to it"))
            if choice?.consequence == .move {
                fields.append(
                    PlanFieldRow(
                        id: "impact.\(row.taskId).to", label: "To", value: choice?.to ?? "",
                        kind: .choice(targets.map { PlanChoice(value: $0.key, text: "#\($0.key) · \($0.text)") }), isIndented: true,
                        voiceOver: "\(row.taskId): the item it moves to"))
            }
        }
        var touched: [String] = []
        if impact.isEmpty { touched.append("No task is touched.") }
        if let more = answer.impact?.leftOut, more > 0 {
            touched.append("And \(more) more \(more == 1 ? "task" : "tasks"), which take the board's default.")
        }
        groups.append(PlanFieldGroup(id: "impact", heading: "Tasks it touches", fields: fields, lines: touched))
        return groups
    }

    /// The change the editor proposes: what the person typed, and their choices for the tasks
    /// it touches. Nil while it cannot go.
    static func write(_ editor: PlanEditor, preview: BoardPreview.Answer) -> PlanWrite? {
        guard problems(editor).isEmpty, !editor.isPerson || editor.signedIn else { return nil }
        let note = PlanText.trimmed(editor.note).isEmpty ? nil : editor.note
        var change = PlanChange(plan: editor.plan, baseRev: editor.rev, title: PlanText.trimmed(editor.draft.title), body: editor.draft.body, note: note)
        if editor.isPerson {
            let order = (preview.impact?.rows ?? []).map(\.taskId)
            let decisions = order.compactMap { editor.choices[$0] }
            guard !decisions.contains(where: { $0.consequence == .move && $0.to == nil }) else { return nil }
            change.decisions = decisions.isEmpty ? nil : decisions
        }
        var lines = (preview.changes?.rows ?? []).map(line)
        if let more = preview.changes?.leftOut, more > 0 { lines.append("And \(more) more") }
        return PlanWrite(
            editor.isPerson ? .changePerson(change) : .change(change), planTitle: editor.pageTitle, preview: lines)
    }
}
