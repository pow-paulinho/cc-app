import CCSessions
import Foundation

/// The SSH hosts a person named in the sessions page's Machines (CC-64), kept in the app's
/// defaults under one key, `sshHosts`, in their order, once a person named one; the key goes
/// when the last is removed. Nothing else of them is kept: their sessions are held in memory
/// only. It holds names and nothing else: CCPairing checks each before it is kept, and the app
/// reads no file to suggest one.
@MainActor
public final class HostsStore {
    private let defaults: UserDefaults?
    private var held: [String]

    /// A store in `defaults`: the app's, `.standard`. A value that is not a host's name reads as
    /// none, and so does a name kept twice or past the tenth.
    public init(defaults: UserDefaults) {
        self.defaults = defaults
        held = Self.cleaned(defaults.stringArray(forKey: AppDefaults.sshHosts) ?? [])
    }

    /// A store that keeps its hosts in memory only: tests' and the catalog's, which write nothing.
    public init(holding hosts: [String] = []) {
        defaults = nil
        held = Self.cleaned(hosts)
    }

    /// The hosts, in the order they were named.
    public var hosts: [String] { held }

    /// Keeps `hosts`, in their order, in place of those kept before; none removes the key.
    public func setHosts(_ hosts: [String]) {
        held = Self.cleaned(hosts)
        if held.isEmpty {
            defaults?.removeObject(forKey: AppDefaults.sshHosts)
        } else {
            defaults?.set(held, forKey: AppDefaults.sshHosts)
        }
    }

    /// Each a host's name, once, and 10 at most.
    nonisolated static func cleaned(_ hosts: [String]) -> [String] {
        var kept: [String] = []
        for host in hosts where HostsView.isHostName(host) && !kept.contains(host) && kept.count < HostsView.hostsAtMost {
            kept.append(host)
        }
        return kept
    }
}
