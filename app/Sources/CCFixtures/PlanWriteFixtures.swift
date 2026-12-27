import CCBoardView
import CCStudioModel
import Foundation

/// A plan's writes in the app (CC-39), with fixture data: the confirmation sheet of each write
/// a page or a form proposes, a person's waiting for sign-in, an activation the board refused in
/// its own words, a change done with a consequence that could not land; each form, empty,
/// filled and refused; and the plan's editor reading, editing, and showing what a change does.
/// Foundation only, so that the tests on Linux read the same sheets as the pictures.
public enum PlanWriteFixtures {
    static let board = StudioFixtures.ccApp
    static let planTitle = "CC for Mac: all of CC in the menu bar"

    /// The board's refusal of an activation against a draft that moved, word for word
    /// (pow/commitcycle apps/api/src/routes/plans.ts:387).
    public static let activationRefusal = "P-2 changed meanwhile; read it again"

    /// What the board says of a machine's change to an active plan, word for word (plans.ts, PERSON_ONLY).
    public static let personOnly =
        "Changing a plan is a person’s act — sign in to do it. An agent can propose a change to an active plan or a draft (POST plans/:id/proposals)."

    /// The Markdown a person pasted for a new plan.
    public static let markdown = """
        # The plan page, complete

        ## Phase 1 — The plan page
        - Exit criteria and who checked them
        - Holds and proposals

        ### Exit
        - The owner read the plan page on the Mac

        ## Phase 2 — The history
        - Revisions and what each did to the work
        """

    /// A person's step is the fixtures' signed-in person's (CC-37), owner@example.com, unless
    /// `signedIn` is false: nobody is signed in for the board.
    static func write(
        _ fields: PlanFields, taskTitle: String? = nil, detail: String? = nil, preview: [String] = [], signedIn: Bool = true
    ) -> ProposedWrite {
        let decider: ProposedWrite.Decider =
            fields.isPerson && signedIn ? .person(email: WriteFixtures.person.email, ownsOrganization: true) : .pairedMac
        return ProposedWrite(
            board: board, plan: PlanWrite(fields, planTitle: planTitle, taskTitle: taskTitle, detail: detail, preview: preview), decider: decider)
    }

    static let draftChange = PlanChange(
        plan: "P-2", baseRev: 2, title: "The plan page, complete",
        body: PlanBody(phases: [PlanBody.Phase(key: "f1", title: "Phase 1 — The plan page", items: [PlanBody.Item(key: "1", text: "Exit criteria")])]),
        note: "A closed plan's outcome is its own item.")

    static let personChange = PlanChange(
        plan: "P-1", baseRev: 3, title: planTitle, body: draftChange.body, note: "Notifications wait for the decisions.",
        decisions: [PlanDecision(task: "CC-7", consequence: .deferred), PlanDecision(task: "CC-21", consequence: .move, to: "10")])

    /// Every sheet of a plan's write, in the order the catalog draws them.
    public static let sheets: [WriteFixtures.State] = [
        WriteFixtures.State(
            name: "plan-create", write: ProposedWrite(board: board, plan: PlanWrite(.create(PlanCreate(markdown: markdown)))), recorder: "owner@example.com",
            state: .ready(note: nil)),
        WriteFixtures.State(
            name: "plan-change", write: write(.change(draftChange), preview: ["Title: The plan page → The plan page, complete", "Added #4 A closed plan's outcome in Phase 2 — The history"]),
            recorder: "owner@example.com", state: .ready(note: nil)),
        WriteFixtures.State(
            name: "plan-propose", write: write(.propose(PlanPropose(plan: "P-1", text: "Split the Studio item: the window, then its pages."))),
            recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "plan-link", write: write(.link(PlanLink(task: "CC-19", plan: "P-1", item: "12")), taskTitle: "Flaky tests in the window suite", detail: "Every click opens inside the app"),
            recorder: "owner@example.com", state: .ready(note: nil)),
        WriteFixtures.State(
            name: "plan-activate-sign-in", write: write(.activate(PlanActivate(plan: "P-2", baseRev: 2)), signedIn: false), recorder: nil, state: .signIn),
        WriteFixtures.State(
            name: "plan-activate", write: write(.activate(PlanActivate(plan: "P-2", baseRev: 2))), recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "plan-activate-refused", write: write(.activate(PlanActivate(plan: "P-2", baseRev: 2))), recorder: nil,
            state: .refused(http: 409, message: activationRefusal)),
        // The board no longer takes the person's session (CC-37): this Mac is signed out.
        WriteFixtures.State(
            name: "plan-activate-session-ended", write: write(.activate(PlanActivate(plan: "P-2", baseRev: 2))), recorder: nil,
            state: .refused(http: 401, message: "That session is not valid any more. Sign in again.")),
        WriteFixtures.State(
            name: "plan-change-person",
            write: write(.changePerson(personChange), preview: ["Removed #13 Notifications for a new request", "Changed #12 Every click opens inside the app → Every click opens a page inside the app"]),
            recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "plan-change-done",
            write: write(.changePerson(personChange)), recorder: nil,
            state: .done(
                recordedBy: nil,
                made: WriteMade(plan: "P-1", rev: 4, failed: [PlanFailure(taskId: "CC-21", message: "CC-21 is Done: a finished task is not canceled")]))),
        WriteFixtures.State(
            name: "plan-close", write: write(.close(PlanClose(plan: "P-1", outcome: .achieved, summary: "Shipped to the first two boards."))),
            recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "plan-exit", write: write(.exit(PlanExit(plan: "P-1", phase: "studio", hash: "207438e12ed2bc5603321594840e253d", checked: true)), detail: "VoiceOver reads every row of every page"),
            recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "plan-decide-reject",
            write: write(
                .decide(PlanDecide(plan: "P-1", proposal: 4, decision: .reject, reason: "The sidebar keeps the order the boards were paired in.")),
                detail: "The sidebar lists the boards by name, not by when they were paired."),
            recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "plan-confirm", write: write(.confirm(PlanTaskRef(task: "CC-9")), taskTitle: "A first onboarding, done against the item's earlier text", detail: "#11 · The onboarding"),
            recorder: nil, state: .ready(note: nil)),
        WriteFixtures.State(
            name: "plan-unlink-person", write: write(.unlinkPerson(PlanTaskRef(task: "CC-7")), taskTitle: "Notifications for a new request", detail: "P-1"),
            recorder: nil, state: .done(recordedBy: nil, made: WriteMade(task: "CC-7"))),
    ]

