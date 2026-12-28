import CCBoardView
import Foundation
import Testing

@testable import CCStudioModel

// How near a task is to the gate (CC-85), as the task's page and the scope form say it: the
// count as the console counts it, the gate's own words for each answer and zone, and, with
// nothing missing, that the gate would accept it now and the board decides.

@Suite struct GateReadinessSummaryTests {
    static let nonGoals = "Say what this must NOT do. This is the field that prevents most accidents — name the tempting adjacent change that is out of scope."
    static let criteria = "Say how anyone would know this worked. It becomes the checklist at review."
    static let goal = "Say what this should do. One sentence is enough."
    static let waiting =
        #""Keys and sessions" is high risk and needs owner@example.com to approve write access before this can start. "#
        + "REQ-12 already asks for it and is waiting on owner@example.com — do not file another. "
        + "The owner answers it in the console, under Access requests on pow/cc-app."

    @Test func aSpecAsIntakeLeavesItCountsTwoOfFiveAndAsksEachQuestionInTheGatesWords() {
        let readiness = GateReadiness.Readiness(
            score: 2,
            spec: [.init(field: .goal, message: Self.goal), .init(field: .nonGoals, message: Self.nonGoals), .init(field: .acceptanceCriteria, message: Self.criteria)],
            ready: false)
        let summary = GateReadinessSummary(readiness)
        #expect(summary.score == "Spec 2/5")
        #expect(summary.headline == "3 answers missing")
        #expect(summary.tone == .warning)
        #expect(summary.items.map(\.title) == ["What it should do", "What it must NOT do", "How we know it worked"])
        #expect(summary.items.map(\.message) == [Self.goal, Self.nonGoals, Self.criteria])
        #expect(summary.note == nil)
        let section = summary.section()
        #expect(section.title == "Spec for the gate")
        #expect(section.count == "2/5")
        #expect(section.chip == Chip(text: "3 answers missing", tone: .warning))
        guard case .rows(let rows) = section.blocks.first else {
            Issue.record("no rows: \(section.blocks)")
            return
        }
        #expect(rows.map(\.mark) == [.open, .open, .open])
        #expect(rows[1].lines == [Self.nonGoals])
        #expect(summary.voiceOver.hasPrefix("Spec 2 of 5. 3 answers missing. What it should do: Say what this should do."))
    }

    @Test func oneAnswerMissingSaysOne() {
        let summary = GateReadinessSummary(.init(score: 4, spec: [.init(field: .nonGoals, message: Self.nonGoals)], ready: false))
        #expect(summary.headline == "1 answer missing")
    }

    @Test func aCompleteSpecWaitingOnAnOwnerListsTheZoneInTheGatesWordsWithTheRequestThatWaits() {
        let readiness = GateReadiness.Readiness(
            score: 5, zones: [.init(zone: "keys", why: .approval, request: "REQ-12", message: Self.waiting)], ready: false)
        let summary = GateReadinessSummary(readiness)
        #expect(summary.score == "Spec 5/5")
        #expect(summary.headline == "Waiting for an owner")
        #expect(summary.itemsHeading == "A zone waits on its owner")
        #expect(summary.items.map(\.title) == ["keys"])
        #expect(summary.items.first?.message == Self.waiting)
        #expect(summary.items.first?.chip == Chip(text: "REQ-12 waiting", tone: .info, voiceOver: "REQ-12 waits on the owner"))
        #expect(summary.note == nil)
        let section = summary.section()
        #expect(section.blocks.first == .subheading("A zone waits on its owner"))
        #expect(summary.voiceOver.contains("keys, REQ-12 waits on the owner: \"Keys and sessions\" is high risk"))
    }

    @Test func aZoneWithNoRequestAndOneOffTheMapAreBothListed() {
        let file = #""Keys and sessions" is high risk and needs owner@example.com to approve write access before this can start. File the request: `cycle request-access CC-85 --zone keys --mode write --reason "..." --alternative "..."`"#
        let ghost = #""ghost" is not a zone in this repository. Run `cycle sync` if the zone map changed."#
        let summary = GateReadinessSummary(
            .init(score: 5, zones: [.init(zone: "keys", why: .approval, message: file), .init(zone: "ghost", why: .zone, message: ghost)], ready: false))
        #expect(summary.headline == "Waiting for an owner")
        #expect(summary.items.map(\.chip) == [nil, Chip(text: "Not on the zone map", tone: .warning)])
        let offMap = GateReadinessSummary(.init(score: 5, zones: [.init(zone: "ghost", why: .zone, message: ghost)], ready: false))
        #expect(offMap.headline == "A zone is not on the zone map")
        #expect(offMap.itemsHeading == nil)
    }

    @Test func nothingMissingSaysTheGateWouldAcceptItNowAndTheBoardDecides() {
        let summary = GateReadinessSummary(.init(score: 5, zones: [], ready: true))
        #expect(summary.headline == "Ready for the gate")
        #expect(summary.tone == .success)
        #expect(summary.items.isEmpty)
        #expect(summary.note == "The gate would accept it now. The board decides, when the task is moved to In Progress.")
        let section = summary.section()
        #expect(section.blocks == [.text(GateReadinessSummary.readyNote)])
        #expect(summary.voiceOver == "Spec 5 of 5. Ready for the gate. The gate would accept it now. The board decides, when the task is moved to In Progress.")
    }

    @Test func whatTheCoreHasNotReadIsSaidAndNeverCountedReady() {
        let requests = GateReadinessSummary(.init(score: 5, zones: [], unread: .requests, ready: false))
        #expect(requests.headline == "Not known yet")
        #expect(requests.tone == .neutral)
        #expect(requests.note == "CC has not read where its access requests stand, so whether its owner approved a high-risk zone it declares is not known.")
        let zones = GateReadinessSummary(.init(score: 5, unread: .zones, ready: false))
        #expect(zones.headline == "Not known yet")
        #expect(zones.note == "The zone map is not read yet, so whether a zone it declares waits on its owner is not known.")
        #expect(zones.section().blocks == [.text(zones.note ?? "")])
        let task = GateReadinessSummary(.init(score: 4, spec: [.init(field: .goal, message: Self.goal)], unread: .task, ready: false))
        #expect(task.headline == "1 answer missing")
        #expect(task.note == "CC has not read this task's own answers yet, so what it holds of those this form leaves as they are is not known.")
    }
}
