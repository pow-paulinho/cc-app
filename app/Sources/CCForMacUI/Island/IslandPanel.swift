import AppKit
import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// The Island's panel (CC-28): a borderless panel that never makes CC the active app, at the
/// top of the screen that has the menu bar. Since CC-78 it looks like part of the Mac: black,
/// joined to the notch where the screen has one, the mark and the count in the wings beside the
/// notch, inside the menu bar's height, and nothing at all beside the notch while nothing waits,
/// when it takes no click. Without a notch the same shape hangs from the menu bar's bottom edge
/// at the top centre. It floats over windows, at the status bar's level, under every menu,
/// which draws over it. It moves with the screens: a display added, removed or rearranged, or
/// the menu bar moved to another.
///
/// The pointer resting on it opens it, and leaving it closes it; a click opens it with the
/// keyboard, and so does its shortcut, which the app hands to ``openFromTheKeyboard()``. Up and
/// Down, Tab and Shift-Tab choose a row, Return opens it inside the app, and Escape, a click
/// elsewhere or the panel losing the keyboard close it. It grows down and wider, and shrinks
/// back, with Apple's spring; it cross-fades with Reduce Motion on, and changes at once for a
/// key. The model decides everything; this only places the panel, shows the model and hands it
/// the pointer and the keys.
///
/// The Island is drawn on a canvas fixed on the screen, which holds every shape it can take
/// there; the panel's frame is the shape's own while it rests, and grows round where it was and
/// where it goes while it moves, so that nothing but the Island ever takes the pointer.
@MainActor
public final class CCIslandPanel {
    public let model: any IslandViewModel
    /// The CC mark: the menu bar's template image, which the Island draws white. Nil where the
    /// app's bundle is not, and the logo's white mark stands for it.
    let mark: NSImage?
    private var panel: CCIslandWindow?
    private var container: CCIslandContainer?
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
    /// Gives the panel the Island's own frame once the Island has stopped moving.
    private var rest: Task<Void, Never>?
    /// The motion under way: nil once the Island has stopped.
    private var moving: IslandMotion?
    private var observers: [any NSObjectProtocol] = []
    private var clicks: [Any] = []

    /// A panel that shows `model`, the CC mark drawn from `mark`, the menu bar's template image.
    /// Not on screen until ``show()``.
    public init(model: any IslandViewModel, mark: NSImage? = nil) {
        self.model = model
        self.mark = mark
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
        layOut(animated: false)
        panel.orderFrontRegardless()
    }

    /// Takes the Island off screen at once, closed, and stops following the screens.
    public func hide() {
        dwell?.cancel()
        dwell = nil
        rest?.cancel()
        rest = nil
        moving = nil
        stopClicks()
        stopListening()
        panel?.orderOut(nil)
        trigger = .app
        model.close()
        trigger = nil
        wasOpen = false
        wasSelected = nil
    }

    /// What the Studio holds changed: the app's own change, which the Island draws with Apple's
    /// spring where it changes its form, as the wings come beside the notch when something
    /// starts to wait, and go once nothing does.
    public func studioChanged() {
        trigger = .app
        model.studioChanged()
        trigger = nil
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
        let size = CGSize(width: CCIslandPage.metrics.band, height: CCIslandPage.metrics.band)
        let panel = CCIslandWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false)
        // The title is not drawn: VoiceOver reads it.
        panel.title = IslandPresenter.title
        panel.identifier = NSUserInterfaceItemIdentifier(CCIslandPage.screen.id)
        panel.isFloatingPanel = true
        // Over windows and floating panels, under the menu bar's menus and every other menu.
        panel.level = .statusBar
        // The Island draws its own black shape: the panel itself is clear, and casts no shadow,
        // as the notch casts none.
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
        // Island's own, drawn by SwiftUI on its canvas.
        panel.animationBehavior = .none
        // On every Space, still while Spaces move, and out of the window cycle. Not over an app
        // in full screen, where no menu bar shows for it to hang from.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.onKey = { [weak self] event in self?.key(event) ?? false }
        let host = CCIslandHostingView(rootView: AnyView(CCIslandRoot(observer: observer, mark: mark)))
        // The panel's size is the Island's to set, never SwiftUI's.
        host.sizingOptions = []
        host.hovered = { [weak self] inside in self?.hovered(inside) }
        let container = CCIslandContainer(host: host)
        self.container = container
        panel.contentView = container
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

