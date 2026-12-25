import CCBoardView
import Foundation

/// The Members and Machines pages (CC-41): what the core read with the person's session, and
/// the changes an owner makes there, each through the confirmation sheet, behind Touch ID,
/// once. Signed out, each says to sign in and offers nothing; the board's refusal is shown in
/// its own words. A credential the board made never reaches a page: the sheet that made it
/// shows it once.
public enum AdminPagePresenter {
    /// The page of a place, or nil for a place that is neither page.
    public static func screen(_ place: Place, state: StudioState, around: PagePresenter.Around, context: StudioContext) -> PageScreen? {
        switch place {
        case .members(let board): members(board, held: state.admin[board], around: around, context: context)
        case .machines(let board): machines(board, held: state.admin[board], around: around, context: context)
        default: nil
        }
    }

    // MARK: - Members

    static func members(_ board: BoardName, held: BoardAdmin?, around: PagePresenter.Around, context: StudioContext) -> PageScreen {
        let place = Place.members(board)
        let answer = held?.members
        let admin = around.admin
        let header = PagePresenter.header(place, facts: nil)
        var sections: [PageSection] = []
        var empty: PageEmpty?
        if answer?.status == .read, let rows = answer?.members {
            sections.append(changesSection(board, admin: admin, on: .members, what: "who belongs to \(board.tenant)"))
            if rows.rows.isEmpty {
                empty = PageEmpty(title: "No members listed", text: "\(board) lists no members of \(board.tenant).")
            } else {
                var blocks: [PageBlock] = [.rows(rows.rows.map { memberRow($0, board: board, admin: admin, context: context) })]
                if rows.leftOut > 0 { blocks.append(.more("\(StudioPresenter.number(rows.leftOut, context)) more not listed here")) }
                if let seats = answer?.seats {
                    blocks.append(.facts([PageFact(label: "Seats", value: StudioPresenter.number(seats, context), voiceOver: "Seats, as the board counts them: \(seats)")]))
                }
                sections.append(PageSection(id: "members", title: "Members", count: StudioPresenter.number(rows.total, context), blocks: blocks))
            }
            if admin.offersChanges {
                sections.append(
                    PageSection(
                        id: "add-a-member", title: "Adding a member",
                        blocks: [
                            .text("They prove the address at their first sign-in. An owner adds and removes members, changes roles and changes this organization's settings."),
                            .form(
                                PageForm(
                                    id: "add-member", board: board, decider: admin.decider(on: board), target: .addMember,
                                    fields: [
                                        PageFormField(id: "email", label: "Email", kind: .text(placeholder: "name@example.com")),
                                        PageFormField(
                                            id: "role", label: "Role",
                                            kind: .choice([PageFormChoice(id: "member", label: "Member"), PageFormChoice(id: "owner", label: "Owner")]),
                                            initial: "member"),
                                    ], submit: "Add", voiceOver: "Add a member to \(board.tenant)")),
                        ]))
            }
        }
        return page(
            place, header: header, answer: answer, around: around, sections: sections, empty: empty,
            reading: "Reading the members of \(board.tenant) from \(board)…", context: context)
    }

    static func memberRow(_ member: AdminRead.Member, board: BoardName, admin: PageAdmin, context: StudioContext) -> PageRow {
        let role = AdminSheetPresenter.roleName(member.role)
        var lines = [role]
        if let joined = member.joined.flatMap({ day($0, context: context) }) { lines.append("Joined \(joined)") }
        let isYou = admin.person.map { $0.caseInsensitiveCompare(member.email) == .orderedSame } ?? false
        if isYou { lines.append("You") }
        var decisions: [DecisionButton] = []
        if admin.offersChanges {
            let other: AdminRead.Member.Role = member.role == .owner ? .member : .owner
            decisions.append(
                DecisionButton(
                    text: other == .owner ? "Make owner" : "Make member",
                    voiceOver: "Make \(member.email) \(other == .owner ? "an owner" : "a member") of \(board.tenant)",
                    write: admin.write(board, .memberRole(member, role: other))))
            decisions.append(
                DecisionButton(
                    text: "Remove", voiceOver: "Remove \(member.email) from \(board.tenant)",
                    write: admin.write(board, .removeMember(member))))
        }
        return PageRow(
            id: member.userId, title: member.email, lines: lines,
            chip: Chip(text: role, tone: member.role == .owner ? .primary : .neutral),
            voiceOver: "\(member.email), \(lines.joined(separator: ", ").lowercased())", decisions: decisions)
    }

    // MARK: - Machines

