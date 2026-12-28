import CCBoardView
import CCFixtures
import Foundation
import Testing

@testable import CCStudioModel

/// The scope form's preview of the gate (CC-85): as the person types, the form asks the core how
/// near its task is to the gate, with the answers as they stand, once per change and one ask at a
/// time, and shows what it says; it proposes nothing and reads nothing else for it, sends what it
/// would have sent without it, and never keeps Save from sending.
@Suite @MainActor struct ScopeReadinessTests {
    let board = TaskFormFixtures.board

    /// The core's word, as the test says: what each ask carried, and an answer for each.
    actor ReadinessStandIn: GateReadinessReading {
        private(set) var asked: [GateReadiness.Answers] = []
        private let answer: @Sendable (GateReadiness.Answers) -> GateReadiness.Readiness?

        init(_ answer: @escaping @Sendable (GateReadiness.Answers) -> GateReadiness.Readiness?) {
            self.answer = answer
        }

        func readiness(board: BoardName, task: String, answers: GateReadiness.Answers) async -> GateReadiness.Readiness? {
            asked.append(answers)
            return answer(answers)
        }
    }

    /// A stand-in whose asks each wait until the test lets them answer, in order.
    actor HeldReadiness: GateReadinessReading {
        private(set) var asked: [GateReadiness.Answers] = []
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func readiness(board: BoardName, task: String, answers: GateReadiness.Answers) async -> GateReadiness.Readiness? {
            asked.append(answers)
            await withCheckedContinuation { waiting.append($0) }
            return GateReadiness.Readiness(score: asked.count, ready: false)
        }

        var waitingCount: Int { waiting.count }

        func answerFirst() {
            if !waiting.isEmpty { waiting.removeFirst().resume() }
        }
    }

    /// What the stand-in says: the goal and the non-goals counted, as a count only the test keeps.
    static let counted: @Sendable (GateReadiness.Answers) -> GateReadiness.Readiness? = { answers in
        let gaps = [
            (answers.goal ?? "").isEmpty ? GateReadiness.Gap(field: .goal, message: "Say what this should do. One sentence is enough.") : nil,
            (answers.nonGoals ?? "").isEmpty ? GateReadiness.Gap(field: .nonGoals, message: "Say what this must NOT do.") : nil,
        ].compactMap { $0 }
        return GateReadiness.Readiness(score: 5 - gaps.count, spec: gaps, zones: gaps.isEmpty ? [] : nil, ready: gaps.isEmpty)
    }

    /// What the stand-in says when the test must tell which answers an answer is of: a gap whose
    /// words are the answers themselves.
    static let echo: @Sendable (GateReadiness.Answers) -> GateReadiness.Readiness? = { answers in
        GateReadiness.Readiness(score: 1, spec: [GateReadiness.Gap(field: .goal, message: String(describing: answers))], ready: false)
    }

    func field(_ id: TaskFormFieldID, in form: TaskForm) throws -> TaskFormField {
        try #require(form.screen.fields.first { $0.id == id })
    }

