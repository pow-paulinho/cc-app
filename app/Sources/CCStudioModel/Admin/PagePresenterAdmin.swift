import CCBoardView
import Foundation

// The Settings page and the zone map made editable for an owner (CC-41). Each option the
// board does not hold carries Choose, and each value a form: pressed, they open the
// confirmation sheet, which sends the change once, behind Touch ID, with the person signed
// in. Signed out, the page says so and offers nothing. Whether the person may is the board's
// to say: its refusal is shown word for word, in the sheet and here.

extension PagePresenter {
    // MARK: - Who may, and the last change

    /// The Settings page's first part: who changes the settings, and how the last change ended.
    static func settingsChanges(_ board: BoardName, admin: PageAdmin) -> PageSection {
        var blocks: [PageBlock] = [.text(changesText(board, admin: admin, what: "these settings"))]
        if let last = lastChange(admin, board: board, on: .settings) { blocks.append(.rows([last])) }
        return PageSection(id: "changes", title: "Changing these settings", blocks: blocks)
    }

    /// Who changes `what`, as the page stands: signed out, signed in, or no core.
    static func changesText(_ board: BoardName, admin: PageAdmin, what: String) -> String {
        guard admin.canSend else {
            return "CC's core is not running, so \(what) cannot be changed from here until it runs."
        }
        guard let person = admin.person else {
            return "An owner of \(board.tenant) changes \(what) here, signed in to CC on this Mac: \(AccountPresenter.menuSignIn) in CC's menu. This Mac's key reads them and changes none."
        }
        return "Signed in as \(person). Each change opens a confirmation sheet and is sent to \(board) once, after Touch ID or your password. It is an owner's decision: the board says so, in its words, if you are not one."
    }

    /// How the last change made from this page's kind ended, as a row: the board's words
    /// when it refused it.
    static func lastChange(_ admin: PageAdmin, board: BoardName, on page: AdminChange.Page) -> PageRow? {
        guard let last = admin.last, last.change.page == page else { return nil }
        let action = AdminSheetPresenter.words(last.change, board: board).action
        let chip: Chip
        let line: String
        switch last.ending {
        case .changed(let note):
            chip = Chip(text: "Done", tone: .success)
            line = note ?? "\(board) made the change."
        case .made(let kind):
            chip = Chip(text: "Done", tone: .success)
            line = "\(board) made the \(kind == .ticket ? "ticket" : "connector"). It was shown once, and CC kept no copy of it."
        case .refused(_, let message):
            chip = Chip(text: "Refused", tone: .danger)
            line = "\(board) refused it, in its words: \(message)"
        case .failed(let message, let sent):
            chip = Chip(text: sent ? "No answer" : "Not sent", tone: .warning)
            line = message
        }
        return PageRow(
            id: "last-change", eyebrow: "The last change", title: action, lines: [line], chip: chip,
            voiceOver: "The last change: \(action). \(chip.text). \(line)")
    }

    // MARK: - The settings, with their changes

    /// A part of the settings with Choose on each option the board does not hold, and the
    /// blocks of its forms after it, while the page offers changes.
    static func editable(
        _ section: PageSection, board: BoardName, admin: PageAdmin, choose: (String) -> AdminChange?, held: String?,
        then forms: [PageBlock] = []
    ) -> PageSection {
        guard admin.offersChanges else { return section }
        let blocks = section.blocks.map { block -> PageBlock in
            guard case .rows(let rows) = block else { return block }
            return .rows(
                rows.map { row in
                    guard row.id != held, let change = choose(row.id) else { return row }
                    let button = DecisionButton(
                        text: "Choose", voiceOver: "Choose \(row.title), on \(board)", write: admin.write(board, change))
                    return PageRow(
                        id: row.id, eyebrow: row.eyebrow, title: row.title, lines: row.lines, code: row.code, chip: row.chip,
                        mark: row.mark, isIndented: row.isIndented, voiceOver: row.voiceOver, place: row.place, console: row.console,
                        decisions: row.decisions + [button])
                })
        }
        return PageSection(id: section.id, title: section.title, count: section.count, chip: section.chip, blocks: blocks + forms)
    }

