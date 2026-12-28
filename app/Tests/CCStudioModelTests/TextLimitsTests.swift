import CCBoardView
import CCFixtures
@testable import CCStudioModel
import Foundation
import Testing

/// What the forms check before they send, as the core and the board check it (CC-87). Each text
/// is counted in UTF-16 code units, as a move's texts are since CC-86: a character outside the
/// first plane, as most emoji, counts two. A text at its limit in such characters is taken, and
/// one a unit past it is refused while it is typed, where the core would refuse it only after
/// Touch ID; counted in characters, each was taken. And a task the board holds with no list of
/// zones at all is scoped with the zones the person chose, or none, as the console's scope form
/// sends it: the gate refuses it until it declares a list, even an empty one.
@Suite @MainActor struct TextLimitsTests {
    let board = TaskFormFixtures.board
    static let wide = "\u{1F600}"

    /// `prefix`, wide characters, an "a" when one unit is left, then `suffix`: `units` UTF-16 units.
    static func filled(_ prefix: String = "", to units: Int, then suffix: String = "") -> String {
        let left = units - prefix.utf16.count - suffix.utf16.count
        return prefix + String(repeating: wide, count: left / 2) + (left % 2 == 1 ? "a" : "") + suffix
    }

    /// A text at `limit` units and one a unit past it, each far shorter in characters.
    static func pair(_ limit: Int, prefix: String = "", then suffix: String = "") -> (at: String, past: String) {
        let at = filled(prefix, to: limit, then: suffix)
        let past = filled(prefix, to: limit + 1, then: suffix)
        #expect(at.utf16.count == limit && past.utf16.count == limit + 1 && past.count < limit, "\(limit)")
        return (at, past)
    }

    func field(_ id: TaskFormFieldID, in form: TaskForm) throws -> TaskFormField {
        try #require(form.screen.fields.first { $0.id == id })
    }

    // MARK: - The task forms

    @Test func aTaskFormsTitleReasonAndAlternativeAreCountedInUTF16CodeUnits() throws {
        #expect(Self.wide.count == 1 && Self.wide.utf16.count == 2)
        let tooLong = "At most 300 characters: the board keeps no more of a title."
        let title = Self.pair(300)

        // A new task's title.
        for (text, takes) in [(title.at, true), (title.past, false)] {
            let desk = TaskFormTests.Desk()
            let form = TaskForm(.newTask(board), context: TaskForm.Context(), propose: desk.propose)
            form.edit(.title, text)
            form.submit()
            #expect(desk.proposed.count == (takes ? 1 : 0), "\(text.utf16.count)")
            #expect(try field(.title, in: form).error == (takes ? nil : tooLong), "\(text.utf16.count)")
        }

        // A task filed on a plan's item: its title, when one is given.
        for (text, takes) in [(title.at, true), (title.past, false)] {
            let desk = TaskFormTests.Desk()
            let form = TaskForm(
                .fileTask(board, plan: "P-1", item: "2", text: "Answer access requests from the review page.", stale: false),
                context: TaskForm.Context(pairer: TaskFormFixtures.pairer), propose: desk.propose)
            form.edit(.title, text)
            form.submit()
            #expect(desk.proposed.count == (takes ? 1 : 0), "\(text.utf16.count)")
            #expect(try field(.title, in: form).error == (takes ? nil : tooLong), "\(text.utf16.count)")
        }

        // An access request's reason and alternative, 500 each.
        let line = Self.pair(500)
        for id in [TaskFormFieldID.reason, .alternative] {
            for (text, takes) in [(line.at, true), (line.past, false)] {
                let desk = TaskFormTests.Desk()
                let form = TaskForm(
                    .askForAccess(board, task: "CC-1440"),
                    context: TaskForm.Context(task: TaskFormFixtures.todoTask(), zones: TaskFormFixtures.zones, pairer: TaskFormFixtures.pairer),
                    propose: desk.propose)
                form.edit(.reason, "The gate's refusal is written in the schema's migrations.")
                form.edit(.alternative, "The refusal stays as it is until the schema's owner answers.")
                form.edit(id, text)
                form.submit()
                #expect(desk.proposed.count == (takes ? 1 : 0), "\(id) at \(text.utf16.count)")
                #expect(
                    try field(id, in: form).error == (takes ? nil : "At most 500 characters: the board's page shows no more."),
                    "\(id) at \(text.utf16.count)")
            }
        }

