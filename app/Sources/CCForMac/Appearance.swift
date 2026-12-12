import AppKit
import CCForMacUI
import CCStudioModel
import Combine
import os

/// What the app says of its appearance: each choice, where it was made, and how every open
/// window draws right after; the Mac's own appearance as it changes; and the choice at
/// launch. app/scripts/appearance-smoke.sh reads it.
@MainActor private let log = Logger(subsystem: "com.commitcycle.mac", category: "appearance")

/// The app's appearance: one choice, kept in the app's defaults by the one store the Studio,
/// the onboarding and CC's menu share, and applied to every window at once. Each place a
/// person can choose is told of a choice made in another, to draw its control again.
@MainActor
final class AppAppearance: ObservableObject {
    /// Where a choice was made.
    enum Place: String {
        case menu = "CC's menu"
        case studio = "the Studio"
        case onboarding = "the onboarding"
    }

    let store: AppearanceStore
    /// The choice, for CC's menu, which checks it.
    @Published private(set) var current: Appearance
    private var listeners: [Place: @MainActor () -> Void] = [:]
    private var macAppearance: NSKeyValueObservation?
    private let windows: CCWindowController

    /// The choice in `defaults`, applied to the app at once: System until a person picks another.
    init(defaults: UserDefaults, windows: CCWindowController) {
        let store = AppearanceStore(defaults: defaults)
        self.store = store
        self.windows = windows
        current = store.appearance
        store.appearance.apply(to: NSApplication.shared)
        // The Mac's own appearance, which System follows. Said once the change has gone
        // through, in a later turn of the main run loop, so the windows draw it by then.
        macAppearance = NSApplication.shared.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            guard let self else { return }
            Task { @MainActor in self.macChanged() }
        }
    }

    /// Tells `place` of each choice made anywhere else.
    func listen(as place: Place, _ listener: @escaping @MainActor () -> Void) {
        listeners[place] = listener
    }

    /// The choice as CC's menu shows and sets it.
    var choice: Appearance {
        get { current }
        set { choose(newValue) }
    }

    /// A choice made in CC's menu: kept, then applied.
    func choose(_ appearance: Appearance) {
        store.appearance = appearance
        applied(appearance, in: .menu)
    }

    /// A choice kept already, by the Studio's control or the onboarding: applied to every
    /// window at once, and shown in every other place a person chooses.
    func applied(_ appearance: Appearance, in place: Place) {
        appearance.apply(to: NSApplication.shared)
        current = appearance
        for (other, listener) in listeners where other != place {
            listener()
        }
        log.notice(
            "appearance: \(appearance.rawValue, privacy: .public), chosen in \(place.rawValue, privacy: .public); windows: \(self.windowsDrawn(), privacy: .public)")
    }

    /// Says the choice the app launched with, and how its windows draw.
    func logLaunch() {
        log.notice(
            "appearance: \(self.current.rawValue, privacy: .public) at launch; windows: \(self.windowsDrawn(), privacy: .public)")
    }

    private func macChanged() {
        guard current == .system else { return }
        let mac = Self.name(of: NSApplication.shared.effectiveAppearance)
        log.notice("appearance: system, and the Mac draws \(mac, privacy: .public); windows: \(self.windowsDrawn(), privacy: .public)")
    }

    /// Whether an appearance draws dark or light.
    private static func name(of appearance: NSAppearance) -> String {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? "dark" : "light"
    }

    /// How each open window of the controller's draws now: "onboarding dark, studio dark".
    private func windowsDrawn() -> String {
        let drawn = NSApplication.shared.windows.compactMap { window -> String? in
            guard window.isVisible, let id = window.identifier?.rawValue, windows.openScreens.contains(id) else { return nil }
            return "\(id) \(Self.name(of: window.effectiveAppearance))"
        }
        return drawn.isEmpty ? "none open" : drawn.sorted().joined(separator: ", ")
    }
}
