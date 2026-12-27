import Foundation

/// Whether the design system's focus outline shows (CC-76): once the person moves focus with
/// the keyboard, and never for a click or a window that opens, as app.css's `:focus-visible`
/// draws it and as macOS draws its own ring. CC-20's outline was drawn round whatever had
/// focus: after a click too, and round the control a window gives focus to as it opens.
///
/// One value for the whole app. The app hands it every key that goes down and every click in
/// each of CC's windows, and tells it as a window opens (`CCFocusVisibility`, in CCForMacUI);
/// the outline round each control that has focus follows what it decides (CCDesign's
/// `ccFocusRing`).
///
/// - Tab and Shift-Tab, and an arrow key where a list, a grid or a world takes it, move focus:
///   the outline shows round whatever has focus, and goes with it as it moves on.
/// - A mouse button going down in any window, the left, the right or another: the outline goes,
///   but round a text being edited, a field or an editor, which keeps it however it got focus,
///   as macOS keeps a field's ring. The next Tab, Shift-Tab or arrow brings it back round
///   whatever has focus.
/// - A window opening: no outline at all, round the field it gives focus to as round any
///   control. Its first focus stays where it is, for the keyboard, and shows once a key moves it.
/// - Every other key changes nothing. A shortcut with ⌘ is the menu's or the window's. Return,
///   Space and Escape act on what has focus, or on the window, and move no focus. A letter is
///   typed; on a line of the Terminal world it is the world's shortcut, which opens a page, or,
///   with c, takes focus to the cc> line. An arrow in a text being edited moves its caret. A
///   session's terminal takes every key for the session, and the Island its arrows and Tab for
///   its own choice of row, which is no focus.
public struct FocusVisibility: Sendable, Equatable {
    /// Round which of the controls that have focus the outline shows.
    public enum Outline: Sendable, Equatable, CaseIterable {
        /// Round whatever has focus: the keyboard moved it.
        case everyControl
        /// Round a text being edited alone, a field or an editor, as macOS rings the field it put
        /// the caret in: the pointer was the last to act.
        case textBeingEdited
        /// Round nothing: a window opened, and no key has moved focus since.
        case nowhere
    }

    /// What has the keyboard as a key goes down.
    public enum Receiver: Sendable, Equatable, CaseIterable {
        /// A control, or nothing: the window moves focus with Tab, and a list, a grid or a world
        /// with the arrows.
        case control
        /// A text being edited, a field or an editor: the arrows move its caret.
        case text
        /// What takes every key for its own: a session's terminal, whose keys are the session's,
        /// and a panel that never makes CC active, the Island, which moves its own choice of row
        /// with its arrows and Tab.
        case ownKeys
    }

    /// The keys held down with a key.
    public struct Modifiers: OptionSet, Sendable, Hashable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let command = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let control = Modifiers(rawValue: 1 << 2)
        public static let shift = Modifiers(rawValue: 1 << 3)
    }

    /// A key going down: its virtual key code, the keys held with it, and what has the keyboard.
    public struct Key: Sendable, Equatable {
        public var code: UInt16
        public var modifiers: Modifiers
        public var receiver: Receiver

        public init(code: UInt16, modifiers: Modifiers = [], receiver: Receiver = .control) {
            self.code = code
            self.modifiers = modifiers
            self.receiver = receiver
        }

        /// Tab's virtual key code.
        public static let tabCode: UInt16 = 48
        /// The arrows' virtual key codes: left, right, down and up.
        public static let arrowCodes: Set<UInt16> = [123, 124, 125, 126]

        /// Whether the key moves focus. Tab does, with Shift or Control or neither, from a control
        /// or out of a text. An arrow does where a control has the keyboard, which a list, a grid
        /// or a world takes, and not in a text, where it moves the caret. None does with ⌘, which
        /// makes it a shortcut, nor where the keys are another's own; nor Tab with Option, which
        /// a field types.
        public var movesFocus: Bool {
            guard !modifiers.contains(.command), receiver != .ownKeys else { return false }
            if code == Self.tabCode { return !modifiers.contains(.option) }
            return Self.arrowCodes.contains(code) && receiver == .control
        }
    }

    /// What the person did, or the app, as the outline hears it.
    public enum Input: Sendable, Equatable {
        /// A key went down.
        case key(Key)
        /// A mouse button went down in one of CC's windows: the left, the right or another.
        case pointerDown
        /// A window opened: the Studio, the onboarding, the find panel, a sheet, any of CC's.
        case windowOpened
        /// The catalog's walk of the keyboard's focus (RenderScreens --focus): every stop is
        /// where the keyboard moved focus, the one the window opens with included.
        case keyboardWalk
    }

    /// Where the outline shows now.
    public private(set) var outline: Outline

    /// As the app starts, the outline shows nowhere: no window has opened, and no key has moved
    /// focus.
    public init(outline: Outline = .nowhere) {
        self.outline = outline
    }

    /// Hears what the person did, or the app: where the outline shows from now on.
    public mutating func hear(_ input: Input) {
        switch input {
        case .key(let key):
            if key.movesFocus { outline = .everyControl }
        case .pointerDown:
            outline = .textBeingEdited
        case .windowOpened:
            outline = .nowhere
        case .keyboardWalk:
            outline = .everyControl
        }
    }

    /// Whether a control draws the outline: it has focus, and the outline shows round every
    /// control, or round a text being edited and the control is one.
    public func showsOutline(hasFocus: Bool, isTextBeingEdited: Bool) -> Bool {
        guard hasFocus else { return false }
        switch outline {
        case .everyControl: return true
        case .textBeingEdited: return isTextBeingEdited
        case .nowhere: return false
        }
    }
}
