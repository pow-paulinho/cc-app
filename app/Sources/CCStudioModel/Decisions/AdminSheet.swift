import CCBoardView
import Foundation

/// The confirmation sheet of a change of an owner's administration (CC-41): what it changes,
/// where, and that it goes with the person signed in, never this Mac's key; then where the
/// confirmation is, and the board's answer, word for word. A credential the board made is
/// shown once, with Copy.
public enum AdminSheetPresenter {
    /// What every change goes with: the session of the person signed in (CC-37), never the key.
    static func sentAs(_ decider: ProposedWrite.Decider) -> String {
        guard let email = decider.email else { return "The person signed in to CC on this Mac, never this Mac's key" }
        return "\(email), signed in on this Mac, with your own session: never this Mac's key"
    }

    public static func sheet(_ write: ProposedWrite, state: WriteConfirmationState) -> WriteSheet {
        guard let change = write.admin else {
            return WriteSheetPresenter.sheet(write, recorder: nil, state: state)
        }
        let board = write.board
        let words = words(change, board: board)
        var facts = [PageFact(label: "Board", value: board.description), PageFact(label: "Action", value: words.action)]
        facts += words.facts
        facts.append(PageFact(label: "Sent as", value: sentAs(write.decider)))
        let lede =
            "CC sends this to \(board) once, after \(WriteSheetPresenter.confirmation). Nothing is sent before. It is an owner's decision: the board says so if you are not one."
        let status = status(change, board: board, state: state, decider: write.decider)
        let isOver = state.isOver && state != .cancelled
        var sheet = WriteSheet(
            title: words.title, lede: lede, facts: facts, status: status, confirm: isOver ? nil : words.verb,
            cancel: isOver ? "Close" : "Cancel", isBusy: state == .authenticating || state == .sending, canCancel: state != .sending,
            voiceOver: status.map { [$0.text, $0.detail].compactMap { $0 }.joined(separator: " ") } ?? "")
        // As CC-40's moves do: Touch ID is asked only as the person signed in, whose session it goes with.
        sheet.canConfirm = write.canConfirm
        if case .made(let made, let copied) = state {
            sheet.made = self.made(made, copied: copied, board: board, change: change)
        }
        return sheet
    }

