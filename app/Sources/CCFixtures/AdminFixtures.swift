import CCBoardView
import CCStudioModel
import Foundation

/// An owner's administration in each state the task names (CC-41), with fixture data: the
/// Settings page and the zone map signed in, the Members and Machines pages signed out,
/// reading, listed and refused, and the confirmation sheet of each kind of change, a refused
/// one and a credential made, shown once. The credentials here are made up and say so: no
/// fixture holds one the board made. Foundation only, so that the tests on Linux read the
/// same pages and sheets as the pictures.
public enum AdminFixtures {
    public static let board = StudioFixtures.commitcycle
    /// Who is signed in, in the signed-in states, by address.
    public static let person = "owner@example.com"
    /// Who is signed in, as the app's Account holds them (CC-37): an owner of pow.
    public static let signedIn = WriteFixtures.person

    /// The board's refusal of a member's change, word for word (pow/commitcycle
    /// apps/api/src/routes/identity.ts, as the stub board records it).
    public static let ownersOnly = "Changing a member’s role is an owner’s decision — ask an owner of this organization."
    public static let modeOwnersOnly = "The repository mode is an owner’s decision — ask an owner of this organization."

    public static let members = [
        AdminRead.Member(userId: "u-owner", email: person, role: .owner, joined: "2026-03-02T09:00:00.000Z"),
        AdminRead.Member(userId: "u-ana", email: "ana@example.com", role: .member, joined: "2026-06-18T14:30:00.000Z"),
        AdminRead.Member(userId: "u-joao", email: "joao@example.com", role: .member, joined: "2026-11-30T08:15:00.000Z"),
    ]

    public static let machines = [
        AdminRead.Machine(
            id: "3f9a1c0b7e42", label: "CC for Mac · Mac15,6 · 2026-11-30", pairedBy: "u-owner", pairedAt: "2026-11-30T00:53:20.000Z",
            lastSeenAt: StudioFixtures.iso(-40)),
        AdminRead.Machine(
            id: "a81d44e09c5f", label: "cycle connect · build-runner-2", pairedBy: "u-ana", pairedAt: "2026-12-01T10:00:00.000Z",
            lastSeenAt: StudioFixtures.iso(-3 * 3600)),
        AdminRead.Machine(id: "0c5e7b19d2aa", label: "Cursor · commitcycle", pairedBy: "u-owner", pairedAt: "2026-12-20T16:45:00.000Z"),
    ]

    public static let membersRead = AdminRead.Answer(
        board: board.description, list: .members, status: .read, members: BoardView.Rows(rows: members), seats: 3)
    public static let machinesRead = AdminRead.Answer(
        board: board.description, list: .machines, status: .read, machines: BoardView.Rows(rows: machines))

    // MARK: - The pages

    /// Every page state, by name, in the order the catalog draws them.
    public static var named: [(name: String, state: StudioState)] {
        [
            ("settings-signed-in", settings(signedIn: true)),
            ("settings-signed-out", settings(signedIn: false)),
            ("settings-refused", settingsRefused()),
            ("zones-signed-in", zones()),
            ("members-reading", page(.members(board), signedIn: true)),
            ("members-signed-out", page(.members(board), signedIn: false, answers: [signedOut(.members)])),
            ("members", page(.members(board), signedIn: true, answers: [membersRead])),
            ("members-refused-change", membersRefusedChange()),
            ("members-refused", page(.members(board), signedIn: true, answers: [refused(.members)])),
            ("machines", page(.machines(board), signedIn: true, answers: [machinesRead, membersRead])),
            ("machines-empty", page(.machines(board), signedIn: true, answers: [machinesEmpty, membersRead])),
            ("machines-signed-out", page(.machines(board), signedIn: false, answers: [signedOut(.machines)])),
            ("machines-ticket-made", machinesMade()),
            // CC-82: the guided setup, where Make a connector was.
            ("machines-connect", machinesSetup(.connect)),
            ("machines-waiting", machinesSetup(.waiting)),
            ("machines-wait-stopped", machinesSetup(.stopped)),
            ("machines-connected", machinesSetup(.connected)),
            ("machines-setup-wrote", machinesSetup(.wrote)),
            ("machines-setup-not-found", machinesSetup(.notFound)),
            // CC-42: the organization's plan on the Settings page, read with the person's session.
            ("settings-plan", settingsPlan(planRead)),
            ("settings-plan-lapsed", settingsPlan(lapsedRead)),
            ("settings-plan-refused", settingsPlan(refused(.entitlement))),
        ]
    }

