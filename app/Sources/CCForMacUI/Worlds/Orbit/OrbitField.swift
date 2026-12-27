import CCDesign
import CCStudioModel
import CCTokens
import SwiftUI

/// Orbit's picture, drawn where ``OrbitLayout`` placed it: the rings and their titles, the
/// person at the centre, then each board as a group VoiceOver reads by its name, its body and
/// its items on the rings. On the panel's own ground, so that every focus outline is drawn on
/// the ground the design system measures it on.
struct OrbitField: View {
    let picture: OrbitPicture
    /// The window's focus: a control of Orbit is `.orbit` of its stop.
    let focus: FocusState<StudioFocus?>.Binding
    /// The control Back returns to, which lies over the anchor.
    let returnStop: OrbitPicture.Stop?
    let anchor: StudioFocusAnchor
    let emit: @MainActor (WorldIntent) -> Void

    var body: some View {
        let stops = picture.stops
        ZStack(alignment: .topLeading) {
            ForEach(picture.rings) { ring in
                OrbitRing(ring: ring)
            }
            OrbitPerson(person: picture.person)
            ForEach(picture.bodies) { planet in
                board(planet, stops: picture.stops(of: planet.board.board))
                    .accessibilitySortPriority(Double(stops.count - (picture.index(of: planet.stop) ?? stops.count)))
            }
        }
        .frame(width: picture.size.width, height: picture.size.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(OrbitPicture.title)
    }

    /// A board: its body, then its items and what each ring leaves out, each at its place, in a
    /// group as large as the picture, which VoiceOver reads by the board's name, its controls in
    /// the keyboard's order.
    private func board(_ planet: OrbitPicture.Body, stops: [OrbitPicture.Stop]) -> some View {
        ZStack(alignment: .topLeading) {
            OrbitBodyButton(planet: planet, isFocused: focus.wrappedValue == .orbit(planet.stop)) { emit(planet.intent) }
                .modifier(control(planet.stop, at: planet.frame, among: stops))
            ForEach(picture.items.filter { $0.item.board == planet.board.board }) { item in
                OrbitItemButton(item: item, isFocused: focus.wrappedValue == .orbit(item.stop)) { emit(item.intent) }
                    .modifier(control(item.stop, at: item.frame, among: stops))
            }
            ForEach(picture.more.filter { $0.key.board == planet.board.board }) { more in
                OrbitMoreButton(more: more, isFocused: focus.wrappedValue == .orbit(more.stop)) { emit(more.intent) }
                    .modifier(control(more.stop, at: more.frame, among: stops))
            }
        }
        .frame(width: picture.size.width, height: picture.size.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(planet.name)
    }

    /// What makes a view the control `stop`, at `frame`, read by VoiceOver in its place among
    /// its board's `stops`.
    private func control(_ stop: OrbitPicture.Stop, at frame: OrbitRect, among stops: [OrbitPicture.Stop]) -> OrbitControl {
        OrbitControl(
            stop: stop, frame: frame, priority: Double(stops.count - (stops.firstIndex(of: stop) ?? stops.count)), focus: focus,
            returnStop: returnStop, anchor: anchor, move: move)
    }

    /// Where an arrow key takes focus from a control: the picture's next control that way.
    private func move(from stop: OrbitPicture.Stop, _ direction: MoveCommandDirection) {
        let move: OrbitPicture.Move? =
            direction == .up ? .up : direction == .down ? .down : direction == .left ? .left : direction == .right ? .right : nil
        if let move, let next = picture.stop(from: stop, moving: move) {
            focus.wrappedValue = .orbit(next)
        }
    }
}

/// What every control of the picture shares: it sits where the layout placed it, takes the
/// window's focus as `.orbit` of its stop, lies over the anchor while Back returns to it, moves
/// focus with the arrow keys, and VoiceOver reads it in the keyboard's order: the higher its
/// priority, the sooner.
struct OrbitControl: ViewModifier {
    let stop: OrbitPicture.Stop
    let frame: OrbitRect
    let priority: Double
    let focus: FocusState<StudioFocus?>.Binding
    let returnStop: OrbitPicture.Stop?
    let anchor: StudioFocusAnchor
    let move: @MainActor (OrbitPicture.Stop, MoveCommandDirection) -> Void

    func body(content: Content) -> some View {
        content
            .background { if stop == returnStop { StudioFocusAnchorView(anchor: anchor) } }
            .focused(focus, equals: .orbit(stop))
            .onMoveCommand { move(stop, $0) }
            .accessibilitySortPriority(priority)
            .position(x: frame.centre.x, y: frame.centre.y)
    }
}

/// A ring round the person: a dashed ellipse, and its title on a pill at its foot. Neither is
/// a control, and VoiceOver reads neither: each item says what it is in the room's words.
struct OrbitRing: View {
    let ring: OrbitPicture.Ring

    var body: some View {
        let ellipse = ring.ellipse.frame
        ZStack(alignment: .topLeading) {
            Ellipse()
                .stroke(CCColor.borderStrong, style: CCStudioPage.emptyBorder)
                .frame(width: ellipse.width, height: ellipse.height)
                .position(x: ellipse.centre.x, y: ellipse.centre.y)
            Text(ring.title)
                .ccTextStyle(.micro, color: CCColor.textSecondary)
                .lineLimit(1)
                .frame(width: ring.label.width, height: ring.label.height)
                .background(CCColor.bgElev1, in: Capsule())
                .overlay { Capsule().strokeBorder(CCColor.border) }
                .position(x: ring.label.centre.x, y: ring.label.centre.y)
        }
        .accessibilityHidden(true)
    }
}

/// The person, at the centre: a disc with the person's icon, and 'You' under it. VoiceOver
/// reads it once, with what waits on the person across every board.
struct OrbitPerson: View {
    let person: OrbitPicture.Person

    var body: some View {
        VStack(spacing: CCSpace.space1) {
            ZStack {
                Circle().fill(CCColor.primary)
                CCIconView(.user)
                    .frame(width: CCSpace.space6, height: CCSpace.space6)
                    .foregroundStyle(CCColor.ink50)
            }
            .frame(width: person.disc.width, height: person.disc.height)
            Text(person.title)
                .ccTextStyle(.small, color: CCColor.textPrimary)
                .lineLimit(1)
        }
        .frame(width: person.frame.width, height: person.frame.height, alignment: .top)
        .position(x: person.frame.centre.x, y: person.frame.centre.y)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(person.voiceOver)
    }
}
