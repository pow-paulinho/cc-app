import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// An owner's administration (CC-41): the Settings page made editable, the zone map's change,
/// the Members and Machines pages, the confirmation sheet of each change, a refused change in
/// the board's own words, and a credential the board made, shown once with Copy and nowhere
/// else. Signed out, each page says to sign in and offers nothing.
@Suite @MainActor struct AdminPresenterTests {
    static let context = StudioFixtures.model(StudioState()).context
    static let board = AdminFixtures.board

    func page(_ state: StudioState) throws -> PageScreen {
        try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
    }

    func page(named name: String) throws -> PageScreen {
        try page(try #require(AdminFixtures.state(named: name), "no state \(name)"))
    }

    func section(_ page: PageScreen, _ id: String) throws -> PageSection {
        try #require(page.sections.first { $0.id == id }, "no part \(id) in \(page.sections.map(\.id))")
    }

    func rows(_ section: PageSection) -> [PageRow] {
        section.blocks.flatMap { block -> [PageRow] in
            if case .rows(let rows) = block { return rows }
            return []
        }
    }

    func texts(_ section: PageSection) -> [String] {
        section.blocks.compactMap { block in
            switch block {
            case .text(let text), .empty(let text), .more(let text), .subheading(let text): text
            default: nil
            }
        }
    }

    func forms(_ page: PageScreen) -> [PageForm] {
        page.sections.flatMap(\.blocks).compactMap { block in
            if case .form(let form) = block { return form }
            return nil
        }
    }

    /// Every button that proposes a change: on rows, side by side, and the forms' targets.
    func changes(_ page: PageScreen) -> [DecisionButton] {
        page.sections.flatMap(\.blocks).flatMap { block -> [DecisionButton] in
            switch block {
            case .rows(let rows): rows.flatMap(\.decisions)
            case .writes(let buttons): buttons
            default: []
            }
        }
    }

    // MARK: - The changes and their fields

    @Test func eachChangeIsItsActionAndItsFieldsAndNothingElse() {
        let member = AdminFixtures.members[1]
        let machine = AdminFixtures.machines[0]
        let cases: [(AdminChange, BoardWrite.Action, String)] = [
            (.mode(.memory), .settingsMode, #"{"mode":"memory"}"#),
            (.failurePolicy(.closed), .settingsFailurePolicy, #"{"policy":"closed"}"#),
            (.prOpen(true), .settingsPrPolicy, #"{"pr_open":true}"#),
            (.githubRepo("pow/commitcycle"), .settingsPrPolicy, #"{"github_repo":"pow/commitcycle"}"#),
            (.prCredential("CC_GITHUB_TOKEN"), .settingsPrPolicy, #"{"credential":"CC_GITHUB_TOKEN"}"#),
            (
                .addProofURL(label: "Preview", url: "https://preview.example.com"), .settingsProof,
                #"{"add_url":{"label":"Preview","url":"https://preview.example.com"}}"#
            ),
            (.removeProofURL(label: "Preview"), .settingsProof, #"{"remove_url":"Preview"}"#),
            (.proofNotes("Open the preview."), .settingsProof, #"{"notes":"Open the preview."}"#),
            (.proofChecks(["build", "test"]), .settingsProof, #"{"ci_required":["build","test"]}"#),
            (
                .zone(.init(zone: "schema", risk: .high, policy: .deny, addPaths: ["db/**"])), .zonesEdit,
                #"{"add_paths":["db/**"],"default_policy":"deny","risk":"high","zone":"schema"}"#
            ),
            (.addMember(email: "rita@example.com", role: .owner), .memberAdd, #"{"email":"rita@example.com","role":"owner"}"#),
            (.memberRole(member, role: .owner), .memberRole, #"{"member":"u-ana","role":"owner"}"#),
            (.removeMember(member), .memberRemove, #"{"member":"u-ana"}"#),
            (.revokeMachine(machine), .machineRevoke, #"{"machine":"3f9a1c0b7e42"}"#),
            (.approveCode("KX7P-M3QH", base: nil), .pairApprove, #"{"code":"KX7P-M3QH"}"#),
            (
                .approveCode("KX7P-M3QH", base: "https://dash.commitcycle.com"), .pairApprove,
                #"{"base":"https://dash.commitcycle.com","code":"KX7P-M3QH"}"#
            ),
            (.invite(label: AdminChange.inviteLabel), .pairInvite, #"{"label":"Invited from CC for Mac"}"#),
            // CC-82: named after its client and the repository, as the console's Welcome names it.
            (.connector(.claudeCode), .pairConnector, #"{"label":"Claude Code · commitcycle"}"#),
            (.connector(.other), .pairConnector, #"{"label":"Another MCP client · commitcycle"}"#),
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        for (change, action, fields) in cases {
            let params = AdminFixtures.write(change).params
            #expect(params?.board == "pow/commitcycle" && params?.action == action, "\(change)")
            #expect(String(decoding: (try? encoder.encode(params?.admin)) ?? Data(), as: UTF8.self) == fields, "\(change)")
            #expect(change.isMint == action.isMint, "\(change)")
        }
        #expect(AdminFixtures.write(.mode(.memory)).request == nil)
        // As the person signed in (CC-37), whose session it goes with.
        #expect(AdminFixtures.write(.mode(.memory)).authenticationReason == "set pow/commitcycle's mode to memory as owner@example.com")
        #expect(AdminFixtures.write(.removeMember(member)).authenticationReason == "remove ana@example.com from pow as owner@example.com")
        #expect(AdminFixtures.write(.mode(.memory), signedIn: nil).authenticationReason == "set pow/commitcycle's mode to memory")
    }

    // MARK: - The Settings page

    @Test func signedOutTheSettingsPageSaysSignInAndOffersNoChange() throws {
        let page = try page(named: "settings-signed-out")
        #expect(page.sections.map(\.id) == ["changes", "mode", "failure-policy", "pr-policy", "gates", "proof", "people", "organization-plan"])
        #expect(texts(try section(page, "changes")) == [
            "An owner of pow changes these settings here, signed in to CC on this Mac: Sign in… in CC's menu. This Mac's key reads them and changes none."
        ])
        #expect(changes(page).isEmpty && forms(page).isEmpty)
        // The members and the machines open from the last part, signed in or not.
        #expect(rows(try section(page, "people")).map(\.place) == [.members(Self.board), .machines(Self.board)])
    }

    @Test func signedInEveryOptionTheBoardDoesNotHoldCarriesChoose() throws {
        let page = try page(named: "settings-signed-in")
        #expect(texts(try section(page, "changes")).first?.hasPrefix("Signed in as owner@example.com. Each change opens a confirmation sheet") == true)
        let mode = rows(try section(page, "mode"))
        // The board holds governance: memory carries Choose, governance its chip.
        #expect(mode.map(\.decisions.count) == [1, 0])
        #expect(mode[0].decisions.first?.write == AdminFixtures.write(.mode(.memory)))
        #expect(mode[0].decisions.first?.text == "Choose")
        #expect(mode[0].decisions.first?.voiceOver == "Choose Memory — tasks and records, no zones, on pow/commitcycle")
        let policy = rows(try section(page, "failure-policy"))
        #expect(policy.map(\.decisions.first?.write.admin) == [nil, .failurePolicy(.closed), .failurePolicy(.reads), .failurePolicy(.journal)])
        let pr = rows(try section(page, "pr-policy"))
        #expect(pr.map(\.decisions.first?.write.admin) == [nil, .prOpen(true), nil])
        #expect(forms(page).map(\.id) == ["github-repo", "credential", "add-url", "notes", "checks"])
        // Each address where a verifier looks can be removed, by its label.
        let proof = rows(try section(page, "proof"))
        #expect(proof.filter { $0.id.hasPrefix("url-") }.map(\.decisions.first?.write.admin) == [
            .removeProofURL(label: "Preview"), .removeProofURL(label: "Staging"),
        ])
        #expect(proof.first { $0.id == "url-Preview" }?.decisions.first?.emphasis == .danger)
        // The quality gates are chosen on a task, never here.
        #expect(rows(try section(page, "gates")).allSatisfy(\.decisions.isEmpty))
    }

    @Test func withTheCoreStoppedTheSettingsPageOffersNoChange() throws {
        var state = AdminFixtures.settings(signedIn: true)
        state.coreChanged(.stopped)
        let page = try page(state)
        #expect(changes(page).isEmpty && forms(page).isEmpty)
    }

    /// A refused change: the sheet shows the board's words, and so does the page after it.
    @Test func aRefusedChangeIsShownInTheBoardsWordsOnThePage() throws {
        let page = try page(named: "settings-refused")
        let last = try #require(rows(try section(page, "changes")).first)
        #expect(last.eyebrow == "The last change" && last.title == "Choose how the repository works")
        #expect(last.chip == Chip(text: "Refused", tone: .danger))
        #expect(last.lines == ["pow/commitcycle refused it, in its words: \(AdminFixtures.modeOwnersOnly)"])
        // It says nothing of the decisions this Mac may send.
        #expect(AdminFixtures.settingsRefused().decisions[Self.board] == nil)
    }

    @Test func theRoomsSettingsRowOpensTheSettingsTheMembersAndTheMachines() {
        let row = StudioPresenter.settings(StudioFixtures.commitcycleView())
        #expect(row == LinkRow(text: "Settings · Members · Machines", voiceOver: "Settings, members and machines", place: .settings(Self.board)))
    }

    // MARK: - The zone map

    @Test func theZoneMapChangesOneZoneOfTheBoardsCopy() throws {
        let page = try page(named: "zones-signed-in")
        let change = try section(page, "change-a-zone")
        #expect(texts(change).first?.hasSuffix("A change here is to the board's copy: the next cycle sync puts the repository's .zones/zones.yml back over it.") == true)
        let form = try #require(forms(page).first)
        #expect(form.fields.map(\.id) == ["zone", "risk", "policy", "owner", "add", "remove"])
        #expect(form.proposal([:]) == .incomplete)
        #expect(
            form.proposal(["zone": "schema", "risk": "medium", "add": "db/**"])
                == .write(AdminFixtures.write(.zone(.init(zone: "schema", risk: .medium, addPaths: ["db/**"])))))
        #expect(form.proposal(["zone": "schema", "owner": "nobody"]).problem == "The owner is an email address, as name@example.com.")
        let signedOut = try self.page(PageFixtures.state(.zones, "content"))
        #expect(forms(signedOut).isEmpty)
        #expect(texts(try section(signedOut, "change-a-zone")).first?.hasPrefix("An owner of pow changes the board's copy of the zone map here") == true)
    }

    // MARK: - Members

    @Test func theMembersPageListsWhoBelongsAndOffersAnOwnersChanges() throws {
        let page = try page(named: "members")
        #expect(page.eyebrow == "pow/commitcycle" && page.title == "Members" && page.notice == nil && page.loading == nil)
        let members = try section(page, "members")
        #expect(members.count == "3")
        let list = rows(members)
        #expect(list.map(\.title) == ["owner@example.com", "ana@example.com", "joao@example.com"])
        #expect(list[0].lines == ["Owner", "Joined Mar 2, 2026", "You"])
        #expect(list[0].chip == Chip(text: "Owner", tone: .primary))
        #expect(list[1].decisions.map(\.text) == ["Make owner", "Remove"])
        #expect(list[0].decisions.map(\.text) == ["Make member", "Remove"])
        #expect(list[1].decisions[0].write.admin == .memberRole(AdminFixtures.members[1], role: .owner))
        #expect(list[1].decisions[1].emphasis == .danger && list[1].decisions[0].emphasis == .outline)
        #expect(list.allSatisfy { !$0.voiceOver.isEmpty && $0.voiceOver.contains($0.title) && $0.place == nil })
        let add = try #require(forms(page).first)
        #expect(add.target == .addMember && add.submit == "Add")
        #expect(add.proposal(["email": "rita@example.com"]).write?.admin == .addMember(email: "rita@example.com", role: .member))
        #expect(add.proposal(["email": "rita"]).problem == "Type an email address, as name@example.com.")
    }

    @Test func signedOutTheMembersPageSaysSignInInTheCoresWordsAndOffersNothing() throws {
        let page = try page(named: "members-signed-out")
        #expect(
            page.notice
                == Notice(tone: .info, text: "Sign in to see who belongs to pow: this Mac's key cannot. Choose Sign in… in CC's menu.", button: nil))
        #expect(page.sections.isEmpty && changes(page).isEmpty && forms(page).isEmpty)
        let reading = try self.page(named: "members-reading")
        #expect(reading.loading == RoomLoading(text: "Reading the members of pow from pow/commitcycle…", isBusy: true))
    }

    @Test func aRefusedReadAndARefusedChangeAreShownInTheBoardsWords() throws {
        let refused = try page(named: "members-refused")
        #expect(refused.notice?.tone == .danger && refused.notice?.text == "No such board.")
        #expect(refused.notice?.button?.label == "Retry" && refused.notice?.button?.action == .readAgain(Self.board))
        let change = try page(named: "members-refused-change")
        let last = try #require(rows(try section(change, "changes")).first)
        #expect(last.chip?.text == "Refused" && last.lines == ["pow/commitcycle refused it, in its words: \(AdminFixtures.ownersOnly)"])
        #expect(last.title == "Change a member's role in pow")
    }

    // MARK: - Machines

    @Test func theMachinesPageListsTheMachinesByWhoPairedThemAndOffersRevoke() throws {
        let page = try page(named: "machines")
        let list = rows(try section(page, "machines"))
        #expect(list.map(\.title) == ["CC for Mac · Mac15,6 · 2026-11-30", "cycle connect · build-runner-2", "Cursor · commitcycle"])
        #expect(list[0].lines == ["Paired by owner@example.com, Nov 30, 2026", "Last seen 40\u{00A0}s ago"])
        #expect(list[2].lines == ["Paired by owner@example.com, Dec 20, 2026", "Not seen yet"])
        #expect(list.map { $0.decisions.map(\.text) } == Array(repeating: ["Revoke"], count: 3))
        #expect(list[1].decisions[0].write.admin == .revokeMachine(AdminFixtures.machines[1]))
        let code = try #require(forms(page).first { $0.target == .approveCode })
        // A code is taken as the machine shows it, in any case, with or without its dash.
        #expect(code.proposal(["code": "kx7p m3qh"]).write?.admin == .approveCode("KX7P-M3QH", base: nil))
        #expect(code.proposal(["code": "KX7P-M3Q1"]).problem == "A code is 8 letters and digits, as the machine shows it: XXXX-XXXX.")
        let writes = page.sections.flatMap(\.blocks).compactMap { block -> [DecisionButton]? in
            if case .writes(let buttons) = block { return buttons }
            return nil
        }
        #expect(writes.first?.map(\.text) == ["Make an invite ticket"])
        #expect(writes.first?.map(\.write.admin) == [.invite(label: "Invited from CC for Mac")])
        // CC-82: a connector is made for a client, under Connecting an AI client (GuidedSetupTests).
        let clients = rows(try section(page, "connect"))
        #expect(clients.map { $0.decisions.map(\.write.admin) } == SetupClient.allCases.map { [.connector($0)] })
        // Signed out, nothing is listed or offered.
        let signedOut = try self.page(named: "machines-signed-out")
        #expect(
            signedOut.notice?.text
                == "Sign in to see the machines paired with pow/commitcycle: this Mac's key cannot. Choose Sign in… in CC's menu.")
        #expect(changes(signedOut).isEmpty && forms(signedOut).isEmpty)
        #expect(try section(self.page(named: "machines-empty"), "machines").blocks == [.empty("No machine is paired with pow/commitcycle.")])
    }

    /// The page says a ticket was made, and never what it was.
    @Test func aCredentialMadeIsNeverOnThePage() throws {
        let page = try page(named: "machines-ticket-made")
        let last = try #require(rows(try section(page, "changes")).first)
        #expect(last.lines == ["pow/commitcycle made the ticket. It was shown once, and CC kept no copy of it."])
        var dumped = ""
        dump(page, to: &dumped)
        dump(AdminFixtures.machinesMade(), to: &dumped)
        #expect(!dumped.contains(AdminFixtures.ticket.value))
    }

    @Test func everyRowAndButtonIsReadByVoiceOverAndOpensOnlyPagesOfItsBoard() throws {
        for (name, state) in AdminFixtures.named {
            let page = try page(state)
            #expect(!page.voiceOver.isEmpty, "\(name)")
            for section in page.sections {
                for row in rows(section) {
                    #expect(!row.voiceOver.isEmpty, "\(name): \(row.id)")
                    if let place = row.place { #expect(place.isInApp && place.board == Self.board, "\(name): \(place)") }
                    for button in row.decisions { #expect(!button.voiceOver.isEmpty && button.write.board == Self.board, "\(name)") }
                }
            }
            for form in forms(page) {
                #expect(!form.voiceOver.isEmpty && form.fields.allSatisfy { !$0.label.isEmpty }, "\(name): \(form.id)")
            }
        }
    }

    // MARK: - The forms

    @Test func eachFormProposesOnlyWhatTheCoreWouldSend() {
        let board = Self.board
        func form(_ target: PageForm.Target, _ ids: [String], initial: [String: String] = [:]) -> PageForm {
            PageForm(
                id: "f", board: board, decider: .admin(board, signedIn: AdminFixtures.signedIn), target: target,
                fields: ids.map { PageFormField(id: $0, label: $0, kind: .text(placeholder: ""), initial: initial[$0] ?? "") }, submit: "Go",
                voiceOver: "Go")
        }
        let url = form(.addProofURL, ["label", "url"])
        #expect(url.proposal(["label": "Preview", "url": "http://preview.example.com"]).problem != nil)
        #expect(url.proposal(["label": "Preview", "url": "https://preview.example.com"]).write?.admin == .addProofURL(label: "Preview", url: "https://preview.example.com"))
        #expect(url.proposal(["label": String(repeating: "x", count: 41), "url": "https://a.example"]).problem == "A label is at most 40 characters.")
        let repo = form(.githubRepo, ["repo"])
        #expect(repo.proposal(["repo": "pow/commitcycle"]).write?.admin == .githubRepo("pow/commitcycle"))
        #expect(repo.proposal(["repo": "pow"]).problem == "Type the repository as owner/name.")
        let credential = form(.prCredential, ["credential"])
        #expect(credential.proposal(["credential": "CC_GITHUB_TOKEN"]).write?.admin == .prCredential("CC_GITHUB_TOKEN"))
        #expect(credential.proposal(["credential": "ghp_secret"]).problem?.hasPrefix("A binding's name starts with CC_") == true)
        let notes = form(.proofNotes, ["notes"], initial: ["notes": "Old"])
        #expect(notes.proposal([:]) == .incomplete)
        #expect(notes.proposal(["notes": ""]).write?.admin == .proofNotes(""))
        let checks = form(.proofChecks, ["checks"], initial: ["checks": "build"])
        #expect(checks.proposal([:]) == .incomplete)
        #expect(checks.proposal(["checks": "build, test ,"]).write?.admin == .proofChecks(["build", "test"]))
        #expect(checks.proposal(["checks": (1...11).map(String.init).joined(separator: ",")]).problem == "At most 10 checks.")
    }

    // MARK: - The sheets

    @Test func eachSheetSaysWhatChangesWhereAndThatItGoesAsThePersonSignedIn() throws {
        for fixture in AdminFixtures.sheets {
            let sheet = fixture.screen
            #expect(sheet.facts.first == PageFact(label: "Board", value: "pow/commitcycle"), "\(fixture.name)")
            #expect(sheet.facts.last?.label == "Sent as", "\(fixture.name)")
            #expect(sheet.lede.hasPrefix("CC sends this to pow/commitcycle once, after Touch ID or your Mac's password."), "\(fixture.name)")
            #expect(!sheet.title.isEmpty && sheet.cancel.count > 0, "\(fixture.name)")
        }
        let remove = try #require(AdminFixtures.sheets.first { $0.name == "admin-remove-member" }).screen
        #expect(remove.title == "Remove joao@example.com?" && remove.confirm == "Remove")
        #expect(remove.facts.map(\.label) == ["Board", "Action", "Member", "Then", "Sent as"])
        let refused = try #require(AdminFixtures.sheets.first { $0.name == "admin-member-role-refused" }).screen
        #expect(refused.status == WriteSheetStatus(tone: .danger, text: "pow/commitcycle refused it, in its words:", detail: AdminFixtures.ownersOnly))
        #expect(refused.confirm == nil && refused.cancel == "Close")
        let note = try #require(AdminFixtures.sheets.first { $0.name == "admin-add-member" }).screen
        #expect(note.status?.detail == "rita@example.com is already a member here, so nothing changed.")
        let signedOut = try #require(AdminFixtures.sheets.first { $0.name == "admin-confirm-code-signed-out" }).screen
        #expect(signedOut.status?.text == "Nothing was sent." && signedOut.status?.detail?.hasPrefix("Sign in to confirm a pairing code") == true)
    }

    @Test func aTicketMadeIsShownOnceWithCopyAndTheSheetsWordsSaySo() throws {
        let made = try #require(AdminFixtures.sheets.first { $0.name == "admin-ticket-made" }).screen
        let shown = try #require(made.made)
        #expect(shown.label == "Invite ticket" && shown.value == AdminFixtures.ticket.value && shown.copy == "Copy")
        #expect(!shown.voiceOver.contains(shown.value))
        #expect(made.status?.detail == "It is shown once, here: copy it now. CC keeps no copy of it.")
        #expect(made.confirm == nil && made.cancel == "Close")
        // CC-82: a connector made for Cursor, inside the settings Cursor takes, and copied.
        let copied = try #require(AdminFixtures.sheets.first { $0.name == "admin-connector-copied" }).screen
        #expect(copied.made?.copy == "Copied" && copied.made?.copyVoiceOver == "Copied the settings")
        #expect(copied.made?.label == "Add it by hand to ~/.cursor/mcp.json — your own file, not the repository’s .cursor/mcp.json:")
        // A sheet of any other kind shows none.
        #expect(AdminFixtures.sheets.filter { !$0.name.hasSuffix("-made") && !$0.name.hasSuffix("-copied") }.allSatisfy { $0.screen.made == nil })
        #expect(WriteFixtures.all.allSatisfy { $0.screen.made == nil })
    }
}
