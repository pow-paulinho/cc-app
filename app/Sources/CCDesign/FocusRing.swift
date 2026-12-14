import AppKit
import CCTokens
import SwiftUI

/// The design system's keyboard focus (ui-craft.md, The craft floor; app.css `:focus-visible`):
/// an outline 2 points wide in `primary`, 2 points out from the control, its corners the
/// control's grown by as much, so that it runs parallel to the control's edge all the way
/// round. It is an outline, never `shadow-glow`, which is decoration (ui-craft.md,
/// Exceptions and gaps).
///
/// The system's ring measures 2.15:1 in light, under the 3:1 focus needs. From macOS 14,
/// `ccFocusRing` draws this outline in its place and turns the system's ring off on the
/// control it draws round, and nowhere else. On macOS 13, which cannot turn the system's
/// ring off, it draws nothing and leaves the system's ring as it is.
///
/// The outline lies outside the control, on whatever is round it: a parent that clips, a
/// card or a scroll view, leaves the control at least ``reach`` of room on every side, or
/// the outline is cut. In a scroll view that takes `ccScrollsToFocus()`, the control that
/// takes focus is scrolled into sight, outline and all. tools/tokens/pairs.json measures it
/// on every ground the app draws it on, at 3:1 in both themes.
public enum CCFocusRing {
    /// The outline's width: app.css `outline: 2px`.
    public static let width: CGFloat = 2 // no-raw-values: app.css focus outline is 2px, which no token names
    /// The room between the control and the outline: app.css `outline-offset: 2px`.
    public static let offset: CGFloat = 2 // no-raw-values: app.css outline-offset is 2px, which no token names
    /// How far the outline reaches out from the control's edge.
    public static let reach = width + offset

    /// The outline's colour where nothing says otherwise: the brand's one colour, as a fill.
    public static let color = CCColorToken.primary

    /// The outline's shape round a control whose corners have `cornerRadius`: its outer
    /// edge, ``reach`` out from the control, its corners grown by as much. A square control
    /// keeps square corners, as CSS draws its outline.
    public static func shape(around cornerRadius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius > 0 ? cornerRadius + reach : 0)
    }

    /// Turns off the system's ring of the text field that has focus in the key window, if a
    /// text field has it. AppKit draws that ring round the NSTextField a SwiftUI field is,
    /// and `focusEffectDisabled()` does not reach it: macOS 26 draws it all the same, inside
    /// the outline. The window's first responder is then the field's editor, whose delegate
    /// is the field. Only that field and its editor, and only once it has focus.
    @MainActor static func turnOffTheRingOfTheFocusedTextField() {
        guard let editor = NSApp?.keyWindow?.firstResponder as? NSText, let field = editor.delegate as? NSTextField,
            field.focusRingType != .none
        else { return }
        field.focusRingType = .none
        editor.focusRingType = .none
        field.noteFocusRingMaskChanged()
        editor.noteFocusRingMaskChanged()
    }
}

private struct CCFocusRingColorKey: EnvironmentKey {
    static let defaultValue = CCFocusRing.color
}

extension EnvironmentValues {
    /// The colour of the focus outline drawn here: `primary`, unless a view set another for
    /// the ground under it (`ccFocusRingColor`).
    public var ccFocusRingColor: CCColorToken {
        get { self[CCFocusRingColorKey.self] }
        set { self[CCFocusRingColorKey.self] = newValue }
    }
}

/// The scroll view round a control, which `ccScrollsToFocus()` sets. Its default is
/// computed, so that it asks nothing of the proxy's type.
private struct CCFocusScrollerKey: EnvironmentKey {
    static var defaultValue: ScrollViewProxy? { nil }
}

extension EnvironmentValues {
    /// The scroll view that brings a control that takes focus into sight.
    var ccFocusScroller: ScrollViewProxy? {
        get { self[CCFocusScrollerKey.self] }
        set { self[CCFocusScrollerKey.self] = newValue }
    }
}

