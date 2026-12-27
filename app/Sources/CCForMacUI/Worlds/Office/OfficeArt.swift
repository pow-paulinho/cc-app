import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

// The Office's drawing (CC-55): its unit, how a control of it answers, and its furniture, in
// shapes and the design system's colours, light and dark. No picture and no third party's art.

/// The Office's unit, as ``OfficeLayout`` lays it out: one step, the design system's 4-point
/// grid (space-1). A frame `n` steps long is drawn `n` space-1s long, so that everything the
/// Office draws lies on the grid.
enum OfficeStep {
    /// `steps` in points.
    static func points(_ steps: Int) -> CGFloat {
        CGFloat(steps) * CCSpace.space1
    }

    /// The whole steps `points` holds.
    static func steps(_ points: CGFloat) -> Int {
        guard points.isFinite, points > 0 else { return 0 }
        return Int((points / CCSpace.space1).rounded(.down))
    }

    /// The floor a scene of `size` points gives the layout.
    static func size(_ size: CGSize) -> OfficeLayout.Size {
        OfficeLayout.Size(width: steps(size.width), height: steps(size.height))
    }
}

extension OfficeLayout.Frame {
    /// The scene's top left corner, where the rooms and the person's own office are placed from.
    static let scene = OfficeLayout.Frame(x: 0, y: 0, width: 0, height: 0)
}

extension View {
    /// The view as large as `frame`, as far from `origin`'s top left corner as the frame is:
    /// in a `ZStack` aligned to its top left corner, it lies where the layout placed it.
    func officePlace(_ frame: OfficeLayout.Frame, in origin: OfficeLayout.Frame = .scene) -> some View {
        let left = OfficeStep.points(frame.x - origin.x)
        let top = OfficeStep.points(frame.y - origin.y)
        return self
            .frame(width: OfficeStep.points(frame.width), height: OfficeStep.points(frame.height), alignment: .topLeading)
            .padding(.leading, left)
            .padding(.top, top)
    }

    /// The view as large as `frame`, what it holds from its top left corner.
    func officeSize(_ frame: OfficeLayout.Frame) -> some View {
        self.frame(width: OfficeStep.points(frame.width), height: OfficeStep.points(frame.height), alignment: .topLeading)
    }
}

// MARK: - Controls

/// A control of the Office: what it draws, where the layout placed it in its room, which emits
/// the intent the layout gave it, `WorldIntent.open` of the place ``WorldPresenter`` gave the
/// row, with the room's words for the row. Its focus is the window's, by the control's spot,
/// never by the place it opens, which more than one control can share. Under the pointer and
/// pressed it answers as a room's row does; the full text it draws short is its help.
struct OfficeControl<Content: View>: View {
    let control: OfficeLayout.Control
    /// The frame the control's own frame is placed from: its room's, or the person's office's.
    let origin: OfficeLayout.Frame
    let cornerRadius: CGFloat
    let help: String
    let emit: @MainActor (WorldIntent) -> Void
    /// The window's focus.
    let focus: FocusState<StudioFocus?>.Binding
    /// Where the control lies, for the Office to give it focus as Back closes the page it opened.
    let anchor: StudioFocusAnchor?
    let content: Content

    init(
        _ control: OfficeLayout.Control, in origin: OfficeLayout.Frame, cornerRadius: CGFloat, help: String,
        emit: @escaping @MainActor (WorldIntent) -> Void, focus: FocusState<StudioFocus?>.Binding, anchor: StudioFocusAnchor?,
        @ViewBuilder content: () -> Content
    ) {
        self.control = control
        self.origin = origin
        self.cornerRadius = cornerRadius
        self.help = help
        self.emit = emit
        self.focus = focus
        self.anchor = anchor
        self.content = content()
    }

