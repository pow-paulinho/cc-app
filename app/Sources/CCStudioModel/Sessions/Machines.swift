import CCSessions
import Foundation

// The sessions page's Machines (CC-64): the SSH hosts the person named, in their order, the last
// name refused, and the sessions the core read on each through /usr/bin/ssh. The person types
// each host; the app reads no file to suggest one, and nothing here asks the core or reads the
// disk: CCPairing does, and hands the Studio what it found.

/// What Machines' Add and Remove do: name an SSH host, as typed, or stop reading one.
public enum HostChange: Hashable, Sendable {
    /// Add: the name as typed, which is checked as a host's name before anything is kept.
    case add(String)
    /// Remove: a host named before. The core forgets it at its next question.
    case remove(String)
}

/// Why a name typed in Machines was not added.
public enum HostFault: Error, Equatable, Sendable {
    /// Longer than the 255 characters a host's name can have.
    case tooLong
    /// It starts with a dash, as ssh's options do.
    case startsWithDash
    /// Some other character, a part that starts with a dot, or more than one `@`.
    case notAName
    /// The host is in Machines already.
    case named
    /// Machines holds 10 hosts already.
    case full
}

/// A name typed in Machines that was not added, and why.
public struct HostRefusal: Equatable, Sendable {
    /// What was typed, trimmed.
    public let typed: String
    public let fault: HostFault

    public init(typed: String, fault: HostFault) {
        self.typed = typed
        self.fault = fault
    }
}

/// The sessions page's Machines, as the Studio holds them.
public struct Machines: Equatable, Sendable {
    /// The hosts the person named, in their order: kept in the app's defaults (``HostsStore``).
    public var hosts: [String]
    /// The last name refused; a host added or removed since clears it.
    public var refusal: HostRefusal?
    /// What the core read on the hosts, as it answered last: nil until it has. Held in memory
    /// only, and never written anywhere.
    public var view: HostsView.Snapshot?

    public init(hosts: [String] = [], refusal: HostRefusal? = nil, view: HostsView.Snapshot? = nil) {
        self.hosts = hosts
        self.refusal = refusal
        self.view = view
    }

    /// A named host as the core read it last: nil until the core's view names it.
    public func read(_ host: String) -> HostsView.Host? {
        guard hosts.contains(host) else { return nil }
        return view?.host(host)
    }

    /// The host a name typed makes, trimmed, or why it makes none: a host's name the core reads,
    /// not named yet, while Machines holds fewer than 10.
    public static func check(_ typed: String, named: [String]) -> Result<String, HostFault> {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.utf8.count > HostsView.nameAtMost { return .failure(.tooLong) }
        if name.hasPrefix("-") { return .failure(.startsWithDash) }
        if !HostsView.isHostName(name) { return .failure(.notAName) }
        if named.contains(name) { return .failure(.named) }
        if named.count >= HostsView.hostsAtMost { return .failure(.full) }
        return .success(name)
    }

    /// Machines after a change: the hosts, and the refusal of a name that was not added.
    public func changed(_ change: HostChange) -> Machines {
        var machines = self
        switch change {
        case .add(let typed):
            switch Self.check(typed, named: hosts) {
            case .success(let host):
                machines.hosts.append(host)
                machines.refusal = nil
            case .failure(let fault):
                machines.refusal = HostRefusal(typed: typed.trimmingCharacters(in: .whitespacesAndNewlines), fault: fault)
            }
        case .remove(let host):
            machines.hosts.removeAll { $0 == host }
            machines.refusal = nil
        }
        return machines
    }
}

/// Machines' field and its Add: what is typed is checked as a host's name before anything is
/// kept, and nothing typed reaches the core until it passed.
public struct HostEntry: Equatable, Sendable {
    /// What VoiceOver reads for the field.
    public let label: String
    /// What the field shows while empty.
    public let placeholder: String
    /// The button: 'Add'.
    public let button: String
    /// What VoiceOver reads for the button.
    public let voiceOver: String
    /// Why the last name typed was not added, in words; nil when none was refused.
    public let refusal: String?
    /// The hosts named already.
    public let named: [String]

    public init(label: String, placeholder: String, button: String, voiceOver: String, refusal: String?, named: [String]) {
        self.label = label
        self.placeholder = placeholder
        self.button = button
        self.voiceOver = voiceOver
        self.refusal = refusal
        self.named = named
    }

    /// What Add does with what is typed: names it, or nothing for a field with nothing in it. A
    /// name that is not a host's is sent too, so that the page says why it was not added.
    public func change(for typed: String) -> HostChange? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : .add(name)
    }

    /// Whether Add takes what is typed: the field is emptied then, and keeps a name refused.
    public func takes(_ typed: String) -> Bool {
        if case .success = Machines.check(typed, named: named) { return true }
        return false
    }
}

extension StudioState {
    /// The hosts the person named, and the last name refused, as CCPairing kept them.
    public mutating func machinesChanged(hosts: [String], refusal: HostRefusal?) {
        machines.hosts = hosts
        machines.refusal = refusal
    }

    /// What the core read on the hosts. Nothing of it is written anywhere.
    public mutating func receiveHosts(_ view: HostsView.Snapshot) {
        machines.view = view
    }
}
