import CCSessions
import Foundation

// The sessions on an SSH machine as a method (CC-64), as core/PROTOCOL.md describes it under
// "Sessions on an SSH machine". The view's data is CCSessions', which links no core.

/// `hosts.view` answers the hosts' revision, and their view unless the app holds that revision
/// already. The core reads a host only once a request names it, one host at a time, each every
/// 10 seconds at most, and forgets every host the last request did not name.
extension HostsView: CoreMethod {
    public static let name = "hosts.view"

    public struct Params: Codable, Sendable, Equatable {
        /// The hosts the person named, in their order: 10 at most, each a host's name as
        /// ``HostsView/isHostName(_:)`` takes it.
        public var hosts: [String]
        /// The revision the app holds: the core then answers without the view if it is current.
        public var revision: String?

        public init(hosts: [String], revision: String? = nil) {
            self.hosts = hosts
            self.revision = revision
        }
    }

    /// The hosts' revision, and their view unless the app holds that revision already.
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
    /// The sessions on `hosts`: the view, or that it is unchanged since `revision`. The core
    /// answers within 1.5 seconds; a read still under way lands in a later answer.
    public func hostsView(
        _ hosts: [String], holding revision: String? = nil, timeout: Duration = .seconds(5)
    ) async throws -> HostsView.Result {
        try await call(HostsView.self, HostsView.Params(hosts: hosts, revision: revision), timeout: timeout)
    }
}