    /// The title, the button, the action and the facts of a change.
    static func words(_ change: AdminChange, board: BoardName) -> (title: String, verb: String, action: String, facts: [PageFact]) {
        switch change {
        case .mode(let mode):
            let name = mode == .memory ? "Memory — tasks and records, no zones" : "Governance — zones with owners"
            return (
                "Set the mode to \(mode.rawValue)?", "Set", "Choose how the repository works",
                [
                    PageFact(label: "Mode", value: name),
                    PageFact(label: "From", value: "The next task started: the grant the board signs carries it"),
                ]
            )
        case .failurePolicy(let policy):
            return (
                "Set the failure policy to \(policy.rawValue)?", "Set", "Choose what the hook does when its core cannot answer",
                [
                    PageFact(label: "Policy", value: failurePolicyName(policy)),
                    PageFact(label: "Reaches", value: "Each machine at its next cycle sync"),
                ]
            )
        case .prOpen(let open):
            return (
                open ? "Turn agent pull requests on?" : "Turn agent pull requests off?", open ? "Turn on" : "Turn off",
                "Change the PR policy",
                [
                    PageFact(
                        label: "Agent pull requests",
                        value: open
                            ? "On — a session may push its own task branch, and cc_submit opens the pull request"
                            : "Off — no agent-opened pull requests")
                ]
            )
        case .githubRepo(let repo):
            return (
                "Connect \(repo)?", "Connect", "Change the PR policy's GitHub repository",
                [
                    PageFact(label: "GitHub repository", value: repo),
                    PageFact(label: "Needs", value: "The CommitCycle App installed on it, and its .zones/board.json naming \(board)"),
                ]
            )
        case .prCredential(let name):
            return (
                "Use \(name)?", "Use", "Change the PR policy's credential",
                [PageFact(label: "Credential", value: "\(name): a binding's name, never a secret")]
            )
        case .addProofURL(let label, let url):
            return (
                "Add \(label)?", "Add", "Add where a verifier looks",
                [PageFact(label: "Label", value: label), PageFact(label: "Address", value: url)]
            )
        case .removeProofURL(let label):
            return ("Remove \(label)?", "Remove", "Remove where a verifier looks", [PageFact(label: "Label", value: label)])
        case .proofNotes(let notes):
            return (
                "Change the proof notes?", "Change", "Change the proof settings' note",
                [PageFact(label: "Notes", value: notes.isEmpty ? "None" : notes)]
            )
        case .proofChecks(let checks):
            return (
                "Change the required checks?", "Change", "Change the checks a CI close requires",
                [PageFact(label: "Required checks", value: checks.isEmpty ? "None" : checks.joined(separator: ", "))]
            )
        case .zone(let edit):
            var facts = [PageFact(label: "Zone", value: edit.zone)]
            if let risk = edit.risk { facts.append(PageFact(label: "Risk", value: risk.rawValue)) }
            if let policy = edit.policy { facts.append(PageFact(label: "Default policy", value: policy.rawValue)) }
            if let owner = edit.owner { facts.append(PageFact(label: "Owner", value: owner)) }
            if !edit.addPaths.isEmpty { facts.append(PageFact(label: "Paths added", value: edit.addPaths.joined(separator: ", "))) }
            if !edit.removePaths.isEmpty { facts.append(PageFact(label: "Paths removed", value: edit.removePaths.joined(separator: ", "))) }
            facts.append(
                PageFact(
                    label: "Changes",
                    value: "The board's copy of the zone map: the next cycle sync puts the repository's .zones/zones.yml back over it"))
            return ("Change \(edit.zone)?", "Change", "Change a zone of the board's copy of the zone map", facts)
        case .addMember(let email, let role):
            return (
                "Add \(email)?", "Add", "Add a member to \(board.tenant)",
                [
                    PageFact(label: "Member", value: email),
                    PageFact(label: "Role", value: roleName(role)),
                    PageFact(label: "Then", value: "They prove the address at their first sign-in"),
                ]
            )
        case .memberRole(let member, let role):
            return (
                "Make \(member.email) \(role == .owner ? "an owner" : "a member")?", role == .owner ? "Make owner" : "Make member",
                "Change a member's role in \(board.tenant)",
                [
                    PageFact(label: "Member", value: member.email),
                    PageFact(label: "Role", value: "\(roleName(member.role)), then \(roleName(role).lowercased())"),
                    PageFact(
                        label: "Owners",
                        value: "Add and remove members, change roles and change this organization’s settings"),
                ]
            )
        case .removeMember(let member):
            return (
                "Remove \(member.email)?", "Remove", "Remove a member from \(board.tenant)",
                [
                    PageFact(label: "Member", value: "\(member.email), \(roleName(member.role).lowercased())"),
                    PageFact(
                        label: "Then",
                        value: "They lose access to this board immediately, and every machine they paired is revoked. They have to be added again."),
                ]
            )
        case .revokeMachine(let machine):
            let name = machine.label.isEmpty ? machine.id : machine.label
            return (
                "Revoke \(name)?", "Revoke", "Revoke a machine's key",
                [
                    PageFact(label: "Machine", value: name),
                    PageFact(label: "Then", value: "It stops working immediately and has to pair again"),
                ]
            )
        case .approveCode(let code, _):
            return (
                "Confirm \(code)?", "Confirm", "Confirm a pairing code",
                [
                    PageFact(label: "Code", value: code),
                    PageFact(label: "Then", value: "The machine that shows this code collects a key to \(board)"),
                ]
            )
        case .invite(let label):
            return (
                "Make an invite ticket?", "Make", "Make an invite ticket",
                [
                    PageFact(label: "Machine", value: label),
                    PageFact(label: "Then", value: "cycle connect <ticket> pairs one machine with \(board), once, within ten minutes"),
                ]
            )
        case .connector(let client):
            // CC-82: named after its client, as the console's Welcome names it (clients.ts, `connectorLabel`).
            return (
                "Make a connector for \(client.label)?", "Make", "Make a connector",
                [
                    PageFact(label: "Machine", value: client.connectorLabel(repo: board.repo)),
                    PageFact(label: "Then", value: "A URL that carries a key to \(board): it is listed with the machines, and revoked there"),
                ]
            )
        }
    }

