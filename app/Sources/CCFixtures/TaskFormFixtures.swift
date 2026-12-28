import CCBoardView
import CCStudioModel
import Foundation

/// CC-38's forms and their confirmation sheets in each state the task names, with fixture
/// data: a new task, empty, with its error, with the board's address known, and with no
/// answer; a task filed on a plan's item, and the difference of a stale one; the scoping form
/// with the board's auto-triage offered as choices, refused by the board under the field it
/// is about, with a field the core could not read whole, waiting on its sheet, with the
/// interview's draft, and with no model to draft; and asking for access, as it opens and
/// refused. CC-74: the scope form with the title and the files the task expects to touch, and
/// with the task's spec unread; and the amendment of a started task's ask, as the person
/// signed in and while nobody is. CC-85: the scope form's preview of the gate as the person
/// types: answers missing, a zone waiting on its owner, and ready. Each form is the app's own ``TaskForm``, driven to its state
/// as a person would drive it, with what its write's sheet would answer. Foundation only, so
/// that the tests on Linux read the same forms as the pictures.
public enum TaskFormFixtures {
    /// The board the forms are of: pow/commitcycle, whose map holds four zones.
    public static let board = StudioFixtures.commitcycle

    /// The zone map the forms read.
    public static let zones: [BoardView.Zone] = StudioFixtures.commitcycleView().zones?.rows ?? []

    /// Every state of the forms, by name, in the order the catalog draws them.
    public static let names = [
        "new-task", "new-task-empty", "new-task-known", "new-task-no-answer", "file-task", "file-difference", "scope",
        "scope-refused", "scope-cut", "scope-busy", "scope-drafted", "scope-no-model", "access", "access-refused",
        // CC-74
        "scope-files", "scope-unread", "amend", "amend-signed-out",
        // CC-85
        "scope-gate", "scope-gate-waiting", "scope-gate-ready",
    ]

    /// The address the board's last done write said it records: the pairer's (CC-29).
    public static let pairer = "owner@example.com"

    /// CC-85: the non-goals the person types into CC-1450's scope form.
    public static let gateNonGoals = "It does not change who owns a zone, or how a zone's risk is set."

    /// CC-1450 in Triage, as its page reads: a title, a goal the person wrote at intake, one
    /// criterion, and the board's auto-triage draft.
    public static func triageTask() -> PageView.TaskPage {
        var task = PageFixtures.task()
        task.id = "CC-1450"
        task.title = "Show a zone's owner beside its risk in the task drawer"
        task.state = "Triage"
        task.priority = .noPriority
        task.topics = .init(rows: [])
        task.goal = "The drawer says who owns each zone the task touches."
        task.nonGoals = nil
        task.qualityGate = nil
        task.branch = nil
        task.owner = nil
        task.planId = nil
        task.planItem = nil
        task.criteria = .init(rows: [.init(text: "The drawer names the owner of each zone.")])
        task.zones = .init(rows: [])
        task.grant = .noGrant
        task.files = .init(rows: [])
        task.note = nil
        task.prs = .init(rows: [])
        task.history = .init(rows: [.init(at: StudioFixtures.iso(-3_600), head: "Created", by: pairer)], more: false)
        task.scope = PageView.TaskScope(
            mode: .standard, cut: [],
            draft: BoardWrite.Draft(
                goal: "The task drawer names the owner of each zone the task touches, beside the zone's risk.",
                nonGoals: "Does not change who owns a zone, and does not touch the zone map.",
                acceptanceCriteria: [
                    "Each zone in the drawer shows its owner's name.", "A zone with no owner says so in words.",
                ],
                affectedZones: [.init(id: "contracts", mode: .read, why: "the drawer reads the zone's owner from the shared contract")],
                qualityGate: "visual review", topics: ["frontend", "design"], priority: .medium))
        return task
    }