    /// Lets the work under test run until `condition`, which asks a stand-in, holds: as `until`.
    func eventually(within limit: Duration = waitLimit, _ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + limit
        while !(await condition()) {
            try #require(ContinuousClock.now < deadline, "never got there")
            await Task.yield()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func scope(
        _ task: PageView.TaskPage = TaskFormFixtures.triageTask(), spec: TaskSpecRead.Answer? = nil, readiness: (any GateReadinessReading)?,
        desk: TaskFormTests.Desk
    ) -> TaskForm {
        TaskForm(
            .scope(board, task: task.id),
            context: TaskForm.Context(task: task, zones: TaskFormFixtures.zones, spec: spec ?? TaskFormFixtures.spec(of: task)),
            propose: desk.propose, readiness: readiness)
    }

    @Test func eachChangeAsksAgainWithTheAnswersAsTheyStandAndNothingIsProposedOrReadForIt() async throws {
        let desk = TaskFormTests.Desk()
        let core = ReadinessStandIn(Self.counted)
        let specs = SpecStandIn([TaskFormFixtures.spec(of: TaskFormFixtures.triageTask())])
        let task = TaskFormFixtures.triageTask()
        let form = TaskForm(
            .scope(board, task: task.id), context: TaskForm.Context(task: task, zones: TaskFormFixtures.zones), propose: desk.propose,
            reader: specs, readiness: core)

        // Once the spec is read, the form asks with it as read: the zones and the quality gate, which
        // the form shows as none for a board's empty one, left as the board holds them.
        try await until { form.screen.readiness != nil }
        let read = GateReadiness.Answers(goal: task.goal, nonGoals: "", acceptanceCriteria: task.criteria.rows.map(\.text))
        #expect(await core.asked == [read])
        guard case .said(let first)? = form.screen.readiness else {
            Issue.record("no readiness: \(String(describing: form.screen.readiness))")
            return
        }
        #expect(first.score == "Spec 4/5")
        #expect(first.items.map(\.message) == ["Say what this must NOT do."])
        // The gate's words are under the field they are about, and under no other.
        #expect(try field(.nonGoals, in: form).gate == "Say what this must NOT do.")
        #expect(form.screen.fields.filter { $0.gate != nil }.map(\.id) == [.nonGoals])
        #expect(try field(.nonGoals, in: form).voiceOver == "\(TaskFormText.nonGoals). \(TaskFormText.nonGoalsHint). Say what this must NOT do.")
        #expect(form.screen.readiness?.line == "1 answer missing: What it must NOT do")

        // Typing asks again, each time with what is typed.
        form.edit(.nonGoals, "Does not change who owns a zone.")
        try await until { form.screen.readiness == .said(GateReadinessSummary(.init(score: 5, zones: [], ready: true))) }
        #expect(try field(.nonGoals, in: form).gate == nil)
        #expect(form.screen.readiness?.line == GateReadinessSummary.readyNote)
        #expect(form.screen.readiness?.voiceOver == "Spec 5 of 5. Ready for the gate. \(GateReadinessSummary.readyNote)")
        // A zone chosen is sent; chosen and taken back, the zones are as read again, and left out.
        form.setZone("schema", .write)
        form.setZone("schema", nil)
        form.edit(.goal, "   ")
        try await eventually { await core.asked.last?.goal == "" }
        let asked = await core.asked
        #expect(asked.dropFirst().map(\.nonGoals) == Array(repeating: "Does not change who owns a zone.", count: asked.count - 1))
        #expect(asked.contains { $0.affectedZones == [.init(id: "schema", mode: .write)] })
        #expect(asked.last?.affectedZones == nil)
        #expect(asked.allSatisfy { $0.qualityGate == nil })

        // Nothing was proposed, and the spec was read once, as the form opened.
        #expect(desk.proposed.isEmpty)
        #expect(await specs.asked == [task.id])
        // A blank goal is a gap the preview shows; it keeps nothing from being sent.
        try await until { form.screen.readiness.map { if case .said(let summary) = $0 { summary.score == "Spec 4/5" } else { false } } ?? false }
        #expect(form.screen.submit.isEnabled)
    }

    @Test func afterEachChangeOfEveryFieldThePreviewIsOfTheAnswersAsTheyStand() async throws {
        let desk = TaskFormTests.Desk()
        let core = ReadinessStandIn(Self.echo)
        let form = scope(readiness: core, desk: desk)
        let changes: [(String, @MainActor () -> Void)] = [
            ("title", { form.edit(.title, "Show each zone's owner") }),
            ("goal cleared", { form.edit(.goal, "") }),
            ("goal typed", { form.edit(.goal, "The drawer names each zone's owner.") }),
            ("goal from the draft", { form.use(.goal) }),
            ("non-goals", { form.edit(.nonGoals, "No owner changes.") }),
            ("criteria cleared", { form.edit(.criteria, "  \n ") }),
            ("criteria typed", { form.edit(.criteria, "The drawer names the owner.\nEach zone once.") }),
            ("a zone written", { form.setZone("schema", .write) }),
            ("a zone read", { form.setZone("contracts", .read) }),
            ("a zone taken back", { form.setZone("schema", nil) }),
            ("zones from the draft", { form.use(.zones) }),
            ("expected files", { form.edit(.expectedFiles, "apps/api/src/gate.ts") }),
            ("mode", { form.choose(.mode, BoardWrite.TaskMode.spike.rawValue) }),
            ("topics", { form.choose(.topics, "frontend") }),
            ("priority", { form.choose(.priority, BoardView.Priority.high.rawValue) }),
            ("quality gate", { form.choose(.qualityGate, "visual review") }),
        ]
        try await until { form.screen.readiness != nil }
        for (name, change) in changes {
            change()
            let answers = form.readinessAnswers()
            try await eventually { await core.asked.last == answers }
            let shown = try #require(Self.echo(answers))
            try await until { form.screen.readiness == .said(GateReadinessSummary(shown)) }
            #expect(form.screen.readiness == .said(GateReadinessSummary(shown)), "\(name)")
        }
        // The preview asked with what the person typed, and only the answers the board's rules read.
        let last = form.readinessAnswers()
        #expect(last.goal == "The task drawer names the owner of each zone the task touches, beside the zone's risk.")
        #expect(last.acceptanceCriteria == ["The drawer names the owner.", "Each zone once."])
        #expect(last.qualityGate == "visual review")
        #expect(desk.proposed.isEmpty)
    }

    @Test func whatTheFormSendsIsWhatItSendsWithoutThePreview() async throws {
        let withPreview = TaskFormTests.Desk()
        let without = TaskFormTests.Desk()
        let core = ReadinessStandIn(Self.counted)
        let forms = [scope(readiness: core, desk: withPreview), scope(readiness: nil, desk: without)]
        for form in forms {
            form.edit(.nonGoals, "Does not change who owns a zone.")
            form.setZone("contracts", .read)
            form.choose(.qualityGate, "visual review")
            form.submit()
        }
        try await until { forms[0].screen.readiness != nil }
        #expect(withPreview.proposed.count == 1)
        #expect(withPreview.proposed == without.proposed)
        // And the form without a core shows no preview at all.
        #expect(forms[1].screen.readiness == nil)
    }

    @Test func asksGoOneAtATimeAndTheLastOneIsOfTheNewestAnswers() async throws {
        let core = HeldReadiness()
        let preview = GateReadinessPreview(board: board, task: "CC-1450", reader: core)
        var changes = 0
        preview.onChange = { changes += 1 }
        let typed = ["A", "A goal", "A goal.", "A goal. It"].map { GateReadiness.Answers(goal: $0) }
        for answers in typed { preview.update(answers) }
        try await eventually { await core.waitingCount == 1 }
        #expect(await core.asked == [typed[0]])
        // Answered, the preview asks once more, with the newest answers, and not with those between.
        await core.answerFirst()
        try await eventually { await core.waitingCount == 1 && preview.state != .none }
        #expect(await core.asked == [typed[0], typed[3]])
        #expect(preview.state == .said(.init(score: 1, ready: false)))
        await core.answerFirst()
        try await until { preview.state == .said(.init(score: 2, ready: false)) }
        #expect(changes == 2)
        // The same answers again ask nothing; closed, nothing more is asked or shown.
        preview.update(typed[3])
        preview.close()
        preview.update(GateReadiness.Answers(goal: "Another"))
        try await Task.sleep(for: .milliseconds(50))  // A fixed wait: nothing is to happen in it.
        #expect(await core.asked.count == 2)
    }

    @Test func whenTheCoreSaysNothingTheFormSaysSoAndTheBoardStillDecides() async throws {
        let desk = TaskFormTests.Desk()
        let form = scope(readiness: ReadinessStandIn { _ in nil }, desk: desk)
        try await until { form.screen.readiness != nil }
        let line = "CC's core did not say how near CC-1450 is to the gate. pow/commitcycle decides, when the task is moved to In Progress."
        #expect(form.screen.readiness == .unsaid(line))
        #expect(form.screen.readiness?.line == line && form.screen.readiness?.voiceOver == line)
        #expect(form.screen.fields.allSatisfy { $0.gate == nil })
        #expect(form.screen.submit.isEnabled)
    }

    @Test func aFieldTheCoreCouldNotReadWholeIsLeftAsTheBoardHoldsIt() throws {
        let form = TaskFormFixtures.form(named: "scope-cut")
        let answers = form.readinessAnswers()
        #expect(answers.goal == nil)
        #expect(answers.nonGoals != nil && answers.acceptanceCriteria != nil)
        #expect(answers.affectedZones == nil && answers.qualityGate == nil)
        // A quality gate chosen is the one the form would send; chosen back, it is as read again.
        form.choose(.qualityGate, "QA sign-off")
        #expect(form.readinessAnswers().qualityGate == "QA sign-off")
        form.choose(.qualityGate, TaskFormFixtures.todoTask().qualityGate ?? "none")
        #expect(form.readinessAnswers().qualityGate == nil)
    }

    @Test func noOtherFormAsks() async throws {
        let desk = TaskFormTests.Desk()
        let core = ReadinessStandIn(Self.counted)
        let context = TaskForm.Context(task: TaskFormFixtures.startedTask(), zones: TaskFormFixtures.zones, spec: TaskFormFixtures.spec(of: TaskFormFixtures.startedTask()), person: TaskFormFixtures.person)
        let forms = [
            TaskForm(.newTask(board), context: TaskForm.Context(), propose: desk.propose, readiness: core),
            TaskForm(.amend(board, task: "CC-1438"), context: context, propose: desk.propose, readiness: core),
            TaskForm(.askForAccess(board, task: "CC-1440"), context: TaskForm.Context(task: TaskFormFixtures.todoTask()), propose: desk.propose, readiness: core),
        ]
        forms[1].edit(.goal, "Another goal.")
        forms[0].edit(.title, "A task")
        try await Task.sleep(for: .milliseconds(50))  // A fixed wait: nothing is to happen in it.
        #expect(await core.asked.isEmpty)
        #expect(forms.allSatisfy { $0.screen.readiness == nil })
    }

    // MARK: - The catalog's states

    @Test func eachStateOfThePreviewTheCatalogDrawsSaysWhatItsNameSays() throws {
        func summary(_ name: String) throws -> (TaskForm, GateReadinessSummary) {
            let form = TaskFormFixtures.form(named: name)
            guard case .said(let summary)? = form.screen.readiness else { throw Missing("\(name): no readiness") }
            return (form, summary)
        }
        // CC-1450 as it opens: Spec 3/5, its non-goals missing, under its field. It holds no list of
        // zones, which the form declares as chosen when sent, none so far (CC-87): the zones count.
        let (opens, missing) = try summary("scope-gate")
        #expect(missing.score == "Spec 3/5" && missing.headline == "1 answer missing" && missing.tone == .warning)
        #expect(opens.screen.readiness?.line == "1 answer missing: What it must NOT do")
        #expect(try field(.nonGoals, in: opens).gate == GateReadinessFixtures.gap(.nonGoals).message)
        #expect(try field(.zones, in: opens).gate == nil)
        #expect(opens.screen.fields.filter { $0.gate != nil }.map(\.id) == [.nonGoals])
        #expect(opens.readinessAnswers().affectedZones == [])

        // The schema written: Spec 5/5, and REQ-512 waits on the schema's owner, in the gate's words under the zones.
        let (waits, waiting) = try summary("scope-gate-waiting")
        #expect(waiting.score == "Spec 5/5" && waiting.headline == "Waiting for an owner" && waiting.itemsHeading == "A zone waits on its owner")
        #expect(waiting.items.map(\.chip) == [Chip(text: "REQ-512 waiting", tone: .info, voiceOver: "REQ-512 waits on the owner")])
        #expect(waits.screen.readiness?.line == "Waiting for an owner: schema")
        let message = GateReadinessFixtures.waiting(name: "Database schema", owner: TaskFormFixtures.pairer, request: "REQ-512", board: "pow/commitcycle")
        #expect(try field(.zones, in: waits).gate == message)
        #expect(waits.screen.fields.filter { $0.gate != nil }.map(\.id) == [.zones])

        // Ready: the gate would accept it now, and the board decides.
        let (ready, accepted) = try summary("scope-gate-ready")
        #expect(accepted.headline == "Ready for the gate" && accepted.tone == .success)
        #expect(ready.screen.readiness?.line == GateReadinessSummary.readyNote)
        #expect(ready.screen.fields.allSatisfy { $0.gate == nil })

        // Every state proposes what the form would without the preview, and is the app's form as typed.
        #expect(try field(.nonGoals, in: waits).input == .paragraph(TaskFormFixtures.gateNonGoals, placeholder: TaskFormText.nonGoalsPlaceholder))
        for name in ["scope-gate", "scope-gate-waiting", "scope-gate-ready"] {
            let screen = TaskFormFixtures.form(named: name).screen
            #expect(screen.submit.isEnabled, "\(name)")
            // The app's own words never send the person to the console: only the gate's words are the board's.
            guard case .said(let summary)? = screen.readiness else { continue }
            let own = [summary.score, summary.headline, summary.itemsHeading ?? "", summary.note ?? "", screen.readiness?.line ?? ""]
                + summary.items.flatMap { [$0.title, $0.chip?.text ?? ""] }
            #expect(own.allSatisfy { !$0.contains("console") }, "\(name)")
        }
    }

    @Test func theBoardsRefusalTakesThePlaceOfTheGatesWordsUnderItsField() throws {
        let desk = TaskFormTests.Desk()
        let form = scope(readiness: nil, desk: desk)
        form.hold(.said(GateReadiness.Readiness(score: 4, spec: [GateReadinessFixtures.gap(.nonGoals)], ready: false)))
        form.edit(.goal, "The drawer names the owner of each zone, beside its risk.")
        form.submit()
        let refusal = "Say what this must NOT do, as the board refused it."
        desk.close(.refused(http: 422, message: refusal, failures: [BoardWrite.Failure(field: "non_goals", message: refusal)]))
        let refused = try field(.nonGoals, in: form)
        #expect(refused.error == refusal)
        #expect(refused.spokenHint == refusal && refused.voiceOver == "\(TaskFormText.nonGoals). \(refusal)")
    }
}
