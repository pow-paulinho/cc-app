import Foundation
import Testing

@testable import TermHarnessKit

/// Keeps the files that name the same things in step: the SwiftTerm pin in Package.swift,
/// Package.resolved, the results and pty-bench.sh, and the thresholds in the code and in
/// docs/proofs/terminal.md.
@Suite struct RepositoryTests {
    /// tools/term-harness, found from this file.
    static let package = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let repository = package.deletingLastPathComponent().deletingLastPathComponent()

    static func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    @Test func swiftTermIsPinnedToOneVersionEverywhere() throws {
        let manifest = try Self.text(Self.package.appendingPathComponent("Package.swift"))
        #expect(manifest.contains(#"url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "\#(SwiftTermPin.version)""#))

        let resolved = try JSONSerialization.jsonObject(
            with: Data(contentsOf: Self.package.appendingPathComponent("Package.resolved"))) as? [String: Any]
        let pins = try #require(resolved?["pins"] as? [[String: Any]])
        let swiftTerm = try #require(pins.first { ($0["identity"] as? String) == "swiftterm" })
        #expect(swiftTerm["location"] as? String == "https://github.com/migueldeicaza/SwiftTerm.git")
        let state = try #require(swiftTerm["state"] as? [String: Any])
        #expect(state["version"] as? String == SwiftTermPin.version)
        #expect(state["revision"] as? String == SwiftTermPin.revision)

        let bench = try Self.text(Self.package.appendingPathComponent("pty-bench.sh"))
        #expect(bench.contains("swiftterm_tag=v\(SwiftTermPin.version)\n"))
        #expect(bench.contains("swiftterm_revision=\(SwiftTermPin.revision)\n"))
    }

    @Test func theDocumentStatesTheThresholdsBeforeAnyResult() throws {
        let document = try Self.text(Self.repository.appendingPathComponent("docs/proofs/terminal.md"))
        let thresholds = try #require(document.range(of: "\n## Thresholds\n"))
        let results = try #require(document.range(of: "\n## Results\n"))
        #expect(thresholds.lowerBound < results.lowerBound)
        let stated = String(document[thresholds.upperBound..<results.lowerBound])
        for words in [
            "under \(Self.format(Thresholds.frameTimeP95Ms)) ms",
            "under \(Self.format(Thresholds.missedRefreshRatio * 100))%",
            "under \(Thresholds.physFootprintBytes / 1_000_000) MB",
            "\(Self.grouped(Thresholds.memoryLines)) lines",
            "under \(Self.format(Thresholds.findMs)) ms",
        ] {
            #expect(stated.contains(words), "the thresholds section does not say \"\(words)\"")
        }
        // Every criterion the harness measures has its section.
        for id in Set(Criterion.ids(for: .classic) + Criterion.ids(for: .fullscreen)) {
            #expect(document.contains("`\(id)`"), "the document does not name \(id)")
        }
    }

    @Test func theResultsWaitForTheOwnersRun() throws {
        let document = try Self.text(Self.repository.appendingPathComponent("docs/proofs/terminal.md"))
        let results = try #require(document.range(of: "\n## Results\n"))
        let section = document[results.upperBound...]
        let end = section.range(of: "\n## ")?.lowerBound ?? section.endIndex
        let body = String(section[..<end])
        #expect(body.contains("waits for the owner's run"))
    }

    /// 100000 as 100,000.
    static func grouped(_ value: Int) -> String {
        var digits = Array(String(value))
        var index = digits.count - 3
        while index > 0 {
            digits.insert(",", at: index)
            index -= 3
        }
        return String(digits)
    }

    static func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }
}