    /// CC-1440 in Todo, scoped: it declared the schema, written.
    public static func todoTask() -> PageView.TaskPage {
        var task = triageTask()
        task.id = "CC-1440"
        task.title = "The gate's refusal names the field it checked"
        task.state = "Todo"
        task.priority = .high
        task.topics = .init(rows: ["backend"])
        task.goal = "When the gate refuses a start, its sentence names the field of the spec it checked, so the agent knows what to fix."
        task.nonGoals = "Does not change what the gate checks."
        task.qualityGate = "regression suite"
        task.criteria = .init(rows: [.init(text: "Each refusal names one field."), .init(text: "The console shows the field's name.")])
        task.zones = .init(rows: [.init(id: "schema", mode: .write)])
        task.expectedFiles = .init(rows: ["apps/api/src/gate.ts"])
        task.scope = PageView.TaskScope(mode: .standard)
        return task
    }

    /// CC-1438 In Progress, started against its answers: the amendment's (CC-74).
    public static func startedTask() -> PageView.TaskPage {
        var task = todoTask()
        task.id = "CC-1438"
        task.title = "The closing gate names each file that avoided the hook"
        task.state = "In Progress"
        task.goal = "When the closing gate refuses a close, its sentence names each file of the diff that no mutation event covers."
        task.nonGoals = "Does not change what the closing gate checks."
        task.criteria = .init(rows: [.init(text: "The refusal names each file."), .init(text: "A file is named once, however often it changed.")])
        task.branch = "task/CC-1438-the-closing-gate-names-each-file"
        task.scope = nil
        return task
    }

    /// The task's spec whole, as the core answers `task.spec` for it (CC-74): what its page
    /// shows, each field whole but those in `cut`, which it leaves out; and whether the task
    /// declares its zones at all (CC-87), unsaid unless given.
    public static func spec(of task: PageView.TaskPage, cut: [TaskSpecRead.Field] = [], zonesDeclared: Bool? = nil) -> TaskSpecRead.Answer {
        func unless<T>(_ field: TaskSpecRead.Field, _ value: T) -> T? { cut.contains(field) ? nil : value }
        return TaskSpecRead.Answer(
            board: board.description, task: task.id, status: .content, state: task.state, title: unless(.title, task.title),
            goal: unless(.goal, task.goal ?? ""), nonGoals: unless(.nonGoals, task.nonGoals ?? ""),
            acceptanceCriteria: unless(.acceptanceCriteria, task.criteria.rows.map(\.text)),
            affectedZones: unless(.affectedZones, task.zones.rows.map { BoardWrite.Zone(id: $0.id, mode: $0.mode) }),
            qualityGate: unless(.qualityGate, task.qualityGate ?? "none"), mode: BoardWrite.TaskMode(rawValue: task.mode.rawValue),
            topics: unless(.topics, task.topics.rows), priority: task.priority, expectedFiles: unless(.expectedFiles, task.expectedFiles.rows),
            zonesDeclared: zonesDeclared, cut: cut)
    }

    /// CC-1450's spec as a core answers it since CC-87: the board holds no list of its zones.
    public static var gateSpec: TaskSpecRead.Answer { spec(of: triageTask(), zonesDeclared: false) }

    /// The person signed in on this Mac, who owns the board's organization: who an amendment goes as.
    public static let person = ProposedWrite.Decider.person(email: pairer, ownsOrganization: true)

    /// The Studio's pages that write a task, by name, in the order the catalog draws them:
    /// CC-1450 in Triage, with Scope it… and Move to Todo; CC-1440 in Todo, with Edit the
    /// spec… and Ask for access…; and P-1 with an item unfiled and one stale, each with its
    /// File a task… or File the difference…
    public static var pageStates: [(name: String, state: StudioState)] {
        [
            ("task-triage", page(.task(board, "CC-1450"), task: triageTask())),
            ("task-todo", page(.task(board, "CC-1440"), task: todoTask())),
            ("plan-unfiled", page(.plan(StudioFixtures.ccApp, "P-1"), plan: planWithItemsToFile())),
        ]
    }

