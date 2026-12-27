import CCBoardView
import Foundation

// Who the person signed in is, and a project or a repository made as them (CC-75), as
// core/PROTOCOL.md describes them under "Who you are, and a new project or repository". The
// data is CCBoardView's. The read goes while the Account window shows; the write only from the
// confirmation a person passes behind Touch ID or the Mac's password: CCPairing's CoreWriter is
// its one caller in the app, and a test holds every source file to that.

/// Reads who the person signed in at a service is, with their session, never the Mac's key.
/// The core sends `GET /v1/me` at most once in 30 seconds, and answers the last read between.
extension AccountRead: CoreMethod {
    public static let name = "account.read"

    public typealias Result = Answer
}

/// Sends one write a person confirmed, as them: a new project, or a repository added to one.
/// The core sends it once, never again, and answers how it ended.
extension AccountWrite: CoreMethod {
    public static let name = "account.write"

    public typealias Result = Answer
}

extension CoreCalling {
    /// Reads who the person signed in at `base` is. `timeout` is more than the core's own 10
    /// seconds for the board's answer.
    public func accountRead(base: String, timeout: Duration = .seconds(15)) async throws -> AccountRead.Answer {
        try await call(AccountRead.self, AccountRead.Params(base: base), timeout: timeout)
    }

    /// Sends one write a person confirmed, once. `timeout` is more than the core's own 10
    /// seconds for the board's answer, so that the core's answer comes first.
    public func sendAccountWrite(_ params: AccountWrite.Params, timeout: Duration = .seconds(20)) async throws -> AccountWrite.Answer {
        try await call(AccountWrite.self, params, timeout: timeout)
    }
}
