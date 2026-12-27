import AppKit
import CCForMacUI
import CCStudioModel
import Carbon
import Combine
import os

/// What the app says of the Island: shown or taken away, and its shortcut. Never what it shows.
@MainActor private let log = Logger(subsystem: "com.commitcycle.mac", category: "island")

/// The Island (CC-28): the small panel at the top of the screen that has the menu bar, around
/// the notch where the Mac has one, from the Studio's own model. It shows while Show the
/// Island is on, in CC's menu and in Settings' General tab (CC-77), which it is until a person
/// turns it off, kept in the app's defaults across launches; turned off, the panel goes at
/// once. A row opens its page in the Studio, through the Studio's own action; the Island
/// decides nothing and asks the core for nothing.
@MainActor
final class AppIsland: ObservableObject {
    /// Whether the Island shows, for CC's menu, which checks Show the Island.
    @Published private(set) var isShown: Bool
    /// Called after Show the Island is turned on or off: the sessions' poll follows it (CC-67).
    var onChange: (@MainActor () -> Void)?
    /// Where Show the Island is kept: Settings' General tab shares it (CC-77).
    let store: IslandSettingsStore
    private let model: IslandModel
    private let panel: CCIslandPanel
    private let hotKey = IslandHotKey()

    init(studio: AppStudio, defaults: UserDefaults) {
        store = IslandSettingsStore(defaults: defaults)
        isShown = store.isShown
        let studioModel = studio.model
        model = IslandModel(screen: { studioModel.island() }, open: { [weak studio] place in studio?.open(place) })
        // The CC mark the Island draws white is the menu bar's own template image (CC-78).
        panel = CCIslandPanel(model: model, mark: MenuBarIcon.image)
        studioModel.observe { [weak self] in self?.panel.studioChanged() }
        hotKey.pressed = { [weak self] in self?.openFromTheKeyboard() }
    }

    /// At launch: the Island shows, unless a person turned it off.
    func start() {
        if isShown { show() }
        log.notice("island: \(self.isShown ? "shown" : "off", privacy: .public) at launch")
    }

    /// Show the Island as CC's menu shows and sets it.
    var choice: Bool {
        get { isShown }
        set { choose(newValue) }
    }

    /// Show the Island turned on or off in CC's menu, or in `place`: kept, then the panel shows
    /// or goes at once.
    func choose(_ shown: Bool, in place: String = "CC's menu") {
        guard shown != isShown else { return }
        store.isShown = shown
        isShown = shown
        if shown { show() } else { hide() }
        onChange?()
        log.notice("island: \(shown ? "shown" : "turned off", privacy: .public) from \(place, privacy: .public)")
    }

    /// The shortcut, or Open the Island in CC's menu: it opens with the keyboard.
    func openFromTheKeyboard() {
        panel.openFromTheKeyboard()
    }

    private func show() {
        panel.show()
        hotKey.register()
    }

    private func hide() {
        hotKey.unregister()
        panel.hide()
    }
}

/// The Island's shortcut, Control-Option-Command-I, wherever the keyboard is: a hot key of the
/// system's, which needs no permission, sees no other key, and is held only while the Island
/// shows.
@MainActor
final class IslandHotKey {
    /// Called on the main thread as the shortcut is pressed.
    var pressed: (@MainActor () -> Void)?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// The shortcut, as CC's menu shows it beside Open the Island.
    static let key = UInt32(kVK_ANSI_I)
    static let modifiers = UInt32(cmdKey | optionKey | controlKey)
    /// The app's mark on its hot key: the four letters 'CCis' as one number.
    static let signature: FourCharCode = "CCis".utf8.reduce(0) { $0 << 8 | FourCharCode($1) }

    /// The hot key the system's handler hands each press to: it takes no context.
    static var current: IslandHotKey?

    func register() {
        guard hotKey == nil else { return }
        Self.current = self
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            // The system calls the handler on the main thread, from the app's run loop.
            let status = InstallEventHandler(GetApplicationEventTarget(), islandHotKeyPressed, 1, &kind, nil, &handler)
            if status != OSStatus(noErr) {
                log.error("island: the shortcut's handler could not be installed: \(status, privacy: .public)")
                return
            }
        }
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        let status = RegisterEventHotKey(Self.key, Self.modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
        if status != OSStatus(noErr) {
            hotKey = nil
            // Another app holds the shortcut: the Island still opens from CC's menu and a click.
            log.error("island: the shortcut could not be registered: \(status, privacy: .public)")
        }
    }

    func unregister() {
        guard let hotKey else { return }
        UnregisterEventHotKey(hotKey)
        self.hotKey = nil
    }
}

/// The system's handler of the Island's hot key, which it calls on the main thread, from the
/// app's run loop: a function of its own, as the system takes a C function.
private func islandHotKeyPressed(_: EventHandlerCallRef?, _: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    MainActor.assumeIsolated { IslandHotKey.current?.pressed?() }
    return OSStatus(noErr)
}