    /// A page read, open over its board's room.
    public static func page(_ place: Place, task: PageView.TaskPage? = nil, plan: PageView.Plan? = nil) -> StudioState {
        var state = StudioFixtures.read([StudioFixtures.commitcycleView(), StudioFixtures.ccAppView()], showing: place.board ?? board)
        state.open(place)
        guard let address = place.page else { return state }
        state.receive(
            PageView.Snapshot(
                page: "page-1", board: address.board, place: address.place, state: .content, lastOkAt: StudioFixtures.iso(-9),
                task: task, plan: plan))
        return state
    }

    /// P-1 as the plan page's content reads it, with two items more in its current phase: one
    /// no task is filed on, and one whose text changed after its task was filed.
    public static func planWithItemsToFile() -> PageView.Plan {
        var plan = PageFixtures.plan()
        let last = plan.phases.rows.count - 1
        plan.phases.rows[last].items.rows += [
            PageView.Item(
                key: "13", ref: "P-1#13", text: "New task, scoping and asking for access, from the app", state: .unfiled,
                why: "No task is filed on it yet."),
            PageView.Item(
                key: "14", ref: "P-1#14", text: "The Studio's pages show what a task touched, and why", state: .stale,
                why: "The item changed in r3, after CC-21 was filed against its earlier text.",
                tasks: .init(rows: [.init(taskId: "CC-21", title: "Every click opens inside the app", state: "Done", current: false)])),
        ]
        return plan
    }

    /// A form's context: the task's page, the board's map, and the pairer when the app knows it;
    /// the task's spec whole as the core answers it, and who is signed in (CC-74).
    static func context(
        task: PageView.TaskPage? = nil, pairer: String? = nil, spec: TaskSpecRead.Answer? = nil, person: ProposedWrite.Decider = .pairedMac
    ) -> TaskForm.Context {
        TaskForm.Context(task: task, zones: zones, pairer: pairer, spec: spec ?? task.map { self.spec(of: $0) }, person: person)
    }

    /// The core's words when the board did not answer a read in time.
    public static let unanswered = "dash.commitcycle.com did not answer within 20 s."

    /// The board's refusal of an unknown zone, word for word (pow/commitcycle
    /// apps/api/src/gate.ts, unknownZoneMessage).
    public static let unknownZone =
        "This board has no zone called \"billing\". It holds: schema, contracts, enforcement, brand. Declaring one that does not exist gives the gate nothing to open and the closing check nothing to compare against."

    /// The interview's answer with no model configured, word for word (routes/drafting.ts).
    public static let noModel = "No model is configured for this deployment. Fill in the four fields directly."

    /// The board's refusals of an access request's reason and alternative, word for word
    /// (apps/api/src/escalation.ts, requestAccess).
    public static let shortReason =
        "Say why the work genuinely needs this, in a sentence of at least 4 words. The owner is deciding, not rubber-stamping."
    public static let shortAlternative =
        "Say what you would do if the answer were no, in at least 4 words. Half the time writing this down shows the access was not needed — and it gives the owner something to weigh the yes against."

    /// The rules' draft, as the board's interview answers it with no model (interview/deterministic.ts).
    public static let rulesDraft = BoardWrite.Draft(
        goal: "Show a zone's owner beside its risk in the task drawer.",
        unknowns: [
            "goal — this is your own sentence, copied word for word. A rule cannot turn a request into a goal: say what the change should DO, in one or two sentences.",
            "acceptance_criteria — how would someone else know it worked? Two to five observable outcomes, not tasks.",
        ],
        notice: "Drafted by rules, not a model: a rule cannot read the code. Check each answer before you choose it.")

    /// A write's sheet that answers at once, with `outcome`; nil, a sheet left open.
    static func answering(_ outcome: WriteOutcome?) -> TaskForm.Propose {
        { _, closed in
            if let outcome { closed(outcome) }
            return true
        }
    }

