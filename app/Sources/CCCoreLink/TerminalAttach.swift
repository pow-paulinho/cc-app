import CCSessions
import Foundation

// A session's terminal in the app as a method (CC-61), as core/PROTOCOL.md describes it under
// "A session's terminal in the app". The data is CCSessions', which links no core.

/// `terminal.attach` answers the attach the terminal view runs for a session's herdr-core
/// terminal. The board is asked nothing, so it needs no key, and the core runs nothing.
extension TerminalAttach: CoreMethod {
    public static let name = "terminal.attach"
}

extension CoreCalling {
    /// The attach for `terminal`, as the sessions view names it. Local to the Mac: the core reads
    /// herdr-core's terminals again, within 1.5 seconds, so it costs no board's budget.
    public func terminalAttach(_ terminal: String, timeout: Duration = .seconds(10)) async throws -> TerminalAttach.Result {
        try await call(TerminalAttach.self, TerminalAttach.Params(terminal: terminal), timeout: timeout)
    }
}
