import AppKit
import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The Island's panel (CC-28): a borderless panel that never makes CC the active app, at the
/// top of the screen that has the menu bar, always under the menu bar so that it never covers
/// a menu or an item of it. Where the screen has a notch it hangs from the notch, centred on it
/// and at least as wide; without one it hangs at the top centre, just under the menu bar. It
/// floats over windows, at the status bar's level, under every menu, which draws over it. It
/// moves with the screens: a display added, removed or rearranged, or the menu bar moved to
/// another.
///
/// The pointer resting on it opens it, and leaving it closes it; a click opens it with the
/// keyboard, and so does its shortcut, which the app hands to ``openFromTheKeyboard()``. Up and
/// Down, Tab and Shift-Tab choose a row, Return opens it inside the app, and Escape, a click
/// elsewhere or the panel losing the keyboard close it. It grows and shrinks with the motion
/// tokens' curve and time, and at once with Reduce Motion on or for a key. The model decides
/// everything; this only places the panel, shows the model and hands it the pointer and the keys.
@MainActor
public final class CCIslandPanel {
    public let model: any IslandViewModel
    private var panel: CCIslandWindow?
    private lazy var observer: IslandObserver = IslandObserver(model: model) { [weak self] in self?.modelChanged() }
    /// Whether the panel was open when it was last laid out.
    private var wasOpen = false
    /// The row chosen when the panel was last laid out, which VoiceOver is told of as it moves.
    private var wasSelected: IslandRow.Key?
    /// What asked for the change the model is about to make: the panel's own pointer and keys,
    /// and the shortcut. Nil for a click on the panel's buttons, whose event AppKit is handling.
    private var trigger: CCMotionTrigger?
    /// Waits for the pointer to rest on the collapsed Island before it opens.
    private var dwell: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    private var clicks: [Any] = []

    /// A panel that shows `model`. Not on screen until ``show()``.
    public init(model: any IslandViewModel) {
        self.model = model
    }

    /// Whether the panel is on screen.
    public var isShown: Bool {
        panel?.isVisible == true
    }

    /// Puts the Island on screen, closed, where it belongs, and follows the screens from now on.
    public func show() {
        let panel = self.panel ?? make()
        self.panel = panel
        stopListening()
        listen(to: panel)
        place(animated: false)
        panel.orderFrontRegardless()
    }

    /// Takes the Island off screen at once, closed, and stops following the screens.
    public func hide() {
        dwell?.cancel()
        dwell = nil
        stopClicks()
        stopListening()
        panel?.orderOut(nil)
        trigger = .app
        model.close()
        trigger = nil
        wasOpen = false
        wasSelected = nil
    }

    /// The shortcut, or Open the Island in CC's menu: the Island opens with the keyboard, its
    /// first row chosen. Open already, it takes the keyboard, and keeps the row chosen. It
    /// never closes it, so the shortcut pressed while CC's menu is open, which both the menu
    /// and the shortcut may answer, opens it once. Nothing while it is off screen.
    public func openFromTheKeyboard() {
        guard isShown else { return }
        trigger = .keyboard
        model.open(.keyboard)
        trigger = nil
    }

    private func make() -> CCIslandWindow {
        let size = CGSize(width: CCIslandPage.collapsedWidth, height: CCIslandPage.band)
        let panel = CCIslandWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        // The title is not drawn: VoiceOver reads it.
        panel.title = IslandPresenter.title
        panel.identifier = NSUserInterfaceItemIdentifier(CCIslandPage.screen.id)
        panel.isFloatingPanel = true
        // Over windows and floating panels, under the menu bar's menus and every other menu.
        panel.level = .statusBar
        // The Island draws its own ground and border: the panel itself is clear, and casts no
        // shadow, which no token gives a window.
        panel.isOpaque = false
        panel.backgroundColor = NSColor.clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.isMovable = false
        panel.isExcludedFromWindowsMenu = true
        // It stays as the app goes behind: it never made the app active.
        panel.hidesOnDeactivate = false
        // AppKit's own animation as it appears or goes: none. Its growing and shrinking is the
        // motion helper's.
        panel.animationBehavior = .none
        // On every Space, still while Spaces move, and out of the window cycle. Not over an app
        // in full screen, where no menu bar shows for it to hang from.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.onKey = { [weak self] event in self?.key(event) ?? false }
        let host = CCIslandHostingView(rootView: AnyView(CCIslandRoot(observer: observer)))
        // The panel's size is the Island's to set, never SwiftUI's.
        host.sizingOptions = []
        host.hovered = { [weak self] inside in self?.hovered(inside) }
        panel.contentView = host
        return panel
    }

