import CCBoardView
import Foundation

// The guided setup on the Machines page (CC-82), in the console's words where they fit: pow/
// commitcycle apps/dashboard/src/views/Welcome.vue, its steps 2 to 5, and lib/clients.ts. Each
// client's Make a connector goes through the confirmation sheet, behind Touch ID, once; the
// connector is shown in the sheet, once, and never on this page. The page says how the wait for
// its first call goes, hands over the setup prompt, which carries no key, and shows what the
// setup wrote, as the board renders it.

extension AdminPagePresenter {
    /// The parts of the guided setup, after the Machines page's own: connecting a client, while
    /// the page offers an owner's changes; running the setup, once the connector made here called
    /// and the board's map holds no zone yet; and what the setup wrote.
    static func setupSections(_ board: BoardName, held: BoardAdmin?, around: PagePresenter.Around, context: StudioContext) -> [PageSection] {
        var sections: [PageSection] = []
        let setup = held?.setup
        if around.admin.offersChanges {
            sections.append(connectSection(board, setup: setup, around: around, context: context))
        }
        if let setup, setup.awaitsSetup {
            sections.append(runSection(board, setup: setup, around: around))
        }
        sections.append(wroteSection(board, answer: held?.wrote, setup: setup, context: context))
        return sections
    }

    // MARK: - Connecting a client

    /// Which client, a connector for each, and how the wait for its first call goes.
    static func connectSection(_ board: BoardName, setup: GuidedSetup?, around: PagePresenter.Around, context: StudioContext) -> PageSection {
        // Welcome.vue, steps 2 and 3: the client, then the connector.
        var blocks: [PageBlock] = [
            .text(
                "Which AI client do you work in? CC plugs into it as an MCP server, so your agent can file work, read this board and set \(board.repo) up — nothing to download. A connector is one URL that gives the client a key to \(board): make it here, add it to the client the way shown, and this page says when the board sees it call.")
        ]
        if let setup {
            blocks.append(.rows([waitRow(setup, board: board, context: context)]))
            // Once it called, a wait that stopped is the setup's, whose part below waits again.
            if setup.stopped != nil, setup.calledAt == nil {
                blocks.append(
                    .button(
                        PageButton(
                            label: "Wait again", action: .readAgain(board), isBusy: around.asked,
                            voiceOver: "Wait again for \(setup.client.label) to call CC")))
            }
        }
        blocks.append(.rows(SetupClient.allCases.map { clientRow($0, board: board, admin: around.admin) }))
        // Welcome.vue, step 3: a connector is shown once.
        blocks.append(
            .text(
                "A connector is shown once, in the sheet that makes it. If it closes before your client connects, make another here and revoke the unused one under Machines above."))
        return PageSection(id: "connect", title: "Connecting an AI client", chip: setup.map(waitChip), blocks: blocks)
    }

    /// One client: its name, its line, whether CC's wall guards it, and its Make a connector.
    static func clientRow(_ client: SetupClient, board: BoardName, admin: PageAdmin) -> PageRow {
        // Welcome.vue, step 2: said at the choice (CC-685 there).
        let guarded =
            client == .claudeCode
            ? "Can also be guarded: CC's wall, the hook that refuses a write outside what a task opened, exists for Claude Code only."
            : "Connected, not guarded: nothing in it refuses a write yet."
        let lines = [client.hint, guarded]
        return PageRow(
            id: client.rawValue, title: client.label, lines: lines, voiceOver: "\(client.label). \(lines.joined(separator: ". "))",
            decisions: [
                DecisionButton(
                    text: "Make a connector", voiceOver: "Make a connector for \(client.label), on \(board)",
                    write: admin.write(board, .connector(client)))
            ])
    }

