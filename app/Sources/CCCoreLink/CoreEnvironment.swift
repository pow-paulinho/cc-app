import Foundation

/// The environment the core starts with.
///
/// The core is a bun executable, and two variables turn any bun executable into
/// something else while it keeps its own signature: BUN_BE_BUN=1 makes it the bun
/// CLI, and BUN_OPTIONS (for example --preload) runs code of the caller's choosing
/// before the core's own. DYLD_* variables can load libraries into it. So the core
/// never inherits the app's environment: it gets a fixed PATH and the few
/// variables below, and nothing else.
public enum CoreEnvironment {
    /// Passed through when the app has them: where to write, and the locale.
    public static let passedThrough = ["HOME", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE"]

    /// Passed through only as an absolute path on one line (CC-60): the socket of the person's
    /// SSH agent, which the core gives to git's fetch of origin's main when a session starts,
    /// and to no other program.
    public static let pathsPassedThrough = ["SSH_AUTH_SOCK"]

    /// The PATH the core gets, whatever the app's is.
    public static let path = "/usr/bin:/bin"

    /// The core's environment, built from the app's.
    public static func filtered(_ appEnvironment: [String: String]) -> [String: String] {
        var environment = ["PATH": path]
        for name in passedThrough {
            if let value = appEnvironment[name] {
                environment[name] = value
            }
        }
        for name in pathsPassedThrough {
            if let value = appEnvironment[name], isPath(value) {
                environment[name] = value
            }
        }
        return environment
    }

    /// Whether `value` is a path the core may be given: absolute, on one line, with no NUL, and
    /// no longer than the core reads one.
    static func isPath(_ value: String) -> Bool {
        value.hasPrefix("/") && value.utf8.count <= 1024 && !value.contains { $0 == "\n" || $0 == "\r" || $0 == "\0" }
    }
}