    static func status(
        _ change: AdminChange, board: BoardName, state: WriteConfirmationState, decider: ProposedWrite.Decider = .pairedMac
    ) -> WriteSheetStatus? {
        switch state {
        case .ready(let note):
            return note.map { WriteSheetStatus(tone: .warning, text: $0, detail: nil) }
        case .authenticating:
            return WriteSheetStatus(tone: .busy, text: "Waiting for \(WriteSheetPresenter.confirmation)…", detail: nil)
        case .sending:
            return WriteSheetStatus(tone: .busy, text: "Sending to \(board)…", detail: nil)
        case .done, .changed:
            var note: String?
            if case .changed(let said) = state { note = said }
            return WriteSheetStatus(
                tone: .success, text: "\(board) made the change.", detail: note ?? "The page shows it after the board's next read.")
        case .made(let made, let copied):
            let what = made.kind == .ticket ? "ticket" : "connector"
            return WriteSheetStatus(
                tone: .success, text: "\(board) made the \(what).",
                detail: copied ? "Copied. CC keeps no copy of it." : "It is shown once, here: copy it now. CC keeps no copy of it.")
        case .refused(let http, let message):
            // A session the board no longer takes (CC-37): this Mac is signed out, as for a decision.
            if http == 401, let email = decider.email {
                return WriteSheetStatus(
                    tone: .danger, text: "\(board) no longer takes the session of \(email) on this Mac: sign in again to change it.",
                    detail: message)
            }
            return WriteSheetStatus(tone: .danger, text: "\(board) refused it, in its words:", detail: message)
        case .failed(let message, let sent):
            return WriteSheetStatus(
                tone: sent ? .warning : .danger, text: sent ? "No answer came back that CC can read." : "Nothing was sent.",
                detail: message)
        // CC-39's sign-in state is a plan's person step's: a change is never proposed in it; and
        // CC-62's cycle end is a move's.
        case .cancelled, .signIn, .ran:
            return nil
        }
    }

    /// The credential, once, with what to do with it. A connector made for a client (CC-82) is
    /// shown inside what the client takes, the command or the settings, as the console's Welcome
    /// shows it (clients.ts, `install`), so that one Copy carries it there.
    static func made(_ made: MadeCredential, copied: Bool, board: BoardName, change: AdminChange? = nil) -> WriteSheetMade {
        let copy = copied ? "Copied" : "Copy"
        switch made.kind {
        case .ticket:
            return WriteSheetMade(
                label: "Invite ticket", value: made.value,
                note: "On the machine to pair, paste it in CC's Pair a board, or run cycle connect with it. It works once and expires in ten minutes; until then, anyone who has it can pair a machine with \(board).",
                copy: copy, voiceOver: "Invite ticket for \(board), shown once", copyVoiceOver: "\(copy) the invite ticket")
        case .connector:
            guard case .connector(let client) = change else {
                return WriteSheetMade(
                    label: "Connector URL", value: made.value,
                    note: "This URL carries a key: anyone who has it reads and writes \(board) as this machine. Paste it where the connector goes, and revoke it under Machines when it is done with.",
                    copy: copy, voiceOver: "Connector URL for \(board), shown once", copyVoiceOver: "\(copy) the connector URL")
            }
            let install = client.install(made.value)
            let name = client.connectorLabel(repo: board.repo)
            // The key's warning is Welcome.vue's, step 2, with the machines list the app has.
            return WriteSheetMade(
                label: install.say, value: install.code,
                note: "\(client.reload) This URL carries a key to \(board): keep it in \(client == .other ? "the client" : client.label)'s own settings, never in a file the repository commits. It is listed as “\(name)” under Machines, and revoking it there stops it at once.",
                copy: copy, voiceOver: "The \(install.what) that adds the connector to \(client.label), with its key to \(board), shown once",
                copyVoiceOver: "\(copy) the \(install.what)")
        }
    }

    static func roleName(_ role: AdminRead.Member.Role) -> String {
        role == .owner ? "Owner" : "Member"
    }

    static func failurePolicyName(_ policy: PageView.FailurePolicy.Policy) -> String {
        switch policy {
        case .open: "Open — continue, and say so"
        case .closed: "Closed — deny everything"
        case .reads: "Reads stay open"
        case .journal: "Allow and journal"
        }
    }
}
