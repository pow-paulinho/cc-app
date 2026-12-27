import Foundation

/// Whether the Island shows, kept in the app's defaults under one key,
/// ``AppDefaults/showIsland``, as the notification settings are under theirs (CC-28). It shows
/// until a person turns it off in CC's menu or in Settings' General tab (CC-77), which share
/// it, and the key is written only while it is off. It holds the choice and nothing else: the
/// app shows the panel or takes it away.
@MainActor
public final class IslandSettingsStore {
    private let defaults: UserDefaults?
    private var held: Bool

    /// A store in `defaults`: the app's, `.standard`.
    public init(defaults: UserDefaults) {
        self.defaults = defaults
        held = defaults.object(forKey: AppDefaults.showIsland) == nil || defaults.bool(forKey: AppDefaults.showIsland)
    }

    /// A store that keeps its choice in memory only: the tests', which write nothing.
    public init(holding isShown: Bool = true) {
        defaults = nil
        held = isShown
    }

    /// Whether the Island shows: true until a person turns it off.
    public var isShown: Bool {
        get { held }
        set {
            held = newValue
            guard let defaults else { return }
            if newValue {
                defaults.removeObject(forKey: AppDefaults.showIsland)
            } else {
                defaults.set(false, forKey: AppDefaults.showIsland)
            }
        }
    }
}
