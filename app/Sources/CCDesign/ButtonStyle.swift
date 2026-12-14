import CCTokens
import SwiftUI

/// The design system's push button, components.css `.btn`: one family for every window of
/// the app, so no button draws in AppKit's own face and bezel beside Plus Jakarta Sans.
///
/// `.buttonStyle(.cc(.primary))`, `.cc(.outline)`, `.cc(.ghost)` or `.cc(.danger)`, at
/// `.regular` (38 points high) or `.small` (32). The label is in Plus Jakarta Sans at 600,
/// on the button radius, behind a one-point border. Under the pointer the primary darkens
/// to primary-press, and the others take bg-elev-2 or danger-soft. Pressed, it scales to 0.97 with
/// the press-feedback motion, at once under Reduce Motion. Disabled, it lies flat on
/// bg-elev-3 in text-muted; a disabled primary on primary-soft in primary-text. Busy, a
/// primary or a danger keeps the live surface it had when it was pressed: a confirm is in
/// flight, and the button says so rather than look refused. A busy outline or ghost lies
/// flat as a disabled one, as components.css draws it, and whatever shows it working, a
/// spinner beside its label say, is the caller's.
///
/// The style sets no keyboard role: a primary that Return presses keeps
/// `.keyboardShortcut(.defaultAction)`, and one Escape presses `.cancelAction`. With keyboard
/// navigation on, a button that has focus draws the design system's focus round it
/// (`ccFocusRing`), from macOS 14, in the place of the system's ring; on macOS 13 the
/// system's ring stays.
///
/// It is a primitive style that draws the button it is given as a button of its own
/// (`Button(configuration)`), the face in `CCButtonFace`: the system's ring is the button's
/// to turn off, from outside it, which a style's face, inside it, cannot do. The keyboard
/// shortcut, the role, whether it is enabled and its label reach that button as they reach
/// any, so it takes Return, Escape, Space and the pointer as the button did.
public struct CCButtonStyle: PrimitiveButtonStyle {
    /// The variants of components.css: `.btn-primary`, `.btn-outline`, `.btn-ghost` and
    /// `.btn-danger`, an outline in the danger colour.
    public enum Variant: Sendable, Hashable, CaseIterable {
        case primary
        case outline
        case ghost
        case danger
    }

    /// `.btn`, and `.btn-sm`.
    public enum Size: Sendable, Hashable, CaseIterable {
        case regular
        case small

        /// The button's height.
        public var height: CGFloat {
            switch self {
            case .regular: 38 // no-raw-values: components.css .btn height, which no token names
            case .small: CCSpace.space8
            }
        }

        /// The space either side of the label.
        public var padding: CGFloat {
            switch self {
            case .regular: CCSpace.space4
            case .small: CCSpace.space3
            }
        }

        /// The label's size.
        public var fontSize: CGFloat {
            switch self {
            case .regular: CCType.fsSmall
            case .small: CCType.fsMicro
            }
        }
    }

    public let variant: Variant
    public let size: Size
    /// A request is in flight, with the button disabled: a primary or a danger keeps its
    /// live surface, an outline or a ghost lies flat.
    public let isBusy: Bool

    public init(_ variant: Variant, size: Size = .regular, isBusy: Bool = false) {
        self.variant = variant
        self.size = size
        self.isBusy = isBusy
    }

    /// The label's face: Plus Jakarta Sans at 600, at the size's size.
    public static func font(_ size: Size) -> Font {
        Font(CCTextStyle.font(family: CCType.fontSans, weight: Int(CCType.fwSemibold), size: size.fontSize) as CTFont)
    }

    public func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(CCButtonFace(style: self))
            .ccFocusRing(cornerRadius: CCRadius.radiusButton)
    }
}

extension PrimitiveButtonStyle where Self == CCButtonStyle {
    /// The design system's button in `variant`, at `size`.
    public static func cc(_ variant: CCButtonStyle.Variant, size: CCButtonStyle.Size = .regular) -> CCButtonStyle {
        CCButtonStyle(variant, size: size)
    }
}

