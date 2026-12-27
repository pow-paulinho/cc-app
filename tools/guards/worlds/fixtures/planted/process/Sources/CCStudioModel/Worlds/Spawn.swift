import Foundation

/// A world that starts a process, or reaches into another app, as a world may not.
enum Spawn {
    static func run() throws {
        let process = Process() // expect: names Process
        try process.run()
        _ = ProcessInfo.processInfo.environment // expect: names ProcessInfo
        _ = getenv("HOME") // expect: names getenv
        _ = system("open .") // expect: names system(_:)
        _ = Foundation.system("ls") // expect: names system(_:)
        _ = fork() // expect: names fork()
        _ = NSApp.windows // expect: names NSApp
        _ = posix_spawnp(nil, "ls", nil, nil, nil, nil) // expect: names posix_spawnp
        CGEventPost(.cghidEventTap, nil) // expect: names CGEventPost
        _ = NSRunningApplication.current // expect: names NSRunningApplication
        _ = NSAppleScript(source: "") // expect: names NSAppleScript
    }

    /// A world's own fork, which takes a place, and its own system, which is a member.
    static func fork(at place: Int) -> Int { place }
    static let font = Font.system(size: 12)
}

private struct Font {
    static func system(size: Int) -> Int { size }
}
