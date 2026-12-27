import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// The guided setup on the Machines page (CC-82), as the console's Welcome walks it: the client, a
/// connector named after it, made through the sheet and shown there once inside what the client
/// takes, the wait for its first call, the prompt that runs the setup, and what the setup wrote.
/// The connector's URL is never in the state or on a page: only its machine id, which is not
/// secret, is kept.
@Suite @MainActor struct GuidedSetupTests {
    static let context = StudioFixtures.model(StudioState()).context
    static let board = AdminFixtures.board
    static let url = AdminFixtures.connector.value
    static let token = "ccm_fixture_not_a_real_key"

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

    func snippets(_ section: PageSection) -> [PageSnippet] {
        section.blocks.compactMap { block in
            if case .snippet(let snippet) = block { return snippet }
            return nil
        }
    }

    func buttons(_ section: PageSection) -> [PageButton] {
        section.blocks.compactMap { block in
            if case .button(let button) = block { return button }
            return nil
        }
    }

    // MARK: - The clients, in the console's words

    @Test func theClientsAreTheConsolesInItsOrderEachWithWhatItTakes() {
        #expect(SetupClient.allCases.map(\.rawValue) == ["claude-code", "cursor", "vscode", "windsurf", "codex", "other"])
        #expect(SetupClient.allCases.map(\.label) == ["Claude Code", "Cursor", "VS Code", "Windsurf", "Codex", "Another MCP client"])
        #expect(SetupClient.allCases.allSatisfy { !$0.hint.isEmpty && !$0.reload.isEmpty })
        // clients.ts, each install's first way that is text to paste, with the URL in it.
        let url = "https://dash.commitcycle.com/v1/mcp/ccm_0123"
        #expect(SetupClient.claudeCode.install(url).code == #"claude mcp add --transport http commitcycle "https://dash.commitcycle.com/v1/mcp/ccm_0123" --scope local"#)
        #expect(SetupClient.cursor.install(url).code == """
            {
              "mcpServers": {
                "commitcycle": {
                  "url": "https://dash.commitcycle.com/v1/mcp/ccm_0123"
                }
              }
            }
            """)
        #expect(SetupClient.vscode.install(url).code == #"code --add-mcp '{"name":"commitcycle","type":"http","url":"https://dash.commitcycle.com/v1/mcp/ccm_0123"}'"#)
        #expect(SetupClient.windsurf.install(url).code.contains(#""serverUrl": "https://dash.commitcycle.com/v1/mcp/ccm_0123""#))
        #expect(SetupClient.codex.install(url).code == #"codex mcp add commitcycle --url "https://dash.commitcycle.com/v1/mcp/ccm_0123""#)
        #expect(SetupClient.other.install(url).code == url)
        #expect(SetupClient.allCases.map { $0.install(url).what } == ["command", "settings", "command", "settings", "command", "URL"])
        // No one-click link: the app opens no address but a pull request's or a commit's on github.com.
        // And none prints the connector: not in a description, a debug description or a dump.
        for client in SetupClient.allCases {
            let install = client.install(url)
            #expect(!install.say.hasPrefix("Or") && !install.code.contains("cursor://") && !install.code.contains("vscode:"), "\(client)")
            var dumped = ""
            dump(install, to: &dumped)
            for text in ["\(install)", String(reflecting: install), "\([install])", dumped] {
                #expect(!text.contains("ccm_0123") && text.contains(install.what), "\(client) printed: \(text)")
            }
        }
        // Named after the client and the repository, as the machines list shows it, cut to 80.
        #expect(SetupClient.claudeCode.connectorLabel(repo: "cc-app") == "Claude Code · cc-app")
        let long = SetupClient.other.connectorLabel(repo: String(repeating: "r", count: 100))
        #expect(long.utf16.count == SetupClient.labelLength && long.hasPrefix("Another MCP client · r"))
    }

    @Test func thePromptIsTheConsolesAndCarriesNoKey() {
        let prompt = SetupClient.setupPrompt(Self.board)
        #expect(
            prompt
                == "Set this repository up for CommitCycle (board pow/commitcycle), using the commitcycle MCP server. Look at the codebase first, then propose three to five areas that would be dangerous for an agent to change, each with a reason I can disagree with. Show them to me one at a time and drop any I decline. Call cc_setup with the ones I accept, write the three files it returns exactly as it says, and tell me what you wrote.")
        #expect(!prompt.contains("ccm_") && !prompt.contains("/v1/mcp/"))
        #expect(SetupClient.note(on: ".zones/zones.yml")?.hasPrefix("The zone map") == true)
        #expect(SetupClient.note(on: "README.md") == nil)
    }

    // MARK: - The sheet

    @Test func theSheetNamesTheClientAndShowsTheConnectorOnceInsideWhatTheClientTakes() throws {
        let ready = try #require(AdminFixtures.sheets.first { $0.name == "admin-connector" }).screen
        #expect(ready.title == "Make a connector for Claude Code?" && ready.confirm == "Make")
        #expect(ready.facts.first { $0.label == "Machine" }?.value == "Claude Code · commitcycle")
        #expect(ready.made == nil)
        #expect(AdminFixtures.write(.connector(.cursor)).authenticationReason == "make a connector for Cursor on pow/commitcycle as owner@example.com")

        let fixture = try #require(AdminFixtures.sheets.first { $0.name == "admin-connector-made" })
        let made = try #require(fixture.screen.made)
        #expect(made.label == "In a terminal, inside the repository, run:")
        #expect(made.value == SetupClient.claudeCode.install(Self.url).code && made.copy == "Copy")
        #expect(made.copyVoiceOver == "Copy the command")
        #expect(
            made.note
                == "Then start claude in that repository — or run /mcp in a session already open there — and it connects. This URL carries a key to pow/commitcycle: keep it in Claude Code's own settings, never in a file the repository commits. It is listed as “Claude Code · commitcycle” under Machines, and revoking it there stops it at once.")
        // What VoiceOver reads, and what prints, never holds the key.
        var dumped = ""
        dump(made, to: &dumped)
        for text in [made.voiceOver, made.copyVoiceOver, made.note, made.label, "\(made)", String(reflecting: made), dumped] {
            #expect(!text.contains(Self.token), "\(text)")
        }
        // Another client's settings, with the key's warning naming no client for one CC does not know.
        let other = AdminSheetPresenter.made(AdminFixtures.connector, copied: true, board: Self.board, change: .connector(.other))
        #expect(other.value == Self.url && other.copy == "Copied" && other.copyVoiceOver == "Copied the URL")
        #expect(other.note.contains("keep it in the client's own settings"))
    }

    @Test func copyCopiesWhatTheSheetShowsAsASecretAndTheSheetForgetsItOnClose() async throws {
        let sender = WriteConfirmationTests.Sender(.made(AdminFixtures.connector))
        let authenticator = WriteConfirmationTests.Authenticator()
        let confirmation = WriteConfirmation(AdminFixtures.write(.connector(.codex)), recorder: nil, authenticator: authenticator, sender: sender)
        let pasteboard = HeldPasteboard()
        confirmation.pasteboard = pasteboard
        var closedWith: [WriteOutcome?] = []
        confirmation.onClose = { closedWith.append($0) }
        confirmation.confirm()
        try await until { authenticator.asked.count == 1 }
        authenticator.answer(.passed)
        try await until { confirmation.screen.made != nil }
        #expect(sender.sent.map { $0.params?.admin?.label } == ["Codex · commitcycle"])
        confirmation.copyMade()
        #expect(pasteboard.copied == [#"codex mcp add commitcycle --url "https://dash.commitcycle.com/v1/mcp/ccm_fixture_not_a_real_key""#])
        #expect(pasteboard.secrets == 1 && confirmation.screen.made?.copy == "Copied")
        // Close: it goes with the sheet, and the outcome the sheet closes with holds none of it.
        confirmation.cancel()
        #expect(confirmation.screen.made == nil)
        #expect(closedWith.count == 1 && closedWith[0] == nil)
    }

    // MARK: - The wait

    /// A Machines page signed in, with a connector made for Claude Code: the wait starts.
    func waiting() -> StudioState {
        var state = AdminFixtures.page(.machines(Self.board), signedIn: true, answers: [AdminFixtures.machinesRead, AdminFixtures.membersRead])
        state.receivedSetup(AdminFixtures.setupEmpty)
        state.wrote(AdminFixtures.write(.connector(.claudeCode)), .made(AdminFixtures.connector))
        return state
    }

    @Test func theWaitReadsTheMachinesUntilTheCallThenTheSetupUntilItRan() throws {
        let start = StudioFixtures.now
        var state = waiting()
        let board = Self.board
        #expect(state.admin[board]?.setup == GuidedSetup(client: .claudeCode, machine: "dac5f172e138"))
        #expect(state.setupWaiting)
        // Its first round starts the clock, and asks for the machines.
        #expect(state.setupReads(at: start) == [SetupWaitRead(board: board, read: .machines)])
        #expect(state.admin[board]?.setup?.since == start)
        // Listed, not seen yet: it waits. A read that failed is said on the wait, and the list stays.
        state.waited(AdminFixtures.machinesWithConnector(called: false))
        #expect(state.admin[board]?.setup?.step == .call)
        let failed = AdminRead.Answer(board: board.description, list: .machines, status: .failed, message: "CC's core did not answer in time. Nothing was read.")
        state.waited(failed)
        #expect(state.admin[board]?.setup?.trouble == "CC's core did not answer in time. Nothing was read.")
        #expect(state.admin[board]?.machines == AdminFixtures.machinesWithConnector(called: false))
        // The board saw it call: the setup's turn, its clock starting again.
        state.waited(AdminFixtures.machinesWithConnector(called: true))
        let called = try #require(AdminFixtures.setupMachineCalled.lastSeenAt)
        #expect(state.admin[board]?.setup?.step == .setup(calledAt: called))
        #expect(state.admin[board]?.setup?.trouble == nil && state.admin[board]?.setup?.since == nil)
        #expect(state.setupReads(at: start.addingTimeInterval(60)) == [SetupWaitRead(board: board, read: .setup)])
        // Nothing written yet; a read that failed keeps what was read, and says so on the wait.
        state.receivedSetup(AdminFixtures.setupEmpty, waiting: true)
        let unreachable = SetupRead.Answer(board: board.description, status: .unreachable, message: "dash.commitcycle.com did not answer within 10 s.")
        state.receivedSetup(unreachable, waiting: true)
        #expect(state.admin[board]?.wrote == AdminFixtures.setupEmpty)
        #expect(state.admin[board]?.setup?.trouble == "dash.commitcycle.com did not answer within 10 s.")
        // The map holds zones: the setup ran, and nothing more is read.
        state.receivedSetup(AdminFixtures.setupWrote, waiting: true)
        #expect(state.admin[board]?.setup?.step == .done(calledAt: called))
        #expect(state.setupReads(at: start.addingTimeInterval(120)).isEmpty && !state.setupWaiting)
    }

    @Test func aCallOnABoardSetUpAlreadyIsDoneAtOnce() {
        var state = waiting()
        state.receivedSetup(AdminFixtures.setupWrote)
        state.waited(AdminFixtures.machinesWithConnector(called: true))
        #expect(state.admin[Self.board]?.setup?.step == .done(calledAt: AdminFixtures.setupMachineCalled.lastSeenAt ?? ""))
    }

    @Test func theWaitStopsAtItsLimitWhenTheWindowClosesAndWhenItCannotReadAndWaitsAgain() {
        let start = StudioFixtures.now
        let board = Self.board
        var state = waiting()
        _ = state.setupReads(at: start)
        // Fifteen minutes, then it stops, and says why.
        #expect(GuidedSetup.limit == 15 * 60)
        #expect(state.setupReads(at: start.addingTimeInterval(GuidedSetup.limit - 1)).count == 1)
        #expect(state.setupReads(at: start.addingTimeInterval(GuidedSetup.limit)).isEmpty)
        #expect(state.admin[board]?.setup?.stopped == .limit && !state.setupWaiting)
        // ⌘R and Wait again: it waits again, for fifteen minutes more from the next round.
        state.ask(board)
        #expect(state.admin[board]?.setup?.stopped == nil && state.admin[board]?.setup?.since == nil)
        #expect(state.setupReads(at: start.addingTimeInterval(2 * GuidedSetup.limit)).count == 1)
        // The window closed.
        state.setupWindowClosed()
        #expect(state.admin[board]?.setup?.stopped == .windowClosed)
        state.ask(board)
        // Signed out: the machines cannot be read.
        state.signedIn = nil
        #expect(state.admin[board]?.setup?.stopped == .signedOut)
        state.signedIn = AdminFixtures.signedIn
        state.ask(board)
        // No longer listed, and the list is whole: revoked. A list that leaves rows out says nothing.
        let without = AdminRead.Answer(board: board.description, list: .machines, status: .read, machines: BoardView.Rows(rows: AdminFixtures.machines, leftOut: 2))
        state.waited(without)
        #expect(state.admin[board]?.setup?.stopped == nil)
        state.waited(AdminFixtures.machinesRead)
        #expect(state.admin[board]?.setup?.stopped == .revoked)
        state.ask(board)
        // The board refused, in its words.
        let refused = AdminRead.Answer(board: board.description, list: .machines, status: .refused, http: 403, message: "No such board.")
        state.waited(refused)
        #expect(state.admin[board]?.setup?.stopped == .refused("No such board."))
        // A board whose service predates GET setup cannot say whether the setup ran.
        state.ask(board)
        state.waited(AdminFixtures.machinesWithConnector(called: true))
        state.receivedSetup(AdminFixtures.setupNotFound, waiting: true)
        #expect(state.admin[board]?.setup?.stopped == .refused(AdminFixtures.setupNotFound.message ?? ""))
        // A board no longer paired takes its wait with it.
        state.remove(board.description)
        #expect(state.admin[board] == nil)
    }

    /// A wait that stopped still hears what the board says happened, from the page's own reads or a
    /// read that was under way: the call, the setup that ran, the connector revoked. A read that
    /// failed says nothing on it: it no longer reads, so nothing is "still checking".
    @Test func aStoppedWaitMovesOnWhenTheBoardSaysWhatHappenedAndHearsNoTrouble() {
        let start = StudioFixtures.now
        let board = Self.board
        let failed = AdminRead.Answer(board: board.description, list: .machines, status: .failed, message: "The core stopped. Nothing was read.")
        var state = waiting()
        _ = state.setupReads(at: start)
        _ = state.setupReads(at: start.addingTimeInterval(GuidedSetup.limit))
        #expect(state.admin[board]?.setup?.stopped == .limit)
        // Trouble, a refusal and signing out leave a stopped wait as it stopped.
        state.waited(failed)
        #expect(state.admin[board]?.setup?.stopped == .limit && state.admin[board]?.setup?.trouble == nil)
        state.waited(AdminRead.Answer(board: board.description, list: .machines, status: .refused, http: 403, message: "No such board."))
        #expect(state.admin[board]?.setup?.stopped == .limit)
        // The page read the machines again, and the connector had called: on to the setup, which
        // reads from the next round.
        state.receivedAdmin(AdminFixtures.machinesWithConnector(called: true))
        let calledAt = AdminFixtures.setupMachineCalled.lastSeenAt ?? ""
        #expect(state.admin[board]?.setup?.step == .setup(calledAt: calledAt))
        #expect(state.admin[board]?.setup?.stopped == nil && state.admin[board]?.setup?.since == nil)
        #expect(state.setupReads(at: start.addingTimeInterval(2 * GuidedSetup.limit)) == [SetupWaitRead(board: board, read: .setup)])
        // The window closed while the setup was awaited; a late failure says nothing, and a setup
        // that ran is done.
        state.setupWindowClosed()
        state.receivedSetup(SetupRead.Answer(board: board.description, status: .unreachable, message: "The core stopped. Nothing was read."), waiting: true)
        state.receivedSetup(AdminFixtures.setupNotFound, waiting: true)
        #expect(state.admin[board]?.setup?.stopped == .windowClosed && state.admin[board]?.setup?.trouble == nil)
        state.receivedSetup(AdminFixtures.setupEmpty)
        #expect(state.admin[board]?.setup?.stopped == .windowClosed)
        state.receivedSetup(AdminFixtures.setupWrote)
        #expect(state.admin[board]?.setup?.step == .done(calledAt: calledAt) && state.admin[board]?.setup?.stopped == nil)
        #expect(!state.setupWaiting)

        // A connector revoked while its wait had stopped: the board's list says so.
        var revoked = waiting()
        revoked.setupWindowClosed()
        revoked.waited(AdminFixtures.machinesRead)
        #expect(revoked.admin[board]?.setup?.stopped == .revoked)
    }

    @Test func aTicketOrAConnectorWithoutItsMachineStartsNoWait() {
        var state = AdminFixtures.page(.machines(Self.board), signedIn: true, answers: [AdminFixtures.machinesRead])
        state.wrote(AdminFixtures.write(.invite(label: AdminChange.inviteLabel)), .made(AdminFixtures.ticket))
        state.wrote(AdminFixtures.write(.connector(.cursor)), .made(MadeCredential(kind: .connector, value: Self.url)))
        state.wrote(AdminFixtures.write(.connector(.cursor)), .refused(http: 403, message: "No."))
        #expect(state.admin[Self.board]?.setup == nil && !state.setupWaiting)
    }

    @Test func theMachinesPageReadsWhatTheSetupWroteWhileItShowsSignedIn() {
        var state = AdminFixtures.page(.machines(Self.board), signedIn: true)
        #expect(state.setupShown == SetupShown(board: Self.board, generation: 0))
        state.ask(Self.board)
        #expect(state.setupShown?.generation == 1)
        state.signedIn = nil
        #expect(state.setupShown == nil)
        state.signedIn = AdminFixtures.signedIn
        state.coreChanged(.stopped)
        #expect(state.setupShown == nil)
        #expect(AdminFixtures.page(.members(Self.board), signedIn: true).setupShown == nil)
    }

    // MARK: - The page

    @Test func theClientChoiceIsWhereMakeAConnectorWasEachMakingOneForItsClient() throws {
        let page = try page(named: "machines-connect")
        #expect(page.sections.map(\.id) == ["changes", "machines", "confirm-a-code", "invite", "connect", "setup-wrote"])
        let connect = try section(page, "connect")
        #expect(connect.title == "Connecting an AI client" && connect.chip == nil)
        #expect(texts(connect).first?.hasPrefix("Which AI client do you work in? CC plugs into it as an MCP server") == true)
        let clients = rows(connect)
        #expect(clients.map(\.title) == SetupClient.allCases.map(\.label))
        #expect(clients[0].lines == ["In a terminal, VS Code or JetBrains", "Can also be guarded: CC's wall, the hook that refuses a write outside what a task opened, exists for Claude Code only."])
        #expect(clients[1].lines.last == "Connected, not guarded: nothing in it refuses a write yet.")
        #expect(clients.map { $0.decisions.map(\.voiceOver) } == SetupClient.allCases.map { ["Make a connector for \($0.label), on pow/commitcycle"] })
        // Nothing written yet: the empty state, and the prompt that runs the setup.
        let wrote = try section(page, "setup-wrote")
        #expect(texts(wrote).first == "Nothing yet: pow/commitcycle's map holds no zone, so no setup has written a file to commitcycle.")
        let prompt = try #require(snippets(wrote).first)
        #expect(prompt.text == SetupClient.setupPrompt(Self.board) && !prompt.isCode)
        #expect(prompt.copy?.action == .copy(SetupClient.setupPrompt(Self.board)) && prompt.copy?.label == "Copy")
        // Signed out, the page says to sign in and shows none of it.
        let signedOut = try self.page(named: "machines-signed-out")
        #expect(signedOut.sections.isEmpty)
    }

    @Test func theWaitSaysHowItGoesInTheConsolesWords() throws {
        let waiting = try section(try page(named: "machines-waiting"), "connect")
        #expect(waiting.chip?.text == "Waiting")
        let row = try #require(rows(waiting).first { $0.id == "wait" })
        #expect(row.eyebrow == "Claude Code · commitcycle" && row.title == "Waiting for Claude Code to call CC…")
        #expect(row.lines == ["This updates by itself.", SetupClient.claudeCode.reload])
        #expect(buttons(waiting).isEmpty)
        // The new machine is on the list, not seen yet.
        let machines = rows(try section(try page(named: "machines-waiting"), "machines"))
        #expect(machines.first?.title == "Claude Code · commitcycle" && machines.first?.lines.last == "Not seen yet")

        let stopped = try section(try page(named: "machines-wait-stopped"), "connect")
        #expect(stopped.chip?.text == "Stopped")
        let line = try #require(rows(stopped).first { $0.id == "wait" })
        #expect(line.title == "CC stopped waiting for Claude Code to call.")
        #expect(line.lines == ["No call came in 15 minutes. Check that Claude Code was set up the way the sheet showed, then wait again."])
        #expect(buttons(stopped).map(\.label) == ["Wait again"] && buttons(stopped).first?.action == .readAgain(Self.board))

        let connected = try page(named: "machines-connected")
        let call = try #require(rows(try section(connected, "connect")).first { $0.id == "wait" })
        #expect(call.chip?.text == "Connected" && call.title == "Claude Code is connected.")
        #expect(call.lines.first?.hasPrefix("The board saw it call at ") == true && call.lines.first?.contains("9:59") == true)
    }

    @Test func onceTheConnectorCalledThePageHandsOverThePromptAndWaitsForTheSetup() throws {
        let page = try page(named: "machines-connected")
        #expect(page.sections.map(\.id).suffix(3) == ["connect", "run-setup", "setup-wrote"])
        let run = try section(page, "run-setup")
        #expect(run.title == "Run the setup from Claude Code" && run.chip?.text == "Waiting")
        #expect(
            texts(run).first
                == "Your agent reads the code, proposes the areas that would hurt if an agent changed them carelessly, and writes three files once you agree. Paste this into Claude Code, with commitcycle open:")
        #expect(snippets(run).map(\.id) == ["prompt"])
        #expect(rows(run).map(\.title) == ["Waiting for the setup to run…"])
        // The empty state below holds no second prompt.
        let wrote = try section(page, "setup-wrote")
        #expect(snippets(wrote).isEmpty && texts(wrote).count == 1)
        let connected = try section(page, "connect")
        #expect(buttons(run).isEmpty && buttons(connected).isEmpty)

        // The setup's wait stopped: its own part waits again, and the call's still says it came.
        var stopped = AdminFixtures.machinesSetup(.connected)
        _ = stopped.setupReads(at: StudioFixtures.now)
        _ = stopped.setupReads(at: StudioFixtures.now.addingTimeInterval(GuidedSetup.limit))
        let after = try self.page(stopped)
        let connect = try section(after, "connect")
        #expect(connect.chip?.text == "Connected" && buttons(connect).isEmpty)
        #expect(rows(connect).first?.title == "Claude Code is connected.")
        let runStopped = try section(after, "run-setup")
        #expect(runStopped.chip?.text == "Stopped" && rows(runStopped).map(\.title) == ["CC stopped waiting for the setup to run."])
        #expect(rows(runStopped).first?.lines == ["The setup did not run in 15 minutes. Paste the prompt into Claude Code, then wait again."])
        #expect(buttons(runStopped).map(\.label) == ["Wait again"] && buttons(runStopped).first?.action == .readAgain(Self.board))
    }

    @Test func whatTheSetupWroteIsShownFileByFileAsTheBoardRendersIt() throws {
        let page = try page(named: "machines-setup-wrote")
        #expect(!page.sections.map(\.id).contains("run-setup"))
        let wrote = try section(page, "setup-wrote")
        #expect(wrote.count == "3")
        #expect(texts(wrote).prefix(3) == [
            "The setup ran. The board now holds 2 zones for commitcycle.",
            "Commit the three files so the next agent — and the next person — finds them: git add .zones AGENTS.md, then commit as you normally would.",
            "Rendered by the board from the same code cc_setup used. Your copy of zones.yml also carries the reason each zone was agreed for, which stays in the repository and is not stored here.",
        ])
        let files = AdminFixtures.setupWrote.files?.rows ?? []
        #expect(snippets(wrote).map(\.id) == files.map(\.path))
        #expect(snippets(wrote).allSatisfy { $0.isCode && $0.copy == nil })
        #expect(texts(wrote).contains("Which board this repository answers to."))
        // As the board renders them, with a placeholder in place of each web address, which the page
        // says: the app writes out no address (CC-21). The board's is the one the files hold.
        #expect(files.map(\.content).contains { $0.contains("https://dash.commitcycle.com") })
        #expect(snippets(wrote).map(\.text) == files.map { $0.content.replacingOccurrences(of: "https://dash.commitcycle.com", with: "‹a web address›") })
        #expect(snippets(wrote).allSatisfy { !$0.text.contains("://") && !$0.voiceOver.contains("://") })
        #expect(snippets(wrote).first { $0.id == ".zones/board.json" }?.text.contains(#""api_url": "‹a web address›""#) == true)
        #expect(snippets(wrote).first { $0.id == "AGENTS.md" }?.text.contains("answers to the board `pow/commitcycle` at ‹a web address›.\n") == true)
        #expect(texts(wrote).last == "Web addresses are left out here, as everywhere in the app. The files in your repository hold them whole.")
        // Each file under its path; and nowhere on the page an address, as LinkTests walks it.
        let headings = wrote.blocks.compactMap { block -> String? in if case .subheading(let text) = block { text } else { nil } }
        #expect(headings == files.map(\.path))
        var walked = Found()
        walked.walk(page, from: "machines-setup-wrote")
        #expect(walked.strays.isEmpty, "\(walked.strays)")
        #expect(walked.texts.contains { $0.contains("‹a web address›") } && !walked.texts.contains { $0.contains("://") })
        // Any web address, whatever ends the sentence round it; an address of another kind is not one.
        let left = AdminPagePresenter.addressesLeftOut(
            "at https://dash.commitcycle.com. And (HTTP://127.0.0.1:8787/v1/x?y=1), \"https://a.example/b\"; mailto:owner@example.com")
        #expect(left == "at ‹a web address›. And (‹a web address›), \"‹a web address›\"; mailto:owner@example.com")
        // A board whose service predates the route: the core's words.
        let older = try section(try self.page(named: "machines-setup-not-found"), "setup-wrote")
        #expect(texts(older) == ["pow/commitcycle does not show what a setup wrote: its service predates it."])
        // A file cut short, and files left out, say so.
        var state = AdminFixtures.machinesSetup(.connect)
        state.receivedSetup(
            SetupRead.Answer(
                board: Self.board.description, status: .read, zones: 1,
                files: BoardView.Rows(rows: [SetupRead.File(path: ".zones/zones.yml", content: "version: 1", cut: true)], leftOut: 2)))
        let cut = try section(try self.page(state), "setup-wrote")
        // No address was cut, so the page says nothing of it.
        #expect(texts(cut).suffix(2) == ["Cut here: the rest is in the repository's own file.", "2 more files not shown here"])
        #expect(texts(cut).first == "The setup ran. The board now holds 1 zone for commitcycle.")
    }

    /// The connector's URL is in no state and on no page: the made sheet alone shows it.
    @Test func noStateOrPageHoldsTheConnectorsURLOnlyItsMachineIdWhichIsNotSecret() throws {
        var dumped = ""
        for (name, state) in AdminFixtures.named {
            dump(state, to: &dumped)
            dump(try page(state), to: &dumped)
            #expect(!"\(state)".contains(Self.token), "\(name)")
        }
        #expect(!dumped.contains(Self.token) && !dumped.contains("/v1/mcp/"))
        #expect(dumped.contains("dac5f172e138"))
        // The credential itself never prints, its machine id does.
        #expect("\(AdminFixtures.connector)" == "a connector, redacted")
        var credential = ""
        dump(AdminFixtures.connector, to: &credential)
        #expect(!credential.contains(Self.token) && credential.contains("dac5f172e138"))
    }
}