extension View {
    /// On a scroll view: when a control inside it takes focus, from macOS 14, it scrolls as
    /// little as brings the control and its outline whole into sight, as AppKit does for the
    /// key view. Without it, Tab takes focus to a row below the fold and nothing shows where
    /// it went. At once, with no animation: it follows the keyboard.
    public func ccScrollsToFocus() -> some View {
        modifier(CCScrollsToFocus())
    }

    /// Draws the design system's focus round this control while it has keyboard focus, which
    /// it follows itself, in the place of the system's ring: from macOS 14; on macOS 13 it
    /// leaves the system's ring as it is. Put it on the focusable control itself, a button or
    /// a field, after its style, where it reads the control's focus and turns its ring off.
    /// `cornerRadius` is the control's own.
    ///
    /// It changes neither which controls take focus nor their order. The focused control
    /// draws over its neighbours, so that the outline shows whole where it lies over one.
    public func ccFocusRing(cornerRadius: CGFloat) -> some View {
        modifier(CCFocusRingTracking(cornerRadius: cornerRadius))
    }

    /// Draws the design system's focus round this control while `isFocused`, in the place of
    /// the system's ring: from macOS 14; on macOS 13 it leaves the system's ring as it is.
    /// For a control whose view already binds its focus with `focused(_:)`: the field whose
    /// focus the view moves, a board of the Studio's sidebar.
    public func ccFocusRing(cornerRadius: CGFloat, isFocused: Bool) -> some View {
        modifier(CCFocusRingDrawing(cornerRadius: cornerRadius, isFocused: isFocused))
    }

    /// The colour of the focus outlines drawn inside this view, for a ground on which
    /// `primary` measures under 3:1: the token pairs.json measures there.
    public func ccFocusRingColor(_ token: CCColorToken) -> some View {
        environment(\.ccFocusRingColor, token)
    }
}

private struct CCScrollsToFocus: ViewModifier {
    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.environment(\.ccFocusScroller, proxy)
        }
    }
}

/// Follows the control's own focus, and draws the outline while it has it.
private struct CCFocusRingTracking: ViewModifier {
    let cornerRadius: CGFloat
    @FocusState private var isFocused: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 14, *) {
            content
                .focused($isFocused)
                .modifier(CCFocusRingDrawing(cornerRadius: cornerRadius, isFocused: isFocused))
        } else {
            content
        }
    }
}

/// The outline round a control that has focus, and the system's ring turned off on it.
private struct CCFocusRingDrawing: ViewModifier {
    let cornerRadius: CGFloat
    let isFocused: Bool
    @Environment(\.ccFocusRingColor) private var color
    @Environment(\.ccFocusScroller) private var scroller
    /// The control and its outline, as the scroll view round it finds them.
    @State private var place = UUID()

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 14, *) {
            content
                .focusEffectDisabled()
                .overlay {
                    if isFocused {
                        CCFocusRing.shape(around: cornerRadius)
                            .strokeBorder(Color.cc(color), lineWidth: CCFocusRing.width)
                            .padding(-CCFocusRing.reach)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                // The place the scroll view brings into sight: the control and its outline,
                // which the two paddings, out and back, give without moving anything.
                .padding(CCFocusRing.reach)
                .id(place)
                .padding(-CCFocusRing.reach)
                .onChange(of: isFocused, initial: true) { _, hasFocus in
                    guard hasFocus else { return }
                    scroller?.scrollTo(place)
                    // Now, and once the field the focus went to is the window's first
                    // responder, which may come after this.
                    CCFocusRing.turnOffTheRingOfTheFocusedTextField()
                    Task { @MainActor in CCFocusRing.turnOffTheRingOfTheFocusedTextField() }
                }
                // Over the controls beside it, which may lie under the outline: a row of a card.
                .zIndex(isFocused ? 1 : 0)
        } else {
            content
        }
    }
}
