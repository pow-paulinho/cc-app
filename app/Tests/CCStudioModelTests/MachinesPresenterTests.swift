import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// The sessions on SSH machines (CC-64): each host the person named has its part on every
/// board's sessions page, its sessions in the board's checkouts shown as this Mac's are, those
/// with a task first, then the Leads, apart, other boards counted, the host's name on each; a
/// host not read says why in words, and when it was last read; Machines lists the hosts, each
/// with Remove, and names another through a field whose refusals are words. Every row that
/// leads somewhere opens a page in the app, and none the console.
@Suite @MainActor struct MachinesPresenterTests {
    static let context = StudioFixtures.model(StudioState()).context
    static let ccApp = SessionsFixtures.ccApp
    static let commitcycle = SessionsFixtures.commitcycle
    static let noBreak = "\u{00A0}"

    func page(named name: String) throws -> PageScreen {
        let state = try #require(SessionsFixtures.state(named: name), "no state \(name)")
        return try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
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

    /// The part's blocks, each as a line: the words of a text, a heading or a quiet line, and the
    /// titles of a list's rows.
    func outline(_ section: PageSection) -> [String] {
        section.blocks.map { block in
            switch block {
            case .text(let text): "text: \(text)"
            case .empty(let text): "empty: \(text)"
            case .more(let text): "more: \(text)"
            case .subheading(let text): "heading: \(text)"
            case .rows(let rows): "rows: \(rows.map(\.title).joined(separator: ", "))"
            case .hostEntry: "the field"
            default: "another block"
            }
        }
    }

    func entry(_ section: PageSection) throws -> HostEntry {
        let entries = section.blocks.compactMap { block -> HostEntry? in
            if case .hostEntry(let entry) = block { return entry }
            return nil
        }
        return try #require(entries.first, "no field in \(section.id)")
    }

    // MARK: - A host's sessions

    @Test func aHostsSessionsComeAsThisMacsDoWithATaskFirstThenTheLeadsAndOtherBoardsCountedEachUnderTheHostsName() throws {
        let page = try page(named: "sessions-machine-read")
        // After this Mac's sessions, and before what this Mac reads them from; Machines last.
        #expect(page.sections.map(\.id) == ["with-a-task", "leads", "elsewhere", "host build-box", "this-mac", "machines"])
        let host = try section(page, "host build-box")
        #expect(host.title == "Sessions on build-box" && host.count == "2" && host.chip == nil)
        #expect(
            outline(host) == [
                "heading: With a task", "rows: cc-5", "heading: Leads", "rows: cc-app", "heading: Elsewhere on build-box",
                "rows: pow/commitcycle, In no board's folder", "more: Read 8\(Self.noBreak)s ago",
            ])
        let all = rows(host)
        // Each carries the host's name over its title.
        #expect(all.allSatisfy { $0.eyebrow == "build-box" })

        let worker = all[0]
        #expect(worker.id == "build-box 61207" && worker.title == "cc-5")
        #expect(worker.lines == ["CC-5 · In Review · Claude Code", "Running for 9\(Self.noBreak)min", "Started by Lead, not by you"])
        #expect(worker.code == ["/home/someone/cc-app-wt/cc-5"] && worker.tag == nil && worker.chip == nil)
        #expect(worker.place == .task(Self.ccApp, "CC-5"))
        #expect(
            worker.voiceOver
                == "cc-5, on build-box. CC-5, In Review, Claude Code. Running for 9\(Self.noBreak)min. Started by Lead, not by you. Its Lead: cc-app. In /home/someone/cc-app-wt/cc-5")

        let lead = all[1]
        #expect(lead.title == "cc-app" && lead.lines == ["On main · Claude Code", "Running for 41\(Self.noBreak)min"])
        #expect(lead.tag == Chip(text: "No task", tone: .neutral) && lead.place == nil)
        #expect(lead.voiceOver == "cc-app, on build-box, No task. On main, Claude Code. Running for 41\(Self.noBreak)min. In /home/someone/cc-app")

