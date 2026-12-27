import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// What `attach` writes for the agent that runs it (CC-8), kept apart from the window so
/// Linux tests the exact bytes.
public enum AttachOutput {
    /// The visible screen: one line per row, top to bottom, each ended by a line feed, then
    /// `cursor <row> <col>` and a line feed. Rows and columns count from 0 at the top left
    /// of the visible screen. A row is its text as SwiftTerm copies it: a wide character's
    /// second cell is not repeated, an unwritten cell before text is a space, and unwritten
    /// cells at the end of the row are left out.
    public static func screenDump(rows: [String], cursorRow: Int, cursorColumn: Int) -> Data {
        var text = ""
        for row in rows {
            // A row never carries a line break of its own.
            text += row.replacingOccurrences(of: "\n", with: " ") + "\n"
        }
        text += "cursor \(cursorRow) \(cursorColumn)\n"
        return Data(text.utf8)
    }

    /// The ready file: the monotonic time in nanoseconds, in decimal, and a line feed.
    public static func readyFile(nanoseconds: UInt64) -> Data {
        Data("\(nanoseconds)\n".utf8)
    }

    /// The monotonic clock the ready file is written in. On macOS it is CLOCK_UPTIME_RAW, the
    /// clock of mach_absolute_time, which Rust's Instant, Python's time.monotonic_ns() and
    /// libuv's uv_hrtime() also read there; on Linux, CLOCK_MONOTONIC.
    public static func monotonicNanoseconds() -> UInt64 {
        #if canImport(Darwin)
            return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        #else
            var time = timespec()
            clock_gettime(CLOCK_MONOTONIC, &time)
            return UInt64(time.tv_sec) * 1_000_000_000 + UInt64(time.tv_nsec)
        #endif
    }

    public static var clockName: String {
        #if canImport(Darwin)
            return "CLOCK_UPTIME_RAW"
        #else
            return "CLOCK_MONOTONIC"
        #endif
    }

    /// Writes next to the destination, then renames: a reader never sees half a file.
    public static func writeAtomically(_ data: Data, to path: String) throws {
        let url = URL(fileURLWithPath: path)
        try data.write(to: url, options: .atomic)
    }

    /// The program's path: as given when it names a path, else the first executable of that
    /// name on PATH. Nil when there is none.
    public static func resolveExecutable(_ name: String, path: String?, isExecutable: (String) -> Bool = {
        FileManager.default.isExecutableFile(atPath: $0)
    }) -> String? {
        if name.contains("/") { return isExecutable(name) ? name : nil }
        for directory in (path ?? "").split(separator: ":", omittingEmptySubsequences: true) {
            let candidate = "\(directory)/\(name)"
            if isExecutable(candidate) { return candidate }
        }
        return nil
    }

    /// The command's environment: the harness's own, as a shell started from it would pass
    /// on, with TERM and COLORTERM saying what the view is.
    public static func environment(from base: [String: String]) -> [String] {
        var environment = base
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        return environment.keys.sorted().map { "\($0)=\(environment[$0]!)" }
    }
}