    /// A page state by name.
    public static func state(named name: String) -> StudioState? {
        named.first { $0.name == name }?.state
    }

    /// The Settings page as read, with a person signed in or not.
    public static func settings(signedIn: Bool) -> StudioState {
        var state = PageFixtures.state(.settings, "content")
        if signedIn { state.signedIn = Self.signedIn }
        return state
    }

    /// The Settings page once the board refused a change of the mode, in its words.
    public static func settingsRefused() -> StudioState {
        var state = settings(signedIn: true)
        state.wrote(write(.mode(.memory)), .refused(http: 403, message: modeOwnersOnly))
        return state
    }

    /// The zone map as read, with a person signed in.
    public static func zones() -> StudioState {
        var state = PageFixtures.state(.zones, "content")
        state.signedIn = signedIn
        return state
    }

    /// The Members page once the board refused a change of a role, in its words.
    public static func membersRefusedChange() -> StudioState {
        var state = page(.members(board), signedIn: true, answers: [membersRead])
        state.wrote(write(.memberRole(members[1], role: .owner)), .refused(http: 403, message: ownersOnly))
        return state
    }

    /// The Machines page once the board made an invite ticket: the page says it was made,
    /// and never what it was.
    public static func machinesMade() -> StudioState {
        var state = page(.machines(board), signedIn: true, answers: [machinesRead, membersRead])
        state.wrote(write(.invite(label: AdminChange.inviteLabel)), .made(ticket))
        // The lists read again after it.
        state.receivedAdmin(machinesRead)
        state.receivedAdmin(membersRead)
        return state
    }

    // MARK: - The guided setup (CC-82)

    /// The connector made for Claude Code, as the machines list shows it before its first call:
    /// its id is ``connector``'s machine.
    public static let setupMachine = AdminRead.Machine(
        id: "dac5f172e138", label: "Claude Code · commitcycle", pairedBy: "u-owner", pairedAt: StudioFixtures.iso(-120))
    /// The same once the board saw it call.
    public static let setupMachineCalled = AdminRead.Machine(
        id: "dac5f172e138", label: "Claude Code · commitcycle", pairedBy: "u-owner", pairedAt: StudioFixtures.iso(-120),
        lastSeenAt: StudioFixtures.iso(-30))

    /// The machines list with the connector, called or not.
    public static func machinesWithConnector(called: Bool) -> AdminRead.Answer {
        AdminRead.Answer(
            board: board.description, list: .machines, status: .read,
            machines: BoardView.Rows(rows: [called ? setupMachineCalled : setupMachine] + machines))
    }

    /// What a setup wrote: nothing, while the board's map holds no zone.
    public static let setupEmpty = SetupRead.Answer(board: board.description, status: .read, zones: 0, files: BoardView.Rows(rows: []))
    /// What a setup wrote, as the board renders it from a map of two zones (pow/commitcycle
    /// apps/api/src/setup-files.ts, cut short here).
    public static let setupWrote = SetupRead.Answer(
        board: board.description, status: .read, zones: 2,
        files: BoardView.Rows(rows: [
            SetupRead.File(
                path: ".zones/zones.yml",
                content: """
                    # CC zone map — the parts of this codebase that are dangerous to touch.
                    # Everything not listed here is unprotected: no approval needed inside a task.

                    version: 1

                    zones:
                      - id: schema
                        name: "Database schema"
                        risk: medium
                        owner: owner@example.com
                        paths:
                          - "apps/api/migrations/**"
                        default_policy: read-only

                      - id: secrets
                        name: "Deploy secrets"
                        risk: high
                        owner: owner@example.com
                        secrets: true
                        paths:
                          - "infra/secrets/**"
                        default_policy: deny
                    """),
            SetupRead.File(
                path: ".zones/board.json",
                content: """
                    {
                      "api_url": "https://dash.commitcycle.com",
                      "tenant": "pow",
                      "repo": "commitcycle"
                    }
                    """),
            SetupRead.File(
                path: "AGENTS.md",
                content: """
                    <!-- cc:begin -->
                    ## CommitCycle

                    This repository answers to the board `pow/commitcycle` at https://dash.commitcycle.com.

                    ### Protected zones

                    - **Database schema** (`schema`, read-only): apps/api/migrations/**
                    - **Deploy secrets** (`secrets`, deny): infra/secrets/**
                    <!-- cc:end -->
                    """),
        ]))
    /// What a board whose service predates GET setup answers, in the core's words.
    public static let setupNotFound = SetupRead.Answer(
        board: board.description, status: .notFound, message: "pow/commitcycle does not show what a setup wrote: its service predates it.")

