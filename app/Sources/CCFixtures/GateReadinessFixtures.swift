import CCBoardView
import Foundation

/// How near a task is to the gate (CC-85), as the core says it: the gate's own words, which the
/// core takes from its copy of the board's rules (pow/commitcycle apps/api/src/rules.ts, at the
/// commit core/vendor/commitcycle/PROVENANCE.json names). The catalog draws these, and a test
/// holds each to the core's fixtures, core/protocol/fixtures/gate.readiness/.
public enum GateReadinessFixtures {
    /// What the gate says an answer lacks (rules.ts, `validateSpec`).
    public static func gap(_ field: GateReadiness.Gap.Field) -> GateReadiness.Gap {
        switch field {
        case .goal:
            GateReadiness.Gap(field: field, message: "Say what this should do. One sentence is enough.")
        case .nonGoals:
            GateReadiness.Gap(
                field: field,
                message:
                    "Say what this must NOT do. This is the field that prevents most accidents — name the tempting adjacent change that is out of scope."
            )
        case .acceptanceCriteria:
            GateReadiness.Gap(field: field, message: "Say how anyone would know this worked. It becomes the checklist at review.")
        case .affectedZones:
            GateReadiness.Gap(field: field, message: "Declare which risky areas this touches, or declare none.")
        }
    }

    /// What the gate says of a declared zone the zone map does not hold (rules.ts, `checkZoneApprovals`).
    public static func notOnTheMap(_ zone: String) -> String {
        "\"\(zone)\" is not a zone in this repository. Run `cycle sync` if the zone map changed."
    }

    /// What the gate says of a high-risk zone the task writes while an access request for it waits
    /// on the zone's owner (rules.ts, `checkZoneApprovals`).
    public static func waiting(name: String, owner: String, request: String, board: String) -> String {
        let needs = "\"\(name)\" is high risk and needs \(owner) to approve write access before this can start. "
        let asks = "\(request) already asks for it and is waiting on \(owner) — do not file another. "
        return needs + asks + "The owner answers it in the console, under Access requests on \(board)."
    }

    /// What the gate says of a high-risk zone the task writes with no access request for it.
    public static func file(name: String, owner: String, task: String, zone: String) -> String {
        let needs = "\"\(name)\" is high risk and needs \(owner) to approve write access before this can start. "
        return needs + "File the request: `cycle request-access \(task) --zone \(zone) --mode write --reason \"...\" --alternative \"...\"`"
    }
}