    /// How the wait for the connector's first call goes (Welcome.vue, step 3).
    static func waitRow(_ setup: GuidedSetup, board: BoardName, context: StudioContext) -> PageRow {
        let label = setup.client.label
        let title: String
        var lines: [String] = []
        if let calledAt = setup.calledAt {
            title = "\(label) is connected."
            lines.append(called(calledAt, context: context))
        } else if let stopped = setup.stopped {
            title = "CC stopped waiting for \(label) to call."
            lines.append(said(stopped, client: setup.client, step: "a call"))
        } else {
            title = "Waiting for \(label) to call CC…"
            lines.append("This updates by itself.")
            lines.append(setup.client.reload)
            if let trouble = setup.trouble { lines.append("\(trouble) Still checking.") }
        }
        let chip = waitChip(setup)
        return PageRow(
            id: "wait", eyebrow: setup.client.connectorLabel(repo: board.repo), title: title, lines: lines, chip: chip,
            voiceOver: "\(chip.text). \(title) \(lines.joined(separator: " "))")
    }

    /// The wait's state, beside its part's title and on its row.
    static func waitChip(_ setup: GuidedSetup) -> Chip {
        if setup.calledAt != nil { return Chip(text: "Connected", tone: .success) }
        if setup.stopped != nil { return Chip(text: "Stopped", tone: .warning) }
        return Chip(text: "Waiting", tone: .primary)
    }

    /// When the board saw the connector call: 'The board saw it call at 14:05.' (Welcome.vue).
    static func called(_ at: String, context: StudioContext) -> String {
        guard let date = PairingPresenter.date(at) else { return "The board saw it call." }
        return "The board saw it call at \(StudioPresenter.clockTime(date, context: context))."
    }

    /// Why a wait stopped, and what to do.
    static func said(_ stopped: GuidedSetup.Stop, client: SetupClient, step: String) -> String {
        let minutes = Int(GuidedSetup.limit / 60)
        switch stopped {
        case .limit:
            return step == "a call"
                ? "No call came in \(minutes) minutes. Check that \(client.label) was set up the way the sheet showed, then wait again."
                : "The setup did not run in \(minutes) minutes. Paste the prompt into \(client.label), then wait again."
        case .windowClosed: return "The window closed, and CC waits only while it is open."
        case .signedOut: return "Nobody is signed in to CC on this Mac, so the machines cannot be read."
        case .revoked:
            return "The connector made for \(client.label) is no longer listed with the machines: it was revoked. Make another to connect it."
        case .refused(let message): return message
        }
    }

    // MARK: - Running the setup

    /// The prompt to paste into the client, with Copy, once the connector called (Welcome.vue,
    /// step 4).
    static func runSection(_ board: BoardName, setup: GuidedSetup, around: PagePresenter.Around) -> PageSection {
        let label = setup.client == .other ? "your client" : setup.client.label
        var blocks: [PageBlock] = [
            .text(
                "Your agent reads the code, proposes the areas that would hurt if an agent changed them carelessly, and writes three files once you agree. Paste this into \(label), with \(board.repo) open:"),
            .snippet(promptSnippet(board)),
            .text("It proposes the zones one at a time, each with a reason. Say no to any you disagree with — three good zones beat thirty."),
            .text("It calls cc_setup and writes .zones/zones.yml, .zones/board.json and a block in AGENTS.md."),
            .text("Nothing is downloaded or executed: your agent writes the files with its own tools."),
        ]
        let title: String
        var lines: [String] = []
        if let stopped = setup.stopped {
            title = "CC stopped waiting for the setup to run."
            lines.append(said(stopped, client: setup.client, step: "the setup"))
        } else {
            title = "Waiting for the setup to run…"
            lines.append("This updates by itself.")
            if let trouble = setup.trouble { lines.append("\(trouble) Still checking.") }
        }
        let chip = setup.stopped == nil ? Chip(text: "Waiting", tone: .primary) : Chip(text: "Stopped", tone: .warning)
        blocks.append(.rows([PageRow(id: "setup-wait", title: title, lines: lines, chip: chip, voiceOver: "\(chip.text). \(title) \(lines.joined(separator: " "))")]))
        if setup.stopped != nil {
            blocks.append(.button(PageButton(label: "Wait again", action: .readAgain(board), isBusy: around.asked, voiceOver: "Wait again for the setup to run")))
        }
        return PageSection(id: "run-setup", title: "Run the setup from \(label)", chip: chip, blocks: blocks)
    }

