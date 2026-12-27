import AppKit
import CCDesign
import CCStudioModel
import CCTerminal

/// The app's one ``FocusVisibility`` (CC-76): it hears every key that goes down and every
/// click in each of CC's windows, hands them to the model, which decides where the design
/// system's focus outline shows, and hands what the model decides to ``CCFocusOutline``, which
/// every `ccFocusRing` follows. The outline then shows once Tab, Shift-Tab or an arrow moves
/// focus, goes at a click but round a text being edited, and shows nowhere as a window opens.
///
/// The app starts it hearing at launch (``listen()``). The window controller, the find panel and
/// the sheets tell it as each window opens (``windowOpened()``), and RenderScreens tells it that
/// its focus walks are the keyboard's (``keyboardWalk()``). It takes no event: each goes on as
/// it came.
@MainActor
public final class CCFocusVisibility {
    /// The app's one.
    public static let shared = CCFocusVisibility()

    /// Where the outline shows now, as the model decides it.
    public private(set) var visibility = FocusVisibility()
    private var monitor: Any?

    init() {}

    /// Starts hearing every key that goes down and every click in CC's windows, and shows the
    /// outline where the model says, nowhere as the app starts. AppKit calls a local monitor on
    /// the main thread, as it hands each event on; this one only hears it, and hands it on as
    /// it came.
    public func listen() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            let heard = KeyEvent(event)
            return MainActor.assumeIsolated {
                if let self, let event = heard.event, let input = CCFocusVisibility.input(event) { self.hear(input) }
                return heard
            }.event
        }
        CCFocusOutline.shared.show(Self.showing(visibility))
    }

    /// Stops hearing them.
    public func stopListening() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    /// A window of CC's opened: it shows no outline, round the field it gives focus to as round
    /// any control, until a key moves its focus.
    public func windowOpened() {
        hear(.windowOpened)
    }

    /// RenderScreens walks the keyboard's focus through a window: every stop is where the
    /// keyboard moved focus, the one the window opens with included, and shows the outline.
    public func keyboardWalk() {
        hear(.keyboardWalk)
    }

    /// Hands the model what the person did, or the app, and the outline where it shows now.
    public func hear(_ input: FocusVisibility.Input) {
        visibility.hear(input)
        CCFocusOutline.shared.show(Self.showing(visibility))
    }

    /// What an event is to the model: a key going down, with the keys held and what has the
    /// keyboard in the window it goes to, or a mouse button going down. Nil for any other.
    static func input(_ event: NSEvent) -> FocusVisibility.Input? {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return .pointerDown
        case .keyDown:
            let key = FocusVisibility.Key(
                code: event.keyCode, modifiers: modifiers(event.modifierFlags), receiver: receiver(in: event.window))
            return .key(key)
        default:
            return nil
        }
    }

    /// The keys held, of those the model reads: Command, Option, Control and Shift.
    static func modifiers(_ flags: NSEvent.ModifierFlags) -> FocusVisibility.Modifiers {
        var modifiers: FocusVisibility.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        return modifiers
    }

    /// What has the keyboard in `window`: what takes every key for its own, a session's terminal
    /// (CC-61) or a panel that never makes CC active, as the Island is, which moves its own
    /// choice of row with its arrows and Tab; a text being edited, whose editor is the window's
    /// first responder; or a control, or nothing. The find panel is no such panel: should it
    /// take that style, which Studio.swift leaves open, its keys are to be told apart here.
    static func receiver(in window: NSWindow?) -> FocusVisibility.Receiver {
        guard let window else { return .control }
        if window.styleMask.contains(.nonactivatingPanel) || SessionTerminal.hasKeyboard(in: window) { return .ownKeys }
        if window.firstResponder is NSText { return .text }
        return .control
    }

    /// Round which of the controls that have focus the model shows the outline.
    static func showing(_ visibility: FocusVisibility) -> CCFocusRing.Showing {
        CCFocusRing.Showing(
            roundControls: visibility.showsOutline(hasFocus: true, isTextBeingEdited: false),
            roundText: visibility.showsOutline(hasFocus: true, isTextBeingEdited: true))
    }
}
