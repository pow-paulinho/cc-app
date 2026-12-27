import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// What a program the app starts in a pseudo-terminal inherits of the app's open descriptors:
/// nothing (CC-61). SwiftTerm's local process forks and execs the attach the core names with
/// exactly its environment, and closes its own descriptors in it, but leaves every other
/// descriptor the app holds open, such as the pipes to the core: the terminal view marks them
/// close-on-exec just before it starts the attach. A descriptor another thread opens between
/// the two without close-on-exec still reaches it; Foundation's own spawns, the core's among
/// them, name what their programs get, and lose nothing by it.
public enum InheritedDescriptors {
    /// Marks every descriptor above standard error that this process has open close-on-exec,
    /// and returns how many it marked.
    @discardableResult
    public static func closeOnExec() -> Int {
        closeOnExec(listed())
    }

    /// Marks each of `descriptors` above standard error close-on-exec, and returns how many it
    /// marked: those that are open and did not close on exec.
    @discardableResult
    public static func closeOnExec(_ descriptors: [Int32]) -> Int {
        var marked = 0
        for descriptor in descriptors where descriptor > STDERR_FILENO {
            let flags = fcntl(descriptor, F_GETFD)
            guard flags >= 0, flags & FD_CLOEXEC == 0 else { continue }
            if fcntl(descriptor, F_SETFD, flags | FD_CLOEXEC) == 0 { marked += 1 }
        }
        return marked
    }

    /// Whether `descriptor` is open and closes on exec.
    public static func closesOnExec(_ descriptor: Int32) -> Bool {
        let flags = fcntl(descriptor, F_GETFD)
        return flags >= 0 && flags & FD_CLOEXEC != 0
    }

    /// The descriptors this process has open, as /dev/fd lists them, or every one it could
    /// have when it cannot be listed.
    public static func listed() -> [Int32] {
        if let names = try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd") {
            return names.compactMap { Int32($0) }
        }
        let most = min(Int(sysconf(Int32(_SC_OPEN_MAX))), Int(Int16.max))
        return most > 0 ? Array(0..<Int32(most)) : []
    }
}