    static func editableMode(_ section: PageSection, _ part: PageView.Part<PageView.RepoMode>, board: BoardName, admin: PageAdmin)
        -> PageSection
    {
        editable(
            section, board: board, admin: admin, choose: { PageView.RepoMode.Mode(rawValue: $0).map(AdminChange.mode) },
            held: part.value?.mode.rawValue)
    }

    static func editableFailurePolicy(
        _ section: PageSection, _ part: PageView.Part<PageView.FailurePolicy>, board: BoardName, admin: PageAdmin
    ) -> PageSection {
        editable(
            section, board: board, admin: admin, choose: { PageView.FailurePolicy.Policy(rawValue: $0).map(AdminChange.failurePolicy) },
            held: part.value?.policy.rawValue)
    }

    static func editablePrPolicy(_ section: PageSection, _ part: PageView.Part<PageView.PrPolicy>, board: BoardName, admin: PageAdmin)
        -> PageSection
    {
        let policy = part.value
        let forms: [PageBlock] = [
            .form(
                PageForm(
                    id: "github-repo", board: board, decider: admin.decider(on: board), target: .githubRepo,
                    fields: [
                        PageFormField(
                            id: "repo", label: "GitHub repository", kind: .text(placeholder: policy?.githubRepo ?? "owner/name"),
                            hint: "The CommitCycle App installed on it, and its .zones/board.json naming \(board).")
                    ], submit: "Connect", voiceOver: "Connect a GitHub repository to \(board)")),
            .form(
                PageForm(
                    id: "credential", board: board, decider: admin.decider(on: board), target: .prCredential,
                    fields: [
                        PageFormField(
                            id: "credential", label: "Credential", kind: .text(placeholder: policy?.credential ?? "CC_GITHUB_TOKEN"),
                            hint: "A binding's name, never the secret itself.")
                    ], submit: "Use", voiceOver: "Use a credential binding for \(board)'s pull requests")),
        ]
        return editable(
            section, board: board, admin: admin,
            choose: { id in
                switch id {
                case "on": .prOpen(true)
                case "off": .prOpen(false)
                default: nil
                }
            }, held: policy.map { $0.prOpen ? "on" : "off" }, then: policy == nil ? [] : forms)
    }

    static func editableProof(_ section: PageSection, _ part: PageView.Part<PageView.ProofConfig>, board: BoardName, admin: PageAdmin)
        -> PageSection
    {
        guard admin.offersChanges, let proof = part.value else { return section }
        var blocks: [PageBlock] = []
        if !proof.urlLabels.rows.isEmpty {
            blocks.append(.subheading("Where a verifier looks"))
            blocks.append(
                .rows(
                    proof.urlLabels.rows.map { label in
                        PageRow(
                            id: "url-\(label)", title: label, lines: ["The board keeps its address; CC shows none."],
                            voiceOver: "\(label): the board keeps its address, and CC shows none.",
                            decisions: [
                                DecisionButton(
                                    text: "Remove", voiceOver: "Remove \(label), where a verifier looks, from \(board)",
                                    write: admin.write(board, .removeProofURL(label: label)))
                            ])
                    }))
        }
        blocks.append(
            .form(
                PageForm(
                    id: "add-url", board: board, decider: admin.decider(on: board), target: .addProofURL,
                    fields: [
                        PageFormField(id: "label", label: "Label", kind: .text(placeholder: "Preview")),
                        PageFormField(
                            id: "url", label: "Address", kind: .text(placeholder: "An https address"),
                            hint: "A label already set takes this address in place of its own."),
                    ], submit: "Add", voiceOver: "Add where a verifier looks, on \(board)")))
        blocks.append(
            .form(
                PageForm(
                    id: "notes", board: board, decider: admin.decider(on: board), target: .proofNotes,
                    fields: [PageFormField(id: "notes", label: "Notes", kind: .text(placeholder: "None"), initial: proof.notes ?? "")],
                    submit: "Change", voiceOver: "Change the proof notes of \(board)")))
        blocks.append(
            .form(
                PageForm(
                    id: "checks", board: board, decider: admin.decider(on: board), target: .proofChecks,
                    fields: [
                        PageFormField(
                            id: "checks", label: "Required checks", kind: .text(placeholder: "build, test"),
                            initial: proof.ciRequired.rows.joined(separator: ", "), hint: "By name or prefix, separated by commas: at most 10.")
                    ], submit: "Change", voiceOver: "Change the checks a CI close requires on \(board)")))
        return PageSection(id: section.id, title: section.title, count: section.count, chip: section.chip, blocks: section.blocks + blocks)
    }