    // MARK: - Where it sits

    /// The screen that has the menu bar, as the placement reads it. Nil with no screen at all.
    static func display() -> IslandDisplay? {
        // The first screen is the one with the menu bar.
        guard let screen = NSScreen.screens.first else { return nil }
        var sides: (left: CGFloat, right: CGFloat)?
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            sides = (left.width, right.width)
        }
        return IslandDisplay(
            frame: screen.frame, visibleFrame: screen.visibleFrame, notchSides: sides, safeTop: screen.safeAreaInsets.top,
            menuBarHeight: NSStatusBar.system.thickness)
    }

    /// Sizes and places the panel for what the model shows: the band, or the opened Island, its
    /// top on the menu bar's bottom edge. `animated`: it grows or shrinks with the motion it
    /// should have for what asked for the change.
    private func place(animated: Bool) {
        guard let panel, let display = Self.display() else { return }
        let state = model.state
        let collapsed = IslandPlacement.width(CCIslandPage.collapsedWidth, on: display)
        let opened = IslandPlacement.width(CCIslandPage.openedWidth, on: display)
        let maxHeight = IslandPlacement.maxHeight(on: display)
        let layout = IslandLayout(collapsedWidth: collapsed, openedWidth: opened, maxHeight: maxHeight)
        if observer.layout != layout { observer.layout = layout }
        let size = CGSize(
            width: state.isOpen ? opened : collapsed, height: CCIslandPage.height(of: model.screen, isOpen: state.isOpen))
        let frame = IslandPlacement.frame(size, on: display)
        guard frame != panel.frame else { return }
        if animated {
            CCMotion.setFrame(
                frame, of: panel, .easeOut, .durBase, trigger: trigger ?? CCMotionTrigger.current, settings: .system)
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    // MARK: - What the model changed

    private func modelChanged() {
        guard let panel, panel.isVisible else { return }
        let state = model.state
        if state.isOpen != wasOpen {
            wasOpen = state.isOpen
            if state.isOpen {
                listenForClicks()
            } else {
                stopClicks()
                giveBackKeyboard()
            }
            place(animated: true)
        } else {
            // What the Island shows changed: its height follows, at once.
            place(animated: false)
        }
        if state.takesKeyboard, !panel.isKeyWindow {
            // A panel that never makes the app active takes the keyboard all the same.
            panel.makeKeyAndOrderFront(nil)
        }
        if state.selected != wasSelected {
            wasSelected = state.selected
            // The row the keys chose is said, as the panel's keys move no VoiceOver cursor.
            if let selected = state.selected, let row = model.screen.rows.first(where: { $0.key == selected }) {
                CCPairingContent.post(row.voiceOver, asAlert: false)
            }
        }
    }

    /// The Island closed while it had the keyboard: the window that had it before takes it
    /// back, in whatever app is active. The panel goes off screen and comes straight back,
    /// which a window that is key cannot do otherwise.
    private func giveBackKeyboard() {
        guard let panel, panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    // MARK: - The pointer and the keys

    /// The pointer came onto the panel or left it. Resting on the collapsed Island for the
    /// motion tokens' slow time opens it, so that a pointer on its way to the menu bar opens
    /// nothing; leaving it closes it.
    private func hovered(_ inside: Bool) {
        dwell?.cancel()
        dwell = nil
        guard inside else {
            trigger = .pointer
            model.pointerLeft()
            trigger = nil
            return
        }
        guard !model.state.isOpen else { return }
        dwell = Task { [weak self] in
            try? await Task.sleep(for: .seconds(CCMotion.durSlow))
            guard !Task.isCancelled, let self else { return }
            self.trigger = .pointer
            self.model.open(.hover)
            self.trigger = nil
        }
    }

    /// Escape closes the Island; Up and Shift-Tab, Down and Tab move the choice; Return and
    /// Enter open the row chosen. Every other key goes on as it came.
    private func key(_ event: NSEvent) -> Bool {
        guard model.state.isOpen else { return false }
        // Caps Lock changes nothing, and the arrows carry the numeric pad's and the function
        // keys' flags.
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let code = event.keyCode
        trigger = .keyboard
        defer { trigger = nil }
        if modifiers.isEmpty, code == CCStudioWindow.escapeKey {
            model.close()
        } else if modifiers.isEmpty && code == CCFindPanel.upKey || modifiers == .shift && code == Self.tabKey {
            model.move(.up)
        } else if modifiers.isEmpty && (code == CCFindPanel.downKey || code == Self.tabKey) {
            model.move(.down)
        } else if modifiers.isEmpty, code == CCStudioWindow.returnKey || code == CCStudioWindow.enterKey {
            model.openSelected()
        } else {
            return false
        }
        return true
    }

    static let tabKey: UInt16 = 48

    // MARK: - Listening

    private func listen(to panel: NSWindow) {
        // A display added, removed or rearranged, or the menu bar moved to another: posted on the
        // main queue, which runs it on the main thread.
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.place(animated: false) }
            })
        // Posted on the main thread, as the panel loses the keyboard: a click in another window
        // or app, another window brought forward. No queue, so it runs before the call that
        // posted it returns.
        observers.append(
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: nil) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.resignedKey() }
            })
    }

    private func stopListening() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
    }

    /// The panel lost the keyboard: an Island that had it closes.
    private func resignedKey() {
        guard model.state.takesKeyboard else { return }
        trigger = .pointer
        model.close()
        trigger = nil
    }

    /// While the Island is open, a click anywhere but on it closes it: in another app, which a
    /// global monitor sees without any permission, as it sees no key, or in another of CC's
    /// windows.
    private func listenForClicks() {
        stopClicks()
        let kinds: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedElsewhere() }
        }) {
            clicks.append(global)
        }
        // AppKit calls a local monitor on the main thread, as it hands each event on.
        if let local = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] event in
            let click = KeyEvent(event)
            return MainActor.assumeIsolated {
                if let self, let window = click.event?.window, window !== self.panel { self.clickedElsewhere() }
                return click
            }.event
        }) {
            clicks.append(local)
        }
    }

    private func stopClicks() {
        for monitor in clicks {
            NSEvent.removeMonitor(monitor)
        }
        clicks = []
    }

    private func clickedElsewhere() {
        trigger = .pointer
        model.close()
        trigger = nil
    }
}

