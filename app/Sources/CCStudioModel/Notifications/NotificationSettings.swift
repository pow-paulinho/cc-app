import Foundation

/// Which kinds of notification each board has on: every kind, on every board, until a person
/// turns one off in the Notifications window.
public struct NotificationSettings: Equatable, Sendable {
    /// The kinds turned off, by board.
    public private(set) var off: [BoardName: Set<NotificationKind>]

    public init(off: [BoardName: Set<NotificationKind>] = [:]) {
        self.off = off.filter { !$0.value.isEmpty }
    }

    public func isOn(_ kind: NotificationKind, for board: BoardName) -> Bool {
        off[board]?.contains(kind) != true
    }

    public mutating func set(_ kind: NotificationKind, on: Bool, for board: BoardName) {
        var kinds = off[board] ?? []
        if on { kinds.remove(kind) } else { kinds.insert(kind) }
        off[board] = kinds.isEmpty ? nil : kinds
    }

    /// As the app's defaults keep it, under ``AppDefaults/notifications``: each board with a
    /// kind off, `tenant/repo`, and the kinds it has off, sorted.
    public var defaultsValue: [String: [String]] {
        Dictionary(uniqueKeysWithValues: off.map { ($0.key.description, $0.value.map(\.rawValue).sorted()) })
    }

    /// The settings the app's defaults keep: a board or a kind it does not know is left out.
    public init(defaultsValue: Any?) {
        var off: [BoardName: Set<NotificationKind>] = [:]
        for (name, kinds) in (defaultsValue as? [String: [String]]) ?? [:] {
            guard let board = BoardName(name) else { continue }
            off[board] = Set(kinds.compactMap(NotificationKind.init(rawValue:)))
        }
        self.init(off: off)
    }
}

/// The notification settings, kept in the app's defaults under one key,
/// ``AppDefaults/notifications``, as the appearance is under its own. It holds the choice and
/// nothing else.
@MainActor
public final class NotificationSettingsStore {
    private let defaults: UserDefaults?
    private var held: NotificationSettings

    /// A store in `defaults`: the app's, `.standard`.
    public init(defaults: UserDefaults) {
        self.defaults = defaults
        held = NotificationSettings(defaultsValue: defaults.object(forKey: AppDefaults.notifications))
    }

    /// A store that keeps its settings in memory only: the catalog's and the tests', which
    /// write nothing.
    public init(holding settings: NotificationSettings = NotificationSettings()) {
        defaults = nil
        held = settings
    }

    public var settings: NotificationSettings {
        get { held }
        set {
            held = newValue
            guard let defaults else { return }
            if newValue.off.isEmpty {
                defaults.removeObject(forKey: AppDefaults.notifications)
            } else {
                defaults.set(newValue.defaultsValue, forKey: AppDefaults.notifications)
            }
        }
    }
}