    /// The form of a state, driven there.
    @MainActor
    public static func form(named name: String) -> TaskForm {
        let item = (plan: "P-3", item: "8", text: "The drawer shows each zone's owner beside its risk.")
        switch name {
        case "new-task":
            return TaskForm(.newTask(board), context: context(), propose: answering(nil))
        case "new-task-empty":
            let form = TaskForm(.newTask(board), context: context(), propose: answering(nil))
            form.submit()
            return form
        case "new-task-known":
            let form = TaskForm(.newTask(board), context: context(pairer: pairer), propose: answering(nil))
            form.edit(.title, "Show a zone's owner beside its risk in the task drawer")
            return form
        case "new-task-no-answer":
            let form = TaskForm(
                .newTask(board), context: context(),
                propose: answering(
                    .failed(
                        message:
                            "dash.commitcycle.com did not answer within 10 s, and nothing was sent again. The board may have done it: the page shows it after the next read.",
                        sent: true)))
            form.edit(.title, "Show a zone's owner beside its risk in the task drawer")
            form.submit()
            return form
        case "file-task":
            return TaskForm(
                .fileTask(board, plan: item.plan, item: item.item, text: item.text, stale: false), context: context(pairer: pairer),
                propose: answering(nil))
        case "file-difference":
            return TaskForm(
                .fileTask(board, plan: item.plan, item: "4", text: "Answer access requests from the review page, and from the drawer.", stale: true),
                context: context(), propose: answering(nil))
        case "scope":
            return TaskForm(.scope(board, task: "CC-1450"), context: context(task: triageTask()), propose: answering(nil))
        case "scope-refused":
            var task = triageTask()
            task.scope?.draft?.affectedZones = [.init(id: "billing", mode: .write, why: "the request names billing")]
            let failure = BoardWrite.Failure(field: "affected_zones", message: unknownZone)
            let form = TaskForm(
                .scope(board, task: task.id), context: context(task: task),
                propose: answering(.refused(http: 422, message: unknownZone, failures: [failure])))
            form.use(.zones)
            form.submit()
            return form
        case "scope-cut":
            // CC-74: the core read the goal past what it answers whole: the page shows what it holds of it.
            var task = todoTask()
            task.goal = String(repeating: "The gate's refusal names the field it checked. ", count: 70).trimmingCharacters(in: .whitespaces)
            return TaskForm(.scope(board, task: task.id), context: context(task: task, spec: spec(of: task, cut: [.goal])), propose: answering(nil))
        case "scope-busy":
            let form = TaskForm(.scope(board, task: "CC-1450"), context: context(task: triageTask()), propose: answering(nil))
            form.use(.goal)
            form.use(.criteria)
            form.choose(.priority, BoardView.Priority.medium.rawValue)
            form.submit()
            return form
        case "scope-drafted":
            var task = triageTask()
            task.scope = PageView.TaskScope(mode: .standard)
            let form = TaskForm(
                .scope(board, task: task.id), context: context(task: task),
                propose: answering(.done(recordedBy: nil, made: WriteMade(draft: rulesDraft))))
            form.extra()
            return form
        case "scope-no-model":
            var task = triageTask()
            task.scope = PageView.TaskScope(mode: .standard)
            let form = TaskForm(
                .scope(board, task: task.id), context: context(task: task), propose: answering(.refused(http: 501, message: noModel)))
            form.extra()
            return form
        case "access":
            return TaskForm(.askForAccess(board, task: "CC-1440"), context: context(task: todoTask(), pairer: pairer), propose: answering(nil))
        // CC-74
        case "scope-files":
            let form = TaskForm(.scope(board, task: "CC-1440"), context: context(task: todoTask()), propose: answering(nil))
            form.edit(.title, "The gate's refusal names the field of the spec it checked")
            form.edit(.expectedFiles, "apps/api/src/gate.ts\napps/api/test/gate.test.ts\npackages/contracts/")
            return form
        case "scope-unread":
            let unread = TaskSpecRead.Answer(board: board.description, task: "CC-1450", status: .unreachable, message: unanswered)
            return TaskForm(.scope(board, task: "CC-1450"), context: context(task: triageTask(), spec: unread), propose: answering(nil))
        case "amend":
            let form = TaskForm(.amend(board, task: "CC-1438"), context: context(task: startedTask(), person: person), propose: answering(nil))
            form.edit(.criteria, "The refusal names each file.\nA file is named once, however often it changed.\nThe refusal says how many files it names.")
            return form
        case "amend-signed-out":
            return TaskForm(.amend(board, task: "CC-1438"), context: context(task: startedTask()), propose: answering(nil))
        // CC-85: the preview of the gate, as the core answers it for the answers the form holds.
        case "scope-gate":
            // CC-1450 as it opens: its goal and one criterion; no non-goals, no quality gate, and no
            // list of zones, which the form declares as chosen when sent, none so far, as the
            // console's does (CC-87): the gate misses only the non-goals.
            let form = TaskForm(.scope(board, task: "CC-1450"), context: context(task: triageTask(), spec: gateSpec), propose: answering(nil))
            form.hold(.said(GateReadiness.Readiness(score: 3, spec: [GateReadinessFixtures.gap(.nonGoals)], ready: false)))
            return form
        case "scope-gate-waiting":
            // Its non-goals typed, the schema written and a quality gate chosen: REQ-512 waits on the schema's owner.
            let form = TaskForm(.scope(board, task: "CC-1450"), context: context(task: triageTask(), spec: gateSpec), propose: answering(nil))
            form.edit(.nonGoals, gateNonGoals)
            form.setZone("schema", .write)
            form.choose(.qualityGate, "visual review")
            let message = GateReadinessFixtures.waiting(name: "Database schema", owner: pairer, request: "REQ-512", board: board.description)
            let check = GateReadiness.ZoneCheck(zone: "schema", why: .approval, request: "REQ-512", message: message)
            form.hold(.said(GateReadiness.Readiness(score: 5, zones: [check], ready: false)))
            return form
        case "scope-gate-ready":
            // The same, reading the shared contracts rather than writing the schema: nothing waits.
            let form = TaskForm(.scope(board, task: "CC-1450"), context: context(task: triageTask(), spec: gateSpec), propose: answering(nil))
            form.edit(.nonGoals, gateNonGoals)
            form.setZone("contracts", .read)
            form.choose(.qualityGate, "visual review")
            form.hold(.said(GateReadiness.Readiness(score: 5, zones: [], ready: true)))
            return form
        case "access-refused":
            let form = TaskForm(
                .askForAccess(board, task: "CC-1440"), context: context(task: todoTask(), pairer: pairer),
                propose: answering(
                    .refused(
                        http: 422, message: "\(shortReason) \(shortAlternative)",
                        failures: [
                            BoardWrite.Failure(field: "reason", message: shortReason),
                            BoardWrite.Failure(field: "alternative", message: shortAlternative),
                        ])))
            form.edit(.reason, "Needs the schema.")
            form.edit(.alternative, "Wait.")
            form.submit()
            return form
        default:
            preconditionFailure("no task form state \(name)")
        }
    }