    /// The guided setup's states on the Machines page.
    public enum SetupStage {
        /// The client to choose, and nothing written yet.
        case connect
        /// The connector made for Claude Code, waiting for its first call.
        case waiting
        /// The wait stopped after its limit.
        case stopped
        /// The connector called: the prompt that runs the setup.
        case connected
        /// The setup ran: what it wrote.
        case wrote
        /// A board whose service predates GET setup.
        case notFound
    }

    /// The Machines page at a stage of the guided setup, as the state gets there: the connector
    /// made through its sheet, the lists read again, the wait's reads and the setup's.
    public static func machinesSetup(_ stage: SetupStage) -> StudioState {
        var state = page(.machines(board), signedIn: true, answers: [machinesRead, membersRead])
        guard stage != .connect, stage != .notFound else {
            state.receivedSetup(stage == .notFound ? setupNotFound : setupEmpty)
            return state
        }
        state.receivedSetup(setupEmpty)
        state.wrote(write(.connector(.claudeCode)), .made(connector))
        state.receivedAdmin(machinesWithConnector(called: false))
        state.receivedAdmin(membersRead)
        _ = state.setupReads(at: StudioFixtures.now.addingTimeInterval(-120))
        switch stage {
        case .stopped:
            // No call came within the limit.
            _ = state.setupReads(at: StudioFixtures.now.addingTimeInterval(GuidedSetup.limit))
        case .connected, .wrote:
            state.receivedAdmin(machinesWithConnector(called: true))
            if stage == .wrote { state.receivedSetup(setupWrote) }
        default:
            break
        }
        return state
    }

    static let machinesEmpty = AdminRead.Answer(
        board: board.description, list: .machines, status: .read, machines: BoardView.Rows(rows: []))

    static func signedOut(_ list: AdminRead.List) -> AdminRead.Answer {
        let message =
            switch list {
            case .members: "Sign in to see who belongs to \(board.tenant): this Mac's key cannot."
            case .machines: "Sign in to see the machines paired with \(board): this Mac's key cannot."
            case .entitlement: "Sign in to see \(board.tenant)'s plan: the board shows it to a person, never to this Mac's key."
            }
        return AdminRead.Answer(board: board.description, list: list, status: .signedOut, message: message)
    }

    static func refused(_ list: AdminRead.List) -> AdminRead.Answer {
        AdminRead.Answer(board: board.description, list: list, status: .refused, http: 404, message: "No such board.")
    }