/// What a button looks like in one state: its fill, its label's colour, its border, and
/// whether it is raised with btn-shadow and btn-highlight.
public struct CCButtonLook: Equatable, Sendable {
    public enum State: Sendable, Hashable, CaseIterable {
        case rest
        case hover
        case disabled
        case busy
    }

    public let fill: CCColorToken?
    public let label: CCColorToken
    public let border: CCColorToken?
    public let isRaised: Bool

    public init(fill: CCColorToken?, label: CCColorToken, border: CCColorToken?, isRaised: Bool) {
        self.fill = fill
        self.label = label
        self.border = border
        self.isRaised = isRaised
    }

    /// The look of `variant` in `state`, as components.css gives it.
    public static func of(_ variant: CCButtonStyle.Variant, _ state: State) -> CCButtonLook {
        switch (variant, state) {
        case (.primary, .rest), (.primary, .busy):
            CCButtonLook(fill: .primary, label: .ink50, border: nil, isRaised: true)
        case (.primary, .hover):
            // components.css takes primary-hover, which in dark lifts the fill until the
            // label is 4.13:1, under the 4.5 a label needs: primary-press darkens it in both.
            CCButtonLook(fill: .primaryPress, label: .ink50, border: nil, isRaised: true)
        case (.primary, .disabled):
            CCButtonLook(fill: .primarySoft, label: .primaryText, border: nil, isRaised: false)
        case (.outline, .rest):
            CCButtonLook(fill: nil, label: .textSecondary, border: .borderStrong, isRaised: false)
        case (.outline, .hover):
            CCButtonLook(fill: .bgElev2, label: .textPrimary, border: .borderStrong, isRaised: false)
        case (.ghost, .rest):
            CCButtonLook(fill: nil, label: .textSecondary, border: nil, isRaised: false)
        case (.ghost, .hover):
            CCButtonLook(fill: .bgElev2, label: .textPrimary, border: nil, isRaised: false)
        case (.danger, .rest), (.danger, .busy):
            CCButtonLook(fill: nil, label: .danger, border: .danger, isRaised: false)
        case (.danger, .hover):
            CCButtonLook(fill: .dangerSoft, label: .danger, border: .danger, isRaised: false)
        case (_, .disabled), (.outline, .busy), (.ghost, .busy):
            // components.css keeps the live surface for a busy primary or danger only.
            CCButtonLook(fill: .bgElev3, label: .textMuted, border: .border, isRaised: false)
        }
    }
}

/// The face of the design system's button: its fill, label, border, raise and press, which
/// `CCButtonStyle` puts on the button it draws.
private struct CCButtonFace: ButtonStyle {
    let style: CCButtonStyle

    func makeBody(configuration: Configuration) -> some View {
        CCButtonBody(configuration: configuration, style: style)
    }
}

private struct CCButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: CCButtonStyle
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusButton)
        let state: CCButtonLook.State =
            style.isBusy ? .busy : !isEnabled ? .disabled : isHovered || configuration.isPressed ? .hover : .rest
        let look = CCButtonLook.of(style.variant, state)
        let isPressed = configuration.isPressed && isEnabled && !style.isBusy
        configuration.label
            .font(CCButtonStyle.font(style.size))
            .foregroundStyle(Color.cc(look.label))
            .lineLimit(1)
            .padding(.horizontal, style.size.padding)
            .frame(height: style.size.height)
            .background {
                if let fill = look.fill {
                    if look.isRaised {
                        shape.fill(Color.cc(fill)).ccShadow(.btnShadow, in: shape).ccShadow(.btnHighlight, in: shape)
                    } else {
                        shape.fill(Color.cc(fill))
                    }
                }
            }
            .overlay { shape.strokeBorder(look.border.map { Color.cc($0) } ?? Color.clear) }
            .contentShape(shape)
            .scaleEffect(isPressed ? 0.97 : 1) // no-raw-values: components.css .btn:active scale, which no token names
            .ccAnimation(.easeOut, .durFast, value: isPressed)
            .ccAnimation(.easeOut, .durFast, value: isHovered)
            .onHover { isHovered = $0 }
    }
}
