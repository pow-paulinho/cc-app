import Foundation
import Testing

@testable import TermHarnessKit

@Suite struct ResultsTests {
    @Test func underPassesOnlyBelowTheThreshold() {
        #expect(CriterionResult.under(id: "x", criterion: "c", value: 7.99, unit: "ms", threshold: 8).status == .pass)
        let atThreshold = CriterionResult.under(id: "x", criterion: "c", value: 8, unit: "ms", threshold: 8)
        #expect(atThreshold.status == .fail)
        #expect(atThreshold.reason != nil)
    }

    @Test func theVerdictFollowsTheWorstStatus() {
        let pass = CriterionResult(id: "a", criterion: "a", status: .pass)
        let fail = CriterionResult(id: "b", criterion: "b", status: .fail)
        let notMeasured = CriterionResult.notMeasured(id: "c", criterion: "c", reason: "why")
        #expect(HarnessResults.verdict(of: [pass, pass]) == .pass)
        #expect(HarnessResults.verdict(of: [pass, notMeasured]) == .incomplete)
        #expect(HarnessResults.verdict(of: [notMeasured, fail]) == .fail)
        #expect(HarnessResults.verdict(of: []) == .incomplete)
        #expect(HarnessResults.exitStatus(of: .pass) == 0)
        #expect(HarnessResults.exitStatus(of: .fail) == 1)
        #expect(HarnessResults.exitStatus(of: .incomplete) == 2)
    }

    @Test func eachRendererHasItsCriteria() {
        #expect(Criterion.ids(for: .fullscreen) == ["frame-time-p95", "missed-refreshes", "decrqm-2026", "mouse-reporting"])
        #expect(
            Criterion.ids(for: .classic) == [
                "frame-time-p95", "missed-refreshes", "phys-footprint", "find-oldest-line", "unicode-cells",
            ])
    }

    @Test func resultsEncodeAndDecode() throws {
        var results = HarnessResults()
        results.startedAt = Date(timeIntervalSince1970: 0).harnessTimestamp
        results.recording.fileName = "session.rec"
        results.measurements = [
            .under(
                id: "frame-time-p95", criterion: Criterion.frameTime, value: 3.5, unit: "ms", threshold: 8,
                detail: ["frames": .integer(10), "nested": .object(["ok": .bool(true), "list": .array([.null, .string("s")])])]),
            .notMeasured(id: "missed-refreshes", criterion: Criterion.missedRefreshes, reason: "no ticks"),
        ]
        results.verdict = HarnessResults.verdict(of: results.measurements)
        let data = try results.harnessJSON()
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"status\" : \"not measured\""))
        #expect(text.contains("\"startedAt\" : \"1970-01-01T00:00:00Z\""))
        #expect(text.contains("\"swiftTermVersion\" : \"\(SwiftTermPin.version)\""))
        let decoded = try JSONDecoder().decode(HarnessResults.self, from: data)
        #expect(decoded.measurements == results.measurements)
        #expect(decoded.verdict == .incomplete)
    }

    @Test func jsonValueEncodesAnything() {
        let value = JSONValue.encoding(FrameStatistics.FrameTimes(frames: 2, p50Ms: 1, p95Ms: 2, p99Ms: 2, maxMs: 2))
        guard case .object(let object) = value else {
            Issue.record("not an object: \(value)")
            return
        }
        #expect(object["frames"] == .integer(2))
        #expect(object["p95Ms"] == .integer(2) || object["p95Ms"] == .number(2))
    }
}
