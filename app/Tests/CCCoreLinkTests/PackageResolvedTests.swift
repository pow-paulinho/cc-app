import Foundation
import Testing

/// app/Package.resolved (CC-61): SwiftTerm at the one version CC-4's harness measured, with the
/// harness's own pins, resolved from this Package.swift. SwiftPM writes the file again whenever
/// the manifest's hash differs from the one it holds, so a change to Package.swift that leaves
/// the file behind fails here before a resolve rewrites it.
@Suite struct PackageResolvedTests {
    struct Resolved: Decodable, Equatable {
        struct Pin: Decodable, Equatable {
            struct State: Decodable, Equatable {
                var revision: String
                var version: String?
            }

            var identity: String
            var kind: String
            var location: String
            var state: State
        }

        var originHash: String?
        var pins: [Pin]
        var version: Int
    }

    static let app = ProtocolFiles.repository.appendingPathComponent("app", isDirectory: true)
    static let harness = ProtocolFiles.repository.appendingPathComponent("tools/term-harness", isDirectory: true)

    static func resolved(_ package: URL) throws -> Resolved {
        try JSONDecoder().decode(Resolved.self, from: Data(contentsOf: package.appendingPathComponent("Package.resolved")))
    }

    @Test func swiftTermIsPinnedToTheVersionTheHarnessMeasuredWithTheHarnessesPins() throws {
        let app = try Self.resolved(Self.app)
        let swiftTerm = try #require(app.pins.first { $0.identity == "swiftterm" })
        #expect(swiftTerm.location == "https://github.com/migueldeicaza/SwiftTerm.git")
        #expect(swiftTerm.state == .init(revision: "2ac12e98beadedc67cd56e622285a38f369075b8", version: "1.99.6"))
        #expect(app.pins == (try Self.resolved(Self.harness)).pins)
        let manifest = try String(contentsOf: Self.app.appendingPathComponent("Package.swift"), encoding: .utf8)
        #expect(manifest.contains(#".package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.6")"#))
    }

    @Test func itWasResolvedFromThisPackageSwift() throws {
        let app = try Self.resolved(Self.app)
        #expect(app.originHash == (try Self.sha256(Self.app.appendingPathComponent("Package.swift"))))
    }

    /// The SHA-256 of a file, in hex, as the system's own tool gives it.
    static func sha256(_ file: URL) throws -> String {
        let tool = ["/usr/bin/sha256sum", "/usr/bin/shasum"].first { FileManager.default.isExecutableFile(atPath: $0) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: try #require(tool))
        process.arguments = (tool == "/usr/bin/shasum" ? ["-a", "256"] : []) + [file.path]
        process.environment = [:]
        let out = Pipe()
        process.standardOutput = out
        try process.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        return String(text.prefix { !$0.isWhitespace })
    }
}