    /// A sheet by name.
    public static func sheet(named name: String) -> WriteFixtures.State? {
        sheets.first { $0.name == name }
    }

    // MARK: - The forms

    /// The items of the content plan, as its page reads them.
    public static let items = PlanStepsPresenter.itemChoices(PageFixtures.plan(named: "content"))

    /// A form in one state: its name, and the form as a fixture holds it.
    public struct Form: Sendable {
        public let name: String
        public let kind: PlanFormKind
        public let signedIn: Bool
        public let values: [String: String]
        public let last: WriteOutcome?

        /// The form held in this state: pressing its buttons proposes nothing.
        @MainActor public func model() -> PlanForm {
            let form = PlanForm(kind, signedIn: signedIn) { _, _ in false }
            for (field, value) in values.sorted(by: { $0.key < $1.key }) { form.set(field, to: value) }
            if let last { form.hold(last) }
            return form
        }
    }

    /// Every form, in the order the catalog draws them.
    public static let forms: [Form] = [
        Form(name: "new-plan", kind: .newPlan(board), signedIn: false, values: [:], last: nil),
        Form(name: "new-plan-filled", kind: .newPlan(board), signedIn: false, values: ["markdown": markdown], last: nil),
        Form(
            name: "new-plan-refused", kind: .newPlan(board), signedIn: false, values: ["markdown": "Some notes, with no phases"],
            last: .refused(http: 422, message: "no items found: a plan needs \"## Phase\" headings with \"- item\" bullets under them, or a docs/fases task table")),
        Form(
            name: "new-plan-too-long", kind: .newPlan(board), signedIn: false,
            values: ["title": String(repeating: "A title that runs on ", count: 11), "markdown": markdown], last: nil),
        Form(name: "propose", kind: .propose(board, plan: "P-1", title: planTitle), signedIn: false, values: ["text": "Split the Studio item: the window, then its pages."], last: nil),
        Form(name: "link", kind: .link(board, plan: "P-1", title: planTitle, items: items), signedIn: false, values: ["task": "CC-19", "item": "12"], last: nil),
        Form(name: "close-sign-in", kind: .close(board, plan: "P-1", title: planTitle), signedIn: false, values: [:], last: nil),
        Form(name: "close", kind: .close(board, plan: "P-1", title: planTitle), signedIn: true, values: ["summary": "Shipped to the first two boards."], last: nil),
        Form(
            name: "reject", kind: .reject(board, plan: "P-1", title: planTitle, proposal: 4, text: "The sidebar lists the boards by name, not by when they were paired."),
            signedIn: true, values: [:], last: nil),
        Form(
            name: "move", kind: .move(board, plan: "P-1", title: planTitle, task: "CC-7", taskTitle: "Notifications for a new request", items: items, person: true),
            signedIn: true, values: [:], last: nil),
    ]

    public static func form(named name: String) -> Form? {
        forms.first { $0.name == name }
    }

    // MARK: - The editor

    /// The body of P-2 as plan.body reads it: the draft of the plan page.
    public static let draftBody = PlanBody(
        goal: "Read every part of a plan in the app, as the console shows it.",
        notYet: ["Writing to a plan from the app"],
        phases: [
            PlanBody.Phase(
                key: "f1", title: "Phase 1 — The plan page", goal: "The plan page shows what the board computed.",
                exit: ["The owner read the plan page on the Mac", "VoiceOver reads every row"], notYet: ["Exit criteria checked from the app"],
                items: [PlanBody.Item(key: "1", text: "Exit criteria and who checked them"), PlanBody.Item(key: "2", text: "Holds and proposals")]),
            PlanBody.Phase(
                key: "f2", title: "Phase 2 — The history",
                items: [
                    PlanBody.Item(key: "3", text: "Revisions and what each did to the work"), PlanBody.Item(key: "4", text: "A closed plan's outcome"),
                ]),
        ])