    /// Shapes the Island for what the model shows on the screen that has the menu bar, and gives
    /// the panel its frame. `animated`: a change of form moves as it should for what asked for
    /// it, Apple's spring, a cross-fade with Reduce Motion on, or at once for a key; any other
    /// change, the first shape and a change of the screens are at once.
    private func layOut(animated: Bool) {
        guard let panel, let container, let display = Self.display() else { return }
        let metrics = CCIslandPage.metrics
        let screen = model.screen
        let state = model.state
        let shape = IslandPlacement.geometry(of: screen, state: state, on: display, metrics: metrics)
        let canvas = IslandPlacement.canvas(on: display, metrics: metrics)
        let last = observer.snapshot
        var motion = IslandMotion.atOnce
        if animated, let last, last.canvas == canvas {
            let keyboard = (trigger ?? CCMotionTrigger.current) == .keyboard
            motion = IslandMotion.between(
                last.shape, shape, keyboard: keyboard, reduceMotion: CCMotionSettings.system.reduceMotion, moving: moving)
        }
        let generation = (last?.generation ?? 0) + (motion == .fade ? 1 : 0)
        rest?.cancel()
        rest = nil
        moving = motion == .atOnce ? nil : motion
        // SwiftUI is told first, so that the panel's display below draws the new shape, or the
        // first frame of its motion, in the panel's new frame.
        observer.publish(
            IslandSnapshot(screen: screen, state: state, shape: shape, canvas: canvas, generation: generation), motion)
        // At rest the panel is the shape's own frame; while it moves, it holds where the
        // Island was and where it goes, which the Island never leaves on its way.
        let frame = motion == .atOnce ? shape.frame : IslandPlacement.motionFrame(from: panel.frame, to: shape, canvas: canvas)
        setFrame(frame, canvas: canvas, of: panel, in: container)
        // The notch alone draws nothing, and takes no click and no pointer: what lies under it
        // gets them.
        panel.ignoresMouseEvents = !shape.isShown
        container.host.tracked = shape.isShown ? IslandPlacement.local(shape.frame, in: canvas) : nil
        if !shape.isShown {
            dwell?.cancel()
            dwell = nil
        }
        guard motion != .atOnce else { return }
        let settle = motion == .spring ? IslandMotion.settle : CCMotion.durSlow
        rest = Task { [weak self] in
            try? await Task.sleep(for: .seconds(settle))
            guard !Task.isCancelled, let self else { return }
            self.settled()
        }
    }

    /// The Island has stopped moving: the panel takes its shape's own frame.
    private func settled() {
        rest = nil
        moving = nil
        guard let panel, let container, let snapshot = observer.snapshot else { return }
        setFrame(snapshot.shape.frame, canvas: snapshot.canvas, of: panel, in: container)
    }

    /// Gives the panel `frame`, the Island's hosting view staying on `canvas`: both are set in
    /// the same pass, so that the Island does not move on the screen as the panel does.
    private func setFrame(_ frame: CGRect, canvas: CGRect, of panel: NSWindow, in container: CCIslandContainer) {
        container.place(canvas: canvas, panel: frame)
        if frame != panel.frame { panel.setFrame(frame, display: true) }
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
        }
        // Opened or closed, or the wings come or go: the Island moves. What it shows changed
        // within one form: it follows at once.
        layOut(animated: true)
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
                MainActor.assumeIsolated { self?.layOut(animated: false) }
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

/// Passes the model's changes on to the panel, which shapes the Island for them, and the
/// Island's snapshot on to SwiftUI, with the motion the change has.
@MainActor
final class IslandObserver: ObservableObject {
    let model: any IslandViewModel
    @Published private(set) var snapshot: IslandSnapshot?