    /// The Settings page's last part: the members and the machines, each a page of its own.
    static func peopleAndMachines(_ board: BoardName) -> PageSection {
        PageSection(
            id: "people", title: "Members and machines",
            blocks: [
                .rows([
                    PageRow(
                        id: "members", title: "Members", lines: ["Who belongs to \(board.tenant), and their roles."],
                        voiceOver: "Members: who belongs to \(board.tenant), and their roles.", place: .members(board)),
                    PageRow(
                        id: "machines", title: "Machines",
                        lines: ["The machines paired with \(board), a pairing code confirmed, an invite ticket or a connector made."],
                        voiceOver: "Machines: the machines paired with \(board), a pairing code confirmed, an invite ticket or a connector made.",
                        place: .machines(board)),
                ])
            ])
    }

    // MARK: - The zone map

    /// The zone map's last part: one zone of the board's copy changed, while the page offers
    /// changes; signed out, what it would take.
    static func zoneChanges(_ zones: BoardView.Rows<PageView.Zone>, board: BoardName, admin: PageAdmin) -> [PageSection] {
        guard !zones.rows.isEmpty else { return [] }
        var blocks: [PageBlock] = [
            .text(
                changesText(board, admin: admin, what: "the board's copy of the zone map")
                    + " A change here is to the board's copy: the next cycle sync puts the repository's .zones/zones.yml back over it."
            )
        ]
        if let last = lastChange(admin, board: board, on: .zones) { blocks.append(.rows([last])) }
        if admin.offersChanges {
            let unchanged = PageFormChoice(id: "", label: "Unchanged")
            blocks.append(
                .form(
                    PageForm(
                        id: "zone", board: board, decider: admin.decider(on: board), target: .zone,
                        fields: [
                            PageFormField(
                                id: "zone", label: "Zone", kind: .choice(zones.rows.map { PageFormChoice(id: $0.id, label: "\($0.name) (\($0.id))") }),
                                initial: zones.rows[0].id),
                            PageFormField(
                                id: "risk", label: "Risk",
                                kind: .choice([unchanged] + BoardView.Risk.allCases.map { PageFormChoice(id: $0.rawValue, label: $0.rawValue) })),
                            PageFormField(
                                id: "policy", label: "Default policy",
                                kind: .choice([unchanged] + BoardView.Policy.allCases.map { PageFormChoice(id: $0.rawValue, label: $0.rawValue) })),
                            PageFormField(id: "owner", label: "Owner", kind: .text(placeholder: "Unchanged: an email address")),
                            PageFormField(id: "add", label: "Add a path", kind: .text(placeholder: "core/**")),
                            PageFormField(id: "remove", label: "Remove a path", kind: .text(placeholder: "A path the zone lists")),
                        ], submit: "Change", voiceOver: "Change a zone of \(board)'s zone map")))
        }
        return [PageSection(id: "change-a-zone", title: "Changing a zone", blocks: blocks)]
    }
}

extension AdminChange {
    /// The page a change is made from, which says how the last one ended.
    public enum Page: Sendable {
        case settings, zones, members, machines
    }

    public var page: Page {
        switch self {
        case .mode, .failurePolicy, .prOpen, .githubRepo, .prCredential, .addProofURL, .removeProofURL, .proofNotes, .proofChecks:
            .settings
        case .zone: .zones
        case .addMember, .memberRole, .removeMember: .members
        case .revokeMachine, .approveCode, .invite, .connector: .machines
        }
    }
}