    /// The setup prompt, with Copy: it carries no key (clients.ts, `setupPrompt`).
    static func promptSnippet(_ board: BoardName) -> PageSnippet {
        let prompt = SetupClient.setupPrompt(board)
        return PageSnippet(
            id: "prompt", text: prompt, isCode: false,
            copy: PageCopy(id: "prompt", label: "Copy", copied: "Copied", text: prompt, voiceOver: "Copy the setup prompt"),
            voiceOver: "The setup prompt: \(prompt)")
    }

    // MARK: - What the setup wrote

    /// What the setup wrote, as the board renders it from its map now (Welcome.vue, step 5); or
    /// that it wrote nothing yet, with the prompt that runs it.
    static func wroteSection(_ board: BoardName, answer: SetupRead.Answer?, setup: GuidedSetup?, context: StudioContext) -> PageSection {
        let title = "What the setup wrote"
        guard let answer else {
            return PageSection(id: "setup-wrote", title: title, blocks: [.empty("Reading what a setup wrote to \(board.repo)…")])
        }
        guard answer.status == .read else {
            return PageSection(
                id: "setup-wrote", title: title, blocks: [.empty(answer.message ?? "\(board) did not show what a setup wrote.")])
        }
        let zones = answer.zones ?? 0
        let files = answer.files?.rows ?? []
        guard zones > 0 else {
            var blocks: [PageBlock] = [
                .empty("Nothing yet: \(board)'s map holds no zone, so no setup has written a file to \(board.repo).")
            ]
            // While the page waits for the setup, its part above holds the prompt.
            if setup?.awaitsSetup != true {
                blocks.append(.text("Once a client is connected, paste this into it, with \(board.repo) open, to run the setup:"))
                blocks.append(.snippet(promptSnippet(board)))
            }
            return PageSection(id: "setup-wrote", title: title, blocks: blocks)
        }
        let count = StudioPresenter.number(zones, context)
        var blocks: [PageBlock] = [
            .text("The setup ran. The board now holds \(count) zone\(zones == 1 ? "" : "s") for \(board.repo)."),
            .text("Commit the three files so the next agent — and the next person — finds them: git add .zones AGENTS.md, then commit as you normally would."),
            .text(
                "Rendered by the board from the same code cc_setup used. Your copy of zones.yml also carries the reason each zone was agreed for, which stays in the repository and is not stored here."),
        ]
        var leftOut = false
        for file in files {
            blocks.append(.subheading(file.path))
            if let note = SetupClient.note(on: file.path) { blocks.append(.text(note)) }
            let shown = addressesLeftOut(file.content)
            leftOut = leftOut || shown != file.content
            blocks.append(.snippet(PageSnippet(id: file.path, text: shown, isCode: true, voiceOver: "\(file.path), as the board renders it: \(shown)")))
            if file.cut == true { blocks.append(.more("Cut here: the rest is in the repository's own file.")) }
        }
        if let left = answer.files?.leftOut, left > 0 {
            blocks.append(.more("\(StudioPresenter.number(left, context)) more file\(left == 1 ? "" : "s") not shown here"))
        }
        if leftOut {
            blocks.append(.text("Web addresses are left out here, as everywhere in the app. The files in your repository hold them whole."))
        }
        return PageSection(id: "setup-wrote", title: title, count: StudioPresenter.number(files.count, context), blocks: blocks)
    }

    /// What stands in a setup's file for each web address it holds.
    static let addressPlaceholder = "‹a web address›"

    /// The text with each `http://` or `https://` address in place of ``addressPlaceholder``, as
    /// the app writes out no address (CC-21): the board's own, in `.zones/board.json`'s `api_url`
    /// and in AGENTS.md's block, and any other. Punctuation that ends a sentence or closes a bracket
    /// after the address stays: "…at https://dash.commitcycle.com." keeps its full stop.
    static func addressesLeftOut(_ text: String) -> String {
        // Up to a space, a quote, a backtick or an angle bracket: \x{22} is ", \x{27} ' and \x{60} `.
        text.replacing(/(?i)https?:\/\/[^\s\x{22}\x{27}\x{60}<>]+/) { match in
            let address = match.output
            let kept = address.reversed().prefix { ".,;:!?)]}".contains($0) }
            return addressPlaceholder + String(kept.reversed())
        }
    }
}