        // Another board this Mac is paired with opens its own sessions page, where the session is listed.
        let other = all[2]
        #expect(other.lines == ["1 session"] && other.place == .sessions(Self.commitcycle))
        #expect(other.voiceOver == "pow/commitcycle: 1 session in its checkouts on build-box")
        let nowhere = all[3]
        #expect(nowhere.code == ["/home/someone/scratch"] && nowhere.place == nil)
        #expect(nowhere.voiceOver == "In no board's folder on build-box: 1 session, in /home/someone/scratch")

        // The other board's page lists the Codex session with its task, and counts pow/cc-app's two.
        let onOther = try section(try self.page(named: "sessions-machine-other-board"), "host build-box")
        #expect(onOther.count == "1")
        #expect(
            outline(onOther) == [
                "heading: With a task", "rows: commitcycle-CC-1431", "heading: Elsewhere on build-box", "rows: pow/cc-app, In no board's folder",
                "more: Read 8\(Self.noBreak)s ago",
            ])
        let codex = rows(onOther)[0]
        #expect(Array(codex.lines.prefix(2)) == ["CC-1431 · In Progress · Codex", "Running for 25\(Self.noBreak)min"])
        #expect(codex.lines.count == 3, "the grant's time left: \(codex.lines)")
        #expect(codex.place == .task(Self.commitcycle, "CC-1431"))
        #expect(rows(onOther)[1].lines == ["2 sessions"] && rows(onOther)[1].place == .sessions(Self.ccApp))
    }

    @Test func twoHostsEachHaveTheirPartInTheOrderTheyWereNamed() throws {
        let page = try page(named: "sessions-machines-two")
        #expect(page.sections.map(\.id) == ["sessions", "host build-box", "host someone@mini.local", "this-mac", "machines"])
        let mini = try section(page, "host someone@mini.local")
        #expect(mini.title == "Sessions on someone@mini.local" && mini.count == "2")
        #expect(
            outline(mini) == [
                "heading: With a task", "rows: cc-64", "heading: Leads", "rows: cc-app", "heading: Elsewhere on someone@mini.local",
                "rows: acme/site", "more: Read 3\(Self.noBreak)s ago",
            ])
        // A task the board's lists do not hold: no state for it.
        #expect(rows(mini)[0].lines.first == "CC-64 · Claude Code")
        // A board this Mac is not paired with is named, and opens nothing.
        let unpaired = rows(mini)[2]
        #expect(unpaired.lines == ["1 session · not paired with this Mac"] && unpaired.place == nil)
        #expect(unpaired.voiceOver == "acme/site, which is not paired with this Mac: 1 session in its checkouts on someone@mini.local")

        let machines = try section(page, "machines")
        #expect(machines.title == "Machines" && machines.count == "2")
        #expect(rows(machines).map(\.title) == ["build-box", "someone@mini.local"])
        #expect(rows(machines).map(\.lines) == [["4 sessions · read 8\(Self.noBreak)s ago"], ["3 sessions · read 3\(Self.noBreak)s ago"]])
        #expect(rows(machines)[0].voiceOver == "build-box. 4 sessions, read 8\(Self.noBreak)s ago")
        #expect(
            rows(machines).map(\.actions) == [
                [ActionButton(text: "Remove", voiceOver: "Remove build-box from Machines: CC stops reading its sessions", action: .hosts(.remove("build-box")))],
                [
                    ActionButton(
                        text: "Remove", voiceOver: "Remove someone@mini.local from Machines: CC stops reading its sessions",
                        action: .hosts(.remove("someone@mini.local")))
                ],
            ])
    }

    // MARK: - A host not read

    @Test func anUnreachableHostSaysSoInWordsWithWhenItWasLastReadAndShowsNoSession() throws {
        let page = try page(named: "sessions-machine-unreachable")
        #expect(page.sections.map(\.id) == ["with-a-task", "leads", "elsewhere", "host build-box", "host someone@mini.local", "this-mac", "machines"])
        let mini = try section(page, "host someone@mini.local")
        #expect(mini.chip == Chip(text: "Unreachable", tone: .warning) && mini.count == nil)
        #expect(
            outline(mini) == [
                "text: CC could not reach someone@mini.local. ssh said: “ssh: connect to host mini.local port 22: Operation timed out”",
                "more: Last read 5\(Self.noBreak)min ago · tried 4\(Self.noBreak)s ago",
            ])
        let row = try #require(rows(try section(page, "machines")).last)
        #expect(row.title == "someone@mini.local" && row.chip == Chip(text: "Unreachable", tone: .warning))
        #expect(row.lines == ["Last read 5\(Self.noBreak)min ago · tried 4\(Self.noBreak)s ago"])
        #expect(row.voiceOver == "someone@mini.local, Unreachable. Last read 5\(Self.noBreak)min ago, tried 4\(Self.noBreak)s ago")
    }

    @Test func eachWayAHostIsRefusedOrNotReadIsSaidInWords() throws {
        let refused = try page(named: "sessions-machine-refused")
        #expect(
            refused.sections.map(\.id) == ["sessions", "host build-box", "host someone@mini.local", "host ci@runner-7", "this-mac", "machines"])
        #expect(
            try outline(section(refused, "host build-box")) == [
                "text: You keep no host key for build-box, and CC takes none on its own. Connect once from Terminal to check its key and keep it. ssh said: “No ED25519 host key is known for build-box and you have requested strict checking.”",
                "more: Not read yet · tried 6\(Self.noBreak)s ago",
            ])
        #expect(
            try outline(section(refused, "host someone@mini.local")) == [
                "text: someone@mini.local refused every key ssh offered, and CC asks for no password. ssh said: “someone@mini.local: Permission denied (publickey).”",
                "more: Last read 2\(Self.noBreak)h ago · tried 2\(Self.noBreak)s ago",
            ])
        #expect(
            try outline(section(refused, "host ci@runner-7")) == [
                "text: The host key ci@runner-7 showed is not the one you keep for it, so ssh went no further. ssh said: “Host key for runner-7 has changed and you have requested strict checking.”",
                "more: Not read yet · tried 9\(Self.noBreak)s ago",
            ])
        #expect(
            try ["host build-box", "host someone@mini.local", "host ci@runner-7"].map { try section(refused, $0).chip }
                == [Chip(text: "Unknown host key", tone: .warning), Chip(text: "Key refused", tone: .danger), Chip(text: "Host key changed", tone: .danger)])

        let notRead = try page(named: "sessions-machine-not-read")
        #expect(
            try outline(section(notRead, "host build-box")) == [
                "text: build-box did not answer within 15\(Self.noBreak)s.", "more: Not read yet · tried 1\(Self.noBreak)s ago",
            ])
        #expect(
            try outline(section(notRead, "host old-mac")) == [
                "text: CC could not read what old-mac answered. Its answer did not start as CC's program starts: its first line was “Welcome to old-mac”.",
                "more: Last read 26\(Self.noBreak)min ago · tried 7\(Self.noBreak)s ago",
            ])
        #expect(
            try outline(section(notRead, "host nas")) == [
                "text: CC could not read the sessions on nas. It is neither Linux nor macOS, the systems CC reads sessions on.",
                "more: Not read yet · tried 12\(Self.noBreak)s ago",
            ])
        #expect(
            try ["host build-box", "host old-mac", "host nas"].map { try section(notRead, $0).chip }
                == [Chip(text: "Too slow", tone: .warning), Chip(text: "Unreadable", tone: .danger), Chip(text: "Not read", tone: .danger)])
    }

    @Test func whileTheCoreReadsAHostTheFirstTimeItsPartSaysSoAndWithTheCoreStoppedOnlyMachinesStays() throws {
        let reading = try page(named: "sessions-machine-reading")
        let host = try section(reading, "host build-box")
        #expect(host.chip == Chip(text: "Reading", tone: .info) && outline(host) == ["empty: Reading the sessions on build-box…"])
        #expect(rows(try section(reading, "machines")).map(\.lines) == [["Reading its sessions…"], ["Reading its sessions…"]])

        let stopped = try page(named: "sessions-machine-core-stopped")
        #expect(stopped.sections.map(\.id) == ["this-mac", "machines"])
        let machines = rows(try section(stopped, "machines"))
        #expect(machines.map(\.lines) == [["Not read while CC's core is not running"], ["Not read while CC's core is not running"]])
        #expect(machines.allSatisfy { $0.chip == nil && $0.actions.map(\.text) == ["Remove"] })
    }

    // MARK: - Machines

    @Test func withNoHostNamedMachinesSaysWhatItDoesAndOffersTheField() throws {
        let page = try page(named: "sessions-two-boards")
        let machines = try section(page, "machines")
        #expect(machines.title == "Machines" && machines.count == nil)
        #expect(
            outline(machines) == [
                "text: Name an SSH host to see its sessions here, as you reach it with ssh in Terminal. CC reads them through /usr/bin/ssh with your own ssh config and keys, every 10\(Self.noBreak)s while this window is open, and asks for nothing and writes nothing there.",
                "the field",
            ])
        #expect(
            try entry(machines)
                == HostEntry(
                    label: "SSH host to add to Machines", placeholder: "Host or alias, as in ssh build-box", button: "Add",
                    voiceOver: "Add the host typed to Machines", refusal: nil, named: []))
    }

    @Test func aNameThatIsNotAHostsIsRefusedInWordsAndKeptInTheField() throws {
        let refused = try entry(try section(try page(named: "sessions-machine-refused"), "machines"))
        #expect(
            refused.refusal == "Not added: “-oProxyCommand=sh” starts with a dash, as ssh's options do. CC takes a host's name or alias, and no option.")
        #expect(refused.named == ["build-box", "someone@mini.local", "ci@runner-7"])
        // Add sends what is typed, trimmed, and the field empties only for a name it takes.
        #expect(refused.change(for: "  pi@garage  ") == .add("pi@garage") && refused.takes("  pi@garage  "))
        #expect(refused.change(for: " \n") == nil)
        #expect(refused.change(for: "build-box") == .add("build-box") && !refused.takes("build-box"))
        #expect(!refused.takes("-oProxyCommand=sh") && !refused.takes("two words"))

        let words = { (typed: String, fault: HostFault) in SessionsPresenter.hostRefusalWords(HostRefusal(typed: typed, fault: fault)) }
        #expect(
            words("box;rm -rf ~", .notAName)
                == "“box;rm -rf ~” is not a host's name: letters, digits, “.”, “_” and “-”, with someone@ before them or not, neither part starting with a dot or a dash.")
        #expect(words(String(repeating: "a", count: 300), .tooLong) == "“\(String(repeating: "a", count: 59))…” is longer than the 255 characters a host's name can have.")
        #expect(words("build-box", .named) == "“build-box” is in Machines already.")
        #expect(words("eleventh", .full) == "Machines holds 10 hosts at most. Remove one to add another.")
        #expect(words("line\nbreak", .notAName).hasPrefix("“line break” is not"))
    }

    @Test func aNameIsTakenOnlyAsAHostsNameTheCoreReadsNotNamedYetAndTenAtMost() {
        let named = ["build-box"]
        #expect(Machines.check("someone@mini.local", named: named) == .success("someone@mini.local"))
        #expect(Machines.check(" _gpu-box.lan ", named: named) == .success("_gpu-box.lan"))
        #expect(Machines.check("-oProxyCommand=sh", named: named) == .failure(.startsWithDash))
        for typed in ["", "two words", "a@b@c", ".hidden", "user@-o", "user@.x", "box;id", "bøx", "box\nid", "@box", "box@"] {
            #expect(Machines.check(typed, named: named) == .failure(typed.hasPrefix("-") ? .startsWithDash : .notAName), "\(typed)")
        }
        #expect(Machines.check(String(repeating: "a", count: 256), named: named) == .failure(.tooLong))
        #expect(Machines.check(String(repeating: "a", count: 255), named: named) == .success(String(repeating: "a", count: 255)))
        #expect(Machines.check("build-box", named: named) == .failure(.named))
        let ten = (1...10).map { "box-\($0)" }
        #expect(Machines.check("box-11", named: ten) == .failure(.full))

        // Add and Remove: a refusal is kept until a host is added or removed.
        var machines = Machines(hosts: named)
        machines = machines.changed(.add("box;id"))
        #expect(machines.hosts == named && machines.refusal == HostRefusal(typed: "box;id", fault: .notAName))
        machines = machines.changed(.add(" mini "))
        #expect(machines.hosts == ["build-box", "mini"] && machines.refusal == nil)
        machines = machines.changed(.remove("build-box"))
        #expect(machines.hosts == ["mini"])
    }

    @Test func theHostsAreKeptUnderOneKeyOfTheAppsInTheirOrderAndNoneRemovesIt() throws {
        let suite = "com.commitcycle.mac.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HostsStore(defaults: defaults)
        #expect(store.hosts.isEmpty)
        store.setHosts(["someone@mini.local", "build-box"])
        #expect(defaults.stringArray(forKey: "sshHosts") == ["someone@mini.local", "build-box"])
        #expect(HostsStore(defaults: defaults).hosts == ["someone@mini.local", "build-box"])
        let keys = Set((defaults.persistentDomain(forName: suite) ?? [:]).keys)
        #expect(keys == ["sshHosts"] && keys.isSubset(of: AppDefaults.owned))
        store.setHosts([])
        #expect(defaults.object(forKey: "sshHosts") == nil)
        // What the defaults hold that is not a host's name reads as none, and so does one kept
        // twice or past the tenth.
        defaults.set(["build-box", "-oProxyCommand=sh", "build-box", "two words"] + (1...12).map { "box-\($0)" }, forKey: "sshHosts")
        #expect(HostsStore(defaults: defaults).hosts == ["build-box"] + (1...9).map { "box-\($0)" })
        defaults.set("build-box", forKey: "sshHosts")
        #expect(HostsStore(defaults: defaults).hosts.isEmpty)
        #expect(HostsStore(holding: ["build-box", "build-box"]).hosts == ["build-box"])
    }

    // MARK: - Places

    /// Every row of every state with a host leads to a task's page or another board's sessions,
    /// or nowhere; Machines' buttons remove a host; and no word, line or label leads to the console.
    @Test func everyPlaceIsATasksPageOrABoardsSessionsAndNoneIsTheConsoles() throws {
        var reached: Set<String> = []
        for (name, state) in SessionsFixtures.named where name.hasPrefix("sessions-machine") {
            let page = try #require(StudioPresenter.screen(state, appearance: .system, context: Self.context).page)
            for section in page.sections where section.id.hasPrefix("host ") || section.id == "machines" {
                for row in rows(section) {
                    switch row.place {
                    case .task?: reached.insert("task")
                    case .sessions?: reached.insert("sessions")
                    case nil: break
                    case let other?: Issue.record("\(name): \(row.id) opens \(other)")
                    }
                    #expect(row.voiceOver.contains(row.title), "\(name): \(row.id)")
                    for button in row.actions {
                        guard case .hosts(.remove(let host)) = button.action, host == row.title else {
                            Issue.record("\(name): \(row.id) has \(button.text)")
                            continue
                        }
                    }
                    let words = ([row.title, row.voiceOver] + row.lines + row.code).joined(separator: " ")
                    for console in LinkTests.consoleWords { #expect(!words.contains(console), "\(name): \(words)") }
                    #expect(!words.contains("://"), "\(name): \(words)")
                }
            }
        }
        #expect(reached == ["task", "sessions"])
    }
}
