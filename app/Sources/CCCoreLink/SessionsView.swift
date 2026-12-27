@_exported import CCSessions
import Foundation

// This Mac's Claude Code sessions as a method (CC-52), as core/PROTOCOL.md describes it under
// "This Mac's sessions". The view's data is CCSessions', which links no core; it is exported
// here, so that every target that links CCCoreLink sees it.

/// `sessions.view` answers the sessions' revision, and their view unless the app holds that
/// revision already. The view's types are CCSessions'.
extension SessionsView: CoreMethod {
    public static let name = "sessions.view"

    public struct Params: Codable, Sendable, Equatable {
        /// The absolute path of the claude the app names, which the core runs as
        /// `claude agents --json`. Without it, the core runs no claude, and says so: the
        /// sessions only that list knew leave the view.
        public var claude: String?
        /// The revision the app holds: the core then answers without the view if it is current.
        public var revision: String?

        public init(claude: String? = nil, revision: String? = nil) {
            self.claude = claude
            self.revision = revision
        }
    }

    /// The sessions' revision, and their view unless the app holds that revision already.
    public struct Result: Codable, Sendable, Equatable {
        public var revision: String
        /// The view, when the app does not hold this revision.
        public var view: Snapshot?
        /// True when the app holds this revision already: the answer carries no view.
        public var unchanged: Bool?

        public init(revision: String, view: Snapshot? = nil, unchanged: Bool? = nil) {
            self.revision = revision
            self.view = view
            self.unchanged = unchanged
        }
    }
}

extension CoreCalling {
    /// This Mac's sessions: the view, or that it is unchanged since `revision`. Local to the
    /// Mac, so it costs no board's budget.
    public func sessionsView(
        claude: String? = nil, holding revision: String? = nil, timeout: Duration = .seconds(5)
    ) async throws -> SessionsView.Result {
        try await call(SessionsView.self, SessionsView.Params(claude: claude, revision: revision), timeout: timeout)
    }
}