    /// A page of the board's administration, over its room, with the core's answers.
    public static func page(_ place: Place, signedIn: Bool, answers: [AdminRead.Answer] = []) -> StudioState {
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: board)
        state.open(.settings(board))
        state.open(place)
        if signedIn { state.signedIn = Self.signedIn }
        for answer in answers { state.receivedAdmin(answer) }
        return state
    }

    // MARK: - The organization's plan (CC-42)

    /// The Team plan's capabilities, in the board's order (pow/commitcycle apps/api/src/entitlement.ts).
    public static let capabilities = ["members-past-the-first", "cross-person-approvals", "audit-across-people", "required-check"]
    /// What is free on every plan, by the board's names.
    public static let freeSurfaces = [
        "board", "cycle-start", "grant-issue", "layer-2-enforcement", "layer-3-advisory", "agent-to-human-approvals", "audit-record",
    ]

    /// The organization's plan as the board answers a person: the Team plan, or lapsed, with the
    /// board's notice word for word.
    public static func entitlement(_ plan: AdminRead.Entitlement.Plan) -> AdminRead.Entitlement {
        AdminRead.Entitlement(
            plan: plan, team: BoardView.Rows(rows: capabilities.map { AdminRead.Entitlement.Capability(capability: $0, open: plan == .team) }),
            free: BoardView.Rows(rows: freeSurfaces), notice: plan == .lapsed ? lapseNotice : nil)
    }

    /// The board's banner on a lapse (entitlement.ts, `notice`).
    public static let lapseNotice = AdminRead.Entitlement.Notice(
        headline: "The Team plan on this organization has lapsed.",
        changed:
            "Closed until it is paid again: seats past the first, cross-person approvals, the audit record gathered across more than one person, and the org-grade required check.",
        unchanged:
            "Everything Solo mode includes keeps working and is free: the board, cycle start, the grants already issued — which run to their own expiry — and the enforcement on your machine, which has never asked this board for permission and does not now.",
        action: "Renew the Team plan to reopen them. Your tasks, specs, decisions, playbooks and audit records stay exactly where they are.")

    /// What the board answers a machine's key for the plan, on purpose (routes/board-reads.ts:389-393).
    public static let planRefusal =
        "The plan is a person’s to read — sign in. A machine token is refused here on purpose: nothing may carry billing state down to where the hook reads (D-10)."

    public static let planRead = AdminRead.Answer(board: board.description, list: .entitlement, status: .read, entitlement: entitlement(.team))
    public static let lapsedRead = AdminRead.Answer(board: board.description, list: .entitlement, status: .read, entitlement: entitlement(.lapsed))

    /// The Settings page with a person signed in, and the core's answer for the plan.
    public static func settingsPlan(_ answer: AdminRead.Answer) -> StudioState {
        var state = settings(signedIn: true)
        state.receivedAdmin(answer)
        return state
    }

    // MARK: - The sheets

    /// A made-up invite ticket, which says it is one: the sheet's picture shows it.
    public static let ticket = MadeCredential(kind: .ticket, value: "pair_fixture_not_a_real_ticket", expiresAt: "2026-12-25T12:10:00.000Z")
    /// A made-up connector, which says it is one, with its machine id (CC-82): the first 12 hex
    /// digits of the SHA-256 of `ccm_fixture_not_a_real_key`, as the core's fixture has it.
    public static let connector = MadeCredential(
        kind: .connector, value: "https://dash.commitcycle.com/v1/mcp/ccm_fixture_not_a_real_key", machine: "dac5f172e138")

    /// A change made as the person signed in, or with no one signed in.
    public static func write(_ change: AdminChange, signedIn person: SignedInPerson? = AdminFixtures.signedIn) -> ProposedWrite {
        ProposedWrite(board: board, admin: change, decider: .admin(board, signedIn: person))
    }

    /// What the board answers a session it no longer takes (CC-37's stub board, as identity.ts:45-111 says it).
    public static let sessionEnded = "That session is not valid any more. Sign in again."

    /// Every sheet, in the order the catalog draws them.
    public static let sheets: [WriteFixtures.State] = [
        WriteFixtures.State(name: "admin-mode", write: write(.mode(.memory)), recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "admin-mode-refused", write: write(.mode(.memory)), recorder: nil, state: .refused(http: 403, message: modeOwnersOnly)),
        WriteFixtures.State(
            name: "admin-zone", write: write(.zone(.init(zone: "core", risk: .high, addPaths: ["core/src/**"]))), recorder: nil,
            state: .ready(note: nil)),
        WriteFixtures.State(
            name: "admin-add-member", write: write(.addMember(email: "rita@example.com", role: .member)), recorder: nil,
            state: .changed(note: "rita@example.com is already a member here, so nothing changed.")),
        WriteFixtures.State(
            name: "admin-member-role-refused", write: write(.memberRole(members[1], role: .owner)), recorder: nil,
            state: .refused(http: 403, message: ownersOnly)),
        WriteFixtures.State(name: "admin-remove-member", write: write(.removeMember(members[2])), recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(name: "admin-revoke-machine", write: write(.revokeMachine(machines[1])), recorder: nil, state: .authenticating),
        WriteFixtures.State(
            name: "admin-confirm-code", write: write(.approveCode("KX7P-M3QH", base: nil)), recorder: nil, state: .sending),
        WriteFixtures.State(
            name: "admin-confirm-code-signed-out", write: write(.approveCode("KX7P-M3QH", base: nil), signedIn: nil), recorder: nil,
            state: .failed(message: "Sign in to confirm a pairing code: this Mac's key cannot, so nothing was sent.", sent: false)),
        WriteFixtures.State(name: "admin-invite", write: write(.invite(label: AdminChange.inviteLabel)), recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "admin-ticket-made", write: write(.invite(label: AdminChange.inviteLabel)), recorder: nil, state: .made(ticket, copied: false)),
        // CC-82: a connector for a client, then shown once inside what the client takes.
        WriteFixtures.State(name: "admin-connector", write: write(.connector(.claudeCode)), recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "admin-connector-made", write: write(.connector(.claudeCode)), recorder: nil, state: .made(connector, copied: false)),
        WriteFixtures.State(
            name: "admin-connector-copied", write: write(.connector(.cursor)), recorder: nil, state: .made(connector, copied: true)),
        WriteFixtures.State(
            name: "admin-session-ended", write: write(.mode(.memory)), recorder: nil, state: .refused(http: 401, message: sessionEnded)),
    ]
}