    static func machines(_ board: BoardName, held: BoardAdmin?, around: PagePresenter.Around, context: StudioContext) -> PageScreen {
        let place = Place.machines(board)
        let answer = held?.machines
        let admin = around.admin
        let header = PagePresenter.header(place, facts: nil)
        // Who paired each, by address, when the members were read too.
        let names = Dictionary(
            (held?.members?.members?.rows ?? []).map { ($0.userId, $0.email) }, uniquingKeysWith: { first, _ in first })
        var sections: [PageSection] = []
        var empty: PageEmpty?
        if answer?.status == .read, let rows = answer?.machines {
            sections.append(changesSection(board, admin: admin, on: .machines, what: "the machines paired with \(board)"))
            if rows.rows.isEmpty {
                sections.append(PageSection(id: "machines", title: "Machines", count: "0", blocks: [.empty("No machine is paired with \(board).")]))
            } else {
                var blocks: [PageBlock] = [
                    .rows(rows.rows.map { machineRow($0, board: board, admin: admin, names: names, context: context) })
                ]
                if rows.leftOut > 0 { blocks.append(.more("\(StudioPresenter.number(rows.leftOut, context)) more not listed here")) }
                sections.append(PageSection(id: "machines", title: "Machines", count: StudioPresenter.number(rows.total, context), blocks: blocks))
            }
            if admin.offersChanges {
                sections.append(
                    PageSection(
                        id: "confirm-a-code", title: "Confirming a pairing code",
                        blocks: [
                            .text("A machine pairing with \(board) shows a code, as cycle connect does. Confirm it here, and the board hands that machine a key."),
                            .form(
                                PageForm(
                                    id: "approve-code", board: board, decider: admin.decider(on: board), target: .approveCode,
                                    fields: [PageFormField(id: "code", label: "Code", kind: .text(placeholder: "XXXX-XXXX"))],
                                    submit: "Confirm", voiceOver: "Confirm a pairing code for \(board)")),
                        ]))
                sections.append(
                    PageSection(
                        id: "invite", title: "Inviting a machine",
                        blocks: [
                            .text("An invite ticket pairs one machine with cycle connect, once, within ten minutes. A connector is a URL that carries a key, listed here with the machines. Either is shown once, with Copy: CC keeps no copy of it."),
                            .writes([
                                DecisionButton(
                                    text: "Make an invite ticket", voiceOver: "Make an invite ticket for \(board)",
                                    write: admin.write(board, .invite(label: AdminChange.inviteLabel))),
                                DecisionButton(
                                    text: "Make a connector", voiceOver: "Make a connector for \(board)",
                                    write: admin.write(board, .connector(label: AdminChange.connectorLabel))),
                            ]),
                        ]))
            }
        }
        if answer?.status == .read, answer?.machines == nil {
            empty = PageEmpty(title: "No machines listed", text: "\(board) answered no list of its machines.")
        }
        return page(
            place, header: header, answer: answer, around: around, sections: sections, empty: empty,
            reading: "Reading the machines paired with \(board)…", context: context)
    }

    static func machineRow(
        _ machine: AdminRead.Machine, board: BoardName, admin: PageAdmin, names: [String: String], context: StudioContext
    ) -> PageRow {
        let title = machine.label.isEmpty ? "A machine" : machine.label
        var lines: [String] = []
        let by = machine.pairedBy.map { names[$0] ?? $0 }
        let at = machine.pairedAt.flatMap { day($0, context: context) }
        switch (by, at) {
        case (let by?, let at?): lines.append("Paired by \(by), \(at)")
        case (let by?, nil): lines.append("Paired by \(by)")
        case (nil, let at?): lines.append("Paired \(at)")
        case (nil, nil): break
        }
        if let seen = machine.lastSeenAt.flatMap(PairingPresenter.date) {
            lines.append("Last seen \(StudioPresenter.ago(seen, context: context))")
        } else {
            lines.append("Not seen yet")
        }
        var decisions: [DecisionButton] = []
        if admin.offersChanges {
            decisions.append(
                DecisionButton(
                    text: "Revoke", voiceOver: "Revoke \(title), a machine of \(board)",
                    write: admin.write(board, .revokeMachine(machine))))
        }
        return PageRow(
            id: machine.id, eyebrow: machine.id, title: title, lines: lines,
            voiceOver: "\(title). \(lines.joined(separator: ". ")).", decisions: decisions)
    }

    // MARK: - The page

    /// The first part of a page an owner changes: who changes it, and how the last change ended.
    static func changesSection(_ board: BoardName, admin: PageAdmin, on page: AdminChange.Page, what: String) -> PageSection {
        var blocks: [PageBlock] = [.text(PagePresenter.changesText(board, admin: admin, what: what))]
        if let last = PagePresenter.lastChange(admin, board: board, on: page) { blocks.append(.rows([last])) }
        return PageSection(id: "changes", title: "Changing \(what)", blocks: blocks)
    }

    /// A page from the core's answer: its notice, while it holds nothing to list, says why.
    static func page(
        _ place: Place, header: (eyebrow: String, title: String, what: String), answer: AdminRead.Answer?, around: PagePresenter.Around,
        sections: [PageSection], empty: PageEmpty?, reading: String, context: StudioContext
    ) -> PageScreen {
        let board = place.board
        let retry = board.map { NoticeButton(label: "Retry", action: .readAgain($0), isBusy: around.asked) }
        var notice: Notice?
        var loading: RoomLoading?
        if !around.core.isRunning {
            notice = Notice(tone: .warning, text: "CC's core is not running, so nothing here is read or changed until it runs.", button: nil)
        } else {
            switch answer?.status {
            case nil:
                loading = RoomLoading(text: reading, isBusy: true)
            case .read:
                break
            case .signedOut:
                // CC-37's sign-in is in CC's menu.
                let said = answer?.message ?? "Sign in to CC on this Mac to see this page."
                notice = Notice(tone: .info, text: "\(said) Choose \(AccountPresenter.menuSignIn) in CC's menu.", button: nil)
            case .refused:
                // The board's own words.
                notice = Notice(tone: .danger, text: answer?.message ?? "The board refused it.", button: retry)
            case .failed:
                notice = Notice(tone: .warning, text: answer?.message ?? "No answer came back that CC can read.", button: retry)
            }
        }
        return PageScreen(
            place: place, back: PagePresenter.back(to: around.under), eyebrow: header.eyebrow, title: header.title,
            voiceOver: "\(header.eyebrow). \(header.title)", lastRead: nil, chips: [], notice: notice, loading: loading,
            empty: around.core.isRunning ? empty : nil, console: nil, sections: around.core.isRunning ? sections : [])
    }

    /// A day in the context's locale and time zone, from an ISO 8601 time.
    static func day(_ text: String, context: StudioContext) -> String? {
        guard let date = PairingPresenter.date(text) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = context.locale
        formatter.timeZone = context.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