    /// The confirmation sheets of CC-38's writes, in the order the catalog draws them after
    /// CC-29's: a new task with the address unknown and known, a task filed on an item, a
    /// scope, a move to Todo, a draft asked for and the draft come back, an access request,
    /// and a scope the board refused.
    public static let sheets: [WriteFixtures.State] = {
        let triage = triageTask()
        let scope = BoardWrite.TaskScope(
            task: triage.id, goal: triage.scope?.draft?.goal, acceptanceCriteria: triage.scope?.draft?.acceptanceCriteria,
            priority: .medium)
        let access = ProposedWrite(
            board: board,
            task: .askForAccess(
                task: "CC-1440", title: "The gate's refusal names the field it checked", zone: "schema", zoneName: "Database schema",
                mode: .write,
                reason: "CC-1440 declared Database schema at scoping. From its spec: When the gate refuses a start, its sentence names the field of the spec it checked.",
                alternative: "The refusal keeps its sentence, and the field is named in the console only."))
        let create = ProposedWrite(board: board, task: .create(title: triage.title, requestedBy: nil))
        let scoped = ProposedWrite(board: board, task: .scope(title: triage.title, fields: scope))
        let interview = ProposedWrite(board: board, task: .interview(task: triage.id, request: triage.title))
        // CC-74: a scope of the title and the files, and the amendment of a started task's ask.
        let todo = todoTask()
        let files = ProposedWrite(
            board: board,
            task: .scope(
                title: todo.title,
                fields: BoardWrite.TaskScope(
                    task: todo.id, title: "The gate's refusal names the field of the spec it checked",
                    expectedFiles: ["apps/api/src/gate.ts", "apps/api/test/gate.test.ts", "packages/contracts/"])))
        let started = startedTask()
        let amendment = BoardWrite.TaskAmend(
            task: started.id,
            acceptanceCriteria: ["The refusal names each file.", "A file is named once, however often it changed.", "The refusal says how many files it names."])
        var amend = ProposedWrite(board: board, task: .amend(title: started.title, fields: amendment))
        let amendSignedOut = amend
        amend.decider = person
        return [
            WriteFixtures.State(name: "task-new", write: create, recorder: nil, state: .ready(note: nil)),
            WriteFixtures.State(
                name: "task-new-known", write: ProposedWrite(board: board, task: .create(title: triage.title, requestedBy: pairer)),
                recorder: pairer, state: .ready(note: nil)),
            WriteFixtures.State(
                name: "task-file",
                write: ProposedWrite(
                    board: board,
                    task: .file(plan: "P-3", item: "8", itemText: "The drawer shows each zone's owner beside its risk.", title: nil)),
                recorder: nil, state: .ready(note: nil)),
            WriteFixtures.State(name: "task-scope", write: scoped, recorder: pairer, state: .ready(note: nil)),
            WriteFixtures.State(
                name: "task-todo", write: ProposedWrite(board: board, task: .todo(task: triage.id, title: triage.title)), recorder: pairer,
                state: .ready(note: nil)),
            WriteFixtures.State(name: "task-interview", write: interview, recorder: nil, state: .ready(note: nil)),
            WriteFixtures.State(name: "task-access", write: access, recorder: pairer, state: .ready(note: nil)),
            WriteFixtures.State(
                name: "task-new-done", write: create, recorder: nil, state: .done(recordedBy: "unknown", made: WriteMade(task: "CC-1451"))),
            WriteFixtures.State(
                name: "task-access-done", write: access, recorder: pairer,
                state: .done(recordedBy: pairer, made: WriteMade(task: "CC-1440", request: "REQ-92"))),
            WriteFixtures.State(name: "task-scope-refused", write: scoped, recorder: pairer, state: .refused(http: 422, message: unknownZone)),
            // CC-74
            WriteFixtures.State(name: "task-scope-files", write: files, recorder: pairer, state: .ready(note: nil)),
            WriteFixtures.State(name: "task-amend", write: amend, recorder: pairer, state: .ready(note: nil)),
            WriteFixtures.State(name: "task-amend-signed-out", write: amendSignedOut, recorder: pairer, state: .signIn),
            WriteFixtures.State(name: "task-amend-done", write: amend, recorder: pairer, state: .done(recordedBy: pairer, made: WriteMade(task: started.id))),
        ]
    }()
}

/// A form held in one fixture state, for the catalog: its controls change nothing, and
/// nothing is sent.
@MainActor
public final class TaskFormFixtureModel: TaskFormViewModel {
    public var onChange: (@MainActor () -> Void)?
    public let screen: TaskFormScreen

    public init(_ screen: TaskFormScreen) {
        self.screen = screen
    }

    /// The form of a named state of ``TaskFormFixtures``.
    public convenience init(named name: String) {
        self.init(TaskFormFixtures.form(named: name).screen)
    }

    public func edit(_ field: TaskFormFieldID, _ text: String) {}
    public func choose(_ field: TaskFormFieldID, _ option: String) {}
    public func setZone(_ zone: String, _ mode: BoardView.Mode?) {}
    public func use(_ field: TaskFormFieldID) {}
    public func submit() {}
    public func extra() {}
    public func cancel() {}
}
