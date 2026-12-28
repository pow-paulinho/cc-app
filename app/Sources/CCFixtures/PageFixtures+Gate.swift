import CCBoardView
import CCStudioModel
import Foundation

// How near a task is to the gate on its page (CC-85), with fixture data: a task in Todo whose spec
// lacks two answers, Spec 2/5; the same with its spec complete and its high-risk zone waiting on
// its owner, Spec 5/5; and one the gate would take now. The gate's words are
// GateReadinessFixtures', which a test holds to the core's fixtures.

extension PageFixtures {
    /// The task page's states besides, after CC-73's: how near the task is to the gate (CC-85).
    public static let gateTaskStateNames = ["gate-spec", "gate-waiting", "gate-ready"]

    /// A state of ``gateTaskStateNames``; nil for any other.
    static func gateTaskState(_ kind: Kind, _ name: String) -> StudioState? {
        guard kind == .task, gateTaskStateNames.contains(name) else { return nil }
        let task = gateTaskPage(name)
        return opened(.task(board, task.id)) { page in
            page.task = task
        }
    }

    /// The task of a state of ``gateTaskStateNames``.
    public static func gateTaskPage(_ name: String) -> PageView.TaskPage {
        switch name {
        case "gate-spec": specGateTask()
        case "gate-waiting": waitingGateTask()
        case "gate-ready": readyGateTask()
        default: preconditionFailure("no task state \(name)")
        }
    }

    /// CC-90 in Todo, as it was filed: what it should do, and nothing yet of what it must not do
    /// or how anyone would know it worked, with no zone and no quality gate. Spec 2/5: its goal,
    /// and its risky areas, which always count.
    static func specGateTask() -> PageView.TaskPage {
        var task = gateTask()
        task.nonGoals = nil
        task.qualityGate = nil
        task.criteria = .init(rows: [])
        task.zones = .init(rows: [])
        task.readiness = GateReadiness.Readiness(
            score: 2, spec: [GateReadinessFixtures.gap(.nonGoals), GateReadinessFixtures.gap(.acceptanceCriteria)], ready: false)
        return task
    }

    /// CC-90 scoped: every answer given, a quality gate, and the schema written, a high-risk zone
    /// whose owner has not approved it yet: REQ-512 asks for it and waits on them. Spec 5/5.
    static func waitingGateTask() -> PageView.TaskPage {
        var task = gateTask()
        task.zones = .init(rows: [.init(id: "schema", mode: .write), .init(id: "app", mode: .write)])
        let message = GateReadinessFixtures.waiting(name: "Database schema", owner: "owner@example.com", request: "REQ-512", board: board.description)
        task.readiness = GateReadiness.Readiness(
            score: 5, zones: [GateReadiness.ZoneCheck(zone: "schema", why: .approval, request: "REQ-512", message: message)], ready: false)
        return task
    }

    /// CC-90 scoped, writing only the app: the gate would take it now, and the board decides.
    static func readyGateTask() -> PageView.TaskPage {
        var task = gateTask()
        task.readiness = GateReadiness.Readiness(score: 5, zones: [], ready: true)
        return task
    }

    /// CC-90 in Todo, scoped: its four answers and a quality gate, writing the app, read by a core
    /// with CC-73's parts: no files expected, so no overlaps, and no mentions.
    static func gateTask() -> PageView.TaskPage {
        var task = task()
        task.id = "CC-90"
        task.title = "Each active plan's next items in the menu"
        task.state = "Todo"
        task.goal = "The menu lists each active plan's next items under its board, each opening the plan's page."
        task.nonGoals = "No writes to the plan. No items of draft plans."
        task.qualityGate = "visual review"
        task.branch = nil
        task.owner = nil
        task.planId = nil
        task.planItem = nil
        task.plan = nil
        task.createdAt = iso(-3 * 3600)
        task.updatedAt = iso(-40 * 60)
        task.criteria = .init(rows: [
            .init(text: "The menu shows at most three items per board."),
            .init(text: "Each item opens its plan's page in the Studio."),
        ])
        task.zones = .init(rows: [.init(id: "app", mode: .write)])
        task.grant = .noGrant
        task.grantDetails = nil
        task.files = .init(rows: [])
        task.prs = .init(rows: [])
        task.note = nil
        task.history = .init(rows: [.init(at: iso(-3 * 3600), head: "Created", by: "owner@example.com")], more: false)
        task.expectedFiles = .init(rows: [])
        task.overlaps = .read(.init(rows: []))
        task.related = .read(.init(rows: []))
        task.mentions = .read(.init(rows: []))
        return task
    }
}