/// What the panel sizes the Island to, from the screen that has the menu bar: its widths,
/// closed and open, at least the notch's, and the most height it may take.
struct IslandLayout: Equatable {
    var collapsedWidth = CCIslandPage.collapsedWidth
    var openedWidth = CCIslandPage.openedWidth
    var maxHeight: CGFloat?
}

/// Passes the model's changes on to SwiftUI, and to the panel, which sizes itself to them.
@MainActor
final class IslandObserver: ObservableObject {
    let model: any IslandViewModel
    @Published var layout = IslandLayout()

    init(model: any IslandViewModel, changed: @escaping @MainActor () -> Void) {
        self.model = model
        model.onChange = { [weak self] in
            self?.objectWillChange.send()
            changed()
        }
    }
}

/// The panel's content: the Island at the size the panel has once it has grown or shrunk,
/// against its top edge, on a ground that follows the panel's own size as it moves.
struct CCIslandRoot: View {
    @ObservedObject var observer: IslandObserver

    var body: some View {
        let model = observer.model
        let state = model.state
        let layout = observer.layout
        CCIslandContent(
            model: model, screen: model.screen, state: state, width: state.isOpen ? layout.openedWidth : layout.collapsedWidth,
            maxHeight: layout.maxHeight
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(CCIslandGround())
    }
}

/// The panel's hosting view: SwiftUI's own, which says when the pointer comes onto the panel
/// and leaves it, and takes a click even while CC is not the active app.
final class CCIslandHostingView: NSHostingView<AnyView> {
    /// Told true as the pointer comes onto the panel, and false as it leaves.
    var hovered: (@MainActor (Bool) -> Void)?
    private var area: NSTrackingArea?

    /// The first click on the panel of an app that is not active presses what it lands on.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area {
            removeTrackingArea(area)
        }
        // The whole panel, whatever its size, whichever app is active.
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.area = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        // SwiftUI's own areas, a row's hover, come here too: only the panel's counts.
        if event.trackingArea === area { hovered?(true) }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === area { hovered?(false) }
    }
}

/// The panel's window. A borderless window takes no keys unless it says it can: this one takes
/// them, for its rows, without making the app active, and never becomes the main window. It
/// keeps the frame it is given, under the menu bar, which AppKit would otherwise move, and
/// hands each key to the panel before anything in it sees the key.
final class CCIslandWindow: NSPanel {
    /// The panel's key handler: true for a key it took.
    var onKey: (@MainActor (NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let onKey, onKey(event) { return }
        super.sendEvent(event)
    }
}