    public static let draftRead = PlanBodyRead.Answer(
        board: board.description, plan: "P-2", status: .content, rev: 2, state: .draft, title: "The plan page, complete", body: draftBody)

    public static let activeRead = PlanBodyRead.Answer(
        board: board.description, plan: "P-1", status: .content, rev: 3, state: .active, title: planTitle,
        body: PlanBody(
            goal: "A Mac app that shows each paired board from the menu bar and the Studio, read-only, through one core.", stageGate: .enforce,
            notYet: ["Windows and Linux", "AI code review"],
            phases: [
                PlanBody.Phase(
                    key: "f2", title: "Phase 2 · The Studio", goal: "A window with a room for each board, and its pages.",
                    exit: ["Every page is drawn light and dark, at both sizes", "VoiceOver reads every row of every page"],
                    items: [
                        PlanBody.Item(key: "10", text: "The Studio window"), PlanBody.Item(key: "11", text: "The onboarding"),
                        PlanBody.Item(key: "12", text: "Every click opens a page inside the app"),
                    ])
            ]))

    /// What the board says a change to P-1 does: two lines, and two tasks it touches.
    public static let activePreview = BoardPreview.Answer(
        board: board.description, action: .planChangePerson, status: .preview, rev: 3,
        changes: PageView.Rows(rows: [
            BoardPreview.Change(what: .itemRemoved, key: "13", text: "Notifications for a new request"),
            BoardPreview.Change(what: .itemChanged, key: "12", before: "Every click opens inside the app", after: "Every click opens a page inside the app"),
        ]),
        impact: PageView.Rows(rows: [
            BoardPreview.Impact(
                taskId: "CC-7", title: "Notifications for a new request", state: "Todo", item: "13", why: .removed,
                before: "Notifications for a new request", options: [.cancel, .unplanned, .move, .deferred], default: .deferred),
            BoardPreview.Impact(
                taskId: "CC-21", title: "Every click opens inside the app", state: "In Progress", item: "12", why: .changed,
                before: "Every click opens inside the app", after: "Every click opens a page inside the app",
                options: [.rebind, .stale, .move, .deferred], default: .rebind),
        ]))

    /// An editor in one state.
    public struct Editor: Sendable {
        public let name: String
        public let plan: String
        public let signedIn: Bool
        public let read: PlanBodyRead.Answer?
        public let preview: BoardPreview.Answer?
        public let edits: [String: String]

        @MainActor public func model() -> PlanEditor {
            let editor = PlanEditor(
                board: board, plan: plan, title: plan == "P-1" ? planTitle : "The plan page, complete", signedIn: signedIn, reader: HeldPlanReader()
            ) { _, _ in false }
            if let read { editor.hold(read) }
            for (field, value) in edits.sorted(by: { $0.key < $1.key }) { editor.set(field, to: value) }
            if let preview { editor.holdPreview(preview) }
            return editor
        }
    }

    public static let editors: [Editor] = [
        Editor(name: "editor-reading", plan: "P-2", signedIn: false, read: nil, preview: nil, edits: [:]),
        Editor(
            name: "editor-unreadable", plan: "P-2", signedIn: false,
            read: PlanBodyRead.Answer(
                board: board.description, plan: "P-2", status: .refused,
                message: "P-2 holds text this app cannot change as it is. Change it in the console."),
            preview: nil, edits: [:]),
        Editor(name: "editor-draft", plan: "P-2", signedIn: false, read: draftRead, preview: nil, edits: ["note": "A closed plan's outcome is its own item."]),
        Editor(name: "editor-active-sign-in", plan: "P-1", signedIn: false, read: activeRead, preview: nil, edits: [:]),
        Editor(
            name: "editor-refused", plan: "P-2", signedIn: false, read: draftRead,
            preview: BoardPreview.Answer(
                board: board.description, action: .planChange, status: .refused, http: 409,
                message: "P-2 moved to r3 since r2; your change is not applied. Here is what changed meanwhile — review it and send yours against r3."),
            edits: [:]),
        Editor(name: "editor-preview", plan: "P-1", signedIn: true, read: activeRead, preview: activePreview, edits: [:]),
    ]

    public static func editor(named name: String) -> Editor? {
        editors.first { $0.name == name }
    }
}

/// A plan reader that answers nothing: the catalog's editors are held at a state, and read no
/// board.
struct HeldPlanReader: PlanReading {
    func body(board: BoardName, plan: String) async -> PlanBodyRead.Answer {
        PlanBodyRead.Answer(board: board.description, plan: plan, status: .unreachable, message: "The catalog reads no board.")
    }

    func preview(board: BoardName, action: BoardPreview.Action, fields: BoardPreview.Fields) async -> BoardPreview.Answer {
        BoardPreview.Answer(board: board.description, action: action, status: .failed, message: "The catalog sends nothing.", sent: false)
    }
}