        // Who asks for a new task, as the core takes it: 100 units of an address at most.
        let asks = Self.pair(100, then: "@example.com")
        #expect(StudioState.isAddress(asks.at) && !StudioState.isAddress(asks.past))
    }

    // MARK: - A plan's sheet

    @Test func aPlansTextsAreCountedInUTF16CodeUnits() {
        let title = Self.pair(200)
        #expect(PlanText.problem(title.at, max: 200, required: true, what: "The title") == nil)
        #expect(
            PlanText.problem(title.past, max: 200, required: true, what: "The title")
                == "The title is 201 characters: the board takes 200 at most. CC cuts nothing you wrote.")
        let item = Self.pair(600)
        #expect(PlanText.linesProblem("First.\n\(item.at)", max: 600, rows: 30, what: "Exit") == nil)
        #expect(
            PlanText.linesProblem("First.\n\(item.past)", max: 600, rows: 30, what: "Exit")
                == "Exit: a line is 601 characters, and the board takes 600 at most. CC cuts nothing you wrote.")
    }

    // MARK: - The administration's forms

    @Test func theAdministrationsTextsAreCountedInUTF16CodeUnits() {
        let board = AdminFixtures.board
        func form(_ target: PageForm.Target, _ ids: [String], initial: [String: String] = [:]) -> PageForm {
            PageForm(
                id: "f", board: board, decider: .admin(board, signedIn: AdminFixtures.signedIn), target: target,
                fields: ids.map { PageFormField(id: $0, label: $0, kind: .text(placeholder: ""), initial: initial[$0] ?? "") }, submit: "Go",
                voiceOver: "Go")
        }
        // Where a verifier looks: a label of 40, and an address of 300.
        let url = form(.addProofURL, ["label", "url"])
        let label = Self.pair(40)
        #expect(url.proposal(["label": label.at, "url": "https://a.example"]).write?.admin == .addProofURL(label: label.at, url: "https://a.example"))
        #expect(url.proposal(["label": label.past, "url": "https://a.example"]).problem == "A label is at most 40 characters.")
        let address = Self.pair(300, prefix: "https://a.example/")
        #expect(url.proposal(["label": "Preview", "url": address.at]).write?.admin == .addProofURL(label: "Preview", url: address.at))
        #expect(url.proposal(["label": "Preview", "url": address.past]).problem == "The address starts with https, and has no spaces.")
        // The proof settings' note, 1,000, and a check's name, 100.
        let notes = form(.proofNotes, ["notes"], initial: ["notes": "Old"])
        let note = Self.pair(1_000)
        #expect(notes.proposal(["notes": note.at]).write?.admin == .proofNotes(note.at))
        #expect(notes.proposal(["notes": note.past]).problem == "The note is at most 1,000 characters.")
        let checks = form(.proofChecks, ["checks"], initial: ["checks": "build"])
        let check = Self.pair(100)
        #expect(checks.proposal(["checks": "build, \(check.at)"]).write?.admin == .proofChecks(["build", check.at]))
        #expect(checks.proposal(["checks": "build, \(check.past)"]).problem == "A check's name is at most 100 characters.")
        // A zone's path, 120, and its owner's address, 254, as a member's.
        let zone = form(.zone, ["zone", "risk", "policy", "owner", "add", "remove"])
        let path = Self.pair(120, prefix: "apps/")
        #expect(zone.proposal(["zone": "schema", "add": path.at]).problem == nil)
        #expect(zone.proposal(["zone": "schema", "add": path.past]).problem == "A path is at most 120 characters, with no spaces.")
        let email = Self.pair(254, then: "@example.com")
        #expect(zone.proposal(["zone": "schema", "owner": email.at]).problem == nil)
        #expect(zone.proposal(["zone": "schema", "owner": email.past]).problem == "The owner is an email address, as name@example.com.")
        let member = form(.addMember, ["email", "role"])
        #expect(member.proposal(["email": email.at]).problem == nil)
        #expect(member.proposal(["email": email.past]).problem == "Type an email address, as name@example.com.")
        // A repository and a binding's name hold no character past the first plane at all: each
        // is counted the same in either unit, and refused with one.
        #expect(PageFormRules.isGitHubRepo("a/" + String(repeating: "r", count: 98)))
        #expect(!PageFormRules.isGitHubRepo("a/" + String(repeating: "r", count: 99)))
        #expect(!PageFormRules.isGitHubRepo("pow/" + Self.wide))
        #expect(PageFormRules.isCredentialName("CC_" + String(repeating: "A", count: 64)))
        #expect(!PageFormRules.isCredentialName("CC_" + String(repeating: "A", count: 65)))
        #expect(!PageFormRules.isCredentialName("CC_" + Self.wide))
    }

    // MARK: - Signing in, and a task's branch

    @Test func anAddressToSignInWithAndATasksBranchAreCountedInUTF16CodeUnits() {
        let email = Self.pair(254, then: "@example.com")
        #expect(AccountPresenter.looksLikeAddress(email.at) && !AccountPresenter.looksLikeAddress(email.past))
        let branch = Self.pair(255, prefix: "task/CC-14-")
        #expect(CyclePlace.binds(branch.at, task: "CC-14") && !CyclePlace.binds(branch.past, task: "CC-14"))
    }

    // MARK: - A task that declares no zones

    @Test func aTaskThatDeclaresNoZonesIsSentWithTheZonesChosenOrNoneAsTheConsoleSendsIt() throws {
        let task = TaskFormFixtures.triageTask()
        func form(_ spec: TaskSpecRead.Answer, _ desk: TaskFormTests.Desk) -> TaskForm {
            TaskForm(.scope(board, task: task.id), context: TaskForm.Context(task: task, zones: TaskFormFixtures.zones, spec: spec), propose: desk.propose)
        }
        func scope(_ desk: TaskFormTests.Desk) -> BoardWrite.TaskScope? {
            if case .taskScope(let scope)? = desk.proposed.last?.params?.fields { scope } else { nil }
        }

        // None chosen: the preview counts the zones, and the form declares none, though nothing
        // else changed; its confirmation says so.
        let desk = TaskFormTests.Desk()
        let none = form(TaskFormFixtures.spec(of: task, zonesDeclared: false), desk)
        #expect(none.readinessAnswers().affectedZones == [])
        none.submit()
        let declared = try #require(scope(desk))
        #expect(declared == BoardWrite.TaskScope(task: task.id, affectedZones: []))
        #expect(TaskFormText.facts(of: declared).map { "\($0.label): \($0.value)" } == ["\(TaskFormText.zones): None"])

        // One chosen: that one, beside the rest of what changed.
        let chosen = TaskFormTests.Desk()
        let one = form(TaskFormFixtures.spec(of: task, zonesDeclared: false), chosen)
        one.setZone("schema", .write)
        one.edit(.nonGoals, "Does not change who owns a zone.")
        #expect(one.readinessAnswers().affectedZones == [GateReadiness.Answers.Zone(id: "schema", mode: .write)])
        one.submit()
        #expect(scope(chosen) == BoardWrite.TaskScope(task: task.id, nonGoals: "Does not change who owns a zone.", affectedZones: [.init(id: "schema", mode: .write)]))

        // A task that declares its zones, or an answer that does not say: as read, not sent.
        for said in [true, nil] as [Bool?] {
            let kept = TaskFormTests.Desk()
            let form = form(TaskFormFixtures.spec(of: task, zonesDeclared: said), kept)
            #expect(form.readinessAnswers().affectedZones == nil, "\(String(describing: said))")
            form.submit()
            #expect(kept.proposed.isEmpty, "\(String(describing: said))")
            #expect(form.screen.notice?.text == "Nothing has changed, so there is nothing to send.")
        }

        // Zones the core could not read whole are left as the board holds them, whatever it says.
        let cutDesk = TaskFormTests.Desk()
        let cut = form(TaskFormFixtures.spec(of: task, cut: [.affectedZones], zonesDeclared: false), cutDesk)
        #expect(try field(.zones, in: cut).input == .readOnly(TaskForm.readOnly(.affectedZones, task: task)))
        #expect(cut.readinessAnswers().affectedZones == nil)
        cut.submit()
        #expect(cutDesk.proposed.isEmpty)
    }
}