    var body: some View {
        Button {
            emit(control.intent)
        } label: {
            content
                .officeSize(control.frame)
                .contentShape(Rectangle())
        }
        .buttonStyle(OfficeControlStyle(cornerRadius: cornerRadius))
        .background { if let anchor { StudioFocusAnchorView(anchor: anchor) } }
        .help(help)
        .accessibilityLabel(control.voiceOver)
        .ccFocusRing(cornerRadius: cornerRadius, isFocused: focus.wrappedValue == .office(control.spot))
        .focused(focus, equals: .office(control.spot))
        .officePlace(control.frame, in: origin)
    }
}

/// How a control of the Office answers the pointer: bg-hover under it and while pressed, as a
/// room's row has; pressed, it gives a little, as the design system's buttons do, on the motion
/// tokens' curve and time, and at once under Reduce Motion or from the keyboard. Nothing in the
/// Office moves on its own.
struct OfficeControlStyle: ButtonStyle {
    let cornerRadius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        OfficeControlBody(configuration: configuration, cornerRadius: cornerRadius)
    }
}

private struct OfficeControlBody: View {
    let configuration: ButtonStyleConfiguration
    let cornerRadius: CGFloat
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .background(
                isHovered || configuration.isPressed ? CCColor.bgHover : Color.clear,
                in: RoundedRectangle(cornerRadius: cornerRadius)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1) // no-raw-values: components.css .btn:active scale, which no token names
            .ccAnimation(.easeOut, .durFast, value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

// MARK: - Furniture

/// A figure: a head over its shoulders, which the desk in front of it hides from the waist. At a
/// room's desk it is a task at work, never an agent or a session: the plate under the desk names
/// the task. In the person's own office, the person.
struct OfficeFigure: View {
    let color: Color

    var body: some View {
        // A head four steps across, over shoulders eight across and five tall.
        VStack(spacing: CCSpace.space1) {
            Circle()
                .fill(color)
                .frame(width: OfficeStep.points(4), height: OfficeStep.points(4))
            RoundedRectangle(cornerRadius: CCRadius.radiusLg)
                .fill(color)
                .frame(width: OfficeStep.points(8), height: OfficeStep.points(5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }
}

/// A desk: its top, two steps deep, on a leg at each end, in text-muted, which shows it on the
/// floor in light and in dark.
struct OfficeDesk: View {
    var color = CCColor.textMuted

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: CCRadius.radiusXs)
                .fill(color)
                .frame(height: OfficeStep.points(2))
            HStack(spacing: 0) {
                Rectangle().fill(color).frame(width: OfficeStep.points(1))
                Spacer(minLength: 0)
                Rectangle().fill(color).frame(width: OfficeStep.points(1))
            }
            .padding(.horizontal, CCSpace.space2)
        }
        .accessibilityHidden(true)
    }
}

/// A room's door, on its wall, with its handle, drawn as the desks are.
struct OfficeDoor: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CCRadius.radiusXs)
        shape
            .fill(CCColor.bgSolid)
            .overlay { shape.strokeBorder(CCColor.textMuted) }
            .overlay(alignment: .trailing) {
                Circle()
                    .fill(CCColor.textMuted)
                    .frame(width: OfficeStep.points(1), height: OfficeStep.points(1))
                    .padding(.trailing, CCSpace.space1)
            }
            .accessibilityHidden(true)
    }
}

/// A speech bubble, its tail at its foot, to its left: towards the head of the figure it is over.
struct OfficeBubbleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let tail = CCSpace.space2
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(0, rect.height - tail))
        var path = Path(roundedRect: body, cornerRadius: CCRadius.radiusMd)
        path.move(to: CGPoint(x: body.minX + CCSpace.space2, y: body.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: body.minX + CCSpace.space4, y: body.maxY))
        path.closeSubpath()
        return path
    }
}

/// How many lines of the small type a frame of `steps` holds: at least one.
func officeLines(_ steps: Int) -> Int {
    max(1, Int((OfficeStep.points(steps) / CCTextStyle.small.lineHeight).rounded(.down)))
}
