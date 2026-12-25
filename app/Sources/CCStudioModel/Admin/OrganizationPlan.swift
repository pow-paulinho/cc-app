import CCBoardView
import Foundation

// The organization's plan on the Settings page (CC-42): what the board shows a person signed in,
// in its own names and words, and nothing it shows a Mac's key, which it refuses on purpose. The
// app reads the plan and changes nothing of it.

extension PagePresenter {
    /// The Settings page's last part: the organization's plan while someone is signed in, read
    /// with their session; signed out, how to sign in, and nothing is read.
    static func organizationPlan(_ board: BoardName, admin: PageAdmin, context: StudioContext) -> PageSection {
        let title = "The organization's plan"
        let id = "organization-plan"
        let signIn = "Choose \(AccountPresenter.menuSignIn) in CC's menu."
        guard admin.canSend else {
            return PageSection(
                id: id, title: title, blocks: [.empty("CC's core is not running, so the plan of \(board.tenant) is not read until it runs.")])
        }
        guard admin.signedIn != nil else {
            return PageSection(
                id: id, title: title,
                blocks: [.text("The board shows the plan of \(board.tenant) to a person signed in to CC, never to this Mac's key. \(signIn)")])
        }
        guard let answer = admin.plan else {
            return PageSection(id: id, title: title, blocks: [.empty("Reading the plan of \(board.tenant) from \(board)…")])
        }
        switch answer.status {
        case .signedOut:
            let said = answer.message ?? "Sign in to see the plan of \(board.tenant)."
            return PageSection(id: id, title: title, blocks: [.text("\(said) \(signIn)")])
        case .refused:
            // The board's own words.
            return PageSection(id: id, title: title, blocks: [.empty(answer.message ?? "\(board) refused to show the plan.")])
        case .failed:
            let sentence = PairingPresenter.sentence(answer.message ?? "")
            return PageSection(id: id, title: title, blocks: [.empty("CC could not read the plan: \(sentence.isEmpty ? "no answer came back that CC can read." : sentence)")])
        case .read:
            guard let entitlement = answer.entitlement else {
                return PageSection(id: id, title: title, blocks: [.empty("\(board) answered no plan.")])
            }
            return readPlan(entitlement, board: board, context: context)
        }
    }

    /// The plan as the board holds it: its name, the board's notice on a lapse, each capability
    /// of the Team plan open or closed, and what is free on every plan.
    static func readPlan(_ entitlement: AdminRead.Entitlement, board: BoardName, context: StudioContext) -> PageSection {
        let name = planName(entitlement.plan)
        var blocks: [PageBlock] = [
            .facts([PageFact(label: "Plan", value: name, voiceOver: "The plan of \(board.tenant): \(name)")])
        ]
        switch entitlement.plan {
        case .solo:
            blocks.append(.text("\(board.tenant) is in Solo mode, the free tier: what the Team plan adds is closed, and what is free on every plan works."))
        case .team:
            blocks.append(.text("\(board.tenant) is on the Team plan."))
        case .lapsed:
            break
        }
        if let notice = entitlement.notice {
            // The board's banner, word for word.
            blocks.append(.subheading(notice.headline))
            blocks.append(.text(notice.changed))
            blocks.append(.text(notice.unchanged))
            blocks.append(.text(notice.action))
        }
        if !entitlement.team.rows.isEmpty {
            blocks.append(.subheading("What the Team plan adds"))
            blocks.append(
                .rows(
                    entitlement.team.rows.map { capability in
                        let words = capabilityWords(capability.capability)
                        let state = capability.open ? "Open" : "Closed"
                        return PageRow(
                            id: "capability-\(capability.capability)", title: words.title, lines: words.line.map { [$0] } ?? [],
                            chip: Chip(text: state, tone: capability.open ? .success : .neutral),
                            voiceOver: "\(words.title): \(state.lowercased()).\(words.line.map { " \($0)" } ?? "")")
                    }))
            if entitlement.team.leftOut > 0 {
                blocks.append(.more("\(StudioPresenter.number(entitlement.team.leftOut, context)) more not listed here"))
            }
        }
        if !entitlement.free.rows.isEmpty {
            let free = entitlement.free.rows.map(freeWords)
            let more = entitlement.free.leftOut > 0 ? ", and \(StudioPresenter.number(entitlement.free.leftOut, context)) more" : ""
            blocks.append(.subheading("Free on every plan"))
            blocks.append(.text("\(list(free))\(more). No plan stands in front of these."))
        }
        blocks.append(.text("CC shows the plan and changes nothing of it."))
        return PageSection(id: "organization-plan", title: "The organization's plan", chip: planChip(entitlement.plan), blocks: blocks)
    }

    /// The plan's name, as the board's glossary says it.
    static func planName(_ plan: AdminRead.Entitlement.Plan) -> String {
        switch plan {
        case .solo: "Solo mode"
        case .team: "Team plan"
        case .lapsed: "Team plan, lapsed"
        }
    }

    static func planChip(_ plan: AdminRead.Entitlement.Plan) -> Chip {
        switch plan {
        case .solo: Chip(text: "Solo mode", tone: .neutral)
        case .team: Chip(text: "Team plan", tone: .primary)
        case .lapsed: Chip(text: "Lapsed", tone: .warning)
        }
    }

    /// A capability of the Team plan in words, from what the board says of each
    /// (pow/commitcycle apps/api/src/entitlement.ts, `TEAM_CAPABILITIES`); one this app does
    /// not know, by the board's name.
    static func capabilityWords(_ capability: String) -> (title: String, line: String?) {
        switch capability {
        case "members-past-the-first": ("Seats past the first", "Members beyond the first person of the organization.")
        case "cross-person-approvals":
            ("Cross-person approvals", "An approval routed to a second person. An agent's approval by its own person stays in Solo mode.")
        case "audit-across-people": ("The audit record across people", "The audit record gathered across more than one person.")
        case "required-check": ("The org-grade required check", "The advisory check promoted to a status check the organization requires.")
        default: (capability, nil)
        }
    }

    /// What is free on every plan in words, by the board's names
    /// (pow/commitcycle apps/api/src/entitlement.ts, `FREE_SURFACES`).
    static func freeWords(_ surface: String) -> String {
        switch surface {
        case "board": "the board"
        case "cycle-start": "cycle start"
        case "grant-issue": "the grants the gate issues"
        case "layer-2-enforcement": "the enforcement on each machine"
        case "layer-3-advisory": "the advisory check"
        case "agent-to-human-approvals": "an agent's approvals by a person"
        case "audit-record": "the audit record"
        default: surface.replacingOccurrences(of: "-", with: " ")
        }
    }

    /// 'a, b and c'.
    private static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        let head = items.dropLast()
        let sentence = head.isEmpty ? last : "\(head.joined(separator: ", ")) and \(last)"
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }
}