    init(model: any IslandViewModel, changed: @escaping @MainActor () -> Void) {
        self.model = model
        model.onChange = { changed() }
    }

    /// Draws `snapshot`, moving from the last one as `motion` says.
    func publish(_ snapshot: IslandSnapshot, _ motion: IslandMotion) {
        withTransaction(Self.transaction(motion)) { self.snapshot = snapshot }  // no-raw-values: the Island moves as Apple's notch does, the owner's choice (CC-78)
    }

    /// Apple's spring, close to critically damped; the cross-fade on the motion tokens' slow time
    /// and curve; or at once. The Island's own, as the owner chose Apple's notch UI for it: every
    /// other motion in the app is the motion helper's.
    static func transaction(_ motion: IslandMotion) -> Transaction {
        switch motion {
        case .atOnce:
            var transaction = Transaction()
            transaction.disablesAnimations = true
            return transaction
        case .fade:
            return Transaction(animation: CCMotionSpec(curve: CCMotion.easeInOut, duration: CCMotion.durSlow).animation)  // no-raw-values: Reduce Motion cross-fades the Island on the motion tokens (CC-78)
        case .spring:
            return Transaction(animation: .spring(response: IslandMotion.response, dampingFraction: IslandMotion.dampingFraction))  // no-raw-values: Apple's notch spring, which the owner chose (CC-78)
        }
    }
}

/// The panel's content: the Island on its canvas, against the canvas's top left corner, each
/// cross-fade's two pictures two views. The canvas reaches the screen's top edge beside the
/// camera housing, which a safe area may leave out: the Island keeps to the canvas whatever it
/// says.
struct CCIslandRoot: View {
    @ObservedObject var observer: IslandObserver
    let mark: NSImage?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let snapshot = observer.snapshot {
                CCIslandCanvas(model: observer.model, snapshot: snapshot, mark: mark)
                    .id(snapshot.generation)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
    }
}

/// The panel's content view: it holds the Island's hosting view on the canvas, wherever the
/// panel's own frame is, so that the Island stays where it is on the screen as the panel grows
/// and shrinks round it.
final class CCIslandContainer: NSView {
    let host: CCIslandHostingView

    init(host: CCIslandHostingView) {
        self.host = host
        super.init(frame: .zero)
        // The hosting view's frame is the canvas's, never the panel's.
        autoresizesSubviews = false
        addSubview(host)
    }

    required init?(coder: NSCoder) {
        fatalError("CCIslandContainer is made in code")
    }

    /// Places the hosting view on `canvas` for a panel at `frame`, both in the screen's
    /// coordinates.
    func place(canvas: CGRect, panel frame: CGRect) {
        let origin = CGPoint(x: canvas.minX - frame.minX, y: canvas.minY - frame.minY)
        let placed = CGRect(origin: origin, size: canvas.size)
        if host.frame != placed { host.frame = placed }
    }
}

/// The panel's hosting view: SwiftUI's own, on the canvas, which says when the pointer comes
/// onto the Island and leaves it, and takes a click even while CC is not the active app.
final class CCIslandHostingView: NSHostingView<AnyView> {
    /// Told true as the pointer comes onto the Island, and false as it leaves.
    var hovered: (@MainActor (Bool) -> Void)?
    /// The Island's frame on the canvas, from its top left corner, y growing down: where the
    /// pointer counts. Nil while it is the notch alone, which takes no pointer. The hosting view
    /// is the canvas, so the area stays on the Island as the panel grows and shrinks round it.
    var tracked: CGRect? {
        didSet {
            if tracked != oldValue { updateTrackingAreas() }
        }
    }
    private var area: NSTrackingArea?

    /// The first click on the panel of an app that is not active presses what it lands on.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area {
            removeTrackingArea(area)
            self.area = nil
        }
        guard let tracked else { return }
        // The Island's shape, not the whole canvas, whichever app is active: the pointer on the
        // room the panel keeps round a moving Island opens nothing.
        let rect =
            isFlipped ? tracked : CGRect(x: tracked.minX, y: bounds.height - tracked.maxY, width: tracked.width, height: tracked.height)
        let area = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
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
